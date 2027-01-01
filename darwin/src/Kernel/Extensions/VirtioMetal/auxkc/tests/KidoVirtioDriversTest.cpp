/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */
#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>

#include "virtio_pci.hpp"
#include "virtiometal_accel.hpp"
#include "gl_surface.hpp"
#include "iosurface_pageoff.hpp"
#include "mfb_internal.hpp"
#include "virtiometal_nvram.hpp"

using namespace kido_vma2;

namespace {

void test_virtqueue_ring_framing() {
    constexpr uint16_t kQSize = 8u;
    alignas(16) VRingDesc desc[kQSize]{};
    alignas(16) uint8_t avail_buf[sizeof(VRingAvailHdr) + sizeof(uint16_t) * kQSize]{};
    alignas(16) uint8_t used_buf[sizeof(VRingUsedHdr) + sizeof(VRingUsedElem) * kQSize]{};

    auto *avail = reinterpret_cast<VRingAvailHdr *>(avail_buf);
    auto *used  = reinterpret_cast<VRingUsedHdr *>(used_buf);

    SplitVirtQueue vq{};
    vq.init_ring(desc, avail, used, kQSize);
    assert(vq.num_free == kQSize);
    assert(avail->flags == kVRingAvailNoIrq);
    assert(avail->idx == 0u);

    /* Direct 3-segment RPC chain: req(R) + in(R) + resp(W). */
    const VirtIOChainSeg segs[3] = {
        {0x100000ULL, sizeof(struct kmtl_req_hdr), false, false},
        {0x101000ULL, 256u, false, false},
        {0x102000ULL, sizeof(struct kmtl_resp_hdr), true, false},
    };
    const int head0 = vq.push_chain(segs, 3u);
    assert(head0 == 0);
    assert(vq.num_free == kQSize - 3u);
    assert(avail->idx == 1u);
    assert(desc[0].addr == 0x100000ULL && desc[0].flags == kVRingDescNext && desc[0].next == 1u);
    assert(desc[1].addr == 0x101000ULL && desc[1].flags == kVRingDescNext && desc[1].next == 2u);
    assert(desc[2].addr == 0x102000ULL && desc[2].flags == kVRingDescWrite && desc[2].next == 0u);

    /* Indirect descriptor table chain for large scatter-gather submissions. */
    VRingDesc ind_table[4]{};
    const VirtIOChainSeg sg[4] = {
        {0x200000ULL, 40u, false, false},
        {0x204000ULL, 16384u, false, false},
        {0x208000ULL, 16384u, false, false},
        {0x20c000ULL, 32u, true, false},
    };
    assert(SplitVirtQueue::build_indirect_table(ind_table, 4u, sg, 4u) == 4u);
    assert(ind_table[0].flags == kVRingDescNext && ind_table[0].next == 1u);
    assert(ind_table[2].flags == kVRingDescNext && ind_table[2].next == 3u);
    assert(ind_table[3].flags == kVRingDescWrite && ind_table[3].next == 0u);

    const VirtIOChainSeg ind_seg = {0x300000ULL, 4u * sizeof(VRingDesc), false, true};
    const int head1 = vq.push_chain(&ind_seg, 1u);
    assert(head1 == 3);
    assert(desc[3].flags == kVRingDescIndirect);
    assert(vq.num_free == kQSize - 4u);

    /* Reject oversized chain when insufficient free descriptors remain. */
    const VirtIOChainSeg too_big[5] = {
        {1, 1, false, false}, {2, 1, false, false}, {3, 1, false, false},
        {4, 1, false, false}, {5, 1, true, false},
    };
    assert(vq.push_chain(too_big, 5u) == -1);

    /* Simulate device completing chains out of order and verify recycling across wraparound. */
    auto *used_ring = reinterpret_cast<VRingUsedElem *>(used + 1);
    used_ring[0] = {static_cast<uint32_t>(head1), 32u};
    used_ring[1] = {static_cast<uint32_t>(head0), 32u};
    __atomic_store_n(&used->idx, static_cast<uint16_t>(2u), __ATOMIC_RELEASE);

    uint16_t popped_id = 0u;
    uint32_t popped_len = 0u;
    assert(vq.pop_used(&popped_id, &popped_len));
    assert(popped_id == static_cast<uint16_t>(head1) && popped_len == 32u);
    vq.free_chain(popped_id);

    assert(vq.pop_used(&popped_id, &popped_len));
    assert(popped_id == static_cast<uint16_t>(head0) && popped_len == 32u);
    vq.free_chain(popped_id);
    assert(vq.num_free == kQSize);
    assert(!vq.pop_used(&popped_id, &popped_len));

    /* Stress 32 wraparound cycles. */
    for (uint32_t iter = 0; iter < 32u; ++iter) {
        const int h = vq.push_chain(segs, 2u);
        assert(h >= 0);
        const uint16_t u_slot = static_cast<uint16_t>(used->idx & (kQSize - 1u));
        used_ring[u_slot] = {static_cast<uint32_t>(h), 40u};
        __atomic_store_n(&used->idx, static_cast<uint16_t>(used->idx + 1u), __ATOMIC_RELEASE);
        assert(vq.pop_used(&popped_id, &popped_len));
        assert(popped_id == static_cast<uint16_t>(h));
        vq.free_chain(popped_id);
        assert(vq.num_free == kQSize);
    }
    std::printf("[PASS] test_virtqueue_ring_framing\n");
}

void test_kmtl_proto_marshalling() {
    static_assert(sizeof(struct kmtl_req_hdr) == 40u);
    static_assert(sizeof(struct kmtl_resp_hdr) == 32u);
    static_assert(sizeof(struct kmtl_device_config) == 80u);
    static_assert(sizeof(struct kmtl_uc_call) == 64u);
    static_assert(sizeof(struct kmtl_surface_desc) == 32u);
    static_assert(sizeof(struct kmtl_drawable_info) == 32u);
    static_assert(sizeof(struct kmtl_present_req) == 32u);
    static_assert(sizeof(struct kmtl_iosurface_import_req) == 24u);
    static_assert(sizeof(struct kmtl_iosurface_dirty_req) == 48u);
    static_assert(sizeof(struct kmtl_pageoff_stats) == 64u);
    static_assert(sizeof(struct kmtl_queue_completion) == 64u);

    struct kmtl_req_hdr req{};
    kmtl_init_req(&req, KMTL_OP_CREATE_SURFACE, 7u, 0x1234ULL, 1920ULL, 1080ULL);
    assert(req.magic == KMTL_MAGIC);
    assert(req.version == KMTL_PROTO_VERSION);
    assert(req.opcode == KMTL_OP_CREATE_SURFACE);
    assert(req.client_id == 7u);
    assert(req.handle == 0x1234ULL);
    assert(req.arg0 == 1920ULL && req.arg1 == 1080ULL);

    /* Valid opcode payload bounds. */
    assert(kmtl_validate_opcode_bounds(KMTL_OP_GET_DEVICE_INFO, 0u, sizeof(struct kmtl_device_info)));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_CREATE_BUFFER, 0u, 0u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_CREATE_BUFFER, 0u, sizeof(struct kmtl_gpu_address_resp)));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_CREATE_LIBRARY_DATA, 65536u, 4096u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_CREATE_SURFACE, sizeof(struct kmtl_surface_desc), sizeof(struct kmtl_surface_info)));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_IMPORT_IOSURFACE, sizeof(struct kmtl_iosurface_import_req), sizeof(struct kmtl_iosurface_info)));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_ACQUIRE_DRAWABLE, 0u, sizeof(struct kmtl_drawable_info)));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_PRESENT_DRAWABLE, sizeof(struct kmtl_present_req), 0u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_COMMIT_COMMAND_BUFFER, 4096u, 0u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_WRITE_BUFFER, 4096u, 0u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_WRITE_BUFFER, KMTL_MAX_IN_PAYLOAD, 4096u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_READ_BUFFER, 0u, 4096u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_READ_BUFFER, 0u, KMTL_MAX_OUT_PAYLOAD));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_DIFF_BUFFER, sizeof(struct kmtl_buf_diff_req), 0u));
    assert(kmtl_validate_opcode_bounds(KMTL_OP_DIFF_BUFFER, sizeof(struct kmtl_buf_diff_req) + 65536u, 1024u));

    /* Reject malformed sizes and unknown opcodes. */
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_GET_DEVICE_INFO, 4u, 256u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_CREATE_BUFFER, 0u, 8u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_CREATE_BUFFER, 0u, 32u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_CREATE_SURFACE, 16u, 32u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_PRESENT_DRAWABLE, 8u, 0u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_IMPORT_IOSURFACE, 8u, 48u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_COMMIT_COMMAND_BUFFER, KMTL_MAX_CMD_PAYLOAD + 1u, 0u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_WRITE_BUFFER, KMTL_MAX_IN_PAYLOAD + 1u, 0u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_READ_BUFFER, 4u, 4096u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_READ_BUFFER, 0u, KMTL_MAX_OUT_PAYLOAD + 1u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_DIFF_BUFFER, sizeof(struct kmtl_buf_diff_req) - 1u, 64u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_DIFF_BUFFER, KMTL_MAX_IN_PAYLOAD + 1u, 64u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_DIFF_BUFFER, sizeof(struct kmtl_buf_diff_req), KMTL_MAX_OUT_PAYLOAD + 1u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_POLL_INPUT, 0u, 0u));
    assert(!kmtl_validate_opcode_bounds(KMTL_OP_POLL_INPUT, 0u, 256u));
    assert(!kmtl_validate_opcode_bounds(0xdeadbeefu, 0u, 0u));
    std::printf("[PASS] test_kmtl_proto_marshalling\n");
}

void test_mfb_multi_build_swap_abi() {
    static_assert(mfb::mfb_instance_size_for_class(0x1de0u) == 0x2000u);
    static_assert(mfb::mfb_instance_size_for_class(0x23a0u) == 0x2800u);
    static_assert(mfb::mfb_instance_size_for_class(0x23a0u) >= 0x23a0u + 0x200u);

    constexpr mfb::MfbSwapAbi kAbiA{0x6e0u, 0x98u, 0x9cu, 0x14cu, 0x150u};
    constexpr mfb::MfbSwapAbi kAbiB{0x830u, 0xd8u, 0xdcu, 0x18cu, 0x190u};

    for (const auto &abi : {kAbiA, kAbiB}) {
        std::vector<uint32_t> words(abi.struct_size / 4u, 0u);
        words[abi.off_ticket / 4u]          = 42u;
        words[abi.off_surface_ids / 4u + 0] = 777u;
        words[abi.off_surface_ids / 4u + 1] = 888u;
        words[abi.off_updates / 4u]         = 0x3u;
        words[abi.off_disabled / 4u]        = 0x2u;

        mfb::DecodedSwapSubmit dec{};
        assert(mfb::decode_swap_submit_struct(words.data(), abi.struct_size, abi, dec));
        assert(dec.ticket == 42u);
        assert(dec.surface_ids[0] == 777u && dec.surface_ids[1] == 888u);
        assert(dec.updates == 0x3u && dec.disabled == 0x2u);

        mfb::DecodedSwapSubmit known_dec{};
        assert(mfb::decode_swap_submit_known(words.data(), abi.struct_size, known_dec));
        assert(known_dec.ticket == 42u && known_dec.surface_ids[0] == 777u);

        /* Mismatched struct size must reject cleanly. */
        assert(!mfb::decode_swap_submit_struct(words.data(), abi.struct_size - 4u, abi, dec));
        assert(!mfb::decode_swap_submit_known(words.data(), abi.struct_size - 4u, dec));
        assert(!mfb::decode_swap_submit_struct(nullptr, abi.struct_size, abi, dec));
    }

    /* Out-of-bounds or unaligned ABI descriptor must fail closed. */
    constexpr mfb::MfbSwapAbi kBadAbi{0x100u, 0xfcu, 0xf8u, 0x100u, 0x104u};
    std::vector<uint32_t> small(0x40u, 0u);
    mfb::DecodedSwapSubmit dec{};
    assert(!mfb::decode_swap_submit_struct(small.data(), 0x100u, kBadAbi, dec));
    std::printf("[PASS] test_mfb_multi_build_swap_abi\n");
}

