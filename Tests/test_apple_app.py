"""Exercise App ID registration and release guards without contacting Apple."""
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import call, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
import apple_app


class AppleAppTests(unittest.TestCase):
    bundle = "org.example.meter"
    record = {"id": "example", "attributes": {"identifier": bundle, "platform": "IOS"}}
    project = f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};\n" * 2
    env = dict(GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_REF="refs/heads/main",
               BUNDLE_ID=bundle, APP_STORE_CONNECT_ISSUER_ID="example",
               APP_STORE_CONNECT_KEY_IDENTIFIER="example", APP_STORE_CONNECT_PRIVATE_KEY="example")

    def setUp(self):
        # Simulated Apple responses must not appear to be real registrations in build logs.
        output = patch("builtins.print")
        output.start()
        self.addCleanup(output.stop)

    def test_manual_main_only(self):
        self.assertEqual(apple_app.validate_target(self.env, self.project), self.bundle)
        for change in ({"GITHUB_REF": "refs/tags/main"}, {"GITHUB_REF": "refs/heads/feature"},
                       {"GITHUB_EVENT_NAME": "push"}, {"GITHUB_EVENT_NAME": "pull_request"},
                       {"APP_STORE_CONNECT_PRIVATE_KEY": ""}, {"BUNDLE_ID": "org.example.*"}):
            with self.subTest(change=change), self.assertRaises(SystemExit):
                apple_app.validate_target({**self.env, **change}, self.project)

    def test_mismatched_project(self):
        with self.assertRaises(SystemExit):
            apple_app.validate_target(self.env, self.project.replace("meter", "other", 1))

    @patch("apple_app.apple")
    def test_register_then_verify(self, api):
        api.side_effect = [[], self.record, [self.record], []]
        apple_app.run("register", self.bundle)
        read = call("bundle-ids", "list", "--bundle-id-identifier", self.bundle, "--strict-match-identifier")
        create = call("bundle-ids", "create", self.bundle, "--platform", "IOS", "--name", "Bluetooth Multimeter iOS")
        app_read = call("apps", "list", "--bundle-id-identifier", self.bundle, "--strict-match-identifier")
        self.assertEqual(api.call_args_list, [read, create, read, app_read])

    @patch("apple_app.apple")
    def test_existing_id_is_reused(self, api):
        api.side_effect = [[self.record], [{"id": "example", "attributes": {"bundleId": self.bundle}}]]
        apple_app.run("register", self.bundle)
        self.assertEqual([c.args[:2] for c in api.call_args_list], [("bundle-ids", "list"), ("apps", "list")])

    @patch("apple_app.apple")
    def test_unexpected_id_never_creates(self, api):
        for result in (None, {}, [self.record, self.record], [{}],
                       [{"id": "test", "attributes": {"identifier": "other", "platform": "IOS"}}],
                       [{"id": "test", "attributes": {"identifier": self.bundle, "platform": "MAC_OS"}}]):
            api.reset_mock()
            api.return_value = result
            with self.subTest(result=result), self.assertRaises(SystemExit):
                apple_app.run("register", self.bundle)
            self.assertEqual(api.call_count, 1)

    @patch("apple_app.apple")
    def test_missing_confirmation_is_not_success(self, api):
        api.side_effect = [[], self.record, []]
        with self.assertRaises(SystemExit):
            apple_app.run("register", self.bundle)

    @patch("apple_app.apple")
    def test_verify_is_read_only_and_exact(self, api):
        for result in ([], [self.record], [{"id": "bad", "attributes": {"bundleId": self.bundle + ".other"}}]):
            api.return_value = result
            with self.assertRaises(SystemExit):
                apple_app.run("verify", self.bundle)
        api.return_value = [{"id": "example", "attributes": {"bundleId": self.bundle}}]
        apple_app.run("verify", self.bundle)
        for c in api.call_args_list:
            self.assertEqual(c.args[:2], ("apps", "list"))

    @patch("apple_app.apple")
    def test_cloud_signing_preflight_and_upload(self, api):
        env = dict(CREATE_SIGNING="true", UPLOAD_TESTFLIGHT="false", CHECK_SIGNING="true")
        row = {"id": "example", "attributes": {**self.record["attributes"], "seedId": "ABCD123456"}}
        app = {"id": "example", "attributes": {"bundleId": self.bundle}}
        with tempfile.TemporaryDirectory() as directory:
            dest = Path(directory) / "export.plist"
            api.side_effect = [[row], []]
            apple_app.prepare_signing(env, self.bundle, dest)
            options = plistlib.loads(dest.read_bytes())
            self.assertEqual(options["teamID"], "ABCD123456")
            self.assertEqual(options["signingStyle"], "automatic")
            self.assertEqual(options["destination"], "export")
            self.assertIs(options["testFlightInternalTestingOnly"], True)
            self.assertNotIn("provisioningProfiles", options)
            dest.unlink()
            upload = dict(env, UPLOAD_TESTFLIGHT="true", CHECK_SIGNING="false")
            for update, data in [
                (upload, [[row], []]), (upload, [[]]),
                (env, [[self.record], []]), (dict(env, CREATE_SIGNING="false"), [[row], []]),
                (dict(env, UPLOAD_TESTFLIGHT="true"), []), (dict(env, CHECK_SIGNING="false"), []),
            ]:
                api.side_effect = data
                with self.subTest(update=update), self.assertRaises(SystemExit):
                    apple_app.prepare_signing(update, self.bundle, dest)
                self.assertFalse(dest.exists())
            api.side_effect = [[row], [app]]
            apple_app.prepare_signing(upload, self.bundle, dest)
            self.assertEqual(plistlib.loads(dest.read_bytes()), options)
            dest.unlink()
            api.side_effect = [[row], [app]]
            apple_app.prepare_signing(dict(upload, CERTIFICATE_PRIVATE_KEY="example"), self.bundle, dest)
            self.assertFalse(dest.exists())
        self.assertTrue(all(c.args[1] == "list" for c in api.call_args_list))

    @patch.dict(os.environ, {"CERTIFICATE_PRIVATE_KEY": "private-test-value"})
    @patch("apple_app.subprocess.run")
    def test_cli_failures_do_not_disclose_credentials(self, run):
        for code in (0, 1):
            run.return_value = subprocess.CompletedProcess([], code, b"private-test-value", b"private-test-value")
            with self.assertRaises(SystemExit) as error:
                apple_app.apple("apps", "list")
            self.assertNotIn("private-test-value", str(error.exception))
            self.assertNotIn("CERTIFICATE_PRIVATE_KEY", run.call_args.kwargs["env"])
            self.assertIn("--disable-jwt-cache", run.call_args.args[0])


if __name__ == "__main__":
    unittest.main()
