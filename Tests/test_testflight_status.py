"""Offline checks for read-only TestFlight monitoring."""
import sys
import unittest
from pathlib import Path
from unittest.mock import call, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
import testflight_status as tf


class TestFlightStatusTests(unittest.TestCase):
    bundle = "org.example.meter"
    build = {"id": "test-build", "attributes": {
        "version": "12.1", "processingState": "VALID", "buildAudienceType": "INTERNAL_ONLY",
    }}

    def setUp(self):
        self.api = self.mock("testflight_status.apple")
        self.lookup = self.mock("testflight_status.lookup", return_value={"id": "test-app"})
        self.sleep = self.mock("testflight_status.time.sleep")
        self.output = self.mock("builtins.print")

    def mock(self, name, **kwargs):
        p = patch(name, **kwargs)
        self.addCleanup(p.stop)
        return p.start()

    def test_read_only_exact_build(self):
        self.api.side_effect = [[], [self.build], {"attributes": {"internalBuildState": "IN_BETA_TESTING"}}]
        tf.monitor(self.bundle, "12.1")
        self.lookup.assert_called_once_with("apps", self.bundle)
        request = call("builds", "list", "--app-id", "test-app", "--platform", "IOS",
                       "--build-version-number", "12.1")
        self.assertEqual(self.api.call_args_list,
                         [request, request, call("builds", "beta-details", "test-build")])
        self.sleep.assert_called_once_with(30)
        self.output.assert_called_with("Internal TestFlight build 12.1 status IN_BETA_TESTING", flush=True)

    def test_report_compliance_without_modifying_it(self):
        self.api.side_effect = [[self.build], {"attributes": {"internalBuildState": "MISSING_EXPORT_COMPLIANCE"}}]
        tf.monitor(self.bundle, "12.1")
        self.assertEqual(self.api.call_count, 2)
        self.output.assert_called_once_with("Internal TestFlight build 12.1 status MISSING_EXPORT_COMPLIANCE",
                                            flush=True)

    def test_reject_ambiguous_or_unavailable_build(self):
        for rows in ([], [self.build, self.build], [{}], [{"id": "test", "attributes": {"version": "12.2"}}],
                     [{"id": "test", "attributes": {"version": "12.1", "processingState": "FAILED"}}],
                     [{"id": "test", "attributes": {"version": "12.1", "processingState": "VALID",
                                                    "buildAudienceType": "APP_STORE_ELIGIBLE"}}]):
            self.api.return_value = rows
            with self.subTest(rows=rows), self.assertRaises(SystemExit):
                tf.monitor(self.bundle, "12.1", attempts=1)

    def test_untrusted_input_and_response(self):
        for number in ("", "--help", "12.1\n", "1.2.x"):
            with self.subTest(number=number), self.assertRaises(SystemExit):
                tf.monitor(self.bundle, number)
        self.lookup.assert_not_called()
        self.api.side_effect = [[self.build], {"attributes": {"internalBuildState": "private-test-value"}}]
        with self.assertRaises(SystemExit) as error:
            tf.monitor(self.bundle, "12.1")
        self.assertNotIn("private-test-value", str(error.exception))
        self.output.assert_not_called()
