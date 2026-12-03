// Runs the module's device tests on the browser's GPU and logs each result for the runner as it finishes.
//
// A test fails on a failed expectation, a trap, a readback that doesn't map, and any WebGPU error, whether caught by
// the error scopes around the test or reported to `onuncapturederror`.

import { makeBridge } from "./webgpu.js";

// Reports to the runner, which reads the console through the DevTools protocol.
const post = (path, body) => console.log(`gpucore-tests ${JSON.stringify({ path, body })}`);
const scopes = ["validation", "out-of-memory", "internal"];
let current = null;

function fail(message) {
    if (current) current.failures.push(message);
    else post("/result", { name: "(between tests)", failures: [message] });
}

// The imports of the test module besides WebGPU, with WASI calls that write to the console and fail nothing else.
function makeHarnessImports(bridge, device) {
    const text = (pointer, count) => new TextDecoder().decode(new Uint8Array(bridge.memory.buffer, pointer, count));
    const readbacks = [];
    const harness = {
        device: () => bridge.deviceHandle,
        canvasSurface: () => bridge.canvasSurface(),
        begin: (pointer, count) => { current.name = text(pointer, count); },
        fail: (pointer, count) => fail(text(pointer, count)),

        readBack(textureHandle, width, height, bytesPerPixel) {
            const rowByteCount = width * bytesPerPixel;
            const bytesPerRow = Math.ceil(rowByteCount / 256) * 256;
            const usage = GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST;
            const buffer = device.createBuffer({ size: bytesPerRow * height, usage });
            const texture = bridge.handles.get(textureHandle);
            const encoder = device.createCommandEncoder();
            encoder.copyTextureToBuffer({ texture }, { buffer, bytesPerRow }, [width, height]);
            device.queue.submit([encoder.finish()]);

            const identifier = readbacks.push(null) - 1;
            const mapping = buffer.mapAsync(GPUMapMode.READ).then(() => {
                const mapped = new Uint8Array(buffer.getMappedRange());
                const packed = new Uint8Array(rowByteCount * height);
                for (let row = 0; row < height; row += 1) {
                    const rowStart = row * bytesPerRow;
                    packed.set(mapped.subarray(rowStart, rowStart + rowByteCount), row * rowByteCount);
                }

                readbacks[identifier] = packed;
                buffer.unmap();
            });

            const failure = (error) => fail(`Readback ${identifier} didn't map: ${error.message}`);
            bridge.pendingWork.push(mapping.catch(failure));
            return identifier;
        },

        copyReadBack(identifier, destination, count) {
            const bytes = readbacks[identifier];
            if (bytes?.length !== count) return fail(`Readback ${identifier} has no ${count} bytes`);
            new Uint8Array(bridge.memory.buffer, destination, count).set(bytes);
        },
    };

    const seekIsUnsupported = 70; // WASI's ESPIPE
    const wasi = {
        fd_write(descriptor, vectors, vectorCount, writtenPointer) {
            const view = new DataView(bridge.memory.buffer);
            let written = 0;
            for (let i = 0; i < vectorCount; i += 1) {
                const count = view.getUint32(vectors + i * 8 + 4, true);
                console.log(text(view.getUint32(vectors + i * 8, true), count));
                written += count;
            }

            view.setUint32(writtenPointer, written, true);
            return 0;
        },

        fd_fdstat_get(descriptor, pointer) {
            new Uint8Array(bridge.memory.buffer, pointer, 24).fill(0);
            return 0;
        },

        fd_seek: () => seekIsUnsupported,
        fd_close: () => 0,
        random_get(pointer, count) {
            crypto.getRandomValues(new Uint8Array(bridge.memory.buffer, pointer, count));
            return 0;
        },
    };

    return { harness, wasi_snapshot_preview1: wasi };
}

async function runTests() {
    const adapter = await navigator.gpu?.requestAdapter();
    if (!adapter) return post("/result", { name: "(setup)", failures: ["The browser has no WebGPU adapter"] });

    const device = await adapter.requestDevice();
    device.onuncapturederror = (event) => fail(`Uncaptured WebGPU error: ${event.error.message}`);
    device.lost.then((info) => fail(`The device was lost: ${info.message}`));
    const { vendor, architecture, description } = adapter.info;
    post("/adapter", { vendor, architecture, description });

    const bridge = makeBridge(device, document.querySelector("canvas"));
    const imports = { env: bridge.env, ...makeHarnessImports(bridge, device) };
    const { instance } = await WebAssembly.instantiateStreaming(fetch("GPUCoreWebGPUTests.wasm"), imports);
    bridge.memory = instance.exports.memory;
    bridge.table = instance.exports.__indirect_function_table;
    instance.exports._initialize();

    const testCount = instance.exports.testCount();
    post("/count", testCount);
    for (let index = 0; index < testCount; index += 1) {
        current = { name: `test ${index}`, failures: [] };
        for (const scope of scopes) device.pushErrorScope(scope);
        try {
            instance.exports.recordTest(index);
        } catch (error) {
            fail(`Trapped while recording: ${error}`);
        }

        await Promise.all(bridge.pendingWork.splice(0)).catch((error) => fail(`Trapped while waiting: ${error}`));
        try {
            instance.exports.checkTest();
        } catch (error) {
            fail(`Trapped while checking: ${error}`);
        }

        for (const _ of scopes) {
            const error = await device.popErrorScope();
            if (error) fail(`WebGPU error: ${error.message}`);
        }

        post("/result", current);
        current = null;
    }
}

runTests()
    .catch((error) => post("/result", { name: "(harness)", failures: [`${error}\n${error.stack}`] }))
    .finally(() => post("/done", {}));
