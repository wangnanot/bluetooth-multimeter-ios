"""Apply a confirmed encryption answer to one internal iOS build. Never invite testers."""
import os
import re
import time

from apple_app import PROJECT, lookup, validate_target
from testflight_status import BETA_STATES


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def apple_api(env):
    # Import only in the protected job. The ordinary iOS test job has no API credentials.
    import requests
    from codemagic.apple.app_store_connect.api_client import AppStoreConnectApiClient

    client = AppStoreConnectApiClient(
        env["APP_STORE_CONNECT_KEY_IDENTIFIER"], env["APP_STORE_CONNECT_ISSUER_ID"],
        env["APP_STORE_CONNECT_PRIVATE_KEY"], enable_jwt_cache=False,
    )

    def request(method, path, *, params=None, data=None):
        response = requests.request(
            method, client.API_URL + path, headers=client.generate_auth_headers(),
            params=params, json={"data": data} if data is not None else None,
            timeout=(10, 40), allow_redirects=False,
        )
        # The repository is public. Never print headers, paths, response bodies or Apple IDs.
        require(response.status_code in (200, 201, 204),
                f"Apple {method} returned HTTP {response.status_code}.")
        return None if response.status_code == 204 else response.json()["data"]

    return request


def identifier(row, kind):
    require(row.get("type") == kind and re.fullmatch(r"[A-Za-z0-9-]+", row.get("id", "")),
            "Invalid Apple resource.")
    return row["id"]


def account_holder(api):
    print("Checking the Apple account holder.", flush=True)
    users = api("GET", "/users", params={
        "filter[roles]": "ACCOUNT_HOLDER", "fields[users]": "username,roles", "limit": 2,
    })
    require(len(users) == 1 and users[0].get("type") == "users"
            and "ACCOUNT_HOLDER" in users[0]["attributes"].get("roles", []),
            "No unique Apple account holder.")
    address = users[0]["attributes"].get("username")
    require(isinstance(address, str) and re.fullmatch(r"[^,\s@]+@[^,\s@]+\.[^,\s@]+", address),
            "The account holder does not have a usable email address.")
    print("Verified one account holder.", flush=True)
    return address


def verify_audience(api, app, build, address, *, assigned=False):
    """Verify the whole app's tester pool, narrowing to the build for shared apps."""
    print("Checking the app tester list.", flush=True)
    account = api("GET", "/betaTesters", params={
        "filter[email]": address, "fields[betaTesters]": "email,state", "limit": 2,
    })
    require(len(account) <= 1 and (not account or
            account[0]["attributes"]["email"].casefold() == address.casefold()),
            "Unverified tester identity.")
    holder = identifier(account[0], "betaTesters") if account else None
    # A single matching tester for the entire app also covers automatic groups.
    # Do not request addresses for other testers. Two results distinguish a shared app.
    testers = api("GET", "/betaTesters", params={
        "filter[apps]": app, "fields[betaTesters]": "state", "limit": 2,
    })
    require(isinstance(testers, list), "Missing tester list.")
    if len(testers) <= 1 and (not testers or identifier(testers[0], "betaTesters") == holder):
        audience = {holder} if testers else set()
        if testers:
            print("Verified the account holder is the only tester of this app.", flush=True)
    else:
        audience = build_testers(api, app, build)
    require(not audience or audience == {holder}, "Another tester may access this build.")
    if assigned:
        require(audience == {holder}, "Waiting for Apple to confirm build access.")
        print("Verified only the account holder can test this build.", flush=True)
    else:
        print("Verified no other testers have build access.", flush=True)


def build_testers(api, app, build):
    """Existing testers on unrelated builds must not prevent a private distribution."""
    print("Checking per-build and automatic group memberships.", flush=True)
    fields = {"limit": 200}
    groups = set()
    for linked in (True, False):
        selector = {"filter[builds]": build} if linked else {"filter[app]": app}
        rows = api("GET", "/betaGroups", params={**fields, **selector})
        require(isinstance(rows, list) and len(rows) < fields["limit"], "Incomplete group listing.")
        for row in rows:
            attrs = row["attributes"]
            if not linked and (attrs.get("isInternalGroup") is False or
                               attrs.get("hasAccessToAllBuilds") is False):
                continue
            require(attrs.get("isInternalGroup") is True and not attrs.get("publicLinkEnabled"),
                    "Unexpected distribution group.")
            groups.add(identifier(row, "betaGroups"))
    paths = [f"/builds/{build}/relationships/individualTesters"]
    paths.extend(f"/betaGroups/{group}/relationships/betaTesters" for group in sorted(groups))
    audience = set()
    for path in paths:
        members = api("GET", path, params={"limit": 2})
        require(isinstance(members, list) and len(members) <= 1,
                "More than one tester may access the build.")
        audience.update(identifier(row, "betaTesters") for row in members)
    return audience


