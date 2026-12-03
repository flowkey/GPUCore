// Reads Dawn's webgpu.h structs out of the test module's memory, as the objects `navigator.gpu` takes. The offsets
// are those of webgpu.h on wasm32.

export const textureFormats = { 0x16: "rgba8unorm", 0x1b: "bgra8unorm", 0x2c: "stencil8" };
export const addressModes = { 1: "clamp-to-edge", 2: "repeat", 3: "mirror-repeat" };
export const filterModes = { 1: "nearest", 2: "linear" };
export const compareFunctions = {
    1: "never", 2: "less", 3: "equal", 4: "less-equal", 5: "greater", 6: "not-equal", 7: "greater-equal", 8: "always",
};
const stencilOperations = {
    1: "keep", 2: "zero", 3: "replace", 4: "invert",
    5: "increment-clamp", 6: "decrement-clamp", 7: "increment-wrap", 8: "decrement-wrap",
};
const blendOperations = { 1: "add", 2: "subtract", 3: "reverse-subtract", 4: "min", 5: "max" };
const blendFactors = {
    1: "zero", 2: "one", 3: "src", 4: "one-minus-src", 5: "src-alpha", 6: "one-minus-src-alpha",
    7: "dst", 8: "one-minus-dst", 9: "dst-alpha", 10: "one-minus-dst-alpha",
};
const vertexFormats = { 0x1d: "float32x2", 0x1e: "float32x3", 0x1f: "float32x4", 0x20: "uint32" };
const stepModes = { 1: "vertex", 2: "instance" };
const loadOps = { 1: "load", 2: "clear" };
const storeOps = { 1: "store", 2: "discard" };
export const alphaModes = { 1: "opaque", 2: "premultiplied" };
const undefinedU32 = 0xffffffff;
export const wholeSize = 0xffffffffffffffffn;

// The value of `table` for `key`. A zero key is WebGPU's "undefined", and any key the table lacks throws.
export function decode(table, key, what) {
    if (key === 0) return undefined;
    if (!(key in table)) throw new Error(`The bridge has no ${what} ${key}`);
    return table[key];
}

