"""Reads feature flag definitions and their history from the apple-browsers git repository."""

from __future__ import annotations

import datetime
import re
import subprocess
from dataclasses import dataclass, field
from typing import Dict, FrozenSet, List, Optional, Tuple

GITHUB_URL = "https://github.com/duckduckgo/apple-browsers"

FLAG_FILES = {
    "iOS": "iOS/LocalPackages/FeatureFlags-iOS/Sources/FeatureFlags/FeatureFlag.swift",
    "macOS": "macOS/LocalPackages/FeatureFlags-macOS/Sources/FeatureFlags/FeatureFlag.swift",
}
# Every path each platform's flag file has had, for reading it at older commits. The paths without a platform folder are
# from before the iOS and macOS repositories were merged.
FLAG_FILE_HISTORY = {
    "iOS": [FLAG_FILES["iOS"], "iOS/Core/FeatureFlag.swift", "Core/FeatureFlag.swift"],
    "macOS": [FLAG_FILES["macOS"], "macOS/LocalPackages/FeatureFlags/Sources/FeatureFlags/FeatureFlag.swift",
              "LocalPackages/FeatureFlags/Sources/FeatureFlags/FeatureFlag.swift",
              "DuckDuckGo/FeatureFlagging/Model/FeatureFlag.swift"],
}
TAG_SUFFIX = {"iOS": "ios", "macOS": "macos"}
PRIVACY_FEATURE_FILE = "SharedPackages/BrowserServicesKit/Sources/PrivacyConfig/Features/PrivacyFeature.swift"
PUBLIC_TAGS_SCANNED = 40
PR_NUMBER = re.compile(r"\(#(\d+)\)\s*$")


@dataclass(frozen=True)
class FlagCase:
    platform: str
    name: str
    default: str
    """`enabled`, `disabled` or `internal`."""
    source: Optional[str]
    """The remote subfeature as `<Enum>.<case>`, or None when not remote releasable."""
    switched_off_in_code: bool = False
    task_gids: FrozenSet[str] = field(default_factory=frozenset)


@dataclass(frozen=True)
class PublicSince:
    version: str
    date: datetime.date
    at_least: bool
    """True when history before `version` isn't readable, so the flag may be older."""
    change_url: Optional[str]


@dataclass(frozen=True)
class Removal:
    sha: str
    date: datetime.date
    pr: Optional[int]
    renamed_to: Optional[str] = None
    in_flag_definition: bool = False
    """True when the commit deletes the case from the `FeatureFlag` enum, in today's flag file or an older one."""
    added_flags: Tuple[str, ...] = ()
    """Flags the same commit added, when it isn't a plain one-for-one rename."""

    @property
    def url(self) -> str:
        return change_url(self.sha, self.pr)


def change_url(sha: str, pr: Optional[int]) -> str:
    return f"{GITHUB_URL}/pull/{pr}" if pr else f"{GITHUB_URL}/commit/{sha}"


def block_end(text: str, start: int) -> int:
    """Index just past the `}` closing the block whose body starts at `start`."""
    depth, index = 1, start
    while depth and index < len(text):
        depth += {"{": 1, "}": -1}.get(text[index], 0)
        index += 1
    return index


def enum_bodies(text: str, name_pattern: str) -> List[Tuple[str, str]]:
    bodies = []
    for match in re.finditer(r"\benum\s+(" + name_pattern + r")\b[^{]*\{", text):
        bodies.append((match.group(1), text[match.end():block_end(text, match.end()) - 1]))
    return bodies


def top_level(body: str) -> str:
    """`body` without its nested `{ ... }` blocks."""
    parts, index = [], 0
    while (opening := body.find("{", index)) >= 0:
        parts.append(body[index:opening])
        index = block_end(body, opening + 1)
    return "".join(parts) + body[index:]


def enum_cases(body: str) -> Dict[str, str]:
    """Case name to raw value (the name itself when there's no raw value)."""
    cases = {}
    for line in re.findall(r"^\s*case\s+([^.\n][^\n]*)$", body, re.M):
        for part in line.split("//")[0].split(","):
            match = re.match(r'\s*([A-Za-z_]\w*)\s*(?:=\s*"([^"]*)")?', part)
            if match:
                cases[match.group(1)] = match.group(2) or match.group(1)
    return cases


