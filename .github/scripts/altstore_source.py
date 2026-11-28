#!/usr/bin/env python3
"""Build or update the AltStore / SideStore source JSON for Moonshine.

The new version is read from the built app's Info.plist so the source always
matches what the IPA actually contains (AltStore rejects mismatches on
version, build number and privacy permissions). Versions already published in
the previous source are kept, newest first, up to --max-versions.
"""

import argparse
import json
import plistlib
from datetime import datetime, timezone
from pathlib import Path

SOURCE_IDENTIFIER = "eu.nicolasguilloux.moonshine.source"
TINT = "7B61FF"


def load_previous(path):
    if not path or not Path(path).is_file():
        return None
    try:
        return json.loads(Path(path).read_text())
    except (OSError, json.JSONDecodeError):
        return None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--info-plist", required=True)
    p.add_argument("--ipa", required=True)
    p.add_argument("--download-url", required=True)
    p.add_argument("--repo", required=True, help="owner/name")
    p.add_argument("--notes", default="", help="file holding the release notes")
    p.add_argument("--previous", help="previously published source JSON")
    p.add_argument("--output", required=True)
    p.add_argument("--max-versions", type=int, default=30, help="versions kept in the source")
    args = p.parse_args()

    with open(args.info_plist, "rb") as f:
        info = plistlib.load(f)

    bundle_id = info["CFBundleIdentifier"]
    repo_url = f"https://github.com/{args.repo}"
    raw = f"https://raw.githubusercontent.com/{args.repo}/HEAD"
    icon_url = f"{raw}/Limelight/Images.xcassets/AppIcon.appiconset/1024x%20icon.png"

    notes = Path(args.notes).read_text().strip() if args.notes and Path(args.notes).is_file() else ""

    version = {
        "version": info["CFBundleShortVersionString"],
        "buildVersion": str(info["CFBundleVersion"]),
        "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": notes or "Nouvelle version de Moonshine.",
        "downloadURL": args.download_url,
        "size": Path(args.ipa).stat().st_size,
        "minOSVersion": info.get("MinimumOSVersion", "15.0"),
    }

    # AltStore 2 checks that declared permissions match the app's Info.plist.
    privacy = {k: v for k, v in sorted(info.items()) if k.startswith("NS") and k.endswith("UsageDescription")}

    previous = load_previous(args.previous)
    old_versions = []
    if previous:
        for app in previous.get("apps", []):
            if app.get("bundleIdentifier") == bundle_id:
                old_versions = app.get("versions", [])
    old_versions = [
        v for v in old_versions
        if (v.get("version"), v.get("buildVersion")) != (version["version"], version["buildVersion"])
    ]

    source = {
        "name": "Moonshine",
        "identifier": SOURCE_IDENTIFIER,
        "subtitle": "Le streaming de jeux, pensé pour la manette.",
        "description": "Source officielle de Moonshine, un fork de Moonlight iOS avec une bibliothèque de jeux pilotable entièrement à la manette.",
        "iconURL": icon_url,
        "website": repo_url,
        "tintColor": TINT,
        "apps": [
            {
                "name": info.get("CFBundleDisplayName", "Moonshine"),
                "bundleIdentifier": bundle_id,
                "developerName": "Nicolas Guilloux",
                "subtitle": "Streaming de jeux depuis votre PC, à la manette.",
                "localizedDescription": (
                    "Moonshine est un fork de Moonlight pour iOS : streamez vos jeux depuis "
                    "Sunshine ou GeForce Experience, avec une interface de bibliothèque "
                    "pensée pour la manette et des jaquettes SteamGridDB."
                ),
                "iconURL": icon_url,
                "tintColor": TINT,
                "category": "entertainment",
                "screenshots": [],
                "versions": ([version] + old_versions)[: args.max_versions],
                "appPermissions": {"entitlements": [], "privacy": privacy},
            }
        ],
        "news": [],
    }

    Path(args.output).write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