void test_mfb_swap_receipts_and_notify_table() {
    mfb::SwapReceipts sr{};
    assert(!sr.open && sr.issued == 0u && sr.accepted == 0u);
    assert(!sr.claim(1u));
    assert(!sr.ready(1u, 0ULL));

    const uint32_t t1 = sr.begin();
    assert(t1 == 1u && sr.open);
    assert(sr.begin() == 0u); /* already open */
    assert(!sr.claim(2u));    /* wrong ticket */
    assert(sr.claim(t1) && !sr.open);
    assert(!sr.ready(t1, 0x80000000ULL));
    sr.complete(t1);
    assert(sr.accepted == t1);
    assert(sr.ready(t1, 0ULL));
    assert(sr.ready(t1, 0x80000000ULL));
    assert(sr.ready(t1, 0x80000001ULL));

    /* Advance 16 tickets and verify 16-entry sliding completion history bitmask. */
    for (uint32_t i = 0u; i < 16u; ++i) {
        const uint32_t tk = sr.begin();
        assert(tk == 2u + i);
        assert(sr.claim(tk));
        if ((i & 1u) == 0u)
            sr.complete(tk);
    }
    assert(!sr.ready(t1, 0x80000000ULL)); /* aged out (>= 16) */
    assert(sr.ready(16u, 0x80000000ULL)); /* completed */
    assert(!sr.ready(17u, 0x80000000ULL)); /* not completed */
    assert(sr.ready(16u, 0ULL));          /* exact accepted == 16 */
    assert(!sr.ready(14u, 0ULL));         /* mode 0 checks ticket == accepted only */
    assert(sr.ready(14u, 0x80000000ULL)); /* mode 0x80000000 checks 16-entry history */
    assert(sr.accepted == 16u);

    const uint32_t tc = sr.begin();
    assert(tc == 18u && sr.open);
    sr.cancel_all();
    assert(!sr.open);

    /* Multi-type notification table (HotPlug type 0 + VSync type 5 independent). */
    mfb::MfbNotifyTable<int> tbl{};
    int clientA = 1;
    int portHP1 = 10, portHP2 = 11, portVS = 20, portPwr = 30;
    int released_port = 0;
    auto release_fn = [&](int *p) { released_port = *p; };

    assert(tbl.register_port(&clientA, mfb::kNotifyTypes, &portHP1, release_fn) == mfb::kNotifyRetBadArgument);
    assert(tbl.register_port(&clientA, mfb::kNotifyHotPlug, &portHP1, release_fn) == mfb::kNotifyRetSuccess);
    assert(tbl.register_port(&clientA, mfb::kNotifyVSync, &portVS, release_fn) == mfb::kNotifyRetSuccess);
    assert(tbl.register_port(&clientA, 1u, &portPwr, release_fn) == mfb::kNotifyRetSuccess);
    assert(released_port == 0);

    auto make_ref = [](int *p, uint64_t cb, uint64_t rc, uint64_t out[8]) {
        out[0] = static_cast<uint64_t>(*p);
        out[1] = cb;
        out[2] = rc;
    };
    assert(tbl.set_notify(&clientA, 0x1111ULL, 0x2222ULL, mfb::kNotifyHotPlug, make_ref) == mfb::kNotifyRetSuccess);
    assert(tbl.set_notify(&clientA, 0x3333ULL, 0x4444ULL, mfb::kNotifyVSync, make_ref) == mfb::kNotifyRetSuccess);
    /* Ignored notification types (e.g. power=1) succeed without disturbing HotPlug/VSync. */
    assert(tbl.set_notify(&clientA, 0x5555ULL, 0ULL, 1u, make_ref) == mfb::kNotifyRetSuccess);

    uint32_t hp_hits = 0u, vs_hits = 0u;
    tbl.for_each_hotplug([&](auto &e) { assert(e.hotplug_ref[0] == 10ULL && e.hotplug_ref[1] == 0x1111ULL); ++hp_hits; });
    tbl.for_each_vsync([&](auto &e) { assert(e.vsync_ref[0] == 20ULL && e.vsync_ref[1] == 0x3333ULL); ++vs_hits; });
    assert(hp_hits == 1u && vs_hits == 1u);

    /* Replacing HotPlug port releases old HotPlug port and disarms HotPlug only (VSync stays armed). */
    assert(tbl.register_port(&clientA, mfb::kNotifyHotPlug, &portHP2, release_fn) == mfb::kNotifyRetSuccess);
    assert(released_port == 10);
    hp_hits = vs_hits = 0u;
    tbl.for_each_hotplug([&](auto &) { ++hp_hits; });
    tbl.for_each_vsync([&](auto &) { ++vs_hits; });
    assert(hp_hits == 0u && vs_hits == 1u);

    /* Remove releases all 3 registered ports cleanly. */
    uint32_t drop_count = 0u;
    tbl.remove(&clientA, [&](int *) { ++drop_count; });
    assert(drop_count == 3u);
    assert(tbl.find(&clientA) == nullptr);

    /* Pure-integer IEEE-754 float DPI encoding & IOAVVideoTimingData 26B131 layout. */
    assert(mfb::u32_to_f32_bits(0u) == 0u);
    assert(mfb::u32_to_f32_bits(96u) == 0x42c00000u);
    assert(mfb::u32_to_f32_bits(144u) == 0x43100000u);

    uint32_t tw[20]{};
    mfb::fill_ioav_timing_words(mfb::kModes[0], tw);
    assert(tw[0] == 0u);          /* progressive (non-interlaced) */
    assert(tw[1] == 2200u);       /* h_total */
    assert(tw[2] == 1920u);       /* h_active */
    assert(tw[3] == 44u);         /* h_sync_width */
    assert(tw[4] == 148u);        /* h_back_porch */
    assert(tw[5] == 88u);         /* h_front_porch */
    assert(tw[9] == 1125u);       /* v_total */
    assert(tw[10] == 1080u);      /* v_active */
    assert(tw[11] == 5u);         /* v_sync_width */
    assert(tw[12] == 36u);        /* v_back_porch */
    assert(tw[13] == 4u);         /* v_front_porch */
    assert(tw[14] == (60u << 16));/* 60.0 Hz in 16.16 */
    assert(tw[17] == 148500000u); /* 148.5 MHz CEA-861 pixel clock */

    /* Verify 120 Hz mode timing encoding and frame period helper. */
    uint32_t tw120[20]{};
    mfb::fill_ioav_timing_words(mfb::kModes[1], tw120);
    assert(tw120[2] == 1920u && tw120[10] == 1080u);
    assert(tw120[14] == (120u << 16));
    assert(tw120[17] == 297000000u);
    assert(mfb::refresh_mhz_to_frame_ns(mfb::kRefreshMhz60) == 16666666ULL);
    assert(mfb::refresh_mhz_to_frame_ns(mfb::kRefreshMhz120) == 8333333ULL);
    assert(mfb::refresh_mhz_to_frame_ns(0u) == mfb::kVsyncFrameNs);

    /* Verify 8-entry IOSurface import LRU cache (hits, misses, eviction, clear). */
    mfb::IosurfaceImportCache cache{};
    uint64_t h = 0ULL;
    uint32_t cw = 0u, ch = 0u, cpf = 0u;
    assert(!cache.lookup(0ULL, 0ULL, h, cw, ch, cpf));
    assert(!cache.lookup(1ULL, 2ULL, h, cw, ch, cpf));
    for (uint64_t i = 1ULL; i <= mfb::kImportCacheSize; ++i) {
        assert(cache.insert(i, i * 10ULL, 1000ULL + i, 1920u, 1080u, 115u) == 0ULL);
    }
    /* Touch entry 1 so entry 2 becomes the LRU victim. */
    assert(cache.lookup(1ULL, 10ULL, h, cw, ch, cpf));
    assert(h == 1001ULL && cw == 1920u && ch == 1080u && cpf == 115u);

    /* Inserting 9th distinct token evicts entry 2 (handle 1002). */
    assert(cache.insert(9ULL, 90ULL, 1009ULL, 2560u, 1440u, 80u) == 1002ULL);
    assert(!cache.lookup(2ULL, 20ULL, h, cw, ch, cpf));
    assert(cache.lookup(9ULL, 90ULL, h, cw, ch, cpf) && h == 1009ULL && cw == 2560u);

    /* Explicit token eviction returns handle and removes entry. */
    assert(cache.evict_token(9ULL, 90ULL) == 1009ULL);
    assert(!cache.lookup(9ULL, 90ULL, h, cw, ch, cpf));

    /* Clear destroys all remaining valid handles (7 left). */
    uint32_t cleared = 0u;
    cache.clear([&](uint64_t dropped) {
        assert(dropped >= 1001ULL && dropped <= 1008ULL);
        ++cleared;
    });
    assert(cleared == 7u);
    assert(!cache.lookup(1ULL, 10ULL, h, cw, ch, cpf));

    std::printf("[PASS] test_mfb_swap_receipts_and_notify_table\n");
}

void test_nvram_chrp_v2_bank() {
    static_assert(nvram::in_bank(0u, 0x4000u, 0x4000u));
    static_assert(nvram::in_bank(0x3fffu, 1u, 0x4000u));
    static_assert(!nvram::in_bank(0u, 0u, 0x4000u));
    static_assert(!nvram::in_bank(0x4000u, 1u, 0x4000u));
    static_assert(!nvram::in_bank(1u, UINT64_MAX, 0x4000u));

    std::vector<uint8_t> bank(nvram::kDefaultBankSize, 0xa5u);
    assert(nvram::build_chrp_v2_bank(bank.data(), nvram::kDefaultBankSize, 1u));

    /* Verify CHRP-v2 header signature, checksum, partition names, and Adler-32. */
    assert(bank[0] == 0x5au);
    assert(bank[1] == nvram::chrp_header_checksum(bank.data()));
    assert(std::memcmp(bank.data() + 4, "2nvram", 6) == 0);
    assert(bank[0x20] == 0x70u);
    assert(bank[0x21] == nvram::chrp_header_checksum(bank.data() + 0x20));
    assert(std::memcmp(bank.data() + 0x24, "2common", 7) == 0);
    assert(bank[0x2000] == 0x70u);
    assert(bank[0x2001] == nvram::chrp_header_checksum(bank.data() + 0x2000));
    assert(std::memcmp(bank.data() + 0x2004, "2system", 7) == 0);

    uint32_t stored_crc = 0u;
    std::memcpy(&stored_crc, bank.data() + 16, sizeof(stored_crc));
    assert(stored_crc == nvram::adler32_bytes(bank.data() + 20, nvram::kDefaultBankSize - 20u));

    /* Reject undersized or misaligned banks. */
    assert(!nvram::build_chrp_v2_bank(bank.data(), 0x200u));
    assert(!nvram::build_chrp_v2_bank(bank.data(), 0x4004u));

    /* Verify 64 KiB CHRP-v2 bank and differential MMIO mirroring. */
    std::vector<uint8_t> bank64(0x10000u, 0u);
    assert(nvram::build_chrp_v2_bank(bank64.data(), 0x10000u, 1u));
    std::vector<uint8_t> mmio64(bank64.begin(), bank64.end());
    std::vector<uint8_t> updated(bank64.begin(), bank64.end());
    const char *kv = "kido-test=ok";
    std::memcpy(updated.data() + 0x40u, kv, 13u);
    const size_t diff_bytes = nvram::mirror_diff_to_mmio(
        bank64.data(), mmio64.data(), 0u, updated.data(), updated.size());
    assert(diff_bytes == 12u); /* 12 non-zero bytes -> 3 aligned 32-bit words; trailing NUL unchanged */
    assert(bank64 == updated);
    assert(mmio64 == updated);
    /* Second identical write triggers zero MMIO traffic. */
    assert(nvram::mirror_diff_to_mmio(bank64.data(), mmio64.data(), 0u, updated.data(), updated.size()) == 0u);

    std::printf("[PASS] test_nvram_chrp_v2_bank\n");
}

