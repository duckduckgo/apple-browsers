#!/usr/bin/env python3
"""Keep the Apple Feature Flags Registry in step with the code, and suggest flag cleanup to owners.

Each run reads the open registry tasks, the flag definitions and their git history, today's remote config and,
optionally, the privacy-configuration history. It then:

- completes tasks whose flag was removed from the code, with a comment linking the removal PR;
- fills in an empty Platform from the flag that links the task;
- notifies owners about flags that look ready to clean up, one notice per owner and at most 30 per run;
- rewrites the "Registry automation report" task with the items a person has to check.

Workflow logs are public: log task IDs, flag names, platforms and action kinds only, never task names, notes,
owners or comment text.

Environment:
    ASANA_PAT                 Asana personal access token (required)
    FFR_DRY_RUN               "1" (default) logs what would happen; "0" writes to Asana. Other values are rejected
    FFR_NOTIFY_OWNERS         "0" (default) holds back every owner notice; "1" sends them. Other values are rejected
    FFR_TASK_GID              Only consider this registry task (the report task is left alone)
    FFR_FALLBACK_OWNER_GID    Asana user notified when a task has no assignee and no Author. Default: the registry
                              project's owner, read from Asana so the ID stays out of the workflow log
    FFR_PRIVACY_CONFIG_PATH   Clone of duckduckgo/privacy-configuration, for how long a flag has been off remotely
    FFR_REPORT_PATH           Write a full Markdown report here, with comment text and owners. Local runs only.
"""

from __future__ import annotations

import datetime
import logging
import os
import sys
from collections import Counter
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import rules
from asana_registry import (IS_PERMANENT_FIELD_GID, LAST_REVIEWED_FIELD_GID, PLATFORM_FIELD_GID, REPORT_TASK_GID,
                            AsanaClient, AsanaError, registry_task)
from flag_code import FlagCase, FlagCode, PublicSince, Removal
from remote_config import PrivacyConfigHistory, RemoteState, fetch_config, remote_state

logger = logging.getLogger("feature-flag-registry")


class Facts:
    """Flag facts for the rules, from the code, its history and the remote config."""

    def __init__(self, code: FlagCode, history: PrivacyConfigHistory, configs: Dict[str, dict]):
        self.code = code
        self.history = history
        self.configs = configs
        self.cases = code.flag_cases()
        self.subfeature_keys = code.subfeature_keys()
        self.latest_public = {platform: code.latest_public_version(platform) for platform in self.cases}

    def remote(self, case: FlagCase) -> Optional[RemoteState]:
        return remote_state(self.configs[case.platform], self.subfeature_keys.get(case.source)) if case.source else None

    def state(self, case: FlagCase) -> str:
        return rules.flag_state(case, self.remote(case), self.latest_public[case.platform])

    def public_since(self, platform: str, case: str) -> Optional[PublicSince]:
        return self.code.public_since(platform, case)

    def state_at(self, case: FlagCase, day: datetime.date) -> Optional[str]:
        """The flag's state on `day`. None when it didn't exist yet or the remote state can't be read."""
        then = self.code.case_at(case.platform, case.name, day)
        if then is None:
            return None
        remote_then = None
        if then.source and not then.switched_off_in_code:
            remote_then = self.history.state_at(case.platform, self.subfeature_keys.get(then.source), day)
            if remote_then is None:
                return None
        latest_public = self.code.latest_public_version(case.platform, day)
        # Before the oldest public tag read, a minimum version can't be checked, so the state is unknown.
        if remote_then and remote_then.min_version and latest_public is None:
            return None
        return rules.flag_state(then, remote_then, latest_public)

    def mentioned_in_code(self, name: str) -> bool:
        return self.code.mentioned_in_code(name)

    def removal(self, name: str, platform: Optional[str]) -> Optional[Removal]:
        return self.code.removal(name, platform)