// The struct readers over `bridge.memory`, with `get` resolving the bridge's handles.
export function makeStructReaders(bridge) {
    const handles = bridge.handles;
    const view = () => new DataView(bridge.memory.buffer);
    const u32 = (pointer) => view().getUint32(pointer, true);
    const u64 = (pointer) => view().getBigUint64(pointer, true);
    const number = (pointer) => Number(u64(pointer));
    const f32 = (pointer) => view().getFloat32(pointer, true);
    const f64 = (pointer) => view().getFloat64(pointer, true);
    const get = (handle) => handles.get(handle);
    const optionalU32 = (pointer) => (u32(pointer) === undefinedU32 ? undefined : u32(pointer));
    const array = (pointer, count, stride, read) => Array.from({ length: count }, (_, i) => read(pointer + i * stride));

    function string(pointer) {
        const data = u32(pointer);
        let length = u32(pointer + 4);
        if (data === 0) return undefined;
        if (length === undefinedU32) length = new Uint8Array(bridge.memory.buffer, data).indexOf(0);
        return new TextDecoder().decode(new Uint8Array(bridge.memory.buffer, data, length));
    }

    const stencilFace = (pointer) => ({
        compare: decode(compareFunctions, u32(pointer), "compare function"),
        failOp: decode(stencilOperations, u32(pointer + 4), "stencil operation"),
        depthFailOp: decode(stencilOperations, u32(pointer + 8), "stencil operation"),
        passOp: decode(stencilOperations, u32(pointer + 12), "stencil operation"),
    });

    const blendComponent = (pointer) => ({
        operation: decode(blendOperations, u32(pointer), "blend operation"),
        srcFactor: decode(blendFactors, u32(pointer + 4), "blend factor"),
        dstFactor: decode(blendFactors, u32(pointer + 8), "blend factor"),
    });

    function bindGroupLayoutEntry(pointer) {
        const entry = { binding: u32(pointer + 4), visibility: number(pointer + 8) };
        if (u32(pointer + 28) !== 0) {
            const type = { 2: "uniform", 3: "storage", 4: "read-only-storage" }[u32(pointer + 28)];
            entry.buffer = { type, hasDynamicOffset: u32(pointer + 32) !== 0, minBindingSize: number(pointer + 40) };
        }

        if (u32(pointer + 52) !== 0) {
            entry.sampler = { type: { 2: "filtering", 3: "non-filtering", 4: "comparison" }[u32(pointer + 52)] };
        }

        if (u32(pointer + 60) !== 0) {
            const sampleTypes = { 2: "float", 3: "unfilterable-float", 4: "depth", 5: "sint", 6: "uint" };
            const sampleType = sampleTypes[u32(pointer + 60)];
            entry.texture = { sampleType, viewDimension: "2d", multisampled: u32(pointer + 68) !== 0 };
        }

        if (u32(pointer + 76) !== 0) throw new Error("The bridge has no storage textures");
        return entry;
    }

    function bindGroupEntry(pointer) {
        const entry = { binding: u32(pointer + 4) };
        if (u32(pointer + 8) !== 0) {
            const size = u64(pointer + 24) === wholeSize ? undefined : number(pointer + 24);
            entry.resource = { buffer: get(u32(pointer + 8)), offset: number(pointer + 16), size };
        }

        if (u32(pointer + 32) !== 0) entry.resource = get(u32(pointer + 32));
        if (u32(pointer + 36) !== 0) entry.resource = get(u32(pointer + 36));
        return entry;
    }

    const vertexAttribute = (pointer) => ({
        format: decode(vertexFormats, u32(pointer + 4), "vertex format"),
        offset: number(pointer + 8),
        shaderLocation: u32(pointer + 16),
    });

    const vertexBufferLayout = (pointer) => ({
        stepMode: decode(stepModes, u32(pointer + 4), "step mode"),
        arrayStride: number(pointer + 8),
        attributes: array(u32(pointer + 20), u32(pointer + 16), 24, vertexAttribute),
    });

    function colorTarget(pointer) {
        const blend = u32(pointer + 8);
        return {
            format: decode(textureFormats, u32(pointer + 4), "texture format"),
            blend: blend === 0 ? undefined : { color: blendComponent(blend), alpha: blendComponent(blend + 12) },
            writeMask: number(pointer + 16),
        };
    }

    function depthStencil(pointer) {
        if (pointer === 0) return undefined;
        return {
            format: decode(textureFormats, u32(pointer + 4), "texture format"),
            depthWriteEnabled: { 0: false, 1: true }[u32(pointer + 8)],
            depthCompare: decode(compareFunctions, u32(pointer + 12), "compare function"),
            stencilFront: stencilFace(pointer + 16),
            stencilBack: stencilFace(pointer + 32),
            stencilReadMask: u32(pointer + 48),
            stencilWriteMask: u32(pointer + 52),
        };
    }

    function colorAttachment(pointer) {
        const clearValue = { r: f64(pointer + 24), g: f64(pointer + 32), b: f64(pointer + 40), a: f64(pointer + 48) };
        return {
            view: get(u32(pointer + 4)),
            depthSlice: optionalU32(pointer + 8),
            resolveTarget: get(u32(pointer + 12)),
            loadOp: decode(loadOps, u32(pointer + 16), "load operation"),
            storeOp: decode(storeOps, u32(pointer + 20), "store operation"),
            clearValue,
        };
    }

    function depthStencilAttachment(pointer) {
        if (pointer === 0) return undefined;
        const attachment = {
            view: get(u32(pointer + 4)),
            stencilLoadOp: decode(loadOps, u32(pointer + 24), "load operation"),
            stencilStoreOp: decode(storeOps, u32(pointer + 28), "store operation"),
            stencilClearValue: u32(pointer + 32),
        };

        if (u32(pointer + 8) !== 0) {
            attachment.depthLoadOp = decode(loadOps, u32(pointer + 8), "load operation");
            attachment.depthStoreOp = decode(storeOps, u32(pointer + 12), "store operation");
            attachment.depthClearValue = f32(pointer + 16);
        }

        return attachment;
    }

    const texelCopyTexture = (pointer) => ({
        texture: get(u32(pointer)),
        mipLevel: u32(pointer + 4),
        origin: { x: u32(pointer + 8), y: u32(pointer + 12), z: u32(pointer + 16) },
        aspect: "all",
    });

    const extent = (pointer) => ({
        width: u32(pointer),
        height: u32(pointer + 4),
        depthOrArrayLayers: u32(pointer + 8),
    });

    return {
        view,
        u32,
        number,
        f32,
        get,
        optionalU32,
        array,
        string,
        bindGroupLayoutEntry,
        bindGroupEntry,
        vertexBufferLayout,
        colorTarget,
        depthStencil,
        colorAttachment,
        depthStencilAttachment,
        texelCopyTexture,
        extent,
    };
}
