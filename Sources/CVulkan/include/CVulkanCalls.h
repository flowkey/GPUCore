// Vulkan calls whose create infos point at further structs and arrays, taking those as parameters instead.
//
// Callers keep nothing alive across the call themselves. Each counted, noescape pointer is an array Swift passes with
// its count. Structs are passed by value. Each function pointer is the Vulkan function the wrapper calls.
//
// This file: pipelines, render passes, descriptors and queue submissions.
#ifndef CVULKAN_CALLS_H
#define CVULKAN_CALLS_H

#include <stdbool.h>
#include "vulkan/vulkan.h"

#ifndef CVULKAN_SPAN
#define CVULKAN_SPAN(count) __attribute__((__counted_by__(count))) __attribute__((noescape))
#endif

static inline VkResult CVulkanCreateShaderModule(
    PFN_vkCreateShaderModule createShaderModule, VkDevice device,
    size_t wordCount, const uint32_t *CVULKAN_SPAN(wordCount) code, VkShaderModule *shaderModule
) {
    VkShaderModuleCreateInfo shaderModuleInfo = {
        VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, wordCount * 4, code};
    return createShaderModule(device, &shaderModuleInfo, NULL, shaderModule);
}

static inline VkResult CVulkanCreateDescriptorSetLayout(
    PFN_vkCreateDescriptorSetLayout createDescriptorSetLayout, VkDevice device,
    uint32_t bindingCount, const VkDescriptorSetLayoutBinding *CVULKAN_SPAN(bindingCount) bindings,
    VkDescriptorSetLayout *layout
) {
    VkDescriptorSetLayoutCreateInfo layoutInfo = {
        VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, bindingCount, bindings};
    return createDescriptorSetLayout(device, &layoutInfo, NULL, layout);
}

/// One binding, of as many descriptors as `immutableSamplers`, which it samples with.
static inline VkResult CVulkanCreateImmutableSamplerSetLayout(
    PFN_vkCreateDescriptorSetLayout createDescriptorSetLayout, VkDevice device, VkDescriptorSetLayoutBinding binding,
    uint32_t samplerCount, const VkSampler *CVULKAN_SPAN(samplerCount) immutableSamplers,
    VkDescriptorSetLayout *layout
) {
    binding.descriptorCount = samplerCount;
    binding.pImmutableSamplers = immutableSamplers;
    VkDescriptorSetLayoutCreateInfo layoutInfo = {
        VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, 1, &binding};
    return createDescriptorSetLayout(device, &layoutInfo, NULL, layout);
}

static inline VkResult CVulkanCreatePipelineLayout(
    PFN_vkCreatePipelineLayout createPipelineLayout, VkDevice device,
    uint32_t setLayoutCount, const VkDescriptorSetLayout *CVULKAN_SPAN(setLayoutCount) setLayouts,
    uint32_t pushConstantRangeCount,
    const VkPushConstantRange *CVULKAN_SPAN(pushConstantRangeCount) pushConstantRanges,
    VkPipelineLayout *layout
) {
    VkPipelineLayoutCreateInfo layoutInfo = {
        VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, setLayoutCount, setLayouts, pushConstantRangeCount,
        pushConstantRanges};
    return createPipelineLayout(device, &layoutInfo, NULL, layout);
}

static inline VkResult CVulkanCreateDescriptorPool(
    PFN_vkCreateDescriptorPool createDescriptorPool, VkDevice device, VkDescriptorPoolCreateFlags flags,
    uint32_t maxSets, uint32_t poolSizeCount, const VkDescriptorPoolSize *CVULKAN_SPAN(poolSizeCount) poolSizes,
    VkDescriptorPool *pool
) {
    VkDescriptorPoolCreateInfo poolInfo = {
        VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, flags, maxSets, poolSizeCount, poolSizes};
    return createDescriptorPool(device, &poolInfo, NULL, pool);
}

