"""Registry task policy: field repairs, cleanup recommendations and notice scheduling."""

from __future__ import annotations

import datetime
import html
from dataclasses import dataclass
from typing import Dict, List, Optional, Set, Tuple

from flag_code import FlagCase, Removal
from flag_evidence import FlagFacts, OFF_STATES, ON_BY_DEFAULT, ON_FOR_EVERYONE
from registry_models import (Action, CloseTask, NotifyOwner, RegistryTask, ReportItem,
                             SetPermanence, SetPlatform)

UNKNOWN_FLAG = "?"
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


def flag_code(name: str) -> str:
    return f"<code>{html.escape(name)}</code>"


def mention(owner_gid: str) -> str:
    return f'<a data-asana-gid="{owner_gid}"/>'


def notice(task: RegistryTask, flag: str, platform: Optional[str], paragraphs: List[str],
           order: datetime.date) -> NotifyOwner:
    greeting = f"{mention(task.owner_gid)}, " if task.owner_gid else ""
    text = "\n\n".join(paragraphs)
    return NotifyOwner(task.gid, flag, platform, f"<body>{greeting}{text}</body>", task.owner_gid, order)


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
            # Walk back from the known run to its most recent break within this week.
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


def report(task: RegistryTask, flag: str, platform: Optional[str], reason: str) -> ReportItem:
    return ReportItem(task.gid, flag, platform, reason)


def plan_task(task: RegistryTask, facts: FlagFacts, today: datetime.date) -> List[Action]:
    if task.needs_rename:
        return [report(task, UNKNOWN_FLAG, task.platform, 'name doesn\'t follow "Feature flag: &lt;name&gt;"')]
    if not task.is_flag_task:
        return []
    matches = facts.matches(task)
    if not matches:
        unmatched = plan_unmatched(task, facts, today)
        # A task being completed needs no field fixes.
        if any(isinstance(action, CloseTask) for action in unmatched):
            return unmatched
        return field_hygiene(task, public_flag_name(task, facts), task.platform_hint) + unmatched
    flag = matches[0].case.name
    platforms = {case.platform for case, _ in matches}
    platform = platforms.pop() if len(platforms) == 1 else None
    actions = field_hygiene(task, flag, platform)
    if task.platform is None and platform:
        actions.append(SetPlatform(task.gid, flag, platform))
    # The Feature Flag Cleanup workflow handles a task once Auto Removal is set.
    if task.treated_as_permanent or task.auto_removal_set:
        return actions
    if len({match.state for match in matches}) > 1:
        detail = ", ".join(f"{flag_code(case.name)} on {case.platform}: {state}" for case, state in matches)
        return actions + [report(task, flag, None, f"linked from {len(matches)} flags in different states ({detail})")]
    # A task shared by both platforms gets a notice only when both are ready, and the later one decides the wording.
    notices = []
    for case, state in matches:
        candidate = matched_notice(task, case, state, facts, today)
        if candidate is not None:
            notices.append(candidate)
    if len(notices) == len(matches):
        actions.append(max(notices, key=lambda notice: notice.order))
    return actions


def public_flag_name(task: RegistryTask, facts: FlagFacts) -> str:
    """The task's flag name when the public code or its history has it, so it can be logged."""
    name = task.flag_name
    found = name and (facts.mentioned_in_code(name) or facts.removal(name, task.platform_hint))
    return name if found else UNKNOWN_FLAG


def field_hygiene(task: RegistryTask, flag: str, platform: Optional[str]) -> List[Action]:
    if task.is_permanent is None:
        if task.section == "Permanent":
            return [SetPermanence(task.gid, flag, platform, permanent=True)]
        # A safety switch is meant to be removed eventually, so it counts as temporary unless filed as Permanent.
        if task.section == "Temporary" or task.is_safety_switch:
            return [SetPermanence(task.gid, flag, platform, permanent=False)]
        return [report(task, flag, platform, '"Is permanent" is not set')]
    if (task.is_permanent and task.section == "Temporary") or (not task.is_permanent and task.section == "Permanent"):
        return [report(task, flag, platform, f'"Is permanent" disagrees with the {task.section} section')]
    return []


