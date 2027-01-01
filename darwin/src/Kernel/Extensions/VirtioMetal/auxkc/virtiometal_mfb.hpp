/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#if !defined(KIDO_VMA2_HOST_TEST)
#include "kido_auxkc_kpi.hpp"

namespace kido_vma2::mfb {

bool register_framebuffer(IOService *provider) noexcept;

} // namespace kido_vma2::mfb
#endif