def plan(tasks: List[rules.RegistryTask], facts: Facts, today: datetime.date) -> List[rules.Action]:
    actions: List[rules.Action] = []
    for task in tasks:
        if rules.needs_rename(task):
            actions.append(rules.report(task, rules.UNKNOWN_FLAG, task.platform,
                                        'name doesn\'t follow "Feature flag: &lt;name&gt;"'))
            continue
        if not rules.is_flag_task(task):
            continue
        cases = rules.match_task(task, facts.cases, facts.subfeature_keys)
        actions.extend(rules.plan_task(task, cases, [facts.state(case) for case in cases], facts, today))
    return actions


def log_action(action: rules.Action, dry_run: bool, suffix: str = "") -> None:
    verb = "would" if dry_run else "did"
    logger.info("%s (%s, %s): %s %s%s", action.task_gid, action.flag, action.platform or "?", verb, action.kind, suffix)


def comment_once(asana: AsanaClient, action: rules.Action, today: datetime.date) -> None:
    """Comment unless an earlier run already did, so a run retried after a failed follow-up write doesn't repeat it."""
    stories = asana.stories(action.task_gid)
    if action.kind == rules.NOTIFY:
        already_posted = rules.notice_already_posted(action, stories, today)
    else:
        already_posted = rules.already_commented(action, stories)
    if not already_posted:
        asana.comment(action.task_gid, action.html_text)


def keep_reopened_tasks_open(asana: AsanaClient, actions: List[rules.Action]) -> List[rules.Action]:
    """Report a task a person reopened after an earlier run completed it, instead of completing it on every run."""
    return [rules.reopened_report(action)
            if action.kind == rules.CLOSE and rules.reopened_after_close(action, asana.stories(action.task_gid))
            else action for action in actions]


def execute(asana: AsanaClient, actions: List[rules.Action], today: datetime.date, dry_run: bool) -> None:
    options: Dict[str, Dict[str, str]] = {}

    def option_gid(field_gid: str, name: str) -> Optional[str]:
        if field_gid not in options:
            options[field_gid] = {option.lower(): gid for option, gid in asana.enum_option_gids(field_gid).items()}
        return options[field_gid].get(name.lower())

    for action in actions:
        log_action(action, dry_run)
        if dry_run:
            continue
        if action.kind == rules.CLOSE:
            comment_once(asana, action, today)
            asana.complete(action.task_gid)
        elif action.kind == rules.NOTIFY:
            comment_once(asana, action, today)
            asana.set_custom_fields(action.task_gid, {LAST_REVIEWED_FIELD_GID: {"date": today.isoformat()}})
        elif action.kind == rules.SET_PLATFORM:
            if gid := option_gid(PLATFORM_FIELD_GID, action.platform or ""):
                asana.set_custom_fields(action.task_gid, {PLATFORM_FIELD_GID: gid})
        elif action.kind in (rules.SET_PERMANENT, rules.SET_TEMPORARY):
            if gid := option_gid(IS_PERMANENT_FIELD_GID, str(action.kind == rules.SET_PERMANENT)):
                asana.set_custom_fields(action.task_gid, {IS_PERMANENT_FIELD_GID: gid})


def update_report(asana: AsanaClient, items: List[rules.Action], today: datetime.date, dry_run: bool) -> int:
    """Rewrite the report task, and comment on it only when it has new items. Returns the number of new items."""
    previous = asana.task(REPORT_TASK_GID).get("html_notes", "")
    new_items = rules.new_report_items(items, previous)
    for item in items:
        log_action(item, dry_run, " (new)" if item in new_items else "")
    if not dry_run:
        asana.set_description(REPORT_TASK_GID, rules.render_report(items, today))
        if new_items:
            asana.comment(REPORT_TASK_GID, f"<body>{len(new_items)} new item(s) to check in the list above.</body>")
    return len(new_items)


def write_local_report(path: str, actions: List[rules.Action], held: List[rules.Action]) -> None:
    lines = ["| Task | Flag | Platform | Action | Owner | Text |", "|---|---|---|---|---|---|"]
    for action in actions + held:
        kind = action.kind + (" (held back)" if action in held else "")
        text = rules.plain_text(action.html_text).replace("|", "/").replace("\n", "<br>")
        lines.append(f"| https://app.asana.com/0/0/{action.task_gid}/f | `{action.flag}` | {action.platform or '?'} "
                     f"| {kind} | {action.owner_gid or ''} | {text} |")
    Path(path).write_text("\n".join(lines) + "\n")


