---
id: 0007
title: App icon (unblocks TestFlight)
owner: claude-sonnet (worker slingbase-0007)
depends-on: 0001
model: sonnet
branch: task/0007-app-icon
---

# 0007 — App icon

## Goal

TestFlight export fails: "Missing required icon file ... 120x120" and
"Missing Info.plist value CFBundleIconName". Add an app icon so
`scripts/testflight.sh` exports and uploads.

## Scope

- `Slingbase/Assets.xcassets/AppIcon.appiconset` with one 1024×1024 PNG
  (single-size universal icon; no alpha channel), plus dark/tinted variants
  only if trivial.
- Wire it in `project.yml` (`ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`,
  asset catalog in sources) so the built Info.plist has `CFBundleIconName`.
- Placeholder art in the vision's style (owner-may-flip): near-black
  background, one luminous star with a thin elliptical orbit arc and a small
  body on it. Generate it with a script checked in under `scripts/` (e.g.
  Swift + CoreGraphics run on the mini, or Python+Pillow), so it's
  reproducible. No text, no third-party art.

## Acceptance

- `scripts/ci.sh` passes.
- `scripts/testflight.sh` (WITHOUT `--upload`) archives and exports
  `Slingbase.ipa` with no icon errors; note the result in the report.
- The built app's Info.plist contains `CFBundleIconName = AppIcon`.

## Test plan

Local ci.sh, dry-run testflight.sh, `plutil -p` on the built Info.plist.
Workers never pass `--upload`.
