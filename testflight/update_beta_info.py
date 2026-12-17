#!/usr/bin/env python3
"""Vult de TestFlight-gegevens in via de App Store Connect API.

- Testinformatie van de app (beschrijving, feedback-adres, URL's) per taal
- Gegevens voor Apple's beta-review (contact, notities)
- "Wat te testen" bij de build met het opgegeven buildnummer

Omgeving:
  ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH   API-sleutel (verplicht)
  BUILD_NUMBER                              buildnummer om "Wat te testen" bij te zetten (optioneel)
  CHANGES                                   wat er nieuw is in deze build (optioneel)
  BETA_FEEDBACK_EMAIL                       adres voor feedback van testers (optioneel)
  BETA_CONTACT_FIRST_NAME, BETA_CONTACT_LAST_NAME,
  BETA_CONTACT_EMAIL, BETA_CONTACT_PHONE    contact voor Apple's beta-review (optioneel)

Lege waarden worden overgeslagen, zodat wat je in App Store Connect zelf invulde blijft staan.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com/v1"
HERE = Path(__file__).resolve().parent
# Talen waarvoor we altijd testinformatie zetten (naast de primaire taal van de app).
EXTRA_LOCALES = ["nl-NL", "fr-FR", "en-US"]


def token() -> str:
    key = Path(os.environ["ASC_KEY_PATH"]).read_text()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"},
        key,
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def call(method: str, path: str, body: dict | None = None, query: dict | None = None) -> dict:
    url = API + path
    if query:
        url += "?" + urllib.parse.urlencode(query)
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", f"Bearer {token()}")
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as err:
        detail = err.read().decode(errors="replace")
        raise RuntimeError(f"{method} {path} → {err.code}: {detail}") from None


def clean(attrs: dict) -> dict:
    return {k: v for k, v in attrs.items() if v not in (None, "")}


def texts_for(locale: str, info: dict) -> dict:
    lang = locale.split("-")[0]
    return info["localizations"].get(lang) or info["localizations"]["en"]


def update_app_info(app_id: str, primary: str, info: dict) -> None:
    existing = {
        item["attributes"]["locale"]: item["id"]
        for item in call("GET", f"/apps/{app_id}/betaAppLocalizations", query={"limit": 50})["data"]
    }
    for locale in dict.fromkeys([primary, *EXTRA_LOCALES]):
        attrs = clean({
            "description": texts_for(locale, info)["description"],
            "feedbackEmail": os.environ.get("BETA_FEEDBACK_EMAIL"),
            "marketingUrl": info.get("marketingUrl"),
            "privacyPolicyUrl": info.get("privacyPolicyUrl"),
        })
        try:
            if locale in existing:
                call("PATCH", f"/betaAppLocalizations/{existing[locale]}",
                     {"data": {"type": "betaAppLocalizations", "id": existing[locale], "attributes": attrs}})
            else:
                call("POST", "/betaAppLocalizations",
                     {"data": {"type": "betaAppLocalizations", "attributes": {"locale": locale, **attrs},
                               "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})
            print(f"Testinformatie ({locale}) bijgewerkt.")
        except RuntimeError as err:
            if locale == primary:
                raise
            print(f"::warning::Testinformatie voor {locale} overgeslagen: {err}")


def update_review_detail(app_id: str, info: dict) -> None:
    detail = call("GET", f"/apps/{app_id}/betaAppReviewDetail")["data"]
    contact_fields = {
        "contactFirstName": "BETA_CONTACT_FIRST_NAME",
        "contactLastName": "BETA_CONTACT_LAST_NAME",
        "contactEmail": "BETA_CONTACT_EMAIL",
        "contactPhone": "BETA_CONTACT_PHONE",
    }
    # Apple aanvaardt de review-gegevens enkel met volledige contactgegevens: neem wat al
    # in App Store Connect staat en vul aan met de GitHub-variabelen.
    current = detail.get("attributes") or {}
    attrs = {field: os.environ.get(var) or current.get(field) for field, var in contact_fields.items()}
    missing = [var for field, var in contact_fields.items() if not attrs[field]]
    if missing:
        print("::notice::Notities voor de beta-review niet ingevuld: contactgegevens ontbreken. "
              "Vul ze één keer in App Store Connect in (TestFlight → Testinformatie) of zet de "
              f"GitHub-variabelen {', '.join(missing)}.")
        return
    attrs.update(clean({"notes": info.get("reviewNotes")}))
    attrs["demoAccountRequired"] = False
    call("PATCH", f"/betaAppReviewDetails/{detail['id']}",
         {"data": {"type": "betaAppReviewDetails", "id": detail["id"], "attributes": attrs}})
    print("Gegevens voor de beta-review bijgewerkt.")


def find_build(app_id: str, number: str, wait_minutes: int = 45) -> dict | None:
    deadline = time.time() + wait_minutes * 60
    while True:
        builds = call("GET", "/builds", query={"filter[app]": app_id, "filter[version]": number, "limit": 1})["data"]
        if builds:
            return builds[0]
        if time.time() > deadline:
            return None
        print(f"Build {number} nog niet zichtbaar in App Store Connect, even wachten…")
        time.sleep(30)


def update_build_notes(app_id: str, primary: str, number: str, info: dict) -> None:
    build = find_build(app_id, number)
    if not build:
        print(f"::warning::Build {number} niet gevonden; 'Wat te testen' niet ingevuld.")
        return
    changes = os.environ.get("CHANGES", "").strip()
    existing = {
        item["attributes"]["locale"]: item["id"]
        for item in call("GET", f"/builds/{build['id']}/betaBuildLocalizations", query={"limit": 50})["data"]
    }
    for locale in dict.fromkeys([primary, *existing]):
        base = texts_for(locale, info)["whatToTest"]
        heading = {"nl": "Nieuw in deze build:", "fr": "Nouveau dans cette version :"}.get(locale[:2], "New in this build:")
        whats_new = f"{heading}\n{changes}\n\n{base}" if changes else base
        attrs = {"whatsNew": whats_new[:4000]}
        if locale in existing:
            call("PATCH", f"/betaBuildLocalizations/{existing[locale]}",
                 {"data": {"type": "betaBuildLocalizations", "id": existing[locale], "attributes": attrs}})
        else:
            call("POST", "/betaBuildLocalizations",
                 {"data": {"type": "betaBuildLocalizations", "attributes": {"locale": locale, **attrs},
                           "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
        print(f"'Wat te testen' ({locale}) bij build {number} ingevuld.")


def main() -> int:
    info = json.loads((HERE / "beta-info.json").read_text())
    apps = call("GET", "/apps", query={"filter[bundleId]": info["bundleId"]})["data"]
    if not apps:
        print(f"::error::Geen app met bundle-ID {info['bundleId']} in App Store Connect.")
        return 1
    app = apps[0]
    primary = app["attributes"]["primaryLocale"]
    print(f"App: {app['attributes']['name']} ({app['id']}), primaire taal {primary}")

    update_app_info(app["id"], primary, info)
    update_review_detail(app["id"], info)
    if os.environ.get("BUILD_NUMBER"):
        update_build_notes(app["id"], primary, os.environ["BUILD_NUMBER"], info)
    return 0


if __name__ == "__main__":
    sys.exit(main())
