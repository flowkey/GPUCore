// WebGPU calls whose descriptors point at further structs and arrays, taking those as parameters instead.
//
// Each array is a counted, noescape pointer that Swift passes with its count, and each struct is passed by value, so
// nothing the call reads has to outlive it.
#ifndef CWEBGPU_H
#define CWEBGPU_H

#include <stdbool.h>
#include "webgpu/webgpu.h"

#ifndef CWEBGPU_SPAN
#define CWEBGPU_SPAN(count) __attribute__((__counted_by__(count))) __attribute__((noescape))
#endif

/// The most vertex buffers a pipeline has, WebGPU's default `maxVertexBuffers`.
#define CWEBGPU_MAXIMUM_VERTEX_BUFFERS 8

/// A shader module compiled from WGSL source.
static inline WGPUShaderModule CWebGPUCreateShaderModule(WGPUDevice device, WGPUStringView code) {
    WGPUShaderSourceWGSL source = WGPU_SHADER_SOURCE_WGSL_INIT;
    source.code = code;
    WGPUShaderModuleDescriptor descriptor = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    descriptor.nextInChain = &source.chain;
    return wgpuDeviceCreateShaderModule(device, &descriptor);
}

static inline WGPUBindGroupLayout CWebGPUCreateBindGroupLayout(
    WGPUDevice device, size_t bindingCount, const WGPUBindGroupLayoutEntry *CWEBGPU_SPAN(bindingCount) bindings
) {
    WGPUBindGroupLayoutDescriptor descriptor = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    descriptor.entryCount = bindingCount;
    descriptor.entries = bindings;
    return wgpuDeviceCreateBindGroupLayout(device, &descriptor);
}

static inline WGPUPipelineLayout CWebGPUCreatePipelineLayout(
    WGPUDevice device, size_t layoutCount, const WGPUBindGroupLayout *CWEBGPU_SPAN(layoutCount) layouts
) {
    WGPUPipelineLayoutDescriptor descriptor = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    descriptor.bindGroupLayoutCount = layoutCount;
    descriptor.bindGroupLayouts = layouts;
    return wgpuDeviceCreatePipelineLayout(device, &descriptor);
}

static inline WGPUBindGroup CWebGPUCreateBindGroup(
    WGPUDevice device, WGPUBindGroupLayout layout, size_t bindingCount,
    const WGPUBindGroupEntry *CWEBGPU_SPAN(bindingCount) bindings
) {
    WGPUBindGroupDescriptor descriptor = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    descriptor.layout = layout;
    descriptor.entryCount = bindingCount;
    descriptor.entries = bindings;
    return wgpuDeviceCreateBindGroup(device, &descriptor);
}

/// A triangle-list pipeline without culling, drawing into one color target.
///
/// Vertex buffer n has `strides[n]`, `stepModes[n]` and the next `attributeCounts[n]` of `attributes`. Returns NULL
/// for more than `CWEBGPU_MAXIMUM_VERTEX_BUFFERS` buffers, or when the buffers take more attributes than there are.
/// The pipeline has a stencil-only Stencil8 state when `hasStencil`, and blends with `blend` when `blends`.
static inline WGPURenderPipeline CWebGPUCreateRenderPipeline(
    WGPUDevice device, WGPUPipelineLayout layout, WGPUShaderModule module, WGPUStringView vertexEntryPoint,
    WGPUStringView fragmentEntryPoint, size_t bufferCount, const uint64_t *CWEBGPU_SPAN(bufferCount) strides,
    const WGPUVertexStepMode *CWEBGPU_SPAN(bufferCount) stepModes,
    const size_t *CWEBGPU_SPAN(bufferCount) attributeCounts, size_t attributeCount,
    const WGPUVertexAttribute *CWEBGPU_SPAN(attributeCount) attributes, WGPUTextureFormat colorFormat, bool blends,
    WGPUBlendState blend, WGPUColorWriteMask writeMask, bool hasStencil, WGPUDepthStencilState depthStencil,
    uint32_t sampleCount
) {
    if (bufferCount > CWEBGPU_MAXIMUM_VERTEX_BUFFERS) {
        return NULL;
    }

    WGPUVertexBufferLayout buffers[CWEBGPU_MAXIMUM_VERTEX_BUFFERS];
    size_t firstAttribute = 0;
    for (size_t bufferIndex = 0; bufferIndex < bufferCount; bufferIndex += 1) {
        if (attributeCounts[bufferIndex] > attributeCount - firstAttribute) {
            return NULL;
        }

        WGPUVertexBufferLayout buffer = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
        buffer.stepMode = stepModes[bufferIndex];
        buffer.arrayStride = strides[bufferIndex];
        buffer.attributeCount = attributeCounts[bufferIndex];
        buffer.attributes = attributes + firstAttribute;
        buffers[bufferIndex] = buffer;
        firstAttribute += attributeCounts[bufferIndex];
    }

    WGPUColorTargetState target = WGPU_COLOR_TARGET_STATE_INIT;
    target.format = colorFormat;
    target.blend = blends ? &blend : NULL;
    target.writeMask = writeMask;

    WGPUFragmentState fragment = WGPU_FRAGMENT_STATE_INIT;
    fragment.module = module;
    fragment.entryPoint = fragmentEntryPoint;
    fragment.targetCount = 1;
    fragment.targets = &target;

    WGPURenderPipelineDescriptor descriptor = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    descriptor.layout = layout;
    descriptor.vertex.module = module;
    descriptor.vertex.entryPoint = vertexEntryPoint;
    descriptor.vertex.bufferCount = bufferCount;
    descriptor.vertex.buffers = buffers;
    descriptor.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    descriptor.primitive.frontFace = WGPUFrontFace_CCW;
    descriptor.primitive.cullMode = WGPUCullMode_None;
    descriptor.depthStencil = hasStencil ? &depthStencil : NULL;
    descriptor.multisample.count = sampleCount;
    descriptor.multisample.mask = 0xFFFFFFFF;
    descriptor.fragment = &fragment;
    return wgpuDeviceCreateRenderPipeline(device, &descriptor);
}

/// A render pass into one color attachment, and into `stencil` when `hasStencil`.
static inline WGPURenderPassEncoder CWebGPUBeginRenderPass(
    WGPUCommandEncoder encoder, WGPURenderPassColorAttachment color, bool hasStencil,
    WGPURenderPassDepthStencilAttachment stencil
) {
    WGPURenderPassDescriptor descriptor = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    descriptor.colorAttachmentCount = 1;
    descriptor.colorAttachments = &color;
    descriptor.depthStencilAttachment = hasStencil ? &stencil : NULL;
    return wgpuCommandEncoderBeginRenderPass(encoder, &descriptor);
}

#endif
