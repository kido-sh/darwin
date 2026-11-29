/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Minato v0 Native Metal Multi-Window Desktop Compositor daemon.
 */
#import <Foundation/Foundation.h>
#import "MinatoRenderer.h"
#import "MinatoState.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static volatile sig_atomic_t gMinatoStop = 0;
static volatile sig_atomic_t gMinatoDumpNow = 0;

static void minato_on_signal(int sig)
{
    (void)sig;
    gMinatoStop = 1;
}

static void minato_on_usr1(int sig)
{
    (void)sig;
    gMinatoDumpNow = 1;
}

static void print_usage(void)
{
    fprintf(stderr,
            "usage: minato [--socket PATH] [--size WxH] [--scale120 N] "
            "[--vsync 0|1] [--frames N] [--headless] [--dump-png PATH] "
            "[--telemetry-interval N] [--ready-file PATH]\n");
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        const char *envSock = getenv(YZ_ENV_DISPLAY);
        NSString *sockPath = (envSock && envSock[0])
                                 ? [NSString stringWithUTF8String:envSock]
                                 : @"/tmp/yozora-0.sock";
        uint32_t logW = 1280u;
        uint32_t logH = 720u;
        uint32_t scale120 = YZ_SCALE_1X;
        BOOL vsync = YES;
        BOOL headless = NO;
        uint64_t maxFrames = 0ULL;
        uint64_t telemInterval = 60ULL;
        NSString *dumpPng = nil;
        NSString *readyFile = nil;

        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--socket") == 0 && i + 1 < argc) {
                sockPath = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--size") == 0 && i + 1 < argc) {
                int w = 0, h = 0;
                if (sscanf(argv[++i], "%dx%d", &w, &h) != 2 ||
                    w < 160 || h < 120 || w > 16384 || h > 16384) {
                    print_usage();
                    return 2;
                }
                logW = (uint32_t)w;
                logH = (uint32_t)h;
            } else if (strcmp(argv[i], "--scale120") == 0 && i + 1 < argc) {
                int s = atoi(argv[++i]);
                if (s < 60 || s > 960) {
                    print_usage();
                    return 2;
                }
                scale120 = (uint32_t)s;
            } else if (strcmp(argv[i], "--vsync") == 0 && i + 1 < argc) {
                vsync = atoi(argv[++i]) != 0;
            } else if (strcmp(argv[i], "--frames") == 0 && i + 1 < argc) {
                long long n = atoll(argv[++i]);
                maxFrames = n > 0 ? (uint64_t)n : 0ULL;
            } else if (strcmp(argv[i], "--headless") == 0) {
                headless = YES;
            } else if (strcmp(argv[i], "--dump-png") == 0 && i + 1 < argc) {
                dumpPng = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--telemetry-interval") == 0 && i + 1 < argc) {
                long long n = atoll(argv[++i]);
                telemInterval = n > 0 ? (uint64_t)n : 60ULL;
            } else if (strcmp(argv[i], "--ready-file") == 0 && i + 1 < argc) {
                readyFile = [NSString stringWithUTF8String:argv[++i]];
            } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
                print_usage();
                return 0;
            }
        }

        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sigemptyset(&sa.sa_mask);
        sa.sa_handler = minato_on_signal;
        sigaction(SIGINT, &sa, NULL);
        sigaction(SIGTERM, &sa, NULL);
        sa.sa_handler = minato_on_usr1;
        sigaction(SIGUSR1, &sa, NULL);
        sa.sa_handler = SIG_IGN;
        sigaction(SIGPIPE, &sa, NULL);

        MinatoCompositor *comp = [[MinatoCompositor alloc] initWithSocketPath:sockPath
                                                                 logicalWidth:logW
                                                                logicalHeight:logH
                                                                     scale120:scale120];
        if (comp.physWidth > 16384u || comp.physHeight > 16384u) {
            fprintf(stderr, "minato: physical size %ux%u exceeds 16384 limit\n",
                    comp.physWidth, comp.physHeight);
#if !__has_feature(objc_arc)
            [comp release];
#endif
            return 2;
        }
        NSError *err = nil;
        if (![comp start:&err]) {
            fprintf(stderr, "minato: failed to start Yozora server at %s: %s\n",
                    sockPath.UTF8String, err ? err.localizedDescription.UTF8String : "error");
            return 1;
        }

        MinatoRenderer *renderer = [[MinatoRenderer alloc] initWithWidth:comp.physWidth
                                                                  height:comp.physHeight
                                                                   vsync:vsync
                                                                headless:headless
                                                                   error:&err];
        if (!renderer) {
            fprintf(stderr, "minato: failed to init Metal renderer: %s\n",
                    err ? err.localizedDescription.UTF8String : "error");
            comp.onWindowDestroyed = nil;
        [comp stop];
            return 1;
        }

        __unsafe_unretained MinatoRenderer *weakRenderer = renderer;
        comp.onWindowDestroyed = ^(MinatoWindow *win) {
            [weakRenderer invalidateSurfaceForWindow:win];
        };

        printf("minato: ready socket=%s dev=%s mode=%s logical=%ux%u phys=%ux%u scale_120=%u vsync=%d\n",
               sockPath.UTF8String,
               renderer.device.name.UTF8String,
               renderer.headlessMode ? "headless" : "display",
               comp.logicalWidth, comp.logicalHeight,
               comp.physWidth, comp.physHeight,
               comp.scale120, (int)vsync);
        fflush(stdout);

        if (readyFile.length > 0) {
            const char *rpath = readyFile.fileSystemRepresentation;
            struct stat rst;
            if (!(lstat(rpath, &rst) == 0 && S_ISLNK(rst.st_mode))) {
                int rfd = open(rpath, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
                if (rfd >= 0) {
                    NSString *line = [NSString stringWithFormat:@"%@\n", sockPath];
                    const char *bytes = line.UTF8String;
                    size_t len = bytes ? strlen(bytes) : 0u;
                    size_t done = 0u;
                    while (done < len) {
                        ssize_t nw = write(rfd, bytes + done, len - done);
                        if (nw < 0) {
                            if (errno == EINTR) continue;
                            break;
                        }
                        if (nw == 0) break;
                        done += (size_t)nw;
                    }
                    close(rfd);
                }
            }
        }

        double tStart = CACurrentMediaTime();
        double tPrev = tStart;
        uint64_t rendered = 0ULL;

        while (!gMinatoStop) {
            if (maxFrames > 0ULL && rendered >= maxFrames)
                break;

            /* Drain pending Yozora frames + Mio MCP queries + raw input ring. */
            [comp pollYozoraTimeoutMs:0];
            [renderer pollInputIntoCompositor:comp];

            uint64_t presentNs = 0ULL;
            if ([renderer renderFrameWithCompositor:comp outPresentNsOut:&presentNs]) {
                rendered++;
                [comp notifyFramePresentedTimeNs:presentNs];
                [comp clearNeedsComposite];

                if (gMinatoDumpNow) {
                    gMinatoDumpNow = 0;
                    if (dumpPng.length > 0 && renderer.headlessMode) {
                        BOOL nonBlank = NO;
                        double avgRGB[3] = {0};
                        if ([renderer dumpHeadlessPNGToPath:dumpPng verifyNonBlank:&nonBlank outAvgRGB:avgRGB]) {
                            printf("minato: snapshot png=%s non_blank=%d avg_rgb=(%.1f,%.1f,%.1f)\n",
                                   dumpPng.UTF8String, (int)nonBlank, avgRGB[0], avgRGB[1], avgRGB[2]);
                            fflush(stdout);
                        }
                    }
                }

                double tNow = CACurrentMediaTime();
                double frameMs = (tNow - tPrev) * 1000.0;
                tPrev = tNow;
                [comp recordFrameDurationMs:frameMs];

                if (telemInterval > 0ULL && (rendered % telemInterval) == 0ULL) {
                    minato_telemetry_t tm = comp.telemetry;
                    printf("minato: frame=%llu fps=%.1f p50=%.2fms p99=%.2fms wins=%lu rev=%llu in_tier=%u in_ev=%llu\n",
                           (unsigned long long)rendered, tm.fps, tm.p50_frame_ms, tm.p99_frame_ms,
                           (unsigned long)[comp windowsOrdered].count,
                           (unsigned long long)comp.unifiedDoc.rev,
                           tm.input_tier,
                           (unsigned long long)tm.input_events);
                    fflush(stdout);
                }
            } else {
                /* Wait briefly if display surface is hidden/unavailable. */
                [comp pollYozoraTimeoutMs:8];
            }

            if (renderer.headlessMode && vsync)
                [comp pollYozoraTimeoutMs:16];
        }

        [renderer waitIdle];

        if (dumpPng.length > 0 && renderer.headlessMode) {
            BOOL nonBlank = NO;
            double avgRGB[3] = {0};
            if ([renderer dumpHeadlessPNGToPath:dumpPng verifyNonBlank:&nonBlank outAvgRGB:avgRGB]) {
                printf("minato: dumped png=%s non_blank=%d avg_rgb=(%.1f,%.1f,%.1f)\n",
                       dumpPng.UTF8String, (int)nonBlank, avgRGB[0], avgRGB[1], avgRGB[2]);
                fflush(stdout);
            }
        }

        double totalSec = CACurrentMediaTime() - tStart;
        double overallFps = totalSec > 0.0 ? ((double)rendered / totalSec) : 0.0;
        minato_telemetry_t tm = comp.telemetry;
        printf("minato: stopped frames=%llu elapsed=%.3fs avg_fps=%.1f p50=%.2fms p99=%.2fms\n",
               (unsigned long long)rendered, totalSec, overallFps, tm.p50_frame_ms, tm.p99_frame_ms);
        fflush(stdout);

        comp.onWindowDestroyed = nil;
        [comp stop];
#if !__has_feature(objc_arc)
        [renderer release];
        [comp release];
#endif
    }
    return 0;
}
