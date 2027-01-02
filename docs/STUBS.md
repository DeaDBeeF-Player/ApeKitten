# Stubs

Some classes and methods exist in ApeKitten only so that a program written against AppKit compiles with AppKit's
signatures and finds the classes it expects. Where ApeKitten does not do (all of) what AppKit does, the code says so:
a comment `APEKITTEN STUB: <what is missing>` at the declaration (header) and at the implementation. This file is the
one list of them. A test (`textsignatures`, `test_every_stub_marker_is_listed_in_stubs_md`) fails when a source file
under `ApeKitten/AppKit/` holds the marker and is not named here, or when a file named here holds none. Keep both in
step: when a stub gets a real implementation, remove its marker; when the last marker of a file goes, remove the file
from this list.

## Text and cells

### `ApeKitten/AppKit/NSText.h`, `ApeKitten/AppKit/NSText.m`: `NSText`

AppKit's `NSText` is the superclass of `NSTextView` (`NSTextView : NSText : NSView`). Here an `NSText` which is not an
`NSTextView` keeps the values it is given and shows nothing.

- Works for every `NSText`: `string`, `selectedRange` (clamped to the string), `replaceCharactersInRange:withString:`,
  `selectAll:` (sets the selection), `delegate`, `editable`, `selectable`, `richText` / `importsGraphics` (as AppKit,
  one switches the other), `fieldEditor`, `usesFontPanel`, `drawsBackground`, `backgroundColor`, `font`, `textColor`,
  `alignment` (`alignLeft:`, `alignRight:`, `alignCenter:` set it), `maxSize`, `minSize`, the resizable flags.
- `NSTextView` overrides what its widget backs: `string`, `selectedRange`, `font`, `textColor`, `backgroundColor`,
  `drawsBackground`, `editable`, `selectable`, `scrollRangeToVisible:`, `selectAll:`, `cut:`, `copy:`, `paste:`,
  `delete:`. The properties it does not override (`alignment`, `maxSize`, `minSize`, `fieldEditor`, `delegate`, ...) are
  the stubs' storage and change nothing on screen.
- Stubs (do nothing): `sizeToFit`, `rulerVisible` (always NO), `changeFont:`, `copyFont:`, `pasteFont:`, `copyRuler:`,
  `pasteRuler:`, `toggleRuler:`, `underline:`, `subscript:`, `superscript:`, `unscript:`, `checkSpelling:`,
  `showGuessPanel:`; in a plain `NSText` also `scrollRangeToVisible:`, `cut:`, `copy:`, `paste:`, `delete:`.
- Not declared at all: the RTF methods (`RTFFromRange:`, `replaceCharactersInRange:withRTF:`, `writeRTFDToFile:...`),
  `setTextColor:range:`, `setFont:range:`, `baseWritingDirection`, `NSChangeSpelling` and `NSIgnoreMisspelledWords`.
- `NSTextDidBeginEditingNotification`, `NSTextDidEndEditingNotification` and `NSTextDidChangeNotification` exist as
  names; nothing posts them (text fields post the `NSControlText...` ones).

### `ApeKitten/AppKit/NSCell.h`, `ApeKitten/AppKit/NSCell.m`: `NSCell`, `NSActionCell`

`NSCell` is a holder of settings; the control draws and edits. The cell of a control is not a copy: font, formatter,
string value, object value, alignment, line break mode, control size, enabled, editable, selectable and single line
mode are the control's; a cell which has no control (the data cell of a table column, one made by a program) keeps them
itself, and gives them to the control it is set on (`-[NSControl setCell:]`: font and formatter).
`controlView` is set for the cell of a control. `wraps`, `scrollable`, `backgroundStyle`, `truncatesLastVisibleLine`,
`sendsActionOnEndEditing` are kept by the cell (`sendsActionOnEndEditing` is what the text field reads: one source).

- `NSCell` in AppKit has much more (drawing, `initTextCell:`, `initImageCell:`, `state`, `menu`, `title`, hit testing,
  `trackMouse:...`, ...): none of it exists.
- `accessibilityLabel`, `accessibilityElement` are only kept (NO until it is set): assistive technology is told nothing of
  them. The title of a check box or radio button is its name, also with `imagePosition = NSImageOnly`.
