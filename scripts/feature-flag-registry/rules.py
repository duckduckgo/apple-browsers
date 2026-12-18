"""The registry maintenance rules: what to do with each flag task. Pure functions, no I/O."""

from __future__ import annotations

import datetime
import html
import re
from dataclasses import dataclass
from typing import Dict, Iterable, List, Optional, Protocol, Set, Tuple

from flag_code import FlagCase, PublicSince, Removal, parse_version
from remote_config import RemoteState

FLAG_TASK_SECTIONS = ("Temporary", "Permanent", "For review")
FLAG_TASK_NAME = re.compile(r"^Feature flag:\s*(\w+)\s*(\((?:iOS|macOS)\))?\s*$", re.I)
LOOKS_LIKE_FLAG_TASK = re.compile(r"\bflag:", re.I)
PLATFORM_IN_NAME = re.compile(r"\((iOS|macOS)\)", re.I)
PLATFORMS = {"ios": "iOS", "macos": "macOS"}

PUBLIC_WEEKS_BEFORE_NOTICE = 4
ON_FOR_EVERYONE_WEEKS_BEFORE_NOTICE = 4
OFF_WEEKS_BEFORE_NOTICE = 8
UNMATCHED_WEEKS_BEFORE_NOTICE = 1
WEEKS_BETWEEN_NOTICES = 4
WEEKS_AFTER_DUE_DATE = 4
MAX_NOTICES_PER_RUN = 30
WEEKS_OF_STATE_HISTORY = 52


def weeks(count: int) -> datetime.timedelta:
    return datetime.timedelta(weeks=count)


# Flag states.
SWITCHED_OFF_IN_CODE = "switched off in code"
OFF_BY_DEFAULT = "off by app default"
OFF_IN_CONFIG = "off in the remote config"
PARENT_OFF = "parent feature off in the remote config"
ON_BY_DEFAULT = "on by app default"
ON_FOR_EVERYONE = "on for everyone"
ROLLING_OUT = "rolling out"
INTERNAL_ONLY = "internal only"
NOT_REMOTE = "not remote releasable"
OFF_STATES = (SWITCHED_OFF_IN_CODE, OFF_BY_DEFAULT, OFF_IN_CONFIG, PARENT_OFF)

# Action kinds.
CLOSE = "close"
NOTIFY = "notify owner"
SET_PLATFORM = "set platform"
SET_PERMANENT = "set Is permanent to True"
SET_TEMPORARY = "set Is permanent to False"
REPORT = "add to report"

UNKNOWN_FLAG = "?"
"""Logged in place of a flag name that isn't in the public code or its history."""


@dataclass(frozen=True)
class RegistryTask:
    gid: str
    name: str
    section: Optional[str]
    created: datetime.date
    is_permanent: Optional[bool]
    is_safety_switch: Optional[bool]
    platform: Optional[str]
    auto_removal_set: bool
    owner_gid: Optional[str]
    last_reviewed: Optional[datetime.date]
    due_on: Optional[datetime.date] = None

    @property
    def flag_name(self) -> Optional[str]:
        match = FLAG_TASK_NAME.match(self.name)
        return match.group(1) if match else None

    @property
    def platform_hint(self) -> Optional[str]:
        if self.platform:
            return self.platform
        match = PLATFORM_IN_NAME.search(self.name)
        return PLATFORMS[match.group(1).lower()] if match else None

    @property
    def treated_as_permanent(self) -> bool:
        return self.is_permanent is True or self.section == "Permanent"

    def age(self, today: datetime.date) -> datetime.timedelta:
        return today - self.created


@dataclass(frozen=True)
class Action:
    kind: str
    task_gid: str
    flag: str
    platform: Optional[str] = None
    html_text: str = ""
    """The comment for CLOSE and NOTIFY, the report line for REPORT."""
    owner_gid: Optional[str] = None
    order: datetime.date = datetime.date.min
    """Older first when notices are capped."""


class FlagFacts(Protocol):
    def public_since(self, platform: str, case: str) -> Optional[PublicSince]: ...
    def state_at(self, case: FlagCase, day: datetime.date) -> Optional[str]: ...
    def mentioned_in_code(self, name: str) -> bool: ...
    def removal(self, name: str, platform: Optional[str]) -> Optional[Removal]: ...


