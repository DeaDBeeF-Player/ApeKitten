CC := clang
OBJCFLAGS := -fobjc-arc -fblocks -fobjc-runtime=gnustep-2.0 -Iruntime -ICriollo -I/usr/local/include -Wall -Wextra
CFLAGS := -Iruntime -I/usr/local/include -Wall -Wextra
GTK_CFLAGS := $(shell pkg-config --cflags gtk4)
GTK_LIBS := $(shell pkg-config --libs gtk4) -L/usr/local/lib -Wl,-rpath,/usr/local/lib -ldispatch -lBlocksRuntime -lcurl -lpthread -lm

BUILD_DIR := build
TARGET := $(BUILD_DIR)/hello-alert
SINE_TARGET := $(BUILD_DIR)/sine-wave
IMAGE_TARGET := $(BUILD_DIR)/image-loader
KITCHEN_TARGET := $(BUILD_DIR)/kitchen-sink
TEST_TARGET := $(BUILD_DIR)/criollo-tests

CORE_OBJS := \
	$(BUILD_DIR)/objc_runtime.o \
	$(BUILD_DIR)/objc_msgSend_aarch64.o \
	$(BUILD_DIR)/dispatch_glib_bridge.o \
	$(BUILD_DIR)/Foundation.o \
	$(BUILD_DIR)/NSCollections.o \
	$(BUILD_DIR)/NSServices.o \
	$(BUILD_DIR)/NSKeyedArchiver.o \
	$(BUILD_DIR)/NSFoundationNet.o \
	$(BUILD_DIR)/NSExtra.o \
	$(BUILD_DIR)/NSKeyValueObserving.o \
	$(BUILD_DIR)/CoreGraphics.o \
	$(BUILD_DIR)/Metal.o \
	$(BUILD_DIR)/QuartzCore.o \
	$(BUILD_DIR)/MediaPlayer.o \
	$(BUILD_DIR)/CoreImage.o \
	$(BUILD_DIR)/UniformTypeIdentifiers.o \
	$(BUILD_DIR)/NSGraphics.o \
	$(BUILD_DIR)/NSView.o \
	$(BUILD_DIR)/NSWidgets.o \
	$(BUILD_DIR)/NSAppKitCore.o \
	$(BUILD_DIR)/NSAppKitExtra.o \
	$(BUILD_DIR)/NSAppKitCompat.o \
	$(BUILD_DIR)/AppKit.o

APP_OBJS := $(CORE_OBJS) $(BUILD_DIR)/main.o
SINE_OBJS := $(CORE_OBJS) $(BUILD_DIR)/sine_main.o
IMAGE_OBJS := $(CORE_OBJS) $(BUILD_DIR)/image_main.o
KITCHEN_OBJS := $(CORE_OBJS) $(BUILD_DIR)/kitchen_main.o

TEST_OBJS := \
	$(CORE_OBJS) \
	$(BUILD_DIR)/test_runtime.o \
	$(BUILD_DIR)/test_arc.o \
	$(BUILD_DIR)/test_dispatch.o \
	$(BUILD_DIR)/test_foundation.o \
	$(BUILD_DIR)/test_appkit.o \
	$(BUILD_DIR)/test_metal.o \
	$(BUILD_DIR)/test_main.o

.PHONY: all clean run test

all: $(TARGET) $(SINE_TARGET) $(IMAGE_TARGET) $(KITCHEN_TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/objc_runtime.o: runtime/objc_runtime.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/objc_msgSend_aarch64.o: runtime/objc_msgSend_aarch64.S | $(BUILD_DIR)
	$(CC) -c $< -o $@

$(BUILD_DIR)/dispatch_glib_bridge.o: runtime/dispatch_glib_bridge.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/Foundation.o: Criollo/Foundation/Foundation.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSCollections.o: Criollo/Foundation/NSCollections.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSServices.o: Criollo/Foundation/NSServices.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSKeyedArchiver.o: Criollo/Foundation/NSKeyedArchiver.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSFoundationNet.o: Criollo/Foundation/NSFoundationNet.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSExtra.o: Criollo/Foundation/NSExtra.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSKeyValueObserving.o: Criollo/Foundation/NSKeyValueObserving.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/CoreGraphics.o: Criollo/CoreGraphics/CoreGraphics.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/Metal.o: Criollo/Metal/Metal.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/QuartzCore.o: Criollo/QuartzCore/QuartzCore.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/MediaPlayer.o: Criollo/MediaPlayer/MediaPlayer.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/CoreImage.o: Criollo/CoreImage/CoreImage.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/UniformTypeIdentifiers.o: Criollo/UniformTypeIdentifiers/UniformTypeIdentifiers.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSGraphics.o: Criollo/AppKit/NSGraphics.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSView.o: Criollo/AppKit/NSView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSWidgets.o: Criollo/AppKit/NSWidgets.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSAppKitCore.o: Criollo/AppKit/NSAppKitCore.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSAppKitExtra.o: Criollo/AppKit/NSAppKitExtra.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSAppKitCompat.o: Criollo/AppKit/NSAppKitCompat.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/AppKit.o: Criollo/AppKit/AppKit.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/main.o: examples/hello-alert/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/sine_main.o: examples/sine-wave/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/image_main.o: examples/image-loader/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/kitchen_main.o: examples/kitchen-sink/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/test_dispatch.o: tests/test_dispatch.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_appkit.o: tests/test_appkit.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_metal.o: tests/test_metal.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_%.o: tests/test_%.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -Itests -c $< -o $@

$(TARGET): $(APP_OBJS)
	$(CC) $(APP_OBJS) $(GTK_LIBS) -o $@

$(SINE_TARGET): $(SINE_OBJS)
	$(CC) $(SINE_OBJS) $(GTK_LIBS) -o $@

$(IMAGE_TARGET): $(IMAGE_OBJS)
	$(CC) $(IMAGE_OBJS) $(GTK_LIBS) -o $@

$(KITCHEN_TARGET): $(KITCHEN_OBJS)
	$(CC) $(KITCHEN_OBJS) $(GTK_LIBS) -o $@

$(TEST_TARGET): $(TEST_OBJS)
	$(CC) $(TEST_OBJS) $(GTK_LIBS) -o $@

run: $(TARGET)
	./$(TARGET)

test: $(TEST_TARGET) $(TARGET) $(SINE_TARGET) $(IMAGE_TARGET) $(KITCHEN_TARGET)
	@if [ -n "$$DISPLAY" ]; then \
		./$(TEST_TARGET); \
	else \
		xvfb-run -a ./$(TEST_TARGET); \
	fi

clean:
	rm -rf $(BUILD_DIR)