def feature_flag_names(text: str) -> set:
    """Case names of the `FeatureFlag` enum in `text`."""
    names = set()
    for _, body in enum_bodies(text, "FeatureFlag"):
        # Cohort enums can be nested inside `FeatureFlag`; their cases aren't flags.
        names.update(enum_cases(top_level(body)))
    return names


def parse_flag_configs(text: str) -> Dict[str, dict]:
    """Case name to `{default, source, switched_off_in_code}`, read from the `var config` switch."""
    match = re.search(r"\bvar\s+config\s*:\s*Config\s*\{", text)
    if not match:
        return {}
    body = text[match.end():block_end(text, match.end())]
    body = re.sub(r"(?m)(^|\s)//.*$", r"\1", body)
    heads = list(re.finditer(r"\bcase\s+(\.\w+(?:\s*,\s*\.\w+)*)\s*:", body))
    configs = {}
    for index, head in enumerate(heads):
        clause = body[head.end():heads[index + 1].start() if index + 1 < len(heads) else len(body)]
        default = re.search(r"defaultValue:\s*\.(\w+)", clause)
        source = re.search(r"source:\s*\.remoteReleasable\(\s*(\w+\.\w+)\s*\)", clause)
        default_value = default.group(1) if default else "disabled"
        for case in re.findall(r"\.(\w+)", head.group(1)):
            configs[case] = {
                "default": "internal" if default_value.startswith("internal") else default_value,
                "source": source.group(1) if source else None,
                "switched_off_in_code": bool(re.search(r"source:\s*\.disabled", clause)),
            }
    return configs


def parse_task_links(text: str, platform: Optional[str] = None) -> Dict[str, FrozenSet[str]]:
    """Case name to the Asana task IDs in its `///` doc comment, minus lines labelled for the other platform."""
    declarations = text.split("var config", 1)[0]
    links = {}
    for doc, case in re.findall(r"((?:[ \t]*///[^\n]*\n)*)[ \t]*case (\w+)", declarations):
        lines = [line for line in doc.splitlines() if not labelled_for_other_platform(line, platform)]
        ids = {a or b for a, b in re.findall(r"/task/(\d+)|/0/\d+/(\d+)", "\n".join(lines))}
        if ids:
            links[case] = frozenset(ids)
    return links


def labelled_for_other_platform(doc_line: str, platform: Optional[str]) -> bool:
    label = re.match(r"\s*///\s*(iOS|macOS)\s*:", doc_line, re.I)
    return bool(platform and label and label.group(1).lower() != platform.lower())


def parse_flag_cases(platform: str, text: str) -> Dict[str, FlagCase]:
    links = parse_task_links(text, platform)
    return {name: FlagCase(platform, name, config["default"], config["source"], config["switched_off_in_code"],
                           links.get(name, frozenset()))
            for name, config in parse_flag_configs(text).items()}


def parse_subfeature_keys(texts: List[str]) -> Dict[str, Tuple[str, str]]:
    """`<Enum>.<case>` to (remote feature key, remote subfeature key), from every subfeature enum."""
    features, subfeatures = {}, {}
    for text in texts:
        for _, body in enum_bodies(text, "PrivacyFeature"):
            features.update(enum_cases(body))
        for name, body in enum_bodies(text, r"[A-Za-z0-9]+Subfeature"):
            parent = re.search(r"var\s+parent\s*:\s*PrivacyFeature\s*\{\s*(?:return\s+)?\.(\w+)", body)
            if parent:
                subfeatures[name] = (parent.group(1), enum_cases(body))
    keys = {}
    for name, (parent, cases) in subfeatures.items():
        for case, raw in cases.items():
            keys[f"{name}.{case}"] = (features.get(parent, parent), raw)
    return keys


def parse_version(text: str) -> Tuple[int, ...]:
    return tuple(int(part) for part in re.findall(r"\d+", text)[:3])


