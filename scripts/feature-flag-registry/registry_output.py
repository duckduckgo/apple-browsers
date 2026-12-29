"""Public workflow logs and counts, and the optional full-detail local Markdown report."""

import html
import logging
import re
from collections import Counter
from pathlib import Path
from typing import Optional

from registry_models import Action, CloseTask, NotifyOwner, ReportItem, RunPlan

logger = logging.getLogger("feature-flag-registry")


def plain_text(html_text: str) -> str:
    """Text without tags or entities, so a line reads the same before and after Asana stores it."""
    return html.unescape(re.sub(r"<[^>]+>", "", html_text)).strip(" :")


def log_action(action: Action, dry_run: bool, suffix: str = "") -> None:
    verb = "would" if dry_run else "did"
    logger.info("%s (%s, %s): %s %s%s", action.task_gid, action.flag, action.platform or "?", verb, action.kind, suffix)


def write_local_report(path: str, plan: RunPlan) -> None:
    lines = ["| Task | Flag | Platform | Action | Owner | Text |", "|---|---|---|---|---|---|"]
    held = set(plan.held_notices)
    for action in plan.actions + plan.held_notices:
        kind = action.kind + (" (held back)" if action in held else "")
        owner = action.owner_gid if isinstance(action, NotifyOwner) else None
        content = action.html_text if isinstance(action, (CloseTask, NotifyOwner, ReportItem)) else ""
        text = plain_text(content).replace("|", "/").replace("\n", "<br>")
        lines.append(f"| https://app.asana.com/0/0/{action.task_gid}/f | `{action.flag}` | {action.platform or '?'} "
                     f"| {kind} | {owner or ''} | {text} |")
    Path(path).write_text("\n".join(lines) + "\n")


def write_step_summary(path: Optional[str], counts: Counter, held: int, dry_run: bool) -> None:
    if not path:
        return
    rows = "\n".join(f"| {kind} | {count} |" for kind, count in sorted(counts.items()))
    title = "Feature flag registry maintenance" + (" (dry run)" if dry_run else "")
    with open(path, "a") as summary:
        summary.write(f"## {title}\n\n| Action | Tasks |\n|---|---|\n{rows}\n| notices held back | {held} |\n")


def write_outputs(plan: RunPlan, *, dry_run: bool, summary_path: Optional[str], report_path: Optional[str]) -> None:
    held = len(plan.held_notices)
    for action in plan.held_notices:
        log_action(action, dry_run=True, suffix=" (held back)")
    counts = Counter(action.kind for action in plan.actions)
    write_step_summary(summary_path, counts, held, dry_run)
    if report_path:
        write_local_report(report_path, plan)
    logger.info("%s: %s; %d notice(s) held back", "Dry run" if dry_run else "Done",
                ", ".join(f"{count} {kind}" for kind, count in sorted(counts.items())) or "nothing to do", held)
