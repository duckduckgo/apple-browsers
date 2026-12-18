"""Shared, deterministic inputs for registry tests."""

import datetime

import rules
from flag_code import FlagCase
from registry_models import RegistryTask

TODAY = datetime.date(2026, 12, 16)


def case(name="someFlag", default="disabled", source="AIChatSubfeature.someFlag", platform="iOS", gids=(),
         switched_off=False):
    return FlagCase(platform, name, default, source, switched_off, frozenset(gids))


def task(gid="1", name="Feature flag: someFlag", section="Temporary", created=datetime.date(2026, 1, 1),
         is_permanent=False, platform="iOS", owner="owner", last_reviewed=None, auto_removal=False, safety=None,
         due_on=None):
    return RegistryTask(gid, name, section, created, is_permanent, safety, platform, auto_removal, owner,
                        last_reviewed, due_on)


def weeks_ago(count):
    return TODAY - rules.weeks(count)


class FakeFacts:
    """`history` maps a day to the state the flag changed to that day, unknown before the first one.

    `mentioned` holds names found in public code.
    """

    def __init__(self, since=None, history=None, mentioned=(), removal=None):
        self.matched_flags = []
        self.since, self.history, self.mentioned, self._removal = since, history or {}, set(mentioned), removal

    def matches(self, task):
        return self.matched_flags

    def public_since(self, platform, name):
        return self.since

    def state_at(self, flag_case, day):
        changes = [change for change in sorted(self.history) if change <= day]
        return self.history[changes[-1]] if changes else None

    def mentioned_in_code(self, name):
        return name in self.mentioned

    def removal(self, name, platform):
        return self._removal
