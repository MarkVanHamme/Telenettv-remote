#!/usr/bin/env python3
"""Voegt een build toe aan een externe TestFlight-groep en dient hem in voor beta-review.

Omgeving: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, BUILD_NUMBER, GROUP_NAME
"""
import os
import sys

from update_beta_info import call


def main() -> int:
    number = os.environ["BUILD_NUMBER"]
    group_name = os.environ["GROUP_NAME"]
    app_id = call("GET", "/apps", query={"filter[bundleId]": "be.telenetremote.app"})["data"][0]["id"]

    builds = call("GET", "/builds", query={"filter[app]": app_id, "filter[version]": number, "limit": 1})["data"]
    if not builds:
        print(f"Build {number} niet gevonden.")
        return 1
    build_id = builds[0]["id"]

    groups = call("GET", f"/apps/{app_id}/betaGroups", query={"limit": 50})["data"]
    group = next((g for g in groups if g["attributes"]["name"] == group_name), None)
    if group is None:
        print(f"Groep '{group_name}' niet gevonden.")
        return 1

    call("POST", f"/betaGroups/{group['id']}/relationships/builds",
         {"data": [{"type": "builds", "id": build_id}]})
    print(f"Build {number} toegevoegd aan groep '{group_name}'.")

    try:
        call("POST", "/betaAppReviewSubmissions", {"data": {
            "type": "betaAppReviewSubmissions",
            "relationships": {"build": {"data": {"type": "builds", "id": build_id}}},
        }})
        print(f"Build {number} ingediend voor beta-review.")
    except RuntimeError as err:
        print(f"Indienen voor beta-review mislukt: {err}")
        return 1

    detail = call("GET", f"/builds/{build_id}/buildBetaDetail")["data"]["attributes"]
    print(f"Status nu: intern={detail.get('internalBuildState')}, extern={detail.get('externalBuildState')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
