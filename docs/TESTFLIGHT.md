# TestFlight builds

Uses the `ship` tool from the sibling `musicbox` repo, with the App Store
Connect key its `.env` points to. Nothing secret lives in this repo. From the
repo root:

```sh
xcodegen generate
set -a; . ../musicbox/.env; set +a
SHIP=(../musicbox/Tools/ship --project "$PWD/TimingTrainer.xcodeproj")
"${SHIP[@]}" build --skip-preflight   # tests, archive, verify, export
"${SHIP[@]}" upload                   # send build/ship/export/*.ipa
"${SHIP[@]}" status                   # Apple's processing state
```

- `--skip-preflight` is needed because `ship` checks for Musicbox-only things
  (background audio, MusicKit). It also skips the uncommitted-changes check, so
  commit first. `ship ... doctor` still shows every row.
- The API key can't create signing profiles. If export fails with "Cloud signing
  permission error", export with the Xcode login instead, then `upload`:
  `xcodebuild -exportArchive -archivePath build/ship/TimingTrainer.xcarchive
  -exportOptionsPlist build/ship/ExportOptions.plist -exportPath
  build/ship/export -allowProvisioningUpdates`
- `ship` picks the next build number from App Store Connect. The version is
  `MARKETING_VERSION` in `project.yml`.
