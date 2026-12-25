/*
 * SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 The kido authors
 *
 * Clean-room /usr/bin/metal-info utility reporting available Metal devices,
 * architecture, capability flags, GPU families, and memory/threadgroup limits.
 */

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

@protocol KidoMetalInfoArchitecture <NSObject>
@optional
- (NSString *)name;
@end

@protocol KidoMetalInfoDevice <NSObject>
@optional
- (NSString *)name;
- (id)architecture;
- (uint64_t)registryID;
- (BOOL)hasUnifiedMemory;
- (BOOL)isHeadless;
- (BOOL)isLowPower;
- (BOOL)isRemovable;
- (BOOL)supportsFamily:(MTLGPUFamily)gpuFamily;
- (uint64_t)recommendedMaxWorkingSetSize;
- (NSUInteger)maxBufferLength;
- (NSUInteger)maxThreadgroupMemoryLength;
- (MTLSize)maxThreadsPerThreadgroup;
- (NSUInteger)currentAllocatedSize;
@end

typedef struct {
    const char *name;
    NSInteger family;
} MetalFamilySpec;

/*
 * Metal MTLGPUFamily ABI values (matching Apple Metal and KidoMetalInternal.h).
 * Using explicit integer values avoids deprecation and SDK availability warnings
 * when compiling against older or newer macOS SDKs.
 */
static const MetalFamilySpec kMetalFamilies[] = {
    { "Apple1",  1001 },
    { "Apple2",  1002 },
    { "Apple3",  1003 },
    { "Apple4",  1004 },
    { "Apple5",  1005 },
    { "Apple6",  1006 },
    { "Apple7",  1007 },
    { "Apple8",  1008 },
    { "Apple9",  1009 },
    { "Apple10", 1010 },
    { "Mac1",    2001 },
    { "Mac2",    2002 },
    { "Common1", 3001 },
    { "Common2", 3002 },
    { "Common3", 3003 },
    { "Metal3",  5001 },
    { "Metal4",  5002 },
};

enum {
    kMetalFamilyCount = (int)(sizeof(kMetalFamilies) / sizeof(kMetalFamilies[0]))
};

typedef struct {
    char *name;
    char *architecture;
    bool has_registry_id;
    uint64_t registry_id;
    bool is_default;

    bool has_unified_memory_known;
    bool has_unified_memory;
    bool is_headless_known;
    bool is_headless;
    bool is_low_power_known;
    bool is_low_power;
    bool is_removable_known;
    bool is_removable;

    bool supports_family_known;
    bool supported_families[kMetalFamilyCount];

    bool has_recommended_max_working_set_size;
    uint64_t recommended_max_working_set_size;
    bool has_max_buffer_length;
    uint64_t max_buffer_length;
    bool has_max_threadgroup_memory_length;
    uint64_t max_threadgroup_memory_length;
    bool has_max_threads_per_threadgroup;
    uint64_t max_threads_width;
    uint64_t max_threads_height;
    uint64_t max_threads_depth;
    bool has_current_allocated_size;
    uint64_t current_allocated_size;
} MetalDeviceInfo;

static void
print_usage(FILE *out)
{
    fprintf(out,
            "Usage: metal-info [--json] [--help|-h]\n"
            "\n"
            "Display information about available Metal GPU devices.\n"
            "\n"
            "Options:\n"
            "  --json      Output device information as JSON\n"
            "  -h, --help  Show this help message and exit\n");
}

static char *
copy_nsstring_utf8(NSString *str)
{
    if (str == nil) {
        return NULL;
    }
    const char *utf8 = [str UTF8String];
    if (utf8 == NULL) {
        return NULL;
    }
    size_t len = strlen(utf8);
    char *dup = (char *)malloc(len + 1u);
    if (dup == NULL) {
        return NULL;
    }
    memcpy(dup, utf8, len + 1u);
    return dup;
}

static void
free_device_info(MetalDeviceInfo *info)
{
    if (info == NULL) {
        return;
    }
    free(info->name);
    free(info->architecture);
    memset(info, 0, sizeof(*info));
}

