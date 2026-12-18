"""Reads and writes the Apple Feature Flags Registry in Asana."""

from __future__ import annotations

import datetime
import json
import re
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from typing import Dict, Iterable, Iterator, List, Optional, Set, Tuple, Union

from registry_models import (Action, CloseTask, NotifyOwner, RegistryTask, ReportItem, RunPlan,
                             SetPermanence, SetPlatform)
from registry_output import log_action, plain_text
from rules import POSTPONE_MARKERS, WEEKS_BETWEEN_NOTICES, weeks

ASANA_BASE = "https://app.asana.com/api/1.0"

REGISTRY_PROJECT_GID = "1211834678943996"
REPORT_TASK_GID = "1221590746321870"
IS_PERMANENT_FIELD_GID = "1211861178525873"
PLATFORM_FIELD_GID = "1211861178525877"
SAFETY_SWITCH_FIELD_GID = "1211861178525883"
AUTO_REMOVAL_FIELD_GID = "1220399141879087"
LAST_REVIEWED_FIELD_GID = "1221589590493295"

TASK_FIELDS = ",".join([
    "name", "created_at", "due_on", "html_notes", "assignee.gid",
    "memberships.project.gid", "memberships.section.name",
    "custom_fields.gid", "custom_fields.enum_value.gid", "custom_fields.enum_value.name",
    "custom_fields.date_value.date",
])
# Older tasks label the line "Owner:", or leave the label plain; with several people on it, the first one is the owner.
# The label must start a line or follow a tag, so labels like "Product Owner:" don't count.
AUTHOR_LABEL = r'(?:^|>|\n)\s*(?:<strong>)?\s*(?:Author|Owner):\s*(?:</strong>)?\s*'
# Some tasks link the author's profile instead of mentioning them; the profile URL ends in the user's gid.
AUTHOR_MENTION = re.compile(AUTHOR_LABEL + r'<a [^>]*data-asana-gid="(\d+)"[^>]*data-asana-type="user"'
                            r'|' + AUTHOR_LABEL + r'<a [^>]*data-asana-type="user"[^>]*data-asana-gid="(\d+)"'
                            r'|' + AUTHOR_LABEL + r'<a [^>]*href="[^"]*/profile/(\d+)"')


class AsanaError(RuntimeError):
    pass


def custom_field(task: dict, field_gid: str) -> dict:
    return next((field for field in task.get("custom_fields", []) if field.get("gid") == field_gid), {})


def enum_name(task: dict, field_gid: str) -> Optional[str]:
    return (custom_field(task, field_gid).get("enum_value") or {}).get("name")


def yes_no(task: dict, field_gid: str) -> Optional[bool]:
    name = enum_name(task, field_gid)
    return None if name is None else name.lower() in ("true", "yes")


def registry_section(task: dict) -> Optional[str]:
    for membership in task.get("memberships", []):
        if (membership.get("project") or {}).get("gid") == REGISTRY_PROJECT_GID:
            return (membership.get("section") or {}).get("name")
    return None


def author_gid(html_notes: str) -> Optional[str]:
    match = AUTHOR_MENTION.search(html_notes or "")
    return next(gid for gid in match.groups() if gid) if match else None


def registry_task(task: dict, fallback_owner_gid: Optional[str]) -> RegistryTask:
    """The task's fields the rules need. Owner: the assignee, then the Author in the notes, then the fallback."""
    last_reviewed = (custom_field(task, LAST_REVIEWED_FIELD_GID).get("date_value") or {}).get("date")
    owner = (task.get("assignee") or {}).get("gid") or author_gid(task.get("html_notes", "")) or fallback_owner_gid
    return RegistryTask(
        gid=task["gid"],
        name=task.get("name", ""),
        section=registry_section(task),
        created=datetime.date.fromisoformat(task["created_at"][:10]),
        is_permanent=yes_no(task, IS_PERMANENT_FIELD_GID),
        is_safety_switch=yes_no(task, SAFETY_SWITCH_FIELD_GID),
        platform=enum_name(task, PLATFORM_FIELD_GID),
        auto_removal_set=enum_name(task, AUTO_REMOVAL_FIELD_GID) is not None,
        owner_gid=owner,
        last_reviewed=datetime.date.fromisoformat(last_reviewed[:10]) if last_reviewed else None,
        due_on=datetime.date.fromisoformat(task["due_on"]) if task.get("due_on") else None,
    )


REPORT_ITEM = re.compile(r'<li><a [^>]*data-asana-gid="(\d+)"[^>]*>.*?</a>(.*?)</li>', re.S)

COMMENT_ADDED = "comment_added"
MARKED_INCOMPLETE = "marked_incomplete"