class FlagCode:
    """Flag facts from a git checkout. Needs the full history and the release tags."""

    def __init__(self, repo_path: str, ref: str = "HEAD"):
        self.repo_path = repo_path
        self.ref = ref
        self._configs_at: Dict[Tuple[str, str], Dict[str, dict]] = {}
        self._removals: Dict[Tuple[str, Optional[str]], Optional[Removal]] = {}
        self._mentions: Dict[str, bool] = {}
        self._public_tags: Dict[str, List[Tuple[str, datetime.date]]] = {}
        self._commit_before: Dict[datetime.date, str] = {}

    def git(self, *args: str) -> str:
        result = subprocess.run(["git", "-C", self.repo_path, *args], capture_output=True, text=True)
        return result.stdout

    def show(self, path: str, ref: Optional[str] = None) -> str:
        return self.git("show", f"{ref or self.ref}:{path}")

    def flag_cases(self) -> Dict[str, Dict[str, FlagCase]]:
        return {platform: parse_flag_cases(platform, self.show(path)) for platform, path in FLAG_FILES.items()}

    def subfeature_keys(self) -> Dict[str, Tuple[str, str]]:
        listing = self.git("grep", "-l", "-E", r"enum [A-Za-z0-9]+Subfeature[^A-Za-z0-9]", self.ref, "--", "*.swift")
        paths = {line.split(":", 1)[1] for line in listing.split() if "/Tests/" not in line and "Mock" not in line}
        return parse_subfeature_keys([self.show(path) for path in sorted(paths | {PRIVACY_FEATURE_FILE})])

    def public_tags(self, platform: str) -> List[Tuple[str, datetime.date]]:
        """The newest public release tags, patch releases included, oldest first. A tag's date is the day its rollout
        started."""
        if platform not in self._public_tags:
            self._public_tags[platform] = self._read_public_tags(platform)
        return self._public_tags[platform]

    def _read_public_tags(self, platform: str) -> List[Tuple[str, datetime.date]]:
        listing = self.git("for-each-ref", "--sort=creatordate", "--format=%(refname:short) %(creatordate:short)",
                           "refs/tags")
        pattern = re.compile(r"\d+\.\d+\.\d+\+" + TAG_SUFFIX[platform])
        tags = []
        for line in listing.splitlines():
            name, day = line.split()
            if pattern.fullmatch(name):
                tags.append((name, datetime.date.fromisoformat(day)))
        return tags[-PUBLIC_TAGS_SCANNED:]

    def latest_public_version(self, platform: str, day: Optional[datetime.date] = None) -> Optional[Tuple[int, ...]]:
        """The newest public version, or the newest one whose rollout had started by `day`."""
        tags = [name for name, released in self.public_tags(platform) if day is None or released <= day]
        return parse_version(tags[-1]) if tags else None

    def configs_at(self, platform: str, ref: str) -> Dict[str, dict]:
        key = (platform, ref)
        if key not in self._configs_at:
            # The flag file has moved over time; at an older ref it may be at one of its earlier paths.
            text = next((text for path in FLAG_FILE_HISTORY[platform] if (text := self.show(path, ref))), "")
            self._configs_at[key] = parse_flag_configs(text)
        return self._configs_at[key]

    def case_at(self, platform: str, case: str, day: datetime.date) -> Optional[FlagCase]:
        """The flag as defined on the last commit before `day`, or None if it didn't exist yet."""
        if day not in self._commit_before:
            self._commit_before[day] = self.git("rev-list", "-1", f"--before={day.isoformat()}", self.ref).strip()
        sha = self._commit_before[day]
        config = self.configs_at(platform, sha).get(case) if sha else None
        if not config:
            return None
        return FlagCase(platform, case, config["default"], config["source"], config["switched_off_in_code"])

    def public_since(self, platform: str, case: str) -> Optional[PublicSince]:
        """The first public tag of the unbroken run of `defaultValue: .enabled` that reaches the newest tag."""
        tags = self.public_tags(platform)
        start = len(tags)
        while start and self.configs_at(platform, tags[start - 1][0]).get(case, {}).get("default") == "enabled":
            start -= 1
        if start == len(tags):
            return None
        name, day = tags[start]
        # Before the oldest known flag file the run's real start is unknown.
        at_least = start == 0 or not self.configs_at(platform, tags[start - 1][0])
        change = None if at_least else self.enabling_change(platform, case, tags[start - 1][0], name)
        return PublicSince(name.split("+")[0], day, at_least, change)

    def enabling_change(self, platform: str, case: str, previous_tag: str, tag: str) -> Optional[str]:
        """URL of the commit between the two tags that turned the default on."""
        path = FLAG_FILES[platform]
        for sha in self.git("rev-list", "--reverse", "--first-parent", f"{previous_tag}..{tag}", "--", path).split():
            before = self.configs_at(platform, f"{sha}^")
            after = self.configs_at(platform, sha)
            # A commit that only moves the file has no "before", so it isn't the change that enabled the flag.
            if before and before.get(case, {}).get("default") != "enabled" and after.get(case, {}).get("default") == "enabled":
                pr = PR_NUMBER.search(self.git("show", "-s", "--format=%s", sha))
                return change_url(sha[:10], int(pr.group(1)) if pr else None)
        return None

    def mentioned_in_code(self, name: str) -> bool:
        if name not in self._mentions:
            listing = self.git("grep", "-l", "-w", name, self.ref, "--", "*.swift")
            self._mentions[name] = any("Tests" not in line.split(":", 1)[-1] for line in listing.splitlines())
        return self._mentions[name]

    def removal(self, name: str, platform: Optional[str] = None) -> Optional[Removal]:
        """The flag's removal from `platform`'s flag file, or from either when `platform` is None."""
        key = (name, platform if platform in FLAG_FILES else None)
        if key not in self._removals:
            self._removals[key] = self._find_removal(*key)
        return self._removals[key]

    def _find_removal(self, name: str, platform: Optional[str]) -> Optional[Removal]:
        """The newest commit deleting the flag's `case` from a flag file, else the one removing its last mention."""
        flag_files = FLAG_FILE_HISTORY[platform] if platform else sum(FLAG_FILE_HISTORY.values(), [])
        for line in self._log("-G", r"case +" + re.escape(name), *flag_files):
            sha = line.split("|", 1)[0]
            before, after = self._flag_names(f"{sha}^", flag_files), self._flag_names(sha, flag_files)
            # Only the `FeatureFlag` enum counts: the flag file also declares cohort and other enums.
            if name in before and name not in after:
                removed, added = before - after, sorted(after - before)
                renamed_to = added[0] if removed == {name} and len(added) == 1 else None
                return self._removal_from_log_line(line, renamed_to, in_flag_definition=True,
                                                   added_flags=() if renamed_to else tuple(added))
        # The last mention alone can name a later PR that only dropped a leftover reference, so it's the fallback.
        for line in self._log("-S", name, "*.swift"):
            sha = line.split("|", 1)[0]
            # `-S` matches substrings, so only a commit that drops the last whole-word mention counts.
            if self._mentions_word(name, f"{sha}^") and not self._mentions_word(name, sha):
                return self._removal_from_log_line(line, None)
        return None

    def _flag_names(self, ref: str, paths: List[str]) -> set:
        """Case names of the `FeatureFlag` enum in any of `paths` at `ref`."""
        names = set()
        for path in paths:
            names |= feature_flag_names(self.show(path, ref))
        return names

    def _mentions_word(self, name: str, ref: str) -> bool:
        return bool(self.git("grep", "-l", "-w", name, ref, "--", "*.swift").strip())

    def _log(self, option: str, pattern: str, *paths: str) -> List[str]:
        return self.git("log", self.ref, "--format=%H|%cd|%s", "--date=short", option, pattern, "--",
                        *paths).splitlines()

    @staticmethod
    def _removal_from_log_line(line: str, renamed_to: Optional[str], in_flag_definition: bool = False,
                               added_flags: Tuple[str, ...] = ()) -> Removal:
        sha, day, subject = line.split("|", 2)
        pr = PR_NUMBER.search(subject)
        return Removal(sha[:10], datetime.date.fromisoformat(day), int(pr.group(1)) if pr else None, renamed_to,
                       in_flag_definition, added_flags)
