# fldtk

[//]: # (This file is best viewed using a markdown reader https://md-reader.github.io/install)

**fldtk** (Full-D-toolkit) is a complete port of [FLTK](https://www.fltk.org/), the
Fast Light Toolkit GUI system, to the D programming language. It is not a binding layer: the
toolkit is reimplemented as native D code, so the only things it links against are
the system's own libraries (Xlib, OpenGL, ...), not a compiled FLTK. It also
includes a port of Fluid, FLTK's UI designer, which exports D source files
instead of C++.

fldtk has the look and feel of FLTK, and its API mostly follows FLTK's,
expressed in idiomatic D: callbacks are delegates, labels are `string`s, memory is
garbage-collected, and `Fl_Widget` is `fl.widget.Widget`. Bugs found in FLTK along the way are fixed in fldtk.

## Example

``` D
import fl;
import std;

void main()
{
  auto win = new Window(480, 320, "Minimal fldtk Application");
  auto btn = new Button(150, 100, 200, 100, "fldtk");
  btn.labelsize(32);

  win.show();
  fl.run();
}
```

which produces a window with a clickable button.

![A window with a clickable button](https://raw.githubusercontent.com/sxmboer/fldtk/main/docs/button.png)

## What is in the box

- **Widgets:** buttons, valuators and sliders, menus, text input and editing,
  browsers, tables, trees, tabs, scroll, pack, flex and grid layouts, an HTML
  viewer, a native Markdown viewer and editor, a terminal widget, file
  choosers, dialogs, and the rest of FLTK's widget set, with FLTK's box
  types and schemes (base, gtk+, gleam, plastic, oxy).
- **Images**, decoded natively in D: PNG, JPEG, GIF (including animated), SVG,
  BMP, ICO, XPM, XBM and PNM.
- **OpenGL** windows (with FLTK widgets drawn over them) and the GLUT
  compatibility layer.
- **Platform services:** clipboard, drag and drop, multi-monitor and scaling
  support, input methods, pen and touch input, printing, and output to
  PDF, PostScript, SVG and images.
- **Cairo and Pango:** `CairoWindow` and the full Cairo and Pango APIs, built
  in on Linux and optional on Windows (see [`docs/BUILDING.md`](docs/BUILDING.md)).
  fldtk itself draws through Cairo, with text through Pango, on Wayland,
  and on X11 when asked to (`FLDTK_GRAPHICS=cairo`).
- **Fluid**, both the interactive designer and the headless
  `fluid -c file.fl` converter that writes D source. Besides the
  familiar FLTK designer, fldtk:fluid:
  - **runs your program with F5**: it saves the design, writes the D
    code, builds it with dub and starts the program, in seconds. It sets
    up a single-file program or a full dub project for you, or joins an
    existing one;
  - **leads you to compiler errors**: a failed build selects the widget
    or code node the first error is about, opens its properties and
    shows its line in the Code Editor, with the compiler's messages in red
    under the lines they are about and in tooltips; a double-click on any
    other message in the Run window does the same for that one;
  - **lets you edit your code in the Code Editor**, amid the code it
    writes, exactly as F5 writes it, with D syntax highlighting and the
    selected widget's part highlighted;
  - **keeps code simple**: five code nodes (Code, Function, Class,
    Conditional, Comment) for everything that isn't a widget, a
    Conditional wrapped around any selection, and files built into your
    program with D's `import("file")`;
  - **writes code that reads like hand-written code**, with names such
    as `alignLeft` and `whenRelease` and without default settings;
  - **edits faster**: Change To turns a widget into another kind in
    place, Ctrl-drag copies, and new widgets can stack below the
    selected one;
  - **has its documentation built in**: the README, the tutorials and
    the Technical Reference open in Fluid's own viewer, Help on a node
    opens the reference at that kind of widget or code node, and a click
    on a tutorial's design opens it in Fluid.

![Fluid: the project tree, the design window and the widget bin](https://raw.githubusercontent.com/sxmboer/fldtk/main/docs/fluid-overview.png)

[`docs/PORTING.md`](docs/PORTING.md) tracks the port file by file: what is complete, what
is partial and why, what is deliberately left out, and what a platform such
as Wayland doesn't allow; nearly every module is complete. Suspected bugs
in FLTK itself, found while porting, are collected in
the `FLTK_ISSUES_n.md` files at the repository root; the highest `n` is
the latest batch.

## Highlights of v1.2.0

- **Edit your code in Fluid's Code Editor.** The code you write (Code
  nodes, callbacks, setup and finalize code) is edited in place, amid the
  code Fluid generates, which stays locked so the design stays valid.
  Renaming a widget, function or class renames every use of it.
- **Crashes say where they happened**, with a stack trace naming the
  source line. After F5, the Code Editor opens at the line where the
  error happened and marks it with the error message, as it does for a
  compiler error.
- **A native WYSIWYG Markdown editor.** The Markdown editor widget is a
  full word processor for Markdown: type on the formatted page and see
  headings, lists, tables, links and pictures as they will look, with
  the familiar format keys (Ctrl+B, Ctrl+I, ...) and table rows and
  columns added and removed from a right click. The Markdown text can
  be shown beside the page, or hidden altogether (Shift+Tab). It is
  drawn by fldtk itself, so it needs no web browser or browser engine.
- **Forms called like functions**: `Window.showAndWait()` shows a form as
  a modal dialog and returns the button that was pressed.
- **A new visual guiding system in Fluid's design window.** A grid that
  widgets snap to, orange markers for what grows and what moves when the
  window is resized, and positioning guides that show every alignment a
  dragged widget meets. Flex and Grid settings take effect as you type.
- **Two new tutorials** (form design and resizing; menus and files) and a
  two-minute [Getting Started](docs/GETTING_STARTED.md).

Every change in this and earlier releases is in
[`docs/CHANGELOG.md`](docs/CHANGELOG.md).

## Status

The library and Fluid run stably on **Linux/X11**, **Linux/Wayland** and
**Windows**; Linux binaries pick Wayland or X11 at run time. macOS is out
of scope for now because I don't have the hardware to test it.

## Direction

Release **v1.0.2** is the version that resembles FLTK as closely as
possible. If you know FLTK and want an easy move to D, use that release.

From here on, fldtk goes its own way, and it has grown well past what
FLTK offers: a designer that builds and runs your program with F5 and
leads you to compiler errors and crashes in your own code, a Code
Editor that edits your code amid the generated code, a visual layout
guiding system, native Markdown viewing and WYSIWYG editing, and D
features such as enums for choices, `foreach` over widgets and work in
the background. Later releases are for D programmers
who are new to GUI programming and want the ease of a graphical designer,
presented in the simplest, easiest-to-understand way, much like what Visual
Basic did for many people in its day. The rule is KISS: keep it simple.
Where FLTK's way and a simpler way differ, the simpler way wins, so expect
fldtk to move away from FLTK over time.

Simple also means portable: a program written with fldtk, or designed in
Fluid, builds and runs from the same source on Linux and Windows, without
platform-specific code in the program and without extra libraries to
install beyond what the system provides.

## Building

You need a D compiler (dmd, ldc or gdc) and `dub`. On Linux the development
packages for X11, Xft, Xinerama, fontconfig, Xcursor, Xfixes, Xext, Xi, OpenGL,
GLU and zlib must be installed, which is the case by default on most
Linux distributions. Then, from the repository root:

    dub build                # the library: ./libfldtk.so
    dub build :fluid         # the Fluid designer: ./fluid
    rdmd buildsamples.d      # the demo programs: ./build/*
    dub build :options       # the settings program: ./fldtk-options
    dub run :demo            # builds the demo programs and starts the demo

New to fldtk? Start with the [tutorials](docs/TUTORIALS.md).
[`docs/BUILDING.md`](docs/BUILDING.md) has the details, including how to compile your own
programs against the library and the Windows instructions.
fldtk builds with dmd (the default), ldc and gdc: set `DC=ldc2` or
`DC=gdc` in front of the commands above to use another compiler for the
library, Fluid and the demo programs alike. For an optimized release
build, use ldc or gdc. Released versions of dmd (up to 2.114) can't
optimize fldtk yet, because of a dmd bug that is fixed in dmd's git
repository ([dlang/dmd#23802](https://github.com/dlang/dmd/issues/23802))
but not yet released. A second dmd bug, wrong code for `throw` of a
`?:` whose condition compares with an enum member
([dlang/dmd#24530](https://github.com/dlang/dmd/issues/24530)), is also
fixed in dmd's git repository but not yet released; fldtk avoids the
construct, so it doesn't affect building fldtk with any dmd. See
[`docs/BUILDING.md`](docs/BUILDING.md#choosing-the-compiler).

## Documentation

- [`docs/BUILDING.md`](docs/BUILDING.md): building and using the library, Fluid and the samples
- [`docs/GETTING_STARTED.md`](docs/GETTING_STARTED.md): a two-minute look at Fluid and its windows
- [`docs/TUTORIALS.md`](docs/TUTORIALS.md): step-by-step tutorials, from a first Fluid program on
- [`docs/TECHNICAL_REFERENCE.md`](docs/TECHNICAL_REFERENCE.md): every widget, code node and library function a program uses
- [`docs/CHANGELOG.md`](docs/CHANGELOG.md): what each release added
- [`docs/PORTING.md`](docs/PORTING.md): porting status, module by module
- [`docs/CONVENTIONS.md`](docs/CONVENTIONS.md): how FLTK maps onto D, and the design decisions behind it
- [`docs/FLUID_DIALECT.md`](docs/FLUID_DIALECT.md): the `.fl` dialect Fluid reads and writes for D
- [`docs/TRANSLITERATION_GUIDE.md`](docs/TRANSLITERATION_GUIDE.md): converting FLTK's C++ `.fl` files to D
- [`docs/BENCHMARKS.md`](docs/BENCHMARKS.md): performance comparisons with FLTK. This document is not very up to date

## Contributing

Bug reports and pull requests are welcome. Where fldtk behaves differently from
FLTK, that is often on purpose: fldtk fixes the FLTK bugs it inherits and takes
the simpler way where it can. Anything fldtk doesn't do yet, or does only in
part, is listed in [`docs/PORTING.md`](docs/PORTING.md).

## License

[Boost Software License 1.0](LICENSE_1_0.txt).