static void
collect_device_info(id rawDev, id defaultDev, bool forceDefault, MetalDeviceInfo *out)
{
    memset(out, 0, sizeof(*out));
    if (rawDev == nil) {
        return;
    }

    id<KidoMetalInfoDevice> dev = (id<KidoMetalInfoDevice>)rawDev;

    if ([dev respondsToSelector:@selector(name)]) {
        out->name = copy_nsstring_utf8([dev name]);
    }

    if ([dev respondsToSelector:@selector(architecture)]) {
        id archObj = [dev architecture];
        if (archObj != nil && [archObj respondsToSelector:@selector(name)]) {
            id<KidoMetalInfoArchitecture> arch = (id<KidoMetalInfoArchitecture>)archObj;
            out->architecture = copy_nsstring_utf8([arch name]);
        }
    }

    if ([dev respondsToSelector:@selector(registryID)]) {
        out->has_registry_id = true;
        out->registry_id = [dev registryID];
    }

    if (forceDefault) {
        out->is_default = true;
    } else if (defaultDev != nil) {
        if (rawDev == defaultDev) {
            out->is_default = true;
        } else if (out->has_registry_id &&
                   [defaultDev respondsToSelector:@selector(registryID)]) {
            id<KidoMetalInfoDevice> defTyped = (id<KidoMetalInfoDevice>)defaultDev;
            if ([defTyped registryID] == out->registry_id) {
                out->is_default = true;
            }
        }
    }

    if ([dev respondsToSelector:@selector(hasUnifiedMemory)]) {
        out->has_unified_memory_known = true;
        out->has_unified_memory = [dev hasUnifiedMemory] ? true : false;
    }

    if ([dev respondsToSelector:@selector(isHeadless)]) {
        out->is_headless_known = true;
        out->is_headless = [dev isHeadless] ? true : false;
    }

    if ([dev respondsToSelector:@selector(isLowPower)]) {
        out->is_low_power_known = true;
        out->is_low_power = [dev isLowPower] ? true : false;
    }

    if ([dev respondsToSelector:@selector(isRemovable)]) {
        out->is_removable_known = true;
        out->is_removable = [dev isRemovable] ? true : false;
    }

    if ([dev respondsToSelector:@selector(supportsFamily:)]) {
        out->supports_family_known = true;
        for (int i = 0; i < kMetalFamilyCount; i++) {
            MTLGPUFamily fam = (MTLGPUFamily)kMetalFamilies[i].family;
            out->supported_families[i] = [dev supportsFamily:fam] ? true : false;
        }
    }

    if ([dev respondsToSelector:@selector(recommendedMaxWorkingSetSize)]) {
        out->has_recommended_max_working_set_size = true;
        out->recommended_max_working_set_size = [dev recommendedMaxWorkingSetSize];
    }

    if ([dev respondsToSelector:@selector(maxBufferLength)]) {
        out->has_max_buffer_length = true;
        out->max_buffer_length = (uint64_t)[dev maxBufferLength];
    }

    if ([dev respondsToSelector:@selector(maxThreadgroupMemoryLength)]) {
        out->has_max_threadgroup_memory_length = true;
        out->max_threadgroup_memory_length = (uint64_t)[dev maxThreadgroupMemoryLength];
    }

    if ([dev respondsToSelector:@selector(maxThreadsPerThreadgroup)]) {
        MTLSize sz = [dev maxThreadsPerThreadgroup];
        out->has_max_threads_per_threadgroup = true;
        out->max_threads_width = (uint64_t)sz.width;
        out->max_threads_height = (uint64_t)sz.height;
        out->max_threads_depth = (uint64_t)sz.depth;
    }

    if ([dev respondsToSelector:@selector(currentAllocatedSize)]) {
        out->has_current_allocated_size = true;
        out->current_allocated_size = (uint64_t)[dev currentAllocatedSize];
    }
}

