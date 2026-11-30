/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 */

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int
main(void)
{
    char buf[8] = { 0 };
    int fd, dup_fd, p[2], seen = 0;
    struct dirent *e;
    DIR *d;

    fd = open("/etc/hosts", O_RDONLY);
    if (fd < 0 || dup2(fd, 17) != 17 || lseek(17, 2, SEEK_SET) != 2) {
        printf("FAIL setup: %s\n", strerror(errno));
        return 1;
    }
    d = opendir("/dev/fd");
    if (d == NULL) {
        printf("FAIL opendir /dev/fd: %s\n", strerror(errno));
        return 1;
    }
    while ((e = readdir(d)) != NULL) {
        if (strcmp(e->d_name, "17") == 0)
            seen = 1;
    }
    closedir(d);
    if (!seen) {
        printf("FAIL /dev/fd does not list fd 17\n");
        return 1;
    }
    dup_fd = open("/dev/fd/17", O_RDONLY);
    if (dup_fd < 0) {
        printf("FAIL open /dev/fd/17: %s\n", strerror(errno));
        return 1;
    }
    if (lseek(dup_fd, 0, SEEK_CUR) != 2) {
        printf("FAIL /dev/fd/17 does not share fd 17's offset\n");
        return 1;
    }
    if (pipe(p) != 0 || write(p[1], "kido", 4) != 4 || dup2(p[0], 0) != 0) {
        printf("FAIL pipe: %s\n", strerror(errno));
        return 1;
    }
    fd = open("/dev/stdin", O_RDONLY);
    if (fd < 0 || read(fd, buf, 4) != 4 || strcmp(buf, "kido") != 0) {
        printf("FAIL read /dev/stdin: %s\n", fd < 0 ? strerror(errno) : buf);
        return 1;
    }
    printf("fdesc: /dev/fd lists and reopens fds, /dev/stdin reads\n");
    return 0;
}