- `NSActionCell`: `target` and `action` are the control's when it has one; `tag` is the cell's own.
- `lineBreakMode` and `controlSize` are `NSUInteger` (AppKit: `NSLineBreakMode`, `NSControlSize`), as the control's.

### `ApeKitten/AppKit/NSAppKitCompat.h`: `NSTextFieldCell`, `NSTextFieldDelegate`

- `NSTextFieldCell : NSActionCell`: `initTextCell:`, `backgroundColor`, `drawsBackground`, `textColor`,
  `placeholderString` are the text field's (kept by a cell without a field); `placeholderAttributedString` and
  `bezelStyle` are only kept, `setUpFieldEditorAttributes:` returns its argument, `allowedInputSourceLocales` and
  `setWantsNotificationForMarkedText:` do not exist.
- `NSSearchFieldCell` has `cancelButtonCell` declared and no behaviour.
- `NSTextFieldDelegate` (through `NSControlTextEditingDelegate`, `NSControl.h`): `controlTextDidBeginEditing:`,
  `controlTextDidChange:`, `controlTextDidEndEditing:`, `control:textShouldBeginEditing:`,
  `control:textShouldEndEditing:`, `control:isValidObject:`, `control:textView:doCommandBySelector:` are called.
  `control:didFailToFormatString:`, `control:didFailToValidatePartialString:` and
  `control:textView:completions:forPartialWordRange:indexOfSelectedItem:` are declared and never called. The two
  candidate methods of `NSTextFieldDelegate` (`textField:textView:candidatesForSelectedRange:`,
  `textField:textView:candidates:forSelectedRange:`) are not declared.

### `ApeKitten/AppKit/NSControl.h`: `cell`, `cellClass`

`-[NSControl cell]` is made when asked for from `+cellClass`: `NSTextFieldCell` for `NSTextField` (`NSSearchFieldCell` for
`NSSearchField`); every other control has `cellClass == nil` and no cell (AppKit has `NSButtonCell`, `NSSliderCell`,
and so on: none of them exists). `selectedCell`, `selectedTag`, `updateCell:`, `drawCell:` and the other cell
methods of `NSControl` do not exist.

### `ApeKitten/AppKit/NSTableView.h`: delegate editing methods

`NSTableViewDelegate` is an `NSControlTextEditingDelegate` as in AppKit. For the cells of a table without views the table
is the control: `control:isValidObject:`, `control:textShouldEndEditing:`, `control:textView:doCommandBySelector:`
and the three `controlText...` notifications reach its delegate; `control:textShouldBeginEditing:`,
`control:didFailToFormatString:`, `control:didFailToValidatePartialString:` and `control:textView:completions:...` are
never called there. `tableView:willDisplayCell:forTableColumn:row:` gets the `NSTextFieldCell` of the text field which
shows the value (nothing else of the cell machinery of `NSTableColumn` is used: `dataCell` is a plain `NSCell`).

### `ApeKitten/AppKit/NSTableView.h`, `ApeKitten/AppKit/NSOutlineView.m`: `autoresizesOutlineColumn`

`-[NSOutlineView autoresizesOutlineColumn]` is YES by default, as in AppKit, and keeps what it is set to; it has no
effect: the outline column keeps its width when items expand or collapse, as AppKit does with the property NO.

### `ApeKitten/AppKit/NSStatusBar.h`, `ApeKitten/AppKit/NSStatusBar.m`: `NSStatusItem` on Linux

Status items are the icons of the taskbar on Windows (`docs/WINDOWS.md`). On Linux they can be made and set up, but none
is ever shown: `visible` answers NO (`gtk/CRStatus.m`). On both, `length`, the title of the button (but as the tool tip)
and the button's other looks have no effect, and `behavior` and `autosaveName` are not declared.

### `ApeKitten/AppKit/NSWindow.h`, `gtk/CRWindow.m`: `maxSize`, `contentMaxSize` with GTK 4

GTK 4 has no largest size of a window, and gives a program no way to tell the window manager one. The user can make such a
window larger, by dragging its edge and by maximizing it. `zoom:` and a saved frame keep to the largest size, as with
GTK 3 and on Windows, where the user is limited too. With GTK 3 a window manager may ignore the limit.

