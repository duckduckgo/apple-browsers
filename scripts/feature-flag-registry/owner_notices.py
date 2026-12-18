"""Render registry owner notices as Asana rich text."""

from __future__ import annotations

import datetime
import html
import re
from pathlib import Path
from string import Template
from typing import Dict, Optional

from flag_code import FlagCase
from registry_models import NotifyOwner, RegistryTask


def load_templates() -> Dict[str, Template]:
    markdown = Path(__file__).with_suffix(".md").read_text(encoding="utf-8")
    templates = {}
    for section in re.split(r"^## ", markdown, flags=re.MULTILINE)[1:]:
        title, body = section.split("\n", 1)
        # Convert inline code before substitution so values can never introduce markup.
        text = html.escape(body.strip(), quote=False)
        templates[title] = Template(re.sub(r"`([^`\n]+)`", r"<code>\1</code>", text))
    return templates


TEMPLATES = load_templates()
POSTPONE = TEMPLATES["Postpone"].substitute()
# Keep previous wording recognizable for retries throughout the four-week notice window.
POSTPONE_MARKERS = (html.unescape(POSTPONE), "Not now? Move the due date later")


def notice(task: RegistryTask, flag: str, platform: Optional[str], text: str, order: datetime.date) -> NotifyOwner:
    greeting = f'<a data-asana-gid="{task.owner_gid}"/>, ' if task.owner_gid else ""
    return NotifyOwner(task.gid, flag, platform, f"<body>{greeting}{text}</body>", task.owner_gid, order)


def unmatched_notice(task: RegistryTask, logged_name: str) -> NotifyOwner:
    platform = task.platform_hint
    where = f" on {platform}" if platform in ("iOS", "macOS") else ""
    text = TEMPLATES["Unmatched"].substitute(flag=html.escape(task.flag_name), where=where, postpone=POSTPONE)
    return notice(task, logged_name, platform, text, task.created)


def cleanup_notice(task: RegistryTask, case: FlagCase, template: str, date: datetime.date, today: datetime.date,
                   *, change_url: Optional[str] = None, **values: str) -> NotifyOwner:
    fields = {key: html.escape(value) for key, value in values.items()}
    if template == "On by default":
        change = TEMPLATES["Change link"].substitute(url=html.escape(change_url)) if change_url else ""
        fields["change"] = f", {change}" if change else ""
        fields["safety"] = " " + TEMPLATES["Safety switch"].substitute() if task.is_safety_switch else ""
    age = f"{(today - date).days // 7} weeks"
    reason = TEMPLATES[template].substitute(flag=html.escape(case.name), platform=html.escape(case.platform),
                                            date=date, age=age, **fields)
    text = TEMPLATES["Cleanup"].substitute(reason=reason, postpone=POSTPONE)
    return notice(task, case.name, case.platform, text, date)
