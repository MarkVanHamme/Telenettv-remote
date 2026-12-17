#!/usr/bin/env python3
"""Toont de laatste builds in App Store Connect met hun verwerkings- en TestFlight-status."""
import sys

from update_beta_info import call


def main() -> int:
    apps = call("GET", "/apps", query={"filter[bundleId]": "be.telenetremote.app"})["data"]
    if not apps:
        print("App niet gevonden.")
        return 1
    app_id = apps[0]["id"]
    builds = call("GET", "/builds", query={
        "filter[app]": app_id, "sort": "-uploadedDate", "limit": 5,
        "include": "buildBetaDetail,preReleaseVersion",
    })
    included = {(i["type"], i["id"]): i["attributes"] for i in builds.get("included", [])}
    for build in builds["data"]:
        a = build["attributes"]
        rel = build["relationships"]
        detail = included.get(("buildBetaDetails", (rel["buildBetaDetail"].get("data") or {}).get("id")))
        if detail is None:
            detail = call("GET", f"/builds/{build['id']}/buildBetaDetail")["data"]["attributes"]
        version = included.get(("preReleaseVersions", (rel["preReleaseVersion"].get("data") or {}).get("id")), {})
        print(f"Build {version.get('version', '?')} ({a['version']}): verwerking={a['processingState']}, "
              f"geüpload={a['uploadedDate']}, verlopen={a['expired']}, "
              f"intern={detail.get('internalBuildState')}, extern={detail.get('externalBuildState')}, "
              f"encryptie-vraag={a.get('usesNonExemptEncryption')}")
    groups = call("GET", f"/apps/{app_id}/betaGroups", query={"limit": 20})["data"]
    for g in groups:
        ga = g["attributes"]
        print(f"Groep '{ga['name']}': intern={ga.get('isInternalGroup')}, "
              f"automatisch nieuwe builds={ga.get('hasAccessToAllBuilds')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