With all toolkits: the title bar is not in the frame, so it is not in the largest size either. On Windows a
`windowWillResize:toSize:` cannot answer with more than the largest size (AppKit takes the answer). With GTK the least size
makes a smaller window larger at once (AppKit waits for the user to resize it).

### `ApeKitten/AppKit/NSWindow.h`: `hidesOnDeactivate`

The property is stored, with AppKit's defaults (YES for a panel, NO for a window, a non-activating panel and the file
panels), and has no effect with any backend. This is on purpose: programs on Linux and Windows desktops keep their panels
on the screen while another program is the active one.

### `ApeKitten/AppKit/NSAnimationContext.h`: `NSAnimationContext`, `animator`

- Works: groups, also nested ones (`beginGrouping`, `endGrouping`, `runAnimationGroup:`), `duration`, `timingFunction`,
  `completionHandler`; the `animator` of a view or a window with a `CABasicAnimation` for the property (`animations`,
  `animationForKey:`, `+defaultAnimationForKey:`), for properties which are a `CGFloat`, a `float`, a point, a size or a
  rectangle.
- By default `alphaValue` and `frame` of a window, `frame`, `frameOrigin` and `frameSize` of a view and the `constant` of a
  constraint are animated (AppKit: also `bounds`, `hidden` and more). The opacity shows where the desktop blends windows:
  not on X11 without a compositing manager.
  Everything else which is set through an animator is set at once.
- A property which is set without the animator while it is on its way stays as it was set, and its animation ends. In AppKit
  the animation of a window's frame goes on and overwrites it.
- When animations are off (`gtk-enable-animations`, on Windows "Show animations"), the properties are set at once; the
  completion comes later all the same.
- A group in which nothing is animated calls its completion at its end, inside of `endGrouping` or `runAnimationGroup:`.
  AppKit calls it later, from the run loop. (With a duration of 0 the completion of an animated property comes later here
  too.)
- `allowsImplicitAnimation` is only kept: what `layoutSubtreeIfNeeded` changes in such a group is not animated. Outside of
  a group `currentContext` is one object for the whole program, which
  keeps what is set to it (AppKit has one for each turn of the run loop).
- `ApeKitten/QuartzCore/CAAnimation.h`: animations describe what an animator does. `-[CALayer addAnimation:forKey:]` does not
  exist, nor do `CAKeyframeAnimation`, `CASpringAnimation`, `CAAnimationGroup`, `CATransition`, the delegate and the
  properties of `CAMediaTiming` but `duration`; `toValue` is only kept.

### `ApeKitten/AppKit/NSWindow.h`, `NSView.h`: animated frames

Measured with macOS 27: `-animationResizeTime:` is about `0.2414 * log(1 + change / 100)` seconds, at most 0.35, for the
largest change of the four numbers of the frame (100: 0.167, 300: 0.335). `setFrame:display:animate:` calls
`setFrame:display:` with whole points about 60 times a second, along half a cosine wave. The numbers and the curve are the
same here.

- `setFrame:display:animate:` returns at once, and the steps come from the main loop. AppKit returns after the last step
  and runs neither timers nor the main queue until then; a toolkit does not resize a window without its main loop. So
  `frame` is still the old one right after the call, and `animator.frame` is the one it goes to.
- Whatever else changes the window on the way (another frame, `setContentSize:`, `center`, `zoom:`, full screen,
  `miniaturize:`, `orderOut:`, `close`) ends the animation first, at its end or with the new frame. AppKit goes on.
- A window which is not on the screen gets its frame at once. In AppKit its `animator` animates it all the same.
- `windowWillStartLiveResize:` and `windowDidEndLiveResize:` are not sent (AppKit sends one of each).
- On Wayland the window's place is not the program's: only the size is animated, and the top left corner stays.
- A page which does not fit into the window while that grows or shrinks is cut at the bottom and on the right, and is not
  laid out smaller than it can be.
- The frame of a view goes step by step, with a notification and a layout for each step. In AppKit `frame` has its last
  value at once, and only the picture moves. A view which is taken out of its parent has its last frame then.

