#!/bin/sh
# Builds the WebGPU device tests as an Embedded wasm module and runs them on this machine's GPU in a headless browser.
#
# SWIFT_SDK names the Embedded wasm Swift SDK. BROWSER is a Chromium-based browser with WebGPU, Chrome by default.
set -eu

cd "$(dirname "$0")/../.."
sdk="${SWIFT_SDK:-swift-6.4.3-RELEASE_wasm-embedded}"
browser="${BROWSER:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"

export GPUCORE_EMBEDDED=1 GPUCORE_BROWSER_TESTS=1
swift build --swift-sdk "$sdk" --product GPUCoreWebGPUTests
module="$(swift build --swift-sdk "$sdk" --show-bin-path)/GPUCoreWebGPUTests.wasm"
exec node Tests/GPUCoreWebGPUTests/Browser/run.mjs "$module" "$browser"
