"""Offline assertions for the narrowly scoped internal TestFlight operation."""
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, call, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
import prepare_internal as internal


class InternalTests(unittest.TestCase):
    app = {"type": "apps", "id": "100", "attributes": {"bundleId": "org.example.test"}}
    build = {"type": "builds", "id": "test-id", "attributes": {
        "version": "12.2", "processingState": "VALID", "buildAudienceType": "INTERNAL_ONLY",
        "expired": False, "usesNonExemptEncryption": None,
    }}
    release = {"attributes": {"platform": "IOS", "version": "0.1.0"}}
    group = {"type": "betaGroups", "id": "group", "attributes": {
        "isInternalGroup": True, "name": "iPhone 0.1.0 (12.2)", "hasAccessToAllBuilds": False,
    }}
    pending = {"attributes": {"internalBuildState": "MISSING_EXPORT_COMPLIANCE"}}
    ready = {"attributes": {"internalBuildState": "READY_FOR_BETA_TESTING"}}

    def setUp(self):
        for name, value in (("prepare_internal.lookup", self.app), ("builtins.print", None)):
            mock = patch(name, return_value=value)
            mock.start()
            self.addCleanup(mock.stop)

    def test_validate_build_before_changes(self):
        api = Mock(side_effect=[[self.build], self.app, self.release])
        result = internal.resolve_build(api, "org.example.test", "0.1.0", "12.2")
        self.assertEqual(result, ("100", "test-id", None))
        self.assertEqual(api.call_args_list[0].kwargs["params"]["filter[app]"], "100")
        for rows, app, release in [
            ([], self.app, self.release), ([self.build, self.build], self.app, self.release),
            ([self.build], {**self.app, "id": "101"}, self.release),
            ([self.build], self.app, {"attributes": {"platform": "IOS", "version": "1.1.0"}}),
            *[([{**self.build, "attributes": {**self.build["attributes"], **change}}], self.app, self.release)
              for change in ({"version": "12.1"}, {"expired": True}, {"processingState": "INVALID"},
                             {"buildAudienceType": "APP_STORE_ELIGIBLE"})],
        ]:
            api = Mock(side_effect=[rows, app, release])
            with self.assertRaises(SystemExit):
                internal.resolve_build(api, "org.example.test", "0.1.0", "12.2")
            self.assertTrue(all(c.args[0] == "GET" for c in api.call_args_list))

    def test_one_attribute_and_readback(self):
        updated = {**self.build, "attributes": {"usesNonExemptEncryption": False}}
        api = Mock(side_effect=[self.pending, updated, updated, self.ready])
        internal.confirm_exemption(api, "test-id", None)
        self.assertEqual([c for c in api.call_args_list if c.args[0] != "GET"], [
            call("PATCH", "/builds/test-id", data={"type": "builds", "id": "test-id",
                                                   "attributes": {"usesNonExemptEncryption": False}})])
        again = Mock(side_effect=[updated, self.ready])
        internal.confirm_exemption(again, "test-id", False)
        self.assertTrue(all(c.args[0] == "GET" for c in again.call_args_list))

    def test_do_not_overwrite_a_declaration_or_unexpected_state(self):
        for answer in (True, None):
            api = Mock(return_value=self.ready)
            with self.assertRaises(SystemExit):
                internal.confirm_exemption(api, "test-id", answer)
            self.assertTrue(all(c.args[0] == "GET" for c in api.call_args_list))

    def test_holder_access_across_all_distribution_paths(self):
        address = "owner@example.invalid"
        holder = {"type": "betaTesters", "id": "holder", "attributes": {"email": address}}
        automatic = {**self.group, "id": "auto", "attributes": {
            "isInternalGroup": True, "hasAccessToAllBuilds": True}}
        other = {"type": "betaTesters", "id": "other"}
        api = Mock(side_effect=[[holder], [holder, other], [self.group], [automatic, self.group],
                                [], [holder], [holder]])
        internal.verify_audience(api, "100", "test-id", address, assigned=True)
        self.assertEqual(api.call_args_list[2].kwargs["params"]["filter[builds]"], "test-id")
        self.assertEqual(api.call_args_list[3].kwargs["params"]["filter[app]"], "100")
        self.assertEqual([x.args[1] for x in api.call_args_list[4:]], [
            "/builds/test-id/relationships/individualTesters",
            "/betaGroups/auto/relationships/betaTesters", "/betaGroups/group/relationships/betaTesters"])
        self.assertTrue(all(x.args[0] == "GET" for x in api.call_args_list))

    def test_other_testers_cannot_receive_an_exclusive_build(self):
        address = "owner@example.invalid"
        holder = {"type": "betaTesters", "id": "holder", "attributes": {"email": address}}
        other = {"type": "betaTesters", "id": "other"}
        automatic = {**self.group, "id": "auto", "attributes": {
            "isInternalGroup": True, "hasAccessToAllBuilds": True}}
        for assignments in (([other], [], []), ([], [other], []), ([], [], [other]),
                            ([], [], [holder, other])):
            api = Mock(side_effect=[[holder], [holder, other], [self.group], [automatic], *assignments])
            with self.assertRaises(SystemExit):
                internal.verify_audience(api, "100", "test-id", address)
            self.assertTrue(all(x.args[0] == "GET" for x in api.call_args_list))

    def test_empty_audience_allowed_only_before_assignment(self):
        api = Mock(side_effect=[[], []])
        internal.verify_audience(api, "100", "test-id", "holder@example.invalid")
        self.assertEqual(api.call_count, 2)
        with self.assertRaises(SystemExit):
            internal.verify_audience(Mock(side_effect=[[], []]), "100", "test-id",
                                     "holder@example.invalid", assigned=True)

    def test_app_exclusively_has_the_expected_tester(self):
        address = "owner@example.invalid"
        holder = {"type": "betaTesters", "id": "holder", "attributes": {"email": address}}
        api = Mock(side_effect=[[holder], [{"type": "betaTesters", "id": "holder"}]])
        internal.verify_audience(api, "100", "test-id", address, assigned=True)
        self.assertEqual(api.call_count, 2)
        self.assertEqual(api.call_args.kwargs["params"], {
            "filter[apps]": "100", "fields[betaTesters]": "state", "limit": 2})
        self.assertTrue(all(x.args[0] == "GET" for x in api.call_args_list))

    def test_scope_group_to_one_build(self):
        api = Mock(side_effect=[[], self.group, self.group, self.app, [], [], None, [self.build]])
        internal.prepare_group(api, "100", "test-id", self.group["attributes"]["name"])
        writes = [c for c in api.call_args_list if c.args[0] != "GET"]
        self.assertEqual(len(writes), 2)
        self.assertEqual(writes[0].kwargs["data"]["attributes"], self.group["attributes"])
        self.assertEqual(writes[1], call("POST", "/betaGroups/group/relationships/builds",
                                         data=[{"type": "builds", "id": "test-id"}]))

    def test_no_distribution_to_existing_testers_or_other_groups(self):
        for change, members in [({}, [{"type": "betaTesters"}]), ({"isInternalGroup": False}, []),
                                ({"publicLinkEnabled": True}, []), ({"hasAccessToAllBuilds": True}, [])]:
            group = {**self.group, "attributes": {**self.group["attributes"], **change}}
            api = Mock(side_effect=[[self.group], group, self.app, members, []])
            with self.assertRaises(SystemExit):
                internal.prepare_group(api, "100", "test-id", self.group["attributes"]["name"])
            self.assertTrue(all(c.args[0] == "GET" for c in api.call_args_list))
