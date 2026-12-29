"""Tasks read from the registry and the operations maintenance can plan for them."""

from __future__ import annotations

import datetime
import re
from dataclasses import dataclass
from typing import ClassVar, Optional, Tuple, Union

FLAG_TASK_SECTIONS = ("Temporary", "Permanent", "For review")
FLAG_TASK_NAME = re.compile(r"^Feature flag:\s*(\w+)\s*(\((?:iOS|macOS)\))?\s*$", re.I)
LOOKS_LIKE_FLAG_TASK = re.compile(r"\bflag:", re.I)
PLATFORM_IN_NAME = re.compile(r"\((iOS|macOS)\)", re.I)
PLATFORMS = {"ios": "iOS", "macos": "macOS"}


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

    @property
    def is_flag_task(self) -> bool:
        return self.section in FLAG_TASK_SECTIONS and self.flag_name is not None

    @property
    def needs_rename(self) -> bool:
        return (self.section in FLAG_TASK_SECTIONS and self.flag_name is None
                and bool(LOOKS_LIKE_FLAG_TASK.search(self.name)))


@dataclass(frozen=True)
class TaskAction:
    task_gid: str
    flag: str  # Public code name or "?", safe to include in the workflow log.
    platform: Optional[str]


@dataclass(frozen=True)
class CloseTask(TaskAction):
    html_text: str
    kind: ClassVar[str] = "close"


@dataclass(frozen=True)
class NotifyOwner(TaskAction):
    html_text: str
    owner_gid: Optional[str]
    order: datetime.date
    kind: ClassVar[str] = "notify owner"


@dataclass(frozen=True)
class ReportItem(TaskAction):
    html_text: str
    kind: ClassVar[str] = "add to report"


@dataclass(frozen=True)
class SetPlatform(TaskAction):
    platform: str
    kind: ClassVar[str] = "set platform"


@dataclass(frozen=True)
class SetPermanence(TaskAction):
    permanent: bool

    @property
    def kind(self) -> str:
        return f"set Is permanent to {self.permanent}"


WriteAction = Union[CloseTask, NotifyOwner, SetPlatform, SetPermanence]
Action = Union[WriteAction, ReportItem]


@dataclass(frozen=True)
class RunPlan:
    writes: Tuple[WriteAction, ...]
    report_items: Tuple[ReportItem, ...]
    held_notices: Tuple[NotifyOwner, ...]

    @property
    def actions(self) -> Tuple[Action, ...]:
        return self.writes + self.report_items
