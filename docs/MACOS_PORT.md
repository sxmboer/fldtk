# The macOS port

This document records how fldtk got its macOS backend: what was ported
from FLTK, how it fits fldtk's structure, what changed in code shared
with Linux and Windows, how it was verified, and what remains. For
building and using fldtk on macOS, see `BUILDING.md`'s "macOS" section;
for the deviations from FLTK alongside every other module's, see
`PORTING.md`'s `FL/mac.H` entry.

The work was done on the `macos` branch, with Kiro (Auto model
selection), in two steps:

1. **Milestone 1, a near-mechanical port** (commit `b3c9734`): FLTK's
   C++ and Objective-C++ translated to D that compiles and runs, keeping
   FLTK's names, order and comments.
2. **The idiomatic pass**: the same code in fldtk's style (naming,
   `scope (exit)`, GC arrays), with image caching added. Behavior is
   unchanged; the checks below give identical results before and after.

## Status

Verified on macOS 26.7 (Apple silicon, a Retina display and a second
screen), built with LDC 1.43 and dub 1.42 (see "Verification" below for
how):

- windows, the event loop, mouse clicks, keyboard input through the text
  input system (including a non-ASCII character and Backspace), focus,
  screens, and the Retina display;
- drawing through Quartz: shapes, lines and line styles, clipping, text
  through CoreText (fonts, sizes, rotation, accented characters), images
  (RGB with alpha), offscreens and `ImageSurface`, composite widgets
  (text editor, tree, browser), and window capture (`captureWindow()`);
- `rdmd buildsamples.d` builds 151 of the 167 demo and test programs,
  which all start and keep running; the other 16 are skipped with their
  reason (14 use OpenGL, `menubar` uses the system menu bar,
  `list_visuals` is X11-only).

Ported but not tried yet: subwindows, timeouts and idle callbacks beyond
what the demos exercise at startup, `awake()` from other threads,
`addFd()`, the mouse wheel and trackpad zoom, dead keys and input
methods (the accent menu, the character palette, CJK input), image
cursors, fullscreen, maximize, iconize, the clipboard, the Apple menu's
items, bitmaps and pixmaps, and the overlay rectangle.

Not ported yet: OpenGL windows, the system menu bar beyond the Apple
menu (`Fl_MacOS_Sys_Menu_Bar`, `MacAppMenu`), drag and drop, window
icons and shapes, enabling or disabling input methods (`enable_im()`),
printing and PDF output through Quartz, pen and touch input, the native
file chooser, Cairo, and Fluid on macOS.

## What was ported, and where

| FLTK source | fldtk module |
|---|---|
| `src/Fl_cocoa.mm` (event loop, `FLWindow`, `FLView`, `FLWindowDelegate`, `FLAppDelegate`, the Apple menu, clipboard, cursors, window management) | `fl.platform_macos` |
| `src/drivers/Cocoa/Fl_Cocoa_Window_Driver.cxx`, `Fl_Cocoa_Screen_Driver.cxx` (screens, key names, compose, input method spot) | `fl.platform_macos` |
| `src/Fl_get_key_mac.cxx` (the key code table, `Fl::get_key()`) | `fl.platform_macos` |
| `src/drivers/Quartz/Fl_Quartz_Graphics_Driver*.cxx`, `Fl_Font.H` | `fl.quartz_graphics_driver` |
| `src/drivers/Quartz/Fl_Quartz_Image_Surface_Driver.cxx` | the `version (OSX)` offscreen block of `fl.draw` |
| AppKit and Foundation headers | `fl.cocoa` (`extern (Objective-C)` declarations) |
| CoreFoundation, CoreGraphics and CoreText headers | `fl.quartz` (C declarations) |

`fl.platform_macos` provides the same free functions as
`fl.platform_win32` (`createWindow()`, `wait()`, `screenXYWH()`, ...),
which `fl.core` and `fl.window` call in `version (OSX)` branches next to
the Windows ones: fldtk's platform modules are concrete modules chosen at
compile time, not FLTK's driver class hierarchy (see `platform_win32.d`'s
module comment). FLTK's `Fl_X` and `Fl_Cocoa_Window_Driver` fields are
merged in one `WindowRecord` per shown window.

