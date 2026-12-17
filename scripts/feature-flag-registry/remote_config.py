"""Reads flag states from the remote privacy configuration: today's from the CDN, past ones from its git history."""

from __future__ import annotations

import datetime
import json
import re
import subprocess
import urllib.request
from dataclasses import dataclass
from typing import Optional, Tuple

CDN_URLS = {
    "iOS": "https://staticcdn.duckduckgo.com/trackerblocking/config/v6/ios-config.json",
    "macOS": "https://staticcdn.duckduckgo.com/trackerblocking/config/v6/macos-config.json",
}
OVERRIDE_FILES = {"iOS": "overrides/ios-override.json", "macOS": "overrides/macos-override.json"}


@dataclass(frozen=True)
class RemoteState:
    parent: Optional[str]
    """The parent feature's state, or None when the config doesn't list the feature."""
    state: Optional[str]
    """The subfeature's state, or None when the config doesn't list it."""
    partial: bool = False
    """A rollout below 100%, cohorts or targets."""
    min_version: Optional[str] = None


def fetch_config(platform: str) -> dict:
    with urllib.request.urlopen(CDN_URLS[platform], timeout=60) as response:
        return json.loads(response.read().decode("utf-8"))


def remote_state(config: dict, key: Optional[Tuple[str, str]]) -> Optional[RemoteState]:
    if not key:
        return None
    feature_key, subfeature_key = key
    feature = (config.get("features") or {}).get(feature_key)
    if not isinstance(feature, dict):
        return RemoteState(parent=None, state=None)
    subfeature = (feature.get("features") or {}).get(subfeature_key)
    if not isinstance(subfeature, dict):
        return RemoteState(parent=feature.get("state"), state=None)
    steps = [step.get("percent") for step in (subfeature.get("rollout") or {}).get("steps", [])]
    partial = (bool(steps) and steps[-1] != 100) or bool(subfeature.get("cohorts")) or bool(subfeature.get("targets"))
    return RemoteState(feature.get("state"), subfeature.get("state"), partial, subfeature.get("minSupportedVersion"))


def strip_json_comments(text: str) -> str:
    """Remove `//` and `/* */` comments outside strings; the privacy-configuration sources are JSON with comments."""
    result, index, in_string = [], 0, False
    while index < len(text):
        char = text[index]
        if in_string:
            result.append(char)
            if char == "\\":
                result.append(text[index + 1:index + 2])
                index += 1
            elif char == '"':
                in_string = False
        elif char == '"':
            in_string = True
            result.append(char)
        elif text.startswith("//", index):
            index = text.find("\n", index)
            if index == -1:
                break
            continue
        elif text.startswith("/*", index):
            index = text.find("*/", index) + 2
            if index == 1:
                break
            continue
        else:
            result.append(char)
        index += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(result))


def kebab_case(feature_key: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "-", feature_key).lower()


def merge_feature(base: dict, override: dict) -> dict:
    """Overlay a platform override on a feature, the way the config build does for state and subfeatures."""
    merged = {**base, **{key: value for key, value in override.items() if key != "features"}}
    subfeatures = dict(base.get("features") or {})
    for name, value in (override.get("features") or {}).items():
        subfeatures[name] = {**(subfeatures.get(name) or {}), **value} if isinstance(value, dict) else value
    merged["features"] = subfeatures
    return merged


class PrivacyConfigHistory:
    """Past remote states from a clone of duckduckgo/privacy-configuration.

    This approximates the config build: the feature file overlaid with the platform override. When the sources
    can't be read, the answer is None, so callers treat the state as unknown rather than guess.
    """

    def __init__(self, repo_path: Optional[str]):
        self.repo_path = repo_path

    def git(self, *args: str) -> str:
        result = subprocess.run(["git", "-C", self.repo_path, *args], capture_output=True, text=True)
        return result.stdout

    def state_at(self, platform: str, key: Optional[Tuple[str, str]], day: datetime.date) -> Optional[RemoteState]:
        if not self.repo_path or not key:
            return None
        sha = self.git("rev-list", "-1", f"--before={day.isoformat()}", "HEAD").strip()
        if not sha:
            return None
        feature_key = key[0]
        try:
            base = self._read_json(sha, f"features/{kebab_case(feature_key)}.json")
            overrides = self._read_json(sha, OVERRIDE_FILES[platform])
        except ValueError:
            return None
        if base is None or overrides is None:
            return None
        override = (overrides.get("features") or {}).get(feature_key) or {}
        config = {"features": {feature_key: merge_feature(base, override)}}
        return remote_state(config, key)

    def _read_json(self, sha: str, path: str) -> Optional[dict]:
        text = self.git("show", f"{sha}:{path}")
        return json.loads(strip_json_comments(text)) if text else None
