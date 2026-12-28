# Native Windows build

Status: the runtime, Foundation and these parts of the AppKit backend work, tested under Wine: drawing, text, images,
the theme, the application and its event loop, windows, views, input, alerts, controls, menus, toolbars, tables,
scroll views, the open, save, color and About panels, the pasteboard, and drag and drop. All examples (`hello-alert`,
`sine-wave`, `image-loader`, `kitchen-sink`) build and run. So do tab and text views, popovers, editing in table
cells, combo boxes, source lists, and opening URLs and showing files in Explorer (tested against a mock of the shell).

`-[NSWorkspace recycleURLs:completionHandler:]` moves to the Recycle Bin with `IFileOperation`, and leaves a file where
it cannot do that (network drives, paths of 260 characters or more). Wine cannot delete through `IFileOperation`, so it
reports an error there. The tests run it against a mock of the shell only; on Windows it has not been tried.

x86_64, clang from [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) (MinGW ABI), cross-compiled on macOS or
Linux without Docker. Libraries come from [MSYS2](https://www.msys2.org) ucrt64 packages.

```sh
scripts/setup-windows-cross.sh          # once: the toolchain, libraries and (macOS) Wine, into windows-cross/
make -f Makefile.windows test           # build and run the tests under wine (WINE=... to choose it)
make -f Makefile.windows test SUITE=win32_window,arc   # only these test suites
make -f Makefile.windows test ONLY=outline,table_      # only the tests whose name contains one of these
make -f Makefile.windows dll            # libapekitten.dll and its import library
make -f Makefile.windows samples        # the examples, into build/windows/bin
```

`SUITE=a,b` runs the named test suites (the names of the `run_<name>_tests` functions, for example `win32_window`; an
unknown name prints the valid ones) and `ONLY=x,y` the tests whose name contains one of the substrings; together they
select those tests of those suites. A scoped run says "scoped" in its summary line, and it fails if `ONLY` matches no
test. The tests are one program: a scoped run links all of it, and builds only what is out of date. The test program
takes the same as `--suite=` and `--only=`; the GTK test program (`tests/test_main.m`) takes `--only=` too.

A run which takes more than 10 seconds ends with its slowest suites and tests, and `build/windows/test-times.txt` has the
time of every test. `make test` stops the program after 20 minutes, so a new test should not wait longer than it has to:
`cr_test_pump_until_quiet()` (`tests/win32/quiet_pump.h`) runs the main loop until nothing is left to do, for a given
time at most. `_CRPlatformPumpMainLoop()` always takes the whole time: it is for a check that nothing happens later, and
for a wait which counts its steps.

To run a sample under Wine: `wine build/windows/bin/kitchen-sink.exe` (also the targets `hello-alert`, `sine-wave`,
`image-loader`, `kitchen-sink` and `modern-menu` build one each).

The `.exe` and the DLLs it needs are in `build/windows/bin/`; that folder can be copied to a Windows machine as it is.
Only Wine has been tried.

`make ... test` also writes `build/windows/drawing.png`, a sheet of what the drawing backend renders, and
screenshots into `SHOTS_DIR` (`build/windows`): `window.png`, a window of custom views, `containers.png`, a toolbar
and a table, and pictures of each sample's windows and dialogs (with the menu bar, which is outside the client area).
No file dialog is pictured, since it shows the folders of the machine. Under Wine a process cannot read another one's window, so the picture of a sample is taken by a
DLL which the test loads into it (`tests/win32/capture_window.c`). The tests show some windows briefly.
`image-loader` is tested with an HTTP server which the test runs on the local machine;
`CR_TEST_IMAGE_URL=https://...` also loads a picture from the network.

## libapekitten.dll

The runtime, Foundation and AppKit are one DLL, `build/windows/bin/libapekitten.dll`, with the import library
`build/windows/libapekitten.dll.a`. The samples link against it. A program, or a plugin DLL of a program which knows
nothing of ApeKitten, compiles its Objective-C with the flags of `OBJCFLAGS` in `Makefile.windows` and links the import
library (`CLIENT_LIBS`); the DLL and those next to it in `build/windows/bin` go where Windows finds them, for example
next to the `.exe`. There is one runtime in a process only this way: do not also link the object files statically into
a module of the same program.

Every symbol of ApeKitten is exported (about 3000; a DLL can have 65535), but not the constants of the Windows SDK
which come from `libuuid.a` and `libgdiplus.a`: `scripts/windows-excluded-symbols.sh` lists those during the build. A
static library which is added to `LIBS` belongs into `STATIC_LIBS` too. `make -f Makefile.windows check-exports`, part
of `test`, compares the exports with what the public headers declare (`scripts/check-windows-exports.py`). Another build
which links the DLL needs the same options of the linker as the rule in `Makefile.windows`; with `--gc-sections` and
without `-include:.objc_ctor` no class would be registered.

Rules:

- Load the first module which uses the DLL **on the UI thread**. The thread which loads libdispatch is that of its
  main queue.
- Load such a module while **no other thread runs Objective-C code**.
- A module (EXE or DLL) with Objective-C in it is **never unmapped**: the runtime pins it when it registers, as dylibs
  stay loaded on macOS. `FreeLibrary` succeeds and does nothing; loading it again gives the same module, with its
  static variables as they were, and `+load` does not run again. A plugin has to stop its own timers, observers and
  threads itself.
- `@selector(x)` of one module is **not equal** (`==`) to `@selector(x)` of another, nor to `sel_registerName("x")` or
  `NSSelectorFromString`. Compare selectors with `sel_isEqual` (`<objc/runtime.h>`), in the DLL's code too. This holds
  on Linux too (a plugin `.so` against `libapekitten`), and for every selector which comes from ApeKitten
  (`menuItem.action` in `validateMenuItem:`, `commandSelector` in `control:textView:doCommandBySelector:`,
  `respondsToSelector:`'s argument). `sel_isEqual` is valid on macOS as well. `scripts/check-selector-compare.sh DIR...`
  greps an application's sources for `==`/`!=` comparisons of selectors (exit 1 on a hit; `// check-selector-compare: ok`
  on a line excludes it). `make check-selectors` / `make -f Makefile.windows check-selectors` runs it over ApeKitten's
  own `ApeKitten/`, `examples/` and `tests/` plus a self-test (`scripts/test-check-selector-compare.sh`), and both
  `test` targets run that first. An application which builds on Windows or Linux should run it over its own sources in
  its CI.

### Manifest and DPI

- The controls and dialogs have the look of common controls 6 even when the `.exe` has no manifest: the DLL carries
  one (`app_dll.rc`) and makes it the activation context around the calls which need it (`CR_ACTCTX_SCOPE`,
  `CRActCtx.m`). New code which creates a system control or opens a system dialog has to do the same.
- **DPI awareness cannot come from a DLL.** The `.exe` has to declare per monitor awareness, version 2, in its manifest
  (`ApeKitten/AppKit/win32/app.manifest`; a program which links the DLL can take `app.rc` as the samples do), or call
  `SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)` before it makes a window. The DLL does
  not call it, since it changes the whole process. Without it Windows scales the windows as pictures.

### Test

`make -f Makefile.windows test` builds `dll-host.exe`, a plain C program without a manifest which links nothing of
ApeKitten, and `dll-plugin.dll` (`tests/win32/`), and runs the host from `test_dll_plugin_in_a_plain_host`: the plugin
subclasses a class of the DLL, adds a category, passes selectors to the DLL, shows a button and an alert, and is
unloaded and loaded again.

## Wine

A Wine unpacked into `windows-cross/wine-11.23/` (the macOS "Wine Devel" application under `root/`) is used when it is
there, with the prefix `windows-cross/wine-11.23/prefix`; otherwise the installed `wine` and its usual prefix. `WINE`
and `WINEPREFIX` override both. On macOS `scripts/setup-windows-cross.sh` installs that Wine (the pinned release of
Gcenx/macOS_Wine_builds, checked against its SHA-256; `--no-wine` leaves it out), so a fresh checkout tests with the
same Wine as everyone else; the prefix is made by the first test run. On Linux it installs none: the installed `wine`
runs the tests. Debugger, Mono and Gecko are switched off
(`WINEDLLOVERRIDES`).

Paths under Wine: the tests run with this folder as the working directory, and the build tree (`build/windows`) is in
it, so the relative paths of the program (`build/windows/bin/...`, the pictures) lead to it through the drive Z:. The
prefix of our own (inside `windows-cross/`) has Z: mapped to this folder and nothing else of the computer, and
`make -f Makefile.windows test` points Z: at the folder it runs in every time, so a copy of the checkout or a worktree
works with the prefix it brought, or a shared one, without a step by hand (do not run two checkouts on one prefix at
the same time: there is one Z:). A prefix of `WINEPREFIX`'s own is left as it is. The files which the tests write for
themselves are not under Z: but in `cr_test_scratch_dir()`, the temporary folder of the prefix (C:), so they do not
depend on the mapping.

What Wine's GDI+ lacks, and therefore is not tested (the backend asks for it the normal way and Windows provides it):

- trimming with an ellipsis: a text which is too long is cut off
- shaping and ordering of Arabic and Hebrew

## Drawing, text and images

- Shapes and images are GDI+ on top down 32 bit DIB sections, premultiplied ARGB. A `CGContextRef` and a `CGImageRef`
  are types of the backend's own.
- Text is GDI+ (`DrawString` and `MeasureString` with the typographic format). One point is one unit of the user space.
  One line per paragraph, no wrapping. GDI+ takes outline fonts only.
- Text smoothing follows the system's font smoothing setting (`SystemParametersInfo`: `SPI_GETFONTSMOOTHING`,
  `SPI_GETFONTSMOOTHINGTYPE`, `SPI_GETFONTSMOOTHINGCONTRAST`), read again on `WM_SETTINGCHANGE`: off is
  `SingleBitPerPixelGridFit`, standard is `AntiAliasGridFit`, ClearType is `ClearTypeGridFit` (the orientation is the
  system's). GDI+ draws ClearType only into a target without alpha: the back buffer of a window is one
  (`_cr_image_create_opaque`), and so is a `CGBitmapContextCreate` with `kCGImageAlphaNoneSkipFirst`; layers and
  bitmaps with alpha get grey smoothing, as on macOS. `CGContextSetShouldAntialias` and `SetAllowsAntialiasing` false
  turn the smoothing off for what is drawn with the state, `SetShouldSmoothFonts` and `SetAllowsFontSmoothing` false take
  ClearType down to grey (the subpixel positioning calls have no effect). Native controls use `DEFAULT_QUALITY` fonts,
  which follow the system by themselves. The GDI+ of Wine ignores the hint and draws every text in grey, so the
  tests (`tests/test_text_smoothing.m`) check on Wine the mode that was asked for (`_cr_win32_text_last_drawn`) and the
  pixels only where the GDI+ draws them differently.
- A region of GDI+ takes a pixel or leaves it. For a clip made from a path the region has every pixel which the path
  touches, and the state has a list of those it covers in part: they are kept before each drawing operation and mixed
  with the result after it. So an edge costs its own pixels only, and text under such a clip keeps ClearType. The
  rectangle of `CGContextClipToRect` with a fraction of a pixel is not smoothed.
- GDI+ has no square caps for dashes, and Wine's ignores the dash offset: a line with either is cut into its dashes
  first.
- Gradients do not use the brushes of GDI+: its path gradients have one point in the middle and no second circle. Linear
  and radial ones are computed for every pixel of the clip, with the results of CoreGraphics.
- The system colours have no dark variant, so the dark colours are fixed; the accent colour is that of the window
  manager. A window has to call `_CRWin32ThemeChanged()` when the system says its settings changed.
- There is no hit testing inside text; a caret position is the width of the prefix
  (`MeasureString`, trailing spaces included).

## Windows, views and input

- An `NSWindow` is one `HWND`. Views have no windows of their own: the view tree is painted into the window's back
  buffer (a DIB), which `WM_PAINT` copies to the screen. Native controls are child windows.
- Frames are in points; a point is `GetDpiForWindow / 96` pixels. The program is per monitor DPI aware (version 2),
  declared in `app.manifest`, which also asks for version 6 of the common controls. Every program has to link
  `app.rc` (`MANIFEST_OBJ` in the makefile); see "Manifest and DPI" above for a host which cannot.
- Layout runs from a posted message, and before anything which needs it (painting, hit testing).
- While a window is laid out or gets a size, each view is measured once for the same question (`_cr_measure_peer`). What
  changes the size a view asks for has to say so (`_cr_win32_schedule_layout`, `_cr_win32_control_changed`).
- The row views of a table in a scroll view are laid out by themselves (`_crb_view_set_layout_inside`): the table goes by
  its row model, not by these views. What asks for a layout inside of a row gets one of that row, a row which comes or
  goes one of the table, and neither lays out the window. A layout of the window leaves out the rows in which nothing has
  asked for one, as long as their size, the scale and the theme (`_cr_win32_layouts_changed`) stay the same.
- Only what has changed is painted into the back buffer again, and only that is copied to the screen (`CRPaint.m`). The
  window has a list of the places which are not right any more, in whole pixels. Everything which shows in such a place is
  painted there, from the back to the front, so views on top of each other, opacity and shadows come out as in a paint of
  the whole window. Every view knows where it was painted: whatever has another place or size, or shows more or less of
  itself, is found after a layout and before a paint. What changes the look of a view without that has to say so
  (`setNeedsDisplay:`, `_cr_win32_view_repaint`). `drawRect:` gets the part which is painted, and is called once for each
  place. The whole window is painted again (`_cr_win32_window_invalidate`) when it is shown, becomes active or inactive or
  gets another size or scale, when the theme changes, and always in a layered popup window.
- The tests compare a window which was painted in parts with the same one painted whole, pixel by pixel
  (`tests/win32/paint_compare.h`): a test of something which changes a view can do the same. `make -f Makefile.windows
  bench-paint` measures the time and the number of the pixels.
- A window is painted after its layout. Until then `WM_ERASEBKGND` shows the last picture where something was uncovered,
  and the background of the window where that has grown.
- The system can show the window at any moment, a child window as soon as it moves, and `WM_PAINT` comes last. So the screen
  has to go from one whole picture to the next (`_cr_window_show_layout`). A layout which changes native controls paints the
  window at once, the back buffer first. When controls come or go they do it with `SWP_NOREDRAW`, and one copy puts the
  picture with them (`WM_PRINT`) on the screen. A control which is taken out of a shown window, or hidden, stays until that
  layout (`_cr_win32_view_leave_native`). A window which gets another size from the program is laid out and painted for it
  before `SetWindowPos` (`_cr_window_resize`).
- A new content view which needs more room makes the window larger with the next layout, as in AppKit, not at once.
- Input goes through the same dispatch as on Linux. A primary click gives the focus to a view which accepts it, and
  Tab moves it. Tab also stops at buttons and other controls which are pressed (on macOS only with "Keyboard
  navigation"), but a click on one of them leaves the focus where it is (`CRFocus.m`).
- An alert is a task dialog (`TaskDialogIndirect`), without a close button, as on macOS. An alert which is a sheet runs as
  a modal dialog over its window.
- A sheet is an owned window over a disabled owner.
- Dead keys and input methods are not supported in views yet. `NSScreen.screens` lists every monitor, the primary one
  first, with its work area (without the task bar) as `visibleFrame`.
- View controllers are told of their views appearing and disappearing, and windows of their occlusion state, when a
  window is shown, hidden or minimized. Whether other windows cover one is not known.
- When the user's session is about to end (`WM_QUERYENDSESSION`), a delegate which has
  `applicationReasonToRefuseSessionEnd:` (an extension) can refuse with a text, which Windows shows on its own screen
  (`ShutdownBlockReasonCreate`); the user can end the session there all the same. The delegate is asked again twice a
  second, and the text goes away as soon as it has no reason any more. An end which
  cannot be refused (`ENDSESSION_CRITICAL`) does not ask. Without the method the session may end.
- At the end of the user's session (`WM_ENDSESSION`) the application terminates before the message is answered, since
  Windows may end the process right after it: a delegate which answers `NSTerminateLater` has 4 seconds for its reply.
  `applicationWillTerminate:` is sent in any case, also after `NSTerminateCancel` (the session ends all the same), and
  the user defaults are on the disk then. A program has to save what it wants to keep there, not after `-run` returns.
  Alerts, file panels and modal sessions are not shown any more: they return as if nobody had answered.

## Controls

- Push buttons, check boxes, radio buttons, entries, popups, sliders and progress bars are the system's controls
  (`BUTTON`, `EDIT`, `COMBOBOX`, trackbar, `PROGRESS_CLASS`). They are moved, resized and clipped after layout, and wait in a hidden window while their
  view is in no window, keeping their state.
- Buttons with an image, round or without a border, the segments of a segmented control and the color well are owner
  drawn `BUTTON`s. Labels, separators, the spinner (also as a ring which shows a value) and image views are painted
  into the back buffer.
- The segments of a segmented control are drawn as macOS draws it: rounded (6 pt) at the ends of the row, a fill of the
  text colour at 8 %, thin separators between the segments; only `NSSegmentStyleSmallSquare` keeps a square frame.
  Push buttons and pop-up buttons with a title keep the square look of the system's controls.
- A search field is an `EDIT` whose frame is its non-client area, painted over what is behind it: a rounded rectangle
  (7 pt), a magnifier, and a clear button while there is text.
- As in AppKit a view cuts off what is in it, and the shadow of its layer, only with `clipsToBounds` (or
  `masksToBounds` of its layer); the panes of a split view and what a scroll view shows are always cut off. A native
  control is clipped by those ancestors only on an edge they cut by more than `-clipTolerance` points (a pop-up button, which the system makes taller than the 21 pt
  frame it is given, is not cut at the top and bottom by a container of 20 pt).
- Behind a native control its parent's back buffer is used as the background brush; the control is repainted when
  what is behind it changes. What a view paints over a native control is hidden by the control.
- Native controls draw their own text (with GDI). A check box title which does not fit breaks into lines
  (`BS_MULTILINE`) where the frame holds them, else it ends with an ellipsis. A label's text is GDI+, as all other
  drawn text.
- The system's controls have no documented dark look. In the dark theme push buttons, check boxes, radio buttons, combo
  boxes, tabs, trackbars and progress bars are painted here from the state they tell (`CRDarkControls.m`); their
  behaviour stays the control's own. Lists of combo boxes and tool tips get the look `DarkMode_Explorer` from
  `SetWindowTheme` (a documented function, but a name which Microsoft does not document; without it they stay light).
  In the light theme nothing of this is done, and none with a high contrast scheme, whose colours the controls know
  (`_cr_win32_dark_controls`). The controls of the system's find dialog are painted in the same way, from its hook
  procedure (`FR_ENABLEHOOK`). Menus, alerts and the file dialog stay light: there is no documented way for them.
- The color well opens the library's color panel (see below). An entry's undo and redo are those of every backend
  (the window's undo manager, `NSTextField.m`); the `EDIT`'s own undo is not used. Owner drawn buttons with a frame,
  segments and the color well are lit under the pointer, as the system's buttons are.

## Menus and toolbars

- Menus are the system's (`HMENU`). A menu is filled and validated when it opens. The menu bar is outside the client
  area: setting it keeps the size of the client area.
- The modern menus (`CRModernMenu.h`) are views. Their bar is a part of the client area, above the toolbar, and the window
  has no `HMENU` then. Their popup windows (`CRPopup.m`) are never activated: the owner keeps the active title bar, the
  keyboard focus and the mouse capture, and what comes to it goes to the menus. Transparent ones are layered windows
  (`UpdateLayeredWindow`), so the system shows no child window in them: a text field is painted into their picture. It does
  not get the focus in either kind: its caret and its selection are drawn by ApeKitten, and the mouse selects without its
  `EDIT`. An input method works for the window which has the focus, so its messages (`WM_IME_…`) are taken there: what is
  composed is drawn in the field, without the marks of its clauses, and the windows of the input method are told the place
  of the caret. It cannot convert text again which is in the field already. In a menu without a field the input method is
  off, so that letters choose rows.
- The modern list of a pop-up button or of an `NSComboBox` opens instead of that of the system's combo box, which still has
  the items and the choice. The menu of a text has ApeKitten's own names of the commands: Windows gives a program no names
  for those of an `EDIT`. The menu of a status item belongs to a window which is not to be seen and is the active one
  meanwhile, as the system asks for with such menus; it opens beside the icon (`Shell_NotifyIconGetRect`), not at the pointer.
- While a contrast theme is on (`SPI_GETHIGHCONTRAST`), the modern menus have the system's colours (`GetSysColor`), square
  corners, a border of 2 and no shadow, whatever the program asks for. A menu which is open when such a theme is switched on
  or off is closed; from one contrast theme to another it only changes its colours.
- Modifiers are not mapped: Control is Ctrl, Command is the Windows key, and key equivalents are matched literally (a
  program that wants Ctrl+W gives its item the Control mask; the menus show Ctrl+ and Win+). Key equivalents go through the dispatch which Linux uses too (no accelerator table); the menus
  show them. With Control held, a layout of another script (Cyrillic, Greek) gives the item with its own letter, else
  the one with the Latin key of that place; with the Windows key only the latter, as Command does on macOS. Typing is
  the layout's.
- Hide minimizes the program's windows (the taskbar restores them), Hide Others those of other programs, and Bring All
  to Front raises the program's. Undo and Redo go to the window's undo manager when no view answers them.
- There is no Dock: `applicationDockMenu:` and `applicationShouldHandleReopen:hasVisibleWindows:` are never sent.
  Files named on the command line go to `application:openFiles:` (or `openFile:`) at launch.
- Status items (`NSStatusItem`, `CRStatus.m`) are icons in the notification area of the taskbar. The clicks differ from
  macOS on purpose, where a click opens the item's menu: here the secondary click opens the menu, as users of Windows
  expect, and a click sends the action of `item.button` (without an action it opens the menu as well). A double click
  counts as one. The middle button sends the action too, if `[item.button sendActionOn:]` asks for
  `NSEventMaskOtherMouseUp`; `NSApp.currentEvent` tells the two apart. The wheel is not reported by the system. A button
  without an image shows the icon of the program. `item.visible` is YES only while the taskbar really has the icon, which
  comes back by itself when Explorer starts again. During a modal session or an alert a click brings that window forward.
- The tests set their own keyboard layout (`_cr_win32_layout_translate`), so the computer's does not matter to them.
- A toolbar is a row of views under the menu bar. Its buttons are owner drawn `BUTTON`s, with the picture above the
  label. Items do not stretch.

## Tables and scroll views

- The rows of a table are views painted into the window's back buffer, so a cell can be any view. The header is a
  view too, in a clip view of its own at the top of the scroll view.
- Cells with an editable text field are edited in place, and a source list has its look: both are in the shared code, as
  the rest of a table is.
- A scroll moves the pixels of the content inside of the back buffer and paints only what came into sight
  (`_cr_win32_viewport_scrolled` in `CRPaint.m`). What lies over the content, or did not move along with it (the header of
  a table, a pinned view), is painted again where it is and where its pixels were moved to. So is what was dirty before.
  The visible part of the content is painted as a whole instead when the pixels cannot be moved: what is behind the content
  is not of one colour (that is looked at in the picture when it is painted), a view around it is faded, or its border or
  round corners reach into the content, the step is not a whole number of pixels (a step of 1 point at 125 %), or the jump is
  larger than what shows. A document which draws something at a fixed place of what shows has to say
  `setNeedsDisplay:` after a scroll, as with the other toolkits.
- A scroll view moves its content under a viewport and has the system's scroll bars, which take room of their own.
  They, and those of text views, get the look `Explorer` from `SetWindowTheme`, in the dark theme `DarkMode_Explorer`
  (`_cr_win32_give_scroller_look`); with a high contrast scheme they keep the usual one.
  The wheel scrolls three lines a notch. The vertical one begins below the header of a table; the header's strip is
  painted on over it.

## Panels and pasteboard

- The open and save panels are `IFileDialog`; the paths they return have forward slashes. When the save dialog is about to
  close (`IFileDialogEvents`), the panel works out the name with the allowed extension and asks before it replaces a file;
  the dialog stays open when the answer is no.
- The color panel is the library's own window (`NSColorPanel.m`, `_CRColorPicker.m`). It is owned by the window of the
  color well it was opened from, so it stays above that one, and it takes the keys, but it is not modal. A transient
  popover stays open while the panel is used. It opens beside that popover, or beside the well, and where the user moved
  it once that was done.
- The eyedropper of the color panel is a topmost window over all screens with a copy of what was on them, over which the
  lens moves (`win32/CREyedropper.m`, `_CREyedropper.m`). Its places are pixels, and the lens has the scale of the monitor
  it is on. A right click, Escape and the loss of the activation cancel it.
- The general pasteboard is the system's clipboard. A format of the library's own holds all items and types, between
  programs which use it; other programs get the text (`CF_UNICODETEXT`) and the files of file URLs (`CF_HDROP`), and
  theirs are read the same way. Pictures and rich text are not exchanged. Named pasteboards stay in the program.
- Wine's clipboard is that of the computer it runs on: the tests replace the clipboard calls
  (`tests/win32/clipboard_mock.c`).

## Drag and drop

- OLE drag and drop (`CRDrag.m`, `CRDragOLE.cpp`). Every window is a drop target; drags of views, table and outline
  rows within the program, and files and text from other programs, reach the views which registered their types.
- Alt or Control copy, Shift or the Windows key is Command (generic).
- Files and text which are dragged out of the program are offered for copying or linking only, and a drop of another
  program's drag is never answered with a move, so that no program deletes the user's files.
- The tests call the drop target themselves and replace `DoDragDrop` (`_cr_win32_drag_loop`): a drag with the pointer,
  to and from other programs, has not been tried.
- The About panel is a window of static controls and a read only rich edit control (`msftedit.dll`, loaded when the
  panel is first shown) for the credits. Its icon is that of the program's file; without one there is none.

## C++

Classes of GDI+ and the COM file dialog are used from C++ files which offer a C interface (`ApeKitten/AppKit/win32/_cr_win32.h`). C++14
without exceptions, RTTI and thread safe statics; no C++ library is linked. A build which collects `*.{c,m}` has to add
these `*.cpp` files (`CRGraphics`, `CRTextGDIPlus`, `CRThemeSystem`, `CRShellDialogs`, `CRShellTrash`,
`CRShellTrashSystem`, `CRDragOLE`) and link `gdiplus`, `gdi32`,
`dwmapi`, `advapi32`, `ole32`, `uuid`, `user32`, `comctl32`, `uxtheme`, `comdlg32` and `shcore`. The one function of a C++
runtime which these files can need is `__cxa_pure_virtual` (the vtable of an abstract COM interface refers to it when
its constructor is not inlined, as at `-O0`): `CRCxxRuntime.c` has it, so any optimization level links.

## What differs from Linux

| Part | Linux | Windows |
|---|---|---|
| Main loop, timers | GLib | Win32 messages and thread timers |
| Main queue of libdispatch | `runtime/dispatch_glib_bridge.c` | `runtime/dispatch_win32_bridge.c` |
| Files, folders, HTTP | `ApeKitten/Foundation/posix/` (libcurl) | `ApeKitten/Foundation/win32/` (WinHTTP) |
| `objc_msgSend` | System V | Win64, in the same `objc_msgSend_x86_64.S` |

## Things to keep in mind

- `long` is 32 bit. The compiler emits class structures with `long` fields, and `NSInteger` is `intptr_t`.
- There are no weak symbols: use a function pointer which the other part sets.
- libdispatch's headers are written for Microsoft's C library; `runtime/win32/include` stands in front of them.
- Objective-C exceptions are off (`-fno-exceptions`).
- A file which belongs to one system is empty on the other (`#ifdef _WIN32`), so a build system may compile all.
- The classes of blocks come from a DLL: `_NSConcreteGlobalBlock` and `_NSConcreteStackBlock` mean the entry of the
  import table in a file which does not declare them `dllimport`, and the array itself in one which does. The runtime
  accepts both as the class of a block.
