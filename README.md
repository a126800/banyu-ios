# Banyu iOS - 0.13.0 (build 40)

Source and resources from the user-supplied redesigned Banyu archive.

## Build an IPA with GitHub Actions

Push to main or manually run the Build iPhone IPA workflow.

The workflow generates the Xcode project using XcodeGen, builds an arm64 Release app for iPhone/iPad, validates its bundled assets, and uploads PocketCompanion.ipa in the PocketCompanion-IPA artifact. It then runs the original audio smoke tests, simulator render checks, and unit/UI tests.

This preserves the original unsigned build configuration (CODE_SIGNING_ALLOWED=NO). No Apple developer certificate or provisioning profile is included. Sign the IPA using your own signing tool or developer account before installing it on a device. This is not an App Store or TestFlight export.

## Local build on macOS

    brew install xcodegen
    xcodegen generate --spec project.yml
    xcodebuild -project PocketCompanion.xcodeproj -scheme PocketCompanion -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build

Minimum iOS version: 15.0. Existing model, artwork and third-party notices remain in their resource directories.

Desktop bridge setup is documented in dsh-bridge/README.md. Keep personal connection settings, certificates and credentials outside the repository.