/// One set per layout, into `sets`.
static inline VkResult CVulkanAllocateDescriptorSets(
    PFN_vkAllocateDescriptorSets allocateDescriptorSets, VkDevice device, VkDescriptorPool pool,
    uint32_t setCount, const VkDescriptorSetLayout *CVULKAN_SPAN(setCount) setLayouts, VkDescriptorSet *sets
) {
    VkDescriptorSetAllocateInfo allocateInfo = {
        VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, pool, setCount, setLayouts};
    return allocateDescriptorSets(device, &allocateInfo, sets);
}

/// Writes each of `images` to the binding of its index in `set`, as one descriptor of `type`.
static inline void CVulkanWriteImageDescriptors(
    PFN_vkUpdateDescriptorSets updateDescriptorSets, VkDevice device, VkDescriptorSet set, VkDescriptorType type,
    uint32_t imageCount, const VkDescriptorImageInfo *CVULKAN_SPAN(imageCount) images
) {
    for (uint32_t binding = 0; binding < imageCount; binding++) {
        VkWriteDescriptorSet descriptorWrite = {
            VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, binding, 0, 1, type, &images[binding], NULL, NULL};
        updateDescriptorSets(device, 1, &descriptorWrite, 0, NULL);
    }
}

/// One graphics subpass, drawing into `colorAttachments`.
static inline VkResult CVulkanCreateRenderPass(
    PFN_vkCreateRenderPass createRenderPass, VkDevice device,
    uint32_t attachmentCount, const VkAttachmentDescription *CVULKAN_SPAN(attachmentCount) attachments,
    uint32_t colorAttachmentCount,
    const VkAttachmentReference *CVULKAN_SPAN(colorAttachmentCount) colorAttachments,
    uint32_t dependencyCount, const VkSubpassDependency *CVULKAN_SPAN(dependencyCount) dependencies,
    VkRenderPass *renderPass
) {
    VkSubpassDescription subpass = {
        0, VK_PIPELINE_BIND_POINT_GRAPHICS, 0, NULL, colorAttachmentCount, colorAttachments, NULL, NULL, 0, NULL};
    VkRenderPassCreateInfo renderPassInfo = {
        VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, NULL, 0, attachmentCount, attachments, 1, &subpass, dependencyCount,
        dependencies};
    return createRenderPass(device, &renderPassInfo, NULL, renderPass);
}

static inline VkResult CVulkanCreateFramebuffer(
    PFN_vkCreateFramebuffer createFramebuffer, VkDevice device, VkRenderPass renderPass,
    uint32_t attachmentCount, const VkImageView *CVULKAN_SPAN(attachmentCount) attachments, uint32_t width,
    uint32_t height, VkFramebuffer *framebuffer
) {
    VkFramebufferCreateInfo framebufferInfo = {
        VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, NULL, 0, renderPass, attachmentCount, attachments, width, height, 1};
    return createFramebuffer(device, &framebufferInfo, NULL, framebuffer);
}

static inline void CVulkanCmdBeginRenderPass(
    PFN_vkCmdBeginRenderPass beginRenderPass, VkCommandBuffer commandBuffer, VkRenderPass renderPass,
    VkFramebuffer framebuffer, VkRect2D renderArea,
    uint32_t clearValueCount, const VkClearValue *CVULKAN_SPAN(clearValueCount) clearValues,
    VkSubpassContents contents
) {
    VkRenderPassBeginInfo beginInfo = {
        VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, NULL, renderPass, framebuffer, renderArea, clearValueCount,
        clearValues};
    beginRenderPass(commandBuffer, &beginInfo, contents);
}

