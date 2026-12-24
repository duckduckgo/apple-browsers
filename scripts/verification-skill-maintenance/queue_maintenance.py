#!/usr/bin/env python3
"""Queue a feature map maintenance run for the Apple agent worker.

Creates one Asana task that the agent worker picks up: its description is the
prompt (``prompt.md`` filled in for the skill), it lives in the agent's project
for the skill's platform (iOS or macOS App Development), it is a subtask of
PARENT_TASK_GID, which collects every run, and its "Apple Agent Status" is
Ready. The worker runs the maintain pass on a Mac with simulators and opens a PR
only when the map needed fixing.

A skill that still has an open run is skipped, so a slow or blocked run is never
doubled up and the script is safe to run repeatedly. Workflow logs are public:
log task ids, skill names and counts only, never task names, notes or comments.

Environment:
    ASANA_PAT           Asana personal access token (required)
    VSM_SKILLS          Comma-separated skills to queue (default "verify-ios")
    VSM_DRY_RUN         "1" to log what would be created without writing
    VSM_ASSIGNEE_GID    Asana user to assign the run to; the agent's PR goes to them
"""

from __future__ import annotations

import datetime
import html
import json
import logging
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from string import Template
from typing import Optional, Protocol

ASANA_BASE = "https://app.asana.com/api/1.0"

AGENT_STATUS_FIELD_GID = "1220497931497848"
AGENT_STATUS_READY_OPTION_GID = "1220497931497849"

# Collects every maintenance run, so an open one can be found and not doubled up.
PARENT_TASK_GID = "1220548276818547"

# Projects the agent bot watches, per platform.
AGENT_PROJECT_GIDS = {
    "iOS": "414709148257752",  # iOS App Development
    "macOS": "1201037661562251",  # macOS App Development
}

SKILL_PLATFORMS = {
    "verify-ios": "iOS",
    "verify-macos-browser": "macOS",
}

BOLD_PATTERN = re.compile(r"\*\*(.+?)\*\*")
CODE_PATTERN = re.compile(r"`([^`]+)`")

logger = logging.getLogger("verification-skill-maintenance")


class AsanaError(RuntimeError):
    pass


@dataclass(frozen=True)
class MaintenanceRun:
    skill: str
    day: datetime.date

    @property
    def platform(self) -> str:
        return SKILL_PLATFORMS[self.skill]

    @property
    def name_prefix(self) -> str:
        return f"Maintain {self.skill} feature map"

    @property
    def task_name(self) -> str:
        return f"{self.name_prefix} ({self.day.isoformat()})"

    @property
    def agent_project_gid(self) -> str:
        return AGENT_PROJECT_GIDS[self.platform]


class AsanaClientProtocol(Protocol):
    def subtasks(self, gid: str) -> list[dict]: ...
    def create_ready_subtask(self, run: MaintenanceRun, notes: str, assignee_gid: Optional[str]) -> str: ...


class AsanaClient:
    def __init__(self, pat: str):
        self.pat = pat

    def subtasks(self, gid: str) -> list[dict]:
        params = {"opt_fields": "name,completed", "limit": 100}
        tasks: list[dict] = []
        while True:
            response = self._request("GET", f"/tasks/{gid}/subtasks", params=params)
            tasks.extend(response.get("data", []))
            next_page = response.get("next_page")
            if not next_page:
                return tasks
            params = {**params, "offset": next_page["offset"]}

    def create_ready_subtask(self, run: MaintenanceRun, notes: str, assignee_gid: Optional[str]) -> str:
        body = {
            "name": run.task_name,
            "html_notes": markdown_to_asana_html(notes),
            "parent": PARENT_TASK_GID,
            "projects": [run.agent_project_gid],
            "custom_fields": {AGENT_STATUS_FIELD_GID: AGENT_STATUS_READY_OPTION_GID},
        }
        if assignee_gid:
            body["assignee"] = assignee_gid
        return self._request("POST", "/tasks", body=body)["data"]["gid"]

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


