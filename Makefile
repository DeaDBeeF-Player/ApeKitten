CC := clang
OBJCFLAGS := -fobjc-arc -fobjc-runtime=gnustep-2.0 -Iruntime -ICriollo -Wall -Wextra
CFLAGS := -Iruntime -Wall -Wextra

BUILD_DIR := build
TARGET := $(BUILD_DIR)/hello-alert

OBJS := \
	$(BUILD_DIR)/objc_runtime.o \
	$(BUILD_DIR)/objc_msgSend_aarch64.o \
	$(BUILD_DIR)/Foundation.o \
	$(BUILD_DIR)/AppKit.o \
	$(BUILD_DIR)/main.o

.PHONY: all clean run

all: $(TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/objc_runtime.o: runtime/objc_runtime.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/objc_msgSend_aarch64.o: runtime/objc_msgSend_aarch64.S | $(BUILD_DIR)
	$(CC) -c $< -o $@

$(BUILD_DIR)/Foundation.o: Criollo/Foundation/Foundation.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/AppKit.o: Criollo/AppKit/AppKit.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/main.o: examples/hello-alert/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(OBJS) -o $@

run: $(TARGET)
	./$(TARGET)

clean:
	rm -rf $(BUILD_DIR)
