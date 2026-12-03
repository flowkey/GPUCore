// The webgpu.h functions the test module imports, on the browser's `navigator.gpu`.
//
// Struct offsets are those of Dawn's webgpu.h on wasm32. Objects are handles into a table with reference counts, and a
// handle used after its last release throws, which fails the test that used it.

const textureFormats = { 0x16: "rgba8unorm", 0x1b: "bgra8unorm", 0x2c: "stencil8" };
const addressModes = { 1: "clamp-to-edge", 2: "repeat", 3: "mirror-repeat" };
const filterModes = { 1: "nearest", 2: "linear" };
const compareFunctions = {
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
const alphaModes = { 1: "opaque", 2: "premultiplied" };
const undefinedU32 = 0xffffffff;
const wholeSize = 0xffffffffffffffffn;

// The value of `table` for `key`. A zero key is WebGPU's "undefined", and any key the table lacks throws.
function decode(table, key, what) {
    if (key === 0) return undefined;
    if (!(key in table)) throw new Error(`The bridge has no ${what} ${key}`);
    return table[key];
}

class Handles {
    objects = [null];
    referenceCounts = [0];

    add(object) {
        this.objects.push(object);
        this.referenceCounts.push(1);
        return this.objects.length - 1;
    }

    get(handle) {
        if (handle === 0) return undefined;
        if (!(this.referenceCounts[handle] > 0)) throw new Error(`Handle ${handle} used after its last release`);
        return this.objects[handle];
    }

    addRef(handle) {
        this.get(handle);
        this.referenceCounts[handle] += 1;
    }

    release(handle) {
        this.get(handle);
        this.referenceCounts[handle] -= 1;
        if (this.referenceCounts[handle] === 0) this.objects[handle] = null;
    }
}

// The `env` imports, and what the harness needs from the bridge.
export function makeBridge(device, canvas) {
    const handles = new Handles();
    const bridge = { handles, memory: null, table: null, pendingWork: [] };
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

    const release = (handle) => handles.release(handle);

    bridge.env = {
        wgpuDeviceGetQueue: (deviceHandle) => handles.add(get(deviceHandle).queue),
        wgpuDeviceCreateCommandEncoder: (deviceHandle) => handles.add(get(deviceHandle).createCommandEncoder()),

        wgpuDeviceCreateBuffer: (deviceHandle, pointer) => handles.add(get(deviceHandle).createBuffer({
            usage: number(pointer + 16),
            size: number(pointer + 24),
            mappedAtCreation: u32(pointer + 32) !== 0,
        })),

        wgpuDeviceCreateTexture(deviceHandle, pointer) {
            if (u32(pointer + 52) !== 0) throw new Error("The bridge has no view formats");
            return handles.add(get(deviceHandle).createTexture({
                usage: number(pointer + 16),
                dimension: { 2: "2d" }[u32(pointer + 24)],
                size: extent(pointer + 28),
                format: decode(textureFormats, u32(pointer + 40), "texture format"),
                mipLevelCount: u32(pointer + 44),
                sampleCount: u32(pointer + 48),
            }));
        },

        wgpuTextureCreateView: (textureHandle, pointer) => handles.add(get(textureHandle).createView({
            format: decode(textureFormats, u32(pointer + 12), "texture format"),
            dimension: { 2: "2d" }[u32(pointer + 16)],
            baseMipLevel: u32(pointer + 20),
            mipLevelCount: optionalU32(pointer + 24),
            baseArrayLayer: u32(pointer + 28),
            arrayLayerCount: optionalU32(pointer + 32),
            aspect: { 1: "all", 2: "stencil-only" }[u32(pointer + 36)],
        })),

        wgpuDeviceCreateSampler: (deviceHandle, pointer) => handles.add(get(deviceHandle).createSampler({
            addressModeU: decode(addressModes, u32(pointer + 12), "address mode"),
            addressModeV: decode(addressModes, u32(pointer + 16), "address mode"),
            addressModeW: decode(addressModes, u32(pointer + 20), "address mode"),
            magFilter: decode(filterModes, u32(pointer + 24), "filter mode"),
            minFilter: decode(filterModes, u32(pointer + 28), "filter mode"),
            mipmapFilter: decode(filterModes, u32(pointer + 32), "mipmap filter mode"),
            lodMinClamp: f32(pointer + 36),
            lodMaxClamp: f32(pointer + 40),
            compare: decode(compareFunctions, u32(pointer + 44), "compare function"),
            maxAnisotropy: view().getUint16(pointer + 48, true),
        })),

        wgpuDeviceCreateShaderModule(deviceHandle, pointer) {
            const source = u32(pointer);
            if (u32(source + 4) !== 2) throw new Error("The bridge takes WGSL shaders only");
            return handles.add(get(deviceHandle).createShaderModule({ code: string(source + 8) }));
        },

        wgpuDeviceCreateBindGroupLayout(deviceHandle, pointer) {
            const entries = array(u32(pointer + 16), u32(pointer + 12), 88, bindGroupLayoutEntry);
            return handles.add(get(deviceHandle).createBindGroupLayout({ entries }));
        },

        wgpuDeviceCreatePipelineLayout: (deviceHandle, pointer) => handles.add(get(deviceHandle).createPipelineLayout({
            bindGroupLayouts: array(u32(pointer + 16), u32(pointer + 12), 4, (entry) => get(u32(entry))),
        })),

        wgpuDeviceCreateBindGroup: (deviceHandle, pointer) => handles.add(get(deviceHandle).createBindGroup({
            layout: get(u32(pointer + 12)),
            entries: array(u32(pointer + 20), u32(pointer + 16), 40, bindGroupEntry),
        })),

        wgpuDeviceCreateRenderPipeline(deviceHandle, pointer) {
            const fragment = u32(pointer + 92);
            if (u32(pointer + 32) !== 0 || u32(fragment + 16) !== 0) throw new Error("The bridge has no constants");
            return handles.add(get(deviceHandle).createRenderPipeline({
                layout: get(u32(pointer + 12)),
                vertex: {
                    module: get(u32(pointer + 20)),
                    entryPoint: string(pointer + 24),
                    buffers: array(u32(pointer + 44), u32(pointer + 40), 24, vertexBufferLayout),
                },
                primitive: {
                    topology: { 4: "triangle-list" }[u32(pointer + 52)],
                    frontFace: { 1: "ccw", 2: "cw" }[u32(pointer + 60)],
                    cullMode: { 1: "none", 2: "front", 3: "back" }[u32(pointer + 64)],
                },
                depthStencil: depthStencil(u32(pointer + 72)),
                multisample: { count: u32(pointer + 80), mask: u32(pointer + 84) },
                fragment: {
                    module: get(u32(fragment + 4)),
                    entryPoint: string(fragment + 8),
                    targets: array(u32(fragment + 28), u32(fragment + 24), 24, colorTarget),
                },
            }));
        },

        wgpuCommandEncoderBeginRenderPass(encoderHandle, pointer) {
            if (u32(pointer + 24) !== 0 || u32(pointer + 28) !== 0) throw new Error("The bridge has no queries");
            return handles.add(get(encoderHandle).beginRenderPass({
                colorAttachments: array(u32(pointer + 16), u32(pointer + 12), 56, colorAttachment),
                depthStencilAttachment: depthStencilAttachment(u32(pointer + 20)),
            }));
        },

        wgpuCommandEncoderCopyBufferToBuffer(encoder, source, sourceOffset, destination, destinationOffset, size) {
            const from = [get(source), Number(sourceOffset)];
            const to = [get(destination), Number(destinationOffset)];
            get(encoder).copyBufferToBuffer(...from, ...to, Number(size));
        },

        wgpuCommandEncoderFinish: (encoderHandle) => handles.add(get(encoderHandle).finish()),

        wgpuQueueSubmit: (queueHandle, count, pointer) => {
            get(queueHandle).submit(array(pointer, count, 4, (entry) => get(u32(entry))));
        },

        wgpuQueueWriteBuffer(queueHandle, buffer, offset, data, size) {
            get(queueHandle).writeBuffer(get(buffer), Number(offset), bridge.memory.buffer, data, size);
        },

        wgpuQueueWriteTexture(queueHandle, destination, data, dataSize, layout, size) {
            const dataLayout = {
                offset: number(layout),
                bytesPerRow: optionalU32(layout + 8),
                rowsPerImage: optionalU32(layout + 12),
            };

            const bytes = new Uint8Array(bridge.memory.buffer, data, dataSize);
            get(queueHandle).writeTexture(texelCopyTexture(destination), bytes, dataLayout, extent(size));
        },

        // The callback's message is the empty string view the module keeps at address 0, below its data.
        wgpuQueueOnSubmittedWorkDone(queueHandle, pointer) {
            const [callback, userdata1, userdata2] = [u32(pointer + 8), u32(pointer + 12), u32(pointer + 16)];
            const work = get(queueHandle).onSubmittedWorkDone();
            bridge.pendingWork.push(work.then(() => bridge.table.get(callback)(1, 0, userdata1, userdata2)));
            return BigInt(bridge.pendingWork.length);
        },

        wgpuRenderPassEncoderSetPipeline: (pass, pipeline) => get(pass).setPipeline(get(pipeline)),

        wgpuRenderPassEncoderSetBindGroup(pass, groupIndex, group, offsetCount, offsets) {
            const dynamicOffsets = array(offsets, offsetCount, 4, u32);
            get(pass).setBindGroup(groupIndex, get(group), dynamicOffsets);
        },

        wgpuRenderPassEncoderSetVertexBuffer(pass, slot, buffer, offset, size) {
            const byteCount = BigInt.asUintN(64, size);
            const boundByteCount = byteCount === wholeSize ? undefined : Number(byteCount);
            get(pass).setVertexBuffer(slot, get(buffer), Number(offset), boundByteCount);
        },

        wgpuRenderPassEncoderSetViewport: (pass, x, y, width, height, minDepth, maxDepth) => {
            get(pass).setViewport(x, y, width, height, minDepth, maxDepth);
        },

        wgpuRenderPassEncoderSetScissorRect(pass, x, y, width, height) {
            get(pass).setScissorRect(x, y, width, height);
        },

        wgpuRenderPassEncoderDraw: (pass, ...counts) => get(pass).draw(...counts),
        wgpuRenderPassEncoderEnd: (pass) => get(pass).end(),

        wgpuSurfaceConfigure(surfaceHandle, pointer) {
            const surface = get(surfaceHandle);
            if (u32(pointer + 32) !== 0) throw new Error("The bridge has no view formats");
            surface.canvas.width = u32(pointer + 24);
            surface.canvas.height = u32(pointer + 28);
            surface.context.configure({
                device: get(u32(pointer + 4)),
                format: decode(textureFormats, u32(pointer + 8), "texture format"),
                usage: number(pointer + 16),
                alphaMode: alphaModes[u32(pointer + 40)] ?? "opaque",
            });
        },

        wgpuSurfaceGetCurrentTexture(surfaceHandle, pointer) {
            const texture = get(surfaceHandle).context.getCurrentTexture();
            view().setUint32(pointer + 4, handles.add(texture), true);
            view().setUint32(pointer + 8, 1, true);
        },

        wgpuSurfaceGetCapabilities() {
            throw new Error("The bridge has no adapter to ask for a surface's capabilities");
        },

        wgpuSurfaceCapabilitiesFreeMembers() {
            throw new Error("The bridge has no adapter to ask for a surface's capabilities");
        },

        wgpuTextureAddRef: (handle) => handles.addRef(handle),
        wgpuBufferDestroy: (handle) => get(handle).destroy(),
    };

    const releasedTypes = [
        "BindGroup", "BindGroupLayout", "Buffer", "CommandBuffer", "CommandEncoder", "PipelineLayout", "Queue",
        "RenderPassEncoder", "RenderPipeline", "Sampler", "ShaderModule", "Texture", "TextureView",
    ];

    for (const type of releasedTypes) bridge.env[`wgpu${type}Release`] = release;
    bridge.deviceHandle = handles.add(device);
    bridge.canvasSurface = () => {
        bridge.canvasContext ??= canvas.getContext("webgpu");
        return handles.add({ canvas, context: bridge.canvasContext });
    };

    return bridge;
}
