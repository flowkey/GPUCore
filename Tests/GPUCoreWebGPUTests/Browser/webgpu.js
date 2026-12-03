// The webgpu.h functions the test module imports, on the browser's `navigator.gpu`.
//
// Objects are handles into a table with reference counts, and a handle used after its last release throws, which
// fails the test that used it.

import {
    makeStructReaders,
    addressModes,
    alphaModes,
    compareFunctions,
    decode,
    filterModes,
    textureFormats,
    wholeSize,
} from "./webgpu-structs.js";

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
    const {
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
    } = makeStructReaders(bridge);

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
