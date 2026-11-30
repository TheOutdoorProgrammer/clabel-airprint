# Ad Hoc release

Run the [Safari share integration test](../README.md#safari-integration-test) before signing. It verifies the workflow up to Print Options without submitting a job.

Use Xcode, XcodeGen, Python 3, and a registered Apple Developer team. Register the explicit identifiers `com.nerdswhofish.labelprint` and `com.nerdswhofish.labelprint.share` with Apple's defaults. Use the [Quill Apple signing action](https://github.com/NerdsWhoFish/quill/tree/main/apple-signing) pinned to a reviewed commit, or create equivalent Ad Hoc profiles in Certificates, Identifiers & Profiles. Both profiles must cover the same registered devices and use the same existing Apple Distribution certificate.

Install the profiles in Xcode and make the Distribution identity available in a temporary keychain. On a shared Mac, preserve the default keychain and unrelated search-list entries. Remove the temporary keychain and only the profile files added for this release once the archive is verified.

Export these variables from a protected shell before running the archive script.

| Variable | Value |
| --- | --- |
| `LABELPRINT_BUILD_NUMBER` | Positive integer greater than the latest published build |
| `LABELPRINT_SIGNING_TEAM` | Apple Developer team ID |
| `LABELPRINT_SIGNING_IDENTITY` | SHA-1 fingerprint of the Apple Distribution certificate |
| `LABELPRINT_SIGNING_KEYCHAIN` | Path to the temporary keychain |
| `LABELPRINT_APP_PROFILE` | Ad Hoc profile name for the app |
| `LABELPRINT_APP_PROFILE_UUID` | UUID of that profile |
| `LABELPRINT_SHARE_PROFILE` | Ad Hoc profile name for the extension |
| `LABELPRINT_SHARE_PROFILE_UUID` | UUID of that profile |

Choose a new directory outside the checkout. The archive, logs, profile metadata, and IPA are private release artifacts.

```sh
bash ios/release/archive.sh /path/to/private/labelprint-build
```

The script verifies the signed application and embedded share extension, checks both exact profiles, and prints a SHA-256 checksum for the IPA. Use an authenticated Fledge session to inspect and publish the verified IPA after reviewing the test results.

```sh
fledge inspect /path/to/private/labelprint-build/export/LabelPrint.ipa
fledge upload /path/to/private/labelprint-build/export/LabelPrint.ipa
```

Open the install URL printed by Fledge in Safari on a registered device. Fledge credentials and the distribution host belong in the protected release environment. Keep signed artifacts, signing profiles and keychains outside the checkout.