struct MockVirtQueueMem {
    static constexpr uint16_t kQSize = 64u;
    alignas(16) VRingDesc desc[kQSize]{};
    alignas(16) uint8_t avail_buf[sizeof(VRingAvailHdr) + sizeof(uint16_t) * kQSize]{};
    alignas(16) uint8_t used_buf[sizeof(VRingUsedHdr) + sizeof(VRingUsedElem) * kQSize]{};
    SplitVirtQueue vq{};

    void reset() {
        std::memset(desc, 0, sizeof(desc));
        std::memset(avail_buf, 0, sizeof(avail_buf));
        std::memset(used_buf, 0, sizeof(used_buf));
        vq.init_ring(desc,
                     reinterpret_cast<VRingAvailHdr *>(avail_buf),
                     reinterpret_cast<VRingUsedHdr *>(used_buf),
                     kQSize);
    }

    void push_used(uint32_t head, uint32_t len) {
        auto *used = reinterpret_cast<VRingUsedHdr *>(used_buf);
        auto *ring = reinterpret_cast<VRingUsedElem *>(used + 1);
        const uint16_t idx = used->idx;
        ring[idx & (kQSize - 1u)] = {head, len};
        __atomic_store_n(&used->idx, static_cast<uint16_t>(idx + 1u), __ATOMIC_RELEASE);
    }
};

void test_rpc_slot_pool_out_of_order_and_unexpected_heads() {
    MockVirtQueueMem mem{};
    mem.reset();

    RpcSlotPool pool{};
    pool.init(kRpcSlotCount, MockVirtQueueMem::kQSize);
    assert(pool.slot_count == kRpcSlotCount);
    assert(!pool.all_quarantined());

    /* Verify push_desc_table produces properly chained direct descriptors. */
    VRingDesc src[3]{};
    src[0] = {0x400000ULL, 40u, kVRingDescNext, 1u};
    src[1] = {0x401000ULL, 64u, kVRingDescNext, 2u};
    src[2] = {0x402000ULL, 32u, kVRingDescWrite, 0u};

    uint32_t s[4]{};
    uint16_t h[4]{};
    for (uint32_t i = 0u; i < 4u; ++i) {
        assert(pool.try_alloc(&s[i]) == RpcAllocResult::Ok);
        src[0].addr = 0x400000ULL + i * 0x10000ULL;
        const int head = mem.vq.push_desc_table(src, 3u);
        assert(head >= 0);
        h[i] = static_cast<uint16_t>(head);
        assert(pool.bind_in_flight(s[i], h[i], KMTL_OP_COMMIT_COMMAND_BUFFER + i, i + 1u));
    }
    assert(pool.in_flight_count == 4u);
    assert(mem.vq.num_free == MockVirtQueueMem::kQSize - 12u);

    /* Inject out-of-range and unbound spurious heads; verify safe discard. */
    mem.push_used(999u, 32u);
    mem.push_used(60u, 32u);
    RpcHarvestResult bad = pool.harvest(mem.vq);
    assert(bad.unexpected_cnt == 2u);
    assert(bad.harvested_cnt == 0u);
    assert(bad.completed_mask == 0u);
    assert(pool.in_flight_count == 4u);
    assert(mem.vq.num_free == MockVirtQueueMem::kQSize - 12u);

    /* Complete out of order: slot 2, slot 0, duplicate slot 2 (spurious), slot 3, slot 1. */
    mem.push_used(h[2], 32u + 200u);
    mem.push_used(h[0], 32u + 100u);
    mem.push_used(h[2], 32u + 999u); /* duplicate head must be discarded */
    RpcHarvestResult hr1 = pool.harvest(mem.vq);
    assert(hr1.harvested_cnt == 2u);
    assert(hr1.unexpected_cnt == 1u);
    assert(hr1.completed_mask == ((1u << s[2]) | (1u << s[0])));
    assert(pool.slots[s[2]].state == kSlotCompleted && pool.slots[s[2]].used_len == 232u);
    assert(pool.slots[s[0]].state == kSlotCompleted && pool.slots[s[0]].used_len == 132u);
    assert(pool.slots[s[1]].state == kSlotInFlight);
    assert(pool.slots[s[3]].state == kSlotInFlight);

    pool.finish_completed(s[2]);
    pool.finish_completed(s[0]);
    assert(pool.slots[s[2]].state == kSlotFree);
    assert(pool.slots[s[0]].state == kSlotFree);

    mem.push_used(h[3], 32u + 300u);
    mem.push_used(h[1], 32u + 150u);
    RpcHarvestResult hr2 = pool.harvest(mem.vq);
    assert(hr2.harvested_cnt == 2u);
    assert(hr2.completed_mask == ((1u << s[3]) | (1u << s[1])));
    assert(pool.slots[s[3]].used_len == 332u);
    assert(pool.slots[s[1]].used_len == 182u);
    pool.finish_completed(s[3]);
    pool.finish_completed(s[1]);
    assert(pool.in_flight_count == 0u);
    assert(mem.vq.num_free == MockVirtQueueMem::kQSize);

    std::printf("[PASS] test_rpc_slot_pool_out_of_order_and_unexpected_heads\n");
}

void test_rpc_slot_pool_timeout_quarantine_and_reclaim() {
    MockVirtQueueMem mem{};
    mem.reset();

    RpcSlotPool pool{};
    pool.init(kRpcSlotCount, MockVirtQueueMem::kQSize);

    struct kmtl_resp_hdr slot_resps[kRpcSlotCount]{};
    const VirtIOChainSeg segs[2] = {
        {0x500000ULL, sizeof(struct kmtl_req_hdr), false, false},
        {0x501000ULL, sizeof(struct kmtl_resp_hdr), true, false},
    };

    /* Slot 0 submits a slow shader compile and hits timeout -> quarantined. */
    uint32_t s0 = 0u;
    assert(pool.try_alloc(&s0) == RpcAllocResult::Ok && s0 == 0u);
    const int h0 = mem.vq.push_chain(segs, 2u);
    assert(h0 >= 0);
    assert(pool.bind_in_flight(s0, static_cast<uint16_t>(h0), KMTL_OP_CREATE_RENDER_PIPELINE, 10u));
    assert(pool.quarantine(s0));
    assert(pool.slots[s0].state == kSlotTimedOut);
    assert(pool.quarantined_count == 1u);
    assert(pool.in_flight_count == 0u);
    /* Descriptor chain for s0 MUST remain allocated until device returns h0. */
    assert(mem.vq.num_free == MockVirtQueueMem::kQSize - 2u);
    assert(pool.head_to_slot[h0] == s0);

    /* Slot 1 submits a fast swap RPC and completes cleanly while slot 0 is quarantined. */
    uint32_t s1 = 0u;
    assert(pool.try_alloc(&s1) == RpcAllocResult::Ok && s1 != s0);
    const int h1 = mem.vq.push_chain(segs, 2u);
    assert(h1 >= 0 && h1 != h0);
    assert(pool.bind_in_flight(s1, static_cast<uint16_t>(h1), KMTL_OP_PRESENT_DRAWABLE, 20u));
    slot_resps[s1].status = KMTL_OK;
    slot_resps[s1].handle = 0xfeedfaceULL;
    mem.push_used(static_cast<uint32_t>(h1), sizeof(struct kmtl_resp_hdr));

    RpcHarvestResult hr_fast = pool.harvest(mem.vq);
    assert(hr_fast.completed_mask == (1u << s1));
    assert(hr_fast.reclaimed_mask == 0u);
    assert(pool.slots[s1].state == kSlotCompleted);
    assert(slot_resps[s1].handle == 0xfeedfaceULL);
    pool.finish_completed(s1);
    assert(pool.slots[s0].state == kSlotTimedOut);
    assert(pool.quarantined_count == 1u);

    /* Now slot 2 is in flight when the late reply for quarantined slot 0 arrives. */
    uint32_t s2 = 0u;
    assert(pool.try_alloc(&s2) == RpcAllocResult::Ok && s2 != s0);
    const int h2 = mem.vq.push_chain(segs, 2u);
    assert(h2 >= 0 && h2 != h0);
    assert(pool.bind_in_flight(s2, static_cast<uint16_t>(h2), KMTL_OP_ACQUIRE_DRAWABLE, 20u));

    /* Late device completion for h0 arrives: must reclaim s0 WITHOUT touching s2. */
    slot_resps[s0].status = KMTL_ERR_INVAL;
    slot_resps[s0].handle = 0xdeadbeefULL;
    mem.push_used(static_cast<uint32_t>(h0), sizeof(struct kmtl_resp_hdr));

    RpcHarvestResult hr_late = pool.harvest(mem.vq);
    assert(hr_late.completed_mask == 0u);
    assert(hr_late.reclaimed_mask == (1u << s0));
    assert(pool.slots[s0].state == kSlotFree);
    assert(pool.quarantined_count == 0u);
    assert(pool.reclaimed_total == 1u);
    assert(pool.head_to_slot[h0] == kRpcInvalidSlot);
    assert(pool.slots[s2].state == kSlotInFlight);

    /* Slot 2 completes with its own clean response. */
    slot_resps[s2].status = KMTL_OK;
    slot_resps[s2].handle = 0x12345678ULL;
    mem.push_used(static_cast<uint32_t>(h2), sizeof(struct kmtl_resp_hdr));
    RpcHarvestResult hr_s2 = pool.harvest(mem.vq);
    assert(hr_s2.completed_mask == (1u << s2));
    assert(slot_resps[s2].status == KMTL_OK && slot_resps[s2].handle == 0x12345678ULL);
    pool.finish_completed(s2);
    assert(mem.vq.num_free == MockVirtQueueMem::kQSize);

    std::printf("[PASS] test_rpc_slot_pool_timeout_quarantine_and_reclaim\n");
}

void test_rpc_slot_pool_full_quarantine_fail_closed() {
    MockVirtQueueMem mem{};
    mem.reset();

    RpcSlotPool pool{};
    pool.init(kRpcSlotCount, MockVirtQueueMem::kQSize);

    const VirtIOChainSeg segs[2] = {
        {0x600000ULL, sizeof(struct kmtl_req_hdr), false, false},
        {0x601000ULL, sizeof(struct kmtl_resp_hdr), true, false},
    };

    uint16_t heads[kRpcSlotCount]{};
    for (uint32_t i = 0u; i < kRpcSlotCount; ++i) {
        uint32_t idx = 0u;
        assert(pool.try_alloc(&idx) == RpcAllocResult::Ok);
        const int h = mem.vq.push_chain(segs, 2u);
        assert(h >= 0);
        heads[idx] = static_cast<uint16_t>(h);
        assert(pool.bind_in_flight(idx, heads[idx], KMTL_OP_CREATE_LIBRARY_DATA, i + 1u));
        assert(pool.quarantine(idx));
    }

    /* All N slots quarantined -> must fail closed (maps to kIOReturnNotResponding). */
    assert(pool.all_quarantined());
    uint32_t denied = 99u;
    assert(pool.try_alloc(&denied) == RpcAllocResult::AllQuarantined);
    assert(denied == 99u);
    assert(mem.vq.num_free == MockVirtQueueMem::kQSize - kRpcSlotCount * 2u);

    /* Device returns head for slot 3 -> reclaims only slot 3 and self-heals. */
    mem.push_used(heads[3], sizeof(struct kmtl_resp_hdr));
    RpcHarvestResult hr = pool.harvest(mem.vq);
    assert(hr.reclaimed_mask == (1u << 3));
    assert(hr.completed_mask == 0u);
    assert(!pool.all_quarantined());
    assert(pool.quarantined_count == kRpcSlotCount - 1u);

    uint32_t recovered = 99u;
    assert(pool.try_alloc(&recovered) == RpcAllocResult::Ok);
    assert(recovered == 3u);
    /* Remaining N-1 slots are still quarantined, so another alloc reports Busy. */
    assert(pool.try_alloc(&denied) == RpcAllocResult::Busy);
    pool.cancel_reserved(recovered);

    /* Reclaim remaining N-1 quarantined slots and confirm clean ring state. */
    for (uint32_t i = 0u; i < kRpcSlotCount; ++i) {
        if (i != 3u)
            mem.push_used(heads[i], sizeof(struct kmtl_resp_hdr));
    }
    RpcHarvestResult hr_rest = pool.harvest(mem.vq);
    assert(hr_rest.harvested_cnt == kRpcSlotCount - 1u);
    assert(pool.quarantined_count == 0u);
    assert(pool.reclaimed_total == kRpcSlotCount);
    assert(mem.vq.num_free == MockVirtQueueMem::kQSize);

    std::printf("[PASS] test_rpc_slot_pool_full_quarantine_fail_closed\n");
}

