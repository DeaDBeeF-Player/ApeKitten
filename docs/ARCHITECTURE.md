# Architecture & Design

## Goal

Compile and run an existing macOS Objective-C application (heavily using ARC, Foundation, and AppKit `NSView` / `NSAlert` / etc.) on Linux, with GTK + Cairo providing the underlying UI toolkit on Linux. Two GTK versions are supported as separate builds of the same sources: GTK 3.24 or newer (the default) and GTK4 (supported and tested).

## Licensing

ApeKitten itself is released under the MIT license (see `LICENSE`). The libraries it is built against, such as GTK, Cairo, Pango, GLib, `swift-corelibs-libdispatch` and `libblocksruntime`, have their own licenses, which may differ depending on the build configuration.

## File Layout

```
runtime/                  Objective-C runtime (C and assembly), GCD to GLib main loop bridge; no GTK
                          (swift_interop.c: what Swift's Objective-C interop needs from the runtimes)
runtime-apple/            The second, build-time selectable runtime for Apple's non-fragile ABI (make RUNTIME=apple);
                          README.md describes it (swift_interop.c, swift_object.m: what Swift needs from it, so
                          that Swift subclasses of its classes work)
swift/                    Swift programs using ApeKitten with the stock toolchain: module map, small
                          hand-written API notes (swift/modules/*.apinotes), overlays of
                          Foundation, ObjectiveC and AppKit, examples (swift/README.md); docker/swift-test.sh
                          (RUNTIME=gnustep), docker/swift-test-apple.sh (RUNTIME=apple)
tools/swift-headers/      annotate_headers.py puts Apple's annotations (nullability, NS_SWIFT_NAME, NS_ENUM, ...)
                          into the Foundation and AppKit headers (macOS, needs the SDK); diff_interface.py
                          compares the Swift interface with macOS (README.md)
po/                       the translations of ApeKitten's own texts (scripts/update-po.sh), compiled into the library
external/tinytext/        submodule: the library which looks them up (DEVELOPMENT.md, "Translations")
ApeKitten/
  Foundation/             Foundation (GLib/GIO only; no GTK, no AppKit). _CRLocalization.m: the language of ApeKitten's
                          own texts, which the shared code and both backends get through _CRLocalized(@"...")
  CoreGraphics/           CoreGraphics.h, the CG* functions; the backend implements them (AppKit/gtk/CRCoreGraphics.m).
                          CGBase.h, CGImage.h, CGColorSpace.h, CGContext.h and CGBitmapContext.h, which it
                          includes, hold the declarations with Apple's annotations (each nullability audited as a whole).
                          CGContextRef and CGImageRef are Cairo types on Linux
  QuartzCore/ Metal/ simd/ MediaPlayer/ CoreImage/ UniformTypeIdentifiers/   layers, timing curves (CAAnimation.m)
                          and stubs, no GTK
  PDF/                    PDF icon support: parser (pdficon*.c, plain C with zlib) and its replay
                          through CoreGraphics (pdficon_cg.m); used by NSImage; no GTK
  AppKit/                 AppKit headers and implementation
    NSPasteboard.m NSDragging.m NSPanels.m NSWorkspace.m
                          pasteboards and pasteboard items, the items and session of a drag, the open, save and colour
                          panels, the workspace, over backend/_crb_pasteboard.h, _crb_panel.h and _crb_workspace.h; no
                          toolkit header or type
    _CRAppKitInternal.h   all the internal headers of the shared code at once; no toolkit header or type
    NSTableView.m _CRTableRows.m NSTableHeaderView.m NSOutlineView.m _CROutlineModel.m
                          tables and outlines, made of ordinary views without a peer of their own (_CRTables.h):
                          columns, geometry and the plain list; the views of the rows which show, selection, mouse, keys,
                          editing, drag and drop; the header, which draws the titles and resizes and moves columns; the
                          outline and its tree of items. The scroll view keeps the header over the top of what shows, in
                          a clip view of its own, and its vertical scroller begins below it (NSScrollView.m); no toolkit
                          header or type
    NSControl.m NSCell.m NSButton.m NSSlider.m NSTextField.m NSProgressIndicator.m NSImageView.m NSBox.m
                          controls: state, target/action and behaviour (NSTextField.m also the secure and search
                          fields and the combo box), over a peer per control kind (_CRControls.h); no toolkit
                          header or type; the cells and NSText are partly stubs, listed in STUBS.md
    NSText.m              NSText, the superclass of NSTextView (a stub for AppKit's signatures, docs/STUBS.md)
    NSPopUpButton.m       the popup button: titles, selection and action, over its peer (_CRControls.h); no toolkit
                          header or type
    NSMenu.m NSToolbar.m  menus and toolbars: the menu model, which items are shown, their titles, where a context menu
                          opens (_CRMenus.h); toolbar items, the view which lays them out, the selection (_CRToolbar.h);
                          validation and key equivalents of items are in _CRKeyEquivalents.m; no toolkit header or type
    _CRModernMenu.m       whether a program has menus which ApeKitten draws itself (the default with GTK 3 and on Windows),
                          and in which style: the functions of CRModernMenu.h (ApeKitten's own, not in AppKit.h) and the
                          variables APEKITTEN_SYSTEM_MENU and APEKITTEN_MODERN_MENU_TRANSPARENCY (_CRModernMenu.h); no
                          toolkit header or type
    _CRMenuSearch.m       the search for commands in the menus, without a user interface (_CRMenuSearch.h); no toolkit
                          header or type
    NSStatusBar.m         status items: the icon of the taskbar with its button and menu, over backend/_crb_status.h (a stub
                          on Linux, docs/STUBS.md); no toolkit header or type
    NSScrollView.m NSSplitView.m NSSplitViewController.m NSTabView.m NSPopover.m
                          containers: the clip and scroll view, the split view (laid out and its dividers drawn and
                          dragged here) and its controller, the tab view, the popover, over their peers
                          (_CRContainers.h); no toolkit header or type
    _CRPopupWindow.m      windows for menus made of views, and the session which gives them the input
                          (backend/_crb_popup.h); no toolkit header or type
    NSSegmentedControl.m NSColorWell.m NSTextView.m NSGridView.m NSViewExtras.m
                          the segmented control and the color well (_CRContainers.h), the text view and its storage, the
                          grid view (constraints only), the visual effect view and tracking area; no toolkit header or
                          type
    NSAnimationContext.m  animations: the groups, the animator of views and windows, and what sets the animated properties
                          for each picture (_CRAnimation.h), over the clock of backend/_crb_animation.h; no toolkit header
                          or type
    NSImage.m _CRImageCache.m _CRBuiltinImages.m NSBitmapImageRep.m NSAppearance.m
                          images: the model, loading, drawing and template tinting, the bitmap cache of PDF and
                          handler images, what stands for a missing icon, the folder in the accent colour
                          (_CRImage.h); the appearance names; no toolkit header or type
    NSApplication.m NSWindow.m NSWindowController.m NSViewController.m NSAlert.m NSScreen.m NSCursor.m
                          application and windows: launching and terminating, window life cycle, key and main window,
                          first responder, sheets, delegates, the controllers, the alert, screens and cursors, over
                          the window peer (_CRWindow.h); no toolkit header or type
    NSView.m              views: the tree, frames, bounds and coordinate conversion, hit testing, hidden and
                          needs-display, layers and drawing order, cursor rects and tracking areas, the responder chain,
                          over the view peer (_CRView.h); no toolkit header or type
    NSEvent.m NSResponder.m _CREventDispatch.m _CRKeyEquivalents.m
                          events: the object model, event building, dispatch to views and windows, tracking loops,
                          key equivalents (_CREvents.h); no toolkit header or type
    _CRExpansionToolTip.m the whole text of a label which is cut off, shown over it while the pointer rests there: when it
                          opens and closes (the backends show it, backend/_crb_view.h); no toolkit header or type
    NSLayoutConstraint.m NSViewLayout.m NSStackView.m
                          layout: constraints, anchors and guides, the solver over a view tree (CRCassowary.h),
                          autoresizing, intrinsic and fitting sizes, the stack view (_CRViewLayout.h); no toolkit
                          header or type
    NSGraphicsContext.m NSColor.m NSBezierPath.m NSGradient.m NSAffineTransform.m NSFont.m NSStringDrawing.m
    _CRLayerPaint.m       drawing: graphics state, colours (the semantic ones made from the theme), paths, gradients,
                          transforms, fonts, strings and layer painting, through CG* and _crb_ functions (_CRDrawing.h);
                          no toolkit header or type
    NSColorPanel.m _CRColorPicker.m _CRColorModel.m _CREyedropper.m
                          the colour panel: the window and the colour wells it works for (_CRColorPanel.h), what is in it,
                          made of views which draw themselves, its numbers (RGB, HSB, hex, the basic colours), and the
                          picture of the eyedropper (a copy of the screen with the lens); no toolkit header or type
    _CRModernMenuLayout.m _CRModernMenuView.m
                          the look of the menus which ApeKitten draws itself: where everything is in a menu and in a menu
                          bar, scrolling, and the animation as functions of the time; the views which draw them from that,
                          in three styles (with a shadow, opaque for a system without transparent windows, or for a theme
                          with a high contrast). All sizes and colours are in _CRModernMenuMetrics.h, for the default size of a menu font: a menu with another
                          one (NSMenu.font) has them in proportion. The image of an item is shown unless
                          its preferredImageVisibility is Hidden: Automatic shows it, unlike macOS 27; no toolkit header
                          or type
    _CRModernMenuContrast.m
                          whether these menus take the colours of a theme with a high contrast, and which of them goes
                          where; the backend knows the theme (CRTheme.contrast in backend/_crb_theme.h: the contrast
                          themes of Windows, HighContrast of GTK 3); no toolkit header or type
    _CRModernMenuTracker.m _CRMenuAccessKeys.m
                          how these menus behave: the input of the pointer and of the keyboard goes in with its time, and
                          a delegate is told what to open, close and perform; the access keys, chosen from the titles.
                          No windows, no clock; no toolkit header or type
    _CRMenuAlternates.m   which menu items are alternates of the item before them, for all backends; no toolkit header or type
    _CRModernMenuController.m
                          connects these menus: the menu bar as a view in its window (NSWindow.m puts it above the
                          toolbar), the popup windows, the input (that of the view of an item, NSMenuItem.view, goes to
                          the view), the timer and what is performed; also runs a menu
                          without a bar; when a menu slides open and fades away (the view animates its visibleHeight, the
                          session the opacity of its windows); no toolkit header or type
    _CRModernMenuSearch.m the search field in the Help menu of these menus, the rows of that menu (its own or the results of
                          _CRMenuSearch.m), and which key is its shortcut; no toolkit header or type
    _CRModernMenuResult.m shows where the chosen result is: the menus down to its row, beside the menu with the field, and
                          an arrow at the row; no toolkit header or type
    _CRModernMenuReader.m what these menus tell a screen reader, over backend/_crb_accessible.h; no toolkit header or type
    _CRTextMenu.m         the menu of a text field or text view (cut, copy, paste) as one of these menus; context menus
                          are in NSMenu.m, the lists of pop-up buttons in NSPopUpButton.m, those of
                          combo boxes in NSTextField.m; no toolkit header or type
    _CRAboutCredits.m     the credits of the About panel, which the panels of the backends share, and the reader of
                          Credits.rtf; no toolkit header or type
    backend/              what shared code and a toolkit say to each other without toolkit types:
                          _crb_events.h (what the event code asks of the toolkit), CRKey.h (key codes, buttons),
                          _crb_layout.h (what the layout code asks of widgets: measure, place), CRViewPeer.h,
                          _crb_view.h (what the view code asks of a peer: create, parent, visibility, invalidate,
                          focus, point translation, drag and drop), CRWindowPeer.h, _crb_window.h (what the window
                          code asks: create, title, size, show and close, chrome, sheets, focus, pointer, cursor,
                          screens and scale), _crb_app.h (start the toolkit, the run loop, the About panel),
                          _crb_alert.h (show an alert, natively or in a sheet's window),
                          _crb_bitmap.h (the formats CGBitmapContextCreate takes),
                          _crb_drawing.h (painting beyond CG*; the smoothing flags of a graphics state,
                          _crb_textflags.h: text follows the system's smoothing setting under them), _crb_text.h
                          (fonts and text: layouts, and the single line run primitives
                          _crb_font_metrics / _crb_text_measure_run / _crb_text_draw_run for the shared layout of
                          attributed strings), _crb_theme.h (the
                          colours and font of the desktop's theme), _crb_control.h (the peers of the controls, the
                          Edit menu's actions on text, table cells), _crb_image.h (decode pictures, reach their pixels),
                          _crb_menu.h (show a context menu), _crb_status.h (the icons of status items), _crb_toolbar.h (the looks of the toolbar's widgets),
                          _crb_container.h (scroll view, what the split view asks of peers, tab view), _crb_popover.h
                          (the popup of a popover), _crb_popup.h (popup windows for menus), _crb_accessible.h (what these menus tell a
                          screen reader), _crb_textview.h (the multi line text widget),
                          _crb_pasteboard.h (the system's clipboard), _crb_panel.h (the file dialogs, the eyedropper),
                          _crb_workspace.h (open an address, show files in the file manager, move files to the trash),
                          _crb_animation.h (a call for each picture of a window)
    gtk/                  _cr_gtk.h (GTK3/GTK4 wrappers), _cr_backend.h (the per-backend interface), _cr_internal_gtk.h
                          (what the GTK files declare to each other and to the tests), CRPasteboard.m, CRPanels.m (the
                          file dialogs), CREyedropper.m (the eyedropper: X11 through the functions of _cr_x11.h, the
                          desktop portal on Wayland), CRWorkspace.m (opening addresses, the file manager over D-Bus, the
                          trash), CRTrashSystem.m (the system calls of the trash, mocked by the tests), CRStatus.m (no
                          status items), CREvents.m and
                          _cr_events_gtk.h (the GTK side of the events, the same for both versions), CRViewLayout.m
                          (the GTK side of the layout, also for both), CRView.m (the GTK side of the views: the peer,
                          the focus policy of widgets, painting entry points, also for both); CRCoreGraphics.m (CG* on Cairo), CRText.m (text
                          with Pango), CRTheme.m (the GTK theme), CRWindow.m (GtkWindow and its chrome), CRApp.m
                          (GTK start, default style, the GLib main loop, signals), CRAlert.m, CRAbout.m (the About
                          panel), CRControl.m (the peers of controls: font, buttons, slider, progress indicator,
                          separator, image view), CRTextField.m (labels, entries, search entries, table cell editing, edit actions),
                          CRImage.m (decoding with GdkPixbuf, pixels, GtkImage widgets of an NSImage), CRMenu.m (GMenu
                          from the menu model, the menu bar, context menus), CRToolbar.m (style classes and pictures of
                          the toolbar's widgets), CRContainer.m (GtkScrolledWindow, GtkNotebook, the split view's panes),
                          CRSegmented.m (linked toggle buttons, the color button), CRTextView.m (GtkTextView; undo and
                          redo on GTK4), CRPopover.m (GtkPopover), CRAnimation.m (the frame clock),
                          CRDebug.m (the widget tree dump)
    gtk3/                 CRViewWidget.m, CRInput.m (input router), CRDnd.m (drag and drop), CRPopup.m (popup windows),
                          CRExpansionTip.m (the whole text of a label over it), CRAccessible.m (the accessible object of a
                          menu's row); compiled for GTK=3
    gtk4/                 CRViewWidget.m, CRViewInput.m (per-view event controllers), CRViewDnd.m (drag and drop),
                          CRExpansionTip.m, CRPopup.m, CRAccessible.m (both stubs, docs/STUBS.md); compiled for GTK=4
    win32/                the Windows backend (docs/WINDOWS.md). Whole files under #ifdef _WIN32. C++ files for GDI+
                          and the system, with the C interface _cr_win32.h: CRGraphics.cpp (images and graphics
                          contexts), CRTextGDIPlus.cpp (text), CRThemeSystem.cpp (colours, dark mode, font); over it
                          CRCoreGraphics.m, CRImage.m, CRText.m, CRTheme.m. CRApp.m (event loop), CRWindow.m,
                          CRPaint.m (what of a window is painted again), CRView.m (windowless views), CRInput.m, CREvents.m, CRAlert.m (task dialog), with the
                          internal header _cr_win32_ui.h; the controls: CRNative.m (native child windows: hosting,
                          clipping, their background, fonts, messages), CRFocus.m (which of them Tab stops at, groups,
                          clicks which leave the focus), CRControl.m (buttons, popup, slider,
                          segmented, color well, progress indicator, separator, image view), CRTextField.m (labels and entries),
                          with _cr_win32_control.h; CRAccessibleName.c (the name of a control for assistive
                          technology, when it is not the text it draws, and the row of a menu), CRAccessible.m (what the
                          menus tell it); CRMenu.m (menu bar, context menus), CRStatus.m (status items, the icons
                          of the taskbar), CRPopup.m (popup windows), CRContainer.m (scroll view), CRPanels.m (file panels), CREyedropper.m,
                          CRShellDialogs.cpp (IFileDialog); CRWorkspace.m (opening, showing in Explorer),
                          CRShellOpenSystem.c (their system calls, mocked by the tests), CRShellTrash.cpp (the Recycle
                          Bin, IFileOperation), CRShellTrashSystem.cpp (its system calls, mocked by the tests);
                          CRPasteboard.m (the formats of the clipboard and of drags), CRClipboardSystem.c (the
                          clipboard's system calls, mocked by the tests), CRDrag.m (drag and drop), CRDragOLE.cpp
                          (its OLE objects); CRAnimation.m (a call for each picture of the compositor); app.manifest and app.rc, linked
                          into every program; CRActCtx.m and app_dll.rc (the same manifest in libapekitten.dll,
                          docs/WINDOWS.md); CRCxxRuntime.c (__cxa_pure_virtual for the C++ files, no C++ library)
examples/                 hello-alert, sine-wave, image-loader, kitchen-sink, modern-menu
tests/                    the suites (test_*.m, test_pdficon.c), gtk_test_helpers.h, gtk3_expected_failures.txt; for
                          Windows test_main_win32.m, test_win32_drawing.m, test_win32_window.m (windows, views, input,
                          alerts), test_win32_repaint.m (what of a window is painted again, with
                          win32/paint_compare.h; bench/paint_bench.m measures it), test_win32_controls.m, test_win32_containers.m (menus, toolbar, tables,
                          scrolling, panels), test_win32_dnd.m (pasteboard, drag and drop, with
                          win32/clipboard_mock.c), test_win32_samples.m (runs the built samples),
                          test_win32_session.m (the end of the user's session), test_win32_status.m (status items),
                          test_win32_popup.m (popup windows), test_win32_menus.m (modern menus of controls, texts and
                          status items, the search field), menu_events.h (the input of the tests of modern menus, on
                          both backends), win32/cairo.h (pixel access for shared
                          tests), win32/test_png.h and win32/capture_window.c (screenshots); test_win32_dll.m with
                          win32/dll_host.c and win32/dll_plugin.m (libapekitten.dll in a host with a plugin)
scripts/                  bootstrap-ubuntu.sh, xvfb-wm.sh (openbox display), test-hidpi.sh
docker/                   Dockerfile, dev.sh (container), test.sh (both backends)
build/gtk3, build/gtk4    output of the two builds, never shared
```

