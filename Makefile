CC := clang

# Without a DRM render node (a container, Xvfb) Mesa renders in software anyway, but first probes DRI3 and prints
# "MESA-EGL: warning: DRI3 error: Could not get DRI3 device". Asking for software rendering skips the probe.
ifeq ($(wildcard /dev/dri/renderD*),)
export LIBGL_ALWAYS_SOFTWARE ?= 1
endif

# Where libdispatch and the other non-distro libraries are installed
PREFIX ?= /usr/local

# GTK backend: 3 (default) or 4. Every output goes to build/gtk$(GTK), so both backends can coexist.
GTK ?= 3
ifeq ($(GTK),3)
GTK_PC := gtk+-3.0
else ifeq ($(GTK),4)
GTK_PC := gtk4
else
$(error GTK must be 3 or 4, not '$(GTK)')
endif

# Objective-C runtime: gnustep (default: runtime/, clang -fobjc-runtime=gnustep-2.0) or apple (runtime-apple/, Apple's
# non-fragile ABI, clang -fobjc-runtime=macosx), see runtime-apple/README.md. The apple build writes to
# build/apple-gtk$(GTK).
RUNTIME ?= gnustep
ifeq ($(RUNTIME),gnustep)
RT_DIR := runtime
RT_OBJCFLAGS := -fobjc-runtime=gnustep-2.0
RT_ASFLAGS :=
else ifeq ($(RUNTIME),apple)
RT_DIR := runtime-apple
# (a runtime version of 10.7 or newer: __weak and ARC are not available without one)
RT_OBJCFLAGS := -fobjc-runtime=macosx-10.12 -fno-constant-cfstrings -DCR_RUNTIME_APPLE=1
RT_ASFLAGS := -DOBJC_SUPER2
else
$(error RUNTIME must be gnustep or apple, not '$(RUNTIME)')
endif

# Flags without the backend define, so that the syntax3 target can add its own
OBJCFLAGS_BASE := -fobjc-arc -fblocks $(RT_OBJCFLAGS) -I$(RT_DIR) -IApeKitten -I$(PREFIX)/include -Wall -Wextra
# Header dependencies: every compile writes build/gtk$(GTK)/<name>.d next to the object, included at the end
DEPFLAGS := -MMD -MP
# The optimization, the same default as in Makefile.windows: programs are built with it, so the tests are run with it (a
# fault which only optimized code shows stays hidden otherwise), and they take less time. OPT=-O0 for a debugger.
# Everything is built again when it changes ($(BUILD_DIR)/options); BUILD_DIR=... keeps two builds apart.
OPT ?= -O2
OBJCFLAGS := $(OBJCFLAGS_BASE) $(OPT) -DCR_GTK=$(GTK) $(DEPFLAGS)
CFLAGS := -I$(RT_DIR) -I$(PREFIX)/include -Wall -Wextra $(OPT) -DCR_GTK=$(GTK) $(DEPFLAGS)
GTK_CFLAGS := $(shell pkg-config --cflags $(GTK_PC))
GTK_LIBS := $(shell pkg-config --libs $(GTK_PC)) -L$(PREFIX)/lib -Wl,-rpath,$(PREFIX)/lib -ldispatch -lBlocksRuntime -lcurl -lpthread -lm -lz


# The objc_msgSend trampoline is written in assembly, one file for each supported target architecture
ARCH := $(shell $(CC) -dumpmachine | cut -d- -f1)
override ARCH := $(patsubst arm64,aarch64,$(patsubst amd64,x86_64,$(ARCH)))
ifeq ($(filter aarch64 x86_64,$(ARCH)),)
$(error Unsupported target architecture '$(ARCH)': ApeKitten needs aarch64 or x86_64)
endif
MSGSEND := objc_msgSend_$(ARCH)

ifeq ($(RUNTIME),apple)
BUILD_DIR := build/apple-gtk$(GTK)
else
BUILD_DIR := build/gtk$(GTK)
endif
TARGET := $(BUILD_DIR)/hello-alert
SINE_TARGET := $(BUILD_DIR)/sine-wave
IMAGE_TARGET := $(BUILD_DIR)/image-loader
KITCHEN_TARGET := $(BUILD_DIR)/kitchen-sink
MODERN_MENU_TARGET := $(BUILD_DIR)/modern-menu
TEST_TARGET := $(BUILD_DIR)/apekitten-tests