### `ApeKitten/AppKit/NSSplitViewController.m`: the item of a split view slides

Measured with macOS 27: `collapsed` of the item has the animation `CABasicAnimation`, 0.25 seconds, slow at both ends, which
`toggleSidebar:` and the item's `animator` use. `collapsed` has the new value at once, `isSubviewCollapsed:` only at the end
of the way out. The pane keeps its width and moves over the edge, what is in it is not laid out anew. The same here.

- The other panes get their room step by step, each step with a layout and `splitViewDidResizeSubviews:`. In whole points.
- A pane between two others is hidden and shown at once.
- What the split view saves (`autosaveName`) is the state at the end, as soon as the pane begins to move. AppKit saves it
  at the end. The format is the library's own: the sizes, and which items are collapsed.
- Another toggle on the way turns it back from where it is, in the whole time. A press on a divider, or a divider which
  the program places, ends the way first. A window which is not on the screen, or a divider which is being dragged: at once.
- The toolbar does not follow: `NSTrackingSeparatorToolbarItem` does nothing here.
- `toggleSidebar:` takes the first item which can collapse. AppKit takes only one with the behavior of a sidebar.

### `gtk4/CRPopup.m`: popup windows

The windows for menus made of views (`_CRPopupWindow.h`, internal) exist with GTK 3 and on Windows. With GTK 4
`+[_CRPopupSession isAvailable]` answers NO, and no session can be begun. So there `CRModernMenusInUse()` of
`CRModernMenu.h` answers NO, and a program shows the menus of the toolkit.

On Windows the menu bar, context menus, the lists of pop-up buttons and combo boxes and the menus of text fields, text views
and status items are modern ones. The menus in the system's own dialogs stay the system's.

The search field in a modern menu has no menu of its own with any backend: one menu is open at a time.

A modern menu fades in and out only where its window can be transparent (not on X11 without a compositing manager). On Wayland one
which fades is gone at once when another menu opens, as a new popup needs the topmost one as its parent there. The menus of a
search result come and go at once everywhere.

`_crb_popup_can_lie_over` answers NO with GTK 4: a chosen result of the search in the Help menu wouldn't open the menus it is
in, and there would be no arrow at its row (`_CRModernMenuResult.h`). With GTK 3 and on Windows these menus and the arrow are
shown in one popup over the others, which Wayland needs.

With any backend the modern list of a combo box doesn't follow items which the program changes while it is open.

With GTK 3 the menu bar, context menus, the lists of pop-up buttons and combo boxes and the menus of text fields and text
views are modern ones. The toolkit's own dialogs (file panels, the About panel) keep its menus, and so does a window which
waits for a sheet or a modal session, if the program opens a menu over it. The lists of pop-up buttons don't show submenus,
as before.

### `ApeKitten/AppKit/NSMenu.h`, `_CRMenuBarVisibility.m`: `menuBarVisible`

AppKit hides the menu bar of the screen. Here it is that of the window which has the main menu: the views get its room, and the
frame of the window stays. Alt pressed and released alone, or F10, shows it until the user has left it; so does Control+Shift+/,
the search in the Help menu. `menuBarVisible` is NO all the time. A window which has just the least height for its content gets
higher when the bar is shown.
With GTK 4 the first menu of the bar opens at once then, and the bar hides when its menus are closed. (The bar can't be entered
without a menu there from outside of GTK.)

### `ApeKitten/AppKit/NSMenu.h`, `ApeKitten/AppKit/NSMenu.m`: `NSMenuItem.view`, `highlighted`, `cancelTracking`

Only the menus which ApeKitten draws itself show the view of an item. The menus of the toolkits and of Windows (always with
GTK 4 and on Windows, with GTK 3 when the modern menus are switched off) show the title of the item in its place, and perform
its action; an item with a view should have both. There `highlighted` is always NO, and `-[NSMenu cancelTracking]` and
`-cancelTrackingWithoutAnimation` do nothing. A copy of an item has no view (AppKit archives and unarchives it), and a view
which gets another height while its menu is open gets the row for it at the next opening.