def resolve_build(api, bundle, version, number):
    app = lookup("apps", bundle)
    require(app and app["id"].isdigit(), "Matching App Store Connect app not found.")
    rows = api("GET", "/builds", params={
        "filter[app]": app["id"], "filter[preReleaseVersion.platform]": "IOS",
        "filter[preReleaseVersion.version]": version, "filter[version]": number, "limit": 2,
    })
    require(len(rows) == 1, "Expected one matching iOS build.")
    build = identifier(rows[0], "builds")
    attrs = rows[0]["attributes"]
    require(attrs.get("version") == number and attrs.get("expired") is False
            and attrs.get("processingState") == "VALID" and attrs.get("buildAudienceType") == "INTERNAL_ONLY",
            "Build is not a valid unexpired internal build.")
    linked = api("GET", f"/builds/{build}/app", params={"fields[apps]": "bundleId"})
    release = api("GET", f"/builds/{build}/preReleaseVersion")["attributes"]
    require(identifier(linked, "apps") == app["id"] and linked["attributes"].get("bundleId") == bundle
            and release.get("version") == version and release.get("platform") == "IOS",
            "Incorrect app, platform or release version.")
    print("Verified app, iOS release, build and internal-only audience.", flush=True)
    return app["id"], build, attrs.get("usesNonExemptEncryption")


def beta_state(api, build):
    state = api("GET", f"/builds/{build}/buildBetaDetail")["attributes"]["internalBuildState"]
    require(state in BETA_STATES, "Unexpected internal testing state.")
    return state


def confirm_exemption(api, build, answer):
    path = f"/builds/{build}"
    if answer is None:
        require(beta_state(api, build) == "MISSING_EXPORT_COMPLIANCE",
                "Expected a pending export declaration.")
        print("Submitting the build-specific encryption answer.", flush=True)
        api("PATCH", path, data={"type": "builds", "id": build,
                                 "attributes": {"usesNonExemptEncryption": False}})
    else:
        require(answer is False, "Will not overwrite an existing non-exempt declaration.")
    for attempt in range(13):
        row = api("GET", path)
        require(identifier(row, "builds") == build, "Unexpected build during verification.")
        value = row["attributes"].get("usesNonExemptEncryption")
        require(value is None or value is False, "Declaration differs from the confirmed answer.")
        state = beta_state(api, build)
        if attempt == 0:
            print(f"Internal testing state {state}", flush=True)
        if value is False and state in {"READY_FOR_BETA_TESTING", "IN_BETA_TESTING"}:
            print(f"Verified usesNonExemptEncryption=false and {state}.", flush=True)
            return
        if state not in {"PROCESSING", "MISSING_EXPORT_COMPLIANCE", "READY_FOR_BETA_TESTING",
                         "IN_BETA_TESTING"} or attempt == 12:
            raise SystemExit(f"Internal testing is not confirmed. Apple state {state}.")
        time.sleep(5)


def verified_group_path(api, app, group, name):
    path = "/betaGroups/" + identifier(group, "betaGroups")
    attrs = api("GET", path)["attributes"]
    require(attrs.get("name") == name and attrs.get("isInternalGroup") is True
            and attrs.get("hasAccessToAllBuilds") is False and not attrs.get("publicLinkEnabled")
            and identifier(api("GET", path + "/app"), "apps") == app, "Group is not private and app-specific.")
    return path


def prepare_group(api, app, build, name):
    print("Checking the private internal group.", flush=True)
    groups = api("GET", "/betaGroups", params={"filter[app]": app, "filter[name]": name, "limit": 2})
    require(len(groups) <= 1, "Ambiguous internal group.")
    if not groups:
        print("Creating a private, manually managed internal group.", flush=True)
        group = api("POST", "/betaGroups", data={
            "type": "betaGroups",
            "attributes": {"name": name, "isInternalGroup": True, "hasAccessToAllBuilds": False},
            "relationships": {"app": {"data": {"type": "apps", "id": app}}},
        })
    else:
        group = groups[0]
    path = verified_group_path(api, app, group, name)
    members = api("GET", path + "/relationships/betaTesters", params={"limit": 1})
    require(isinstance(members, list), "Unable to verify group membership.")
    endpoint = path + "/relationships/builds"
    expected = [{"type": "builds", "id": build}]
    linked = api("GET", endpoint, params={"limit": 2})
    if linked == []:
        require(members == [], "Will not distribute to an occupied group.")
        print("Linking this build to the empty internal group.", flush=True)
        api("POST", endpoint, data=expected)
        linked = api("GET", endpoint, params={"limit": 2})
    require(len(linked) == 1 and identifier(linked[0], "builds") == build,
            "Could not verify a single matching group build.")
    print("Verified private internal group and exact build.", flush=True)
    print("Group has testers." if members else "Group has no testers.", flush=True)


def parse_target(target):
    match = re.fullmatch(r"([0-9]{1,10}(?:\.[0-9]{1,10}){0,2})/([0-9]{1,10}(?:\.[0-9]{1,10}){0,2})", target)
    require(match, "Enter one exact numeric version/build pair.")
    return match.groups()


def main(env):
    bundle = validate_target(env, PROJECT.read_text())
    version, number = parse_target(env.get("PREPARE_INTERNAL", ""))
    api = apple_api(env)
    app, build, answer = resolve_build(api, bundle, version, number)
    verify_audience(api, app, build, account_holder(api))
    confirm_exemption(api, build, answer)
    prepare_group(api, app, build, f"iPhone {version} ({number})")


if __name__ == "__main__":
    try:
        main(os.environ)
    except Exception:
        raise SystemExit("Unable to verify the Apple request. No response details published.") from None
