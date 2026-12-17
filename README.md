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

A workflow runs once a day and keeps two files up to date, on the branch `data`:

- [swift-org-prebuilts.md](https://github.com/fireblade-engine/swift-syntax-prebuilts/blob/data/swift-org-prebuilts.md): which Swift release has a prebuilt for which swift-syntax
  version and platform, as a table.
- [swift-org-prebuilts.json](https://github.com/fireblade-engine/swift-syntax-prebuilts/blob/data/swift-org-prebuilts.json): one entry per prebuilt with the Swift release, the
  toolchain tag, the swift-syntax version, the platform, the links to the manifest and the archive, and the archive's
  SHA-256.

The JSON has a stable address for tools:
`https://raw.githubusercontent.com/fireblade-engine/swift-syntax-prebuilts/data/swift-org-prebuilts.json`

SwiftPM changed where it looks twice: Swift 6.1 uses one manifest for all 6.1 releases, Swift 6.2 one manifest per
release, Swift 6.3 and later one manifest per release and platform. The list covers all three.

## Our prebuilts

Each prebuilt is one [release](https://github.com/fireblade-engine/swift-syntax-prebuilts/releases), tagged
`<toolchain tag>-<platform>/swift-syntax/<swift-syntax version>`, for example
`swift-6.4.3-RELEASE-windows_x86_64/swift-syntax/604.0.0`. It holds the signed manifest and the archive, exactly as SwiftPM
expects them. Releases are immutable: a published prebuilt never changes, and a new Swift release or platform is a new
release.

Built so far: Swift 6.4.3 and 6.4.4 with swift-syntax 604.0.0, for Linux (`ubuntu_noble_x86_64`) and Windows
(`windows_x86_64`). They need Swift 6.3 or later.

## Use a prebuilt

SwiftPM takes a prebuilt from another address than swift.org with two options. Both are hidden from `--help` but part of
SwiftPM since 6.2:

```sh
swift build \
  --experimental-prebuilts-download-url https://github.com/fireblade-engine/swift-syntax-prebuilts/releases/download/<toolchain tag>-<platform> \
  --experimental-prebuilts-root-cert <path to root.cer>
```

- `<toolchain tag>` is what `swiftc -print-target-info` prints as `swiftCompilerTag`, such as `swift-6.4.3-RELEASE`.
- `<platform>` is SwiftPM's name of the host, such as `ubuntu_noble_x86_64` or `windows_x86_64`.
- `root.cer` is [certs/root.cer](certs/root.cer). Copy it into your repository: it is what SwiftPM checks the manifest's
  signature against.

Three rules:

1. **Pass the options to every `swift` command of a checkout, from the first one on** (`swift package resolve`,
   `swift build`, `swift test`). A lookup that fails is remembered in `.build/prebuilts`, and SwiftPM does not ask again
   until `.build` is deleted.
2. **Pass them only where a release exists.** The address replaces swift.org's. Without a matching release SwiftPM finds
   nothing and builds swift-syntax from source, also where swift.org would have had a prebuilt.
3. **The swift-syntax version must be the resolved one**, to the patch. Pin it (`exact:` or `Package.resolved`) if you
   need to stay on a version that has a prebuilt.

If anything does not match, the build still works: SwiftPM compiles swift-syntax from source, as without a prebuilt.

### macOS

Nothing to do with Xcode's toolchain: swift.org publishes prebuilts for it and SwiftPM finds them by default. Do not pass
the two options there (rule 2). This repository has no macOS prebuilts.

### Linux

```sh
tag=$(swiftc -print-target-info | jq -r .swiftCompilerTag)
swift build \
  --experimental-prebuilts-download-url "https://github.com/fireblade-engine/swift-syntax-prebuilts/releases/download/$tag-ubuntu_noble_x86_64" \
  --experimental-prebuilts-root-cert certs/root.cer
```

### Windows

```powershell
$tag = (swiftc -print-target-info | ConvertFrom-Json).swiftCompilerTag
swift build `
  --experimental-prebuilts-download-url "https://github.com/fireblade-engine/swift-syntax-prebuilts/releases/download/$tag-windows_x86_64" `
  --experimental-prebuilts-root-cert certs\root.cer
```

### Check that it worked

After a clean build, `.build/prebuilts/swift-syntax/<version>/` holds the manifest and the archive, and no swift-syntax
module was compiled:

```sh
swift build -v <the two options> 2>&1 | grep -c -- '-module-name SwiftSyntax'    # 0
```

`Scripts/verify-prebuilt.sh <swift-syntax version> <download url> <root.cer>` does this with a small package that has a
macro of its own.

## Build a prebuilt

The workflow [Build prebuilts](.github/workflows/build.yml) takes a Swift release and a swift-syntax version. On Linux and
Windows it builds swift-syntax the way SwiftPM's own `swift-build-prebuilts` tool does, signs the manifest, and proves
with a test package that SwiftPM uses the result. With `publish` it creates the releases and proves the download address
as well.

A prebuilt is built once: a run first looks for it in its release, then among the artifacts of earlier runs, and builds
only when both are missing.

The manifests are signed with a certificate of this repository. Its private key is a repository secret; the public
certificates are in [certs](certs).
