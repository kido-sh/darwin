/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <IOKit/IOLib.h>
#include <mach/kmod.h>

static kern_return_t kido_virtio_drivers_start(kmod_info_t *ki, void *d) {
    (void)ki;
    (void)d;
    IOLog("[kido:auxkc] KidoVirtioDrivers.kext started\n");
    return KERN_SUCCESS;
}

static kern_return_t kido_virtio_drivers_stop(kmod_info_t *ki, void *d) {
    (void)ki;
    (void)d;
    IOLog("[kido:auxkc] KidoVirtioDrivers.kext stopped\n");
    return KERN_SUCCESS;
}

extern "C" {
__attribute__((used, visibility("default")))
kmod_info_t kmod_info = {
    nullptr,
    KMOD_INFO_VERSION,
    0,
    "com.kido.driver.KidoVirtioDrivers",
    "1.0.0",
    -1,
    nullptr,
    0,
    0,
    0,
    kido_virtio_drivers_start,
    kido_virtio_drivers_stop,
};
}
