"""No Apple account or mail delivery is used by these tests."""
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, call, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
import invite_holder as holder


class HolderTests(unittest.TestCase):
    address = "owner@example.invalid"
    user = {"type": "users", "attributes": {"roles": ["ADMIN", "ACCOUNT_HOLDER"], "username": address}}
    member = {"type": "betaTesters", "id": "test-id"}
    tester = {**member, "attributes": {"email": address, "state": "INVITED"}}
    group = {"type": "betaGroups", "id": "group", "attributes": {
        "name": "iPhone 0.1.0 (12.2)", "isInternalGroup": True, "hasAccessToAllBuilds": False}}

    def setUp(self):
        for name in ("builtins.print", "invite_holder.time.sleep"):
            mock = patch(name)
            replacement = mock.start()
            self.addCleanup(mock.stop)
            if name == "builtins.print":
                self.output = replacement

    def test_unique_holder_only(self):
        self.assertEqual(holder.account_holder(Mock(return_value=[self.user])), self.address)
        for rows in ([], [self.user, self.user], [{"type": "users", "attributes": {
                "roles": ["ADMIN"], "username": self.address}}]):
            api = Mock(return_value=rows)
            with self.assertRaises(SystemExit):
                holder.account_holder(api)
            self.assertEqual(api.call_count, 1)
            self.assertEqual(api.call_args.kwargs["params"]["filter[roles]"], "ACCOUNT_HOLDER")

    def test_private_group_must_contain_one_matching_build(self):
        build = {"type": "builds", "id": "build"}
        for builds in ([], [build, build], [{"type": "builds", "id": "other"}]):
            api = Mock(side_effect=[[self.group], self.group, {"type": "apps", "id": "100"}, builds])
            with self.assertRaises(SystemExit):
                holder.private_group(api, "100", "build", self.group["attributes"]["name"])
            self.assertTrue(all(c.args[0] == "GET" for c in api.call_args_list))

    def test_new_tester_only_in_selected_group_and_no_email_in_logs(self):
        api = Mock(side_effect=[[], [], self.tester, [self.tester], [self.member]])
        holder.invite(api, "100", "group", self.address)
        self.assertEqual([c for c in api.call_args_list if c.args[0] == "POST"], [
            call("POST", "/betaTesters", data={"type": "betaTesters", "attributes": {"email": self.address},
                 "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": "group"}]}}})])
        self.assertNotIn(self.address, str(self.output.mock_calls))

    def test_existing_members_are_not_reinvited(self):
        for state in ("INVITED", "ACCEPTED", "INSTALLED"):
            tester = {**self.member, "attributes": {"state": state, "email": self.address}}
            api = Mock(side_effect=[[tester], [self.member], [tester], [self.member]])
            holder.invite(api, "100", "group", self.address)
            self.assertTrue(all(c.args[0] == "GET" for c in api.call_args_list))

    def test_ambiguous_tester_or_group_has_no_writes(self):
        other = {**self.member, "attributes": {"email": "someone@example.invalid"}}
        for responses in ([[other]], [[self.tester, self.tester]], [[], [other]],
                          [[self.tester], [{"type": "betaTesters", "id": "other-id"}]]):
            api = Mock(side_effect=responses)
            with self.assertRaises(SystemExit):
                holder.invite(api, "100", "group", self.address)
            self.assertTrue(all(c.args[0] == "GET" for c in api.call_args_list))

    def test_manual_invite_only_for_one_uninvited_account(self):
        pending = {**self.member, "attributes": {"email": self.address, "state": "NOT_INVITED"}}
        reads = [[pending], [self.member]] * 7
        blocked = Mock(side_effect=reads + [[pending, self.tester]])
        with self.assertRaises(SystemExit):
            holder.invite(blocked, "100", "group", self.address)
        self.assertTrue(all(c.args[0] == "GET" for c in blocked.call_args_list))
        api = Mock(side_effect=reads + [[pending], None, [self.tester], [self.member]])
        holder.invite(api, "100", "group", self.address)
        writes = [c for c in api.call_args_list if c.args[0] == "POST"]
        self.assertEqual(len(writes), 1)
        self.assertEqual(writes[0].kwargs["data"]["relationships"]["betaTester"]["data"], self.member)