def is_flag_task(task: RegistryTask) -> bool:
    return task.section in FLAG_TASK_SECTIONS and task.flag_name is not None


def needs_rename(task: RegistryTask) -> bool:
    """A task in a flag section that looks like a flag task but doesn't follow "Feature flag: <name>"."""
    return task.section in FLAG_TASK_SECTIONS and task.flag_name is None and bool(LOOKS_LIKE_FLAG_TASK.search(task.name))


def match_task(task: RegistryTask, cases: Dict[str, Dict[str, FlagCase]],
               subfeature_keys: Dict[str, Tuple[str, str]]) -> List[FlagCase]:
    """The flag cases for a task: by doc-comment task link, then case name, then remote subfeature name.

    A task whose platform is known only matches flags on that platform. Otherwise it matches every platform that has
    the flag, so a flag defined on both platforms gives two cases.
    """
    hinted = task.platform_hint in cases
    platforms = [task.platform_hint] if hinted else list(cases)
    linked = [case for platform in platforms for case in cases[platform].values() if task.gid in case.task_gids]
    if linked:
        return linked
    name = task.flag_name
    by_name = [cases[platform][name] for platform in platforms if name in cases[platform]]
    if by_name:
        return by_name
    return [case for platform in platforms for case in cases[platform].values()
            if case.source and subfeature_keys.get(case.source, (None, None))[1] == name]


def flag_state(case: FlagCase, remote: Optional[RemoteState], latest_public: Optional[Tuple[int, ...]]) -> str:
    """The flag's state for public users. Mirrors how the app falls back to `defaultValue`."""
    if case.switched_off_in_code:
        return SWITCHED_OFF_IN_CODE
    if remote is None:
        return NOT_REMOTE
    # A feature missing from the config falls back to the default, like a missing subfeature does.
    if remote.parent == "internal":
        return INTERNAL_ONLY
    if remote.parent not in (None, "enabled"):
        return PARENT_OFF
    if remote.state is None:
        return {"enabled": ON_BY_DEFAULT, "internal": INTERNAL_ONLY}.get(case.default, OFF_BY_DEFAULT)
    if remote.state == "enabled":
        not_public_yet = bool(remote.min_version and latest_public and parse_version(remote.min_version) > latest_public)
        return ROLLING_OUT if remote.partial or not_public_yet else ON_FOR_EVERYONE
    if remote.state == "internal":
        return INTERNAL_ONLY
    return OFF_IN_CONFIG


def flag_code(name: str) -> str:
    return f"<code>{html.escape(name)}</code>"


def mention(owner_gid: str) -> str:
    return f'<a data-asana-gid="{owner_gid}"/>'


def notice(task: RegistryTask, flag: str, platform: Optional[str], paragraphs: List[str],
           order: datetime.date) -> Action:
    greeting = f"{mention(task.owner_gid)}, " if task.owner_gid else ""
    text = "\n\n".join(paragraphs)
    return Action(NOTIFY, task.gid, flag, platform, f"<body>{greeting}{text}</body>", task.owner_gid, order)


@dataclass(frozen=True)
class Since:
    date: datetime.date
    at_least: bool

    def __str__(self) -> str:
        return f"{'at least ' if self.at_least else ''}{self.date}"


def state_since(case: FlagCase, states: Set[str], today: datetime.date, cutoff: datetime.date,
                facts: FlagFacts) -> Optional[Since]:
    """The first day of the unbroken run of `states` that reaches `today`, or None if it starts after `cutoff`.

    Every day back to `cutoff` is checked; before that the walk goes a week at a time.
    `at_least` when the run reaches past the readable history, or past a year.
    """
    day = today
    while day > cutoff:
        day -= datetime.timedelta(days=1)
        if facts.state_at(case, day) not in states:
            return None
    start = cutoff
    for _ in range(WEEKS_OF_STATE_HISTORY):
        earlier = facts.state_at(case, start - weeks(1))
        if earlier is None:
            return Since(start, at_least=True)
        if earlier not in states:
            # Walk forward from the day after the break, so a state that flipped twice that week isn't skipped.
            run_start = start
            for offset in range(1, 7):
                state = facts.state_at(case, start - datetime.timedelta(days=offset))
                if state is None:
                    return Since(run_start, at_least=True)
                if state not in states:
                    break
                run_start = start - datetime.timedelta(days=offset)
            return Since(run_start, at_least=False)
        start -= weeks(1)
    return Since(start, at_least=True)


