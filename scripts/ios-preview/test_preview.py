"""Offline checks for scripts/preview-ios-pr. Run with python3 -B scripts/ios-preview/test_preview.py."""

import contextlib
import hashlib
import io
import json
from pathlib import Path
import plistlib
import runpy
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch


HERE = Path(__file__).resolve().parent
PREVIEW = runpy.run_path(str(HERE.parent / "preview-ios-pr"))
find_build = PREVIEW["find_build"]
preview = PREVIEW["preview"]
download = PREVIEW["download"]


@unittest.skipUnless(Path("/usr/bin/aea").exists(), "Requires Apple's archive tool")
class ShortcutTests(unittest.TestCase):
    def test_signed_shortcut_contains_only_the_generated_launcher(self):
        # Check for drift without importing the Shortcut or sending it to Apple.
        generator = runpy.run_path(str(HERE / "build-shortcut.py"))
        shortcut = HERE.parents[1] / "Preview iOS PR.shortcut"
        data = shortcut.read_bytes()
        self.assertEqual(data[:4], b"AEA1")
        length = struct.unpack_from("<I", data, 8)[0]
        certificate = plistlib.loads(data[12:12 + length])["SigningCertificateChain"][0]
        key = subprocess.check_output(["openssl", "x509", "-inform", "der", "-noout", "-pubkey"],
                                      input=certificate)
        der = subprocess.check_output(["openssl", "pkey", "-pubin", "-outform", "der"], input=key)
        # The P-256 public key ends with the uncompressed 65-byte point.
        archive = subprocess.check_output(["/usr/bin/aea", "decrypt", "-i", shortcut,
                                           "-sign-pub-value", "hex:" + der[-65:].hex()])
        signed = plistlib.loads(archive[archive.index(b"bplist00"):])
        actions = signed["WFWorkflowActions"]
        self.assertEqual(len(actions), 1)
        actions[0]["WFWorkflowActionParameters"].pop("UUID", None)
        self.assertEqual(actions, generator["shortcut"]()["WFWorkflowActions"],
                         "Regenerate the signed Shortcut with scripts/ios-preview/build-shortcut.py")


class BuildTests(unittest.TestCase):
    def setUp(self):
        self.head = {"repo": {"full_name": PREVIEW["REPO"], "id": 1}, "sha": "abc"}
        self.pr = {"head": self.head, "state": "open", "draft": False}
        self.workflow = {
            "id": 90, "run_attempt": 2, "head_sha": "abc", "head_repository": {"id": 1},
            "pull_requests": [{"number": 42}], "status": "in_progress", "conclusion": None,
        }
        self.item = {"name": "ios-preview-pr-42", "expired": False}

    def lookup(self, *responses):
        api = Mock(side_effect=[self.pr, {"workflow_runs": [self.workflow]}, *responses])
        with patch.dict(find_build.__globals__, github=api):
            return find_build(42)

    def test_accepts_pr_links_and_rejects_other_repositories(self):
        parse = PREVIEW["pr_number"]
        self.assertEqual(parse("https://github.com/duckduckgo/apple-browsers/pull/42/files"), 42)
        with self.assertRaises(ValueError):
            parse("https://github.com/someone/apple-browsers/pull/42")
        self.head["repo"]["id"] = 2
        self.head["repo"]["full_name"] = "someone/apple-browsers"
        with self.assertRaisesRegex(ValueError, "this repository"):
            self.lookup()

    def test_does_not_fall_back_to_a_different_commit_or_pr(self):
        for overrides in [{"head_sha": "old"}, {"pull_requests": [{"number": 43}]},
                          {"head_repository": {"id": 2}}]:
            with patch.dict(self.workflow, overrides), self.assertRaisesRegex(ValueError, "No iOS UI test run"):
                self.lookup()

    def test_ready_before_ui_tests_finish(self):
        self.assertEqual(self.lookup({"artifacts": [self.item]}), self.item)

    def test_expired(self):
        self.item["expired"] = True
        with self.assertRaisesRegex(ValueError, "expired"):
            self.lookup({"artifacts": [self.item]})

    def test_reports_ci_state_without_downloading_full_build(self):
        for name, state, conclusion, message in [
            ("Build UI Tests", "queued", None, "queued"),
            ("Build UI Tests", "completed", "failure", "failure"),
            ("Build UI Tests", "completed", "skipped", "draft"),
            ("Package iOS preview", "in_progress", None, "in progress"),
            ("Package iOS preview", "completed", "cancelled", "cancelled"),
        ]:
            self.pr["draft"] = conclusion == "skipped"
            job = {"name": name, "status": state, "conclusion": conclusion}
            with self.subTest(job=job), self.assertRaisesRegex(ValueError, message):
                self.lookup({"artifacts": []}, {"jobs": [job]})

    def test_legacy_build_must_match_attempt(self):
        self.workflow.update(status="completed", conclusion="success")
        current = {"name": "ios-ui-tests-build-90-2", "expired": False}
        old = {"name": "ios-ui-tests-build-90-1", "expired": False}
        self.assertEqual(self.lookup({"artifacts": []}, {"jobs": []}, {"artifacts": [old, current]}), current)