@dataclass(frozen=True)
class Story:
    kind: str
    text: str
    html_text: str
    created_on: datetime.date


def notice_already_posted(action: NotifyOwner, stories: Iterable[Story], today: datetime.date) -> bool:
    """A notice to the same owner in the last 4 weeks, from a run that then failed to set Last reviewed.

    Notice wording changes from day to day, so this matches the owner's mention and the postpone line, not the text.
    """
    since = today - weeks(WEEKS_BETWEEN_NOTICES)
    owner = f'data-asana-gid="{action.owner_gid}"'
    return any(story.kind == COMMENT_ADDED and story.created_on > since
               and any(marker in story.text for marker in POSTPONE_MARKERS)
               and owner in story.html_text for story in stories)


def already_commented(action: CloseTask, stories: Iterable[Story]) -> bool:
    fingerprint = comment_fingerprint(action.html_text)
    return any(story.kind == COMMENT_ADDED and fingerprint in story.text for story in stories)


def reopened_after_close(action: CloseTask, stories: List[Story]) -> bool:
    """A person marked the task incomplete after an earlier run posted this completion's comment."""
    fingerprint = comment_fingerprint(action.html_text)
    closed_at = next((index for index, story in enumerate(stories)
                      if story.kind == COMMENT_ADDED and fingerprint in story.text), None)
    return closed_at is not None and any(story.kind == MARKED_INCOMPLETE for story in stories[closed_at + 1:])


def reopened_report(action: CloseTask) -> ReportItem:
    return ReportItem(action.task_gid, action.flag, action.platform,
                      "was reopened after this job completed it for the flag's removal. Complete it again, or update "
                      "the title if it now tracks another flag")


def comment_fingerprint(html_text: str) -> str:
    """A comment's text without its mention, as it reads in the story Asana stores."""
    return plain_text(re.sub(r"<a data-asana-gid=\"\d+\"/>", "", html_text))


def report_keys(report_html: str) -> Set[Tuple[str, str]]:
    """(task ID, reason) for each line of a report description."""
    return {(gid, plain_text(rest)) for gid, rest in REPORT_ITEM.findall(report_html)}


def render_report(items: Iterable[ReportItem], today: datetime.date) -> str:
    lines = [f'<li><a data-asana-gid="{item.task_gid}"/>: {item.html_text}</li>'
             for item in sorted(items, key=lambda item: (item.html_text, item.task_gid))]
    body = f"<ul>{''.join(lines)}</ul>" if lines else "Nothing to report."
    return (f"<body>Kept by the registry maintenance job, which rewrites this description on each run. "
            f"Last run: {today}.\n{body}</body>")


def new_report_items(items: Iterable[ReportItem], previous_html: str) -> List[ReportItem]:
    previous = report_keys(previous_html)
    return [item for item in items
            if (item.task_gid, plain_text(item.html_text)) not in previous]