static void
print_json_string(FILE *out, const char *s)
{
    fputc('"', out);
    if (s != NULL) {
        for (const unsigned char *p = (const unsigned char *)s; *p != '\0'; p++) {
            unsigned char c = *p;
            switch (c) {
            case '"':  fputs("\\\"", out); break;
            case '\\': fputs("\\\\", out); break;
            case '\b': fputs("\\b", out);  break;
            case '\f': fputs("\\f", out);  break;
            case '\n': fputs("\\n", out);  break;
            case '\r': fputs("\\r", out);  break;
            case '\t': fputs("\\t", out);  break;
            default:
                if (c < 0x20u) {
                    fprintf(out, "\\u%04x", (unsigned int)c);
                } else {
                    fputc((int)c, out);
                }
                break;
            }
        }
    }
    fputc('"', out);
}

static void
print_json_opt_bool(FILE *out, bool known, bool value)
{
    if (!known) {
        fputs("null", out);
    } else {
        fputs(value ? "true" : "false", out);
    }
}

static void
print_json_opt_u64(FILE *out, bool known, uint64_t value)
{
    if (!known) {
        fputs("null", out);
    } else {
        fprintf(out, "%" PRIu64, value);
    }
}

static void
print_json_output(FILE *out, const MetalDeviceInfo *infos, size_t count)
{
    if (count == 0) {
        fputs("{\"available\":false,\"devices\":[]}\n", out);
        return;
    }

    fputs("{\n", out);
    fputs("  \"available\": true,\n", out);
    fprintf(out, "  \"deviceCount\": %zu,\n", count);
    fputs("  \"devices\": [\n", out);

    for (size_t i = 0; i < count; i++) {
        const MetalDeviceInfo *d = &infos[i];
        fputs("    {\n", out);

        fputs("      \"name\": ", out);
        if (d->name != NULL) {
            print_json_string(out, d->name);
        } else {
            fputs("null", out);
        }
        fputs(",\n", out);

        fputs("      \"architecture\": ", out);
        if (d->architecture != NULL) {
            print_json_string(out, d->architecture);
        } else {
            fputs("null", out);
        }
        fputs(",\n", out);

        fputs("      \"registryID\": ", out);
        print_json_opt_u64(out, d->has_registry_id, d->registry_id);
        fputs(",\n", out);

        fprintf(out, "      \"isDefault\": %s,\n", d->is_default ? "true" : "false");

        fputs("      \"flags\": {\n", out);
        fputs("        \"hasUnifiedMemory\": ", out);
        print_json_opt_bool(out, d->has_unified_memory_known, d->has_unified_memory);
        fputs(",\n", out);
        fputs("        \"isHeadless\": ", out);
        print_json_opt_bool(out, d->is_headless_known, d->is_headless);
        fputs(",\n", out);
        fputs("        \"isLowPower\": ", out);
        print_json_opt_bool(out, d->is_low_power_known, d->is_low_power);
        fputs(",\n", out);
        fputs("        \"isRemovable\": ", out);
        print_json_opt_bool(out, d->is_removable_known, d->is_removable);
        fputs("\n      },\n", out);

        fputs("      \"supportedFamilies\": [", out);
        if (d->supports_family_known) {
            bool first = true;
            for (int f = 0; f < kMetalFamilyCount; f++) {
                if (!d->supported_families[f]) {
                    continue;
                }
                if (!first) {
                    fputs(", ", out);
                }
                print_json_string(out, kMetalFamilies[f].name);
                first = false;
            }
        }
        fputs("],\n", out);

        fputs("      \"limits\": {\n", out);
        fputs("        \"recommendedMaxWorkingSetSize\": ", out);
        print_json_opt_u64(out, d->has_recommended_max_working_set_size,
                           d->recommended_max_working_set_size);
        fputs(",\n", out);
        fputs("        \"maxBufferLength\": ", out);
        print_json_opt_u64(out, d->has_max_buffer_length, d->max_buffer_length);
        fputs(",\n", out);
        fputs("        \"maxThreadgroupMemoryLength\": ", out);
        print_json_opt_u64(out, d->has_max_threadgroup_memory_length,
                           d->max_threadgroup_memory_length);
        fputs(",\n", out);
        fputs("        \"maxThreadsPerThreadgroup\": ", out);
        if (d->has_max_threads_per_threadgroup) {
            fprintf(out,
                    "{\"width\": %" PRIu64 ", \"height\": %" PRIu64 ", \"depth\": %" PRIu64 "}",
                    d->max_threads_width, d->max_threads_height, d->max_threads_depth);
        } else {
            fputs("null", out);
        }
        fputs(",\n", out);
        fputs("        \"currentAllocatedSize\": ", out);
        print_json_opt_u64(out, d->has_current_allocated_size, d->current_allocated_size);
        fputs("\n      }\n", out);

        fprintf(out, "    }%s\n", (i + 1u < count) ? "," : "");
    }

    fputs("  ]\n", out);
    fputs("}\n", out);
}

