# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: Apache-2.0

SDK := $(shell xcrun --show-sdk-path)
KEXT_HDRS := $(SDK)/System/Library/Frameworks/Kernel.framework/Headers
BUILD_DIR ?= $(CURDIR)/build
KEXT_BUNDLE := $(BUILD_DIR)/KidoVirtioDrivers.kext
KEXT_BIN := $(KEXT_BUNDLE)/Contents/MacOS/KidoVirtioDrivers
KC_TOOLS_DIR := $(CURDIR)/../../../../../../kc-tools
KC_BUILDER ?= $(KC_TOOLS_DIR)/build/kc-builder
BOOT_KC ?=
OUT_AUXKC ?= $(BUILD_DIR)/KidoVirtioDrivers.auxkc

CXX := xcrun clang++
LD := xcrun ld
HOST_CXX ?= clang++
TEST_BIN ?= $(BUILD_DIR)/KidoVirtioDriversTest

CXXFLAGS := -arch arm64e -std=c++20 -O2 -Wall -Wextra -Werror -Wno-deprecated-declarations \
            -mkernel -fapple-kext -fno-c++-static-destructors \
            -fptrauth-function-pointer-type-discrimination \
            -fno-exceptions -fno-rtti -fno-common \
            -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT \
            -I$(CURDIR) -I$(CURDIR)/.. \
            -isystem $(KEXT_HDRS)

HOST_CXXFLAGS := -std=c++20 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
                 -DKIDO_VMA2_HOST_TEST=1 -I$(CURDIR) -I$(CURDIR)/..

SRCS := \
	virtio_pci.cpp \
	gl_surface.cpp \
	iosurface_pageoff.cpp \
	virtiometal_accel.cpp \
	mfb_timing.cpp \
	mfb_swap.cpp \
	mfb_userclient.cpp \
	virtiometal_nvram.cpp \
	virtio_input_hid.cpp \
	KidoVirtioKmod.cpp

OBJS := $(addprefix $(BUILD_DIR)/,$(SRCS:.cpp=.o))

.PHONY: all kext auxkc test clean

all: kext

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/%.o: %.cpp | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(KEXT_BIN): $(OBJS) Info.plist
	mkdir -p $(KEXT_BUNDLE)/Contents/MacOS
	$(LD) -arch arm64e -kext -undefined dynamic_lookup -o $@ $(OBJS)
	cp Info.plist $(KEXT_BUNDLE)/Contents/Info.plist

kext: $(KEXT_BIN)

auxkc: kext
	@test -n "$(BOOT_KC)" || { echo "error: set BOOT_KC=/path/to/kernelcache.raw" >&2; exit 1; }
	@if [ ! -x "$(KC_BUILDER)" ] && [ "$(KC_BUILDER)" = "$(KC_TOOLS_DIR)/build/kc-builder" ]; then \
	  cmake -S "$(KC_TOOLS_DIR)" -B "$(KC_TOOLS_DIR)/build" -DCMAKE_BUILD_TYPE=Release && \
	  cmake --build "$(KC_TOOLS_DIR)/build" --target kc-builder; \
	fi
	$(KC_BUILDER) -boot-kc $(BOOT_KC) -aux-kext $(KEXT_BUNDLE) -aux-o $(OUT_AUXKC)

test: | $(BUILD_DIR)
	$(HOST_CXX) $(HOST_CXXFLAGS) tests/KidoVirtioDriversTest.cpp -o $(TEST_BIN)
	$(TEST_BIN)

clean:
	rm -rf $(BUILD_DIR)
