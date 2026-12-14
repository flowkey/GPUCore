// The Khronos Vulkan headers without prototypes.
//
// The headers are version 1.3.275, copied from the Android NDK r27d sysroot. Nothing links libvulkan. The loader is
// opened at run time and every entry point looked up (VulkanLoader.swift).
#ifndef CVULKAN_H
#define CVULKAN_H

#define VK_NO_PROTOTYPES 1
// Non-dispatchable handles are 64-bit integers on every platform, as on 32-bit ones, so that Swift sees them as the
// `Sendable` numbers they are rather than as pointers.
#define VK_USE_64_BIT_PTR_DEFINES 0
#if defined(__ANDROID__)
#define VK_USE_PLATFORM_ANDROID_KHR 1
#endif
#include "vulkan/vulkan.h"
#include "CVulkanDeviceCalls.h"
#include "CVulkanPipelineCalls.h"
#include "CVulkanPassCalls.h"

#endif
