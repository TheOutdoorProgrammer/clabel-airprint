import calendar
import hashlib
import os
import plistlib
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def verify_bundle(bundle, identifier, expected_profile, team, version, signing_identity):
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    profile = plistlib.loads(subprocess.check_output(
        ["security", "cms", "-D", "-i", bundle / "embedded.mobileprovision"],
    ))
    entitlements = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--xml", "--entitlements", "-", bundle], stderr=subprocess.DEVNULL,
    ))
    require(info["CFBundleIdentifier"] == identifier, f"{identifier}: wrong bundle ID")
    require(info["CFBundleVersion"] == version, f"{identifier}: wrong build number")
    require(profile["UUID"] == expected_profile, f"{identifier}: unexpected profile")
    require(profile["TeamIdentifier"] == [team], f"{identifier}: wrong profile team")
    require(calendar.timegm(profile["ExpirationDate"].utctimetuple()) > time.time(),
            f"{identifier}: expired profile")
    require(not profile.get("ProvisionsAllDevices"), f"{identifier}: enterprise profile")
    profile_entitlements = profile["Entitlements"]
    require(profile_entitlements["application-identifier"] == f"{team}.{identifier}",
            f"{identifier}: profile does not authorize the bundle")
    require(not profile_entitlements.get("get-task-allow"),
            f"{identifier}: development profile")
    with tempfile.TemporaryDirectory() as temp_dir:
        prefix = Path(temp_dir) / "signing"
        subprocess.run(
            ["codesign", "-d", f"--extract-certificates={prefix}", bundle],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        signer = prefix.with_name("signing0").read_bytes()
    require(hashlib.sha1(signer).hexdigest().upper() == signing_identity.upper(),
            f"{identifier}: wrong signing certificate")
    require(signer in profile["DeveloperCertificates"],
            f"{identifier}: profile does not include the signing certificate")
    require(entitlements["application-identifier"] == f"{team}.{identifier}",
            f"{identifier}: wrong application entitlement")
    require(entitlements["com.apple.developer.team-identifier"] == team,
            f"{identifier}: wrong signing team")
    require(not entitlements.get("get-task-allow"), f"{identifier}: development signature")
    allowed_entitlements = {
        "application-identifier", "com.apple.developer.team-identifier",
        "keychain-access-groups", "get-task-allow",
    }
    require(entitlements.keys() <= allowed_entitlements,
            f"{identifier}: unexpected signed entitlements")
    return set(profile.get("ProvisionedDevices", []))


def main():
    app = Path(sys.argv[1])
    extension = app / "PlugIns" / "LabelPrintShare.appex"
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    team = os.environ["LABELPRINT_SIGNING_TEAM"]
    version = os.environ["LABELPRINT_BUILD_NUMBER"]
    identity = os.environ["LABELPRINT_SIGNING_IDENTITY"]
    app_profile = os.environ["LABELPRINT_APP_PROFILE_UUID"]
    share_profile = os.environ["LABELPRINT_SHARE_PROFILE_UUID"]
    require(app_profile != share_profile, "The app and extension require distinct profiles")
    app_devices = verify_bundle(
        app, "com.nerdswhofish.labelprint", app_profile, team, version, identity,
    )
    share_devices = verify_bundle(
        extension, "com.nerdswhofish.labelprint.share", share_profile, team, version, identity,
    )
    require(app_devices and app_devices == share_devices,
            "The app and extension must cover the same registered devices")
    print(f"Verified build {version} and both Ad Hoc profiles for {len(app_devices)} devices")


if __name__ == "__main__":
    main()