def report(task: RegistryTask, flag: str, platform: Optional[str], reason: str) -> Action:
    return Action(REPORT, task.gid, flag, platform, reason)


def plan_task(task: RegistryTask, cases: List[FlagCase], states: List[str], facts: FlagFacts,
              today: datetime.date) -> List[Action]:
    """`states[i]` is the state of `cases[i]`. No cases means no flag in the code matches the task."""
    if not cases:
        unmatched = plan_unmatched(task, facts, today)
        # A task being completed needs no field fixes.
        if any(action.kind == CLOSE for action in unmatched):
            return unmatched
        return field_hygiene(task, public_flag_name(task, facts), task.platform_hint) + unmatched
    flag = cases[0].name
    platforms = {case.platform for case in cases}
    platform = platforms.pop() if len(platforms) == 1 else None
    actions = field_hygiene(task, flag, platform)
    if task.platform is None and platform:
        actions.append(Action(SET_PLATFORM, task.gid, flag, platform))
    # The Feature Flag Cleanup workflow handles a task once Auto Removal is set.
    if task.treated_as_permanent or task.auto_removal_set:
        return actions
    if len(set(states)) > 1:
        detail = ", ".join(f"{flag_code(case.name)} on {case.platform}: {state}" for case, state in zip(cases, states))
        return actions + [report(task, flag, None, f"linked from {len(cases)} flags in different states ({detail})")]
    # A task shared by both platforms gets a notice only when both are ready, and the later one decides the wording.
    plans = [plan_matched(task, case, state, facts, today) for case, state in zip(cases, states)]
    if not all(plans):
        return actions
    return actions + max(plans, key=lambda planned: planned[0].order)


def public_flag_name(task: RegistryTask, facts: FlagFacts) -> str:
    """The task's flag name when the public code or its history has it, so it can be logged."""
    name = task.flag_name
    found = name and (facts.mentioned_in_code(name) or facts.removal(name, task.platform_hint))
    return name if found else UNKNOWN_FLAG


def field_hygiene(task: RegistryTask, flag: str, platform: Optional[str]) -> List[Action]:
    if task.is_permanent is None:
        if task.section == "Permanent":
            return [Action(SET_PERMANENT, task.gid, flag, platform)]
        # A safety switch is meant to be removed eventually, so it counts as temporary unless filed as Permanent.
        if task.section == "Temporary" or task.is_safety_switch:
            return [Action(SET_TEMPORARY, task.gid, flag, platform)]
        return [report(task, flag, platform, '"Is permanent" is not set')]
    if (task.is_permanent and task.section == "Temporary") or (not task.is_permanent and task.section == "Permanent"):
        return [report(task, flag, platform, f'"Is permanent" disagrees with the {task.section} section')]
    return []


