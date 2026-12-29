"""Match tasks to flags and interpret Apple and privacy-configuration history for those flags."""

from __future__ import annotations

import datetime
from typing import Dict, List, NamedTuple, Optional, Protocol, Tuple

from flag_code import FLAG_FILES, FlagCase, FlagCode, PublicSince, Removal, parse_version
from registry_models import RegistryTask
from remote_config import PrivacyConfigHistory, RemoteState, fetch_config, remote_state

# Flag states.
SWITCHED_OFF_IN_CODE = "switched off in code"
OFF_BY_DEFAULT = "off by app default"
OFF_IN_CONFIG = "off in the remote config"
PARENT_OFF = "parent feature off in the remote config"
ON_BY_DEFAULT = "on by app default"
ON_FOR_EVERYONE = "on for everyone"
ROLLING_OUT = "rolling out"
INTERNAL_ONLY = "internal only"
NOT_REMOTE = "not remote releasable"
OFF_STATES = (SWITCHED_OFF_IN_CODE, OFF_BY_DEFAULT, OFF_IN_CONFIG, PARENT_OFF)


class FlagMatch(NamedTuple):
    case: FlagCase
    state: str


class FlagFacts(Protocol):
    def matches(self, task: RegistryTask) -> List[FlagMatch]: ...
    def public_since(self, platform: str, case: str) -> Optional[PublicSince]: ...
    def state_at(self, case: FlagCase, day: datetime.date) -> Optional[str]: ...
    def mentioned_in_code(self, name: str) -> bool: ...
    def removal(self, name: str, platform: Optional[str]) -> Optional[Removal]: ...


def match_task(task: RegistryTask, cases: Dict[str, Dict[str, FlagCase]],
               subfeature_keys: Dict[str, Tuple[str, str]]) -> List[FlagCase]:
    """The flag cases for a task: by doc-comment task link, then case name, then remote subfeature name.

    A task whose platform is known only matches flags on that platform. Otherwise it matches every platform that has
    the flag, so a flag defined on both platforms gives two cases.
    """
    hinted = task.platform_hint in cases
    platforms = [task.platform_hint] if hinted else list(cases)
    linked = [case for platform in platforms for case in cases[platform].values() if task.gid in case.task_gids]
    if linked:
        return linked
    name = task.flag_name
    by_name = [cases[platform][name] for platform in platforms if name in cases[platform]]
    if by_name:
        return by_name
    return [case for platform in platforms for case in cases[platform].values()
            if case.source and subfeature_keys.get(case.source, (None, None))[1] == name]


def flag_state(case: FlagCase, remote: Optional[RemoteState], latest_public: Optional[Tuple[int, ...]]) -> str:
    """The flag's state for public users. Mirrors how the app falls back to `defaultValue`."""
    if case.switched_off_in_code:
        return SWITCHED_OFF_IN_CODE
    if remote is None:
        return NOT_REMOTE
    # A feature missing from the config falls back to the default, like a missing subfeature does.
    if remote.parent == "internal":
        return INTERNAL_ONLY
    if remote.parent not in (None, "enabled"):
        return PARENT_OFF
    if remote.state is None:
        return {"enabled": ON_BY_DEFAULT, "internal": INTERNAL_ONLY}.get(case.default, OFF_BY_DEFAULT)
    if remote.state == "enabled":
        not_public_yet = bool(remote.min_version and latest_public and parse_version(remote.min_version) > latest_public)
        return ROLLING_OUT if remote.partial or not_public_yet else ON_FOR_EVERYONE
    if remote.state == "internal":
        return INTERNAL_ONLY
    return OFF_IN_CONFIG


class FlagEvidence:
    """Flag facts for the rules, from the code, its history and the remote config."""

    def __init__(self, code: FlagCode, history: PrivacyConfigHistory, configs: Dict[str, dict]):
        self.code = code
        self.history = history
        self.configs = configs
        self.cases = code.flag_cases()
        self.subfeature_keys = code.subfeature_keys()
        self.latest_public = {platform: code.latest_public_version(platform) for platform in self.cases}

    @classmethod
    def from_checkout(cls, repo_path: str, config_path: Optional[str]) -> FlagEvidence:
        return cls(FlagCode(repo_path), PrivacyConfigHistory(config_path),
                   {platform: fetch_config(platform) for platform in FLAG_FILES})

    def matches(self, task: RegistryTask) -> List[FlagMatch]:
        cases = match_task(task, self.cases, self.subfeature_keys)
        return [FlagMatch(case, self._current_state(case)) for case in cases]

    def _current_state(self, case: FlagCase) -> str:
        key = self.subfeature_keys.get(case.source) if case.source else None
        remote = remote_state(self.configs[case.platform], key) if key else None
        return flag_state(case, remote, self.latest_public[case.platform])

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
        return flag_state(then, remote_then, latest_public)

    def mentioned_in_code(self, name: str) -> bool:
        return self.code.mentioned_in_code(name)

    def removal(self, name: str, platform: Optional[str]) -> Optional[Removal]:
        return self.code.removal(name, platform)