class DownloadTests(unittest.TestCase):
    def test_progress_and_verification(self):
        payload = b"x" * (512 * 1024)
        item = {"name": "ios-preview-pr-42", "size_in_bytes": len(payload), "id": 1,
                "digest": "sha256:" + hashlib.sha256(payload).hexdigest()}
        with tempfile.TemporaryDirectory() as directory, patch.object(subprocess, "Popen") as popen:
            process = popen.return_value.__enter__.return_value
            process.wait.return_value = 0
            destination = Path(directory) / "artifact.zip"
            meter = io.StringIO()
            process.stdout = io.BytesIO(payload)
            with contextlib.redirect_stderr(meter), patch.object(meter, "isatty", return_value=True):
                download(item, destination)
            self.assertIn("50%", meter.getvalue())
            self.assertEqual(destination.read_bytes(), payload)
            process.stdout = io.BytesIO(b"y" * len(payload))
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                download(item, destination)


class SessionTests(unittest.TestCase):
    def test_cleanup_only_targets_our_device(self):
        for session, answer, failure, delete in [
            (True, "", None, True), (True, KeyboardInterrupt(), None, True),
            (True, "keep", None, False), (False, "", None, False), (False, "", OSError(), True),
        ]:
            simctl = Mock(return_value="NEW-DEVICE")
            with self.subTest(session=session, answer=answer, failure=failure), tempfile.TemporaryDirectory() as root:
                with patch.dict(preview.__globals__, SESSIONS=Path(root), simctl=simctl,
                                launch=Mock(side_effect=failure), download_app=Mock()), \
                        patch("builtins.input", side_effect=[answer]):
                    try:
                        preview(42, {}, "iPhone", {"identifier": "ios", "name": "iOS"},
                                Mock(session=session, internal=False))
                    except (OSError, KeyboardInterrupt) as error:
                        self.assertIs(error, failure or answer)
                commands = [c.args for c in simctl.call_args_list[1:]]
                self.assertEqual(commands, [("shutdown", "NEW-DEVICE"), ("delete", "NEW-DEVICE")] if delete else [])
                self.assertFalse(list(Path(root).iterdir()))

    def test_recovery_ignores_live_sessions_and_other_devices(self):
        recover = PREVIEW["recover_sessions"]
        with tempfile.TemporaryDirectory() as root:
            marker = Path(root) / "abandoned.session"
            marker.write_text("123")
            devices = {"devices": {"iOS": [{"udid": "abandoned", "name": "DDG PR #42"},
                                           {"udid": "other", "name": "DDG PR #43"}]}}
            remove = Mock()
            with patch.dict(recover.__globals__, SESSIONS=Path(root), remove_device=remove,
                            simctl=Mock(return_value=json.dumps(devices))), patch("os.kill") as probe:
                recover()
                remove.assert_not_called()
                probe.side_effect = ProcessLookupError()
                with patch("builtins.input", return_value="y"):
                    recover()
                remove.assert_called_once_with("abandoned")


if __name__ == "__main__":
    unittest.main()
