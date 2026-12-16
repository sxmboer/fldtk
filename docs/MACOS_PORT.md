# The macOS port

This document records how fldtk got its macOS backend: what was ported
from FLTK, how it fits fldtk's structure, what changed in code shared
with Linux and Windows, how it was verified, and what remains. For
building and using fldtk on macOS, see `BUILDING.md`'s "macOS" section;
for the deviations from FLTK alongside every other module's, see
`PORTING.md`'s `FL/mac.H` entry.

The work was done on the `macos` branch, with Kiro (Auto model
selection), in these steps:

1. **Milestone 1, a near-mechanical port** (commit `b3c9734`): FLTK's
   C++ and Objective-C++ translated to D that compiles and runs, keeping
   FLTK's names, order and comments.
2. **The idiomatic pass**: the same code in fldtk's style (naming,
   `scope (exit)`, GC arrays), with image caching added. Behavior is
   unchanged; the checks below give identical results before and after.
3. **Milestone 2, system integration**: trying what was
   ported, then the system menu bar (`SysMenuBar`, `MacAppMenu`, the
   Window menu), drag and drop, the native file chooser, enabling and
   disabling input methods, window icons, window shapes, then changing
   a shown window's border and trying the rest of what was ported.
4. **Milestone 3**: OpenGL windows, printing and PDF output through
   Quartz, pen input.

## Status

Verified on macOS 26.7 (Apple silicon, a Retina display and a second
screen, Dvorak keyboard layout), built with LDC 1.43 and dub 1.42 (see
"Verification" below for how):

- windows, the event loop, timeouts, `awake()` from another thread and
  `addFd()`, mouse clicks and the mouse wheel, keyboard input through the
  text input system (a non-ASCII character, Backspace, a dead key),
  Cmd+A, Cmd+C and Cmd+V, focus, screens, and the Retina display;
- window states: maximize, fullscreen and iconize, through the API and
  through the title bar's buttons (the full-screen and minimize ones);
- the text clipboard, both ways with another program (`pbcopy`,
  `pbpaste`);
- the system menu bar: a `SysMenuBar`'s menus in the native menu bar
  (titles, separators, key equivalents, disabled and invisible items),
  items run from the native menu (plain, toggle and radio, with their
  check marks), shortcuts typed in a window, changes to the menu array,
  the Window menu following windows as they open, get renamed and close,
  `SysMenuBar.about()`, `MacAppMenu.customApplicationMenuItems()`, and
  Cmd+Q (synthesized, and typed through System Events);
- drag and drop: a text or files dropped on a widget (`Event.dndEnter`,
  `dndDrag`, `dndRelease`, then `Event.paste` with the text, or the
  paths one per line), a widget refusing a drag, a drag leaving the
  window, and selected text dragged with the mouse from one `Input` to
  another (`dnd()`);
- the native file chooser (`NativeFileChooser` on `NSOpenPanel` and
  `NSSavePanel`, shown as a sheet): the title, a preset file, folder and
  name, the filter popup and its filtering, "Show hidden files", OK and
  Cancel, multiple selection, choosing a folder, a save panel's filter
  and `useFilterExt`;
- `enableIm()` and `disableIm()`: disabling limits the active text input
  document's input sources to keyboard layouts (no input methods), for
  windows focused later too, while typing still works; enabling removes
  the limit;
- window icons, shown as the title bar's document icon: a window's own
  icon (RGBA or RGB), the default icon (`Window.defaultIcon()`), none
  without a label or a border, `icon()` and `freeIcons()` on a shown
  window, the icon back after fullscreen;
- window shapes (`Window.shape()`): from an RGBA image (opaque inside,
  transparent outside, partly transparent where the image's alpha is),
  a `Bitmap` and an RGB image, the window borderless and transparent,
  the shape scaled with the window;
- `border()` on a shown window: the title bar goes and comes back with
  the window's title and icon; refused while fullscreen;
- modal windows (above the others, the other windows not key and not
  getting clicks), popup menus (in front, not key, picked with the
  keyboard, Escape), tooltips (shown on rest, above, not key, gone on
  leave);
- several windows stacking (`show()` raising one, `firstWindow()`
  following), a window moved to the second screen and back, a
  subwindow moved and resized and following its parent, idle callbacks;
- the application menu's Hide (run), Hide Others and Show All (wired, not
  run: they would hide or show other programs), and the Window menu's tab
  items: Merge All Windows, Show Next Tab, Show Previous Tab, Move Tab
  To New Window and Minimize, enabled when they apply;
- the file chooser choosing several files, `browseSaveDirectory`, with
  no main window (run modally), and dimming subwindows while it is up;
- a `Bitmap` and a `Pixmap` drawn on their own, the overlay rectangle,
  and pasting an image another program put on the clipboard;
- a shape from a `Pixmap`, clicks through a shape's transparent part to
  the window below, a shaped window's shadow (on);
- drawing through Quartz: shapes, lines and line styles, clipping, text
  through CoreText (fonts, sizes, rotation, accented characters), images
  (RGB with alpha), offscreens and `ImageSurface`, composite widgets
  (text editor, tree, browser), and window capture (`captureWindow()`);
- OpenGL windows (`GlWindow` on `NSOpenGLContext`): a legacy (2.1)
  context, drawing at the Retina scale (`useHighResGL()`, on by
  default), FLTK widgets and `gl_draw()` text over the scene, resizing,
  the swap interval, `mode()` on a shown window, a GL subwindow, and a
  `modeOpengl3` window with a core profile (4.1 here) and FLTK's
  transparent GL1 view above it for the widgets; the 14 OpenGL samples
  start and keep running (`glut_test` ends by itself, as designed);
- `rdmd buildsamples.d` builds 166 of the 167 demo and test programs;
  `list_visuals` is skipped (X11-only). All 166 start; all but four
  keep running (`animgifimage_play` and `animgifimage_resize` print
  their usage, `shadow_variables` has an empty `main()`, `glut_test` ends
  its tests). Before the system menu bar, the 151 then built all closed
  without crashing with their title bar's close button.

