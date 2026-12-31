#!/usr/bin/env python3
"""Keep the Apple Feature Flags Registry in step with the code, and suggest flag cleanup to owners.

The workflow and local runs use the same entry point. See README.md for the module map and test commands.

Each run reads Asana tasks, flag definitions, release tags and privacy configuration history. It then:

- completes tasks whose flag was removed from the code, with a comment linking the removal PR;
- fills in empty Platform and Is permanent fields when their values can be inferred;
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
    FFR_PRIVACY_CONFIG_PATH   Clone of duckduckgo/privacy-configuration, for dating historical remote flag states
    FFR_REPORT_PATH           Write a full Markdown report here, with comment text and owners. Local runs only.
"""

from __future__ import annotations

import datetime
import logging
import os
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import List, Mapping, Optional

from asana_registry import AsanaError, AsanaRegistry
from flag_evidence import FlagEvidence, FlagFacts
from registry_models import Action, NotifyOwner, RegistryTask, ReportItem, RunPlan, WriteAction
from registry_output import logger, write_outputs
from rules import plan_task, select_notices


@dataclass(frozen=True)
class Settings:
    dry_run: bool
    notify_owners: bool
    only_task_gid: Optional[str]
    fallback_owner: Optional[str]

    @classmethod
    def from_env(cls, env: Mapping[str, str]) -> Settings:
        def switch(name: str, default: str) -> bool:
            value = env.get(name, default).strip()
            if value not in ("0", "1"):
                raise ValueError(f'{name} must be "0" or "1", not "{value}".')
            return value == "1"

        return cls(dry_run=switch("FFR_DRY_RUN", "1"), notify_owners=switch("FFR_NOTIFY_OWNERS", "0"),
                   only_task_gid=env.get("FFR_TASK_GID", "").strip() or None,
                   fallback_owner=env.get("FFR_FALLBACK_OWNER_GID", "").strip() or None)


def select_run_plan(actions: List[Action], tasks: List[RegistryTask], today: datetime.date,
                    notify_owners: bool) -> RunPlan:
    writes: List[WriteAction] = []
    reports: List[ReportItem] = []
    candidates: List[NotifyOwner] = []
    for action in actions:
        if isinstance(action, ReportItem):
            reports.append(action)
        elif isinstance(action, NotifyOwner):
            candidates.append(action)
        else:
            writes.append(action)
    selected, held = select_notices(candidates, {task.gid: task for task in tasks}, today)
    if notify_owners:
        writes.extend(selected)
    else:
        logger.info("Owner notices are off for this run; holding back %d.", len(selected))
        held = selected + held
    return RunPlan(tuple(writes), tuple(reports), tuple(held))


def maintain_registry(registry: AsanaRegistry, facts: FlagFacts, settings: Settings, today: datetime.date) -> RunPlan:
    tasks = registry.open_tasks(settings.only_task_gid, settings.fallback_owner)
    actions = [action for task in tasks for action in plan_task(task, facts, today)]
    plan = select_run_plan(registry.protect_reopened(actions), tasks, today, settings.notify_owners)
    registry.apply(plan, today, dry_run=settings.dry_run, update_report=settings.only_task_gid is None)
    return plan


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    pat = os.environ.get("ASANA_PAT", "").strip()
    if not pat:
        logger.error("ASANA_PAT is not set.")
        return 1
    try:
        settings = Settings.from_env(os.environ)
    except ValueError as error:
        logger.error("%s", error)
        return 1

    today = datetime.date.today()
    repo_path = str(Path(__file__).resolve().parents[2])
    try:
        facts = FlagEvidence.from_checkout(repo_path, os.environ.get("FFR_PRIVACY_CONFIG_PATH") or None)
        plan = maintain_registry(AsanaRegistry(pat), facts, settings, today)
    except AsanaError as error:
        logger.error("Asana request failed: %s", error)
        return 1

    write_outputs(plan, dry_run=settings.dry_run, summary_path=os.environ.get("GITHUB_STEP_SUMMARY"),
                  report_path=os.environ.get("FFR_REPORT_PATH"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