/// One submission, each wait semaphore waited for at its stage in `waitStages`.
static inline VkResult CVulkanQueueSubmit(
    PFN_vkQueueSubmit queueSubmit, VkQueue queue,
    uint32_t waitSemaphoreCount, const VkSemaphore *CVULKAN_SPAN(waitSemaphoreCount) waitSemaphores,
    const VkPipelineStageFlags *CVULKAN_SPAN(waitSemaphoreCount) waitStages,
    uint32_t commandBufferCount, const VkCommandBuffer *CVULKAN_SPAN(commandBufferCount) commandBuffers,
    uint32_t signalSemaphoreCount, const VkSemaphore *CVULKAN_SPAN(signalSemaphoreCount) signalSemaphores,
    VkFence fence
) {
    VkSubmitInfo submitInfo = {
        VK_STRUCTURE_TYPE_SUBMIT_INFO, NULL, waitSemaphoreCount, waitSemaphores, waitStages, commandBufferCount,
        commandBuffers, signalSemaphoreCount, signalSemaphores};
    return queueSubmit(queue, 1, &submitInfo, fence);
}

/// Presents each swapchain's image at the same index in `imageIndices`.
static inline VkResult CVulkanQueuePresent(
    PFN_vkQueuePresentKHR queuePresent, VkQueue queue,
    uint32_t waitSemaphoreCount, const VkSemaphore *CVULKAN_SPAN(waitSemaphoreCount) waitSemaphores,
    uint32_t swapchainCount, const VkSwapchainKHR *CVULKAN_SPAN(swapchainCount) swapchains,
    const uint32_t *CVULKAN_SPAN(swapchainCount) imageIndices
) {
    VkPresentInfoKHR presentInfo = {
        VK_STRUCTURE_TYPE_PRESENT_INFO_KHR, NULL, waitSemaphoreCount, waitSemaphores, swapchainCount, swapchains,
        imageIndices, NULL};
    return queuePresent(queue, &presentInfo);
}

/// Creates a graphics pipeline from its states.
///
/// The vertex input, color blend and dynamic states are made of their arrays.
static inline VkResult CVulkanCreateGraphicsPipeline(
    PFN_vkCreateGraphicsPipelines createGraphicsPipelines, VkDevice device, VkPipelineCache pipelineCache,
    VkPipelineLayout layout, VkRenderPass renderPass,
    uint32_t stageCount, const VkPipelineShaderStageCreateInfo *CVULKAN_SPAN(stageCount) stages,
    uint32_t vertexBindingCount,
    const VkVertexInputBindingDescription *CVULKAN_SPAN(vertexBindingCount) vertexBindings,
    uint32_t vertexAttributeCount,
    const VkVertexInputAttributeDescription *CVULKAN_SPAN(vertexAttributeCount) vertexAttributes,
    VkPipelineInputAssemblyStateCreateInfo inputAssembly, VkPipelineViewportStateCreateInfo viewport,
    VkPipelineRasterizationStateCreateInfo rasterization, VkPipelineMultisampleStateCreateInfo multisample,
    uint32_t blendAttachmentCount,
    const VkPipelineColorBlendAttachmentState *CVULKAN_SPAN(blendAttachmentCount) blendAttachments,
    uint32_t dynamicStateCount, const VkDynamicState *CVULKAN_SPAN(dynamicStateCount) dynamicStates,
    VkPipeline *pipeline
) {
    VkPipelineVertexInputStateCreateInfo vertexInput = {
        VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO, NULL, 0, vertexBindingCount, vertexBindings,
        vertexAttributeCount, vertexAttributes};
    VkPipelineColorBlendStateCreateInfo colorBlend = {
        VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, NULL, 0, VK_FALSE, VK_LOGIC_OP_CLEAR,
        blendAttachmentCount, blendAttachments, {0, 0, 0, 0}};
    VkPipelineDynamicStateCreateInfo dynamicState = {
        VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, NULL, 0, dynamicStateCount, dynamicStates};
    VkGraphicsPipelineCreateInfo pipelineInfo = {
        VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, NULL, 0, stageCount, stages, &vertexInput, &inputAssembly,
        NULL, &viewport, &rasterization, &multisample, NULL, &colorBlend, &dynamicState, layout, renderPass, 0,
        VK_NULL_HANDLE, 0};
    return createGraphicsPipelines(device, pipelineCache, 1, &pipelineInfo, NULL, pipeline);
}

#endif