Tried by hand (the user, with the samples): the accent menu (holding a
key, with `ApplePressAndHoldEnabled` on), the character palette, the
cursors (`build/cursor`), a shaped window's shadow following its shape
(`build/shapedwindow`), drops from Finder and TextEdit and drags to
TextEdit, out of an `Input` and a `TextDisplay` (`build/howto_drag_and_drop`,
`build/input`, `build/editor`), and windows moved between the Retina
screen (2x) and a 1x screen, sharp and of the same size on both. The
trackpad pinch was detected but didn't zoom, and the wait, help and
diagonal cursors didn't show: both fixed (see "Bugs found after the
idiomatic pass") and tried again by hand: the square zooms and turns,
and the four cursors show.

Ported but not tried yet: CJK input methods; running Hide Others and Show
All, and the Services menu; `SysMenuBar.playMenu()` (it needs the
Accessibility permission);
localizing the application menu through `MacAppMenu`'s texts; checks
(`addCheck()`) beyond the demos' startup; windows moving between screens
of different scales by the program itself (only dragging was tried);
nested modal windows and non-modal windows; `dnd(true)` (local-only)
drags, used by Fluid only.

Not ported yet: touch input, Cairo, and the capture of a window's title
bar (printing a window "with its title bar" prints the window only).
Fluid builds and runs on macOS, but hasn't been tried much; the
instability found by hand so far was fixed. Printing and PDF output are
ported: the `printing` check covers writing PDF documents, a `Printer`'s
pages (in a session saving to a file), the print and PDF panels shown
and cancelled,
the clipboard's PDF and TIFF from a `CopySurface`, and the application
menu's Print Front Window items; printing on paper, or saving from the
print and PDF panels, wasn't tried. Pen input is ported, tried with
synthesized tablet events (the `pen` check) and with a Wacom tablet
(pressure, tilt and the eraser). OpenGL windows are ported and were
looked at by hand: `cube`, `fractals`, `glpuzzle`, `shape`, `CubeView`,
`gl_text`, `OpenGL3test`, `OpenGL3_glut_test`, `gl_overlay` and
`gl_image` draw and animate as they should, and a GL window stays
sharp and sized when moved between the Retina screen and a 1x one.

## What was ported, and where

