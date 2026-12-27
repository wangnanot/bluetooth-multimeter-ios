"""Offline checks for the release gate. No signing identity or Apple account is used."""
import datetime
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
from export_options import export_options


class ExportOptionsTests(unittest.TestCase):
    bundle = "org.example.meter"

    def setUp(self):
        self.profile = {
            "ApplicationIdentifierPrefix": ["PREFIX"],
            "TeamIdentifier": ["TEAM"],
            "Platform": ["iOS"],
            "Entitlements": {
                "application-identifier": "PREFIX." + self.bundle,
                "com.apple.developer.team-identifier": "TEAM",
                "get-task-allow": False,
            },
            "ExpirationDate": datetime.datetime(2099, 1, 1),
            "UUID": "7E2488BA-B87C-4D47-9187-E976F2DF1771",
        }

    def test_internal_only(self):
        settings = export_options(self.profile, self.bundle)
        self.assertEqual(settings["method"], "app-store-connect")
        self.assertIs(settings["testFlightInternalTestingOnly"], True)
        self.assertIs(settings["manageAppVersionAndBuildNumber"], False)
        self.assertEqual(settings["provisioningProfiles"], {self.bundle: self.profile["UUID"]})

    def test_mismatched_bundle(self):
        with self.assertRaises(ValueError):
            export_options(self.profile, self.bundle + ".other")

    def test_incompatible_profiles(self):
        for field, value in [
            ("ExpirationDate", datetime.datetime(2000, 1, 1)), ("Platform", ["tvOS"]),
            ("TeamIdentifier", ["OTHER"]), ("UUID", "../invalid"),
            ("ProvisionedDevices", ["Test device"]), ("ProvisionsAllDevices", True),
        ]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                export_options({**self.profile, field: value}, self.bundle)

    def test_forbid_debug(self):
        self.profile["Entitlements"]["get-task-allow"] = True
        with self.assertRaises(ValueError):
            export_options(self.profile, self.bundle)


if __name__ == "__main__":
    unittest.main()
