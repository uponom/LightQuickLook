#!/bin/bash
# Run using bash. The same driver can benchmark an archived historical tree.
set -euo pipefail
[[ $# -ge 3 ]] || { echo "Usage: bash $0 SOURCE_TREE BUILD_DIRECTORY FILE [FILE ...]" >&2; exit 2; }
source_tree="$(cd "$1" && pwd -P)"
mkdir -p "$2"
benchmark_build="$(cd "$2" && pwd -P)"
shift 2
driver="$(cd "$(dirname "$0")" && pwd -P)/PreviewScrollBenchmark.swift"
if [[ "${BENCHMARK_RUN_ONLY:-0}" != 1 ]]; then
  xcrun swiftc -O -whole-module-optimization -swift-version 6 -target arm64-apple-macos26.0 \
    -parse-as-library -emit-library -static -emit-module -module-name LightQuickLookCore \
    -emit-module-path "$benchmark_build/LightQuickLookCore.swiftmodule" \
    "$source_tree"/LightQuickLookCore/*.swift -o "$benchmark_build/libLightQuickLookCore.a"
  xcrun swiftc -O -whole-module-optimization -swift-version 6 -target arm64-apple-macos26.0 \
    -I "$benchmark_build" -L "$benchmark_build" -lLightQuickLookCore \
    "$driver" "$source_tree"/LightQuickLookPreview/*.swift -o "$benchmark_build/preview-benchmark"
fi
if [[ "${BENCHMARK_BUILD_ONLY:-0}" != 1 ]]; then
  for input in "$@"; do "$benchmark_build/preview-benchmark" "$input"; done
fi
