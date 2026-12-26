# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0

add_kext_bundle(VirtioNPU.kext INFO_PLIST Info.plist KERNEL_PRIVATE
    BUNDLE_IDENTIFIER sh.kido.driver.virtionpu BUNDLE_VERSION 1.0.0)
set_property(TARGET VirtioNPU.kext PROPERTY OUTPUT_NAME VirtioNPU)

target_sources(VirtioNPU.kext PRIVATE
    IOVirtIONPU.cpp
    IOVirtIONPUUserClient.cpp
)

target_include_directories(VirtioNPU.kext PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/../IOPCIFamily/include
    ${CMAKE_CURRENT_SOURCE_DIR}/../IOVirtIOFamily
    ${CMAKE_CURRENT_SOURCE_DIR}/../../xnu/EXTERNAL_HEADERS)
target_link_libraries(VirtioNPU.kext PRIVATE xnu_kernel_private_headers)
target_compile_definitions(VirtioNPU.kext PRIVATE __PRIVATE_SPI__)
set_property(TARGET VirtioNPU.kext PROPERTY CXX_STANDARD 14)
add_dependencies(VirtioNPU.kext IOVirtIOFamily.kext)
install(TARGETS VirtioNPU.kext DESTINATION System/Library/Extensions COMPONENT BaseSystem)
