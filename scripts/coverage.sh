#!/bin/sh
# Runs the unit tests with coverage and writes coverage/lcov.info for
# diff-cover. Sources/devevents-xcode (the composition root) is not in any
# test bundle, so it does not appear in the report.
set -eu

cd "$(dirname "$0")/.."

swift test --enable-code-coverage "$@"

BIN_PATH=$(swift build --show-bin-path)
PROFDATA="$BIN_PATH/codecov/default.profdata"
IGNORE='(\.build|Tests)/'

# Recent SwiftPM builds one bundle per test target; older ones a single
# <package>PackageTests bundle. Pass every bundle binary to llvm-cov.
set --
for bundle in "$BIN_PATH"/*.xctest; do
  name=$(basename "$bundle" .xctest)
  if [ $# -eq 0 ]; then
    set -- "$bundle/Contents/MacOS/$name"
  else
    set -- "$@" -object "$bundle/Contents/MacOS/$name"
  fi
done

mkdir -p coverage
xcrun llvm-cov export -format=lcov -instr-profile "$PROFDATA" -ignore-filename-regex="$IGNORE" "$@" \
  >coverage/lcov.info
xcrun llvm-cov report -instr-profile "$PROFDATA" -ignore-filename-regex="$IGNORE" "$@"
