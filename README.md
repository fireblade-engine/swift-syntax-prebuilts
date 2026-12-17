# swift-syntax-prebuilts

Prebuilt [swift-syntax](https://github.com/swiftlang/swift-syntax) for Swift macros, in the format SwiftPM itself uses,
for the toolchains swift.org publishes none for.

## Why

SwiftPM downloads a prebuilt swift-syntax for macro targets, so a package that uses macros does not compile swift-syntax
(`--enable-experimental-prebuilts`, on by default). The prebuilt is looked up for the exact toolchain, platform and
swift-syntax version. When swift.org has none for that combination, SwiftPM builds swift-syntax from source without any
message, which costs minutes on every clean build.

swift.org does not publish prebuilts for every release. As of 2026-12-17, Swift 6.4.2, 6.4.3 and 6.4.4 have none on any
platform.

## Which prebuilts does swift.org have?

`Scripts/list-swift-syntax-prebuilts.sh` asks swift.org for every combination of Swift release, swift-syntax version and
platform and prints the result. It needs `bash`, `curl` and `jq`.

```sh
Scripts/list-swift-syntax-prebuilts.sh                      # everything, as a table
Scripts/list-swift-syntax-prebuilts.sh --swift 6.4.3        # one Swift release
Scripts/list-swift-syntax-prebuilts.sh --local              # the toolchain installed here (macOS)
Scripts/list-swift-syntax-prebuilts.sh --check --swift 6.4.3 --syntax 604.0.0 --platform windows_x86_64
```

`--check` exits with 1 when a combination has no prebuilt, so a build script can decide what to do. `--help` lists all
options.

## The current list

A workflow runs once a day and keeps two files up to date:

- [data/swift-org-prebuilts.md](data/swift-org-prebuilts.md): which Swift release has a prebuilt for which swift-syntax
  version and platform, as a table.
- [data/swift-org-prebuilts.json](data/swift-org-prebuilts.json): one entry per prebuilt with the Swift release, the
  toolchain tag, the swift-syntax version, the platform, the links to the manifest and the archive, and the archive's
  SHA-256.

The JSON has a stable address for tools:
`https://raw.githubusercontent.com/fireblade-engine/swift-syntax-prebuilts/main/data/swift-org-prebuilts.json`

SwiftPM changed where it looks twice: Swift 6.1 uses one manifest for all 6.1 releases, Swift 6.2 one manifest per
release, Swift 6.3 and later one manifest per release and platform. The list covers all three.

## Status

This repository is being set up. Building and publishing the prebuilts is not in place yet.
