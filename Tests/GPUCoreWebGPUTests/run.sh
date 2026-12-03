#!/bin/sh
# Builds the WebGPU device tests as an Embedded wasm module and runs them on this machine's GPU in a headless browser.
#
# SWIFT_SDK names the Embedded wasm Swift SDK. BROWSER overrides the Chromium-based browser,
# which is otherwise the first of Helium, Chrome, Chromium and Edge found.
set -eu

cd "$(dirname "$0")/../.."
sdk="${SWIFT_SDK:-swift-6.4.3-RELEASE_wasm-embedded}"
browser="${BROWSER:-}"
for candidate in /Applications/Helium.app/Contents/MacOS/Helium \
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
    /Applications/Chromium.app/Contents/MacOS/Chromium \
    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" \
    "$(command -v google-chrome chromium chromium-browser | head -n 1)"; do
    [ -n "$browser" ] && break
    [ -x "$candidate" ] && browser="$candidate"
done

if [ ! -x "$browser" ]; then
    echo "No browser at '$browser'. Set BROWSER to a Chromium-based browser, or install Helium, Chrome," >&2
    echo "Chromium or Edge in /Applications, or google-chrome, chromium or chromium-browser on PATH." >&2
    exit 1
fi

export GPUCORE_EMBEDDED=1 GPUCORE_BROWSER_TESTS=1
swift build --swift-sdk "$sdk" --product GPUCoreWebGPUTests
module="$(swift build --swift-sdk "$sdk" --show-bin-path)/GPUCoreWebGPUTests.wasm"
exec node Tests/GPUCoreWebGPUTests/Browser/run.mjs "$module" "$browser"
