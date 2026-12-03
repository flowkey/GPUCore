// Vulkan calls whose create infos point at further structs and arrays, taking those as parameters instead.
//
// Callers keep nothing alive across the call themselves. Each counted, noescape pointer is an array Swift passes with
// its count. Structs are passed by value. Each function pointer is the Vulkan function the wrapper calls.
//
// This file holds the calls that make shader modules, texture set layouts, pipeline layouts and pipelines.
#ifndef CVULKAN_PIPELINE_CALLS_H
#define CVULKAN_PIPELINE_CALLS_H

#include <stdbool.h>
#include <stdint.h>
#include "vulkan/vulkan.h"

#ifndef CVULKAN_SPAN
#define CVULKAN_SPAN(count) __attribute__((__counted_by__(count))) __attribute__((noescape))
#endif

/// The most texture slots a pipeline has, so a set layout's bindings fit an array on the stack.
#define CVULKAN_MAXIMUM_TEXTURE_SLOTS 16

/// A shader module of `wordCount` SPIR-V words. Refuses a count whose byte size doesn't fit `size_t`.
static inline VkResult CVulkanCreateShaderModule(
    PFN_vkCreateShaderModule createShaderModule, VkDevice device,
    size_t wordCount, const uint32_t *CVULKAN_SPAN(wordCount) code, VkShaderModule *shaderModule
) {
    if (wordCount > SIZE_MAX / sizeof(uint32_t)) {
        return VK_ERROR_INITIALIZATION_FAILED;
    }

    VkShaderModuleCreateInfo moduleDescription = {
        VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, wordCount * sizeof(uint32_t), code};

    return createShaderModule(device, &moduleDescription, NULL, shaderModule);
}

/// One combined image sampler per slot, sampled in the fragment stage, at the binding of the slot's index.
///
/// A slot whose sampler in `fixedSamplers` isn't `VK_NULL_HANDLE` samples with it as an immutable sampler, which a
/// YCbCr conversion requires. More than `CVULKAN_MAXIMUM_TEXTURE_SLOTS` slots are refused.
static inline VkResult CVulkanCreateTextureSetLayout(
    PFN_vkCreateDescriptorSetLayout createDescriptorSetLayout, VkDevice device,
    uint32_t slotCount, const VkSampler *CVULKAN_SPAN(slotCount) fixedSamplers, VkDescriptorSetLayout *layout
) {
    if (slotCount > CVULKAN_MAXIMUM_TEXTURE_SLOTS) {
        return VK_ERROR_INITIALIZATION_FAILED;
    }

    VkDescriptorSetLayoutBinding bindings[CVULKAN_MAXIMUM_TEXTURE_SLOTS];
    for (uint32_t slot = 0; slot < slotCount; slot++) {
        VkDescriptorSetLayoutBinding binding = {
            slot, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 1, VK_SHADER_STAGE_FRAGMENT_BIT,
            fixedSamplers[slot] != VK_NULL_HANDLE ? &fixedSamplers[slot] : NULL};

        bindings[slot] = binding;
    }

    VkDescriptorSetLayoutCreateInfo layoutDescription = {
        VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, slotCount, bindings};

    return createDescriptorSetLayout(device, &layoutDescription, NULL, layout);
}

static inline VkResult CVulkanCreatePipelineLayout(
    PFN_vkCreatePipelineLayout createPipelineLayout, VkDevice device,
    uint32_t setLayoutCount, const VkDescriptorSetLayout *CVULKAN_SPAN(setLayoutCount) setLayouts,
    uint32_t pushConstantRangeCount,
    const VkPushConstantRange *CVULKAN_SPAN(pushConstantRangeCount) pushConstantRanges,
    VkPipelineLayout *layout
) {
    VkPipelineLayoutCreateInfo layoutDescription = {
        VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, setLayoutCount, setLayouts, pushConstantRangeCount,
        pushConstantRanges};

    return createPipelineLayout(device, &layoutDescription, NULL, layout);
}

/// Creates a graphics pipeline from its shaders and states.
///
/// Each stage runs its module's entry point of that name. The vertex input, color blend and dynamic states are made of
/// their arrays. The depth-stencil state is ignored when the render pass has no stencil.
static inline VkResult CVulkanCreateGraphicsPipeline(
    PFN_vkCreateGraphicsPipelines createGraphicsPipelines, VkDevice device, VkPipelineCache pipelineCache,
    VkPipelineLayout layout, VkRenderPass renderPass,
    VkShaderModule vertexModule, const char *vertexEntryPoint, VkShaderModule fragmentModule,
    const char *fragmentEntryPoint,
    uint32_t vertexBindingCount,
    const VkVertexInputBindingDescription *CVULKAN_SPAN(vertexBindingCount) vertexBindings,
    uint32_t vertexAttributeCount,
    const VkVertexInputAttributeDescription *CVULKAN_SPAN(vertexAttributeCount) vertexAttributes,
    VkPipelineInputAssemblyStateCreateInfo inputAssembly, VkPipelineViewportStateCreateInfo viewport,
    VkPipelineRasterizationStateCreateInfo rasterization, VkPipelineMultisampleStateCreateInfo multisample,
    VkPipelineDepthStencilStateCreateInfo depthStencil, uint32_t blendAttachmentCount,
    const VkPipelineColorBlendAttachmentState *CVULKAN_SPAN(blendAttachmentCount) blendAttachments,
    uint32_t dynamicStateCount, const VkDynamicState *CVULKAN_SPAN(dynamicStateCount) dynamicStates,
    VkPipeline *pipeline
) {
    VkPipelineShaderStageCreateInfo stages[2] = {
        {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_VERTEX_BIT, vertexModule,
         vertexEntryPoint, NULL},
        {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_FRAGMENT_BIT, fragmentModule,
         fragmentEntryPoint, NULL}};

    VkPipelineVertexInputStateCreateInfo vertexInput = {
        VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO, NULL, 0, vertexBindingCount, vertexBindings,
        vertexAttributeCount, vertexAttributes};

    VkPipelineColorBlendStateCreateInfo colorBlend = {
        VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, NULL, 0, VK_FALSE, VK_LOGIC_OP_CLEAR,
        blendAttachmentCount, blendAttachments, {0, 0, 0, 0}};

    VkPipelineDynamicStateCreateInfo dynamicState = {
        VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, NULL, 0, dynamicStateCount, dynamicStates};

    VkGraphicsPipelineCreateInfo pipelineDescription = {
        VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, NULL, 0, 2, stages, &vertexInput, &inputAssembly,
        NULL, &viewport, &rasterization, &multisample, &depthStencil, &colorBlend, &dynamicState, layout, renderPass, 0,
        VK_NULL_HANDLE, 0};

    return createGraphicsPipelines(device, pipelineCache, 1, &pipelineDescription, NULL, pipeline);
}

#endif