void test_rpc_slot_pool_concurrent_threads() {
    MockVirtQueueMem mem{};
    mem.reset();

    RpcSlotPool pool{};
    pool.init(kRpcSlotCount, MockVirtQueueMem::kQSize);

    std::mutex mu;
    std::condition_variable cv_slot;
    std::condition_variable cv_dev;
    std::condition_variable cv_done[kRpcSlotCount];

    uint64_t slot_req_cookie[kRpcSlotCount]{};
    uint64_t slot_resp_cookie[kRpcSlotCount]{};
    bool stop_dev = false;

    /* Simulated VirtIO device completing chains out of order (delaying slow cookies). */
    std::thread dev_thread([&]() {
        uint16_t dev_avail_seen = 0u;
        std::vector<uint16_t> delayed_heads;
        auto *avail_ring = reinterpret_cast<const uint16_t *>(
            reinterpret_cast<const VRingAvailHdr *>(mem.avail_buf) + 1);

        while (true) {
            std::unique_lock<std::mutex> lk(mu);
            cv_dev.wait_for(lk, std::chrono::milliseconds(1), [&]() {
                return stop_dev ||
                       __atomic_load_n(&mem.vq.avail->idx, __ATOMIC_ACQUIRE) != dev_avail_seen ||
                       !delayed_heads.empty();
            });

            std::vector<uint16_t> batch;
            const uint16_t aidx = __atomic_load_n(&mem.vq.avail->idx, __ATOMIC_ACQUIRE);
            while (dev_avail_seen != aidx) {
                batch.push_back(avail_ring[dev_avail_seen & (MockVirtQueueMem::kQSize - 1u)]);
                ++dev_avail_seen;
            }

            /* Reverse order to force out-of-order completions; delay every 17th RPC. */
            for (auto it = batch.rbegin(); it != batch.rend(); ++it) {
                const uint16_t head = *it;
                const uint8_t slot = pool.head_to_slot[head];
                assert(slot < kRpcSlotCount);
                if ((slot_req_cookie[slot] % 17ULL) == 0ULL) {
                    delayed_heads.push_back(head);
                } else {
                    slot_resp_cookie[slot] = slot_req_cookie[slot] ^ 0xa5a55a5a12345678ULL;
                    mem.push_used(head, sizeof(struct kmtl_resp_hdr));
                }
            }

            if (delayed_heads.size() >= 2u || (stop_dev && !delayed_heads.empty())) {
                for (uint16_t head : delayed_heads) {
                    const uint8_t slot = pool.head_to_slot[head];
                    if (slot < kRpcSlotCount)
                        slot_resp_cookie[slot] = slot_req_cookie[slot] ^ 0xa5a55a5a12345678ULL;
                    mem.push_used(head, sizeof(struct kmtl_resp_hdr));
                }
                delayed_heads.clear();
            }

            if (stop_dev && delayed_heads.empty() &&
                __atomic_load_n(&mem.vq.avail->idx, __ATOMIC_ACQUIRE) == dev_avail_seen) {
                break;
            }
        }
    });

    auto harvest_locked = [&]() {
        const RpcHarvestResult hr = pool.harvest(mem.vq);
        for (uint32_t i = 0u; i < kRpcSlotCount; ++i) {
            if ((hr.completed_mask & (1u << i)) != 0u)
                cv_done[i].notify_one();
        }
        if (hr.reclaimed_mask != 0u)
            cv_slot.notify_all();
    };

    constexpr uint32_t kThreads = 4u;
    constexpr uint32_t kOpsPerThread = 32u;
    std::atomic<uint32_t> completed_ops{0u};
    std::atomic<uint32_t> timed_out_ops{0u};
    std::vector<std::thread> workers;

    for (uint32_t t = 0u; t < kThreads; ++t) {
        workers.emplace_back([&, t]() {
            const VirtIOChainSeg segs[2] = {
                {0x700000ULL + t * 0x10000ULL, sizeof(struct kmtl_req_hdr), false, false},
                {0x701000ULL + t * 0x10000ULL, sizeof(struct kmtl_resp_hdr), true, false},
            };
            for (uint32_t i = 0u; i < kOpsPerThread; ++i) {
                const uint64_t cookie = (static_cast<uint64_t>(t + 1u) << 32) | (i + 1u);
                uint32_t slot_idx = 0u;

                {
                    std::unique_lock<std::mutex> lk(mu);
                    for (;;) {
                        harvest_locked();
                        const RpcAllocResult ar = pool.try_alloc(&slot_idx);
                        if (ar == RpcAllocResult::Ok)
                            break;
                        assert(ar != RpcAllocResult::AllQuarantined);
                        cv_slot.wait_for(lk, std::chrono::milliseconds(1));
                    }
                    slot_req_cookie[slot_idx] = cookie;
                    slot_resp_cookie[slot_idx] = 0ULL;
                    const int head = mem.vq.push_chain(segs, 2u);
                    assert(head >= 0);
                    assert(pool.bind_in_flight(slot_idx, static_cast<uint16_t>(head), 1u, t + 1u));
                    cv_dev.notify_one();

                    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(8);
                    while (pool.slots[slot_idx].state == kSlotInFlight) {
                        harvest_locked();
                        if (pool.slots[slot_idx].state != kSlotInFlight)
                            break;
                        if (std::chrono::steady_clock::now() >= deadline)
                            break;
                        cv_done[slot_idx].wait_for(lk, std::chrono::milliseconds(1));
                    }

                    if (pool.slots[slot_idx].state == kSlotCompleted) {
                        assert(slot_resp_cookie[slot_idx] == (cookie ^ 0xa5a55a5a12345678ULL));
                        pool.finish_completed(slot_idx);
                        cv_slot.notify_one();
                        completed_ops.fetch_add(1u, std::memory_order_relaxed);
                    } else {
                        assert(pool.quarantine(slot_idx));
                        timed_out_ops.fetch_add(1u, std::memory_order_relaxed);
                    }
                }
            }
        });
    }

    for (auto &w : workers)
        w.join();

    {
        std::lock_guard<std::mutex> lk(mu);
        stop_dev = true;
        cv_dev.notify_one();
    }
    dev_thread.join();

    {
        std::lock_guard<std::mutex> lk(mu);
        harvest_locked();
        assert(pool.in_flight_count == 0u);
        assert(pool.quarantined_count == 0u);
        assert(pool.reclaimed_total == timed_out_ops.load());
        assert(mem.vq.num_free == MockVirtQueueMem::kQSize);
    }

    assert(completed_ops.load() + timed_out_ops.load() == kThreads * kOpsPerThread);
    std::printf("[PASS] test_rpc_slot_pool_concurrent_threads (completed=%u quarantined_reclaimed=%u)\n",
                completed_ops.load(), timed_out_ops.load());
}

void test_short_dma_reply_validation() {
    constexpr uint32_t kHdr = sizeof(struct kmtl_resp_hdr);
    uint32_t copy_len = 0xdeadbeefu;

    /* Truncated response header fails closed. */
    assert(!kmtl_validate_rpc_reply_len(0u, 0u, 256u, &copy_len));
    assert(copy_len == 0u);
    assert(!kmtl_validate_rpc_reply_len(kHdr - 1u, 0u, 256u, &copy_len));
    assert(copy_len == 0u);

    /* Short DMA reply where resp->extra_len exceeds device-written bytes must be rejected
     * so submit_rpc_user never copies uninitialized kernel stack/heap memory to userspace. */
    assert(!kmtl_validate_rpc_reply_len(kHdr + 16u, 256u, 256u, &copy_len));
    assert(copy_len == 0u);
    assert(!kmtl_validate_rpc_reply_len(kHdr + 16u, 512u, 256u, &copy_len));
    assert(copy_len == 0u);
    assert(!kmtl_validate_rpc_reply_len(kHdr, 1u, 64u, &copy_len));
    assert(copy_len == 0u);

    /* Exact match, oversized used_len (full writable descriptor), clamped-to-out_cap, and 0-cap succeed. */
    assert(kmtl_validate_rpc_reply_len(kHdr + 64u, 64u, 256u, &copy_len));
    assert(copy_len == 64u);
    assert(kmtl_validate_rpc_reply_len(kHdr + 256u, 64u, 256u, &copy_len));
    assert(copy_len == 64u);
    assert(kmtl_validate_rpc_reply_len(kHdr + 64u, 128u, 64u, &copy_len));
    assert(copy_len == 64u);
    assert(kmtl_validate_rpc_reply_len(kHdr, 64u, 0u, &copy_len));
    assert(copy_len == 0u);
    assert(kmtl_validate_rpc_reply_len(kHdr, 0u, 256u, &copy_len));
    assert(copy_len == 0u);

    /* End-to-end inline staging simulation: kernel stack canary stays untouched on short reply. */
    uint8_t kernel_stack[256];
    uint8_t user_out[256];
    std::memset(kernel_stack, 0xCC, sizeof(kernel_stack));
    std::memset(user_out, 0x00, sizeof(user_out));
    uint32_t returned_extra = 0u;
    const bool ok = kmtl_validate_rpc_reply_len(kHdr + 16u, 256u, sizeof(user_out), &returned_extra);
    assert(!ok && returned_extra == 0u);
    if (ok && returned_extra > 0u)
        std::memcpy(user_out, kernel_stack, returned_extra);
    for (uint8_t b : user_out)
        assert(b == 0x00u);

    std::printf("[PASS] test_short_dma_reply_validation\n");
}

void test_mfb_iosurface_fourcc_mapping() {
    using namespace kido_vma2::mfb;
    assert(iosurface_fourcc_to_mtl_format(0x42475241u, 1920u, 7680u) == 80u);   /* 'BGRA' -> BGRA8Unorm */
    assert(iosurface_fourcc_to_mtl_format(0x52474241u, 1920u, 7680u) == 70u);   /* 'RGBA' -> RGBA8Unorm */
    assert(iosurface_fourcc_to_mtl_format(0x41424752u, 1920u, 7680u) == 70u);   /* 'ABGR' -> RGBA8Unorm */
    assert(iosurface_fourcc_to_mtl_format(0x4C313052u, 1920u, 7680u) == 94u);   /* 'L10R' -> BGR10A2Unorm */
    assert(iosurface_fourcc_to_mtl_format(0x5231304Bu, 1920u, 7680u) == 90u);   /* 'R10K' -> RGB10A2Unorm */
    assert(iosurface_fourcc_to_mtl_format(0x52476841u, 1920u, 15360u) == 115u); /* 'RGhA' -> RGBA16Float */
    assert(iosurface_fourcc_to_mtl_format(0x77333072u, 1920u, 15360u) == 552u); /* 'w30r' -> BGRA10_XR */
    assert(iosurface_fourcc_to_mtl_format(0x26313072u, 1920u, 7680u) == 554u);  /* '&10r' -> BGR10_XR */
    /* Unknown FourCC falls back using bytesPerRow heuristic (8 Bpp -> RGBA16Float, 4 Bpp -> BGRA8). */
    assert(iosurface_fourcc_to_mtl_format(0u, 1920u, 15360u) == 115u);
    assert(iosurface_fourcc_to_mtl_format(0u, 1920u, 7680u) == 80u);
    assert(iosurface_fourcc_to_mtl_format(0u, 0u, 0u) == 80u);
    std::printf("[PASS] test_mfb_iosurface_fourcc_mapping\n");
}