# The files of the selected backend: every .m in ApeKitten/AppKit/gtk$(GTK) (see gtk/_cr_backend.h)
BACKEND_SRCS := $(wildcard ApeKitten/AppKit/gtk$(GTK)/*.m)
BACKEND_OBJS := $(patsubst ApeKitten/AppKit/gtk$(GTK)/%.m,$(BUILD_DIR)/%.o,$(BACKEND_SRCS))

ifeq ($(RUNTIME),apple)
# The Apple runtime: the registration of the image and the ARC support are files of their own
RUNTIME_OBJS := \
	$(BUILD_DIR)/objc_runtime.o \
	$(BUILD_DIR)/objc_arc.o \
	$(BUILD_DIR)/objc_image_init.o \
	$(BUILD_DIR)/$(MSGSEND).o \
	$(BUILD_DIR)/dispatch_glib_bridge.o \
	$(BUILD_DIR)/swift_interop.o \
	$(BUILD_DIR)/swift_object.o
else
RUNTIME_OBJS := \
	$(BUILD_DIR)/objc_runtime.o \
	$(BUILD_DIR)/$(MSGSEND).o \
	$(BUILD_DIR)/dispatch_glib_bridge.o \
	$(BUILD_DIR)/swift_interop.o
endif

# The translations of ApeKitten's own texts (po/), compiled in with tinytext (a submodule). Without the submodule, or
# without msgfmt (gettext) and python3, the texts are English.
TINYTEXT := external/tinytext
ifneq ($(wildcard $(TINYTEXT)/src/tinytext.h),)
LOCALIZATION_FLAGS := -DCR_LOCALIZATION=1 -I$(TINYTEXT)/src
LOCALIZATION_OBJS := $(patsubst $(TINYTEXT)/src/%.c,$(BUILD_DIR)/tinytext_%.o,$(wildcard $(TINYTEXT)/src/*.c)) \
	$(BUILD_DIR)/translations.o
else
$(warning external/tinytext is missing (git submodule update --init): building without translations)
endif

CORE_OBJS := \
	$(RUNTIME_OBJS) \
	$(LOCALIZATION_OBJS) \
	$(BUILD_DIR)/_CRLocalization.o \
	$(BUILD_DIR)/Foundation.o \
	$(BUILD_DIR)/NSCollections.o \
	$(BUILD_DIR)/NSServices.o \
	$(BUILD_DIR)/NSKeyedArchiver.o \
	$(BUILD_DIR)/NSFoundationNet.o \
	$(BUILD_DIR)/NSExtra.o \
	$(BUILD_DIR)/NSFoundationMore.o \
	$(BUILD_DIR)/NSCharacterSet.o \
	$(BUILD_DIR)/NSKeyValueObserving.o \
	$(BUILD_DIR)/_CRPlatformPosix.o \
	$(BUILD_DIR)/_CRUtf.o \
	$(BUILD_DIR)/_CRUtfText.o \
	$(BUILD_DIR)/_CRUtfData.o \
	$(BUILD_DIR)/CRCoreGraphics.o \
	$(BUILD_DIR)/Metal.o \
	$(BUILD_DIR)/QuartzCore.o \
	$(BUILD_DIR)/CAAnimation.o \
	$(BUILD_DIR)/MediaPlayer.o \
	$(BUILD_DIR)/CoreImage.o \
	$(BUILD_DIR)/UniformTypeIdentifiers.o \
	$(BUILD_DIR)/NSGraphicsContext.o \
	$(BUILD_DIR)/NSColor.o \
	$(BUILD_DIR)/NSBezierPath.o \
	$(BUILD_DIR)/NSGradient.o \
	$(BUILD_DIR)/NSAffineTransform.o \
	$(BUILD_DIR)/NSFont.o \
	$(BUILD_DIR)/NSStringDrawing.o \
	$(BUILD_DIR)/_CRTextLayout.o \
	$(BUILD_DIR)/_CRLayerPaint.o \
	$(BUILD_DIR)/CRTheme.o \
	$(BUILD_DIR)/CRText.o \
	$(BUILD_DIR)/NSView.o \
	$(BUILD_DIR)/CRView.o \
	$(BUILD_DIR)/NSWindow.o \
	$(BUILD_DIR)/NSApplication.o \
	$(BUILD_DIR)/NSAlert.o \
	$(BUILD_DIR)/NSScreen.o \
	$(BUILD_DIR)/NSCursor.o \
	$(BUILD_DIR)/NSViewController.o \
	$(BUILD_DIR)/NSWindowController.o \
	$(BUILD_DIR)/CRWindow.o \
	$(BUILD_DIR)/CRApp.o \
	$(BUILD_DIR)/CRAlert.o \
	$(BUILD_DIR)/CRAbout.o \
	$(BUILD_DIR)/_CRAboutCredits.o \
	$(BUILD_DIR)/CRControl.o \
	$(BUILD_DIR)/CRTextField.o \
	$(BUILD_DIR)/CRImage.o \
	$(BUILD_DIR)/NSControl.o \
	$(BUILD_DIR)/NSCell.o \
	$(BUILD_DIR)/NSButton.o \
	$(BUILD_DIR)/NSSlider.o \
	$(BUILD_DIR)/NSTextField.o \
	$(BUILD_DIR)/NSProgressIndicator.o \
	$(BUILD_DIR)/NSImageView.o \
	$(BUILD_DIR)/NSBox.o \
	$(BUILD_DIR)/NSPopUpButton.o \
	$(BUILD_DIR)/NSMenu.o \
	$(BUILD_DIR)/_CRModernMenu.o \
	$(BUILD_DIR)/NSToolbar.o \
	$(BUILD_DIR)/CRMenu.o \
	$(BUILD_DIR)/CRToolbar.o \
	$(BUILD_DIR)/CRDebug.o \
	$(BUILD_DIR)/NSScrollView.o \
	$(BUILD_DIR)/NSSplitView.o \
	$(BUILD_DIR)/NSSplitViewController.o \
	$(BUILD_DIR)/NSTabView.o \
	$(BUILD_DIR)/NSSegmentedControl.o \
	$(BUILD_DIR)/NSColorWell.o \
	$(BUILD_DIR)/NSGridView.o \
	$(BUILD_DIR)/NSText.o \
	$(BUILD_DIR)/NSTextView.o \
	$(BUILD_DIR)/NSPopover.o \
	$(BUILD_DIR)/_CRPopupWindow.o \
	$(BUILD_DIR)/NSViewExtras.o \
	$(BUILD_DIR)/NSAnimationContext.o \
	$(BUILD_DIR)/CRAnimation.o \
	$(BUILD_DIR)/NSViewAppearance.o \
	$(BUILD_DIR)/CRContainer.o \
	$(BUILD_DIR)/CRSegmented.o \
	$(BUILD_DIR)/CRTextView.o \
	$(BUILD_DIR)/CRPopover.o \
	$(BUILD_DIR)/NSImage.o \
	$(BUILD_DIR)/_CRImageCache.o \
	$(BUILD_DIR)/_CRBuiltinImages.o \
	$(BUILD_DIR)/NSBitmapImageRep.o \
	$(BUILD_DIR)/NSAppearance.o \
	$(BUILD_DIR)/NSPasteboard.o \
	$(BUILD_DIR)/NSDragging.o \
	$(BUILD_DIR)/NSPanels.o \
	$(BUILD_DIR)/NSColorPanel.o \
	$(BUILD_DIR)/_CRColorModel.o \
	$(BUILD_DIR)/_CRColorPicker.o \
	$(BUILD_DIR)/_CREyedropper.o \
	$(BUILD_DIR)/NSWorkspace.o \
	$(BUILD_DIR)/NSStatusBar.o \
	$(BUILD_DIR)/CRStatus.o \
	$(BUILD_DIR)/CRPasteboard.o \
	$(BUILD_DIR)/CRPanels.o \
	$(BUILD_DIR)/CREyedropper.o \
	$(BUILD_DIR)/CRWorkspace.o \
	$(BUILD_DIR)/CRTrashSystem.o \
	$(BUILD_DIR)/NSTableView.o \
	$(BUILD_DIR)/NSOutlineView.o \
	$(BUILD_DIR)/_CROutlineModel.o \
	$(BUILD_DIR)/_CRTableRows.o \
	$(BUILD_DIR)/_CRDragImage.o \
	$(BUILD_DIR)/NSTableHeaderView.o \
	$(BUILD_DIR)/NSEvent.o \
	$(BUILD_DIR)/NSResponder.o \
	$(BUILD_DIR)/_CREventDispatch.o \
	$(BUILD_DIR)/_CRExpansionToolTip.o \
	$(BUILD_DIR)/_CRKeyEquivalents.o \
	$(BUILD_DIR)/_CRMenuAccessKeys.o \
	$(BUILD_DIR)/_CRMenuBarVisibility.o \
	$(BUILD_DIR)/_CRMenuAlternates.o \
	$(BUILD_DIR)/_CRModernMenuTracker.o \
	$(BUILD_DIR)/_CRModernMenuLayout.o \
	$(BUILD_DIR)/_CRModernMenuView.o \
	$(BUILD_DIR)/_CRModernMenuContrast.o \
	$(BUILD_DIR)/_CRModernMenuController.o \
	$(BUILD_DIR)/_CRTextMenu.o \
	$(BUILD_DIR)/_CRMenuSearch.o \
	$(BUILD_DIR)/_CRModernMenuSearch.o \
	$(BUILD_DIR)/_CRModernMenuResult.o \
	$(BUILD_DIR)/_CRModernMenuReader.o \
	$(BUILD_DIR)/CREvents.o \
	$(BUILD_DIR)/NSLayoutConstraint.o \
	$(BUILD_DIR)/NSViewLayout.o \
	$(BUILD_DIR)/NSStackView.o \
	$(BUILD_DIR)/CRViewLayout.o \
	$(BUILD_DIR)/pdficon.o \
	$(BUILD_DIR)/pdficon_content.o \
	$(BUILD_DIR)/pdficon_flate.o \
	$(BUILD_DIR)/pdficon_cg.o \
	$(BACKEND_OBJS)

APP_OBJS := $(CORE_OBJS) $(BUILD_DIR)/main.o
SINE_OBJS := $(CORE_OBJS) $(BUILD_DIR)/sine_main.o
IMAGE_OBJS := $(CORE_OBJS) $(BUILD_DIR)/image_main.o
KITCHEN_OBJS := $(CORE_OBJS) $(BUILD_DIR)/kitchen_main.o
MODERN_MENU_OBJS := $(CORE_OBJS) $(BUILD_DIR)/modern_menu_main.o

# The widget tests (tests/test_appkit.m) build and run on both backends. The tests which
# cannot pass on GTK3 yet are listed in tests/gtk3_expected_failures.txt, which the test program reads on GTK3 only.
TEST_APPKIT := 1
TEST_APPKIT_OBJS := $(BUILD_DIR)/test_appkit.o
ifeq ($(GTK),3)
TEST_EXPECTED_FAILURES := -DCR_TEST_EXPECTED_FAILURES=\"tests/gtk3_expected_failures.txt\"
else
TEST_EXPECTED_FAILURES :=
endif

# (without CRTrashSystem.o: tests/test_recycle.m has mocks in its place, so that no test can trash anything)
TEST_OBJS := \
	$(filter-out $(BUILD_DIR)/CRTrashSystem.o,$(CORE_OBJS)) \
	$(BUILD_DIR)/test_recycle.o \
	$(BUILD_DIR)/test_runtime.o \
	$(BUILD_DIR)/test_runtime_threads.o \
	$(BUILD_DIR)/test_ref_table.o \
	$(BUILD_DIR)/test_arc.o \
	$(BUILD_DIR)/test_msgsendsuper.o \
	$(BUILD_DIR)/test_dispatch.o \
	$(BUILD_DIR)/test_foundation.o \
	$(BUILD_DIR)/test_foundation_copy.o \
	$(BUILD_DIR)/test_foundation_types.o \
	$(TEST_APPKIT_OBJS) \
	$(BUILD_DIR)/test_image_drawing.o \
	$(BUILD_DIR)/test_affine_transform.o \
	$(BUILD_DIR)/test_bitmap_context.o \
	$(BUILD_DIR)/test_menu_titles.o \
	$(BUILD_DIR)/test_menu_shortcuts.o \
	$(BUILD_DIR)/test_menu_literal.o \
	$(BUILD_DIR)/test_modern_menu.o \
	$(BUILD_DIR)/test_menus_toolbars.o \
	$(BUILD_DIR)/test_search_index.o \
	$(BUILD_DIR)/test_modern_search.o \
	$(BUILD_DIR)/test_edit_actions.o \
	$(BUILD_DIR)/test_undo.o \
	$(BUILD_DIR)/test_localization.o \
	$(BUILD_DIR)/test_dealloc_order.o \
	$(BUILD_DIR)/test_utf.o \
	$(BUILD_DIR)/test_utf_text.o \
	$(BUILD_DIR)/test_string_utf16.o \
	$(BUILD_DIR)/test_string_unicode.o \
	$(BUILD_DIR)/test_attributed_string.o \
	$(BUILD_DIR)/test_pdficon.o \
	$(BUILD_DIR)/test_pdficon_cg.o \
	$(BUILD_DIR)/test_pdficon_stroke.o \
	$(BUILD_DIR)/test_nsimage_pdf.o \
	$(BUILD_DIR)/test_blocks.o \
	$(BUILD_DIR)/test_sigterm.o \
	$(BUILD_DIR)/test_locale.o \
	$(BUILD_DIR)/test_current_event.o \
	$(BUILD_DIR)/test_cursors.o \
	$(BUILD_DIR)/test_gtk4_menu.o \
	$(BUILD_DIR)/test_gtk4_drop.o \
	$(BUILD_DIR)/test_other_events.o \
	$(BUILD_DIR)/test_key_events.o \
	$(BUILD_DIR)/test_outbound_drag.o \
	$(BUILD_DIR)/test_workspace.o \
	$(BUILD_DIR)/test_about_rtf.o \
	$(BUILD_DIR)/test_table_header.o \
	$(BUILD_DIR)/test_field_selection.o \
	$(BUILD_DIR)/test_api_gaps.o \
	$(BUILD_DIR)/test_table_dnd.o \
	$(BUILD_DIR)/test_table_keys.o \
	$(BUILD_DIR)/test_layout_fixes.o \
	$(BUILD_DIR)/test_view_order.o \
	$(BUILD_DIR)/test_stack_layout.o \
	$(BUILD_DIR)/test_table_layout.o \
	$(BUILD_DIR)/test_outline_view.o \
	$(BUILD_DIR)/test_paint_clip.o \
	$(BUILD_DIR)/test_selection_shape.o \
	$(BUILD_DIR)/test_context_menu_outline.o \
	$(BUILD_DIR)/test_view_layout.o \
	$(BUILD_DIR)/test_progress_indicator.o \
	$(BUILD_DIR)/test_scroll_notifications.o \
	$(BUILD_DIR)/test_occlusion.o \
	$(BUILD_DIR)/test_app_modal.o \
	$(BUILD_DIR)/test_url_session.o \
	$(BUILD_DIR)/test_click_focus.o \
	$(BUILD_DIR)/test_focus_chain.o \
	$(BUILD_DIR)/test_initial_focus.o \
	$(BUILD_DIR)/test_toolbar_toggle.o \
	$(BUILD_DIR)/test_toolbar_select.o \
	$(BUILD_DIR)/test_toolbar_metrics.o \
	$(BUILD_DIR)/test_control_geometry.o \
	$(BUILD_DIR)/test_button_types.o \
	$(BUILD_DIR)/test_escape_key.o \
	$(BUILD_DIR)/test_cell_keys.o \
	$(BUILD_DIR)/test_field_editing.o \
	$(BUILD_DIR)/test_text_signatures.o \
	$(BUILD_DIR)/test_copying.o \
	$(BUILD_DIR)/test_panels.o \
	$(BUILD_DIR)/test_save_panel.o \
	$(BUILD_DIR)/save_dialog_driver_gtk.o \
	$(BUILD_DIR)/test_color_panel.o \
	$(BUILD_DIR)/test_menu_access_keys.o \
	$(BUILD_DIR)/test_menu_alternates.o \
	$(BUILD_DIR)/test_animation.o \
	$(BUILD_DIR)/test_modern_behaviour.o \
	$(BUILD_DIR)/test_modern_layout.o \
	$(BUILD_DIR)/test_selection_loop.o \
	$(BUILD_DIR)/test_styling.o \
	$(BUILD_DIR)/test_table_attributed.o \
	$(BUILD_DIR)/test_drag_image.o \
	$(BUILD_DIR)/test_tabs_text.o \
	$(BUILD_DIR)/test_tab_fit.o \
	$(BUILD_DIR)/test_text_smoothing.o \
	$(BUILD_DIR)/test_text_runs.o \
	$(BUILD_DIR)/test_text_layout.o \
	$(BUILD_DIR)/test_label_runs.o \
	$(BUILD_DIR)/test_expansion_tool_tip.o \
	$(BUILD_DIR)/test_truncation.o \
	$(BUILD_DIR)/test_font_traits.o \
	$(BUILD_DIR)/test_text_utf16.o \
	$(BUILD_DIR)/test_pasteboard.o \
	$(BUILD_DIR)/test_popover_fit.o \
	$(BUILD_DIR)/test_modern_popup.o \
	$(BUILD_DIR)/test_modern_open.o \
	$(BUILD_DIR)/test_modern_animation.o \
	$(BUILD_DIR)/test_modern_field.o \
	$(BUILD_DIR)/test_modern_result.o \
	$(BUILD_DIR)/test_modern_direction.o \
	$(BUILD_DIR)/test_modern_reader.o \
	$(BUILD_DIR)/test_modern_context.o \
	$(BUILD_DIR)/test_menu_key.o \
	$(BUILD_DIR)/test_menu_bar_visible.o \
	$(BUILD_DIR)/test_modern_item_views.o \
	$(BUILD_DIR)/test_hidpi.o \
	$(BUILD_DIR)/test_metal.o \
	$(BUILD_DIR)/gtk_test_messages.o \
	$(BUILD_DIR)/gtk_quiet_pump.o \
	$(BUILD_DIR)/test_main.o

.PHONY: swift-test all clean clean-all run check-selectors test test-wm test-hidpi test-all test-all-wm test-core test-pdf-asan test-utf-asan syntax3 syntax3-tests

all: $(TARGET) $(SINE_TARGET) $(IMAGE_TARGET) $(KITCHEN_TARGET) $(MODERN_MENU_TARGET)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

# The runtime, Foundation and AppKit as a static library, for programs which are not built by this Makefile (the
# Swift interop, see swift/). Link it with --whole-archive: the classes register themselves from constructors, which
# nothing references.
APEKITTEN_LIB := $(BUILD_DIR)/libapekitten.a
$(APEKITTEN_LIB): $(CORE_OBJS)
	rm -f $@
	ar rcs $@ $^

# Swift code compiled with -enable-objc-interop asks the linker for -lobjc: the runtime alone
$(BUILD_DIR)/libobjc.a: $(filter-out %/dispatch_glib_bridge.o,$(RUNTIME_OBJS))
	rm -f $@
	ar rcs $@ $^

# --- Swift interop (swift/README.md): Swift programs which import ApeKitten's Foundation. Needs the Swift toolchain,
# so it is not part of test-all: docker/swift-test.sh runs it in the image with the toolchain.
SWIFTC ?= swiftc
SWIFT_DIR := $(BUILD_DIR)/swift
ifeq ($(RUNTIME),apple)
SWIFT_RT_FLAGS := -Xcc -fobjc-runtime=macosx-10.12 -Xcc -fno-constant-cfstrings -Xcc -DCR_RUNTIME_APPLE=1
# the Apple runtime names its classes OBJC_CLASS_$_Name, like the compiler does: no aliases
SWIFT_ALIASES =
SWIFT_EXAMPLES := hello-date hello-selector hello-window hello-subclass hello-appkit sine-wave
else
SWIFT_RT_FLAGS := -Xcc -fobjc-runtime=gnustep-2.0
# Swift refers to a class as OBJC_CLASS_$_Name, this runtime names it ._OBJC_CLASS_Name: an alias for every class.
SWIFT_ALIASES = $$(nm -g $(APEKITTEN_LIB) 2>/dev/null | sed -n 's/.* D \.\(_OBJC_CLASS_\(.*\)\)$$/-Xlinker --defsym=OBJC_CLASS_$$_\2=.\1/p')
SWIFT_EXAMPLES := hello-date hello-selector hello-window
endif
SWIFT_MODULES := Foundation ObjectiveC AppKit
SWIFT_OBJC_FLAGS := -Xfrontend -enable-objc-interop $(SWIFT_RT_FLAGS) -Xcc -fobjc-arc -Xcc -fblocks \
	-Xcc -I$(RT_DIR) -Xcc -IApeKitten -Xcc -I$(PREFIX)/include \
	-Xcc -fmodule-map-file=swift/modules/module.modulemap -module-cache-path $(SWIFT_DIR)/modcache
SWIFT_OVERLAY_OBJS := $(foreach m,$(SWIFT_MODULES),$(SWIFT_DIR)/$(m)Overlay.o)
SWIFT_MODULE_FILES := $(foreach m,$(SWIFT_MODULES),$(SWIFT_DIR)/$(m).swiftmodule)

$(SWIFT_DIR):
	mkdir -p $(SWIFT_DIR)

# The module cache of the Swift compiler (clang's precompiled modules) does not notice a change of an .apinotes file
# (swift/modules/*.apinotes): the cache is emptied when one changes
$(SWIFT_DIR)/modcache.stamp: $(wildcard swift/modules/*.apinotes) | $(SWIFT_DIR)
	rm -rf $(SWIFT_DIR)/modcache
	touch $@

# The modules Foundation and ObjectiveC: the Swift overlay (swift/overlay/<module>) and, as the underlying clang
# module, ApeKitten/Foundation and the runtime headers (swift/modules/module.modulemap)
.SECONDEXPANSION:
$(SWIFT_DIR)/%Overlay.o: $$(wildcard swift/overlay/$$*/*.swift) swift/modules/module.modulemap $(wildcard swift/modules/*.h swift/modules/*.apinotes) $(wildcard ApeKitten/Foundation/*.h) $(wildcard ApeKitten/AppKit/*.h) $(SWIFT_DIR)/modcache.stamp | $(SWIFT_DIR)
	$(SWIFTC) -emit-module -emit-module-path $(SWIFT_DIR)/$*.swiftmodule -c -parse-as-library \
		-module-name $* -import-underlying-module -I $(SWIFT_DIR) $(SWIFT_OBJC_FLAGS) \
		$(wildcard swift/overlay/$*/*.swift) -o $@
