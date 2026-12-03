// Vulkan calls whose create infos point at further structs and arrays, taking those as parameters instead.
//
// Callers keep nothing alive across the call themselves. Each counted, noescape pointer is an array Swift passes with
// its count. Structs are passed by value. Each function pointer is the Vulkan function the wrapper calls.
//
// This file: instances, devices, and the import of Android hardware buffers.
#ifndef CVULKAN_DEVICE_CALLS_H
#define CVULKAN_DEVICE_CALLS_H

#include <stdbool.h>
#include "vulkan/vulkan.h"

#ifndef CVULKAN_SPAN
#define CVULKAN_SPAN(count) __attribute__((__counted_by__(count))) __attribute__((noescape))
#endif

/// Chains `messenger` when `chainsMessenger`, and validation of synchronization in `synchronizationValidationLayer`
/// when it isn't NULL.
static inline VkResult CVulkanCreateInstance(
    PFN_vkCreateInstance createInstance, VkApplicationInfo application,
    uint32_t layerCount, const char *const *CVULKAN_SPAN(layerCount) layers,
    uint32_t extensionCount, const char *const *CVULKAN_SPAN(extensionCount) extensions,
    bool chainsMessenger, VkDebugUtilsMessengerCreateInfoEXT messenger, const char *synchronizationValidationLayer,
    VkInstance *instance
) {
    VkBool32 validatesSynchronization = VK_TRUE;
    VkLayerSettingEXT synchronizationSetting = {
        synchronizationValidationLayer, "validate_sync", VK_LAYER_SETTING_TYPE_BOOL32_EXT, 1,
        &validatesSynchronization};
    VkLayerSettingsCreateInfoEXT layerSettings = {
        VK_STRUCTURE_TYPE_LAYER_SETTINGS_CREATE_INFO_EXT, NULL, 1, &synchronizationSetting};
    const void *chainedSettings = synchronizationValidationLayer ? &layerSettings : NULL;
    messenger.pNext = chainedSettings;
    VkInstanceCreateInfo instanceInfo = {
        VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, chainsMessenger ? (const void *)&messenger : chainedSettings, 0,
        &application, layerCount, layers, extensionCount, extensions};
    return createInstance(&instanceInfo, NULL, instance);
}

/// One queue per priority in `queueFamily`, with `ycbcrFeatures` chained when `chainsYcbcrFeatures`.
static inline VkResult CVulkanCreateDevice(
    PFN_vkCreateDevice createDevice, VkPhysicalDevice physicalDevice, uint32_t queueFamily,
    uint32_t queueCount, const float *CVULKAN_SPAN(queueCount) queuePriorities,
    uint32_t extensionCount, const char *const *CVULKAN_SPAN(extensionCount) extensions,
    bool chainsYcbcrFeatures, VkPhysicalDeviceSamplerYcbcrConversionFeatures ycbcrFeatures, VkDevice *device
) {
    VkDeviceQueueCreateInfo queueInfo = {
        VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, NULL, 0, queueFamily, queueCount, queuePriorities};
    VkDeviceCreateInfo deviceInfo = {
        VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, chainsYcbcrFeatures ? &ycbcrFeatures : NULL, 0, 1, &queueInfo, 0, NULL,
        extensionCount, extensions, NULL};
    return createDevice(physicalDevice, &deviceInfo, NULL, device);
}

/// Fills `ycbcrFeatures` through `vkGetPhysicalDeviceFeatures2`, chained to the core features it discards.
static inline void CVulkanGetSamplerYcbcrConversionFeatures(
    PFN_vkGetPhysicalDeviceFeatures2 getFeatures, VkPhysicalDevice physicalDevice,
    VkPhysicalDeviceSamplerYcbcrConversionFeatures *ycbcrFeatures
) {
    ycbcrFeatures->sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SAMPLER_YCBCR_CONVERSION_FEATURES;
    ycbcrFeatures->pNext = NULL;
    VkPhysicalDeviceFeatures2 features = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, ycbcrFeatures};
    getFeatures(physicalDevice, &features);
}

#if defined(VK_USE_PLATFORM_ANDROID_KHR)
/// Fills `properties`, and the `formatProperties` chained to it, for `buffer`.
static inline VkResult CVulkanGetHardwareBufferProperties(
    PFN_vkGetAndroidHardwareBufferPropertiesANDROID getProperties, VkDevice device,
    const struct AHardwareBuffer *buffer, VkAndroidHardwareBufferPropertiesANDROID *properties,
    VkAndroidHardwareBufferFormatPropertiesANDROID *formatProperties
) {
    formatProperties->sType = VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_FORMAT_PROPERTIES_ANDROID;
    formatProperties->pNext = NULL;
    properties->sType = VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_PROPERTIES_ANDROID;
    properties->pNext = formatProperties;
    return getProperties(device, buffer, properties);
}

/// A conversion of the hardware buffers of `externalFormat`.
static inline VkResult CVulkanCreateExternalFormatConversion(
    PFN_vkCreateSamplerYcbcrConversion createConversion, VkDevice device,
    VkSamplerYcbcrConversionCreateInfo conversionInfo, VkExternalFormatANDROID externalFormat,
    VkSamplerYcbcrConversion *conversion
) {
    conversionInfo.pNext = &externalFormat;
    return createConversion(device, &conversionInfo, NULL, conversion);
}

/// An image to bind a hardware buffer's memory to.
static inline VkResult CVulkanCreateExternalImage(
    PFN_vkCreateImage createImage, VkDevice device, VkImageCreateInfo imageInfo,
    VkExternalMemoryImageCreateInfo externalMemory, VkExternalFormatANDROID externalFormat, VkImage *image
) {
    externalMemory.pNext = &externalFormat;
    imageInfo.pNext = &externalMemory;
    return createImage(device, &imageInfo, NULL, image);
}

/// Memory of a hardware buffer, dedicated to the image in `dedicated`.
static inline VkResult CVulkanImportHardwareBufferMemory(
    PFN_vkAllocateMemory allocateMemory, VkDevice device, VkMemoryAllocateInfo allocateInfo,
    VkImportAndroidHardwareBufferInfoANDROID importInfo, VkMemoryDedicatedAllocateInfo dedicated,
    VkDeviceMemory *memory
) {
    importInfo.pNext = &dedicated;
    allocateInfo.pNext = &importInfo;
    return allocateMemory(device, &allocateInfo, NULL, memory);
}
#endif

/// A sampler that converts with `conversion`.
static inline VkResult CVulkanCreateConvertingSampler(
    PFN_vkCreateSampler createSampler, VkDevice device, VkSamplerCreateInfo samplerInfo,
    VkSamplerYcbcrConversionInfo conversion, VkSampler *sampler
) {
    samplerInfo.pNext = &conversion;
    return createSampler(device, &samplerInfo, NULL, sampler);
}

/// An image view that converts with `conversion`.
static inline VkResult CVulkanCreateConvertingImageView(
    PFN_vkCreateImageView createImageView, VkDevice device, VkImageViewCreateInfo viewInfo,
    VkSamplerYcbcrConversionInfo conversion, VkImageView *view
) {
    viewInfo.pNext = &conversion;
    return createImageView(device, &viewInfo, NULL, view);
}

#endif