void test_msix_interrupt_flags() {
    constexpr uint16_t kQSize = 8u;
    alignas(16) VRingDesc desc[kQSize]{};
    alignas(16) uint8_t avail_buf[sizeof(VRingAvailHdr) + sizeof(uint16_t) * kQSize]{};
    alignas(16) uint8_t used_buf[sizeof(VRingUsedHdr) + sizeof(VRingUsedElem) * kQSize]{};

    auto *avail = reinterpret_cast<VRingAvailHdr *>(avail_buf);
    auto *used  = reinterpret_cast<VRingUsedHdr *>(used_buf);

    SplitVirtQueue vq{};
    vq.init_ring(desc, avail, used, kQSize);
    assert(avail->flags == kVRingAvailNoIrq);
    vq.set_interrupts_enabled(true);
    assert(avail->flags == 0u);
    vq.set_interrupts_enabled(false);
    assert(avail->flags == kVRingAvailNoIrq);
    std::printf("[PASS] test_msix_interrupt_flags\n");
}

void test_accel_client_memory_unsupported_and_dead_notify_port() {
    /* IOConnectMapMemory must return kIOReturnUnsupported for every type (including completion). */
    void *sentinel = reinterpret_cast<void *>(0x1234ULL);
    void *out_mem = sentinel;
    assert(accel::reject_client_memory_for_type(0u, &out_mem) == accel::kClientMemoryUnsupported);
    assert(out_mem == nullptr);
    out_mem = sentinel;
    assert(accel::reject_client_memory_for_type(42u, &out_mem) == accel::kClientMemoryUnsupported);
    assert(out_mem == nullptr);
    out_mem = sentinel;
    assert(accel::reject_client_memory_for_type(accel::kCompletionMemoryType, &out_mem) ==
           accel::kClientMemoryUnsupported);
    assert(out_mem == nullptr);
    assert(accel::reject_client_memory_for_type<void *>(accel::kCompletionMemoryType, nullptr) ==
           accel::kClientMemoryUnsupported);

    /* IP_DEAD (~0ULL) notification ports must be sanitized to nullptr and never armed or released. */
    mfb::MfbNotifyTable<int> tbl{};
    int client = 1;
    int valid_port = 77;
    int *dead_port = reinterpret_cast<int *>(~static_cast<uintptr_t>(0u));
    int *released = nullptr;
    int release_count = 0;
    auto on_release = [&](int *p) {
        released = p;
        release_count++;
    };
    auto make_ref = [](int *p, uint64_t cb, uint64_t rc, uint64_t out[8]) {
        assert(p != nullptr);
        assert(reinterpret_cast<uintptr_t>(p) != ~static_cast<uintptr_t>(0u));
        out[0] = static_cast<uint64_t>(*p);
        out[1] = cb;
        out[2] = rc;
    };

    /* Fresh registration with IP_DEAD stores nullptr and cannot arm vsync. */
    assert(tbl.register_port(&client, mfb::kNotifyVSync, dead_port, on_release) == mfb::kNotifyRetSuccess);
    assert(release_count == 0);
    assert(tbl.set_notify(&client, 0x1000ULL, 0x2000ULL, mfb::kNotifyVSync, make_ref) ==
           mfb::kNotifyRetNotReady);

    /* Replacing a valid armed vsync port with IP_DEAD disarms and releases only the valid port. */
    assert(tbl.register_port(&client, mfb::kNotifyVSync, &valid_port, on_release) == mfb::kNotifyRetSuccess);
    assert(tbl.set_notify(&client, 0x1000ULL, 0x2000ULL, mfb::kNotifyVSync, make_ref) ==
           mfb::kNotifyRetSuccess);
    uint32_t fired = tbl.for_each_vsync([](mfb::MfbNotifyClient<int> &) {});
    assert(fired == 1u);

    assert(tbl.register_port(&client, mfb::kNotifyVSync, dead_port, on_release) == mfb::kNotifyRetSuccess);
    assert(release_count == 1 && released == &valid_port);
    fired = tbl.for_each_vsync([](mfb::MfbNotifyClient<int> &) {});
    assert(fired == 0u);
    assert(tbl.set_notify(&client, 0x1000ULL, 0x2000ULL, mfb::kNotifyVSync, make_ref) ==
           mfb::kNotifyRetNotReady);

    /* Removing client after IP_DEAD registration must not invoke release on dead_port. */
    tbl.remove(&client, on_release);
    assert(release_count == 1);
    std::printf("[PASS] test_accel_client_memory_unsupported_and_dead_notify_port\n");
}

void test_pageoff_strip_plan() {
    static_assert(pageoff::kRpcTimeoutMs >= 30000u);

    /* Tightly packed BGRA8 1920x1080 fits into 2 MiB strips (273 rows/strip). */
    pageoff::StripPlan plan{};
    const uint64_t fhd_size = 1920ULL * 1080ULL * 4ULL;
    assert(pageoff::compute_strip_plan(1920u, 1080u, 1920u * 4u, 4u, 0ULL, fhd_size,
                                       pageoff::kChunkMaxBytes, &plan));
    assert(plan.tight_row == 7680ULL);
    assert(plan.max_rows == (pageoff::kChunkMaxBytes / 7680u));
    assert(plan.max_chunk_bytes == plan.tight_row * plan.max_rows);
    assert(plan.max_chunk_bytes <= pageoff::kChunkMaxBytes);

    /* Strided plane 1 (offset + padding) must validate exact last-row tight end, not full bpr*h. */
    const uint32_t w = 64u, h = 16u, bpe = 2u, surf_bpr = 256u;
    const uint64_t plane_off = 4096ULL;
    const uint64_t exact_md_len = plane_off + static_cast<uint64_t>(h - 1u) * surf_bpr + w * bpe;
    assert(pageoff::compute_strip_plan(w, h, surf_bpr, bpe, plane_off, exact_md_len,
                                       pageoff::kChunkMaxBytes, &plan));
    assert(plan.tight_row == 128ULL && plan.max_rows == 16u);
    assert(!pageoff::compute_strip_plan(w, h, surf_bpr, bpe, plane_off, exact_md_len - 1ULL,
                                        pageoff::kChunkMaxBytes, &plan));

    /* Reject malformed strides, zero dims, or unsupported element widths. */
    assert(!pageoff::compute_strip_plan(64u, 16u, 60u, 1u, 0ULL, 65536ULL, pageoff::kChunkMaxBytes, &plan));
    assert(!pageoff::compute_strip_plan(0u, 16u, 64u, 4u, 0ULL, 65536ULL, pageoff::kChunkMaxBytes, &plan));
    assert(!pageoff::compute_strip_plan(64u, 16u, 2048u, 32u, 0ULL, 65536ULL, pageoff::kChunkMaxBytes, &plan));
    std::printf("[PASS] test_pageoff_strip_plan\n");
}

void test_pageoff_lru_eviction_and_clean_reclaim() {
    std::vector<pageoff::Entry> storage(4);
    pageoff::Table tbl{};
    tbl.init(storage.data(), 4u, 4u);

    pageoff::HandleDestroyList destroy{};
    uint64_t gen = 0ULL;
    bool wait_po = false;
    uint32_t wait_slot = 0u;

    /* Fill all 4 entries (caches 0x101..0x104, handles 101..104). */
    for (uint32_t i = 0u; i < 4u; ++i) {
        const uint64_t ckey = 0x101ULL + i;
        assert(!tbl.needs_lru_eviction(ckey, 0u, 10ULL + i, 20ULL + i));
        assert(tbl.mark_dirty(ckey, 0x2000ULL + i, 1u + i, 0u, 10ULL + i, 20ULL + i,
                              101ULL + i, 64u, 64u, 256u, 4u, 80u,
                              &gen, &destroy, &wait_po, &wait_slot));
        assert(gen == 1ULL && destroy.count == 0u && !wait_po);
    }
    assert(tbl.active_entries == 4u && tbl.active_dirty == 4u && tbl.pinned_handles == 4u);

    /* Touch oldest entry 0x101 with SAME token -> promotes to MRU, 0 new handles, 0x102 becomes LRU. */
    assert(tbl.has_cached_handle(0x101ULL, 0u, 10ULL, 20ULL));
    assert(!tbl.needs_lru_eviction(0x101ULL, 0u, 10ULL, 20ULL));
    assert(tbl.mark_dirty(0x101ULL, 0x2000ULL, 1u, 0u, 10ULL, 20ULL,
                          0ULL, 64u, 64u, 256u, 4u, 80u,
                          &gen, &destroy, &wait_po, &wait_slot));
    assert(gen == 2ULL && tbl.pinned_handles == 4u && destroy.count == 0u);

    /* Inserting 5th entry requires LRU eviction; victim must be 0x102 (surface_ptr 0x2001). */
    assert(tbl.needs_lru_eviction(0x105ULL, 0u, 99ULL, 88ULL));
    uint32_t vslot = 0u;
    uint64_t vsurf = 0ULL;
    int32_t next_cur = -1;
    assert(tbl.find_lru_dirty_victim(0x105ULL, -1, &vslot, &vsurf, &next_cur));
    assert(vsurf == 0x2001ULL);

    pageoff::Snapshot snap{};
    assert(tbl.begin_pageoff_slot(vslot, &snap) && snap.has_dirty && snap.cache_key == 0x102ULL);
    destroy = {};
    tbl.finish_pageoff(snap.slot_idx, snap.gen, snap.dirty_plane_mask, true, 16384ULL, true, &destroy);
    assert(destroy.count == 1u && destroy.handles[0] == 102ULL);
    assert(tbl.active_dirty == 3u && tbl.pinned_handles == 3u && tbl.lru_evictions == 1ULL);

    /* Now needs_lru_eviction reclaims the cleaned 0x102 slot immediately without another eviction. */
    assert(!tbl.needs_lru_eviction(0x105ULL, 0u, 99ULL, 88ULL));
    assert(tbl.active_entries == 3u);
    assert(tbl.mark_dirty(0x105ULL, 0x2005ULL, 5u, 0u, 99ULL, 88ULL,
                          105ULL, 64u, 64u, 256u, 4u, 80u,
                          &gen, &destroy, &wait_po, &wait_slot));
    assert(tbl.active_entries == 4u && tbl.active_dirty == 4u && tbl.pinned_handles == 4u);
    std::printf("[PASS] test_pageoff_lru_eviction_and_clean_reclaim\n");
}

