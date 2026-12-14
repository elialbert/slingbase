---
id: 0001
title: Scaffold the app, SlingCore package and CI
owner: claude-sonnet (worker slingbase-0001)
depends-on: none
model: sonnet
branch: task/0001-scaffold
---

# 0001 — Scaffold

## Goal

An empty but real project every later ticket builds on: the app target, the
`SlingCore` engine package, the CI script and the GitHub Actions workflow.

## Scope

1. **Xcode project via XcodeGen** (`project.yml`, like commandcenter-ios; the
   mini has `/opt/homebrew/bin/xcodegen`). The `.xcodeproj` stays untracked.
   App target `Slingbase`, bundle id `com.elialbert.slingbase`, display name
   `slingbase`, iOS 27.0 deployment target, iPhone only, portrait + landscape,
   Swift 6 language mode with strict concurrency. Team id may be left for
   automatic signing; don't commit provisioning files.
2. **App**: SwiftUI `App` whose single view hosts a SpriteKit scene
   (`SpriteView`). Opens straight into a dark scene with one softly glowing
   star in the centre. No menus, no launch-screen text. Status bar hidden.
3. **`SlingCore/`**: a local Swift package (swift-tools 6.x, platforms iOS 27 /
   macOS 26 so `swift test` runs on the Mac), library `SlingCore`, linked by
   the app via `project.yml`. Contains a trivial `Vec2` (Double x/y with
   `+ - *`, dot, length) and a Swift Testing test for it. Imports Foundation
   at most.
4. **Unit test target** `SlingbaseTests` (Swift Testing) with one test that
   the app can construct its scene.
5. **`scripts/ci.sh`**: `xcodegen generate`; `swift test --package-path
   SlingCore`; `xcodebuild test` of the app on a throwaway iPhone simulator
   (created and deleted by the script, like commandcenter-ios's `ci.sh`);
   `xcodebuild build` for `generic/platform=iOS` with
   `CODE_SIGNING_ALLOWED=NO`. Wrap heavy steps in `buildq` **when `buildq` is
   on PATH** (the mini) and run them directly otherwise (GitHub runners).
   Pick the newest available iPhone simulator type if the default isn't there.
6. **GitHub Actions** `.github/workflows/ci.yml`: workflow `ci`, on
   `pull_request` and `push` to `main`, one job with **`name: ci`** (that is
   the required-check name the coordinator gates on), on a GitHub-hosted
   macOS runner (`macos-26` or the newest macOS image; public repo, so free).
   Select the newest Xcode on the image (`sudo xcode-select` is fine in CI),
   `brew install xcodegen`, then run `scripts/ci.sh`. Cache SwiftPM if cheap.
   If the hosted image lacks the iOS 27 SDK, lower the deployment target to
   what it has and say so in the report.
7. **`scripts/testflight.sh`** + `scripts/ExportOptions.plist`, adapted from
   commandcenter-ios's (branch `task/testflight` in that repo, ~/Projects/commandcenter-ios
   on the mini after its PR #23 merges; the coordinator can paste it into your
   brief): Release archive of `Slingbase` for `generic/platform=iOS` through
   `guirun buildq`, automatic signing with `-allowProvisioningUpdates` and the
   App Store Connect API key from `~/.appstoreconnect/key.env` (ASC_KEY_PATH,
   ASC_KEY_ID, ASC_ISSUER_ID; never in the repo), BUILD_NUMBER defaulting to
   UTC `yyyymmddHHMM`, export a signed .ipa; `--upload` re-exports with
   `destination=upload`. Same team id as commandcenter-ios. Drop the
   Config/Local.xcconfig bits (slingbase has no server). **Do not run
   `--upload`**: the coordinator uploads after merge. Running it without
   `--upload` to prove the archive/export works is welcome but optional (it
   needs Sara's GUI session via guirun); say in the report whether you did.
   Add a short `scripts/README.md` listing the scripts.
8. App icon: none yet (a later ticket).

## Acceptance criteria

- `scripts/ci.sh` passes on the mini from a fresh clone.
- The GitHub Actions run on the task branch is green, and its check is named `ci`.
- The app launches in the simulator to a dark scene with a glowing star.
- `SlingCore` has no UIKit/SwiftUI/SpriteKit imports.
- `scripts/testflight.sh` exists, uses no checked-in keys, and passes
  `bash -n`; it was never run with `--upload`.

## Test plan

- `swift test --package-path SlingCore` (Vec2 test).
- `SlingbaseTests` scene-construction test.
- Simulator screenshot of the launch screen; put its path in the report.

## Dependencies

None. Everything else depends on this.