def parse_skills(value: str) -> list[str]:
    """Return the requested skills, in order and without repeats; raise on an unknown one."""
    skills: list[str] = []
    for skill in (part.strip() for part in value.split(",")):
        if not skill or skill in skills:
            continue
        if skill not in SKILL_PLATFORMS:
            raise ValueError(f"unknown skill '{skill}', expected one of {', '.join(SKILL_PLATFORMS)}")
        skills.append(skill)
    return skills


def open_run_gid(run: MaintenanceRun, subtasks: list[dict]) -> Optional[str]:
    """The gid of an earlier run of this skill that is still open, if any."""
    for subtask in subtasks:
        if not subtask.get("completed") and subtask.get("name", "").startswith(run.name_prefix):
            return subtask["gid"]
    return None


def render_prompt(run: MaintenanceRun, template: str) -> str:
    return Template(template).substitute(skill=run.skill, platform=run.platform)


def markdown_to_asana_html(markdown: str) -> str:
    """Convert the prompt's Markdown (paragraphs, "- " lists, bold, code) to Asana rich text."""
    def inline(text: str) -> str:
        text = CODE_PATTERN.sub(r"<code>\1</code>", html.escape(text, quote=False))
        return BOLD_PATTERN.sub(r"<strong>\1</strong>", text)

    blocks: list[str] = []
    items: list[str] = []
    for line in markdown.strip().splitlines():
        if line.startswith("- "):
            items.append(f"<li>{inline(line[2:])}</li>")
            continue
        if items:
            blocks.append(f"<ul>{''.join(items)}</ul>")
            items = []
        if line.strip():
            blocks.append(inline(line) + "\n")
    if items:
        blocks.append(f"<ul>{''.join(items)}</ul>")
    return f"<body>{''.join(blocks)}</body>"


def queue_runs(
    asana: AsanaClientProtocol,
    template: str,
    skills: list[str],
    *,
    day: datetime.date,
    dry_run: bool,
    assignee_gid: Optional[str] = None
) -> list[MaintenanceRun]:
    """Create a run task for each skill without an open one, and return the runs queued."""
    subtasks = asana.subtasks(PARENT_TASK_GID)
    queued: list[MaintenanceRun] = []
    for skill in skills:
        run = MaintenanceRun(skill, day)
        open_gid = open_run_gid(run, subtasks)
        if open_gid:
            logger.info("%s: skipped, run %s is still open", skill, open_gid)
            continue
        notes = render_prompt(run, template)
        if dry_run:
            logger.info("%s: would create a run task", skill)
        else:
            task_gid = asana.create_ready_subtask(run, notes, assignee_gid)
            logger.info("%s: created run task %s", skill, task_gid)
        queued.append(run)
    return queued


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    pat = os.environ.get("ASANA_PAT", "").strip()
    if not pat:
        logger.error("ASANA_PAT is not set.")
        return 1
    try:
        skills = parse_skills(os.environ.get("VSM_SKILLS") or "verify-ios")
    except ValueError as error:
        logger.error("%s", error)
        return 1
    dry_run = os.environ.get("VSM_DRY_RUN") == "1"
    assignee_gid = os.environ.get("VSM_ASSIGNEE_GID", "").strip() or None
    template = (Path(__file__).parent / "prompt.md").read_text()
    today = datetime.datetime.now(datetime.timezone.utc).date()

    try:
        queued = queue_runs(AsanaClient(pat), template, skills, day=today, dry_run=dry_run, assignee_gid=assignee_gid)
    except AsanaError as error:
        logger.error("Asana request failed: %s", error)
        return 1
    verb = "Would queue" if dry_run else "Queued"
    logger.info("%s %d maintenance run(s): %s", verb, len(queued), ", ".join(r.skill for r in queued) or "none")
    return 0


if __name__ == "__main__":
    sys.exit(main())