void test_pageoff_concurrent_redirty_generation_and_token_swap() {
    std::vector<pageoff::Entry> storage(8);
    pageoff::Table tbl{};
    tbl.init(storage.data(), 8u, 8u);

    pageoff::HandleDestroyList destroy{};
    uint64_t gen = 0ULL;
    bool wait_po = false;
    uint32_t wait_slot = 0u;

    assert(tbl.mark_dirty(0x300ULL, 0x4000ULL, 10u, 0u, 1ULL, 2ULL,
                          500ULL, 128u, 128u, 512u, 4u, 80u,
                          &gen, &destroy, &wait_po, &wait_slot));
    assert(gen == 1ULL);

    /* Begin pageOff for gen 1; concurrent caller trying to begin pageOff sees busy=true. */
    pageoff::Snapshot snap1{};
    assert(tbl.begin_pageoff(0x300ULL, &snap1) && snap1.found && !snap1.busy && snap1.has_dirty);
    assert(snap1.gen == 1ULL && snap1.planes[0].host_tex_handle == 500ULL);
    pageoff::Snapshot busy_snap{};
    assert(tbl.begin_pageoff(0x300ULL, &busy_snap) && busy_snap.found && busy_snap.busy);

    /* Different token replacement while pageOff is in flight must request wait, never destroy handle 500. */
    destroy = {};
    assert(!tbl.mark_dirty(0x300ULL, 0x4000ULL, 10u, 0u, 9ULL, 10ULL,
                           501ULL, 128u, 128u, 512u, 4u, 80u,
                           &gen, &destroy, &wait_po, &wait_slot));
    assert(wait_po && wait_slot == snap1.slot_idx && destroy.count == 0u);

    /* Same-token GPU re-dirty while pageOff is in flight bumps gen -> 2 without blocking. */
    wait_po = false;
    assert(tbl.mark_dirty(0x300ULL, 0x4000ULL, 10u, 0u, 1ULL, 2ULL,
                          0ULL, 128u, 128u, 512u, 4u, 80u,
                          &gen, &destroy, &wait_po, &wait_slot));
    assert(gen == 2ULL && !wait_po && destroy.count == 0u);

    /* Completing gen 1 pageOff must NOT clear dirty mask or destroy handle 500 because gen == 2! */
    destroy = {};
    tbl.finish_pageoff(snap1.slot_idx, snap1.gen, snap1.dirty_plane_mask, true, 65536ULL, false, &destroy);
    assert(destroy.count == 0u);
    assert(tbl.active_dirty == 1u && tbl.pinned_handles == 1u && tbl.pageoff_hits == 1ULL);

    /* Next pageOff observes gen 2 and cleanly clears + destroys handle 500. */
    pageoff::Snapshot snap2{};
    assert(tbl.begin_pageoff(0x300ULL, &snap2) && snap2.has_dirty && snap2.gen == 2ULL);
    destroy = {};
    tbl.finish_pageoff(snap2.slot_idx, snap2.gen, snap2.dirty_plane_mask, true, 65536ULL, false, &destroy);
    assert(destroy.count == 1u && destroy.handles[0] == 500ULL);
    assert(tbl.active_dirty == 0u && tbl.pinned_handles == 0u && tbl.pageoff_hits == 2ULL);
    std::printf("[PASS] test_pageoff_concurrent_redirty_generation_and_token_swap\n");
}

void test_pageoff_multiplane_error_and_orphan_teardown() {
    std::vector<pageoff::Entry> storage(8);
    pageoff::Table tbl{};
    tbl.init(storage.data(), 8u, 8u);

    pageoff::HandleDestroyList destroy{};
    uint64_t gen = 0ULL;
    bool wait_po = false;
    uint32_t wait_slot = 0u;

    /* Mark both plane 0 (Y) and plane 1 (CbCr) dirty on the same IOSurfaceDeviceCache. */
    assert(tbl.mark_dirty(0x500ULL, 0x6000ULL, 42u, 0u, 11ULL, 12ULL,
                          700ULL, 64u, 64u, 64u, 1u, 10u,
                          &gen, &destroy, &wait_po, &wait_slot));
    assert(tbl.mark_dirty(0x500ULL, 0x6000ULL, 42u, 1u, 13ULL, 14ULL,
                          701ULL, 32u, 32u, 64u, 2u, 30u,
                          &gen, &destroy, &wait_po, &wait_slot));
    assert(gen == 2ULL && tbl.active_entries == 1u && tbl.active_dirty == 1u && tbl.pinned_handles == 2u);

    /* Failed pageOff RPC must preserve dirty mask + both pinned handles and count pageoff_errors. */
    pageoff::Snapshot snap{};
    assert(tbl.begin_pageoff(0x500ULL, &snap) && snap.dirty_plane_mask == 0x3u);

    /* Concurrent op=4 free while paging_off is true must request wait and set dying=true. */
    destroy = {};
    assert(tbl.remove_on_free(0x500ULL, &wait_po, &wait_slot, &destroy));
    assert(wait_po && wait_slot == snap.slot_idx && destroy.count == 0u);
    assert(tbl.entries[snap.slot_idx].dying);

    /* Finish pageOff with error -> dirty state and handles stay armed for retry or op=4 cleanup. */
    tbl.finish_pageoff(snap.slot_idx, snap.gen, snap.dirty_plane_mask, false, 0ULL, false, &destroy);
    assert(destroy.count == 0u && tbl.pageoff_errors == 1ULL && tbl.active_dirty == 1u && tbl.pinned_handles == 2u);
    assert(tbl.entries[snap.slot_idx].dirty_plane_mask == 0x3u);

    /* Subsequent begin_pageoff still sees dirty planes armed after a failed pageOff. */
    pageoff::Snapshot retry_snap{};
    assert(tbl.begin_pageoff(0x500ULL, &retry_snap) && retry_snap.has_dirty && retry_snap.dirty_plane_mask == 0x3u);
    tbl.finish_pageoff(retry_snap.slot_idx, retry_snap.gen, retry_snap.dirty_plane_mask, false, 0ULL, false, &destroy);
    assert(tbl.pageoff_errors == 2ULL && tbl.active_dirty == 1u && tbl.pinned_handles == 2u);

    /* Retry op=4 remove_on_free -> releases both handles, increments orphan_drops, zero leaks. */
    wait_po = false;
    destroy = {};
    assert(tbl.remove_on_free(0x500ULL, &wait_po, &wait_slot, &destroy));
    assert(!wait_po && destroy.count == 2u);
    assert((destroy.handles[0] == 700ULL && destroy.handles[1] == 701ULL) ||
           (destroy.handles[0] == 701ULL && destroy.handles[1] == 700ULL));
    assert(tbl.orphan_drops == 1ULL);
    assert(tbl.active_entries == 0u && tbl.active_dirty == 0u && tbl.pinned_handles == 0u);

    const struct kmtl_pageoff_stats st = tbl.snapshot_stats(true);
    assert(st.enabled == 1u && st.registrations == 2ULL && st.pageoff_errors == 2ULL && st.orphan_drops == 1ULL);
    assert(st.active_dirty == 0u && st.active_entries == 0u && st.max_entries == 8u);
    std::printf("[PASS] test_pageoff_multiplane_error_and_orphan_teardown\n");
}

void test_pageoff_prepared_memory_guard() {
    struct FakeMd {
        int32_t  prepare_result = 0;
        bool     wired          = false;
        uint32_t prepare_calls  = 0u;
        uint32_t complete_calls = 0u;
        uint32_t map_calls      = 0u;
        uint32_t release_calls  = 0u;
        std::vector<const char *> events;
    };
    struct FakeMap {
        uint64_t va  = 0ULL;
        uint64_t len = 0ULL;
    };

    uint8_t backing[4096]{};
    FakeMap fake_map{reinterpret_cast<uintptr_t>(backing), sizeof(backing)};

    /* 1. Prepare failure must never call map() or complete(). */
    {
        FakeMd md{};
        md.prepare_result = -536870212; /* kIOReturnVMError */
        auto g = pageoff::make_prepared_memory_guard<FakeMd, FakeMap>(
            &md, sizeof(backing),
            [](FakeMd *d) noexcept -> int32_t {
                ++d->prepare_calls;
                d->events.push_back("prepare");
                return d->prepare_result;
            },
            [](FakeMd *d) noexcept -> int32_t {
                ++d->complete_calls;
                d->events.push_back("complete");
                return 0;
            },
            [&](FakeMd *d) noexcept -> FakeMap * {
                ++d->map_calls;
                d->events.push_back("map");
                return &fake_map;
            },
            [](FakeMap *m) noexcept -> uint64_t { return m->va; },
            [](FakeMap *m) noexcept -> uint64_t { return m->len; },
            [&](FakeMap *) noexcept {
                ++md.release_calls;
                md.events.push_back("release_map");
            });
        assert(!g.prepared && g.mapped_base == nullptr && g.prepare_rc == -536870212);
        assert(md.prepare_calls == 1u && md.map_calls == 0u && md.complete_calls == 0u && md.release_calls == 0u);
    }

    /* 2. Prepare + map success releases IOMemoryMap strictly BEFORE calling complete(). */
    {
        FakeMd md{};
        {
            auto g = pageoff::make_prepared_memory_guard<FakeMd, FakeMap>(
                &md, sizeof(backing),
                [](FakeMd *d) noexcept -> int32_t {
                    ++d->prepare_calls;
                    d->wired = true;
                    d->events.push_back("prepare");
                    return 0;
                },
                [](FakeMd *d) noexcept -> int32_t {
                    assert(d->wired);
                    ++d->complete_calls;
                    d->wired = false;
                    d->events.push_back("complete");
                    return 0;
                },
                [&](FakeMd *d) noexcept -> FakeMap * {
                    assert(d->wired);
                    ++d->map_calls;
                    d->events.push_back("map");
                    return &fake_map;
                },
                [](FakeMap *m) noexcept -> uint64_t { return m->va; },
                [](FakeMap *m) noexcept -> uint64_t { return m->len; },
                [&](FakeMap *) noexcept {
                    assert(md.wired);
                    ++md.release_calls;
                    md.events.push_back("release_map");
                });
            assert(g.prepared && g.mapped_base == backing);
        }
        assert(!md.wired && md.prepare_calls == 1u && md.map_calls == 1u &&
               md.release_calls == 1u && md.complete_calls == 1u);
        assert(md.events.size() == 4u);
        assert(std::strcmp(md.events[0], "prepare") == 0);
        assert(std::strcmp(md.events[1], "map") == 0);
        assert(std::strcmp(md.events[2], "release_map") == 0);
        assert(std::strcmp(md.events[3], "complete") == 0);
    }

    /* 3. Prepare succeeds while map() returns nullptr -> descriptor stays wired for writeBytes fallback. */
    {
        FakeMd md{};
        {
            auto g = pageoff::make_prepared_memory_guard<FakeMd, FakeMap>(
                &md, sizeof(backing),
                [](FakeMd *d) noexcept -> int32_t {
                    ++d->prepare_calls;
                    d->wired = true;
                    return 0;
                },
                [](FakeMd *d) noexcept -> int32_t {
                    assert(d->wired);
                    ++d->complete_calls;
                    d->wired = false;
                    return 0;
                },
                [](FakeMd *d) noexcept -> FakeMap * {
                    assert(d->wired);
                    ++d->map_calls;
                    return nullptr;
                },
                [](FakeMap *m) noexcept -> uint64_t { return m->va; },
                [](FakeMap *m) noexcept -> uint64_t { return m->len; },
                [&](FakeMap *) noexcept { ++md.release_calls; });
            assert(g.prepared && g.mapped_base == nullptr && md.wired);
        }
        assert(!md.wired && md.prepare_calls == 1u && md.map_calls == 1u &&
               md.release_calls == 0u && md.complete_calls == 1u);
    }

    /* 4. Undersized map hides mapped_base yet still releases map before complete(). */
    {
        FakeMd md{};
        FakeMap short_map{reinterpret_cast<uintptr_t>(backing), sizeof(backing) - 16u};
        {
            auto g = pageoff::make_prepared_memory_guard<FakeMd, FakeMap>(
                &md, sizeof(backing),
                [](FakeMd *d) noexcept -> int32_t {
                    ++d->prepare_calls;
                    d->wired = true;
                    return 0;
                },
                [](FakeMd *d) noexcept -> int32_t {
                    assert(d->wired);
                    ++d->complete_calls;
                    d->wired = false;
                    return 0;
                },
                [&](FakeMd *d) noexcept -> FakeMap * {
                    ++d->map_calls;
                    return &short_map;
                },
                [](FakeMap *m) noexcept -> uint64_t { return m->va; },
                [](FakeMap *m) noexcept -> uint64_t { return m->len; },
                [&](FakeMap *) noexcept {
                    assert(md.wired);
                    ++md.release_calls;
                });
            assert(g.prepared && g.mapped_base == nullptr);
        }
        assert(!md.wired && md.release_calls == 1u && md.complete_calls == 1u);
    }

    std::printf("[PASS] test_pageoff_prepared_memory_guard\n");
}

