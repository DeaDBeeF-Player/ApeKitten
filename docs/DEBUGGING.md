# Debugging aids

Built-in tools for finding out why an app's UI looks wrong (blank window, windows that are far
too wide, missing content). They cost nothing unless switched on.

## Widget tree dump

Prints every toplevel window and the whole GTK widget tree under it to stderr, with the size each
widget was given and the size it asks for. This is the quickest way to find a widget that requests
an absurd size or never gets allocated.

Ways to trigger it:

| Trigger | How |
| --- | --- |
| Once, after a delay | Set `APEKITTEN_DUMP_TREE=<seconds>` in the environment. |
| On demand | Set `APEKITTEN_DEBUG=1`, then send `SIGUSR1` to the process: `kill -USR1 <pid>`. `APEKITTEN_DUMP_TREE` also installs the signal handler. |
| From a debugger | Call `CRDebugDumpWidgetTrees()` (for example `call (void)CRDebugDumpWidgetTrees()` in gdb). |

Example:

```sh
APEKITTEN_DUMP_TREE=10 ./my-app 2>&1 | grep '^\[apekitten\]'
```

### Tracing switches

These print to stderr while the app runs. They are off unless the variable is set.

| Variable | What it prints |
| --- | --- |
| `APEKITTEN_DEBUG_LAYOUT=1` | One `[layout]` line per Auto Layout pass (container class, size, number of subviews and constraints) and one indented line per subview with its solved box, its preferred size, which anchors the solver knew (`has x r cx w y b cy h`) and which axes were left open (`open`). Use it when a view ends up in the wrong place or with a negative size. |
| `APEKITTEN_DEBUG_TOOLBAR=1` | One `[toolbar]` line per toolbar item with its base width, maximum, whether it is flexible, and the allocated position and size. |
| `APEKITTEN_DEBUG_EVENTS=1` | One `[events]` line each time `-[NSWindow nextEventMatchingMask:]` returns (the event type and position, or `nil`). A mouse-down handler that runs its own tracking loop and appears to hang shows up here. |

### Output format

```
[apekitten] window "Main" default=980x440 visible=1
[apekitten]   GtkBox  alloc=980x400+0+0  w(min=10352 nat=10352)  h(min=24 nat=24)  hexpand  <-- HUGE REQUEST
[apekitten]     GtkDrawingArea <SeekBar>  alloc=163x26+6+4  w(min=100 nat=100)  h(min=26 nat=26)
```

- Indentation shows nesting.
- `<ClassName>` is the Objective-C `NSView` subclass that owns the widget. Plain GTK widgets that
  ApeKitten creates itself (boxes, scrolled windows, ...) have no tag.
- `alloc=WxH+X+Y` is the allocated size and the position inside the parent. `0x0` means the widget was
  never allocated (not mapped, or hidden by an ancestor).
- `w(min nat)` and `h(min nat)` are what the widget asks for, with no size constraint on the other axis.
- Flags: `HIDDEN`, `hexpand`, `vexpand`, and `<-- HUGE REQUEST` when the natural width or height is
  over 4000 px.

A toplevel whose size is far beyond the screen almost always has one descendant with a `HUGE REQUEST`
flag; follow the flags down the tree to find it.

## Where it lives

- `ApeKitten/AppKit/gtk/CRDebug.m`: `CRDebugDumpWidgetTrees()` and `_crb_app_debug_install()`
  (called once from `-[NSApplication run]`).
- `ApeKitten/AppKit/gtk/CRView.m`: the GTK widget of an `NSView` is given the Objective-C class name with
  `gtk_widget_set_name()`, which is what the dump prints in `<...>`.

## Adding another aid

Keep it off by default and controlled by an environment variable named `APEKITTEN_*`, print with the
`[apekitten]` prefix so the output is easy to filter, and document it here.

## Related: Auto Layout limits worth knowing when a layout looks wrong

The solver in `NSView.m` (`_solveAndAllocateWidth:height:`) is small. In particular:

- `<=` and `>=` against a **constant** on width or height are bounds: the solver clamps the view to
  them. A `<=` bound also marks the view as expandable in GTK (`hexpand`/`vexpand`), because on macOS a
  large maximum is the usual trick to make a toolbar item fill the space.
- `<=` and `>=` between **two anchors** are still solved as equalities.
- Constraints are also solved backwards: with `A.top = B.bottom + 2` and `A` already pinned, `B.bottom`
  is derived. A view's far edge (bottom/trailing) that another constraint refers to is never filled
  from the natural size, because that other constraint pins it.
- A view with one edge pinned and no size constraint gets its natural (GTK preferred) size.
- Constraint priorities and content hugging / compression resistance are ignored.
- `multiplier:` is applied to the second anchor's value.
