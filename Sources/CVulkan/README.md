# CVulkan

The Vulkan C headers for `GPUCoreVulkan`, header version 1.3.275, copied unchanged from the Android NDK r27d sysroot
(`toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/{vulkan,vk_video}`). Only the files that `vulkan/vulkan.h`
reaches on Linux and Android are kept: `vulkan.h`, `vk_platform.h`, `vulkan_core.h`, `vulkan_android.h` and
`vk_video/*`.

License: Apache-2.0 OR MIT (Khronos Group; SPDX lines in each header).

`CVulkan.h` defines `VK_NO_PROTOTYPES`, so the module declares only types, constants and `PFN_vk*` function pointer
types. Nothing links libvulkan: the loader is opened with `dlopen` at run time.
