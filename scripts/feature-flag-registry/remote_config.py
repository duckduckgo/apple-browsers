"""Reads flag states from the remote privacy configuration: today's from the CDN, past ones from its git history."""

from __future__ import annotations

import datetime
import json
import re
import subprocess
import urllib.request
from dataclasses import dataclass
from pathlib import PurePosixPath
from typing import Dict, Optional, Tuple

CDN_URLS = {
    "iOS": "https://staticcdn.duckduckgo.com/trackerblocking/config/v6/ios-config.json",
    "macOS": "https://staticcdn.duckduckgo.com/trackerblocking/config/v6/macos-config.json",
}
OVERRIDE_NAMES = {"iOS": "ios", "macOS": "macos"}
CONFIG_EXTENSIONS = (".json", ".jsonc")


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
    # A finished rollout keeps its steps; the highest one reaching 100% means everyone has the feature.
    steps = [step.get("percent") or 0 for step in (subfeature.get("rollout") or {}).get("steps", [])]
    partial = (bool(steps) and max(steps) < 100) or bool(subfeature.get("cohorts")) or bool(subfeature.get("targets"))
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


def camel_case(file_stem: str) -> str:
    """The feature key the config build derives from a `features/` file name."""
    return re.sub(r"-([a-z0-9])", lambda match: match.group(1).upper(), file_stem)


def build_feature(base: Optional[dict], override: Optional[dict]) -> Optional[dict]:
    """A feature as the config build emits it for one platform, or None when the build drops it.

    Each top-level key in the platform override, `features` included, replaces the base value whole. A feature left
    without a `state` is removed from the platform config.
    """
    feature = {**(base or {}), **(override or {})}
    return feature if "state" in feature else None


class PrivacyConfigHistory:
    """Past remote states from a clone of duckduckgo/privacy-configuration.

    This follows the config build for feature and subfeature state only. When the sources can't be read, the answer
    is None, so callers treat the state as unknown rather than guess.
    """

    def __init__(self, repo_path: Optional[str]):
        self.repo_path = repo_path
        self._files: Dict[Tuple[str, str], Dict[str, str]] = {}
        self._blobs: Dict[str, dict] = {}
        self._commit_before: Dict[datetime.date, str] = {}

    def git(self, *args: str) -> str:
        result = subprocess.run(["git", "-C", self.repo_path, *args], capture_output=True, text=True, check=True)
        return result.stdout

    def state_at(self, platform: str, key: Optional[Tuple[str, str]], day: datetime.date) -> Optional[RemoteState]:
        """The remote state at the end of the given UTC day, or None if history is unavailable."""
        if not self.repo_path or not key:
            return None
        feature_key = key[0]
        try:
            if day not in self._commit_before:
                self._commit_before[day] = self.git("rev-list", "-1", f"--before={day}T23:59:59Z", "HEAD").strip()
            sha = self._commit_before[day]
            if not sha:
                return None
            readable, override = self._platform_override(sha, OVERRIDE_NAMES[platform], feature_key)
            if not readable:
                return None
            base_blob = self._files_by_key(sha, "features/").get(feature_key)
            base = self._read_blob(base_blob) if base_blob else None
        except (subprocess.CalledProcessError, ValueError):
            return None
        feature = build_feature(base, override)
        return remote_state({"features": {feature_key: feature} if feature else {}}, key)

    def _platform_override(self, sha: str, name: str, feature_key: str) -> Tuple[bool, Optional[dict]]:
        """(whether the platform's overrides were found, the feature's override).

        Overrides are one file per feature in `overrides/<platform>/`, or before that, the `features` of a single
        `overrides/<platform>-override.json`.
        """
        per_feature = self._files_by_key(sha, f"overrides/{name}/")
        if per_feature:
            blob = per_feature.get(feature_key)
            return True, self._read_blob(blob) if blob else None
        blob = self._files_by_key(sha, "overrides/").get(camel_case(f"{name}-override"))
        if not blob:
            return False, None
        single_file = self._read_blob(blob)
        return True, (single_file.get("features") or {}).get(feature_key)

    def _files_by_key(self, sha: str, directory: str) -> Dict[str, str]:
        """Feature key to blob ID, for the config files in `directory`.

        Most files don't change between commits, so reading by blob parses each version of a file once.
        """
        if (sha, directory) not in self._files:
            entries = (line.split(None, 3) for line in self.git("ls-tree", sha, directory).splitlines())
            self._files[(sha, directory)] = {camel_case(PurePosixPath(path).stem): blob
                                             for _, _, blob, path in entries if path.endswith(CONFIG_EXTENSIONS)}
        return self._files[(sha, directory)]

    def _read_blob(self, blob: str) -> dict:
        """A listed file must be readable. Cache only successful reads so a later lookup can retry."""
        if blob not in self._blobs:
            text = self.git("cat-file", "blob", blob)
            config = json.loads(strip_json_comments(text))
            if not isinstance(config, dict):
                raise ValueError("Expected a JSON object in privacy configuration history")
            self._blobs[blob] = config
        return self._blobs[blob]
