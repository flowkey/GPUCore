// Vulkan calls whose create infos point at further structs and arrays, taking those as parameters instead.
//
// Callers keep nothing alive across the call themselves. Each counted, noescape pointer is an array Swift passes with
// its count. Structs are passed by value. Each function pointer is the Vulkan function the wrapper calls.
//
// This file holds the calls for render passes, framebuffers, descriptors, queue submissions and presentation.
#ifndef CVULKAN_PASS_CALLS_H
#define CVULKAN_PASS_CALLS_H

#include <stdbool.h>
#include "vulkan/vulkan.h"

#ifndef CVULKAN_SPAN
#define CVULKAN_SPAN(count) __attribute__((__counted_by__(count))) __attribute__((noescape))
#endif

/// One graphics subpass drawing into `color`, resolved into `resolve` when `resolves`, with `stencil` when
/// `hasStencil`.
static inline VkResult CVulkanCreateRenderPass(
    PFN_vkCreateRenderPass createRenderPass, VkDevice device,
    uint32_t attachmentCount, const VkAttachmentDescription *CVULKAN_SPAN(attachmentCount) attachments,
    VkAttachmentReference color, bool resolves, VkAttachmentReference resolve, bool hasStencil,
    VkAttachmentReference stencil,
    uint32_t dependencyCount, const VkSubpassDependency *CVULKAN_SPAN(dependencyCount) dependencies,
    VkRenderPass *renderPass
) {
    VkSubpassDescription subpass = {
        0, VK_PIPELINE_BIND_POINT_GRAPHICS, 0, NULL, 1, &color, resolves ? &resolve : NULL,
        hasStencil ? &stencil : NULL, 0, NULL};

    VkRenderPassCreateInfo renderPassDescription = {
        VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, NULL, 0, attachmentCount, attachments, 1, &subpass, dependencyCount,
        dependencies};

    return createRenderPass(device, &renderPassDescription, NULL, renderPass);
}

static inline VkResult CVulkanCreateFramebuffer(
    PFN_vkCreateFramebuffer createFramebuffer, VkDevice device, VkRenderPass renderPass,
    uint32_t attachmentCount, const VkImageView *CVULKAN_SPAN(attachmentCount) attachments, uint32_t width,
    uint32_t height, VkFramebuffer *framebuffer
) {
    VkFramebufferCreateInfo framebufferDescription = {
        VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, NULL, 0, renderPass, attachmentCount, attachments, width, height, 1};

    return createFramebuffer(device, &framebufferDescription, NULL, framebuffer);
}

static inline void CVulkanBeginRenderPass(
    PFN_vkCmdBeginRenderPass beginRenderPass, VkCommandBuffer commandBuffer, VkRenderPass renderPass,
    VkFramebuffer framebuffer, VkRect2D renderArea,
    uint32_t clearValueCount, const VkClearValue *CVULKAN_SPAN(clearValueCount) clearValues,
    VkSubpassContents contents
) {
    VkRenderPassBeginInfo beginning = {
        VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, NULL, renderPass, framebuffer, renderArea, clearValueCount,
        clearValues};

    beginRenderPass(commandBuffer, &beginning, contents);
}

static inline VkResult CVulkanCreateDescriptorPool(
    PFN_vkCreateDescriptorPool createDescriptorPool, VkDevice device, VkDescriptorPoolCreateFlags flags,
    uint32_t maximumSetCount, uint32_t poolSizeCount,
    const VkDescriptorPoolSize *CVULKAN_SPAN(poolSizeCount) poolSizes, VkDescriptorPool *pool
) {
    VkDescriptorPoolCreateInfo poolDescription = {
        VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, flags, maximumSetCount, poolSizeCount, poolSizes};

    return createDescriptorPool(device, &poolDescription, NULL, pool);
}

/// One set per layout, into `sets`.
static inline VkResult CVulkanAllocateDescriptorSets(
    PFN_vkAllocateDescriptorSets allocateDescriptorSets, VkDevice device, VkDescriptorPool pool,
    uint32_t setCount, const VkDescriptorSetLayout *CVULKAN_SPAN(setCount) setLayouts, VkDescriptorSet *sets
) {
    VkDescriptorSetAllocateInfo allocation = {
        VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, pool, setCount, setLayouts};

    return allocateDescriptorSets(device, &allocation, sets);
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

/// One submission, each wait semaphore waited for at its stage in `waitStages`.
static inline VkResult CVulkanQueueSubmit(
    PFN_vkQueueSubmit queueSubmit, VkQueue queue,
    uint32_t waitSemaphoreCount, const VkSemaphore *CVULKAN_SPAN(waitSemaphoreCount) waitSemaphores,
    const VkPipelineStageFlags *CVULKAN_SPAN(waitSemaphoreCount) waitStages,
    uint32_t commandBufferCount, const VkCommandBuffer *CVULKAN_SPAN(commandBufferCount) commandBuffers,
    uint32_t signalSemaphoreCount, const VkSemaphore *CVULKAN_SPAN(signalSemaphoreCount) signalSemaphores,
    VkFence fence
) {
    VkSubmitInfo submission = {
        VK_STRUCTURE_TYPE_SUBMIT_INFO, NULL, waitSemaphoreCount, waitSemaphores, waitStages, commandBufferCount,
        commandBuffers, signalSemaphoreCount, signalSemaphores};

    return queueSubmit(queue, 1, &submission, fence);
}

/// Presents each swapchain's image at the same index in `imageIndices`.
static inline VkResult CVulkanQueuePresent(
    PFN_vkQueuePresentKHR queuePresent, VkQueue queue,
    uint32_t waitSemaphoreCount, const VkSemaphore *CVULKAN_SPAN(waitSemaphoreCount) waitSemaphores,
    uint32_t swapchainCount, const VkSwapchainKHR *CVULKAN_SPAN(swapchainCount) swapchains,
    const uint32_t *CVULKAN_SPAN(swapchainCount) imageIndices
) {
    VkPresentInfoKHR presentation = {
        VK_STRUCTURE_TYPE_PRESENT_INFO_KHR, NULL, waitSemaphoreCount, waitSemaphores, swapchainCount, swapchains,
        imageIndices, NULL};

    return queuePresent(queue, &presentation);
}

#endif