def write_step_summary(counts: Counter, held: int, dry_run: bool) -> None:
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if not path:
        return
    rows = "\n".join(f"| {kind} | {count} |" for kind, count in sorted(counts.items()))
    title = "Feature flag registry maintenance" + (" (dry run)" if dry_run else "")
    with open(path, "a") as summary:
        summary.write(f"## {title}\n\n| Action | Tasks |\n|---|---|\n{rows}\n| notices held back | {held} |\n")


def load_tasks(asana: AsanaClient, only_task_gid: Optional[str], fallback_owner: Optional[str]) -> List[rules.RegistryTask]:
    raw = [asana.task(only_task_gid)] if only_task_gid else list(asana.registry_tasks())
    return [registry_task(task, fallback_owner) for task in raw if not task.get("completed")]


def switch_setting(name: str, default: str) -> bool:
    value = os.environ.get(name, default).strip()
    if value not in ("0", "1"):
        raise ValueError(f'{name} must be "0" or "1", not "{value}".')
    return value == "1"


def settings() -> Tuple[bool, bool, Optional[str], Optional[str]]:
    dry_run = switch_setting("FFR_DRY_RUN", "1")
    notify_owners = switch_setting("FFR_NOTIFY_OWNERS", "0")
    only_task_gid = os.environ.get("FFR_TASK_GID", "").strip() or None
    fallback_owner = os.environ.get("FFR_FALLBACK_OWNER_GID", "").strip() or None
    return dry_run, notify_owners, only_task_gid, fallback_owner


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    pat = os.environ.get("ASANA_PAT", "").strip()
    if not pat:
        logger.error("ASANA_PAT is not set.")
        return 1
    try:
        dry_run, notify_owners, only_task_gid, fallback_owner = settings()
    except ValueError as error:
        logger.error("%s", error)
        return 1
    today = datetime.date.today()
    repo_path = str(Path(__file__).resolve().parents[2])
    history = PrivacyConfigHistory(os.environ.get("FFR_PRIVACY_CONFIG_PATH") or None)
    asana = AsanaClient(pat)

    try:
        facts = Facts(FlagCode(repo_path), history, {platform: fetch_config(platform) for platform in ("iOS", "macOS")})
        tasks = load_tasks(asana, only_task_gid, fallback_owner or asana.project_owner_gid())
        actions = keep_reopened_tasks_open(asana, plan(tasks, facts, today))
        notices, held = rules.select_notices(actions, {task.gid: task for task in tasks}, today)
        if not notify_owners:
            logger.info("Owner notices are off for this run; holding back %d.", len(notices))
            notices, held = [], notices + held
        field_writes = (rules.CLOSE, rules.SET_PLATFORM, rules.SET_PERMANENT, rules.SET_TEMPORARY)
        writes = [action for action in actions if action.kind in field_writes] + notices
        execute(asana, writes, today, dry_run)
        report_items = [action for action in actions if action.kind == rules.REPORT]
        if not only_task_gid:
            update_report(asana, report_items, today, dry_run)
    except AsanaError as error:
        logger.error("Asana request failed: %s", error)
        return 1

    for action in held:
        log_action(action, dry_run=True, suffix=" (held back)")
    counts = Counter(action.kind for action in writes + report_items)
    write_step_summary(counts, len(held), dry_run)
    if os.environ.get("FFR_REPORT_PATH"):
        write_local_report(os.environ["FFR_REPORT_PATH"], writes + report_items, held)
    logger.info("%s: %s; %d notice(s) held back", "Dry run" if dry_run else "Done",
                ", ".join(f"{count} {kind}" for kind, count in sorted(counts.items())) or "nothing to do", len(held))
    return 0


if __name__ == "__main__":
    sys.exit(main())
