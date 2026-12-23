import datetime
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import remote_config
from registry_test_support import TODAY
from remote_config import RemoteState


class RemoteConfigTests(unittest.TestCase):
    def test_reads_states_rollouts_and_missing_entries(self):
        config = {"features": {"aiChat": {"state": "enabled", "features": {
            "full": {"state": "enabled"},
            "half": {"state": "enabled", "rollout": {"steps": [{"percent": 10}, {"percent": 50}]}},
            "done": {"state": "enabled", "rollout": {"steps": [{"percent": 10}, {"percent": 50}, {"percent": 100}]}},
        }}}}

        self.assertEqual(remote_config.remote_state(config, ("aiChat", "full")), RemoteState("enabled", "enabled"))
        self.assertTrue(remote_config.remote_state(config, ("aiChat", "half")).partial)
        self.assertFalse(remote_config.remote_state(config, ("aiChat", "done")).partial)
        self.assertEqual(remote_config.remote_state(config, ("aiChat", "missing")), RemoteState("enabled", None))
        self.assertEqual(remote_config.remote_state(config, ("other", "x")), RemoteState(None, None))

    def test_strips_comments_but_not_urls(self):
        text = '{\n  // note\n  "url": "https://example.com/a", /* block */ "list": [1, 2,],\n}'

        self.assertEqual(remote_config.json.loads(remote_config.strip_json_comments(text)),
                         {"url": "https://example.com/a", "list": [1, 2]})

    def test_platform_override_replaces_top_level_keys_whole(self):
        base = {"state": "enabled", "features": {"sub": {"state": "disabled"}, "other": {"state": "enabled"}}}

        built = remote_config.build_feature(base, {"features": {"sub": {"state": "enabled"}}})

        self.assertEqual(built, {"state": "enabled", "features": {"sub": {"state": "enabled"}}})
        self.assertEqual(remote_config.build_feature(None, {"state": "internal"}), {"state": "internal"})
        self.assertIsNone(remote_config.build_feature({"features": {}}, None))


class PrivacyConfigHistoryTests(unittest.TestCase):
    LAYOUTS = {
        "single override file": ("aiChat", {
            "features/ai-chat.json": '{"state": "enabled", "features": {"sub": {"state": "disabled"}}}',
            "overrides/ios-override.json": '{"features": {"aiChat": {"features": {"sub": {"state": "enabled"}}}}}',
        }),
        "one jsonc file per feature": ("iOSBrowserConfig", {
            "features/iOS-browser-config.jsonc": '{"state": "enabled", "features": {"sub": {"state": "disabled"}}}',
            "overrides/ios-override.jsonc": '{"unprotectedTemporary": []}',
            "overrides/ios/iOS-browser-config.jsonc": '{\n  // note\n  "features": {"sub": {"state": "enabled"}}\n}',
        }),
    }

    def commit_config(self, repo, files, timestamp):
        for path, text in files.items():
            Path(repo, path).parent.mkdir(parents=True, exist_ok=True)
            Path(repo, path).write_text(text)
        subprocess.run(["git", "-C", repo, "add", "-A"], check=True)
        subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q",
                        "--no-gpg-sign", "-m", "config"],
                       check=True, env={**os.environ, "GIT_COMMITTER_DATE": timestamp})

    def test_reads_both_override_layouts_at_the_end_of_the_utc_day(self):
        for layout, (feature_key, files) in self.LAYOUTS.items():
            with self.subTest(layout), tempfile.TemporaryDirectory() as repo:
                subprocess.run(["git", "-C", repo, "init", "-q"], check=True)
                self.commit_config(repo, files, "2026-07-14T23:59:59Z")
                overrides = {path: "{}" for path in files if path.startswith("overrides/")}
                self.commit_config(repo, overrides, "2026-07-15T00:00:00Z")

                history = remote_config.PrivacyConfigHistory(repo)
                key = (feature_key, "sub")
                self.assertEqual(history.state_at("iOS", key, datetime.date(2026, 7, 14)),
                                 RemoteState("enabled", "enabled"))
                self.assertEqual(history.state_at("iOS", key, datetime.date(2026, 7, 15)),
                                 RemoteState("enabled", "disabled"))

    def test_unavailable_override_is_unknown_until_the_blob_can_be_read(self):
        with tempfile.TemporaryDirectory() as repo:
            subprocess.run(["git", "-C", repo, "init", "-q"], check=True)
            self.commit_config(repo, {
                "features/chat.json": '{"state":"enabled","features":{"sub":{"state":"disabled"}}}',
                "overrides/ios/chat.json": '{"features":{"sub":{"state":"enabled"}}}',
            }, "2026-01-01T00:00:00Z")
            # Simulate an unavailable object in the workflow's partial clone.
            blob = subprocess.check_output(["git", "-C", repo, "rev-parse", "HEAD:overrides/ios/chat.json"],
                                           text=True).strip()
            path = Path(repo, ".git", "objects", blob[:2], blob[2:])
            unavailable = path.rename(Path(repo, "unavailable"))
            history = remote_config.PrivacyConfigHistory(repo)

            self.assertIsNone(history.state_at("iOS", ("chat", "sub"), TODAY))
            unavailable.rename(path)
            self.assertEqual(history.state_at("iOS", ("chat", "sub"), TODAY), RemoteState("enabled", "enabled"))
