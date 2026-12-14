CC := clang
OBJCFLAGS := -fobjc-arc -fobjc-runtime=gnustep-2.0 -Iruntime -ICriollo -Wall -Wextra
CFLAGS := -Iruntime -Wall -Wextra
GTK_CFLAGS := $(shell pkg-config --cflags gtk+-3.0)
GTK_LIBS := $(shell pkg-config --libs gtk+-3.0)

BUILD_DIR := build
TARGET := $(BUILD_DIR)/hello-alert
TEST_TARGET := $(BUILD_DIR)/criollo-tests

CORE_OBJS := \
	$(BUILD_DIR)/objc_runtime.o \
	$(BUILD_DIR)/objc_msgSend_aarch64.o \
	$(BUILD_DIR)/Foundation.o \
	$(BUILD_DIR)/AppKit.o

APP_OBJS := $(CORE_OBJS) $(BUILD_DIR)/main.o

TEST_OBJS := \
	$(CORE_OBJS) \
	$(BUILD_DIR)/test_runtime.o \
	$(BUILD_DIR)/test_arc.o \
	$(BUILD_DIR)/test_foundation.o \
	$(BUILD_DIR)/test_appkit.o \
	$(BUILD_DIR)/test_main.o

.PHONY: all clean run test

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
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/main.o: examples/hello-alert/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/test_appkit.o: tests/test_appkit.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_%.o: tests/test_%.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -Itests -c $< -o $@

$(TARGET): $(APP_OBJS)
	$(CC) $(APP_OBJS) $(GTK_LIBS) -o $@

$(TEST_TARGET): $(TEST_OBJS)
	$(CC) $(TEST_OBJS) $(GTK_LIBS) -o $@

run: $(TARGET)
	./$(TARGET)

test: $(TEST_TARGET) $(TARGET)
	@if [ -n "$$DISPLAY" ]; then \
		./$(TEST_TARGET); \
	else \
		xvfb-run -a ./$(TEST_TARGET); \
	fi

clean:
	rm -rf $(BUILD_DIR)
