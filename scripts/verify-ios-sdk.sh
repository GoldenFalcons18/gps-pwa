#!/usr/bin/env bash
set -euo pipefail
toolchain=$(xcodebuild -version)
sdk=$(xcrun --sdk iphoneos --show-sdk-version)
printf '%s\niOS SDK: %s\n' "$toolchain" "$sdk"
if [[ "$toolchain" != "Xcode 27"* || "${sdk%%.*}" != "27" ]]; then
    echo "Expected Xcode 27 with the iOS 27 SDK; check the selected developer directory." >&2
    exit 1
fi
