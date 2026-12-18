#!/usr/bin/env python3
"""Complete the Apple Feature Flags Registry tasks of the flags that a push to main removed.

Compares each platform's `FeatureFlag` enum at two commits. For each removed case it finds the registry task from the
case's doc-comment links, or else the one open task titled "Feature flag: <name>" for that platform, and completes it
with the comment the weekly maintenance job writes. A rename, or a removal next to added flags, completes nothing: the
weekly job reports those.

Workflow logs are public: log task IDs, flag names, platforms and action kinds only, never task names, notes,
owners or comment text.

Usage: close_removed_flags.py BEFORE AFTER

Environment:
    ASANA_PAT     Asana personal access token (required)
    FFR_DRY_RUN   "1" (default) logs what would happen; "0" writes to Asana. Other values are rejected
"""

from __future__ import annotations

import datetime
import logging
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, FrozenSet, List, Optional

from asana_registry import AsanaError, AsanaRegistry
from flag_code import FLAG_FILES, FlagCode, Removal, feature_flag_names, parse_task_links
from flag_evidence import match_task
from registry_maintenance import Settings
from registry_models import Action, CloseTask, RegistryTask, RunPlan
from registry_output import logger
from rules import removal_close

NO_COMMIT = re.compile(r"0+")


@dataclass(frozen=True)
class RemovedFlag:
    name: str
    platform: str
    linked_task_gids: FrozenSet[str]
    removal: Removal


def removed_flags(code: FlagCode, before: str, after: str) -> List[RemovedFlag]:
    """Cases deleted from the `FeatureFlag` enum between the commits, skipping renames and ambiguous removals."""
    removed = []
    for platform, path in FLAG_FILES.items():
        before_text, after_text = code.show(path, before), code.show(path, after)
        before_names, after_names = feature_flag_names(before_text), feature_flag_names(after_text)
        if not after_names:
            # A moved or unreadable flag file would otherwise read as every flag removed.
            logger.info("%s: no FeatureFlag enum at the new commit, skipped", platform)
            continue
        gone, added = before_names - after_names, after_names - before_names
        if gone and added:
            kind = "renamed" if len(gone) == len(added) == 1 else "removed in a change that also added flags"
            for name in sorted(gone):
                logger.info("%s (%s): %s, left for the weekly job", name, platform, kind)
            continue
        links = parse_task_links(before_text, platform)
        for name in sorted(gone):
            removal = code.removal(name, platform)
            if not removal or not removal.in_flag_definition or removal.renamed_to or removal.added_flags:
                logger.info("%s (%s): its removing commit isn't a plain removal, left for the weekly job",
                            name, platform)
                continue
            removed.append(RemovedFlag(name, platform, links.get(name, frozenset()), removal))
    return removed


class TaskLookup:
    """Finds a removed flag's registry task. Open tasks are listed once, and only when a title lookup needs them."""

    def __init__(self, registry: AsanaRegistry):
        self.registry = registry
        self._open_tasks: Optional[List[RegistryTask]] = None

    def linked_task(self, gid: str, flag: RemovedFlag) -> Optional[RegistryTask]:
        task = self.registry.open_task(gid)
        if task is None:
            logger.info("%s (%s, %s): already completed, skipped", gid, flag.name, flag.platform)
        return task

    def tasks_titled(self, flag: RemovedFlag) -> List[RegistryTask]:
        if self._open_tasks is None:
            self._open_tasks = self.registry.open_tasks(None, None)
        return [task for task in self._open_tasks
                if task.flag_name == flag.name and task.platform_hint in (flag.platform, None)]


def candidate_tasks(registry: TaskLookup, flag: RemovedFlag) -> List[RegistryTask]:
    if flag.linked_task_gids:
        return [task for gid in sorted(flag.linked_task_gids) if (task := registry.linked_task(gid, flag))]
    titled = registry.tasks_titled(flag)
    if len(titled) > 1:
        logger.info("%s (%s): no doc-comment link and %d open tasks with its title (%s), skipped", flag.name,
                    flag.platform, len(titled), ", ".join(task.gid for task in titled))
        return []
    if not titled:
        logger.info("%s (%s): no doc-comment link and no open task with its title", flag.name, flag.platform)
    return titled


def plan_closes(code: FlagCode, before: str, after: str, registry: AsanaRegistry) -> List[Action]:
    lookup = TaskLookup(registry)
    cases_after = code.flag_cases()
    found: Dict[str, List[RemovedFlag]] = {}
    for flag in removed_flags(code, before, after):
        for task in candidate_tasks(lookup, flag):
            if not task.is_flag_task:
                logger.info("%s (%s, %s): not a flag task in the registry, skipped", task.gid, flag.name,
                            flag.platform)
            elif match_task(task, cases_after, {}):
                logger.info("%s (%s, %s): still tracks a flag in the code, skipped", task.gid, flag.name,
                            flag.platform)
            else:
                found.setdefault(task.gid, []).append(flag)
    actions: List[Action] = []
    for gid, flags in found.items():
        platforms = {flag.platform for flag in flags}
        platform = platforms.pop() if len(platforms) == 1 else None
        actions.append(removal_close(gid, flags[0].name, platform, flags[0].removal))
    return actions


def close_removed_flags(code: FlagCode, before: str, after: str, registry: AsanaRegistry, today: datetime.date,
                        dry_run: bool) -> None:
    actions = registry.protect_reopened(plan_closes(code, before, after, registry))
    closes = [action for action in actions if isinstance(action, CloseTask)]
    for action in actions:
        if not isinstance(action, CloseTask):
            logger.info("%s (%s, %s): reopened after an earlier completion, left open", action.task_gid, action.flag,
                        action.platform or "?")
    registry.apply(RunPlan(tuple(closes), (), ()), today, dry_run=dry_run, update_report=False)
    logger.info("%s: %d task(s) to complete", "Dry run" if dry_run else "Done", len(closes))


def main(argv: List[str]) -> int:
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    if len(argv) != 3:
        logger.error("Usage: close_removed_flags.py BEFORE AFTER")
        return 1
    before, after = argv[1:]
    if NO_COMMIT.fullmatch(before):
        logger.info("No previous commit to compare with.")
        return 0
    pat = os.environ.get("ASANA_PAT", "").strip()
    if not pat:
        logger.error("ASANA_PAT is not set.")
        return 1
    try:
        dry_run = Settings.from_env(os.environ).dry_run
    except ValueError as error:
        logger.error("%s", error)
        return 1
    code = FlagCode(str(Path(__file__).resolve().parents[2]), after)
    for sha in (before, after):
        if not code.git("rev-parse", "--verify", "--quiet", "--end-of-options", f"{sha}^{{commit}}").strip():
            logger.error("Commit %s isn't in this checkout.", sha)
            return 1
    try:
        close_removed_flags(code, before, after, AsanaRegistry(pat), datetime.date.today(), dry_run)
    except AsanaError as error:
        logger.error("Asana request failed: %s", error)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