class AsanaRegistry:
    """Load registry tasks and apply a run plan using the registry's fields, stories and report task."""

    def __init__(self, pat: str):
        self.pat = pat
        self._stories_by_task: Dict[str, List[Story]] = {}

    def open_tasks(self, only_task_gid: Optional[str], fallback_owner: Optional[str]) -> List[RegistryTask]:
        owner = fallback_owner or self._project_owner_gid()
        raw = [self._task(only_task_gid)] if only_task_gid else list(self._registry_tasks())
        return [registry_task(task, owner) for task in raw if not task.get("completed")]

    def protect_reopened(self, actions: List[Action]) -> List[Action]:
        return [reopened_report(action)
                if isinstance(action, CloseTask) and reopened_after_close(action, self._stories(action.task_gid))
                else action for action in actions]

    def apply(self, plan: RunPlan, today: datetime.date, *, dry_run: bool, update_report: bool) -> None:
        options: Dict[str, Dict[str, str]] = {}
        for action in plan.writes:
            log_action(action, dry_run)
            if dry_run:
                continue
            if isinstance(action, CloseTask):
                self._comment_once(action, today)
                self._complete(action.task_gid)
            elif isinstance(action, NotifyOwner):
                self._comment_once(action, today)
                self._set_custom_fields(action.task_gid, {LAST_REVIEWED_FIELD_GID: {"date": today.isoformat()}})
            elif isinstance(action, SetPlatform):
                self._set_enum(action.task_gid, PLATFORM_FIELD_GID, action.platform, options)
            elif isinstance(action, SetPermanence):
                self._set_enum(action.task_gid, IS_PERMANENT_FIELD_GID, str(action.permanent), options)
            else:
                raise TypeError(f"Unsupported registry write: {type(action).__name__}")
        if update_report:
            self._update_report(plan.report_items, today, dry_run)

    def _comment_once(self, action: Union[CloseTask, NotifyOwner], today: datetime.date) -> None:
        """A retry must finish the follow-up write even when the previous run already posted the comment."""
        stories = self._stories(action.task_gid)
        posted = (notice_already_posted(action, stories, today) if isinstance(action, NotifyOwner)
                  else already_commented(action, stories))
        if not posted:
            self._comment(action.task_gid, action.html_text)

    def _set_enum(self, task_gid: str, field_gid: str, name: str, options: Dict[str, Dict[str, str]]) -> None:
        if field_gid not in options:
            options[field_gid] = {option.lower(): gid for option, gid in self._enum_option_gids(field_gid).items()}
        if gid := options[field_gid].get(name.lower()):
            self._set_custom_fields(task_gid, {field_gid: gid})

    def _update_report(self, items: Tuple[ReportItem, ...], today: datetime.date, dry_run: bool) -> None:
        previous = self._task(REPORT_TASK_GID).get("html_notes", "")
        new_items = new_report_items(items, previous)
        for item in items:
            log_action(item, dry_run, " (new)" if item in new_items else "")
        if not dry_run:
            self._set_description(REPORT_TASK_GID, render_report(items, today))
            if new_items:
                self._comment(REPORT_TASK_GID, f"<body>{len(new_items)} new item(s) to check in the list above.</body>")

    def _registry_tasks(self) -> Iterator[dict]:
        return self._pages(f"/projects/{REGISTRY_PROJECT_GID}/tasks",
                           {"completed_since": "now", "limit": 100, "opt_fields": TASK_FIELDS})

    def _pages(self, path: str, params: dict) -> Iterator[dict]:
        while True:
            response = self._request("GET", path, params=params)
            yield from response.get("data", [])
            next_page = response.get("next_page")
            if not next_page:
                return
            params = {**params, "offset": next_page["offset"]}

    def _project_owner_gid(self) -> Optional[str]:
        owner = self._request("GET", f"/projects/{REGISTRY_PROJECT_GID}", params={"opt_fields": "owner.gid"})
        return (owner["data"].get("owner") or {}).get("gid")

    def _stories(self, task_gid: str) -> List[Story]:
        """The task's stories, oldest first, read once per run."""
        if task_gid not in self._stories_by_task:
            self._stories_by_task[task_gid] = self._read_stories(task_gid)
        return self._stories_by_task[task_gid]

    def _read_stories(self, task_gid: str) -> List[Story]:
        return [Story(story.get("resource_subtype", ""), story.get("text", ""), story.get("html_text", ""),
                      datetime.date.fromisoformat(story["created_at"][:10]))
                for story in self._pages(f"/tasks/{task_gid}/stories",
                                         {"opt_fields": "resource_subtype,text,html_text,created_at", "limit": 100})]

    def _task(self, gid: str) -> dict:
        return self._request("GET", f"/tasks/{gid}", params={"opt_fields": f"completed,{TASK_FIELDS}"})["data"]

    def _enum_option_gids(self, field_gid: str) -> Dict[str, str]:
        options = self._request("GET", f"/custom_fields/{field_gid}")["data"].get("enum_options", [])
        return {option["name"]: option["gid"] for option in options}

    def _comment(self, task_gid: str, html_text: str) -> None:
        self._request("POST", f"/tasks/{task_gid}/stories", body={"html_text": html_text})

    def _complete(self, task_gid: str) -> None:
        self._request("PUT", f"/tasks/{task_gid}", body={"completed": True})

    def _set_custom_fields(self, task_gid: str, values: dict) -> None:
        self._request("PUT", f"/tasks/{task_gid}", body={"custom_fields": values})

    def _set_description(self, task_gid: str, html_notes: str) -> None:
        self._request("PUT", f"/tasks/{task_gid}", body={"html_notes": html_notes})

    def _request(self, method: str, path: str, *, params: Optional[dict] = None, body: Optional[dict] = None) -> dict:
        url = f"{ASANA_BASE}{path}"
        if params:
            url = f"{url}?{urllib.parse.urlencode(params)}"
        headers = {"Authorization": f"Bearer {self.pat}", "Accept": "application/json"}
        data = None
        if body is not None:
            data = json.dumps({"data": body}).encode("utf-8")
            headers["Content-Type"] = "application/json"
        request = urllib.request.Request(url, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                payload = response.read().decode("utf-8")
        except urllib.error.HTTPError as error:
            raise AsanaError(f"{method} {path} -> HTTP {error.code}") from error
        except urllib.error.URLError as error:
            raise AsanaError(f"{method} {path} -> {error.reason}") from error
        return json.loads(payload) if payload else {}
