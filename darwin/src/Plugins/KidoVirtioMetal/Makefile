# Copyright (c) 2026 The kido authors
# SPDX-License-Identifier: MIT

CLANG ?= clang
BUILD_DIR ?= $(CURDIR)/build
METAL_INC := $(CURDIR)/../../Frameworks/Metal

PLUGIN_SRCS := \
	KidoVirtioMTLTransport.m \
	KidoVirtioMTLCompletion.m \
	KidoVirtioMTLGLDrawable.m \
	KidoVirtioMTLGLIR.m \
	KidoVirtioMTLLibrary.m \
	KidoVirtioMTLPipeline.m \
	KidoVirtioMTLResources.m \
	KidoVirtioMTLOverflow.m \
	KidoVirtioMTLHeap.m \
	KidoVirtioMTLTexture.m \
	KidoVirtioMTLSurface.m \
	KidoVirtioMTLCommand.m \
	KidoVirtioMTLComputeBlit.m \
	KidoVirtioMTLRender.m \
	KidoVirtioMTLDevice.m

TEST_SRCS := \
	tests/KidoVirtioMetalTestCommon.m \
	tests/KidoVirtioMetalCoreTests.m \
	tests/KidoVirtioMetalCoherenceTests.m \
	tests/KidoVirtioMetalTransferTests.m \
	tests/KidoVirtioMetalCompletionTests.m \
	tests/KidoVirtioMetalGLIRTests.m \
	tests/KidoVirtioMetalHeapAliasingTests.m \
	tests/KidoVirtioMetalPluginTest.m

COMMON_FLAGS := -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
	-DKIDO_VIRTIO_MTL_HOST_TEST=1 -I$(CURDIR) -I$(METAL_INC)
FRAMEWORKS := -framework Foundation -framework IOKit -framework IOSurface

TEST_MRC := $(BUILD_DIR)/KidoVirtioMetalPluginTest_mrc
TEST_ARC := $(BUILD_DIR)/KidoVirtioMetalPluginTest_arc

.PHONY: test test-mrc test-arc clean

test: test-mrc test-arc

$(BUILD_DIR):
	mkdir -p "$(BUILD_DIR)"

$(TEST_MRC): $(PLUGIN_SRCS) $(TEST_SRCS) | $(BUILD_DIR)
	$(CLANG) $(COMMON_FLAGS) -fno-objc-arc $(PLUGIN_SRCS) $(TEST_SRCS) $(FRAMEWORKS) -o "$@"

$(TEST_ARC): $(PLUGIN_SRCS) $(TEST_SRCS) | $(BUILD_DIR)
	$(CLANG) $(COMMON_FLAGS) -fobjc-arc $(PLUGIN_SRCS) $(TEST_SRCS) $(FRAMEWORKS) -o "$@"

test-mrc: $(TEST_MRC)
	"$(TEST_MRC)"

test-arc: $(TEST_ARC)
	"$(TEST_ARC)"

clean:
	rm -rf "$(BUILD_DIR)"