def plan_unmatched(task: RegistryTask, facts: FlagFacts, today: datetime.date) -> List[Action]:
    name, platform, logged_name = task.flag_name, task.platform_hint, public_flag_name(task, facts)
    old_enough = task.age(today) > weeks(UNMATCHED_WEEKS_BEFORE_NOTICE)
    removal = facts.removal(name, platform)
    if removal and removal.renamed_to:
        return [report(task, name, platform,
                       f"renamed to {flag_code(removal.renamed_to)} in {removal.url} ({removal.date}). "
                       "Update the task title instead of closing it")]
    if removal and removal.added_flags:
        added = ", ".join(flag_code(flag) for flag in removal.added_flags)
        return [report(task, name, platform,
                       f"removed in {removal.url} ({removal.date}), which also added {added}. If it was renamed, "
                       "update the task title; otherwise complete it")]
    if removal and removal.in_flag_definition and removal.date >= task.created:
        return [Action(CLOSE, task.gid, name, platform,
                       f"<body>{flag_code(name)} was removed from the code in {removal.url} "
                       f"(commit {removal.sha}, merged {removal.date}).</body>")]
    if removal:
        # The name may belong to an older flag, or the removal may be a leftover reference: a person decides.
        where = "the flag definitions" if removal.in_flag_definition else "other code"
        return [report(task, name, platform,
                       f"a {flag_code(name)} was removed from {where} in {removal.url} ({removal.date}), "
                       f"and this task was created {task.created}. Complete it if that was this flag")]
    if not old_enough:
        return []
    where = f" on {platform}" if platform in ("iOS", "macOS") else ""
    return [notice(task, logged_name, platform, [
        f"No flag named {flag_code(name)}{where} links to this task, and its removal couldn't be found. "
        "If the flag was removed or never added, complete this task. If it was renamed, update the task title, "
        "or add this task's link to the flag's doc comment.",
        f"{POSTPONE}."], task.created)]


POSTPONE = "Not ready yet? Set a later due date"
# The earlier wording stays until notices posted with it are older than WEEKS_BETWEEN_NOTICES.
POSTPONE_MARKERS = (POSTPONE, "Not now? Move the due date later")
POSTPONE_OR_KEEP = f"{POSTPONE}, or mark the flag as permanent (Is permanent: True) if it's here to stay."


def plan_matched(task: RegistryTask, case: FlagCase, state: str, facts: FlagFacts,
                 today: datetime.date) -> List[Action]:
    name = f"{flag_code(case.name)} on {case.platform}"
    if state == ON_BY_DEFAULT:
        since = facts.public_since(case.platform, case.name)
        if not since or today - since.date <= weeks(PUBLIC_WEEKS_BEFORE_NOTICE):
            return []
        when = (f"{'at least ' if since.at_least else ''}{since.version} "
                f"({since.date}, {weeks_since(since.date, today)})")
        how = f", turned on by default in {since.change_url}" if since.change_url else ""
        safety = "It's marked as a safety switch, so check it's no longer needed. " if task.is_safety_switch else ""
        return [notice(task, case.name, case.platform, [
            f"{name} has been on by default in every public release since {when}{how}, "
            f"and today's remote config doesn't switch it off. "
            f"Looks like it's ready to clean up. {safety}Remove the flag yourself, or pick an Auto Removal "
            "option to get a PR opened for you.",
            POSTPONE_OR_KEEP], since.date)]
    if state == ON_FOR_EVERYONE:
        since = state_since(case, {ON_FOR_EVERYONE}, today, today - weeks(ON_FOR_EVERYONE_WEEKS_BEFORE_NOTICE), facts)
        if since is None:
            return []
        return [notice(task, case.name, case.platform, [
            f"{name} has been on for everyone in the remote config since {since} "
            f"({weeks_since(since.date, today)}). "
            "Looks like the rollout is done. Remove the flag yourself, or pick an Auto Removal "
            "option to get a PR opened for you.",
            POSTPONE_OR_KEEP], since.date)]
    if state in OFF_STATES:
        since = state_since(case, set(OFF_STATES), today, today - weeks(OFF_WEEKS_BEFORE_NOTICE), facts)
        if since is None:
            return []
        return [notice(task, case.name, case.platform, [
            f"{name} has been off since {since} ({weeks_since(since.date, today)}, today: {state}). "
            "Looks like it isn't going to ship. Remove the flag yourself, or pick an Auto Removal "
            "option to get a PR opened for you.",
            POSTPONE_OR_KEEP], since.date)]
    return []


def weeks_since(day: datetime.date, today: datetime.date) -> str:
    return f"{(today - day).days // 7} weeks"


