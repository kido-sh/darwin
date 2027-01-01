/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

namespace kido_vma2::hid {

/*
 * Stock macOS 27 AppleVirtIOInputKeyboard does not publish HIDDefaultBehavior,
 * which IOHIDFamily::_MatchPropertyTable requires for the generic DriverKit
 * "HID Keyboard Driver" personality in com.apple.AppleUserHIDDrivers.
 *
 * Sets HIDDefaultBehavior = true on AppleVirtIOInputKeyboard and its
 * IOHIDInterface (PrimaryUsagePage=1, PrimaryUsage=6, VendorID=0x05ac) and
 * re-registers the interface so stock AppleUserHIDEventDriver attaches natively.
 */
void enable_virtio_keyboard_matching() noexcept;

} // namespace kido_vma2::hid
