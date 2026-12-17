#!/usr/bin/env bash
# Proves that SwiftPM uses a prebuilt from <download url>: builds a small package with a macro of its own and fails
# when any swift-syntax module is compiled or the macro does not expand.
#
#   verify-prebuilt.sh <swift-syntax version> <download url> <root cert .cer>
#
# <download url> is what goes into --experimental-prebuilts-download-url, e.g. file:///path/to/out or
# https://github.com/<owner>/<repo>/releases/download. Requires swift.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }
[ $# -eq 3 ] || die "usage: verify-prebuilt.sh <swift-syntax version> <download url> <root cert>"
SYNTAX=$1; URL=$2
ROOT=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")

WORK=$(mktemp -d "${TMPDIR:-/tmp}/verify.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/pkg/Sources/ProbeMacros" "$WORK/pkg/Sources/Probe"
cd "$WORK/pkg"
cat >Package.swift <<EOF
// swift-tools-version: 5.9
import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "Probe",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "$SYNTAX")],
    targets: [
        .macro(name: "ProbeMacros", dependencies: [
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
        ]),
        .executableTarget(name: "Probe", dependencies: ["ProbeMacros"]),
    ]
)
EOF
cat >Sources/ProbeMacros/ProbeMacros.swift <<'EOF'
import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public struct StringifyMacro: ExpressionMacro {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax,
        in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        guard let argument = node.arguments.first?.expression else {
            throw MacroExpansionErrorMessage("#stringify needs one argument")
        }
        return "(\(argument), \(literal: argument.description))"
    }
}

@main
struct ProbePlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [StringifyMacro.self]
}
EOF
cat >Sources/Probe/main.swift <<'EOF'
@freestanding(expression)
macro stringify<T>(_ value: T) -> (T, String) = #externalMacro(module: "ProbeMacros", type: "StringifyMacro")

let (value, source) = #stringify(1 + 2)
print("probe: \(value) = \(source)")
EOF

# An own cache folder: a prebuilt cached by an earlier build must not hide a broken download.
FLAGS=(--cache-path "$WORK/cache" --experimental-prebuilts-download-url "$URL" --experimental-prebuilts-root-cert "$ROOT")
start=$(date +%s)
swift build -v "${FLAGS[@]}" >"$WORK/build.log" 2>&1 || { tail -40 "$WORK/build.log"; die "the build failed"; }
echo "build with the prebuilt: $(($(date +%s) - start)) s"
echo "prebuilt files SwiftPM fetched:"; find .build/prebuilts -maxdepth 3 -type f | sed 's/^/  /'
compiled=$({ grep -o -- '-module-name Swift[A-Za-z0-9_]*' "$WORK/build.log" || true; } | sort -u | sed 's/-module-name //' | tr '\n' ' ')
[ -z "$compiled" ] || die "swift-syntax was compiled from source: $compiled"
echo "swift-syntax modules compiled: 0"
output=$(swift run "${FLAGS[@]}" Probe 2>/dev/null | tr -d '\r' | tail -1)
[ "$output" = "probe: 3 = 1 + 2" ] || die "unexpected program output: '$output'"
echo "$output"
