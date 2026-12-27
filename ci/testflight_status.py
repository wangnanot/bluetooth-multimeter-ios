"""Read processing and internal testing status without changing the App Store record."""
import os
import re
import time

from apple_app import PROJECT, apple, lookup, validate_target


BETA_STATES = {
    "PROCESSING", "PROCESSING_EXCEPTION", "MISSING_EXPORT_COMPLIANCE",
    "IN_EXPORT_COMPLIANCE_REVIEW", "READY_FOR_BETA_TESTING", "IN_BETA_TESTING", "EXPIRED",
}


def status(app_id, number):
    rows = apple("builds", "list", "--app-id", app_id, "--platform", "IOS",
                 "--build-version-number", number)
    if rows == []:
        return "NOT_VISIBLE"
    if not isinstance(rows, list) or len(rows) != 1 or not isinstance(rows[0], dict):
        raise SystemExit("Could not verify a unique TestFlight build.")
    row = rows[0]
    attrs = row.get("attributes")
    if not isinstance(attrs, dict) or attrs.get("version") != number or not row.get("id"):
        raise SystemExit("Unexpected TestFlight build returned.")
    processing = attrs.get("processingState")
    if processing in ("FAILED", "INVALID", "PROCESSING"):
        return processing
    if processing != "VALID":
        raise SystemExit("Unknown Apple processing status.")
    if attrs.get("buildAudienceType") != "INTERNAL_ONLY":
        raise SystemExit("Could not confirm an internal-only build.")
    if attrs.get("expired"):
        return "EXPIRED"
    detail = apple("builds", "beta-details", row["id"])
    state = detail.get("attributes", {}).get("internalBuildState") if isinstance(detail, dict) else None
    if state not in BETA_STATES:
        raise SystemExit("Unknown internal TestFlight status.")
    return state


def monitor(bundle, number, attempts=25):
    if not re.fullmatch(r"[0-9]{1,10}(?:\.[0-9]{1,10}){0,2}", number):
        raise SystemExit("Use the numeric build number printed by the upload workflow.")
    app = lookup("apps", bundle)
    if not app:
        raise SystemExit("No matching App Store Connect record is visible.")
    previous = None
    for i in range(attempts):
        state = status(app["id"], number)
        # Only publish known states. Do not log Apple responses, team data or resource IDs.
        if state != previous:
            print(f"Internal TestFlight build {number} status {state}", flush=True)
            previous = state
        if state in ("FAILED", "INVALID", "PROCESSING_EXCEPTION", "EXPIRED"):
            raise SystemExit("Apple did not make this build available for testing.")
        if state not in ("NOT_VISIBLE", "PROCESSING"):
            return
        if i + 1 < attempts:
            time.sleep(30)
    raise SystemExit("Processing not confirmed. Check this build again later without re-uploading.")


if __name__ == "__main__":
    monitor(validate_target(os.environ, PROJECT.read_text()), os.environ.get("STATUS_BUILD", ""))