def removal_close(task_gid: str, name: str, platform: Optional[str], removal: Removal) -> CloseTask:
    """The completion for a flag removed from the code, shared with the close-on-merge job."""
    return CloseTask(task_gid, name, platform,
                     f"<body>{flag_code(name)} was removed from the code in {removal.url} "
                     f"(commit {removal.sha}, merged {removal.date}).</body>")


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
        return [removal_close(task.gid, name, platform, removal)]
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


def matched_notice(task: RegistryTask, case: FlagCase, state: str, facts: FlagFacts,
                   today: datetime.date) -> Optional[NotifyOwner]:
    name = f"{flag_code(case.name)} on {case.platform}"
    if state == ON_BY_DEFAULT:
        since = facts.public_since(case.platform, case.name)
        if not since or today - since.date <= weeks(PUBLIC_WEEKS_BEFORE_NOTICE):
            return None
        when = (f"{'at least ' if since.at_least else ''}{since.version} "
                f"({since.date}, {weeks_since(since.date, today)})")
        how = f", turned on by default in {since.change_url}" if since.change_url else ""
        safety = "It's marked as a safety switch, so check it's no longer needed. " if task.is_safety_switch else ""
        return notice(task, case.name, case.platform, [
            f"{name} has been on by default in every public release since {when}{how}, "
            f"and today's remote config doesn't switch it off. "
            f"Looks like it's ready to clean up. {safety}Remove the flag yourself, or pick an Auto Removal "
            "option to get a PR opened for you.",
            POSTPONE_OR_KEEP], since.date)
    if state == ON_FOR_EVERYONE:
        since = state_since(case, {ON_FOR_EVERYONE}, today, today - weeks(ON_FOR_EVERYONE_WEEKS_BEFORE_NOTICE), facts)
        if since is None:
            return None
        return notice(task, case.name, case.platform, [
            f"{name} has been on for everyone in the remote config since {since} "
            f"({weeks_since(since.date, today)}). "
            "Looks like the rollout is done. Remove the flag yourself, or pick an Auto Removal "
            "option to get a PR opened for you.",
            POSTPONE_OR_KEEP], since.date)
    if state in OFF_STATES:
        since = state_since(case, set(OFF_STATES), today, today - weeks(OFF_WEEKS_BEFORE_NOTICE), facts)
        if since is None:
            return None
        return notice(task, case.name, case.platform, [
            f"{name} has been off since {since} ({weeks_since(since.date, today)}, today: {state}). "
            "Looks like it isn't going to ship. Remove the flag yourself, or pick an Auto Removal "
            "option to get a PR opened for you.",
            POSTPONE_OR_KEEP], since.date)
    return None


def weeks_since(day: datetime.date, today: datetime.date) -> str:
    return f"{(today - day).days // 7} weeks"


def select_notices(notices: List[NotifyOwner], tasks: Dict[str, RegistryTask],
                   today: datetime.date) -> Tuple[List[NotifyOwner], List[NotifyOwner]]:
    """(sent, held back): oldest first, one per owner, at most 30.

    None without an owner to mention, none within 4 weeks of a task's last review, and none before 4 weeks past its
    due date. Owners can postpone notices by moving the due date.
    """
    sent: List[NotifyOwner] = []
    held: List[NotifyOwner] = []
    owners: Set[Optional[str]] = set()
    for action in sorted(notices, key=lambda notice: notice.order):
        task = tasks[action.task_gid]
        last = task.last_reviewed
        recently_reviewed = last is not None and today - last < weeks(WEEKS_BETWEEN_NOTICES)
        due_on = task.due_on
        not_yet_due = due_on is not None and today - due_on < weeks(WEEKS_AFTER_DUE_DATE)
        if (action.owner_gid is None or recently_reviewed or not_yet_due
                or action.owner_gid in owners or len(sent) >= MAX_NOTICES_PER_RUN):
            held.append(action)
            continue
        owners.add(action.owner_gid)
        sent.append(action)
    return sent, held
