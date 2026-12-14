# scripts

- `ci.sh`: everything CI checks (xcodegen, SlingCore tests, app tests on a throwaway simulator, unsigned device build). Uses `buildq` when it is on PATH. Env: `SIM_NAME`, `SIM_TYPE`, `DERIVED_DATA_PATH`, `XCODE_JOBS`, `PARALLEL_TESTING_ENABLED` (default NO).
- `testflight.sh`: Release archive and signed export to `build/testflight/export`. `--upload` sends it to TestFlight (coordinator only). Needs `~/.appstoreconnect/key.env`.
- `ExportOptions.plist`: export settings used by `testflight.sh`.
