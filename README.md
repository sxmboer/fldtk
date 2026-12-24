# fldtk

[//]: # (This file is best viewed using a markdown reader https://md-reader.github.io/install)

**fldtk** (Full-D-toolkit) is a complete GUI toolkit for the D programming
language: a library of widgets, layouts, images and drawing, and Fluid, a
graphical GUI designer with an integrated code editor. You design a window
in Fluid, write your code in its Code Editor amid the D code Fluid
generates, and press F5 to build and run the program. fldtk is written
entirely in D, so a program links only against the system's own libraries
(Xlib, OpenGL, ...), and the same source builds and runs on Linux and
Windows.

fldtk is based on [FLTK](https://www.fltk.org/), the Fast Light Toolkit,
and has its look and feel. It started as a port of FLTK and Fluid, and has
grown into a toolkit of its own, expressed in idiomatic D: callbacks are
delegates, labels are `string`s, memory is garbage-collected, and choices
are enums. Bugs found in FLTK along the way are fixed in fldtk.

## Example

``` D
import fl;
import std;

void main()
{
  auto win = new Window(300, 200, "Minimal fldtk Application");
  auto btn = new Button(50, 50, 200, 100, "fldtk");
  btn.labelsize(32);
  btn.callback((_){message("Hello, World!");});

  win.show();
  fl.run();
}
```

which produces a window with a clickable button and when you click it you get a message dialogue.

![A window with a clickable button](https://raw.githubusercontent.com/sxmboer/fldtk/main/docs/button.png)

## What is in the box

- **Widgets:** buttons, valuators and sliders, menus, text input and editing,
  browsers, tables, trees, tabs, scroll, pack, flex and grid layouts, an HTML
  viewer, a native Markdown viewer and editor, a terminal widget, file
  choosers, dialogs, and the rest of FLTK's widget set, with FLTK's box
  types and schemes (base, gtk+, gleam, plastic, oxy).
- **Themable**, with a completely revamped drawing model to give fldtk a modern look: rounded corners,
  soft shadows, gradients, transparent color, beveled edges, a focus ring and hover
  highlights. fldtk comes with four built-in themes as well as falling back to the original FLTK scheme when no theme is selected. Themes are completely controlled by a  set of parameters to give an almost infinite number of possible themes.  The new  theme
  designer allows you to make your own, which every fldtk program can use by name or save it as an internal set of parameters with your distributed program.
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
- **Fluid**, the graphical designer, and `fluid -c file.fl`, which
  writes a design's D code without opening a window. Fluid:
  - **runs your program with F5**: it saves the design, writes the D
    code, builds it with dub and starts the program, in seconds. It sets
    up a single-file program or a full dub project for you, or joins an
    existing one;
  - **lets you edit your code in the Code Editor**, amid the code it
    writes, exactly as F5 writes it, with D syntax highlighting and the
    selected widget's part highlighted;
  - **leads you to compiler errors**: a failed build selects the widget
    or code node the first error is about, opens its properties and
    shows its line in the Code Editor, with the compiler's messages in red
    under the lines they are about and in tooltips; a double-click on any
    other message in the Run window does the same for that one;
  - **keeps code simple**: five code nodes (Code, Function, Class,
    Conditional, Comment) for everything that isn't a widget, a
    Conditional wrapped around any selection, and files built into your
    program with D's `import("file")`;
  - **writes code that reads like hand-written code**, with names such
    as `alignLeft` and `whenRelease` and without default settings;
  - **edits faster**: Change To turns a widget into another kind in
    place, Ctrl-drag copies, and new widgets can stack below the
    selected one;
  - **sizeable** widgets are consistently marked and delineated in orange; 
  - **has its documentation built in**: the README, the tutorials and
    the Technical Reference open in Fluid's own viewer, Help on a node
    opens the reference at that kind of widget or code node, and a click
    on a tutorial's design opens it in Fluid. 

![Fluid: the project tree, the design window and the widget bin](https://raw.githubusercontent.com/sxmboer/fldtk/main/docs/fluid-overview.png)

## Highlights of v1.3.0

- **Themes: a new look for every widget.** One line gives every window
  of a program rounded corners, soft shadows, gradients, bevel edges, a
  focus ring, and buttons and fields that light up when  the mouse pointer hovers over them:

  ``` D
  theme("dark");            // every window, at once
  ```

  fldtk comes with four themes, Classic, Modern, Dark and Flat. It draws
  them itself, sharp and antialiased at any screen scale, the same on
  Linux and Windows, with no extra library. Users can pick a preferred theme for all
  their fldtk programs in `fldtk-options`, with `FLDTK_THEME=dark` or
  with `-theme dark`; a program that chooses its own look keeps it.
  Fluid has a theme choice in its Settings.
- **A new drawing model.** A theme is not code but a handful of parameter 
  and colours. Every box it draws, a button, a field or a frame, is the
  same shape, a rectangle with rounded corners, painted in up to five
  layers: the drop shadow, the face with its gradient, the lit edge, the
  shadowed edge and the border. One light direction serves the whole
  theme: highlights face it, shadows fall away from it, and a pressed
  button turns hollow under the same light. It's not a ray-tracing model, but the light direction driven parametrization makes physical sense and almost all randomly chosen set of parameters look pleasing to the eye. Each layer is worked out for
  every screen pixel from its distance to the shape's edge, which keeps
  edges and shadows smooth at 100%, 150% or 200% alike, and a box once
  drawn is cahced, so drawing it again costs a single copy. Widgets lie on
  the window as one surface: a shadow falls on the frame a widget sits
  on but never on the widget next to it, and the focus ring stays on
  top. Widgets of your own draw the same boxes with `drawThemedBox()`.
- **Design your own theme.** `fldtk-themes`, the theme designer, takes
  the theme you edit as its own look and shows every state of buttons,
  fields and frames next to real widgets and menus. Start from a
  built-in theme, a random one, or one of over forty look-alikes of
  desktops through the years (Windows 3.1 to 11, Mac from System 7,
  GNOME, KDE, NeXTSTEP, BeOS, Amiga and more). A theme can set the font
  and colours too, including see-through ones. Save it by name, and
  every fldtk program can use it by that name.

  More information: [`docs/THEMES.md`](docs/THEMES.md).
- **Six more widgets in Fluid's bin** complete the available widgets in the fldtk library:
  - **Color Chooser**: a colour picker to place in a window.
  - **Theme Choice**: lets the user switch the program's theme, with no
    code at all.
  - **Chart**: bars, lines or a pie of the program's values.
  - **Positioner**: a point dragged in a square, for two values at once.
  - **OpenGL Window** and **Cairo Window**: areas of the design that the
    program draws in itself for a better integrated design of a GUI window including making the drawing areas resizable. Fluid shows where they go and lets you define the drawing callback function.        
- **Smoother everyday use.** The mouse wheel picks the next item of a
  closed Choice and moves value widgets by one step a notch. Menus longer
  than the screen no longer run off the window so work  on Wayland too.

Every change in this and earlier releases is in
[`docs/CHANGELOG.md`](docs/CHANGELOG.md).

## Status

The library and Fluid run stably on **Linux/X11**, **Linux/Wayland** and
**Windows**; Linux binaries pick Wayland or X11 at run time. macOS is out
of scope for now because I don't have the hardware to test it. However, help is on the way and the next release will probably offer support for it so stay tuned.

[`docs/PORTING.md`](docs/PORTING.md) lists the state of every part of the
library that came from FLTK. Bugs found in FLTK itself are collected in the
`FLTK_ISSUES_n.md` files at the repository root (the highest `n` is the
latest); fldtk fixes them in its own code.

## Testing

About 900 D `unittest` blocks sit next to the code they check: about 750
in the library, spread over 145 of its 220 modules, and about 150 in Fluid.
They are run after every major change to fldtk, and you can run them
yourself from the repository root, in a desktop session:

    dub test                 # the library
    dub test :fluid          # Fluid

[`docs/BUILDING.md`](docs/BUILDING.md#running-the-tests) explains what they
cover and what the output means. The demo programs in `source/test/` show
each part of the toolkit working on screen.

## Direction

Release **v1.0.2** is the version that resembles FLTK as closely as
possible. If you know FLTK and want an easy move to D, use that release.

With newer versions, fldtk evolved  its own way, and it has grown well past what
FLTK offers: a designer that builds and runs your program with a single button (F5) and
leads you to compiler errors and crashes in your own code, a Code
Editor that edits your code amid the generated code, a visual layout
guiding system, native Markdown viewing and WYSIWYG editing, and D
features such as enums for choices, `foreach` over widgets and work in
the background. Fluid now supports all widgets and facilitates such things as backgrounding, setting timers and linking widgets to variables so multiple widgets can easily be linked to the same variable. fldtk has a completely new, modern  drawing engine for the widgets and  Fluid is completely redesigned and optimized for programming in D and has a much more logical layout in terms of keeping the order of the produced code. At the same time, the objective of Fluid is to offer D programmers
who are new to GUI programming the ease of a graphical designer,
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
packages for X11, Xft, Xrender, Xinerama, fontconfig, Xcursor, Xfixes, Xext, Xi, OpenGL,
GLU and zlib must be installed, which is the case by default on most
Linux distributions. Then, from the repository root:

    dub build                # the library: ./libfldtk.so
    dub build :fluid         # the Fluid designer: ./fluid
    dub build :options       # the settings program: ./fldtk-options
    dub build :themes        # the theme editor program: ./fldtk-themes
    dub run :demo            # builds the demo programs and starts the demo
    rdmd buildsamples.d      # build the demo programs yourself: ./build/*
    
    

New to fldtk? Start with the [tutorials](docs/TUTORIALS.md).
[`docs/BUILDING.md`](docs/BUILDING.md) has the details, including how to compile your own
programs against the library and the Windows instructions.
fldtk builds with dmd (the default), ldc and gdc: set `DC=ldc2` or
`DC=gdc` in front of the commands above to use another compiler for the
library, Fluid and the demo programs alike. An optimized fldtk library offers almost no noticeable speed gain. However, for an optimized release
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
- [`docs/THEMES.md`](docs/THEMES.md): the built-in themes, and designing your own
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