static void
format_bytes(uint64_t bytes, char *buf, size_t cap)
{
    static const uint64_t kGiB = 1ULL << 30;
    static const uint64_t kMiB = 1ULL << 20;
    static const uint64_t kKiB = 1ULL << 10;

    if (bytes == 0) {
        snprintf(buf, cap, "0 B");
    } else if (bytes >= kGiB) {
        if ((bytes % kGiB) == 0) {
            snprintf(buf, cap, "%" PRIu64 " GiB (%" PRIu64 " bytes)", bytes / kGiB, bytes);
        } else {
            snprintf(buf, cap, "%.2f GiB (%" PRIu64 " bytes)",
                     (double)bytes / (double)kGiB, bytes);
        }
    } else if (bytes >= kMiB) {
        if ((bytes % kMiB) == 0) {
            snprintf(buf, cap, "%" PRIu64 " MiB (%" PRIu64 " bytes)", bytes / kMiB, bytes);
        } else {
            snprintf(buf, cap, "%.2f MiB (%" PRIu64 " bytes)",
                     (double)bytes / (double)kMiB, bytes);
        }
    } else if (bytes >= kKiB) {
        if ((bytes % kKiB) == 0) {
            snprintf(buf, cap, "%" PRIu64 " KiB (%" PRIu64 " bytes)", bytes / kKiB, bytes);
        } else {
            snprintf(buf, cap, "%.2f KiB (%" PRIu64 " bytes)",
                     (double)bytes / (double)kKiB, bytes);
        }
    } else {
        snprintf(buf, cap, "%" PRIu64 " bytes", bytes);
    }
}

static const char *
format_opt_bool(bool known, bool value)
{
    if (!known) {
        return "(unavailable)";
    }
    return value ? "yes" : "no";
}