def select_notices(actions: List[Action], tasks: Dict[str, RegistryTask],
                   today: datetime.date) -> Tuple[List[Action], List[Action]]:
    """(sent, held back): oldest first, one per owner, at most 30.

    None without an owner to mention, none within 4 weeks of a task's last review, and none before 4 weeks past its
    due date: the registry's own
    rule comments when a task falls due, and owners move the due date to postpone.
    """
    notices = sorted((action for action in actions if action.kind == NOTIFY), key=lambda action: action.order)
    sent: List[Action] = []
    held: List[Action] = []
    owners: Set[Optional[str]] = set()
    for action in notices:
        last = tasks[action.task_gid].last_reviewed
        recently_reviewed = last is not None and today - last < weeks(WEEKS_BETWEEN_NOTICES)
        due_on = tasks[action.task_gid].due_on
        not_yet_due = due_on is not None and today - due_on < weeks(WEEKS_AFTER_DUE_DATE)
        if action.owner_gid is None or recently_reviewed or not_yet_due or action.owner_gid in owners or len(sent) >= MAX_NOTICES_PER_RUN:
            held.append(action)
            continue
        owners.add(action.owner_gid)
        sent.append(action)
    return sent, held


REPORT_ITEM = re.compile(r'<li><a [^>]*data-asana-gid="(\d+)"[^>]*>.*?</a>(.*?)</li>', re.S)


COMMENT_ADDED = "comment_added"
MARKED_INCOMPLETE = "marked_incomplete"


@dataclass(frozen=True)
class Story:
    kind: str
    text: str
    html_text: str
    created_on: datetime.date


def notice_already_posted(action: Action, stories: Iterable[Story], today: datetime.date) -> bool:
    """A notice to the same owner in the last 4 weeks, from a run that then failed to set Last reviewed.

    Notice wording changes from day to day, so this matches the owner's mention and the postpone line, not the text.
    """
    since = today - weeks(WEEKS_BETWEEN_NOTICES)
    owner = f'data-asana-gid="{action.owner_gid}"'
    return any(story.kind == COMMENT_ADDED and story.created_on > since
               and any(marker in story.text for marker in POSTPONE_MARKERS)
               and owner in story.html_text for story in stories)


def already_commented(action: Action, stories: Iterable[Story]) -> bool:
    fingerprint = comment_fingerprint(action.html_text)
    return any(story.kind == COMMENT_ADDED and fingerprint in story.text for story in stories)


def reopened_after_close(action: Action, stories: List[Story]) -> bool:
    """A person marked the task incomplete after an earlier run posted this completion's comment."""
    fingerprint = comment_fingerprint(action.html_text)
    closed_at = next((index for index, story in enumerate(stories)
                      if story.kind == COMMENT_ADDED and fingerprint in story.text), None)
    return closed_at is not None and any(story.kind == MARKED_INCOMPLETE for story in stories[closed_at + 1:])


def reopened_report(action: Action) -> Action:
    return Action(REPORT, action.task_gid, action.flag, action.platform,
                  "was reopened after this job completed it for the flag's removal. Complete it again, or update "
                  "the title if it now tracks another flag")


def comment_fingerprint(html_text: str) -> str:
    """A comment's text without its mention, as it reads in the story Asana stores."""
    return plain_text(re.sub(r"<a data-asana-gid=\"\d+\"/>", "", html_text))


def plain_text(html_text: str) -> str:
    """Text without tags or entities, so a line reads the same before and after Asana stores it."""
    return html.unescape(re.sub(r"<[^>]+>", "", html_text)).strip(" :")


def report_keys(report_html: str) -> Set[Tuple[str, str]]:
    """(task ID, reason) for each line of a report description."""
    return {(gid, plain_text(rest)) for gid, rest in REPORT_ITEM.findall(report_html)}


def render_report(items: Iterable[Action], today: datetime.date) -> str:
    lines = [f'<li><a data-asana-gid="{item.task_gid}"/>: {item.html_text}</li>'
             for item in sorted(items, key=lambda item: (item.html_text, item.task_gid))]
    body = f"<ul>{''.join(lines)}</ul>" if lines else "Nothing to report."
    return (f"<body>Kept by the registry maintenance job, which rewrites this description on each run. "
            f"Last run: {today}.\n{body}</body>")


def new_report_items(items: Iterable[Action], previous_html: str) -> List[Action]:
    previous = report_keys(previous_html)
    return [item for item in items
            if (item.task_gid, plain_text(item.html_text)) not in previous]