$(SWIFT_MODULE_FILES): $(SWIFT_DIR)/%.swiftmodule: $(SWIFT_DIR)/%Overlay.o
# the overlay of Foundation imports the one of ObjectiveC, the overlay of AppKit the one of Foundation
$(SWIFT_DIR)/FoundationOverlay.o: $(SWIFT_DIR)/ObjectiveC.swiftmodule
$(SWIFT_DIR)/AppKitOverlay.o: $(SWIFT_DIR)/Foundation.swiftmodule

$(SWIFT_DIR)/%.o: swift/examples/%/main.swift $(foreach m,$(SWIFT_MODULES),$(SWIFT_DIR)/$(m).swiftmodule)
	$(SWIFTC) -c -I $(SWIFT_DIR) $(SWIFT_OBJC_FLAGS) $< -o $@

# Swift refers to a class as OBJC_CLASS_$_Name, this runtime names it ._OBJC_CLASS_Name: an alias for every class.
# lld, because ld.gold gives the alias an address which is not relocated in a position independent executable.
# The objects, not libapekitten.a: the driver moves an archive in front of the options (--whole-archive does not
# apply to it) and behind it is the -lobjc of the Swift code, which would pull the runtime from libobjc.a a second time.
$(SWIFT_DIR)/%: $(SWIFT_DIR)/%.o $(SWIFT_OVERLAY_OBJS) $(APEKITTEN_LIB) $(BUILD_DIR)/libobjc.a
	$(SWIFTC) -use-ld=lld -L$(BUILD_DIR) $< $(SWIFT_OVERLAY_OBJS) \
		$(SWIFT_ALIASES) \
		$(CORE_OBJS) \
		$(shell pkg-config --libs $(GTK_PC)) -L$(PREFIX)/lib -Xlinker -rpath -Xlinker $(PREFIX)/lib -ldispatch -lBlocksRuntime -lcurl -lz -o $@