### `ApeKitten/AppKit/NSEvent.h`: `contextMenuKeyDown:`, `showContextMenuForSelection:`

AppKit (macOS 15) opens the context menu of the focused view for a hotkey of the system, Control+Return, which the user can
change. Here the keys are Shift+F10 and the Menu key (`NSMenuFunctionKey` as a key equivalent), as on Windows and the
desktops of Linux, and Control+Return is a key like any other. The rest is as in AppKit: event monitors, key equivalents and
the `keyDown:` of the views have the key before; then the two methods go up the responder chain, and a view opens what
`menuForEvent:` answers at its `selectionAnchorRect`. What differs:

- The event which `menuForEvent:` gets has the `buttonNumber` 1, as after a click; AppKit leaves it at 0.
- `clickedRow` of a table is the selected row while its menu opens and is open; AppKit leaves it at -1.
- A native text field or text view without a menu of its own opens that of the system or toolkit (cut, copy, paste) before
  any of this. One with a menu of its own shows that for a click, but may show the native one for the keys.
- `showContextMenuForSelection:` of `NSResponder` passes on to the next responder; AppKit's `NSResponder` has only the
  declaration. `NSApplication` has neither method: the chain ends at the window.

### `ApeKitten/AppKit/NSMenu.h`: `font`

Only the menus which ApeKitten draws itself follow it, when they are opened without a menu bar: with the size of the font,
not with its family and weight. As in AppKit, submenus without a font of their own have that of the menu they are in. The
menus of the toolkits and of Windows keep the font of the system. The property is nil where AppKit answers the default font.

### `ApeKitten/AppKit/NSApplication.h`, `ApeKitten/AppKit/NSMenu.h`: `userInterfaceLayoutDirection`

The direction of a menu is followed only by the menus which ApeKitten draws itself. Those of the toolkit follow the language
of the desktop as a whole, and those of Windows are always from left to right.
`NSApplication` answers the direction of the toolkit (GTK), or that of the language which was given to
`+[NSBundle crUseLanguage:]` (Windows). Nothing else asks for it: `NSView` and `NSCell` have no such property, the frames of
views are not mirrored, and leading and trailing anchors are left and right. In a search result in a script from right to left
the matching letters are not bold. In Wine what is typed into the search field begins at its left, beside the placeholder at the
right: its `EDIT` keeps the alignment it was created with, so this is so there for every text field which gets another one later.
On Windows 11 the alignment changes.

### `gtk4/CRAccessible.m`, `backend/_crb_accessible.h`: menus and screen readers

The menus which ApeKitten draws itself tell a screen reader the row which is chosen, with its title, shortcut and state (checked,
disabled, with a submenu, which is open), the item of the bar which the keyboard is on, and the search field. There is no tree
of accessible objects: there is one only for the row which is chosen, so a reader can't go through the rows by itself, press
one, or say how many there are, and the arrow at a search result is not told. A row which only the pointer is on is told after
the delay of the submenus.
GTK 3 uses ATK, and only when the accessibility bus says that there is a reader. Each row which is chosen gets a new object,
whose parent is the active window; the window doesn't list it among its children. That a search has found nothing is told as a
notification of ATK (2.50 or later, not at all with an older one), on Windows as a change of a live region, which was not tried
with a reader. Windows uses annotations of the window of the menu and the focus event, so all rows of a menu are the same object
there. NVDA (as its source says, this was not tried) takes the second focus event of one object for a repeated one, so of the
rows after the first it may tell the name only, from the event that the name has changed. GTK 4 has none of these menus, and
`_crb_accessible_has_reader` answers NO.

### `ApeKitten/AppKit/NSMenu.h`: `alternate` of `NSMenuItem`

Only the menus which ApeKitten draws itself show an alternate item in the place of the item before it, while the keys for it
are held. The menus of the toolkits and of Windows can't change a row while they are open, so they leave the alternates out,
as does the search in the Help menu. The key equivalents of alternates work with all menus. An alternate which has no
partner, because the item before it has another key equivalent or was removed, is a row like any other, as in AppKit; when
the item before it is hidden, the alternate is not shown either. The system's list of an `NSPopUpButton` shows alternates as
rows of their own.

