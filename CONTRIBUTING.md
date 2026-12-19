# Contributing to Orim Island

Thanks for contributing to Orim Island!

## Branches & Versioning

- `main` tracks stable releases (`vX.Y.Z`).
- `beta` is the integration branch for active development and prereleases (`vX.Y.Z-beta.N`).
- Please open pull requests against `beta` unless fixing a critical issue on `main`.
- When landing meaningful changes on `beta`, bump the prerelease version with `./scripts/bump-beta-version.sh`.

## Local Development

### macOS (SwiftPM)

Requires macOS 14+ and Xcode / Swift 5.9+:

```bash
# Incremental Debug build (preferred during iteration)
swift build

# Targeted tests
swift test --filter HoverAndDisplaySettingsTests

# Full test suite
swift test
```

To preview local changes without colliding with `/Applications/Orim Island.app`, pass `--socket-path /tmp/orim-island-dev.sock` or use `./scripts/dev-hot-restart.sh`.

### Windows (.NET 8)

Requires Windows 10/11 and the .NET 8 SDK:

```powershell
cd windows
dotnet restore CodeIsland.Windows.sln
dotnet test CodeIsland.Core.Tests/CodeIsland.Core.Tests.csproj -c Release --no-restore
dotnet run --project CodeIsland.Windows.Smoke/CodeIsland.Windows.Smoke.csproj -c Release --no-restore
```

## Guidelines

- Keep all agent IPC local (Unix domain sockets on macOS, user-scoped named pipes on Windows) — no telemetry or cloud relays.
- Add or update targeted unit tests for behavioral changes.
- Preserve GPL-3.0 licensing and third-party notices in `docs/THIRD_PARTY_LICENSES.md`.