The Objective-C classes of `Fl_cocoa.mm` are D classes with
`extern (Objective-C)` linkage (https://dlang.org/spec/objc_interface.html),
keeping FLTK's class names: `FLWindow : NSWindow`, `FLView : NSView,
NSTextInputClient`, `FLWindowDelegate`, `FLAppDelegate` and
`FLaboutItemTarget`.

### How drawing works

FLTK on macOS 10.14 and later draws each window into a bitmap of its own
view (`FLView.auxBitmap`), which `drawRect:` copies to the screen. fldtk
ports that mode only. `flushDamage()` (FLTK's `Fl::flush()`) asks each
damaged window's view to display; its `drawRect:` runs `drawWindow()`,
which makes the window current (`makeCurrent()`, pointing the Quartz
driver at the bitmap) and calls the window's `draw()`, clipped to the
damaged rectangle. A `DoubleWindow` needs no buffer of its own, the view
bitmap already being one.

The Quartz driver is `fl.graphics_driver.currentDriver` for all
on-screen drawing, as the GDI driver is on Windows. As in FLTK, it gets
FLTK-unit coordinates: the context's transformation matrix applies the
FLTK scale and the Retina factor. So it answers `true` to
`wantsUnscaledVertices()` and `resolutionIndependent()`, and images hand
it their own pixels with a box to fill (`drawImageCached()`), which
CoreGraphics scales; they stay sharp on Retina displays.

macOS has one FLTK scale for all screens (`screenScalingSupported()`
returns 1), as in FLTK.

### The LDC class registration workaround

LDC 1.43 emits the structures of a class defined in D
(`_OBJC_CLASS_$_FLView`, ...) but no `__objc_classlist` entry, so the
Objective-C runtime never registers these classes when the program
loads. Messages to them still work, but `objc_getClass()` doesn't find
them, and the runtime can't map their metaclass back to the class. That
aborts the program ("no class for metaclass") as soon as AppKit observes
a window, which it does for every window with a title bar, within a
second of showing it. A short probe program, one subclass of `NSWindow`
and one of `NSView`, reproduced it outside fldtk.

`registerClasses()`, called first thing by `openDisplay()`, registers
each class with `objc_readClassPair()`, finding its structure by name
with `dlsym()`: a D declaration of the symbol clashes with the
compiler's own ("Global variable type does not match previous
declaration"), even from another module compiled in the same
invocation. Consequences:

- a program must keep exporting its global symbols: linked with
  `-dead_strip` or an exported-symbols list, it would not find the
  classes (fldtk prints an error naming the class);
- a class the runtime already knows is left alone, so the workaround
  does nothing once LDC emits the class list itself.

## Changes to code shared with Linux and Windows

Everything below is in files every platform compiles. Linux and Windows
were checked by compiling every `fl.*` module for
`x86_64-linux-gnu` (with Cairo, Pango and Wayland) and
`x86_64-windows-msvc`, with and without `-unittest`, using `ldc2 -o-`
(semantic analysis, no code generation): 0 errors, as on `v1.1.3`. They
were not run on Linux or Windows.

### Image caching (`graphics_driver.d`, `draw.d`, `image.d`, `pixmap.d`, `bitmap.d`)

The Quartz driver keeps each image's CGImage between draws, as FLTK's
`Fl_RGB_Image::id_` does, instead of making one per draw:

- `GraphicsDriver.drawImageCached(..., ref Object cache)` is new. Its
  default calls `drawImageScaled()`, so every other driver behaves as
  before; only `QuartzGraphicsDriver` overrides it.
- `fl.draw.drawImageCached()` is the matching wrapper, next to
  `drawImageScaled()`.
- `Image.driverCache_` (new, `package(fl)`) is the image's slot.
  `Image.uncache()` clears it, and `RGBImage`, `Pixmap` and `Bitmap`'s
  `uncache()` overrides now call `super.uncache()`.
- `Image.drawNative()` calls `drawImageCached()` instead of
  `drawImageScaled()`. It only runs on resolution-independent drivers:
  PostScript, SVG, PDF and GDI printing, which reach `drawImageScaled()`
  through the default, unchanged; and Quartz.

The cache entry (`QuartzGraphicsDriver.QuartzImage`) is rebuilt when the
image's pixel buffer, size, depth or row length differ. It keeps a
pointer to the source buffer, so the GC can't free that buffer and reuse
its address for other pixels that would then match. The CGImage is made
from a copy of the pixels, which Quartz may read after the draw call
returns (FLTK issue #1372), and which the GC can't free under it.
Changing an image's pixels in place requires `uncache()`, as in FLTK.

A `Pixmap` converts its XPM data to a new buffer at each draw, so its
entry is rebuilt each time: no gain, and no change from before.

Bitmap masks use the existing per-bitmap `id` slot of
`fl.draw.drawBitmapFixed()` (the X bitmask slot on Linux), in a
`version (OSX)` block: fully isolated.

### `core.d`

- One-line `version (OSX)` twins of the Windows platform calls (input
  state, the event loop, screens, beep, drag and drop, key names, window
  list).
- `hasMarkedText()` is true and `compose()` asks the platform, which
  knows the marked text's length (`Fl_Cocoa_Screen_Driver::compose()`).
- `paste()`: the selection (clipboard 0) stays in the program on Windows
  and macOS alike, now through a `static if (localSelection)`; macOS reads
  the pasteboard synchronously. `paste()` and `clipboardContains()` first
  check whether another program changed the pasteboard.
- `grab()`, `ready()`, `awake()`, `resetSpot()` call the macOS
  platform; `screenScalingSupported()` returns 1 on macOS.
- `screenNum(x, y, w, h)`: Windows' overlap computation is shared with
  macOS through a `static if (overlap)`; the code is unchanged.
- `captureWindow()`: the GL-window branch is compiled on GL platforms
  only (`version (FldtkGl)`, set as in the GL modules); the non-GL branch
  is unchanged.

### `window.d`

`version (OSX)` twins of the Windows platform calls, the `xid_` field (an
opaque `void*`, the `FLWindow`), `makeCurrent()`, `markShown()`,
`markHidden()`, and calls Linux makes and Windows doesn't need
(`sizeRangeChanged()`, `waitForExpose()`); `osId()` returns the window
number, as FLTK's `os_id()`.

### `draw.d`

- A `version (OSX)` offscreen block (CoreGraphics bitmap contexts), and
  macOS branches for the text functions, the font names
  (`getFont()`: FLTK's PostScript names), `setFont()`, `fl_font()`/
  `fl_size()`, `drawCheck()`, `copyOffscreen()`, pixel readback and the
  overlay rectangle.
- The block after `version (linux)` that held image drawing, readback and
  the overlay rectangle assumed "not Linux" meant Windows. Its GDI parts
  are now in `version (Windows)`; the platform-independent parts (image
  forwarding, callback images, `drawImageMono()`) are shared, unchanged.

### `enumerations.d`

On macOS, `stateCommand` is the Command key (`stateMeta`) and
`stateControl` the Control key (`stateCtrl`), as in FLTK: Cmd+C copies.
Elsewhere they are unchanged; the unit test checks both mappings. The two
constants moved out of the anonymous enum into `version` blocks.

### `widget.d`, `widget_surface.d`, `image_surface.d`

- `Widget.asGlWindow()` only exists on GL platforms: there is no
  `GlWindow` on macOS yet. Code calling it outside fldtk must be in a
  `version` block on macOS.
- `WidgetSurface`'s GL-window capture branch is compiled on GL platforms
  only.
- `ImageSurface`'s pixel-readback `image()` and `mask()` are shared by
  Windows and macOS (`version (PixelReadback)`); macOS has its own
  constructor driver, `translate()` and `offscreenValid()`.

### Build and samples

- `dub.sdl`: a `macos-default` configuration, a static `libfldtk.a`
  linking the frameworks through dub's `frameworks` key (the dub of DMD
  2.112 or later). The other configurations are unchanged.
- `buildsamples.d`: on macOS, links `libfldtk.a` and the frameworks,
  without `-link-defaultlib-shared`, with Cairo off, and skips the
  programs in `skipMacOS` with their reason.
- `source/examples/pen_test.d`: a macOS message for "no pen driver".
- `source/test/menubar.d`: its macOS-only code had never been compiled;
  it now slices the menu items it passes to `SysMenuBar.menu()`/`copy()`.
  The program is still skipped: it needs `MacAppMenu`.

## Bugs found after the idiomatic pass

- **Closing a window crashed the program (SIGSEGV).** `destroyWindow()`
  called `release()` after `close()`, but `close()` already releases a
  window made with `alloc`/`init` (`releasedWhenClosed`), so the window
  was freed while AppKit's autorelease pool still held it, and the crash
  came when `wait()` drained that pool. Every closed or hidden window was
  affected; it showed when a demo program's last window was closed with
  its close button. FLTK only calls `[xid close]`, and so does fldtk now.
  The automated checks hadn't caught it: they hid their window and exited
  without running the event loop again. `docs/macos-checks/closing.d`
  covers it.

## Deviations from FLTK

Listed in `PORTING.md`'s `FL/mac.H` entry too:

- Only the layer-backed drawing mode (macOS 10.14 and later) is ported.
- `addFd()` file descriptors are polled between events, with waits capped
  at 50 ms while some are registered, as on Windows, instead of FLTK's
  `DataReady` select() thread.
- One clip rectangle per level, not `flCocoaRegion` rectangle lists
  (fldtk's clip stack holds single rectangles).
- No Window menu: windows are created with tabbing disallowed until the
  system menu bar is ported.
- An unbundled program becomes a regular application with
  `setActivationPolicy:` instead of the deprecated Carbon
  `TransformProcessType()`.
- The Apple menu has no Print Front Window items (printing isn't ported).

FLTK bugs fixed along the way:

- `fltk2mac()` binary-searches a key table that isn't sorted by keysym,
  so `Fl::get_key()` missed some keys; fldtk searches the whole table, and
  finds letters in either case.
- Line dash lengths are kept in a `char`, which wraps for line widths of
  43 and more; fldtk keeps them as doubles.
- The geometry to restore after fullscreen or maximize is per window, as
  in FLTK; milestone 1 had kept one copy for all windows (fixed in the
  idiomatic pass).

## Verification

What was checked, and how:

| Check | Result |
|---|---|
| `dub build` (`macos-default`) | builds `libfldtk.a` |
| A dub project depending on fldtk by path | links and runs |
| `rdmd buildsamples.d` | 151 built, 16 skipped, 0 failed |
| Every built program run for 2 seconds | all keep running, except two that exit printing their usage (they need a file argument) |
| `docs/macos-checks/widgets.d` | the window, captured, shows every widget correctly; font and screen metrics are sensible |
| `docs/macos-checks/drawing.d` | the capture shows every primitive, image and widget correctly |
| `docs/macos-checks/input.d` | a click reaches a button's callback; a click focuses an input; typed `H`, `é`, `1`, `2`, Backspace leave `Hé1` |
| `docs/macos-checks/closing.d` | closing the window as its close button does (`performClose:`) ends `run()` normally |
| Every built program closed with its title bar's close button (System Events) | no crash among the 152 |
| Linux and Windows, semantic check with `-unittest` | 0 errors, as on `v1.1.3` |

Not tried: the features listed under "Status" as ported but not tried.
The clipboard was left alone so as not to overwrite the clipboard of the
machine. `dub test` wasn't run on macOS.

The screen couldn't be captured from the terminal (no Screen Recording
permission), hence the capture through the windows' own view bitmaps.

## Checks

`docs/macos-checks/` holds the three check programs. Build and run them
from the fldtk folder, after `dub build`:

    mkdir -p build
    ldc2 -Isource docs/macos-checks/widgets.d libfldtk.a -L-framework -LCocoa \
        -L-framework -LCoreText -L-lz -of=build/check_widgets && build/check_widgets

and the same for `drawing`, `input` and `closing`. `widgets` and
`drawing` save `build/check_widgets.png` and `build/check_drawing.png`;
`input` prints what the widgets received; `closing` closes its window as
the close button does and prints that `run()` returned. `input` moves the real mouse cursor to each
click, since FLTK reads the pointer position from the cursor rather than
from the event: don't move the mouse while it runs.

They are kept while the backend is new; they can go once fldtk's own
tests cover the same ground on macOS.

## Next steps

- **Milestone 2, system integration:** the system menu bar
  (`Fl_MacOS_Sys_Menu_Bar.mm`, `MacAppMenu`, which the `menubar` test
  needs), drag and drop, the native file chooser
  (`Fl_Native_File_Chooser_MAC.mm`), `enable_im()`/`disable_im()`, window
  icons and shapes, and trying the features listed above as not tried.
- **Milestone 3:** OpenGL windows (`Fl_Cocoa_Gl_Window_Driver.mm`, the
  14 skipped GL programs), printing and PDF through Quartz
  (`Fl_Cocoa_Printer_Driver.mm`), pen and touch input
  (`Fl_Cocoa_Pen_Driver.mm`), and Fluid on macOS.