void test_accel_filtered_uc_selectors() {
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_RPC) == KMTL_UC_SELECTOR_RPC);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_MAP_BUFFER) == KMTL_UC_SELECTOR_MAP_BUFFER);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_UNMAP_BUFFER) == KMTL_UC_SELECTOR_UNMAP_BUFFER);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_OPEN_SLOT) == KMTL_UC_SELECTOR_OPEN_SLOT);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_WAIT_TOPOLOGY) == KMTL_UC_SELECTOR_WAIT_TOPOLOGY);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_MAP_COMPLETION) == KMTL_UC_SELECTOR_MAP_COMPLETION);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_MARK_IOSURFACE_DIRTY) == KMTL_UC_SELECTOR_MARK_IOSURFACE_DIRTY);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_GET_PAGEOFF_STATS) == KMTL_UC_SELECTOR_GET_PAGEOFF_STATS);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_MAP_BUFFER_FILTERED) == KMTL_UC_SELECTOR_MAP_BUFFER);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_OPEN_SLOT_FILTERED) == KMTL_UC_SELECTOR_OPEN_SLOT);
    static_assert(accel::normalize_uc_selector(KMTL_UC_SELECTOR_WAIT_TOPOLOGY_FILTERED) == KMTL_UC_SELECTOR_WAIT_TOPOLOGY);
    static_assert(accel::normalize_uc_selector(999u) == 999u);

    /* All active plugin selectors must reside in arm64 IOAccelerator sandbox message-filter set. */
    constexpr uint32_t kArm64Allowed[] = {
        0u, 2u, 5u, 6u, 7u, 8u, 9u, 10u, 14u, 15u, 16u, 17u,
        28u, 29u, 30u, 31u, 39u, 40u, 256u, 258u, 261u, 263u, 264u,
    };
    constexpr uint32_t kPluginActive[] = {
        KMTL_UC_SELECTOR_RPC,
        KMTL_UC_SELECTOR_MAP_BUFFER_FILTERED,
        KMTL_UC_SELECTOR_UNMAP_BUFFER,
        KMTL_UC_SELECTOR_OPEN_SLOT_FILTERED,
        KMTL_UC_SELECTOR_WAIT_TOPOLOGY_FILTERED,
        KMTL_UC_SELECTOR_MAP_COMPLETION,
        KMTL_UC_SELECTOR_MARK_IOSURFACE_DIRTY,
        KMTL_UC_SELECTOR_GET_PAGEOFF_STATS,
        KMTL_UC_SELECTOR_GL_SURFACE_OP,
        KMTL_UC_SELECTOR_CREATE_GUEST_BUFFER,
    };
    for (uint32_t sel : kPluginActive) {
        bool allowed = false;
        for (uint32_t a : kArm64Allowed) {
            if (a == sel) {
                allowed = true;
                break;
            }
        }
        assert(allowed);
    }
    std::printf("[PASS] test_accel_filtered_uc_selectors\n");

    /* Guest-pages span alignment and GPA extent coalescing invariants. */
    accel::GuestPagesSpan sp{};
    assert(accel::compute_guest_pages_span(0x100004000ULL, 16384ULL, 16384ULL, &sp));
    assert(sp.aligned_addr == 0x100004000ULL && sp.aligned_len == 16384ULL && sp.page_offset == 0u);
    assert(accel::compute_guest_pages_span(0x100004100ULL, 16384ULL, 16384ULL, &sp));
    assert(sp.aligned_addr == 0x100004000ULL && sp.aligned_len == 32768ULL && sp.page_offset == 0x100u);
    assert(!accel::compute_guest_pages_span(0ULL, 16384ULL, 16384ULL, &sp));
    assert(!accel::compute_guest_pages_span(0x100004000ULL, 0ULL, 16384ULL, &sp));
    assert(!accel::compute_guest_pages_span(UINT64_MAX - 100ULL, 200ULL, 16384ULL, &sp));

    struct kmtl_gpa_extent exts[4]{};
    uint32_t cnt = 0u;
    assert(accel::append_or_coalesce_gpa_extent(exts, &cnt, 4u, 0x40010000ULL, 16384ULL, 16384ULL));
    assert(accel::append_or_coalesce_gpa_extent(exts, &cnt, 4u, 0x40014000ULL, 16384ULL, 16384ULL));
    assert(cnt == 1u && exts[0].gpa == 0x40010000ULL && exts[0].len == 32768ULL);
    assert(accel::append_or_coalesce_gpa_extent(exts, &cnt, 4u, 0x40040000ULL, 16384ULL, 16384ULL));
    assert(cnt == 2u && exts[1].gpa == 0x40040000ULL && exts[1].len == 16384ULL);
    assert(!accel::append_or_coalesce_gpa_extent(exts, &cnt, 4u, 0x40050100ULL, 16384ULL, 16384ULL));
    assert(!accel::append_or_coalesce_gpa_extent(exts, &cnt, 4u, 0x40050000ULL, 4096ULL, 16384ULL));
    std::printf("[PASS] test_accel_guest_pages_span_and_coalesce\n");
}

void test_gl_surface_registry_and_region_parsing() {
    gl_surface::Registry reg{};
    task_t taskA = reinterpret_cast<task_t>(0x1001);
    task_t taskB = reinterpret_cast<task_t>(0x2002);

    assert(!reg.create_or_update(nullptr, 256u, 0x4024u));
    assert(!reg.create_or_update(taskA, 0u, 0x4024u));
    assert(reg.create_or_update(taskA, 256u, 0x4024u));

    /* IOAccelDeviceRegion header: num_rects=0, x=0, y=0, w=741, h=680. */
    uint8_t region[12] = {
        0, 0, 0, 0,
        0, 0, 0, 0,
        static_cast<uint8_t>(741u & 0xffu), static_cast<uint8_t>((741u >> 8) & 0xffu),
        static_cast<uint8_t>(680u & 0xffu), static_cast<uint8_t>((680u >> 8) & 0xffu),
    };
    uint32_t rw = 0u, rh = 0u;
    assert(!gl_surface::parse_device_region_size(region, 8u, &rw, &rh));
    assert(gl_surface::parse_device_region_size(region, sizeof(region), &rw, &rh));
    assert(rw == 741u && rh == 680u);
    assert(reg.set_shape(taskA, 256u, rw, rh));

    uint32_t qw = 0u, qh = 0u, qm = 0u;
    assert(reg.query(taskA, 256u, &qw, &qh, &qm));
    assert(qw == 741u && qh == 680u && qm == 0x4024u);
    assert(!reg.query(taskB, 256u, &qw, &qh, &qm));

    assert(reg.bind_iosurface(taskA, 256u, 0u, 9001u));
    assert(reg.bind_iosurface(taskA, 256u, 1u, 9002u));
    assert(!reg.bind_iosurface(taskA, 256u, gl_surface::kMaxBuffers, 9999u));
    assert(reg.resolve_iosurface(taskA, 256u, 0u) == 9001u);
    assert(reg.resolve_iosurface(taskA, 256u, 1u) == 9002u);
    assert(reg.resolve_iosurface(taskA, 256u, 2u) == 9001u);

    /* Resize invalidates bound IOSurface IDs so stale buffers are not reused. */
    assert(reg.set_shape(taskA, 256u, 800u, 600u));
    assert(reg.resolve_iosurface(taskA, 256u, 0u) == 0u);
    assert(reg.resolve_iosurface(taskA, 256u, 1u) == 0u);

    reg.destroy(taskA, 256u);
    assert(!reg.query(taskA, 256u, &qw, &qh, &qm));
    std::printf("[PASS] test_gl_surface_registry_and_region_parsing\n");
}

void test_gl_surface_client_attach_and_mach_port_validation() {
    gl_surface::Registry reg{};
    task_t taskA = reinterpret_cast<task_t>(0x3003);
    auto create_fn = [&](task_t t, uint32_t s, uint32_t m) { return reg.create_or_update(t, s, m); };
    auto destroy_fn = [&](task_t t, uint32_t s) { reg.destroy(t, s); };

    uint32_t client_sid = 0u;
    /* Replacing a client's active GL surface across > kMaxEntries distinct IDs must never leak slots. */
    for (uint32_t sid = 1u; sid <= gl_surface::kMaxEntries + 36u; ++sid) {
        assert(gl_surface::attach_client_surface_locked(
                   false, taskA, &client_sid, sid, 0x4024u, create_fn, destroy_fn) == kIOReturnSuccess);
        assert(client_sid == sid);
        if (sid > 1u)
            assert(reg.find(taskA, sid - 1u) == nullptr);
    }
    uint32_t active_slots = 0u;
    for (uint32_t i = 0u; i < gl_surface::kMaxEntries; ++i) {
        if (reg.entries[i].in_use)
            ++active_slots;
    }
    assert(active_slots == 1u);

    /* Updating the same surface ID refreshes mode in-place without destroying the entry. */
    assert(gl_surface::attach_client_surface_locked(
               false, taskA, &client_sid, client_sid, 0x8048u, create_fn, destroy_fn) == kIOReturnSuccess);
    uint32_t qw = 0u, qh = 0u, qm = 0u;
    assert(reg.query(taskA, client_sid, &qw, &qh, &qm) && qm == 0x8048u);

    /* Closed client must be rejected before inserting any registry entry. */
    const uint32_t closed_sid = client_sid + 10u;
    assert(gl_surface::attach_client_surface_locked(
               true, taskA, &client_sid, closed_sid, 0x4024u, create_fn, destroy_fn) == kIOReturnNotOpen);
    assert(reg.find(taskA, closed_sid) == nullptr);
    assert(reg.find(taskA, client_sid) != nullptr);

    /* GetIOSurfaceMachPort must reject missing/zero scalarOutput BEFORE copying a Mach send right. */
    uint32_t copy_calls = 0u;
    auto copy_port_fn = [&](task_t, uint32_t, uint32_t, uint32_t *out_port) -> IOReturn {
        ++copy_calls;
        *out_port = 0x5103u;
        return kIOReturnSuccess;
    };
    uint64_t out_val = 0ULL;
    uint32_t out_cnt = 0u;
    assert(gl_surface::control_get_iosurface_mach_port(
               taskA, client_sid, 0u, nullptr, &out_cnt, copy_port_fn) == kIOReturnBadArgument);
    assert(copy_calls == 0u);
    assert(gl_surface::control_get_iosurface_mach_port(
               taskA, client_sid, 0u, &out_val, &out_cnt, copy_port_fn) == kIOReturnBadArgument);
    assert(copy_calls == 0u);
    out_cnt = 1u;
    assert(gl_surface::control_get_iosurface_mach_port(
               taskA, 0u, 0u, &out_val, &out_cnt, copy_port_fn) == kIOReturnNotOpen);
    assert(copy_calls == 0u);

    /* Valid output buffer invokes copy_port_fn once and returns the port name. */
    out_cnt = 2u;
    assert(gl_surface::control_get_iosurface_mach_port(
               taskA, client_sid, 0u, &out_val, &out_cnt, copy_port_fn) == kIOReturnSuccess);
    assert(copy_calls == 1u && out_val == 0x5103ULL && out_cnt == 1u);
    std::printf("[PASS] test_gl_surface_client_attach_and_mach_port_validation\n");
}

