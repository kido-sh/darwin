/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include <IOKit/IOLib.h>
#include <IOKit/IOService.h>
#include <mach/kmod.h>

class KidoAuxKCTest : public IOService {
    OSDeclareDefaultStructors(KidoAuxKCTest)
public:
    bool init(OSDictionary *dictionary = nullptr) override;
    bool start(IOService *provider) override;
    void stop(IOService *provider) override;
};

#define super IOService
OSDefineMetaClassAndStructors(KidoAuxKCTest, IOService)

bool KidoAuxKCTest::init(OSDictionary *dictionary) {
    if (!super::init(dictionary))
        return false;
    IOLog("[kido:auxkc] KidoAuxKCTest::init() called!\n");
    return true;
}

bool KidoAuxKCTest::start(IOService *provider) {
    if (!super::start(provider))
        return false;
    IOLog("[kido:auxkc] hello from in-memory AuxKC!\n");
    registerService();
    return true;
}

void KidoAuxKCTest::stop(IOService *provider) {
    IOLog("[kido:auxkc] KidoAuxKCTest::stop() called!\n");
    super::stop(provider);
}

static kern_return_t kido_auxkc_start(kmod_info_t *ki, void *d) {
    (void)ki;
    (void)d;
    IOLog("[kido:auxkc] kmod_start invoked!\n");
    return KERN_SUCCESS;
}

static kern_return_t kido_auxkc_stop(kmod_info_t *ki, void *d) {
    (void)ki;
    (void)d;
    return KERN_SUCCESS;
}

extern "C" {
    __attribute__((used, visibility("default")))
    kmod_info_t kmod_info = {
        nullptr,
        KMOD_INFO_VERSION,
        0,
        "com.kido.driver.KidoAuxKCTest",
        "1.0.0",
        -1,
        nullptr,
        0,
        0,
        0,
        kido_auxkc_start,
        kido_auxkc_stop,
    };
}