## Drawing

### `ApeKitten/AppKit/NSColor.h`: `+[NSColor colorWithPatternImage:]`

Fills and strokes (`set`, `setFill`, `setStroke`) and the `backgroundColor` and `borderColor` of a layer show the picture,
which repeats from the bottom left corner of the view or layer, as in AppKit. Text, the shadow of a layer, and the
`backgroundColor` of windows, fields and text views stay clear with such a colour. Its components are 0, where AppKit
raises.

### `ApeKitten/AppKit/NSAppKitCompat.h`, `gtk/CRCoreGraphics.m`: `NSCompositingOperationPlusDarker`

`-[NSImage drawInRect:fromRect:operation:fraction:]` knows every `NSCompositingOperation`. With GTK
`NSCompositingOperationPlusDarker` is `NSCompositingOperationMultiply`, which darkens less: Cairo has no such operator. On
Windows it is what AppKit draws. Not quite as in AppKit: `NSCompositingOperationColorDodge` and
`NSCompositingOperationColorBurn` with a half transparent picture change the background less, and with GTK
`NSCompositingOperationSoftLight` is a little darker.

## Drag and drop

### `ApeKitten/AppKit/NSPasteboard.h`, `ApeKitten/AppKit/NSDragging.m`: dragging image components

`NSDraggingItem.imageComponentsProvider` / `imageComponents`, `NSDraggingImageComponent` and
`-[NSDraggingSession enumerateDraggingItemsWithOptions:forView:classes:searchOptions:usingBlock:]` work as in AppKit:
the provider is asked when the picture of the drag is made (after the source's `draggingSession:willBeginAtPoint:`, so
the source can still change the pictures), the components sit in the item's dragging frame, and all the pieces are drawn
as one picture. Not as in AppKit: the contents of a component must be an `NSImage` (a `CGImage` is not drawn);
`searchOptions` and `forView:` of the enumeration are ignored; the writers are matched against `classes` by their own
class (AppKit reads them back from the pasteboard as these classes); `NSDraggingItemEnumerationConcurrent` runs in order.

## Foundation

The test does not look at `ApeKitten/Foundation/`: keep this part in step by hand.

### `ApeKitten/Foundation/NSServices.h`, `ApeKitten/Foundation/NSServices.m`: `NSBundle`

- `objectForInfoDictionaryKey:` always returns nil: a program is a plain executable here, without an `Info.plist`. That
  is also what macOS answers for a key which is not there, so a caller which has a default for it works.
- Not declared at all: `infoDictionary`, `localizedInfoDictionary`, `bundleIdentifier`.

### `ApeKitten/Foundation/NSURLRequest.h`, `ApeKitten/Foundation/NSFoundationNet.m`: `NSURLRequest`

- Works, on Linux and Windows: `URL`, `HTTPMethod`, `HTTPBody`, the header fields (set, add, remove, all of them),
  `timeoutInterval`, `HTTPShouldHandleCookies`, `copy`, `mutableCopy`, `isEqual:`. Redirects treat the method, the body
  and the headers as macOS does.
- Works in part: `cachePolicy`. Nothing is cached, so every policy asks the server, except
  `NSURLRequestReturnCacheDataDontLoad`, which fails. Cookies live as long as a task: those of a redirect are sent to
  the next address, but not by the next task (there is no `NSHTTPCookieStorage`).
- Stored only: `mainDocumentURL`, `networkServiceType`, `allowsCellularAccess`, `allowsExpensiveNetworkAccess`,
  `allowsConstrainedNetworkAccess`, `assumesHTTP3Capable`, `attribution`, `HTTPShouldUsePipelining`.
- Not as on macOS: a HEAD request is sent without its body; a nil `HTTPMethod` means GET; the names of known response
  headers are not spelled anew; no `Accept-Language` and `Accept-Encoding` are sent, and a compressed answer is not
  unpacked.
- Not declared at all: `HTTPBodyStream` (there is no `NSInputStream`), `requiresDNSSECValidation` (it could not be kept),
  `allowsPersistentDNS`, `allowsUltraConstrainedNetworkAccess`, `cookiePartitionIdentifier`, `NSSecureCoding`.