# The headers carry Apple's annotations (tools/swift-headers/README.md); swift/modules/<Module>.apinotes is hand-written
# and has only what a header cannot say.
swift-test: $(addprefix $(SWIFT_DIR)/,$(SWIFT_EXAMPLES))
	./$(SWIFT_DIR)/hello-date | tee $(SWIFT_DIR)/hello-date.out
	grep -q '^Date from swift-foundation: 978307200.0$$' $(SWIFT_DIR)/hello-date.out
	grep -q '^NSString from ApeKitten Foundation: HELLO FROM APEKITTEN 20$$' $(SWIFT_DIR)/hello-date.out
	./$(SWIFT_DIR)/hello-selector | tee $(SWIFT_DIR)/hello-selector.out
	grep -q '^responds: true false$$' $(SWIFT_DIR)/hello-selector.out
	if [ -n "$$DISPLAY" ]; then ./$(SWIFT_DIR)/hello-window; else xvfb-run -a ./$(SWIFT_DIR)/hello-window; fi | tee $(SWIFT_DIR)/hello-window.out
	diff -u swift/examples/hello-window/expected.txt $(SWIFT_DIR)/hello-window.out

# The Swift interface of the modules Foundation and AppKit as a symbol graph (what the importer made of the headers and
# the API notes plus the overlay), for tools/swift-headers/diff_interface.py. swift-symbolgraph-extract cannot enable
# the Objective-C interop, the overlay is compiled once more with -emit-symbol-graph instead (the module is thrown away).
SWIFT_SG_DIR := $(SWIFT_DIR)/symbolgraph
.PHONY: swift-symbolgraph
swift-symbolgraph: $(SWIFT_MODULE_FILES)
	rm -rf $(SWIFT_SG_DIR)
	$(foreach m,$(filter-out ObjectiveC,$(SWIFT_MODULES)),mkdir -p $(SWIFT_SG_DIR)/$(m) && \
		$(SWIFTC) -emit-module -emit-module-path $(SWIFT_SG_DIR)/$(m)/$(m).swiftmodule -c -parse-as-library \
		-module-name $(m) -import-underlying-module -I $(SWIFT_DIR) $(SWIFT_OBJC_FLAGS) $(wildcard swift/overlay/$(m)/*.swift) \
		-o $(SWIFT_SG_DIR)/$(m)/$(m).o -emit-symbol-graph -emit-symbol-graph-dir $(SWIFT_SG_DIR)/$(m) \
		-symbol-graph-minimum-access-level public && ) true

# Swift subclasses of Objective-C classes need the Apple runtime
ifeq ($(RUNTIME),apple)
swift-test: swift-test-subclass swift-test-appkit
.PHONY: swift-test-subclass swift-test-appkit
swift-test-subclass: $(SWIFT_DIR)/hello-subclass
	./$(SWIFT_DIR)/hello-subclass | tee $(SWIFT_DIR)/hello-subclass.out
	diff -u swift/examples/hello-subclass/expected.txt $(SWIFT_DIR)/hello-subclass.out

# AppKit calls back Swift classes (a display is needed)
swift-test-appkit: $(SWIFT_DIR)/hello-appkit
	if [ -n "$$DISPLAY" ]; then ./$(SWIFT_DIR)/hello-appkit; else xvfb-run -a ./$(SWIFT_DIR)/hello-appkit; fi | tee $(SWIFT_DIR)/hello-appkit.out
	diff -u swift/examples/hello-appkit/expected.txt $(SWIFT_DIR)/hello-appkit.out

# swift/examples/sine-wave, the same source file as for macOS (never exits by itself: not part of swift-test)
.PHONY: swift-run-sine-wave
swift-run-sine-wave: $(SWIFT_DIR)/sine-wave
	if [ -n "$$DISPLAY" ]; then ./$(SWIFT_DIR)/sine-wave; else xvfb-run -a ./$(SWIFT_DIR)/sine-wave; fi
endif

$(BUILD_DIR)/objc_runtime.o: $(RT_DIR)/objc_runtime.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

# The Apple runtime only (runtime-apple/)
$(BUILD_DIR)/objc_arc.o: runtime-apple/objc_arc.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/swift_object.o: runtime-apple/swift_object.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/objc_image_init.o: runtime-apple/objc_image_init.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

# Shared by both runtimes; the apple one also needs objc_msgSendSuper2
$(BUILD_DIR)/$(MSGSEND).o: runtime/$(MSGSEND).S | $(BUILD_DIR)
	$(CC) $(DEPFLAGS) $(RT_ASFLAGS) -c $< -o $@

$(BUILD_DIR)/swift_interop.o: $(RT_DIR)/swift_interop.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/dispatch_glib_bridge.o: runtime/dispatch_glib_bridge.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/Foundation.o: ApeKitten/Foundation/Foundation.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSCollections.o: ApeKitten/Foundation/NSCollections.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSServices.o: ApeKitten/Foundation/NSServices.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSKeyedArchiver.o: ApeKitten/Foundation/NSKeyedArchiver.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/NSFoundationNet.o: ApeKitten/Foundation/NSFoundationNet.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSExtra.o: ApeKitten/Foundation/NSExtra.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSFoundationMore.o: ApeKitten/Foundation/NSFoundationMore.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSCharacterSet.o: ApeKitten/Foundation/NSCharacterSet.m ApeKitten/Foundation/_CRCharSetTables.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSKeyValueObserving.o: ApeKitten/Foundation/NSKeyValueObserving.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRPlatformPosix.o: ApeKitten/Foundation/posix/_CRPlatformPosix.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRUtf.o: ApeKitten/Foundation/_CRUtf.c ApeKitten/Foundation/_CRUtf.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRLocalization.o: ApeKitten/Foundation/_CRLocalization.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(LOCALIZATION_FLAGS) -c $< -o $@

$(BUILD_DIR)/test_localization.o: tests/test_localization.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(LOCALIZATION_FLAGS) -c $< -o $@

$(BUILD_DIR)/tinytext_%.o: $(TINYTEXT)/src/%.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -DTINYTEXT_STATIC -c $< -o $@

$(BUILD_DIR)/translations.c: $(wildcard po/*.po) $(TINYTEXT)/tools/tinytext_table.py | $(BUILD_DIR)
	python3 $(TINYTEXT)/tools/tinytext_table.py --optional --name _CRTranslations -o $@ $(wildcard po/*.po)

$(BUILD_DIR)/translations.o: $(BUILD_DIR)/translations.c
	$(CC) $(CFLAGS) -DTINYTEXT_STATIC -I$(TINYTEXT)/src -c $< -o $@

# The text functions (case mapping, comparison, search) and their generated Unicode tables (scripts/gen_unicode_data.py)
$(BUILD_DIR)/_CRUtfText.o: ApeKitten/Foundation/_CRUtfText.c ApeKitten/Foundation/_CRUtf.h ApeKitten/Foundation/_CRUtfData.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRUtfData.o: ApeKitten/Foundation/_CRUtfData.c ApeKitten/Foundation/_CRUtfData.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRCoreGraphics.o: ApeKitten/AppKit/gtk/CRCoreGraphics.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/Metal.o: ApeKitten/Metal/Metal.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/QuartzCore.o: ApeKitten/QuartzCore/QuartzCore.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/CAAnimation.o: ApeKitten/QuartzCore/CAAnimation.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/MediaPlayer.o: ApeKitten/MediaPlayer/MediaPlayer.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/CoreImage.o: ApeKitten/CoreImage/CoreImage.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/UniformTypeIdentifiers.o: ApeKitten/UniformTypeIdentifiers/UniformTypeIdentifiers.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The shared drawing code: no GTK flags
$(BUILD_DIR)/NSGraphicsContext.o: ApeKitten/AppKit/NSGraphicsContext.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSColor.o: ApeKitten/AppKit/NSColor.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSBezierPath.o: ApeKitten/AppKit/NSBezierPath.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSGradient.o: ApeKitten/AppKit/NSGradient.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSAffineTransform.o: ApeKitten/AppKit/NSAffineTransform.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSFont.o: ApeKitten/AppKit/NSFont.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSStringDrawing.o: ApeKitten/AppKit/NSStringDrawing.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRTextLayout.o: ApeKitten/AppKit/_CRTextLayout.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRLayerPaint.o: ApeKitten/AppKit/_CRLayerPaint.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRAboutCredits.o: ApeKitten/AppKit/_CRAboutCredits.m ApeKitten/AppKit/_CRAboutCredits.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The GTK side of it, the same files for both versions
$(BUILD_DIR)/CRTheme.o: ApeKitten/AppKit/gtk/CRTheme.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRText.o: ApeKitten/AppKit/gtk/CRText.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

# The shared view code, no GTK flags
$(BUILD_DIR)/NSView.o: ApeKitten/AppKit/NSView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSViewAppearance.o: ApeKitten/AppKit/NSViewAppearance.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The GTK side of it, the same file for both versions
$(BUILD_DIR)/CRView.o: ApeKitten/AppKit/gtk/CRView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

# The shared application and window code, without GTK flags
$(BUILD_DIR)/NSWindow.o: ApeKitten/AppKit/NSWindow.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSApplication.o: ApeKitten/AppKit/NSApplication.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSAlert.o: ApeKitten/AppKit/NSAlert.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSScreen.o: ApeKitten/AppKit/NSScreen.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSCursor.o: ApeKitten/AppKit/NSCursor.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSViewController.o: ApeKitten/AppKit/NSViewController.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSWindowController.o: ApeKitten/AppKit/NSWindowController.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The GTK side of them, the same files for both versions
$(BUILD_DIR)/CRWindow.o: ApeKitten/AppKit/gtk/CRWindow.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRApp.o: ApeKitten/AppKit/gtk/CRApp.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRAlert.o: ApeKitten/AppKit/gtk/CRAlert.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRAbout.o: ApeKitten/AppKit/gtk/CRAbout.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRControl.o: ApeKitten/AppKit/gtk/CRControl.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRTextField.o: ApeKitten/AppKit/gtk/CRTextField.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRImage.o: ApeKitten/AppKit/gtk/CRImage.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRMenu.o: ApeKitten/AppKit/gtk/CRMenu.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRToolbar.o: ApeKitten/AppKit/gtk/CRToolbar.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRDebug.o: ApeKitten/AppKit/gtk/CRDebug.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRContainer.o: ApeKitten/AppKit/gtk/CRContainer.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRSegmented.o: ApeKitten/AppKit/gtk/CRSegmented.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRTextView.o: ApeKitten/AppKit/gtk/CRTextView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRPopover.o: ApeKitten/AppKit/gtk/CRPopover.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

# The shared containers and views: no GTK flags
$(BUILD_DIR)/NSScrollView.o: ApeKitten/AppKit/NSScrollView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSSplitView.o: ApeKitten/AppKit/NSSplitView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSSplitViewController.o: ApeKitten/AppKit/NSSplitViewController.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSTabView.o: ApeKitten/AppKit/NSTabView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSSegmentedControl.o: ApeKitten/AppKit/NSSegmentedControl.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSColorWell.o: ApeKitten/AppKit/NSColorWell.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSGridView.o: ApeKitten/AppKit/NSGridView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSText.o: ApeKitten/AppKit/NSText.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSTextView.o: ApeKitten/AppKit/NSTextView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSPopover.o: ApeKitten/AppKit/NSPopover.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRPopupWindow.o: ApeKitten/AppKit/_CRPopupWindow.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSViewExtras.o: ApeKitten/AppKit/NSViewExtras.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSAnimationContext.o: ApeKitten/AppKit/NSAnimationContext.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/CRAnimation.o: ApeKitten/AppKit/gtk/CRAnimation.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

# The shared menus, toolbar and popup button: no GTK flags
$(BUILD_DIR)/NSMenu.o: ApeKitten/AppKit/NSMenu.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenu.o: ApeKitten/AppKit/_CRModernMenu.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSToolbar.o: ApeKitten/AppKit/NSToolbar.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSPopUpButton.o: ApeKitten/AppKit/NSPopUpButton.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The shared controls and images: no GTK flags
$(BUILD_DIR)/NSControl.o: ApeKitten/AppKit/NSControl.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSCell.o: ApeKitten/AppKit/NSCell.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSButton.o: ApeKitten/AppKit/NSButton.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSSlider.o: ApeKitten/AppKit/NSSlider.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSTextField.o: ApeKitten/AppKit/NSTextField.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSProgressIndicator.o: ApeKitten/AppKit/NSProgressIndicator.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSImageView.o: ApeKitten/AppKit/NSImageView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSBox.o: ApeKitten/AppKit/NSBox.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSImage.o: ApeKitten/AppKit/NSImage.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRImageCache.o: ApeKitten/AppKit/_CRImageCache.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRBuiltinImages.o: ApeKitten/AppKit/_CRBuiltinImages.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSBitmapImageRep.o: ApeKitten/AppKit/NSBitmapImageRep.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSAppearance.o: ApeKitten/AppKit/NSAppearance.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The shared pasteboard, drag, panels and workspace code (no GTK flags), and the GTK side of it
$(BUILD_DIR)/NSPasteboard.o: ApeKitten/AppKit/NSPasteboard.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSDragging.o: ApeKitten/AppKit/NSDragging.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSPanels.o: ApeKitten/AppKit/NSPanels.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSColorPanel.o: ApeKitten/AppKit/NSColorPanel.m ApeKitten/AppKit/_CRColorPanel.h ApeKitten/AppKit/_CRColorPicker.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRColorModel.o: ApeKitten/AppKit/_CRColorModel.m ApeKitten/AppKit/_CRColorModel.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRColorPicker.o: ApeKitten/AppKit/_CRColorPicker.m ApeKitten/AppKit/_CRColorPicker.h ApeKitten/AppKit/_CRColorModel.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CREyedropper.o: ApeKitten/AppKit/_CREyedropper.m ApeKitten/AppKit/_CREyedropper.h ApeKitten/AppKit/_CRColorModel.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSWorkspace.o: ApeKitten/AppKit/NSWorkspace.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSStatusBar.o: ApeKitten/AppKit/NSStatusBar.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/CRStatus.o: ApeKitten/AppKit/gtk/CRStatus.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRPasteboard.o: ApeKitten/AppKit/gtk/CRPasteboard.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRPanels.o: ApeKitten/AppKit/gtk/CRPanels.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CREyedropper.o: ApeKitten/AppKit/gtk/CREyedropper.m ApeKitten/AppKit/gtk/_cr_x11.h ApeKitten/AppKit/_CREyedropper.h ApeKitten/AppKit/backend/_crb_panel.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRWorkspace.o: ApeKitten/AppKit/gtk/CRWorkspace.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/CRTrashSystem.o: ApeKitten/AppKit/gtk/CRTrashSystem.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

# The shared table and outline code, also without GTK flags, and the GTK side of it
$(BUILD_DIR)/NSTableView.o: ApeKitten/AppKit/NSTableView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSOutlineView.o: ApeKitten/AppKit/NSOutlineView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CROutlineModel.o: ApeKitten/AppKit/_CROutlineModel.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRTableRows.o: ApeKitten/AppKit/_CRTableRows.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRDragImage.o: ApeKitten/AppKit/_CRDragImage.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSTableHeaderView.o: ApeKitten/AppKit/NSTableHeaderView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The shared event code: no GTK flags, so that it cannot come to depend on the toolkit
$(BUILD_DIR)/NSEvent.o: ApeKitten/AppKit/NSEvent.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSResponder.o: ApeKitten/AppKit/NSResponder.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CREventDispatch.o: ApeKitten/AppKit/_CREventDispatch.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRExpansionToolTip.o: ApeKitten/AppKit/_CRExpansionToolTip.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRKeyEquivalents.o: ApeKitten/AppKit/_CRKeyEquivalents.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRMenuBarVisibility.o: ApeKitten/AppKit/_CRMenuBarVisibility.m ApeKitten/AppKit/_CRMenuBarVisibility.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/backend/_crb_window.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRMenuAccessKeys.o: ApeKitten/AppKit/_CRMenuAccessKeys.m ApeKitten/AppKit/_CRMenuAccessKeys.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRMenuAlternates.o: ApeKitten/AppKit/_CRMenuAlternates.m ApeKitten/AppKit/_CRMenuAlternates.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuTracker.o: ApeKitten/AppKit/_CRModernMenuTracker.m ApeKitten/AppKit/_CRModernMenuTracker.h ApeKitten/AppKit/_CRMenuAccessKeys.h ApeKitten/AppKit/_CRModernMenuLayout.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuLayout.o: ApeKitten/AppKit/_CRModernMenuLayout.m ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRModernMenuMetrics.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuView.o: ApeKitten/AppKit/_CRModernMenuView.m ApeKitten/AppKit/_CRModernMenuView.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRModernMenuMetrics.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuContrast.o: ApeKitten/AppKit/_CRModernMenuContrast.m ApeKitten/AppKit/_CRModernMenuContrast.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRModernMenuMetrics.h ApeKitten/AppKit/backend/_crb_theme.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuController.o: ApeKitten/AppKit/_CRModernMenuController.m ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/_CRModernMenuTracker.h ApeKitten/AppKit/_CRModernMenuView.h ApeKitten/AppKit/_CRModernMenuResult.h ApeKitten/AppKit/_CRPopupWindow.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuResult.o: ApeKitten/AppKit/_CRModernMenuResult.m ApeKitten/AppKit/_CRModernMenuResult.h ApeKitten/AppKit/_CRMenuSearch.h ApeKitten/AppKit/_CRModernMenuView.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRModernMenuMetrics.h ApeKitten/AppKit/_CRPopupWindow.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuReader.o: ApeKitten/AppKit/_CRModernMenuReader.m ApeKitten/AppKit/_CRModernMenuReader.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/backend/_crb_accessible.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRModernMenuSearch.o: ApeKitten/AppKit/_CRModernMenuSearch.m ApeKitten/AppKit/_CRModernMenuSearch.h ApeKitten/AppKit/_CRMenuSearch.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRModernMenuMetrics.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRTextMenu.o: ApeKitten/AppKit/_CRTextMenu.m ApeKitten/AppKit/_CRModernMenuController.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/_CRMenuSearch.o: ApeKitten/AppKit/_CRMenuSearch.m ApeKitten/AppKit/_CRMenuSearch.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The GTK side of it, the same file for both versions
$(BUILD_DIR)/CREvents.o: ApeKitten/AppKit/gtk/CREvents.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

# The shared layout code, also without GTK flags
$(BUILD_DIR)/NSLayoutConstraint.o: ApeKitten/AppKit/NSLayoutConstraint.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSViewLayout.o: ApeKitten/AppKit/NSViewLayout.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/NSStackView.o: ApeKitten/AppKit/NSStackView.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

# The GTK side of it
$(BUILD_DIR)/CRViewLayout.o: ApeKitten/AppKit/gtk/CRViewLayout.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

# The PDF icon parser (plain C, no GTK; needs zlib for Flate, see -lz in GTK_LIBS)
$(BUILD_DIR)/pdficon.o: ApeKitten/PDF/pdficon.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/pdficon_content.o: ApeKitten/PDF/pdficon_content.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/pdficon_flate.o: ApeKitten/PDF/pdficon_flate.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

# The replay of the icon through the CoreGraphics layer (calls CG* only: no Cairo or GTK headers)
$(BUILD_DIR)/pdficon_cg.o: ApeKitten/PDF/pdficon_cg.m ApeKitten/PDF/pdficon_cg.h ApeKitten/PDF/pdficon.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/%.o: ApeKitten/AppKit/gtk$(GTK)/%.m ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_backend.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/main.o: examples/hello-alert/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/sine_main.o: examples/sine-wave/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/image_main.o: examples/image-loader/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/kitchen_main.o: examples/kitchen-sink/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/modern_menu_main.o: examples/modern-menu/main.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(BUILD_DIR)/test_dispatch.o: tests/test_dispatch.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_appkit.o: tests/test_appkit.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_url_session.o: tests/test_url_session.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_image_drawing.o: tests/test_image_drawing.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_affine_transform.o: tests/test_affine_transform.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_bitmap_context.o: tests/test_bitmap_context.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_pdficon_stroke.o: tests/test_pdficon_stroke.m tests/test_harness.h ApeKitten/PDF/pdficon_cg.h ApeKitten/PDF/pdficon.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menu_titles.o: tests/test_menu_titles.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menu_shortcuts.o: tests/test_menu_shortcuts.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CREvents.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menu_literal.o: tests/test_menu_literal.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CREvents.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menus_toolbars.o: tests/test_menus_toolbars.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRMenus.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_search_index.o: tests/test_search_index.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_search.o: tests/test_modern_search.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRMenuSearch.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_dealloc_order.o: tests/test_dealloc_order.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_sigterm.o: tests/test_sigterm.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_locale.o: tests/test_locale.m tests/test_harness.h ApeKitten/AppKit/gtk/_cr_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_current_event.o: tests/test_current_event.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_cursors.o: tests/test_cursors.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_gtk4_menu.o: tests/test_gtk4_menu.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_hidpi.o: tests/test_hidpi.m tests/test_harness.h tests/pdficon_test_dir.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_gtk4_drop.o: tests/test_gtk4_drop.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_other_events.o: tests/test_other_events.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_key_events.o: tests/test_key_events.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CREvents.h ApeKitten/AppKit/backend/_crb_events.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_outbound_drag.o: tests/test_outbound_drag.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_workspace.o: tests/test_workspace.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_recycle.o: tests/test_recycle.m tests/test_harness.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_about_rtf.o: tests/test_about_rtf.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRAboutCredits.h ApeKitten/AppKit/_CRTextLayout.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_table_header.o: tests/test_table_header.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_field_selection.o: tests/test_field_selection.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_api_gaps.o: tests/test_api_gaps.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_tabs_text.o: tests/test_tabs_text.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_tab_fit.o: tests/test_tab_fit.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_text_smoothing.o: tests/test_text_smoothing.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_text_layout.o: tests/test_text_layout.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/_CRTextLayout.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_font_traits.o: tests/test_font_traits.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/_CRTextLayout.h ApeKitten/AppKit/_CRViewLayout.h ApeKitten/AppKit/backend/_crb_text.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_expansion_tool_tip.o: tests/test_expansion_tool_tip.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/_CREvents.h ApeKitten/AppKit/_CRExpansionToolTip.h ApeKitten/AppKit/gtk/_cr_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_label_runs.o: tests/test_label_runs.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/_CRTextLayout.h ApeKitten/AppKit/_CRViewLayout.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_truncation.o: tests/test_truncation.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_text_utf16.o: tests/test_text_utf16.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_text_runs.o: tests/test_text_runs.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/backend/_crb_text.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_pasteboard.o: tests/test_pasteboard.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_table_dnd.o: tests/test_table_dnd.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_table_keys.o: tests/test_table_keys.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_layout_fixes.o: tests/test_layout_fixes.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_view_order.o: tests/test_view_order.m tests/test_harness.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_stack_layout.o: tests/test_stack_layout.m tests/test_harness.h ApeKitten/AppKit/_CRToolbar.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_table_layout.o: tests/test_table_layout.m tests/test_harness.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_outline_view.o: tests/test_outline_view.m tests/test_harness.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_paint_clip.o: tests/test_paint_clip.m tests/test_harness.h tests/render_view.h ApeKitten/AppKit/backend/_crb_app.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_selection_shape.o: tests/test_selection_shape.m tests/test_harness.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_context_menu_outline.o: tests/test_context_menu_outline.m tests/test_harness.h tests/render_view.h ApeKitten/AppKit/_CREvents.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_view_layout.o: tests/test_view_layout.m tests/test_harness.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_progress_indicator.o: tests/test_progress_indicator.m tests/test_harness.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_scroll_notifications.o: tests/test_scroll_notifications.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_occlusion.o: tests/test_occlusion.m tests/occlusion_ticker.h tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h ApeKitten/AppKit/_CRWindow.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/gtk_test_messages.o: tests/gtk_test_messages.m tests/gtk_test_helpers.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/gtk_quiet_pump.o: tests/gtk_quiet_pump.m tests/gtk_quiet_pump.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_popover_fit.o: tests/test_popover_fit.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_popup.o: tests/test_modern_popup.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_field.o: tests/test_modern_field.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/_CRModernMenuSearch.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_result.o: tests/test_modern_result.m tests/test_harness.h tests/render_view.h tests/gtk_quiet_pump.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/_CRModernMenuResult.h ApeKitten/AppKit/_CRPopupWindow.h ApeKitten/AppKit/_CRModernMenuMetrics.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_direction.o: tests/test_modern_direction.m tests/test_harness.h tests/menu_events.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/_CRModernMenuResult.h ApeKitten/AppKit/_CRModernMenuSearch.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRModernMenuView.h ApeKitten/AppKit/_CRPopupWindow.h ApeKitten/AppKit/backend/_crb_popup.h ApeKitten/AppKit/_CRModernMenuMetrics.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_reader.o: tests/test_modern_reader.m tests/test_harness.h tests/menu_events.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/_CRModernMenuReader.h ApeKitten/AppKit/backend/_crb_accessible.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_open.o: tests/test_modern_open.m tests/test_harness.h tests/menu_events.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_animation.o: tests/test_modern_animation.m tests/test_harness.h tests/menu_events.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRAnimation.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_context.o: tests/test_modern_context.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menu_bar_visible.o: tests/test_menu_bar_visible.m tests/test_harness.h tests/menu_events.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menu_key.o: tests/test_menu_key.m tests/test_harness.h tests/menu_events.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_item_views.o: tests/test_modern_item_views.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/_CRModernMenuController.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_app_modal.o: tests/test_app_modal.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_click_focus.o: tests/test_click_focus.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_focus_chain.o: tests/test_focus_chain.m tests/test_harness.h tests/render_view.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_initial_focus.o: tests/test_initial_focus.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_toolbar_toggle.o: tests/test_toolbar_toggle.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_toolbar_select.o: tests/test_toolbar_select.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_control_geometry.o: tests/test_control_geometry.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_button_types.o: tests/test_button_types.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_toolbar_metrics.o: tests/test_toolbar_metrics.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_escape_key.o: tests/test_escape_key.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_cell_keys.o: tests/test_cell_keys.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_field_editing.o: tests/test_field_editing.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_panels.o: tests/test_panels.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_save_panel.o: tests/test_save_panel.m tests/test_harness.h tests/save_dialog_driver.h ApeKitten/AppKit/backend/_crb_panel.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/save_dialog_driver_gtk.o: tests/save_dialog_driver_gtk.m tests/save_dialog_driver.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_color_panel.o: tests/test_color_panel.m tests/test_harness.h tests/gtk_test_helpers.h tests/render_view.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h ApeKitten/AppKit/_CRColorModel.h ApeKitten/AppKit/_CRColorPicker.h ApeKitten/AppKit/_CRColorPanel.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menu_access_keys.o: tests/test_menu_access_keys.m tests/test_harness.h ApeKitten/AppKit/_CRMenuAccessKeys.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_menu_alternates.o: tests/test_menu_alternates.m tests/test_harness.h tests/gtk_test_helpers.h tests/gtk_quiet_pump.h ApeKitten/AppKit/_CRMenuAlternates.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRMenus.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_animation.o: tests/test_animation.m tests/test_harness.h tests/gtk_quiet_pump.h ApeKitten/AppKit/_CRAnimation.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_behaviour.o: tests/test_modern_behaviour.m tests/test_harness.h ApeKitten/AppKit/_CRModernMenuTracker.h ApeKitten/AppKit/_CRModernMenuLayout.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_modern_layout.o: tests/test_modern_layout.m tests/test_harness.h ApeKitten/AppKit/_CRModernMenuLayout.h ApeKitten/AppKit/_CRModernMenuResult.h ApeKitten/AppKit/_CRModernMenuView.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_selection_loop.o: tests/test_selection_loop.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_drag_image.o: tests/test_drag_image.m tests/test_harness.h ApeKitten/AppKit/gtk/_cr_internal_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_styling.o: tests/test_styling.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_table_attributed.o: tests/test_table_attributed.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_pdficon.o: tests/test_pdficon.c tests/test_harness.h tests/pdficon_test_dir.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/test_utf.o: tests/test_utf.c tests/test_harness.h ApeKitten/Foundation/_CRUtf.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/test_utf_text.o: tests/test_utf_text.c tests/test_harness.h ApeKitten/Foundation/_CRUtf.h ApeKitten/Foundation/_CRUtfData.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

# Uses Cairo to read pixels and write PNG files (the CGImageRef is a cairo surface), hence the GTK flags
$(BUILD_DIR)/test_pdficon_cg.o: tests/test_pdficon_cg.m tests/test_harness.h tests/pdficon_test_dir.h ApeKitten/PDF/pdficon_cg.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_blocks.o: tests/test_blocks.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_nsimage_pdf.o: tests/test_nsimage_pdf.m tests/test_harness.h tests/pdficon_test_dir.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h ApeKitten/AppKit/_CRAppKitInternal.h ApeKitten/PDF/pdficon.h ApeKitten/PDF/pdficon_cg.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_edit_actions.o: tests/test_edit_actions.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_text_signatures.o: tests/test_text_signatures.m tests/test_harness.h tests/gtk_test_helpers.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_copying.o: tests/test_copying.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_undo.o: tests/test_undo.m tests/test_harness.h tests/gtk_test_helpers.h ApeKitten/AppKit/gtk/_cr_gtk.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_metal.o: tests/test_metal.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) $(GTK_CFLAGS) -Itests -c $< -o $@

$(BUILD_DIR)/test_main.o: tests/test_main.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -DCR_TEST_APPKIT=$(TEST_APPKIT) $(TEST_EXPECTED_FAILURES) -Itests -c $< -o $@

$(BUILD_DIR)/test_%.o: tests/test_%.m tests/test_harness.h | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -Itests -c $< -o $@

# The options which the objects were built with: written only when they are others than the last time
.PHONY: FORCE
$(BUILD_DIR)/options: FORCE | $(BUILD_DIR)
	@echo '$(OPT)' | cmp -s - $@ || echo '$(OPT)' > $@

$(sort $(APP_OBJS) $(SINE_OBJS) $(IMAGE_OBJS) $(KITCHEN_OBJS) $(MODERN_MENU_OBJS) $(TEST_OBJS)): $(BUILD_DIR)/options

$(TARGET): $(APP_OBJS)
	$(CC) $(APP_OBJS) $(GTK_LIBS) -o $@

$(SINE_TARGET): $(SINE_OBJS)
	$(CC) $(SINE_OBJS) $(GTK_LIBS) -o $@

$(IMAGE_TARGET): $(IMAGE_OBJS)
	$(CC) $(IMAGE_OBJS) $(GTK_LIBS) -o $@

$(KITCHEN_TARGET): $(KITCHEN_OBJS)
	$(CC) $(KITCHEN_OBJS) $(GTK_LIBS) -o $@

$(MODERN_MENU_TARGET): $(MODERN_MENU_OBJS)
	$(CC) $(MODERN_MENU_OBJS) $(GTK_LIBS) -o $@

$(TEST_TARGET): $(TEST_OBJS)
	$(CC) $(TEST_OBJS) $(GTK_LIBS) -o $@

run: $(TARGET)
	./$(TARGET)

# Selectors compared with == / != never match across shared objects with the GNUstep runtime (use sel_isEqual): the
# sources are searched for such comparisons (scripts/check-selector-compare.sh, "// check-selector-compare: ok"
# excludes a line), and the script is tested with its own fixtures. Part of test (and Makefile.windows' test).
check-selectors:
	scripts/test-check-selector-compare.sh
	scripts/check-selector-compare.sh ApeKitten examples tests

# Without a DISPLAY the suites run in processes of their own, TEST_JOBS at once, each with a display of its own
# (scripts/test-parallel.sh). TEST_JOBS=1: all of them in one process, one after the other, as on a given DISPLAY.
# SUITE=a,b and ONLY=x,y scope the run as in Makefile.windows (the program takes --suite= and --only=).
TEST_JOBS ?= 8
TEST_ARGS := $(if $(SUITE),--suite=$(SUITE)) $(if $(ONLY),--only=$(ONLY))

test: check-selectors $(TEST_TARGET) $(TARGET) $(SINE_TARGET) $(IMAGE_TARGET) $(KITCHEN_TARGET) $(MODERN_MENU_TARGET)
	@if [ -n "$$DISPLAY" ]; then \
		./$(TEST_TARGET) $(TEST_ARGS); \
	elif [ "$(TEST_JOBS)" = 1 ]; then \
		xvfb-run -a ./$(TEST_TARGET) $(TEST_ARGS); \
	else \
		scripts/test-parallel.sh $(TEST_JOBS) ./$(TEST_TARGET) $(TEST_ARGS); \
	fi

# The same suite under a real window manager (openbox) on a private Xvfb display (CR_WM_DISPLAY, default :98), so
# the no-WM runs and their screenshot baselines are not affected. The display is stopped afterwards, also when
# the tests fail; the exit status is the test status.
test-wm: $(TEST_TARGET) $(TARGET) $(SINE_TARGET) $(IMAGE_TARGET) $(KITCHEN_TARGET)
	@d=$$(scripts/xvfb-wm.sh start) || exit 1; \
	DISPLAY=$$d ./$(TEST_TARGET); rc=$$?; \
	scripts/xvfb-wm.sh stop -d $$d; \
	exit $$rc

# The sample apps under GDK_SCALE=1 and 2 on a private display with a window manager (CR_HIDPI_DISPLAY, default :97,
# 2560x1600): the window is exactly twice as big in device pixels at scale 2, SIGTERM ends the app with status 0, no
# CRITICAL; then the suite "hidpi". Not in test/test-all (it starts a display of its own and takes about half a minute)
test-hidpi: $(TEST_TARGET) $(TARGET) $(SINE_TARGET) $(IMAGE_TARGET) $(KITCHEN_TARGET)
	scripts/test-hidpi.sh $(BUILD_DIR)

# Clean build and full test run of both backends, one after the other (separate make invocations: clean and the
# build must not race)
test-all:
	$(MAKE) GTK=3 clean
	$(MAKE) GTK=3 test
	$(MAKE) GTK=4 clean
	$(MAKE) GTK=4 test

# test-all, then the suites of both backends again under the window manager (the builds are up to date by then)
test-all-wm: test-all
	$(MAKE) GTK=3 test-wm
	$(MAKE) GTK=4 test-wm

# Only the backend independent suites (runtime, arc, dispatch, foundation, metal): runs on every GTK backend
test-core: $(TEST_TARGET)
	@if [ -n "$$DISPLAY" ]; then \
		./$(TEST_TARGET) --suite=core; \
	else \
		xvfb-run -a ./$(TEST_TARGET) --suite=core; \
	fi

# The PDF icon parser suite (tests/test_pdficon.c, no GTK, no display) built with AddressSanitizer and UBSan, and
# run: truncated, byte flipped and random inputs must neither crash nor leak. The sanitizer runtime of clang is a
# package of its own on Ubuntu, libclang-rt-dev (in docker/Dockerfile and scripts/bootstrap-ubuntu.sh). The flags can
# be replaced for a toolchain without it, for example with the gcc runtime:
#   make test-pdf-asan ASAN_FLAGS="-fsanitize=address,undefined -fno-sanitize-link-runtime" \
#     ASAN_LIBS="/usr/lib/aarch64-linux-gnu/libasan.so.8 /usr/lib/aarch64-linux-gnu/libubsan.so.1" \
#     ASAN_PRELOAD=/usr/lib/aarch64-linux-gnu/libasan.so.8
ASAN_FLAGS ?= -fsanitize=address,undefined
ASAN_LIBS ?=
ASAN_PRELOAD ?=
PDF_ASAN_TARGET := build/pdf-asan
PDF_ASAN_SRCS := ApeKitten/PDF/pdficon.c ApeKitten/PDF/pdficon_content.c ApeKitten/PDF/pdficon_flate.c tests/test_pdficon.c

test-pdf-asan: $(PDF_ASAN_SRCS) $(wildcard ApeKitten/PDF/*.h) tests/test_harness.h tests/pdficon_test_dir.h
	mkdir -p build
	$(CC) -g -O1 -fno-omit-frame-pointer -Wall -Wextra -DPDFICON_STANDALONE -IApeKitten/PDF $(ASAN_FLAGS) -fno-sanitize-recover=undefined \
		$(PDF_ASAN_SRCS) $(ASAN_LIBS) -lz -lm -o $(PDF_ASAN_TARGET)
	env $(if $(ASAN_PRELOAD),LD_PRELOAD=$(ASAN_PRELOAD)) ./$(PDF_ASAN_TARGET)

# The UTF-8 / UTF-16 engine suite (tests/test_utf.c, plain C) with AddressSanitizer and UBSan; same flags as above
UTF_ASAN_TARGET := build/utf-asan

test-utf-asan: ApeKitten/Foundation/_CRUtf.c ApeKitten/Foundation/_CRUtfText.c ApeKitten/Foundation/_CRUtfData.c ApeKitten/Foundation/_CRUtf.h ApeKitten/Foundation/_CRUtfData.h tests/test_utf.c tests/test_harness.h
	mkdir -p build
	$(CC) -g -O1 -fno-omit-frame-pointer -Wall -Wextra -std=c99 -DUTF_STANDALONE $(ASAN_FLAGS) -fno-sanitize-recover=undefined \
		ApeKitten/Foundation/_CRUtf.c ApeKitten/Foundation/_CRUtfText.c ApeKitten/Foundation/_CRUtfData.c tests/test_utf.c $(ASAN_LIBS) -o $(UTF_ASAN_TARGET)
	env $(if $(ASAN_PRELOAD),LD_PRELOAD=$(ASAN_PRELOAD)) ./$(UTF_ASAN_TARGET)

# The Unicode text functions suite (tests/test_utf_text.c: case mapping, comparison, search), the same way
UTF_TEXT_ASAN_TARGET := build/utf-text-asan

test-utf-text-asan: ApeKitten/Foundation/_CRUtf.c ApeKitten/Foundation/_CRUtfText.c ApeKitten/Foundation/_CRUtfData.c ApeKitten/Foundation/_CRUtf.h ApeKitten/Foundation/_CRUtfData.h tests/test_utf_text.c tests/test_harness.h
	mkdir -p build
	$(CC) -g -O1 -fno-omit-frame-pointer -Wall -Wextra -std=c99 -DUTF_TEXT_STANDALONE $(ASAN_FLAGS) -fno-sanitize-recover=undefined \
		ApeKitten/Foundation/_CRUtf.c ApeKitten/Foundation/_CRUtfText.c ApeKitten/Foundation/_CRUtfData.c tests/test_utf_text.c $(ASAN_LIBS) -o $(UTF_TEXT_ASAN_TARGET)
	env $(if $(ASAN_PRELOAD),LD_PRELOAD=$(ASAN_PRELOAD)) ./$(UTF_TEXT_ASAN_TARGET)

# Compile check of the GTK-using files against GTK3, whatever GTK is set to: prints the number of compile errors
# per file and in total. It writes no object files and does not fail because of compile errors.
GTK_SOURCES := \
	$(wildcard ApeKitten/AppKit/gtk/*.m) \
	$(wildcard ApeKitten/AppKit/gtk3/*.m)

syntax3:
	@total=0; \
	for f in $(GTK_SOURCES); do \
		n=$$($(CC) $(OBJCFLAGS_BASE) -DCR_GTK=3 $$(pkg-config --cflags gtk+-3.0) -fsyntax-only -ferror-limit=0 $$f 2>&1 | grep -c 'error:'); \
		printf '%6d  %s\n' "$$n" "$$f"; \
		total=$$((total + n)); \
	done; \
	printf '%6d  total\n' "$$total"

# The same for the test files (tests/test_*.m, with the test helper header), against GTK3; without the main file of the
# Windows test program (the other files for Windows are empty here)
syntax3-tests:
	@total=0; \
	for f in $(filter-out tests/test_main_win32.m,$(wildcard tests/test_*.m)); do \
		n=$$($(CC) $(OBJCFLAGS_BASE) -DCR_GTK=3 $$(pkg-config --cflags gtk+-3.0) -Itests -fsyntax-only -ferror-limit=0 $$f 2>&1 | grep -c 'error:'); \
		printf '%6d  %s\n' "$$n" "$$f"; \
		total=$$((total + n)); \
	done; \
	printf '%6d  total\n' "$$total"

-include $(wildcard $(BUILD_DIR)/*.d)

# Removes the output of the selected backend only (make GTK=3 clean); clean-all removes build/ completely
clean:
	rm -rf $(BUILD_DIR)

clean-all:
	rm -rf build