void test_guest_pin_quarantine_and_quota_invariants() {
    /* Unpinning requires BOTH transport success (0) AND protocol status KMTL_OK (0). */
    assert(accel::guest_pin_destroy_confirmed(0, KMTL_OK));
    assert(!accel::guest_pin_destroy_confirmed(0, KMTL_ERR_GPU));
    assert(!accel::guest_pin_destroy_confirmed(0, KMTL_ERR_DEV_REMOVED));
    assert(!accel::guest_pin_destroy_confirmed(0, KMTL_ERR_IO));
    assert(!accel::guest_pin_destroy_confirmed(-1, KMTL_OK));

    /* Pre-doorbell RPC failures (submitted == false) must NOT quarantine descriptors. */
    assert(!accel::guest_pin_create_needs_quarantine(-1, false));
    assert(accel::guest_pin_create_needs_quarantine(-1, true));
    assert(!accel::guest_pin_create_needs_quarantine(0, true));

    /* Rollback DESTROY_BUFFER must be skipped when handle == 0. */
    assert(!accel::guest_pin_create_needs_rollback(0ULL));
    assert(accel::guest_pin_create_needs_rollback(42ULL));

    /* 4 GiB per-client wired cap must include quarantined bytes and reject overflow. */
    assert(accel::guest_pin_quota_allows(0ULL, accel::kMaxGuestPinnedBytesPerClient));
    assert(!accel::guest_pin_quota_allows(16384ULL, accel::kMaxGuestPinnedBytesPerClient));
    assert(!accel::guest_pin_quota_allows(accel::kMaxGuestPinnedBytesPerClient, 16384ULL));
    assert(accel::guest_pin_quota_allows(accel::kMaxGuestPinnedBytesPerClient - 16384ULL, 16384ULL));
    assert(!accel::guest_pin_quota_allows(0ULL, accel::kMaxGuestPinnedBytesPerClient + 16384ULL));
    std::printf("[PASS] test_guest_pin_quarantine_and_quota_invariants\n");
}

void test_mfb_display_info_v2_and_4k120_hidpi() {
    /* 1. Verify VESA CVT-RBv2 3840x2160@120Hz timing encoding and zero 32-bit overflow. */
    const auto &mode4k120 = mfb::select_display_mode(3840u, 2160u, mfb::kRefreshMhz120);
    assert(mode4k120.width == 3840u && mode4k120.height == 2160u);
    assert(mode4k120.refresh_mhz == mfb::kRefreshMhz120);
    assert(mode4k120.timing_id == mfb::kTimingIdBase + 7u);
    assert(mode4k120.pclk_hz == 1075804800u);

    uint32_t tw4k120[20]{};
    mfb::fill_ioav_timing_words(mode4k120, tw4k120);
    assert(tw4k120[0] == 0u);
    assert(tw4k120[1] == 3920u && tw4k120[2] == 3840u);
    assert(tw4k120[3] == 32u && tw4k120[4] == 40u && tw4k120[5] == 8u);
    assert(tw4k120[7] == 1u); /* +HSync */
    assert(tw4k120[9] == 2287u && tw4k120[10] == 2160u);
    assert(tw4k120[11] == 8u && tw4k120[12] == 6u && tw4k120[13] == 113u);
    assert(tw4k120[14] == (120u << 16));
    assert(tw4k120[15] == 0u); /* -VSync (CVT-RBv2) */
    assert(tw4k120[17] == 1075804800u);
    assert(tw4k120[6] == static_cast<uint32_t>((2287ULL * (120ULL << 16)) / 1000ULL));

    /* 2. Mode selection across 4K@60, 4K@120, 1440p@60/120, 1080p@60/120, and fractional mHz. */
    assert(mfb::select_display_mode(0u, 0u, 0u).timing_id == mfb::kTimingIdBase + 0u);
    assert(mfb::select_display_mode(0u, 0u, mfb::kRefreshMhz120).timing_id == mfb::kTimingIdBase + 1u);
    assert(mfb::select_display_mode(3840u, 2160u, mfb::kRefreshMhz60).timing_id == mfb::kTimingIdBase + 3u);
    assert(mfb::select_display_mode(3840u, 2160u, 59940u).timing_id == mfb::kTimingIdBase + 3u);
    assert(mfb::select_display_mode(3840u, 2160u, 119880u).timing_id == mfb::kTimingIdBase + 7u);
    assert(mfb::select_display_mode(2560u, 1440u, mfb::kRefreshMhz120).timing_id == mfb::kTimingIdBase + 2u);
    assert(mfb::select_display_mode(2560u, 1440u, mfb::kRefreshMhz60).timing_id == mfb::kTimingIdBase + 8u);

    /* 3. Backward-compatible KDSP v1 (88-byte) wire decode zeroes v2 fields cleanly. */
    uint8_t v1_wire[mfb::kKidoDisplayInfoV1Len]{};
    const uint32_t magic = mfb::kKidoDisplayInfoMagic;
    const uint16_t ver1  = mfb::kKidoDisplayInfoVersionV1;
    const uint16_t mfg   = 0x2c8fu;
    const uint16_t prod  = 0x1090u;
    const uint16_t wcm   = 53u;
    const uint16_t hcm   = 30u;
    const uint16_t yr    = 2026u;
    const uint16_t wk    = 1u;
    std::memcpy(v1_wire + 0, &magic, 4);
    std::memcpy(v1_wire + 4, &ver1, 2);
    std::memcpy(v1_wire + 6, &mfg, 2);
    std::memcpy(v1_wire + 8, &prod, 2);
    std::memcpy(v1_wire + 10, &wcm, 2);
    std::memcpy(v1_wire + 12, &hcm, 2);
    std::memcpy(v1_wire + 14, &yr, 2);
    std::memcpy(v1_wire + 16, &wk, 2);
    std::memcpy(v1_wire + 20, "KDO", 4);
    std::memcpy(v1_wire + 24, "Legacy Monitor", 15);

    mfb::KidoDisplayInfoWire dec_v1{};
    dec_v1.preferred_w = 9999u;
    dec_v1.transport   = mfb::kDisplayTransportDisplayPort;
    assert(mfb::decode_display_info_wire(v1_wire, sizeof(v1_wire), &dec_v1));
    assert(dec_v1.version == 1u);
    assert(std::strcmp(dec_v1.product_name, "Legacy Monitor") == 0);
    assert(dec_v1.preferred_w == 0u && dec_v1.preferred_h == 0u);
    assert(dec_v1.preferred_refresh_mhz == 0u && dec_v1.scale_120 == 0u);
    assert(dec_v1.transport == mfb::kDisplayTransportAuto);

    /* 4. KDSP v2 (108-byte) wire decode preserves 4K@120Hz HiDPI metadata and rejects truncated v2. */
    mfb::KidoDisplayInfoWire v2_src{};
    v2_src.magic                 = mfb::kKidoDisplayInfoMagic;
    v2_src.version               = mfb::kKidoDisplayInfoVersionV2;
    v2_src.legacy_mfg_id         = 0x5274u;
    v2_src.product_id            = 0x0420u;
    v2_src.width_cm              = 61u;
    v2_src.height_cm             = 36u;
    v2_src.year                  = 2026u;
    v2_src.week                  = 43u;
    std::memcpy(v2_src.mfg_id, "TST", 4);
    std::memcpy(v2_src.product_name, "UHD 120Hz Display", 18);
    v2_src.preferred_w           = 3840u;
    v2_src.preferred_h           = 2160u;
    v2_src.preferred_refresh_mhz = mfb::kRefreshMhz120;
    v2_src.scale_120             = mfb::kDisplayScale2x;
    v2_src.transport             = mfb::kDisplayTransportDisplayPort;

    mfb::KidoDisplayInfoWire dec_v2{};
    assert(!mfb::decode_display_info_wire(&v2_src, mfb::kKidoDisplayInfoV1Len, &dec_v2));
    assert(mfb::decode_display_info_wire(&v2_src, sizeof(v2_src), &dec_v2));
    assert(dec_v2.version == 2u);
    assert(dec_v2.preferred_w == 3840u && dec_v2.preferred_h == 2160u);
    assert(dec_v2.preferred_refresh_mhz == 120000u);
    assert(dec_v2.scale_120 == 240u);
    assert(dec_v2.transport == mfb::kDisplayTransportDisplayPort);

    /* Bad magic and empty product name must fail closed. */
    mfb::KidoDisplayInfoWire bad = v2_src;
    bad.magic = 0x12345678u;
    assert(!mfb::decode_display_info_wire(&bad, sizeof(bad), &dec_v2));
    bad = v2_src;
    bad.product_name[0] = '\0';
    assert(!mfb::decode_display_info_wire(&bad, sizeof(bad), &dec_v2));

    /* 5. Refresh-cap filtering keeps 60 Hz panels from advertising unachievable 120 Hz timings. */
    assert(mfb::compute_max_refresh_mhz(0u) == mfb::kRefreshMhz120);
    assert(mfb::compute_max_refresh_mhz(59940u) == mfb::kRefreshMhz60);
    assert(mfb::compute_max_refresh_mhz(mfb::kRefreshMhz60) == mfb::kRefreshMhz60);
    assert(mfb::compute_max_refresh_mhz(119880u) == mfb::kRefreshMhz120);
    assert(mfb::compute_max_refresh_mhz(mfb::kRefreshMhz120) == mfb::kRefreshMhz120);
    const uint32_t pref_4k60 = mfb::kTimingIdBase + 3u;
    assert(mfb::mode_advertised_for_max_refresh(mfb::kModes[3], pref_4k60, mfb::kRefreshMhz60));
    assert(!mfb::mode_advertised_for_max_refresh(mfb::kModes[7], pref_4k60, mfb::kRefreshMhz60));
    assert(!mfb::mode_advertised_for_max_refresh(mfb::kModes[1], pref_4k60, mfb::kRefreshMhz60));
    assert(mfb::mode_advertised_for_max_refresh(mfb::kModes[7], pref_4k60, mfb::kRefreshMhz120));

    /* 6. Real DPI calculation and transport naming. */
    assert(mfb::compute_display_dpi(1920u, 53u, 0u) == 92u);
    assert(mfb::compute_display_dpi(3840u, 61u, 0u) == 160u);
    assert(mfb::compute_display_dpi(3840u, 61u, mfb::kDisplayScale2x) == 192u);
    assert(mfb::compute_display_dpi(3840u, 53u, mfb::kDisplayScale1x) == 96u);
    assert(mfb::u32_to_f32_bits(192u) == 0x43400000u);

    assert(std::strcmp(mfb::display_transport_name(mfb::kDisplayTransportDisplayPort, 148500000u), "DisplayPort") == 0);
    assert(std::strcmp(mfb::display_transport_name(mfb::kDisplayTransportHDMI, 594000000u), "HDMI") == 0);
    assert(std::strcmp(mfb::display_transport_name(mfb::kDisplayTransportHDMI, 1075804800u), "DisplayPort") == 0);
    assert(std::strcmp(mfb::display_transport_name(mfb::kDisplayTransportAuto, 1075804800u), "DisplayPort") == 0);
    assert(std::strcmp(mfb::display_transport_name(mfb::kDisplayTransportAuto, 148500000u), "HDMI") == 0);

    std::printf("[PASS] test_mfb_display_info_v2_and_4k120_hidpi\n");
}

} // namespace

int main() {
    test_virtqueue_ring_framing();
    test_kmtl_proto_marshalling();
    test_accel_client_memory_unsupported_and_dead_notify_port();
    test_accel_filtered_uc_selectors();
    test_guest_pin_quarantine_and_quota_invariants();
    test_gl_surface_registry_and_region_parsing();
    test_gl_surface_client_attach_and_mach_port_validation();
    test_mfb_multi_build_swap_abi();
    test_mfb_swap_receipts_and_notify_table();
    test_mfb_display_info_v2_and_4k120_hidpi();
    test_mfb_iosurface_fourcc_mapping();
    test_msix_interrupt_flags();
    test_short_dma_reply_validation();
    test_nvram_chrp_v2_bank();
    test_rpc_slot_pool_out_of_order_and_unexpected_heads();
    test_rpc_slot_pool_timeout_quarantine_and_reclaim();
    test_rpc_slot_pool_full_quarantine_fail_closed();
    test_rpc_slot_pool_concurrent_threads();
    test_pageoff_strip_plan();
    test_pageoff_lru_eviction_and_clean_reclaim();
    test_pageoff_concurrent_redirty_generation_and_token_swap();
    test_pageoff_multiplane_error_and_orphan_teardown();
    test_pageoff_prepared_memory_guard();
    std::printf("KidoVirtioDriversTest: ALL PASSED\n");
    return 0;
}