static void
print_human_output(FILE *out, const MetalDeviceInfo *infos, size_t count)
{
    char sizeBuf[96];

    for (size_t i = 0; i < count; i++) {
        const MetalDeviceInfo *d = &infos[i];
        if (i > 0) {
            fputc('\n', out);
        }

        fprintf(out, "Metal Device %zu%s:\n", i, d->is_default ? " (default)" : "");
        fprintf(out, "  Name:                         %s\n",
                d->name ? d->name : "(unavailable)");
        fprintf(out, "  Architecture:                 %s\n",
                d->architecture ? d->architecture : "(unavailable)");

        if (d->has_registry_id) {
            fprintf(out, "  Registry ID:                  0x%" PRIx64 "\n", d->registry_id);
        } else {
            fprintf(out, "  Registry ID:                  (unavailable)\n");
        }

        fprintf(out, "  Unified Memory:               %s\n",
                format_opt_bool(d->has_unified_memory_known, d->has_unified_memory));
        fprintf(out, "  Headless:                     %s\n",
                format_opt_bool(d->is_headless_known, d->is_headless));
        fprintf(out, "  Low Power:                    %s\n",
                format_opt_bool(d->is_low_power_known, d->is_low_power));
        fprintf(out, "  Removable:                    %s\n",
                format_opt_bool(d->is_removable_known, d->is_removable));

        fputs("  Supported Families:           ", out);
        if (!d->supports_family_known) {
            fputs("(unavailable)\n", out);
        } else {
            bool any = false;
            for (int f = 0; f < kMetalFamilyCount; f++) {
                if (!d->supported_families[f]) {
                    continue;
                }
                if (any) {
                    fputs(", ", out);
                }
                fputs(kMetalFamilies[f].name, out);
                any = true;
            }
            if (!any) {
                fputs("(none)", out);
            }
            fputc('\n', out);
        }

        if (d->has_recommended_max_working_set_size) {
            format_bytes(d->recommended_max_working_set_size, sizeBuf, sizeof(sizeBuf));
            fprintf(out, "  Recommended Max Working Set:  %s\n", sizeBuf);
        } else {
            fprintf(out, "  Recommended Max Working Set:  (unavailable)\n");
        }

        if (d->has_max_buffer_length) {
            format_bytes(d->max_buffer_length, sizeBuf, sizeof(sizeBuf));
            fprintf(out, "  Max Buffer Length:            %s\n", sizeBuf);
        } else {
            fprintf(out, "  Max Buffer Length:            (unavailable)\n");
        }

        if (d->has_max_threadgroup_memory_length) {
            format_bytes(d->max_threadgroup_memory_length, sizeBuf, sizeof(sizeBuf));
            fprintf(out, "  Max Threadgroup Memory:       %s\n", sizeBuf);
        } else {
            fprintf(out, "  Max Threadgroup Memory:       (unavailable)\n");
        }

        if (d->has_max_threads_per_threadgroup) {
            fprintf(out,
                    "  Max Threads Per Threadgroup:  %" PRIu64 " x %" PRIu64 " x %" PRIu64 "\n",
                    d->max_threads_width, d->max_threads_height, d->max_threads_depth);
        } else {
            fprintf(out, "  Max Threads Per Threadgroup:  (unavailable)\n");
        }

        if (d->has_current_allocated_size) {
            format_bytes(d->current_allocated_size, sizeBuf, sizeof(sizeBuf));
            fprintf(out, "  Current Allocated Size:       %s\n", sizeBuf);
        } else {
            fprintf(out, "  Current Allocated Size:       (unavailable)\n");
        }
    }
}

int
main(int argc, char **argv)
{
    bool jsonMode = false;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--json") == 0) {
            jsonMode = true;
        } else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
            print_usage(stdout);
            return 0;
        } else {
            fprintf(stderr, "metal-info: unrecognized option '%s'\n", argv[i]);
            print_usage(stderr);
            return 2;
        }
    }

    int exitCode = 0;

    @autoreleasepool {
        id<MTLDevice> defaultDevice = MTLCreateSystemDefaultDevice();
        NSArray *allDevices = MTLCopyAllDevices();
        NSMutableArray *devices = [[NSMutableArray alloc] init];
        bool usedFallbackDefault = false;

        if (allDevices != nil && [allDevices count] > 0) {
            NSUInteger n = [allDevices count];
            for (NSUInteger i = 0; i < n; i++) {
                id dev = [allDevices objectAtIndex:i];
                if (dev != nil) {
                    [devices addObject:dev];
                }
            }
        }
        if ([devices count] == 0 && defaultDevice != nil) {
            [devices addObject:defaultDevice];
            usedFallbackDefault = true;
        }

        size_t count = (size_t)[devices count];
        if (count == 0) {
            if (jsonMode) {
                print_json_output(stdout, NULL, 0);
            } else {
                fprintf(stderr, "metal-info: no Metal device available\n");
            }
            exitCode = 1;
        } else {
            MetalDeviceInfo *infos = (MetalDeviceInfo *)calloc(count, sizeof(MetalDeviceInfo));
            if (infos == NULL) {
                fprintf(stderr, "metal-info: out of memory\n");
                exitCode = 1;
            } else {
                for (size_t i = 0; i < count; i++) {
                    id dev = [devices objectAtIndex:(NSUInteger)i];
                    collect_device_info(dev, defaultDevice, usedFallbackDefault, &infos[i]);
                }

                if (jsonMode) {
                    print_json_output(stdout, infos, count);
                } else {
                    print_human_output(stdout, infos, count);
                }

                for (size_t i = 0; i < count; i++) {
                    free_device_info(&infos[i]);
                }
                free(infos);
            }
        }

        [devices release];
        [allDevices release];
        [defaultDevice release];
    }

    return exitCode;
}
