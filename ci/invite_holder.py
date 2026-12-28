"""Invite just the Apple account holder to an existing single-build internal group."""
import os
import time

from apple_app import PROJECT, validate_target
from prepare_internal import (account_holder, apple_api, beta_state, identifier, parse_target,
                              require, resolve_build, verified_group_path, verify_audience)


def private_group(api, app, build, name):
    groups = api("GET", "/betaGroups", params={"filter[app]": app, "filter[name]": name, "limit": 2})
    require(len(groups) == 1, "Expected one existing internal group.")
    path = verified_group_path(api, app, groups[0], name)
    builds = api("GET", path + "/relationships/builds", params={"limit": 2})
    require(len(builds) == 1 and identifier(builds[0], "builds") == build,
            "Internal group does not match this build.")
    print("Verified single-build private group.", flush=True)
    return identifier(groups[0], "betaGroups")


def find_tester(api, address, app=None):
    params = {"filter[email]": address, "fields[betaTesters]": "email,state", "limit": 2}
    if app:
        params["filter[apps]"] = app
    rows = api("GET", "/betaTesters", params=params)
    if rows == []:
        return None
    require(len(rows) == 1 and rows[0]["attributes"].get("email", "").casefold() == address.casefold(),
            "Could not verify the tester identity.")
    identifier(rows[0], "betaTesters")
    require(rows[0]["attributes"].get("state") != "REVOKED", "Tester access was revoked.")
    return rows[0]


def invite(api, app, group, address):
    path = f"/betaGroups/{group}/relationships/betaTesters"
    print("Checking for an existing TestFlight invitation.", flush=True)
    existing = find_tester(api, address)
    members = api("GET", path, params={"limit": 2})
    if members == []:
        if existing:
            print("Adding the verified tester to the private group.", flush=True)
            api("POST", path, data=[{"type": "betaTesters", "id": existing["id"]}])
        else:
            print("Adding the account holder to the private group.", flush=True)
            api("POST", "/betaTesters", data={
                "type": "betaTesters", "attributes": {"email": address},
                "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group}]}},
            })
    else:
        require(existing and len(members) == 1 and identifier(members[0], "betaTesters") == existing["id"],
                "The group already contains a different tester.")
        print("Account holder already in group.", flush=True)

    # Apple normally sends the invitation on group assignment. Wait for the
    # app-specific state before considering a single targeted invitation.
    for attempt in range(10):
        if attempt:
            time.sleep(5)
        tester = find_tester(api, address, app)
        members = api("GET", path, params={"limit": 2})
        if not tester or not members:
            continue
        require(len(members) == 1 and identifier(members[0], "betaTesters") == tester["id"],
                "Could not verify account holder membership.")
        state = tester["attributes"].get("state")
        if state in ("INVITED", "ACCEPTED", "INSTALLED"):
            print(f"Verified account holder membership and TestFlight state {state}.", flush=True)
            return
        if state == "NOT_INVITED" and attempt == 5:
            # Never risk notifying other testers if the service sends app-wide invitations.
            recipients = api("GET", "/betaTesters", params={"filter[apps]": app, "limit": 2,
                                                            "fields[betaTesters]": "state"})
            require(len(recipients) == 1 and identifier(recipients[0], "betaTesters") == tester["id"]
                    and recipients[0]["attributes"].get("state") == "NOT_INVITED",
                    "Cannot confirm a single uninvited recipient.")
            print("Requesting one account holder invitation.", flush=True)
            api("POST", "/betaTesterInvitations", data={"type": "betaTesterInvitations", "relationships": {
                "app": {"data": {"type": "apps", "id": app}},
                "betaTester": {"data": {"type": "betaTesters", "id": tester["id"]}},
            }})
    raise SystemExit("Invitation not yet verified by Apple.")


def main(env):
    bundle = validate_target(env, PROJECT.read_text())
    version, number = parse_target(env.get("INVITE_HOLDER", ""))
    api = apple_api(env)
    app, build, answer = resolve_build(api, bundle, version, number)
    require(answer is False and beta_state(api, build) in ("READY_FOR_BETA_TESTING", "IN_BETA_TESTING"),
            "The approved internal build is not ready.")
    group = private_group(api, app, build, f"iPhone {version} ({number})")
    address = account_holder(api)
    verify_audience(api, app, build, address)
    invite(api, app, group, address)
    verify_audience(api, app, build, address, assigned=True)
    print(f"Internal testing state {beta_state(api, build)}", flush=True)


if __name__ == "__main__":
    try:
        main(os.environ)
    except Exception:
        raise SystemExit("Apple invitation request could not be verified. No private details published.") from None
