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
    confirm_exemption(api, build, answer)
    prepare_group(api, app, build, f"iPhone {version} ({number})")


if __name__ == "__main__":
    try:
        main(os.environ)
    except Exception:
        raise SystemExit("Unable to verify the Apple request. No response details published.") from None
