"""Reads and writes the Apple Feature Flags Registry in Asana."""

from __future__ import annotations

import datetime
import json
import re
import urllib.error
import urllib.parse
import urllib.request
from typing import Dict, Iterator, List, Optional

from rules import RegistryTask, Story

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
AUTHOR_MENTION = re.compile(AUTHOR_LABEL + r'<a [^>]*data-asana-gid="(\d+)"[^>]*data-asana-type="user"'
                            r'|' + AUTHOR_LABEL + r'<a [^>]*data-asana-type="user"[^>]*data-asana-gid="(\d+)"')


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
    return (match.group(1) or match.group(2)) if match else None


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


class AsanaClient:
    def __init__(self, pat: str):
        self.pat = pat

    def registry_tasks(self) -> Iterator[dict]:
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

    def project_owner_gid(self) -> Optional[str]:
        owner = self._request("GET", f"/projects/{REGISTRY_PROJECT_GID}", params={"opt_fields": "owner.gid"})
        return (owner["data"].get("owner") or {}).get("gid")

    def stories(self, task_gid: str) -> List[Story]:
        """The task's stories, oldest first."""
        return [Story(story.get("resource_subtype", ""), story.get("text", ""), story.get("html_text", ""),
                      datetime.date.fromisoformat(story["created_at"][:10]))
                for story in self._pages(f"/tasks/{task_gid}/stories",
                                         {"opt_fields": "resource_subtype,text,html_text,created_at", "limit": 100})]

    def task(self, gid: str) -> dict:
        return self._request("GET", f"/tasks/{gid}", params={"opt_fields": f"completed,{TASK_FIELDS}"})["data"]

    def enum_option_gids(self, field_gid: str) -> Dict[str, str]:
        options = self._request("GET", f"/custom_fields/{field_gid}")["data"].get("enum_options", [])
        return {option["name"]: option["gid"] for option in options}

    def comment(self, task_gid: str, html_text: str) -> None:
        self._request("POST", f"/tasks/{task_gid}/stories", body={"html_text": html_text})

    def complete(self, task_gid: str) -> None:
        self._request("PUT", f"/tasks/{task_gid}", body={"completed": True})

    def set_custom_fields(self, task_gid: str, values: dict) -> None:
        self._request("PUT", f"/tasks/{task_gid}", body={"custom_fields": values})

    def set_description(self, task_gid: str, html_notes: str) -> None:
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