## Core Layers

1. **Objective-C Runtime (`runtime/`)**
   - Compiler: `clang` with `-fobjc-arc -fobjc-runtime=gnustep-2.0`.
   - Custom minimal runtime (`runtime/objc/objc.h`, `runtime/objc/runtime.h`, `runtime/objc_runtime.c`, `runtime/objc_msgSend_{aarch64,x86_64}.S`):
     - Class & non-fragile ivar resolution (`__objc_load`; on Windows it also pins the registering module, `runtime/objc_pin_win32.c`)
     - Dynamic dispatch (`objc_msgSend` on `aarch64` and `x86_64`, one assembly file each, picked by the target architecture; on `x86_64` also `objc_msgSend_stret` and `objc_msgSend_fpret`; `objc_msg_lookup_super`, and `objc_msgSendSuper` with `_stret` for callers without clang's lowering of `[super ...]`)
     - Small-object (tagged pointer) class registration (`objc_registerSmallObjectClass_np`)
     - ARC runtime (`objc_retain`, `objc_release`, `objc_storeStrong`, `objc_autoreleasePoolPush/Pop`, `.cxx_destruct`, zeroing `__weak` references, and retained/copied property accessors) backed by a thread-safe side table.

   - **Second runtime, `runtime-apple/`** (`make RUNTIME=apple`, default `RUNTIME=gnustep`): the same sources compiled with `clang -fobjc-runtime=macosx-10.12 -fno-constant-cfstrings -DCR_RUNTIME_APPLE=1` against a runtime for Apple's non-fragile ABI: clang emits the classes as static data in ELF sections, the runtime (`objc_runtime.c`, `objc_arc.c`, `objc_image_init.c`) realizes them at load. It reuses `runtime/objc_msgSend_*.S` (built with `-DOBJC_SUPER2` for `objc_msgSendSuper2`) and `runtime/dispatch_glib_bridge.c`. Output goes to `build/apple-gtk$(GTK)`. Under `CR_RUNTIME_APPLE` the header `NSString.h` declares `NSConstantString` with Apple's literal layout, `Foundation.m` has no tagged-pointer strings, and `NSCollections.m` defines `__NSArray0__` and `__NSDictionary0__`. See `runtime-apple/README.md`.

2. **Foundation (`ApeKitten/Foundation/`)**
   - Permissive, clean-room Foundation layer starting with `NSObject`, `NSString` class cluster (`_NSHeapString`, `NSConstantString`, `_NSTinyString` for `gnustep-2.0` tag-4 small ASCII strings), and `NSLog`.

3. **AppKit (`ApeKitten/AppKit/`)**
   - GTK + Cairo-backed AppKit layer (the descriptions below name the widget; the GTK4 names are given where they differ, see [GTK backends](#gtk-backends)):
     - `NSApplication` (`NSApp`, `NSApplicationDelegate`, `-run` -> `GMainLoop`)
     - `NSWindow` (`GtkWindow`) & `NSAlert` (modal `GtkWindow` + nested `GMainLoop`)
     - `NSView` (`GtkDrawingArea` draw func), custom Auto Layout container (a window-less `GtkContainer` with `get_preferred_*`/`size_allocate` on GTK3, a `GtkWidget` with `measure`/`size_allocate` on GTK4), `NSStackView` (a view whose arranged subviews are placed by Auto Layout constraints of its own, not a `GtkBox`), `NSControl`/`NSSlider` (`GtkScale`), `NSTextField`, `NSBox`, `NSImage`/`NSImageView`, `NSProgressIndicator`
     - `NSGraphicsContext`, `NSColor`, `NSBezierPath` drawing through CoreGraphics (Cairo on Linux) with AppKit bottom-left coordinate transform.

### GTK backends

The same AppKit sources build against GTK4 and GTK 3.24 or newer. `make GTK=3|4` selects one (default 3), defines `CR_GTK` as 3 or 4 and writes to `build/gtk3` or `build/gtk4`. An undefined `CR_GTK` counts as 3.

- `ApeKitten/AppKit/gtk/_cr_gtk.h` — the compatibility layer. Static inline wrappers for every GTK call which differs between the versions (containers, geometry, CSS, toplevels, menus, entries, dialogs). On GTK4 they forward 1:1 to the GTK4 call, on GTK3 they are a GTK 3.24 implementation. The files under `gtk/`, `gtk3/` and `gtk4/` include it instead of `<gtk/gtk.h>`; those in `gtk/`, compiled for both versions, contain no direct GTK calls which exist in only one version, except in `#if CR_GTK == 3` / `== 4` blocks. The shared AppKit files include no GTK header.
- `ApeKitten/AppKit/gtk/_cr_backend.h` — the functions which each backend implements in its own file (the widget behind an `NSView`, and the input hooks).
- `ApeKitten/AppKit/gtk4/` and `ApeKitten/AppKit/gtk3/` — the per-backend implementation files: `CRViewWidget.m` (the `NSView` container widget, `GtkWidget` with `measure`/`size_allocate` on GTK4, a window-less `GtkContainer` with `get_preferred_*`/`size_allocate`/`draw` on GTK3), on GTK3 `CRInput.m` (the input router) and `CRDnd.m` (drag and drop), on GTK4 `CRViewInput.m` (the event controllers of views) and `CRViewDnd.m` (drag and drop). Only the files of the selected backend are compiled.

Why GTK3 needs its own input path: a GTK3 widget without a native window (which a lightweight `NSView` is) never receives pointer events, and capture-phase key controllers only run on the top-level window. So on GTK3 each top-level window gets one input router: capture-phase controllers on the window find the `NSView` under the pointer with `-[NSView hitTest:]`, build the same `NSEvent` the GTK4 code builds, and dispatch it through the shared code. Native GTK widgets with their own window (buttons, entries, scales, the table list) keep their own events; the router only claims an event when a custom view is hit. GTK4 keeps its per-view event controllers.

Drag and drop on GTK3 (`gtk3/CRDnd.m`) is the same story: a window-less view cannot be a drop site, so the top-level window is one (`gtk_drag_dest_set` with motion tracking, installed with the router). The `drag-motion`, `drag-leave`, `drag-drop` and `drag-data-received` signals are mapped to `draggingEntered:`/`draggingUpdated:`/`draggingExited:`/`prepareForDragOperation:`/`performDragOperation:`/`concludeDragOperation:` of the view found with `hitTest:` (or its nearest superview which registered a type of the drag). A drag started with `-beginDraggingSessionWithItems:event:source:` is a `gtk_drag_begin_with_coordinates` on the top-level window from the motion event the router is handling; as on GTK4 it carries a marker, and the items stay on the drag pasteboard for the drop site of the same process. Files and text dragged in from other programs are put on the drag pasteboard as `public.file-url`, `NSFilenamesPboardType` (an archived array of paths) and `public.utf8-plain-text`.

The locale of the C library belongs to the program, as on macOS: `+[NSApplication sharedApplication]` keeps GTK from setting it, so a program which calls `setlocale` before (for example the user's locale with `LC_NUMERIC` "C") keeps what it chose. When the program has set none, the user's locale is set for GTK's own texts, file names and sorting, with `LC_NUMERIC` left at "C". Whatever it is, Foundation reads and writes numbers with a decimal point, as on macOS (`-doubleValue`, `NSScanner`, `NSNumberFormatter`, `+stringWithFormat:`, `-stringValue`, JSON): code of the library which needs `strtod` or `snprintf` for a number with a fraction uses `_CRPlatformStrtod` and `_CRPlatformSnprintf` (`_CRPlatform.h`).

Other differences:

- What shows outside of a view which does not clip (its subviews, the shadow of its layer) is in the clip of its widget on GTK3 (`gtk_widget_set_clip`), which GTK paints and invalidates; GTK4 finds it in what the widget recorded. What `-drawRect:` draws is cut off at the bounds of the view on both, and on Windows: how far it reaches is not known before it draws. On macOS it shows outside as well.
- Menu bars and context menus use `GtkMenuBar`/`GtkMenu` on GTK3 (no popover arrow), `GtkPopoverMenuBar`/`GtkPopoverMenu` on GTK4; `NSPopover` is a `GtkPopover` on both.
- File dialogs are `GtkFileChooserNative` on GTK3, `GtkFileDialog` on GTK4.
- A save panel adds the first allowed extension to a name which has none of them (`_CRSavedFileName`, all backends), as macOS does. Over GTK3's own dialog the panel asks before a file is replaced, about the one which is written, and the dialog stays open when the answer is no. GTK4's dialog and those of the desktop portal always ask themselves, about the name as it was typed (also when that file is not touched); if a file with the added extension exists, the panel asks after the dialog has closed, and shows it again when the answer is no. macOS also asks whether another extension than the allowed ones is meant; here the allowed one is added without a question, or the other one kept (`allowsOtherFileTypes`).
- A color well in a popover opens the colour panel, a window of its own. On GTK4 the popover, which holds the input grab, is out of the way until the panel is closed; on GTK3 it stays. The panel opens beside the popover, or beside the well (on X11; on Wayland the compositor chooses the place), and once the user has moved it, where it was left.
- The eyedropper of the colour panel is the same on both: on X11 a window over all screens with a copy of them, on a connection to the X server of its own; on Wayland (also under XWayland) the desktop portal's `PickColor`, with the desktop's own magnifier. Where the portal cannot pick colours the button is not there.
- A GTK3 event controller made with `gtk_*_controller_new (widget)` is owned by the caller: `_cr_gtk.h` keeps them in an array on the widget.
- The style sheet has GTK3 node names and properties under `#if CR_GTK == 3`.
- Windows which must not take the keys (a non-activating `NSPanel`, a window with `-canBecomeKeyWindow` NO, shown by `-orderFront:`, `-orderFrontRegardless` or `-makeKeyAndOrderFront:`) go through `_crb_window_present_inactive`: GTK3 clears "focus on map" and sets "keep above" for a floating panel, and `-canBecomeKeyWindow` NO also clears "accept focus" for good; GTK4 has neither, so on X11 the window's user time is set to 0 before it maps (the hint window managers use) and nothing is possible on Wayland, where the compositor decides. A floating panel is made transient for the window which has the keys, so that it stays over it (GTK4 cannot set "keep above"). `-ignoresMouseEvents` is stored only (no input region).
- Known limit on X11: the content of a window first opens lower than the origin it was given, by the height of the title bar. The window manager puts the outer top left there, and the height of the title bar is not known before the window is mapped.

State of GTK3: runs the sample apps and larger real-world applications, and passes the same test suites as GTK4 (`tests/gtk3_expected_failures.txt`, the list of tests which still wait for a missing part, is empty). The file dialogs are a first version. `make GTK=3 syntax3` compile-checks the GTK-using files against GTK3 without building.

### Icons of the program

ApeKitten has no icon files. It draws some icons itself in places where AppKit uses those of the system, and takes them
from the resources of the program (`+[NSImage imageNamed:]`, so a PDF, or a PNG), under these names:

| Name | Where | Size in points |
|---|---|---|
| `crSidebarTemplate` | the toolbar item which shows and hides the sidebar | 16 x 16 |
| `crSearchTemplate` | the magnifier in search fields (not with GTK 4, which keeps its own) and in the search of the Help menu | drawn at 12.5 and 10.5 |
| `crClearTemplate` | the button there which clears the text: a disc with the cross cut out | drawn at 13 and 12 |
| `crEyedropperTemplate` | the button of the colour panel which takes a colour from the screen | 16 x 16 |
| `crFolder` | the file type icon of a folder (`NSWorkspace`) | 28 x 28 |

Every other icon is missing too unless the program has a file of that name: there are no system images
(`NSImageNameAddTemplate` and the like can be provided under their names, such as `NSAddTemplate`) and no SF Symbols. In
the place of a missing icon is a face with crosses for eyes, always the same, 16 x 16 points, a template.

The templates fill their page and are drawn in the colour of their place. `crFolder` is in shades of grey, and gets the
accent colour: middle grey (`#808080`) becomes that colour, lighter shades are mixed with white and darker ones with
black. It follows a change of the theme. The icons which the tests use are in `tests/data/icons`.

## Examples and Tests

- `examples/` — Source-compatible macOS Objective-C apps (`hello-alert`, `sine-wave`, `image-loader`, `kitchen-sink`, `modern-menu`)
- `tests/` — Unit and GTK/Xvfb regression tests, run on both backends (`make test` for GTK3, `make GTK=4 test`, `make test-all`), and under a window manager (`make test-wm`), at scale 2 (`make test-hidpi`) and under sanitizers (`make test-pdf-asan`); the GTK3 widget tests allow for unfinished parts through an expected-failure list (empty now)

## Source Compatibility Principle

Application code (e.g., `examples/hello-alert/main.m`) uses standard macOS imports with no `#ifdef __linux__`:

```objc
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
```
