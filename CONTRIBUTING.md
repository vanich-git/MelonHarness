# Contributing to Melon Harness

Thanks for taking the time to help improve Melon Harness.

## Development setup

### macOS app

Requirements: macOS 14+, Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
cd "Melon Harness V2"
./Scripts/build.sh
./Scripts/ci.sh
```

`ci.sh` builds the universal app, starts the local mock API, runs the headless self-test and the browser self-test, then prints the results. Logs are written to `/tmp/melon-ci-selftest.log` and `/tmp/melon-ci-browser.log`.

### Linux app

Requirements: Node.js 20+ and npm.

```bash
cd "Linux version"
npm ci --ignore-scripts
npm test
```

`npm test` runs all Node unit, backend and renderer parity tests. To build packages:

```bash
npm run dist:linux
npm run release:linux
```

## Making changes

- Keep the macOS SwiftUI source as the reference for UI/UX parity. Linux changes should match macOS layouts, tokens, component sizes and SF Symbols; the only permitted material difference is Frosted Glass vs Liquid Glass.
- Update tests with behavior changes and keep `npm test` and the macOS self-test green.
- Do not commit API keys, tokens, `.env` files or signing keys. `Linux version/scripts/linux-manifest-signing-key.pem` is intentionally ignored.
- Keep release artifacts out of git; they belong to GitHub Releases.

## Pull requests

- Describe what changed and why, and list the checks you ran.
- Keep the scope focused; avoid unrelated reformatting.
- Link related issues when applicable.
- By contributing you agree that your contributions are licensed under the MIT License, and that you follow the [Code of Conduct](CODE_OF_CONDUCT.md).