| FLTK source | fldtk module |
|---|---|
| `src/Fl_cocoa.mm` (event loop, `FLWindow`, `FLView`, `FLWindowDelegate`, `FLAppDelegate`, the Apple menu, clipboard, cursors, window management) | `fl.platform_macos` |
| `src/drivers/Cocoa/Fl_Cocoa_Window_Driver.cxx`, `Fl_Cocoa_Screen_Driver.cxx` (screens, key names, compose, input method spot) | `fl.platform_macos` |
| `src/Fl_get_key_mac.cxx` (the key code table, `Fl::get_key()`) | `fl.platform_macos` |
| `src/Fl_MacOS_Sys_Menu_Bar.mm`, `src/drivers/Cocoa/Fl_MacOS_Sys_Menu_Bar_Driver.H`, `FL/mac.H`'s `Fl_Mac_App_Menu` (the system menu bar, the Window menu, the application menu's customization) | `fl.macos_sys_menu_bar`, with the `version (OSX)` overrides of `fl.sys_menu_bar`; `FLMenuItem` is in `fl.platform_macos` |
| `src/drivers/Cocoa/Fl_Cocoa_Gl_Window_Driver.mm` (`NSOpenGLPixelFormat`, `NSOpenGLContext`, the GL1 context of a GL3 window) | the `version (OSX)` branch of `fl.gl_window_driver`, with `fl.platform_macos`'s handling of GL windows (drawn through their context, no view bitmap) |
| `src/Fl_Native_File_Chooser_MAC.mm` (`NSOpenPanel`, `NSSavePanel`) | `fl.macos_native_file_chooser`, which `fl.native_file_chooser.NativeFileChooser` forwards to on macOS; `FLopenDelegate`, `FLsaveDelegate` and `FLHiddenFilesAction` are in `fl.platform_macos` |
| `src/drivers/Quartz/Fl_Quartz_Graphics_Driver*.cxx`, `Fl_Font.H` | `fl.quartz_graphics_driver` |
| `src/drivers/Quartz/Fl_Quartz_Image_Surface_Driver.cxx` | the `version (OSX)` offscreen block of `fl.draw` |
| `src/drivers/Cocoa/Fl_Cocoa_Printer_Driver.mm` (`Fl_Cocoa_Printer_Driver`: the print panel, a `PMPrintSession`'s pages), `src/print_button.cxx`'s `fl_print_or_copy_window()` | `fl.printer_macos` (`QuartzPagedDevice`, `Printer`), which `fl.printer` picks on macOS; `print_panel_delegate` and the menu's `PrintWithTitlebarItem` are in `fl.platform_macos` |
| `Fl_Cocoa_Printer_Driver.mm`'s `Fl_PDF_Cocoa_File_Surface` (`NSPDFPanel`, `NSPDFInfo`) | the `version (PdfQuartz)` branches of `fl.pdf_file_surface.PdfFileSurface`, on `QuartzPagedDevice` |
| `src/drivers/Cocoa/Fl_Cocoa_Pen_Driver.mm` (tablet events), `Fl_cocoa.mm`'s `cocoaTabletHandler()` | `fl.macos_pen_driver`, with `fl.pen`'s dispatch; `FLView`'s `tabletProximity:`/`tabletPoint:` and the mouse handler's tablet branch are in `fl.platform_macos` |
| `src/drivers/Quartz/Fl_Quartz_Copy_Surface_Driver.cxx`, `Fl_cocoa.mm`'s copy surface destructor and `pdf_to_nsbitmapimagerep()` | the `version (OSX)` branches of `fl.widget_surface.CopySurface` |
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
NSTextInputClient`, `FLWindowDelegate`, `FLAppDelegate`,
`FLaboutItemTarget`, `FLMenuItem : NSMenuItem` and
`PrintWithTitlebarItem : NSMenuItem`.

### The system menu bar

`fl.macos_sys_menu_bar` holds what FLTK's `Fl_MacOS_Sys_Menu_Bar_Driver`
does, as module state and functions; `SysMenuBar`'s `version (OSX)`
overrides call it after each change to the menu array, as FLTK's
`Fl_Sys_Menu_Bar` calls its driver. As in FLTK, a `SysMenuBar` leaves
its parent group and replaces the previous global bar (`sysMenuBar()`),
and a shortcut handler installed with the application menu sends the
shortcuts no widget took to the native menus: that is how Cmd+Q, Cmd+H
and Cmd+Option+H work.

A native item finds its `MenuItem` through its tag: 0 or more is an
index in the bar's own array, as in FLTK; a negative tag indexes a list
of the other items (those of submenu pointers, of the application menu,
of About), or, from `-0x4000_0000` down, the Window menu's array. FLTK
keeps those items' addresses in the native item's `representedObject`,
memory the garbage collector doesn't scan.

The Window menu's entries are a D array of `MenuItem`s, a window's own
`show()` being the callback of its entry. Changes to it are applied to
the native menu by one `addCheck()` callback, so that a burst of windows
opening or closing rebuilds it once.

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

A second LDC 1.43 bug: the compiler crashes when two modules define
Objective-C classes in D, or when one module uses a class another
defines (calls `FLMenuItem.alloc()`, for example), if they are compiled
in the same run with one object file per module, as `dub build` does
(`-lib -oq`). The crash is a segmentation fault in LLVM's `AsmPrinter`,
while it emits a global constant. The same modules build when compiled
into a single object file (`-singleobj`), or each in its own run. A
two-module program reproduces it. So all the Objective-C classes defined
in D are in `fl.platform_macos`, as thin classes whose methods call the
functions of the module they belong to:

- `FLMenuItem`'s methods call functions of `fl.macos_sys_menu_bar`, which
  creates items through `newFLMenuItem()` and only sees them as
  `NSMenuItem`s;
- the file panels' delegates and the "Show hidden files" target are made
  by `newOpenDelegate()`, `newSaveDelegate()` and `hiddenFilesTarget()`,
  which `fl.macos_native_file_chooser` gives the bodies of their methods
  as function pointers: `fl.platform_macos` can't import that module,
  which would make a cycle of modules with module constructors (through
  `fl.file_chooser`), an error when the program starts.

Classes that are only declared (`extern`, such as `NSObject` or
`NSMenuItem`) can be used from any module.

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
- `handle()`: an event without a case of its own goes to the window,
  then to the `addHandler()` handlers, as at the end of FLTK's
  `Fl::handle_()` (see "Bugs found after the idiomatic pass"). Enter,
  leave, focus, unfocus, show, hide and key-up keep going to the window
  only. `addHandler()`'s doc comment lists what reaches the handlers.

### `window.d`

`version (OSX)` twins of the Windows platform calls, the `xid_` field (an
opaque `void*`, the `FLWindow`), `makeCurrent()`, `markShown()`,
`markHidden()`, and calls Linux makes and Windows doesn't need
(`sizeRangeChanged()`, `waitForExpose()`); `osId()` returns the window
number, as FLTK's `os_id()`.

Window shapes: on macOS, `shape()` hands the image to
`fl.platform_macos.setWindowShape()`, which makes FLTK's Core Graphics
mask of it, kept in a `version (OSX)` field (`shapeMask_`) that the
destructor releases, and `draw()` calls the backend's `drawBegin()` and
`drawEnd()` around the drawing, as `Fl_Window::draw()` calls
`draw_begin()`/`draw_end()`. On Linux and Windows `shape()` builds the
1-bit mask it built before, and `draw()` is unchanged.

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

### `sys_menu_bar.d`

The `version (OSX)` part is new: the global bar (`sysMenuBar()`), the
Window menu style, and overrides of `update()`, `menu()`, `insert()`,
`replace()`, `remove()`, `clear()`, `clearSubmenu()`, `mode()`,
`shortcut()`, `setonly()`, `picked()`, `draw()`, `playMenu()`,
`isGlobal()`, `about()`, `windowMenuStyle()` and `createWindowMenu()`;
it re-exports `MacAppMenu`. On Linux and Windows the class is the plain
`MenuBar` subclass it was, with the same inert `about()`, `isGlobal()`
and Window menu members.

`picked()` marks the time it runs, during which `setonly()` doesn't
rebuild the native menu: the native item being chosen must survive its
own callback, which updates its check mark afterwards (FLTK, which keeps
the item alive, rebuilds the menu there).

### `window.d`'s cursors, `cursor_pixmaps.d` (new)

`Window.cursor(Cursor)` draws FLTK's own cursor (`fallbackCursor()`,
ported from `fallback_cursor()`) when the macOS backend refuses a shape;
the pixmaps are in `fl.cursor_pixmaps`, generated from FLTK's
`src/fl_cursor_*.xpm`. On Linux and Windows `cursor()` is unchanged: their
backends draw every shape.

### `native_file_chooser.d`

Under `version (OSX)`, `NativeFileChooser` holds a
`QuartzNativeFileChooser` and forwards every member to it. On Linux and
Windows the class, its FLTK-style dialog and its unit tests are the code
they were, now in the `version (OSX) else` branch.

### `widget.d`, `widget_surface.d`, `image_surface.d`

- `Widget.asGlWindow()` and `WidgetSurface`'s GL-window capture branch
  exist on every platform since OpenGL is ported to macOS.
- `CopySurface` has `version (OSX)` branches (`Fl_Quartz_Copy_Surface_Driver`):
  it draws into a PDF context with its own `QuartzPrinterGraphicsDriver`.

### Printing (`printer.d`, `pdf_file_surface.d`, `quartz_graphics_driver.d`)

- `fl.printer` picks `fl.printer_macos` on macOS; `fl.printer_posix`
  is still built there.
- `PdfFileSurface` on macOS: `version (PdfQuartz)`, with `PdfOutput`. Its
  unittest doesn't run on macOS (it would open the display); the
  `printing` check writes documents instead.
- `QuartzPrinterGraphicsDriver` (FLTK's `Fl_Quartz_Printer_Graphics_Driver`)
  sets `printer_`, which antialiases lines and squares solid lines' caps.
- `fl.macos_native_file_chooser`'s sheet completion block is shared
  through `sheetCompletionHandler()`/`sheetAnswer()`, for the PDF panel.
- `fl.platform_macos.releaseContext()` is `package(fl)`, for the print
  and PDF panels.

### The OpenGL modules (`gl_window_driver.d`, `gl_window.d`, `gl.d`, `glew.d`, `gl_choice.d`, ...)

- Every OpenGL module (`fl.opengl`, `fl.gl`, `fl.gl_window`,
  `fl.gl_window_driver`, `fl.gl_choice`, `fl.gl_graphics_driver`,
  `fl.gl_display_device`, `fl.glu`, `fl.glut`, `fl.glew`) is compiled on
  macOS too (`version (OSX) version = FldtkGl;`, ...), as are the GL parts
  of `core.d`, `widget.d` and `widget_surface.d`.
- `fl.gl_window_driver`'s `switchToGl1()`/`switchBack()` take the window,
  which the macOS version needs (it switches to the window's GL1
  context); on Linux and Windows the window isn't used, and they still
  detach and rebind the GL3 shader.
- `GlWindow.mode()` on macOS follows `Fl_Cocoa_Gl_Window_Driver::mode_()`
  (the shown window is kept, with a new context), and `GlWindow.show()`
  calls the driver's `afterShow()` (FLTK's `after_show()`), on macOS
  only.
- `fl.gl` has no bitmap fonts on macOS: text is drawn with textures, as
  with FLTK's Cocoa driver. Its X11 branch is now `version (linux)`
  instead of everything but Windows.
- `fl.glew`'s functions resolve themselves at their first call on macOS,
  where the OpenGL framework exports them: FLTK's samples don't call
  `glewInit()` there (`<OpenGL/gl3.h>` instead of GLEW). Elsewhere
  `glewInit()` is still required.
- `ImageSurface`'s pixel-readback `image()` and `mask()` are shared by
  Windows and macOS (`version (PixelReadback)`); macOS has its own
  constructor driver, `translate()` and `offscreenValid()`.

### Build and samples

- `dub.sdl`: a `macos-default` configuration, a static `libfldtk.a`
  linking the frameworks through dub's `frameworks` key (the dub of DMD
  2.112 or later), and the `macos-checks` subpackage
  (`source/macos-checks/dub.sdl`, see "Checks"). The other configurations
  are unchanged.
- `buildsamples.d`: on macOS, links `libfldtk.a` and the frameworks,
  without `-link-defaultlib-shared`, with Cairo off, and skips the
  programs in `skipMacOS` with their reason.
- `source/examples/pen_test.d`: a macOS message for "no pen driver"
  (which no longer shows: macOS has a pen driver).
- `source/test/menubar.d`: its macOS-only code had never been compiled;
  it now slices the menu items it passes to `SysMenuBar.menu()`/`copy()`.
  It is built on macOS since the system menu bar was ported.

## Bugs found after the idiomatic pass

- **`dub test` failed on macOS, then crashed.** It had never been run on
  macOS. Run module by module, the tests showed four kinds of causes:
  - *A real bug, on every platform:* `SvgFileSurface`'s and
    `EpsFileSurface`'s destructors called `close()`, which writes through
    the surface's driver, even from the garbage collector, which may
    have finalized the driver first. The crash in `markdown_view`'s test
    was that: a collection during its allocations finalized the
    `EpsFileSurface` that `postscript`'s failed test had left open. The
    destructors now skip `close()` in a finalizer
    (`GC.inFinalizer()`, as `CONVENTIONS.md` asks).
  - *State left by earlier tests:* once a test opens the display,
    `fl.graphics_driver.currentDriver` is the Quartz driver and the
    modifier names are FLTK's Cocoa symbols (U+2303 for Ctrl, ...). The
    tests of `svg_file_surface` and `postscript` asserted that popping
    their surface left no driver ("back to native", true on Linux
    without Cairo); they now assert it leaves the one before. The tests
    of `fl_gap()`'s scaling (`draw.d`) and of `Bitmap`'s recaching
    (`bitmap.d`), which test `fl.draw`'s own code, run with no driver,
    and the `fl_shortcut_label()` test with the default names; each
    puts back what was there. Each of these passed when its module ran
    alone.
  - *Linux's headless text metrics:* four `draw.d` tests check the X11
    backend's placeholders for text without a display (6 per
    character, size + 4). macOS and Windows measure text with the real
    fonts, which need no display, so those tests are `version (linux)`.
    `multi_label.d`'s three tests built on the same numbers; they now
    compare a `MultiLabel`'s size with its parts measured alone, which
    holds on every platform.
  - *A real platform difference:* `screenScalingSupported()` is 1 on
    macOS (one scale for every screen, as with FLTK's Cocoa driver), 2
    elsewhere; the test has a `version (OSX)` branch.
  `dub test` now passes on macOS: 137 modules. The Linux, Windows and
  macOS semantic checks with `-unittest` still give 0 errors; the tests
  weren't run on Linux or Windows.

- **Window-less events never reached the handlers (`addHandler()`).**
  The platform modules send `Event.appActivate`, `appDeactivate` and
  `screenConfigurationChanged` with no window, as FLTK's do
  (`Fl::handle(FL_APP_ACTIVATE, nullptr)` in `Fl_cocoa.mm`, `Fl_x.cxx`
  and `Fl_win32.cxx`). FLTK's `Fl::handle_()` gives any event without a
  case of its own to the window, then to the handlers
  (`if (wi && send_event(e, wi, window)) return 1; return
  send_handlers(e);`); fldtk's `handle()` sent it to the window only,
  and dropped it when there was none. The gap dated from before those
  events existed in fldtk: `addHandler()`'s doc comment said they
  "don't exist as `Event` values in this port at all yet -- nothing to
  wire up", and it wasn't revisited when the platform modules started
  sending them. Fluid's auto-mergeback, which waits for
  `Event.appActivate` in a handler, never ran; neither did a program's
  own `appActivate` handler (found with a clipboard manager that
  repositions its window when it is activated). `handle()` now ends as
  `Fl::handle_()` does. The events `Fl::handle_()` has cases for
  (enter, leave, focus, unfocus, show, hide, key-up) still go to the
  window only: making `default:` as a whole try the handlers would have
  given the handlers events FLTK doesn't. Every handler fldtk and its
  samples install checks the event type, so none behaves differently;
  Fluid's auto-mergeback now runs when Fluid is activated, as in FLTK.
  A unittest in `core.d` covers it. `dub test` on macOS failed then,
  before and after the change (see the next entry), so the change was
  checked with a program calling `handle()` with no window, and the
  `menubar`, `popups`,
  `features`, `menu_items`, `windows` and `pen` checks. The `windows`
  failures (stacking order) happen without the change too, and the
  `pen` failure is the real cursor moving a widget out from under the
  pen (it passes on reruns).

- **Closing a window crashed the program (SIGSEGV).** `destroyWindow()`
  called `release()` after `close()`, but `close()` already releases a
  window made with `alloc`/`init` (`releasedWhenClosed`), so the window
  was freed while AppKit's autorelease pool still held it, and the crash
  came when `wait()` drained that pool. Every closed or hidden window was
  affected; it showed when a demo program's last window was closed with
  its close button. FLTK only calls `[xid close]`, and so does fldtk now.
  The automated checks hadn't caught it: they hid their window and exited
  without running the event loop again. `source/macos-checks/closing.d`
  covers it.
- **The trackpad pinch didn't zoom `touch_test`'s square.** The backend
  set what FLTK's Cocoa driver sets for `FL_ZOOM_GESTURE`, `event_dy()`
  (the magnification x 1000), but not fldtk's own gesture fields, which
  its other backends set: `eventZoom()` stayed 1, `eventFingers()` 0,
  `eventGesturePhase()` unset. The pinch now sets them (the zoom factor
  1 + magnification, two fingers, the phase from `NSEvent.phase`), and
  sends the gesture's beginning and end too. A two-finger turn now sends
  `Event.rotateGesture` (`rotateWithEvent:`, which FLTK doesn't handle),
  as the other backends do.
- **The wait, help and diagonal resize cursors didn't show.** macOS has
  no such cursor, and FLTK's Cocoa `set_cursor()` refuses them; FLTK's
  `Fl_Window::cursor()` then draws its own (`fallback_cursor()`, from
  `src/fl_cursor_*.xpm`), which fldtk's `Window.cursor()` didn't port.
  It does now, with FLTK's pixmaps (`fl.cursor_pixmaps`); `features.d`
  checks that each is the current cursor. The ne, se, sw and nw cursors
  are the arrow on macOS, as in FLTK.
- **Focus changes could crash a program (stack overflow).** When a
  window became key or lost key status, and when a window was shown,
  the backend sent `Event.focus` or `Event.unfocus` straight to the
  window. FLTK's `Fl::handle(FL_FOCUS/FL_UNFOCUS, window)` doesn't: it
  records the focused window and calls `fl_fix_focus()`, which moves the
  focus through `Fl::focus()`. Sent straight to the window, `Event.unfocus`
  made the window record the old focus, possibly the window itself, as
  the widget to focus next, and the next `Event.focus` then called the
  window's own `takeFocus()` until the stack overflowed. It showed, about
  three runs in four, in a program with two windows holding inputs,
  focused one after the other. fldtk's Windows backend had met the same
  bug (see `platform_win32.d`'s `WM_SETFOCUS`), and the macOS backend now
  calls `fl.core.fixFocus()` as the Windows and X11 ones do. Found while
  writing `source/macos-checks/input_methods.d`; the other checks pass
  after the fix, and every sample still starts.
- **Cmd+Q didn't quit.** FLTK installs, when it creates the application
  menu (`Fl_MacOS_Sys_Menu_Bar_Driver::driver()`, called last by
  `createAppleMenu()`), a handler that sends the shortcuts no widget took
  to the application menu; milestone 1 had left it out with the rest of
  the system menu bar, so Cmd+Q, Cmd+H and Cmd+Option+H did nothing. They
  now reach the menu: Cmd+Q closes every window, and the program ends
  with its last one, as with the Quit item. Until it was found, this had
  been recorded as behavior kept from FLTK. `source/macos-checks/menubar.d`
  and `interaction.d` cover it.

## Deviations from FLTK

Listed in `PORTING.md`'s `FL/mac.H` entry too:

- Only the layer-backed drawing mode (macOS 10.14 and later) is ported.
- `addFd()` file descriptors are polled between events, with waits capped
  at 50 ms while some are registered, as on Windows, instead of FLTK's
  `DataReady` select() thread.
- One clip rectangle per level, not `flCocoaRegion` rectangle lists
  (fldtk's clip stack holds single rectangles).
- System menu items find their `MenuItem` through their tag, not through
  an address kept in the native item (see "The system menu bar").
- The Window menu's entries are `MenuItem`s whose callback shows their
  window, in a D array; its native menu is rebuilt by one `addCheck()`
  callback after windows open, close or are renamed.
- `FLMenuItem`'s shortcut conversion never adds Shift for an uppercase
  key, as FLTK's test of the modifier bits never does: AppKit adds it
  for an uppercase key equivalent.
- An unbundled program becomes a regular application with
  `setActivationPolicy:` instead of the deprecated Carbon
  `TransformProcessType()`.
- The application menu's Print Front Window items are there only when
  `fl.printer_macos` is in the program (any program importing `fl` or
  `fl.printer`): `fl.platform_macos` can't import it (a cycle of modules
  with module constructors), so that module's constructor gives it
  `printOrCopyWindow()`.
- While a printer page or a PDF page is current, `fl.core.currentScale()`
  is 1, as on Windows.
- `PdfFileSurface.beginJob()` returns 1 when the PDF panel ends without
  a file (FLTK would read a null URL).
- Dropped files are read as each pasteboard item's file URL string,
  turned into a path; FLTK reads them as `NSURL` objects
  (`readObjectsForClasses:options:`). The text delivered is the same.
- The drag image is always FLTK's default one (the "Delivery truck"
  emoji): FLTK's `imageFromText()`, which shows the dragged text, isn't
  ported, since `Fl::dnd()` never asks for it.
- A window shape's mask is 8 bits for an image, as in FLTK (soft
  edges), not the 1-bit mask the X11 and Windows backends get from
  `Window`; FLTK reads the image's pixels at its drawing size, fldtk at
  its data size, and honors the image's row length (`ld()`).
- A window's icon `NSImage` is made from the window's icons (or the
  default ones) each time it is shown, through a `CGImage`, as the
  Windows backend makes its `HICON`s; FLTK keeps one `NSImage` per
  window and one for the default icon, filled from an
  `NSBitmapImageRep`. So `icon()` and `freeIcons()` apply at once to a
  shown window, as on the other platforms; FLTK's Cocoa driver shows a
  changed icon only once the window is made again or leaves fullscreen.
- The state of `enableIm()`/`disableIm()` (`im_enabled`, and the text
  input document last set, which FLTK keeps in its application
  delegate's `currentDoc`) is module state.
- An OpenGL context (`GLContext`) is an `NSOpenGLContext` kept as a
  `void*`, so that the type means the same thing in every module.
- `GlWindow.capture()` reads the GL frame back with `glReadPixels()`
  before the swap, as on the other platforms; FLTK's Cocoa driver
  captures the window instead (`CGWindowListCreateImage()`), which needs
  the Screen Recording permission.
- A resize asked by the program updates the GL context after the view
  took its new size (`viewDidResize:`), where FLTK calls
  `Fl_Gl_Window::resize()` a second time.
- The file panel's sheet completion handler is a block literal made by
  hand (`fl.macos_native_file_chooser.sheetDone_`, following clang's
  block ABI), since D can't write Objective-C blocks; FLTK writes
  `^(NSInteger returnCode) { ... }`.
- The save panel's allowed file type (`useFilterExt`) is a `UTType`
  reached through its class object at run time, so programs don't link
  the UniformTypeIdentifiers framework.
- `dnd(true)` refuses drops outside the program
  (`draggingSession:sourceOperationMaskForDraggingContext:` answers
  None for them); FLTK's `dnd()` has no such option (see `fl.core.dnd()`).

FLTK bugs fixed along the way:

- `fltk2mac()` binary-searches a key table that isn't sorted by keysym,
  so `Fl::get_key()` missed some keys; fldtk searches the whole table, and
  finds letters in either case.
- Line dash lengths are kept in a `char`, which wraps for line widths of
  43 and more; fldtk keeps them as doubles.
- The geometry to restore after fullscreen or maximize is per window, as
  in FLTK; milestone 1 had kept one copy for all windows (fixed in the
  idiomatic pass).

## Behavior kept from FLTK

Observed on macOS and, as far as is known, the same in FLTK's own macOS
driver, so left as it is:

- **`gl_draw()` text needs a viewport the size of the window.** Its
  texture is placed assuming the viewport is the window, as FLTK's
  `display_texture()` does: after `GlWindow.ortho()`, which sets a much
  larger viewport, the text lands outside the window.
- **A `GlWindow`'s constructor ends its group**, as `Fl_Gl_Window`'s
  does: call `begin()` before creating widgets to put in it.
- **The save panel asks before replacing a file, even without
  `saveasConfirm`.** FLTK's save delegate answers
  `panel:userEnteredFilename:confirmed:` with the name behind a prefix,
  so that the panel sees no existing file, and removes the prefix
  afterwards. On macOS 26 the panel calls the delegate (a trace showed
  `okFlag` YES and the prefixed answer) and asks anyway: the panel runs in
  another process, and the delegate's answer no longer skips the
  question. AppKit has no public option for it.
- **New windows may open as tabs.** A titled, resizable window gets the
  "automatic" tabbing mode, as in FLTK (`Fl_Sys_Menu_Bar`'s default
  Window menu style). With the user's "Prefer tabs when opening
  documents" setting at "Always", macOS then opens each new window as a
  tab of the front one. `SysMenuBar.windowMenuStyle(tabbingModeNone)`
  before the first window is shown turns tabbing off.
- **Menu windows are at the normal window level**, ordered in front of
  the other windows, as FLTK's `makeWindow()` leaves them; only modal
  windows and tooltips get a higher level.
- **`dnd()` returns before the drag ends**, unlike on Linux and Windows:
  `beginDraggingSessionWithItems:` returns at once, and AppKit runs the
  drag within the next event wait, which returns once the drag ends. The
  widget that started the drag gets `Event.release` then. (A comment in
  FLTK's `draggingUpdated:` says `Fl::dnd()` doesn't return until the
  drop, which the check contradicts; it probably dates from the older,
  blocking `dragImage:` API.)

- **A new window opens on the main screen**, not on the screen that has
  the focus or the mouse cursor: `createWindow()` cascades it from the
  main screen, as `Fl_Cocoa_Window_Driver::makeWindow()` does.
- **A fullscreen window is sized by AppKit.** On a MacBook with a notch,
  a fullscreen window is 1728 x 1084 points on a 1728 x 1117 screen,
  below the camera housing; fldtk reports the size AppKit gave, as
  FLTK's view-resize handling does. The checks don't compare it with the
  screen's size.
- **Cmd+Q closes the windows one by one**, as the Quit item does: a
  window whose callback doesn't hide it stops the quitting, and the
  program goes on. (This entry said, before the system menu bar was
  ported, that Cmd+Q didn't quit; that was a bug of the port, see "Bugs
  found after the idiomatic pass". FLTK 1.4 may behave differently: only
  FLTK 1.5's source was compared.)

## Verification

What was checked, and how:

| Check | Result |
|---|---|
| `dub build` (`macos-default`) | builds `libfldtk.a` |
| A dub project depending on fldtk by path | links and runs |
| `rdmd buildsamples.d` | 152 built, 15 skipped, 0 failed (151 and 16 before the system menu bar) |
| Every built program run for 2 seconds | all keep running, except two that exit printing their usage (they need a file argument) |
| Every built program closed with its title bar's close button (System Events) | no crash among the 152 (before the system menu bar) |
| `menubar` and `sudoku` (they use a `SysMenuBar`) run for 3 seconds | both keep running |
| `source/macos-checks/widgets.d` | the window, captured, shows every widget correctly; font and screen metrics are sensible |
| `source/macos-checks/drawing.d` | the capture shows every primitive, image and widget correctly |
| `source/macos-checks/input.d` | a click reaches a button's callback; a click focuses an input; typed `H`, `é`, `1`, `2`, Backspace leave `Hé1` |
| `source/macos-checks/closing.d` | closing the window as its close button does (`performClose:`) ends `run()` normally |
| `source/macos-checks/features.d` | 30 checks pass (including FLTK's wait, help and diagonal cursor pixmaps as the current cursor): maximize, unmaximize, fullscreen, fullscreen off, iconize and show (fldtk's state and AppKit's agree, and the size comes back to 400 x 300); `border(false)` and `border(true)` on the shown window (title bar, title and icon back), refused while fullscreen; the text clipboard both ways with `pbcopy` and `pbpaste`; `awake()` from another thread; `addFd()` on a pipe; cursors set; a subwindow's red box seen in `captureWindow()` |
| `source/macos-checks/interaction.d` | 10 checks pass, driven through System Events: the full-screen and minimize buttons, typing, Option+E then E typing `é`, Cmd+A, Cmd+C and Cmd+V, a scroll wheel event scrolling a `Scroll`, Cmd+Q closing the window |
| `source/macos-checks/file_chooser.d` | 35 checks pass (the last 8: three files chosen with Down and Shift+Down, `browseSaveDirectory` with its name, a subwindow dimmed while the panel is up and back after, no main window then the panel run modally with Return and Escape typed from another thread; a watchdog ends a panel still up after 12 seconds), on real panels shown as sheets, pressed with Return and Escape through System Events: an open panel's title (its message), the filter popup's items, its delegate showing `.txt` files and folders, then `.c` files, then all files, "Show hidden files", OK choosing the preset file, the chosen filter kept, Cancel; `browseMultiFile`'s multiple selection; `browseDirectory` choosing the preset folder; a save panel's preset name and folder, its filter popup on `filterValue()`, `useFilterExt` changing `notes.md` to `notes.txt`, the saved path; the save delegate's answer for an existing file, with and without `saveasConfirm` |
| `source/macos-checks/dnd.d` | 11 checks pass: through the window view's dragging methods, with a stand-in `NSDraggingInfo`: a text drop (`\r\n` turned into `\n`), a drop of two files (paths, one per line, `%20` decoded), a refusing widget (None, no drop), a drag leaving the window (`dndLeave`); with mouse events posted from another thread: selected text dragged from one `Input` to another, the source getting the release, `dnd()` returning before the drag ends |
| `source/macos-checks/popups.d` | 17 checks pass, with posted mouse and key events: a modal window is `modal()`, above the main window, which can't become key and ignores a click while the modal window takes one, and both are undone when it hides; a popup menu's window is in front of the main window and not key, Down then Return pick the first item, Escape picks nothing, the menu window goes; a tooltip shows when the mouse rests on its widget, above the main window and not key, and goes when the mouse leaves |
| `source/macos-checks/windows.d` | 13 checks pass: three windows stack in the order shown (`orderedIndex`), `show()` brings the first back to the front and key, `firstWindow()` follows; a window moved to the second screen is on it for fldtk and AppKit, keeps its size, and comes back; a subwindow moved and resized has the AppKit frame fldtk says, and follows its parent; an idle callback runs while the loop waits and stops once removed |
| `source/macos-checks/opengl.d` | 14 checks pass, reading frames back with `GlWindow.capture()`: a legacy 2.1 context, `pixelsPerUnit()` 2 on the Retina screen, the clear color, a child widget over the scene, `gl_draw()` text, a resize drawn at the new size, `swapInterval()`, `mode()` on the shown window (a new context), a GL subwindow in a plain window, a `modeOpengl3` window (a 4.1 core profile, its transparent GL1 view, the clear color) |
| `source/macos-checks/menu_items.d` | 17 checks pass, running items through AppKit: Hide (Cmd+H) hides the program, which comes back; Hide Others (Cmd+Option+H) and Show All have their actions; with "Prefer tabs: Always", the two windows are tabbed when shown, Move Tab To New Window takes one out; the tab items' enabled states before and after Merge All Windows; Show Next Tab and Show Previous Tab switch tabs, with the Window menu's checked entry following; Minimize |
| `source/macos-checks/images.d` | 11 checks pass, reading what the view draws: a `Bitmap` in the label color with its unset bits not drawn, a `Pixmap`'s color and its transparent part; `overlayRect()`'s dotted edges, gone after `overlayClear()`; a TIFF put on the clipboard with `sips` and `osascript`: `clipboardContains(clipboardImage)`, `paste()` delivering a 40 x 30 blue `RGBImage` |
| `source/macos-checks/shapes.d` | 12 checks pass (the last 4: a `Pixmap` shape; real clicks (`CGEventPost`) on the opaque part reaching the shaped window, on the transparent part the window below; the shadow on), reading what each shaped window's view draws (`cacheDisplayInRect:toBitmapImageRep:`): an RGBA disc shape removes the border, makes the window transparent, alpha 255 inside, 0 outside, partly transparent on the disc's soft edge; a `Bitmap` shape (left half); an RGB shape (white inside, black outside); the shape scaled when the window doubles in size |
| `source/macos-checks/icons.d` | 13 checks pass, reading the title bar's document icon button through AppKit and the color at the middle of its image: a window's own icon, `/<label>` represented, the icon at the button's size, the title unchanged; an RGB icon; the default icon for a window without one, not replacing a window's own; no icon without a label or a border; `icon()` and `freeIcons()` on a shown window, falling back to the default icon, then to none; the icon back after fullscreen |
| `source/macos-checks/input_methods.d` | 7 checks pass, asking Carbon's text input functions about the active document: its input sources aren't limited at first; `disableIm()` leaves only keyboard layouts, also for a second window focused afterwards; typed `abc` arrives; `enableIm()` removes the limit |
| `source/macos-checks/menubar.d` | 33 checks pass, reading the native menus through AppKit: the menus and their items, separators, key equivalents, disabled and invisible items; Open, Toggle and Radio B run from the native menu, with the `MenuItem` values and check marks following; a synthesized Cmd+O typed in the window; `add()`, `replace()` and `remove()` reaching the native menu; the Window menu's entries for an opened, renamed, chosen and hidden window; About's callback; a custom application menu item; a synthesized Cmd+Q closing every window |
| Linux and Windows, semantic check with `-unittest` | 0 errors, as on `v1.1.3` |

Not tried: the features listed under "Status" as ported but not tried.
`dub test`: 137 modules pass on macOS (see "Bugs found after the
idiomatic pass").

The screen couldn't be captured from the terminal (no Screen Recording
permission), hence the capture through the windows' own view bitmaps.
The checks that use System Events need the Accessibility permission.

## Checks

`source/macos-checks/` holds twenty check programs, in the `macos-checks`
subpackage: one dub configuration per program, named after its file.
From the fldtk folder, this builds the library if needed, then builds and
runs one:

    dub run :macos-checks --compiler=ldc2 --config=widgets

`dub build` instead of `dub run` only builds it, as `build/check_widgets`;
`dub build :macos-checks --print-configs` lists them. `rdmd buildchecks.d`
builds them all, or those named (`rdmd buildchecks.d printing pen`), and
reports which built, were up to date or failed, with LDC (`DC` for
another LDC); `--force` rebuilds what is up to date. The programs run
from the fldtk folder, where `widgets` and `drawing` save their captures
in `build/`. `--compiler=ldc2` matters: dub's default compiler on this
Mac is dmd, which would rebuild `libfldtk.a` with dmd too. Each
program's header has the command with its own name:

| Program | What it does | Care |
|---|---|---|
| `widgets` | shows a few widgets, saves the window to `build/check_widgets.png`, prints font and screen metrics | |
| `drawing` | draws every kind of primitive, text, images and composite widgets, saves the window to `build/check_drawing.png` | |
| `input` | posts mouse and key events to the window, prints what the widgets received | moves the real mouse cursor to each click, since FLTK reads the pointer position from the cursor: don't move the mouse |
| `closing` | closes its window as the close button does, prints that `run()` returned | |
| `features` | window states, `border()` on a shown window, the clipboard, `awake()`, `addFd()`, cursors, a subwindow in a capture; prints PASS or FAIL for each | overwrites the clipboard; takes about 25 seconds, during which its window goes fullscreen (twice) and is minimized |
| `popups` | a modal window, a popup menu and a tooltip, with posted mouse and key events; prints PASS or FAIL for each | moves the mouse cursor: don't touch the mouse |
| `windows` | stacks three windows, moves one to the second screen and back, moves a subwindow, runs an idle callback; prints PASS or FAIL for each | the screen steps need two screens (skipped otherwise) |
| `interaction` | drives the program through System Events: title bar buttons, typing, a dead key, Cmd+A, Cmd+C, Cmd+V, the wheel, and Cmd+Q last | needs the Accessibility permission; overwrites the clipboard; types into its own window: don't touch the keyboard or mouse; a tool that focuses the window under the cursor (AutoRaise, for example) must be stopped; types Cmd+Q only if it is the active program, so that it can't quit another |
| `shapes` | shows windows shaped by an RGBA image, a `Bitmap`, an RGB image and a `Pixmap`, reads the alpha of what their views draw, clicks a shaped window; prints PASS or FAIL for each | needs the Accessibility permission; clicks with the real mouse: don't touch the mouse |
| `opengl` | shows GL windows, reads back what they drew; prints PASS or FAIL for each | |
| `menu_items` | runs the application menu's Hide and the Window menu's tab items through AppKit; prints PASS or FAIL for each | hides the program for a second; merges its windows into tabs |
| `images` | draws a `Bitmap`, a `Pixmap` and the overlay rectangle, pastes an image from the clipboard; prints PASS or FAIL for each | replaces the clipboard with an image |
| `icons` | gives windows icons and default icons, reads the title bar's document icon through AppKit; prints PASS or FAIL for each | takes about 8 seconds, during which a window goes fullscreen |
| `input_methods` | calls `disableIm()` and `enableIm()` and asks the text input system what they changed; types `abc`; prints PASS or FAIL for each | needs the Accessibility permission; types into its own window (only while it is the active program): don't touch the keyboard |
| `file_chooser` | shows file panels as sheets, and once without a main window, checks how they were set up, types keys in them; prints PASS or FAIL for each | needs the Accessibility permission; types into the panels (only while it is the active program) for about 50 seconds: don't touch the keyboard; creates and removes `/tmp/fldtk_fnfc_check` |
| `dnd` | drops a text and files on widgets through the view's dragging methods, then drags text between two `Input`s with posted mouse events; prints PASS or FAIL for each | needs the Accessibility permission; moves the mouse cursor and drags with it for about 5 seconds: don't touch the mouse |
| `menubar` | builds a `SysMenuBar`, reads and runs the native menus through AppKit (not System Events), the Window menu, About, a custom application menu item, synthesized Cmd+O and Cmd+Q; prints PASS or FAIL for each | replaces the menu bar while it runs; ends by closing its windows with Cmd+Q |
| `interactive_terminal` | runs programs in an `InteractiveTerminal`: output, input, exit statuses, signals, the pseudo-terminal's size, posted key events typed into a shell; prints PASS or FAIL for each | |
| `pen` | posts synthesized tablet events (proximity, hovering, touch, drawing, barrel buttons, the eraser, two pens) to subscribed widgets, a subwindow's, a widget refusing the pen and a plain button; prints PASS or FAIL for each | moves the real mouse cursor (out of its window, and onto the two widgets that get the pen as a mouse), and puts it back: don't move the mouse |
| `printing` | writes PDF documents with `PdfFileSurface` and a `Printer` (a session saving to a file) and renders them back; shows the print and PDF panels as sheets and cancels them through AppKit; copies a window with `CopySurface`; runs the application menu's Print Front Window items; prints PASS or FAIL for each | replaces the clipboard with an image; shows the print panel three times for a moment; writes and removes `/tmp/fldtk_print_check` |

Before `features`, `interaction`, `images` or `printing`, save the clipboard, and restore it
afterwards (text only: anything else on the clipboard is lost):

    pbpaste > /tmp/clip_backup.txt
    ... run the check ...
    pbcopy < /tmp/clip_backup.txt

They are kept while the backend is new; they can go once fldtk's own
tests cover the same ground on macOS.

## Next steps

- **Milestone 2, system integration.** Its first steps are done:
  trying what was ported (the items listed under "Verification"; the
  rest of the "ported but not tried" list under "Status" remains), and
  the system menu bar, drag and drop, the native file chooser, and
  `enable_im()`/`disable_im()`, window icons, window shapes and
  `use_border()`; modal windows, popup menus, tooltips, stacking,
  screens, subwindows, idle callbacks, the application and Window menus'
  items, more of the file chooser, bitmaps, pixmaps, the overlay
  rectangle, pasting images and more of the shapes were tried. What
  remains: CJK input and the few items left under "Status"'s "ported
  but not tried".
- **Milestone 3:** done: OpenGL windows (`Fl_Cocoa_Gl_Window_Driver.mm`;
  the 14 OpenGL samples build and start), printing and PDF output
  through Quartz (`Fl_Cocoa_Printer_Driver.mm`), and pen input
  (`Fl_Cocoa_Pen_Driver.mm`, with synthesized events and a Wacom
  tablet); still to do by hand:
  printing on paper and saving from the panels.
- **Fluid on macOS:** it builds and runs, but hasn't been tried much;
  the instability found by hand so far was fixed. Trying Fluid on macOS
  is next.
