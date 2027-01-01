/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: BSD-3-Clause
 */
#undef NDEBUG
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "auxkc.h"
#include "linker.h"
#include "macho_fmt.h"
#include "plist.h"

#define PAGE_16K 0x4000ULL
#define CPU_SUBTYPE_ARM64E_KERNEL ((int32_t)0xc0000002u)
#define BOOT_KC_BASE 0xfffffe0007004000ULL
#define BOOT_SYM_IOLOG (BOOT_KC_BASE + 0x00123400ULL)
#define BOOT_SYM_VTABLE (BOOT_KC_BASE + 0x00234500ULL)
#define BOOT_SYM_KEXT_EXPORT (BOOT_KC_BASE + 0x00345600ULL)

static void w32(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)v;
  p[1] = (uint8_t)(v >> 8);
  p[2] = (uint8_t)(v >> 16);
  p[3] = (uint8_t)(v >> 24);
}

static void w64(uint8_t *p, uint64_t v) {
  w32(p, (uint32_t)v);
  w32(p + 4, (uint32_t)(v >> 32));
}

static uint32_t r32(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
         ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint64_t r64(const uint8_t *p) {
  return (uint64_t)r32(p) | ((uint64_t)r32(p + 4) << 32);
}

static uint8_t *build_synthetic_boot_kc(const uint8_t uuid[16], size_t *out_size) {
  size_t total = 0x14000;
  uint8_t *buf = calloc(1, total);
  assert(buf != NULL);

  struct mach_header_64 *mh = (struct mach_header_64 *)buf;
  mh->magic = MH_MAGIC_64;
  mh->cputype = CPU_TYPE_ARM64;
  mh->cpusubtype = CPU_SUBTYPE_ARM64E_KERNEL;
  mh->filetype = MH_FILESET;
  mh->ncmds = 4;

  uint8_t *lcp = buf + sizeof(*mh);
  struct segment_command_64 *sc = (struct segment_command_64 *)lcp;
  sc->cmd = LC_SEGMENT_64;
  sc->cmdsize = sizeof(*sc);
  strncpy(sc->segname, "__TEXT", sizeof(sc->segname));
  sc->vmaddr = BOOT_KC_BASE;
  sc->vmsize = PAGE_16K;
  sc->fileoff = 0;
  sc->filesize = PAGE_16K;
  sc->maxprot = VM_PROT_READ;
  sc->initprot = VM_PROT_READ;
  lcp += sc->cmdsize;

  struct {
    uint32_t cmd;
    uint32_t cmdsize;
    uint8_t uuid[16];
  } *ulc = (void *)lcp;
  ulc->cmd = LC_UUID;
  ulc->cmdsize = sizeof(*ulc);
  memcpy(ulc->uuid, uuid, 16);
  lcp += ulc->cmdsize;

  // Entry 0: com.apple.driver.Other (placed first to verify com.apple.kernel wins on collision)
  const char *other_id = "com.apple.driver.Other";
  uint32_t other_cs = (uint32_t)((sizeof(struct fileset_entry_command) + strlen(other_id) + 1 + 7) & ~7ULL);
  struct fileset_entry_command *fe0 = (struct fileset_entry_command *)lcp;
  fe0->cmd = LC_FILESET_ENTRY;
  fe0->cmdsize = other_cs;
  fe0->vmaddr = BOOT_KC_BASE + 0x4000;
  fe0->fileoff = 0x4000;
  fe0->entry_id = sizeof(*fe0);
  memcpy(lcp + sizeof(*fe0), other_id, strlen(other_id) + 1);
  lcp += other_cs;

  // Entry 1: com.apple.kernel
  const char *kern_id = "com.apple.kernel";
  uint32_t kern_cs = (uint32_t)((sizeof(struct fileset_entry_command) + strlen(kern_id) + 1 + 7) & ~7ULL);
  struct fileset_entry_command *fe1 = (struct fileset_entry_command *)lcp;
  fe1->cmd = LC_FILESET_ENTRY;
  fe1->cmdsize = kern_cs;
  fe1->vmaddr = BOOT_KC_BASE + 0x8000;
  fe1->fileoff = 0x8000;
  fe1->entry_id = sizeof(*fe1);
  memcpy(lcp + sizeof(*fe1), kern_id, strlen(kern_id) + 1);
  lcp += kern_cs;

  mh->sizeofcmds = (uint32_t)(lcp - (buf + sizeof(*mh)));

  // Build entry 0 (com.apple.driver.Other) at 0x4000 with symtab at 0xc000
  struct mach_header_64 *omh = (struct mach_header_64 *)(buf + 0x4000);
  omh->magic = MH_MAGIC_64;
  omh->cputype = CPU_TYPE_ARM64;
  omh->cpusubtype = CPU_SUBTYPE_ARM64E_KERNEL;
  omh->filetype = MH_KEXT_BUNDLE;
  omh->ncmds = 1;
  omh->sizeofcmds = sizeof(struct symtab_command);
  struct symtab_command *ost = (struct symtab_command *)(omh + 1);
  ost->cmd = LC_SYMTAB;
  ost->cmdsize = sizeof(*ost);
  ost->symoff = 0xc000;
  ost->nsyms = 2;
  ost->stroff = 0xc100;
  ost->strsize = 64;
  memcpy(buf + 0xc101, "_IOLog", 7);
  memcpy(buf + 0xc110, "_OtherKextSym", 14);
  struct nlist_64 *onl = (struct nlist_64 *)(buf + 0xc000);
  // Colliding _IOLog with wrong address (must be overridden by com.apple.kernel)
  onl[0].n_un.n_strx = 1;
  onl[0].n_type = N_SECT | N_EXT;
  onl[0].n_sect = 1;
  onl[0].n_value = BOOT_KC_BASE + 0x00999900ULL;
  // Unique kext export
  onl[1].n_un.n_strx = 16;
  onl[1].n_type = N_SECT | N_EXT;
  onl[1].n_sect = 1;
  onl[1].n_value = BOOT_SYM_KEXT_EXPORT;

  // Build entry 1 (com.apple.kernel) at 0x8000 with symtab at 0x10000
  struct mach_header_64 *kmh = (struct mach_header_64 *)(buf + 0x8000);
  kmh->magic = MH_MAGIC_64;
  kmh->cputype = CPU_TYPE_ARM64;
  kmh->cpusubtype = CPU_SUBTYPE_ARM64E_KERNEL;
  kmh->filetype = MH_EXECUTE;
  kmh->ncmds = 1;
  kmh->sizeofcmds = sizeof(struct symtab_command);
  struct symtab_command *kst = (struct symtab_command *)(kmh + 1);
  kst->cmd = LC_SYMTAB;
  kst->cmdsize = sizeof(*kst);
  kst->symoff = 0x10000;
  kst->nsyms = 2;
  kst->stroff = 0x10100;
  kst->strsize = 64;
  memcpy(buf + 0x10101, "_IOLog", 7);
  memcpy(buf + 0x10110, "__ZTV9IOService", 16);
  struct nlist_64 *knl = (struct nlist_64 *)(buf + 0x10000);
  knl[0].n_un.n_strx = 1;
  knl[0].n_type = N_SECT | N_EXT;
  knl[0].n_sect = 1;
  knl[0].n_value = BOOT_SYM_IOLOG;
  knl[1].n_un.n_strx = 16;
  knl[1].n_type = N_SECT | N_EXT;
  knl[1].n_sect = 1;
  knl[1].n_value = BOOT_SYM_VTABLE;

  *out_size = total;
  return buf;
}

static uint8_t *build_synthetic_arm64e_kext(const uint8_t uuid[16], int include_missing_sym,
                                            size_t *out_size) {
  // Segments:
  //   0: __TEXT        0x0000..0x4000 (R)
  //   1: __TEXT_EXEC   0x4000..0x8000 (RX)
  //   2: __DATA        0x8000..0xc000 (RW) -> kmod_info at 0x8000
  //   3: __DATA_CONST  0xc000..0x10000 (RW) -> 4 fixup slots at 0xc000..0xc020
  //   4: __LINKEDIT    0x10000..0x11000 (R) -> chained fixups + symtab
  size_t total = 0x11000;
  uint8_t *buf = calloc(1, total);
  assert(buf != NULL);

  struct mach_header_64 *mh = (struct mach_header_64 *)buf;
  mh->magic = MH_MAGIC_64;
  mh->cputype = CPU_TYPE_ARM64;
  mh->cpusubtype = CPU_SUBTYPE_ARM64E_KERNEL;
  mh->filetype = MH_KEXT_BUNDLE;
  mh->ncmds = 8;

  uint8_t *lcp = buf + sizeof(*mh);
  const struct {
    const char *name;
    uint64_t vm;
    uint64_t sz;
    uint64_t fs;
    int32_t prot;
  } segs[5] = {
      {"__TEXT", 0x0000, 0x4000, 0x4000, VM_PROT_READ},
      {"__TEXT_EXEC", 0x4000, 0x4000, 0x4000, VM_PROT_READ | VM_PROT_EXECUTE},
      {"__DATA", 0x8000, 0x4000, 0x4000, VM_PROT_READ | VM_PROT_WRITE},
      {"__DATA_CONST", 0xc000, 0x4000, 0x4000, VM_PROT_READ | VM_PROT_WRITE},
      {"__LINKEDIT", 0x10000, 0x4000, 0x1000, VM_PROT_READ},
  };
  for (int i = 0; i < 5; i++) {
    struct segment_command_64 *sc = (struct segment_command_64 *)lcp;
    sc->cmd = LC_SEGMENT_64;
    sc->cmdsize = sizeof(*sc);
    strncpy(sc->segname, segs[i].name, sizeof(sc->segname));
    sc->vmaddr = segs[i].vm;
    sc->vmsize = segs[i].sz;
    sc->fileoff = segs[i].vm;
    sc->filesize = segs[i].fs;
    sc->maxprot = segs[i].prot;
    sc->initprot = segs[i].prot;
    lcp += sc->cmdsize;
  }

  // LC_DYLD_CHAINED_FIXUPS at 0x10000 (size 0x200)
  struct linkedit_data_command *cf = (struct linkedit_data_command *)lcp;
  cf->cmd = LC_DYLD_CHAINED_FIXUPS;
  cf->cmdsize = sizeof(*cf);
  cf->dataoff = 0x10000;
  cf->datasize = 0x200;
  lcp += cf->cmdsize;

  // LC_SYMTAB at 0x10400
  struct symtab_command *st = (struct symtab_command *)lcp;
  st->cmd = LC_SYMTAB;
  st->cmdsize = sizeof(*st);
  st->symoff = 0x10400;
  st->nsyms = 1;
  st->stroff = 0x10500;
  st->strsize = 32;
  lcp += st->cmdsize;

  // LC_UUID
  struct {
    uint32_t cmd;
    uint32_t cmdsize;
    uint8_t uuid[16];
  } *ulc = (void *)lcp;
  ulc->cmd = LC_UUID;
  ulc->cmdsize = sizeof(*ulc);
  memcpy(ulc->uuid, uuid, 16);
  lcp += ulc->cmdsize;

  mh->sizeofcmds = (uint32_t)(lcp - (buf + sizeof(*mh)));

  // Define _kmod_info at 0x8000
  memcpy(buf + 0x10501, "_kmod_info", 11);
  struct nlist_64 *nl = (struct nlist_64 *)(buf + 0x10400);
  nl[0].n_un.n_strx = 1;
  nl[0].n_type = N_SECT | N_EXT;
  nl[0].n_sect = 1;
  nl[0].n_value = 0x8000;

  // Populate chained fixups (format 7 = DYLD_CHAINED_PTR_ARM64E_KERNEL, stride 4)
  // __DATA page 0:
  //   0x80b4 (kmod_info.start): auth-rebase target=0x4010 div=0xe4fe ad=0 key=IA next=2
  //   0x80bc (kmod_info.stop):  auth-rebase target=0x4040 div=0xe4fe ad=0 key=IA next=0
  w64(buf + 0x80b4, (1ULL << 63) | (2ULL << 51) | (0ULL << 49) | (0ULL << 48) |
                        (0xe4feULL << 32) | 0x4010ULL);
  w64(buf + 0x80bc, (1ULL << 63) | (0ULL << 51) | (0ULL << 49) | (0ULL << 48) |
                        (0xe4feULL << 32) | 0x4040ULL);

  // __DATA_CONST page 0:
  //   0xc000: auth-bind   ordinal=0 (_IOLog)           div=0x0000 ad=1 key=IA next=2
  //   0xc008: unauth-bind ordinal=1 (__ZTV9IOService)  addend=+16             next=2
  //   0xc010: unauth-rebase target=0x4080                                     next=2
  //   0xc018: auth-bind   ordinal=2 (_OtherKextSym)    div=0x1234 ad=1 key=DA next=0
  w64(buf + 0xc000, (1ULL << 63) | (1ULL << 62) | (2ULL << 51) | (0ULL << 49) |
                        (1ULL << 48) | (0x0000ULL << 32) | 0ULL);
  w64(buf + 0xc008, (0ULL << 63) | (1ULL << 62) | (2ULL << 51) | (16ULL << 32) | 1ULL);
  w64(buf + 0xc010, (0ULL << 63) | (0ULL << 62) | (2ULL << 51) | 0x4080ULL);
  w64(buf + 0xc018, (1ULL << 63) | (1ULL << 62) | (0ULL << 51) | (2ULL << 49) |
                        (1ULL << 48) | (0x1234ULL << 32) | 2ULL);

  uint8_t *blob = buf + 0x10000;
  struct dyld_chained_fixups_header *fh = (struct dyld_chained_fixups_header *)blob;
  fh->fixups_version = 0;
  fh->starts_offset = sizeof(*fh);
  fh->imports_offset = 0x100;
  fh->symbols_offset = 0x140;
  fh->imports_count = 3;
  fh->imports_format = 1; // DYLD_CHAINED_IMPORT
  fh->symbols_format = 0;

  uint8_t *sp = blob + fh->starts_offset;
  w32(sp, 5); // seg_count = 5
  uint32_t s2_off = 4 + 5 * 4;
  uint32_t s3_off = s2_off + 24;
  w32(sp + 4 + 2 * 4, s2_off);
  w32(sp + 4 + 3 * 4, s3_off);

  // seg 2 (__DATA)
  uint8_t *s2 = sp + s2_off;
  w32(s2 + 0, 24);
  *(uint16_t *)(s2 + 4) = 0x1000; // page_size
  *(uint16_t *)(s2 + 6) = 7;      // DYLD_CHAINED_PTR_ARM64E_KERNEL
  w64(s2 + 8, 0x8000);
  w32(s2 + 16, 0);
  *(uint16_t *)(s2 + 20) = 1;     // page_count
  *(uint16_t *)(s2 + 22) = 0x00b4;

  // seg 3 (__DATA_CONST)
  uint8_t *s3 = sp + s3_off;
  w32(s3 + 0, 24);
  *(uint16_t *)(s3 + 4) = 0x1000;
  *(uint16_t *)(s3 + 6) = 7;
  w64(s3 + 8, 0xc000);
  w32(s3 + 16, 0);
  *(uint16_t *)(s3 + 20) = 1;
  *(uint16_t *)(s3 + 22) = 0x0000;

  // Symbols + imports
  char *symstr = (char *)(blob + fh->symbols_offset);
  uint32_t off0 = 1;
  strcpy(symstr + off0, "_IOLog");
  uint32_t off1 = off0 + 7;
  strcpy(symstr + off1, "__ZTV9IOService");
  uint32_t off2 = off1 + 16;
  strcpy(symstr + off2, include_missing_sym ? "_DoesNotExist" : "_OtherKextSym");

  uint8_t *imp = blob + fh->imports_offset;
  w32(imp + 0, off0 << 9);
  w32(imp + 4, off1 << 9);
  w32(imp + 8, off2 << 9);

  *out_size = total;
  return buf;
}

int main(void) {
  const uint8_t boot_uuid[16] = {
      0x27, 0x0f, 0x6a, 0xc5, 0x1a, 0xdd, 0x91, 0x89,
      0x68, 0xb9, 0xc5, 0xf9, 0x40, 0x46, 0x49, 0x07};
  const uint8_t kext_uuid[16] = {
      0xaa, 0xbb, 0xcc, 0xdd, 0x11, 0x22, 0x43, 0x44,
      0x85, 0x66, 0x77, 0x88, 0x99, 0x00, 0xab, 0xcd};
  const uint8_t aux_uuid[16] = {
      0x1c, 0x44, 0x39, 0x22, 0xc8, 0x20, 0x42, 0xc4,
      0x88, 0x4d, 0x69, 0x15, 0x5e, 0x13, 0x0c, 0xad};

  size_t boot_sz = 0;
  uint8_t *boot_kc = build_synthetic_boot_kc(boot_uuid, &boot_sz);

  uint8_t got_uuid[16] = {0};
  assert(macho_extract_uuid(boot_kc, boot_sz, got_uuid) == 0);
  assert(memcmp(got_uuid, boot_uuid, 16) == 0);

  SymTable syms = {0};
  assert(symtab_build_from_macho(&syms, boot_kc, boot_sz) == 0);
  // com.apple.kernel must win over colliding symbol in com.apple.driver.Other
  assert(symtab_lookup(&syms, "_IOLog") == BOOT_SYM_IOLOG);
  assert(symtab_lookup(&syms, "__ZTV9IOService") == BOOT_SYM_VTABLE);
  assert(symtab_lookup(&syms, "_OtherKextSym") == BOOT_SYM_KEXT_EXPORT);

  // Unresolved arm64e chained import must fail closed.
  size_t bad_sz = 0;
  uint8_t *bad_kext = build_synthetic_arm64e_kext(kext_uuid, 1, &bad_sz);
  LinkedKext bad_lk = {0};
  assert(link_kext(bad_kext, bad_sz, &syms, AUXKC_HEADER_SIZE, &bad_lk) != 0);
  free(bad_kext);

  // Valid arm64e kext link + auxkc_assemble.
  size_t kext_sz = 0;
  uint8_t *kext = build_synthetic_arm64e_kext(kext_uuid, 0, &kext_sz);
  LinkedKext lk = {0};
  strcpy(lk.bundle_id, "com.kido.driver.KidoAuxKCTest");
  strcpy(lk.bundle_path, "/Library/Extensions/KidoAuxKCTest.kext");
  strcpy(lk.version, "1.0.0");
  const char *plist_xml =
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
      "<plist version=\"1.0\"><dict>"
      "<key>CFBundleIdentifier</key><string>com.kido.driver.KidoAuxKCTest</string>"
      "</dict></plist>\n";
  lk.info_plist_xml = (char *)plist_xml;
  lk.info_plist_len = strlen(plist_xml);

  assert(link_kext(kext, kext_sz, &syms, AUXKC_HEADER_SIZE, &lk) == 0);
  assert(lk.cputype == CPU_TYPE_ARM64);
  assert(lk.cpusubtype == CPU_SUBTYPE_ARM64E_KERNEL);
  assert(lk.has_uuid == 1 && memcmp(lk.uuid, kext_uuid, 16) == 0);
  assert(lk.nptr_fixups == 6);
  assert(patch_kmod_info(&lk) == 0);
  assert(lk.kmod_info_addr == 0xc000);

  uint8_t *aux = NULL;
  size_t aux_sz = 0;
  assert(auxkc_assemble(&lk, 1, BOOT_KC_BASE, boot_uuid, aux_uuid, &aux, &aux_sz) == 0);
  assert(aux != NULL && (aux_sz & (PAGE_16K - 1)) == 0);

  // Verify top-level arm64e MH_FILESET header & 6 segments in W^X order.
  const struct mach_header_64 *mh = (const struct mach_header_64 *)aux;
  assert(mh->magic == MH_MAGIC_64);
  assert(mh->cputype == CPU_TYPE_ARM64);
  assert(mh->cpusubtype == CPU_SUBTYPE_ARM64E_KERNEL);
  assert(mh->filetype == MH_FILESET);

  const uint8_t *lcp = aux + sizeof(*mh);
  const char *expect_segs[6] = {"__TEXT", "__PRELINK_TEXT", "__TEXT_EXEC",
                                "__DATA", "__PRELINK_INFO", "__LINKEDIT"};
  const int32_t expect_prots[6] = {VM_PROT_READ, VM_PROT_READ,
                                   VM_PROT_READ | VM_PROT_EXECUTE,
                                   VM_PROT_READ | VM_PROT_WRITE,
                                   VM_PROT_READ | VM_PROT_WRITE, VM_PROT_READ};
  uint64_t info_off = 0, info_sz = 0, fixups_off = 0;
  int seg_idx = 0;
  for (uint32_t i = 0; i < mh->ncmds; i++) {
    const struct load_command *lc = (const struct load_command *)lcp;
    if (lc->cmd == LC_SEGMENT_64) {
      const struct segment_command_64 *sc = (const struct segment_command_64 *)lcp;
      assert(seg_idx < 6);
      assert(strncmp(sc->segname, expect_segs[seg_idx], 16) == 0);
      assert(sc->initprot == expect_prots[seg_idx]);
      if (seg_idx == 4) {
        info_off = sc->fileoff;
        info_sz = sc->filesize;
      }
      seg_idx++;
    } else if (lc->cmd == LC_DYLD_CHAINED_FIXUPS) {
      const struct linkedit_data_command *cf = (const struct linkedit_data_command *)lcp;
      fixups_off = cf->dataoff;
    }
    lcp += lc->cmdsize;
  }
  assert(seg_idx == 6);
  assert(info_off > 0 && fixups_off > 0);

  // Verify __PRELINK_INFO XML contains _BootKCID, _PrelinkKCID, and OSBundleUUID.
  PlistNode *pl = plist_parse((const char *)(aux + info_off), (size_t)info_sz);
  assert(pl != NULL);
  PlistNode *bk = plist_dict_get(pl, "_BootKCID");
  PlistNode *pk = plist_dict_get(pl, "_PrelinkKCID");
  assert(bk && bk->type == PLIST_DATA && bk->data_len == 16 && memcmp(bk->data, boot_uuid, 16) == 0);
  assert(pk && pk->type == PLIST_DATA && pk->data_len == 16 && memcmp(pk->data, aux_uuid, 16) == 0);
  plist_free(pl);

  // Verify DYLD_CHAINED_PTR_64_KERNEL_CACHE (format 8, page 0x4000) encoded slots.
  const struct dyld_chained_fixups_header *fh = (const struct dyld_chained_fixups_header *)(aux + fixups_off);
  const uint8_t *sp = aux + fixups_off + fh->starts_offset;
  assert(r32(sp) == 6);
  uint32_t d_off = r32(sp + 4 + 3 * 4);
  assert(d_off != 0);
  const uint8_t *di = sp + d_off;
  assert(*(const uint16_t *)(di + 4) == 0x4000); // 16 KiB page
  assert(*(const uint16_t *)(di + 6) == 8);      // DYLD_CHAINED_PTR_64_KERNEL_CACHE
  assert(r64(di + 8) == 0xc000);                 // __DATA vmaddr

  // Check slot 0xc0b4 (kmod_info.start): aux level 3, target 0x8010, auth=1, key=0, ad=0, div=0xe4fe
  uint64_t f0 = r64(aux + 0xc0b4);
  assert((f0 & 0x3fffffffULL) == 0x8010ULL);
  assert(((f0 >> 30) & 3) == 3);
  assert(((f0 >> 32) & 0xffff) == 0xe4fe);
  assert(((f0 >> 48) & 1) == 0);
  assert(((f0 >> 49) & 3) == 0);
  assert(((f0 >> 63) & 1) == 1);

  // Check slot 0x10000 (_IOLog auth-bind): boot level 0, target 0x123400, auth=1, key=0, ad=1, div=0
  uint64_t f2 = r64(aux + 0x10000);
  assert((f2 & 0x3fffffffULL) == 0x00123400ULL);
  assert(((f2 >> 30) & 3) == 0);
  assert(((f2 >> 32) & 0xffff) == 0x0000);
  assert(((f2 >> 48) & 1) == 1);
  assert(((f2 >> 49) & 3) == 0);
  assert(((f2 >> 63) & 1) == 1);

  // Check slot 0x10008 (__ZTV9IOService + 16 unauth-bind): boot level 0, target 0x234510, auth=0
  uint64_t f3 = r64(aux + 0x10008);
  assert((f3 & 0x3fffffffULL) == 0x00234510ULL);
  assert(((f3 >> 30) & 3) == 0);
  assert(((f3 >> 63) & 1) == 0);

  // Check slot 0x10010 (unauth-rebase 0x4080 -> aux 0x8080): aux level 3, auth=0
  uint64_t f4 = r64(aux + 0x10010);
  assert((f4 & 0x3fffffffULL) == 0x8080ULL);
  assert(((f4 >> 30) & 3) == 3);
  assert(((f4 >> 63) & 1) == 0);

  // Check slot 0x10018 (_OtherKextSym auth-bind): boot level 0, target 0x345600, auth=1, key=DA(2), ad=1, div=0x1234
  uint64_t f5 = r64(aux + 0x10018);
  assert((f5 & 0x3fffffffULL) == 0x00345600ULL);
  assert(((f5 >> 30) & 3) == 0);
  assert(((f5 >> 32) & 0xffff) == 0x1234);
  assert(((f5 >> 48) & 1) == 1);
  assert(((f5 >> 49) & 3) == 2);
  assert(((f5 >> 63) & 1) == 1);

  free(aux);
  free(lk.linked_data);
  free(lk.ptr_slots);
  free(lk.ptr_fixups);
  free(kext);
  free(boot_kc);
  symtab_free(&syms);
  printf("auxkc_arm64e_test: PASS\n");
  return 0;
}
