# fldtk changelog

What each release added, newest first. Release **v1.0.2** is the version that
resembles FLTK as closely as possible; later releases take fldtk its own way
(see the README's Direction section).

## v1.3.0

What's new since v1.2.1.

### Library

- **Themes**, a new way of drawing next to FLTK's schemes.
  `theme("modern")` gives every widget a new look: the built-in themes
  Classic, Modern, Dark and Flat draw the boxes of buttons, fields and
  panels (rounded corners, gradients, bevel edges, soft shadows, a focus
  ring) and set the colours, antialiased and sharp at any scale, on every
  platform and with no extra library. Buttons and fields light up under
  the pointer. Menus get a themed edge, and their highlighted item and
  the open menu-bar title are drawn as themed boxes in the selection
  colour. A program can also build its own `Theme` and apply it with
  `theme(t)`. Users pick a theme in `fldtk-options` (Theme), with
  `FLDTK_THEME=dark` or with `-theme dark`; a program that chooses its own
  scheme or theme keeps its look. A theme is drawn in place of the
  scheme, which comes back when the theme is set to none. Fluid has
  `--theme` and a Theme choice in its Settings.
- **Themes of your own** in `~/.config/fldtk/theme.prefs`: a group per
  theme, in the same format as the other `.prefs` files, with colours
  written `#rrggbb`; a setting left out takes the Modern theme's value.
  They are chosen by name like the built-in ones, everywhere a theme can
  be chosen, and listed in `fldtk-options` and Fluid's Settings. A
  program reads and writes them with `loadTheme()` and `saveTheme()`.
- **A theme can set the font and text colour:** its `fontName` (in
  `theme.prefs`, `fontName:Noto Sans`) is the family every widget's
  labels and text use in place of the standard font, while their sizes
  stay their own; its `text` colour is theirs, on the background and in
  buttons, fields and frames alike.
  fldtk-themes has a Font choice listing the installed families, which
  `fontFamilies()` returns to any program.
- **fldtk-themes**, the theme designer (`dub build :themes`): its window
  takes the theme as you edit it, shows every state of buttons, fields
  and frames side by side next to real widgets and menus, and saves the
  theme by name in `theme.prefs`. Start from a built-in theme, one of
  yours, a random one, or one of over forty look-alikes of desktops
  through the years (Windows 3.1 to 11, Mac from System 7, GNOME, KDE,
  NeXTSTEP, BeOS, Amiga and more) and colour palettes. Link sets a
  parameter for buttons, fields and frames at once; Copy as D gives the
  theme as D source. The demo program's Theme Designer button starts
  it.
- **Themed widgets lie on the window as one surface:** a box's shadow
  falls on the frame or track it lies on but never on the box next to
  it, whether that is a neighbouring widget or a part of the same widget
  (a scrollbar's knob and arrows, tabs, a counter's buttons), and a
  focus ring stays on top of its neighbours. A pushed scrollbar arrow,
  counter or adjuster button, file input path button or tab looks
  pressed. Dials get the theme's look as round boxes, and a clock's
  hands cast their shadow the way the theme's buttons do.
- **`fl.theme`** also offers the box primitive itself: `drawThemedBox()`
  draws a box from a `Theme` and its parameters, for widgets that draw
  their own.
- **See-through theme colours:** a theme's faces, borders and focus ring
  can let what is behind them show, from invisible to opaque. Such a
  colour is made with `rgba(0x3b82f6, 0.5)` and written `#3b82f680` in
  `theme.prefs`; colours written as before stay opaque. The focus ring
  has a colour of its own (`focusColor`), which starts as the selection
  colour. The theme designer picks opacity with the colour.
- **`colorChooser()` can show the colour while it is picked:** given a
  `changed` delegate, it calls it with every colour the user tries and
  with the starting colour again on Cancel. The theme designer uses it,
  so the preview follows the colour chooser.
- **`colorChooser()` asks for an opacity** too when given one: the
  dialog shows an Opacity slider, and the samples show the colour over a
  checkerboard.
- **The colour chooser has a saturation bar** next to the brightness
  bar, from grey to the full colour. `ColorChooser` is 20 pixels wider
  for it: 215x115 is now its natural size.
- **Every dialog is double buffered,** like the windows Fluid makes:
  the colour chooser, `message()`/`ask()` and their kin, the colour map
  of `showColormap()` and the PDF page-format dialog no longer flicker
  while they are redrawn. In Fluid, Live Resize and the widget bin's
  drag preview are too.
- **`ThemeChoice`**, the theme counterpart of `SchemeChoice`: a choice
  listing "none", the built-in themes and your own from `theme.prefs`,
  which switches the theme of every window. A callback the program
  gives it runs after the theme has changed.
- **An adjuster's arrow keys reach all three speeds:** an arrow key
  changes the value by one step, with Shift by 10 and with Ctrl by 100,
  as its three buttons do.
- **Images with transparency draw faster on X11:** they are blended on
  the X server with the RENDER extension instead of reading the window
  back, which speeds up themed windows most. fldtk now links libXrender,
  which comes with Xft.
- **Choice and the mouse wheel:** turning the wheel over a closed `Choice`
  picks the next item (wheel down) or the previous one (wheel up), as if
  it was chosen from the dropdown; items inside submenus count too, and inactive items are skipped.
- **Gentler mouse wheel on value widgets:** a wheel notch over a slider,
  dial, value input, counter, spinner, roller or positioner now changes
  the value by one step instead of ten; Ctrl makes it 5 steps (was 100)
  and Shift a fifth of a step, for values without a fixed step. The
  adjuster scales its buttons' speeds the same way. Fluid's number fields
  (position, size, Flex and Grid) step by 1 a notch and by 5 with Ctrl.
- **`GlWindow.setDrawCb()`:** a GL window takes its drawing code as a
  delegate, as a `CairoWindow` does, instead of a subclass overriding
  `draw()`.
- **A `Positioner`'s axes can share one range:** `minimum()`,
  `maximum()` and `step()` set both at once; `xstep()` and `ystep()`
  read the steps back.
- **`ColorChooser`'s modes have names:** `chooser.mode(hexMode)`, with
  `rgbMode`, `byteMode`, `hexMode` and `hsvMode`, which `colorChooser()`
  takes too.
- **`--help` in every program with options:** fldtk-options, the test
  and example programs and the developer tools read their options with
  `std.getopt`, so each has `-h`/`--help` and long option names.
  fldtk-options keeps its short switches (`-Uzoom=1.5`, `-LS`, `-hzoom`)
  and also takes `--user=`, `--system=`, `--list=`, `--force` and
  `--info=`.

### Fluid

- **Color Chooser and Theme Choice in the widget bin** (Other) and the
  New menu: a colour picker to place in a window, its rgb, byte, hex or
  hsv fields chosen with Subtype, and a choice that switches the
  program's theme with no code at all.
- **OpenGL Window and Cairo Window in the widget bin** (Other) and the
  New menu: an area of the design that the program draws in, with GL or
  with Cairo, through the draw callback set in its Setup code
  (`o.setDrawCb(...)`). The design window shows where it goes; the
  drawing appears when the program runs. A Cairo Window needs fldtk
  built with Cairo.
- **Chart and Positioner in the widget bin** (Other and Valuators) and
  the New menu: a chart of the program's values, its kind (bar, line,
  pie...) chosen with Subtype, and a point dragged in a square for two
  values at once, its range set with Minimum, Maximum and Step.

### Fixes

- **Windows programs link with Visual Studio installed:** fldtk no
  longer names the msvcrt120 C runtime, which only dmd's own libraries
  have; dmd chooses the runtime itself, so programs and `dub test` link
  with or without Visual Studio.
- **Fluid resizes widgets made of parts whole:** dragging the edge of a
  Color Chooser, Spinner, Input Choice, Text Display or Editor, Tree,
  HTML or Markdown View, Markdown Editor or Terminal in the design
  window lays out its scrollbars, fields and panes as the program does,
  also with Resizing Applies Resizable Attribute off.
- **`fl.flush()` paints on Windows:** a program that calls `redraw()`
  and `fl.flush()` without going back to the event loop now sees its
  window updated, as on Linux.
- **Number fields under a theme draw completely:** a `ValueInput`
  (such as the colour chooser's fields) no longer shows white
  patches or half-drawn numbers when its value changes or it is clicked.
- **Compact buttons under a theme** show the bar's whole shadow and
  focus ring; the edge buttons no longer cut them off at their own
  borders.
- **Themed boxes drawn outside a widget** (a tree's selected row, drawn
  with `drawBoxAt()`) no longer crash the program.
- **Long menus scroll on Wayland:** a menu longer than the screen now
  fits on the screen on every platform and scrolls inside: rest the
  pointer on the arrow in its first or last row, use the mouse wheel, or
  page through it with PgUp and PgDn; Home and End go to its first and
  last item.
  On Wayland such a menu used to stay put at the bottom of the screen
  and jump around at the top.
- **Wide dashed lines on X11:** a dashed or dotted line wider than 85
  pixels (a width of 29 at 300%) no longer draws its dashes short, or
  solid at some widths; each dash is drawn up to 255 pixels long, the
  most X allows.

### Removed

- **Fluid's Scheme setting:** Fluid's Settings choose its look with the
  Theme choice only. `fluid --scheme` still sets a scheme for one run.
- **The gtk+, gleam, oxy and plastic schemes are deprecated** and will
  be removed in a coming release; base stays. They still work, and the
  theme designer has a theme that looks like each of them ("Like FLTK's
  schemes" in Start from). `SchemeChoice` and fldtk-options' Scheme
  setting are deprecated with them; use `ThemeChoice` and the Theme
  setting.

## v1.2.1

What's new since v1.2.0.

### Library

- **Clock colors:** a clock's hands, hour marks and the rim of a round
  dial are all drawn in its `selectionColor()`, so one color changes the
  whole drawing; before, only the inside of the hands took it and the
  rest was always black.
- **`Window.pixelsPerUnit()`:** every window now tells how many pixels one
  unit of length takes on its screen. Before, only `GlWindow` had it. Use it to
  convert mouse coordinates to pixels, or to see when an offscreen drawn into
  the window needs `rescaleOffscreen()`.
- **`XPMImage`, `XBMImage` and `PNMImage` read from memory:** like the
  other image classes, each has a `(name, data)` constructor, for example
  for `cast(immutable(ubyte)[]) import("icon.xpm")`.
- **Widgets bound to variables:** `slider.bind(&volume)` keeps a widget
  and a plain variable of your program in step without callback code.
  When the program changes the variable, the widget shows it at the
  next pass of the event loop; when the user changes the widget, the
  variable takes its value just before the callback, so the widget's
  `when` decides when: a slider while it is dragged, a text field when
  you leave it. Numbers, `bool` and `string` variables can be
  bound, several widgets can share one variable, and the variable stays
  a plain variable, so an existing program needs no change to get a GUI
  (`fl.bind`, `build/bind_variables`).
- **Timer:** `new Timer(0.5)` calls its callback every half second until
  `stop()`; `start()` runs it again, and setting `interval` changes the
  pace, 0 stopping it. The callback gets the timer, so `o.stop()` ends it
  from inside (`fl.timer`).
- A repaint benchmark: `build/valuators --benchmark=N` redraws its window N
  times and quits, and `benchmarks/valuators-fltk.fl` does the same in FLTK,
  so `time` compares the two drawing the same widgets
  (`BENCHMARKS.md`, "Repaint benchmark").
- Faster drawing: a label's text is measured once per draw instead of
  twice, drawing labels, clips and polygons allocates far less memory,
  and the drawing state is global instead of thread-local. Labels with
  Cairo/Pango text gain the most. With Cairo on X11, a repaint no longer
  waits for the X server to report the window's size, so the program
  draws the next frame while the server is still drawing the last. `fl_draw_shortcut` and
  `fl_graphics_driver` are now `__gshared`: rebuild programs that use
  them.

### Fluid

- **Properties in D's order and words:** the Function, Class, Code,
  Conditional and Timer pages show the comment first and then the
  declaration, as the generated code has them, and a widget's code
  buttons read comment, callback, setup, finalize. Functions and widget
  names get one access choice, `private`, `public` or `protected`, in
  place of `static`/`global`/`local`.
- **Grid pages:** the Grid Child tab lists Location, Span, Align and
  Min. Size, in the order the code places the widget, and its alignment
  menus read left, center, right, fill (and top, bottom) instead of
  constant names. Every field of the Grid and Grid Child tabs has a
  tooltip that says how the grid's rows and columns and each widget's
  cell work together.
- **One set of groups:** the New menu and the widget bin sort the widgets
  into the same groups under the same names (Groups, Other; Clock and
  Timer in Other, Terminal in Text, Value Output in Valuators), and use the same
  widget names (Text Editor, Scrollbar, Submenu). A window's X Class is
  now called App ID, the name the desktop groups the program's windows
  under.
- **When, in words:** the Callback page's When row has a menu of the
  combinations that make sense for the selected widget, such as "On Enter, always" for an input or "On release, if
  changed" for a slider, with its default marked, and next to it a
  small toggle for each of the five `when` bits, named in its tooltip.
  A toggle that does nothing for the widget is greyed out; Closed is
  only for a group in a Tabs, where it gives its tab a close button.
- **D attributes:** a Function has an Attributes field, written before
  its return type, with boxes for `override`, `static`, `final` and
  `abstract` on methods; the Class page has boxes for `final` and
  `abstract`, and the Conditional page a Predefined menu with `if`,
  `else`, `static if`, `version` and `debug`. The `declare "C"` box is
  gone: write `extern (C)` in the Attributes, as older projects that used
  it now get when opened.
- **Module line:** the generated file starts with `module name;`, named
  after the file, with characters D doesn't allow in a name replaced by
  `_` (`my-design.d` gives `module my_design;`). A label or tooltip with
  the word "module" in it no longer breaks `dub test`.
- **Bind to:** the D tab has a "Bind to" field under Name. Type the name
  of a variable of your program, such as `volume`, and the widget and
  the variable stay in step with no callback code, through `bind()`
  (see Library). The variable has to be module-level, declared or
  imported in a Code block at the top.
- **Timer node:** the widget bin's Other group has a Timer, next to the
  Clock, as has New > Other. It goes in a function or among a window's widgets, with an
  interval in seconds and a callback; it starts when the window is made
  (an interval of 0 leaves it stopped) and its name lets the program call
  `start()` and `stop()` (`build/stopwatch`).
- **Callback page greyed out where it does nothing:** for a widget that
  never calls its callback (a Box, a Group, a Pack, Flex, Grid, Scroll or
  Wizard, an Output, a Clock, a Progress bar, a Chart, a TextDisplay or a
  Terminal) the callback button on the D tab is greyed out. Code already
  there stays editable.
- **Images are read with `import()`:** the generated code names a widget's
  image file, `import("pictures/logo.png")`, instead of holding a copy of
  its bytes. The generated file stays small and every build takes the
  file as it is now. The Storage choice in the image options (the "..."
  button next to the Image field) can still embed the file's bytes or its
  pixels, for a generated file that must stand alone. Images can come
  from any folder: Fluid gives the compiler their folders, in the dub
  header and in a dub project's `dub.sdl`, and a changed image rebuilds
  the program.
- **Designs build from any folder:** the dub header and Set Up dub
  Project give the compiler the design's folder with `dflags "-J..."`
  instead of `stringImportPaths`, which dub scanned to the bottom. A
  design in a folder holding folders it may not read (a home folder) no
  longer fails with "Permission denied" when its code reads a file.

### Fixes

- **A Clock added to an open window ticks:** it starts its timer when it
  is first drawn, not only when its window is shown.
- **SVG as raw pixels:** an SVG image whose storage is "embed raw
  pixels" (`compress_image 0`) got an empty pixel array in the generated
  code and showed as a broken image. It now gets the drawing's pixels.
- **Progress in Fluid:** its Minimum, Maximum and Value can be set on
  the GUI tab and show on the canvas. A new Progress starts empty, as it
  does in the program; before, the canvas alone showed it half full. The
  Color and Select Color tooltips say which part of the bar each colours.
- **Bind to and Select Color greyed out where they do nothing:** Bind to
  only for widgets with a value (a Box or a Group has none, and binding
  one would not compile), Select Color not for a Box. A binding already
  set stays editable, so it can be cleared.
- **Several widgets selected:** a change in the Properties window goes
  only to the selected widgets that have that property. Setting Minimum
  with a slider and a box selected no longer gives the box a
  `minimum()` call that does not compile; the same goes for Down Box,
  the text font, size and color, Shortcut, Slider Size, Value and Bind
  to.
- **A button's Value is 0 or 1:** any other number entered for a button
  or menu item is written as 1, where 0.5 gave code that did not
  compile.
- **Change to and Bind to:** changing a bound widget into one without a
  value, such as a Tabs into a Group, drops the binding instead of
  generating a `bind()` that does not compile.
- **File Input's Down Box** can be set: it is the box of its path
  buttons.
- **A Timer's Interval** takes only a number of 0 or more. Fluid takes
  anything else back, such as `-1`, or `.` and `1e`, which made code that
  didn't compile.
- **Round clocks in Fluid:** the Subtype of a Clock or Clock Output is
  Square or Round; a round Clock is a `RoundClock`. Color and Select
  Color say they are the face and the hands, and Bind to is greyed out
  for a Clock, which sets its own time.
- **Clock Output in Fluid:** it has the Clock's icon in the widget tree
  and the New menu, and Help opens the Technical Reference's Clock
  section, which now covers both.

### Removed

- **Widget user data:** `Widget.userData` and Fluid's User Data field
  are gone. A callback delegate carries whatever it needs; for widgets
  made in a loop, build each delegate in a small function, such as
  `auto picker(int i) { return (Widget w) { pick(i); }; }`, so each keeps
  its own `i`. An older design's User Data is kept in the widget's setup
  code, as a comment. `TreeItem.userData` stays.
- **Fluid's external editor:** the Code page's Edit Externally button and
  the External Editor and Use for Code Nodes settings are gone. Code is
  edited in the Code Editor, or on the Code page itself.

## v1.2.0

What's new since v1.1.3.

### Highlights

- **The Code Editor edits code.** The Code View is renamed Code Editor
  (Edit > Show Code Editor, Alt+C).
  - In the Source tab you can edit the code you wrote in place: Code nodes,
    callbacks, setup and finalize code, comments. The generated code around
    it is locked, so the design stays valid.
  - The tree selection and the properties panel follow the cursor. Changes
    show both ways at once.
  - You can also edit these in place:
    - A widget's name, position, size and label in its construction line.
    - A Conditional node's header.
    - A function's return type, name and parameters.
    - A class's name and base class.
  - Renaming a widget, function or class renames every use of it in the
    project.
  - Three background shades show what you can edit (Settings > Style).
- **MarkdownEditor widget** (`fl.markdown_editor`): the Markdown text and the
  formatted page side by side, and you can type in either one. The page works
  like a word processor (Ctrl+B/I and so on). The `markdown_editor` demo
  builds a program around it.
- **`Window.showAndWait()`:** shows a form as a modal dialog and returns the
  button that was pressed (or null if the window was closed). You call a form
  like a function.
- **Crashes say where they happened.** A null object or an integer
  division by zero now prints an error with a stack trace that names the
  source line. When a program started with F5 crashes, Fluid jumps to that
  line and marks it with the error message.
- **New docs:** Getting Started, Tutorial 5 (form design, resizing and
  scaling) and Tutorial 6 (menus and files: a tiny notepad).

### Library

- The text cursor blinks in every editing widget. fldtk-options has a
  "Blinking" setting (`FLDTK_CURSOR_BLINK`, 0 = steady), and
  `fl.core.cursorBlink(ms)` sets it per program. Overwrite mode shows a box
  cursor.
- `TextDisplay`/`TextEditor` start with an empty `TextBuffer` of their own, so
  `buffer(new TextBuffer())` is no longer needed.
- `TextEditor`: Ctrl+Backspace and Ctrl+Delete delete a word.
- A Bell command setting (fldtk-options, `FLDTK_BELL_COMMAND`) for computers
  whose system bell can't sound.
- Markdown viewer:
  - A contents bar of the page's headings.
  - Pages with many pictures open much faster, because images are loaded as
    they scroll into view (Tutorial 5: about 1 s, was about 7 s).
- The 256-colour picker names each swatch in a tooltip.
- The PNG decoder is about 3× faster.
- `PieceEditor` (`fl.piece_editor`): a text editor whose text is a list of
  pieces, some editable, some locked; the program hears which piece was
  edited. Fluid's Code Editor is built on it.
- Windows: a D error thrown in a callback, or a crash in the program's own
  code (an access violation, an integer division by zero), ends the program
  with its message and stack trace, as on Linux (before, an error in a
  callback was printed and the program kept running, and a crash ended it
  without a word).

### Fluid

- Grid and layout:
  - When the layout preset sets a grid, it shows as dots, and edges snap to
    it.
  - Arrow keys step to the next grid position (Ctrl+arrow moves 1 pixel).
  - New widgets start on the grid and keep the layout's gap from each other.
- Resizing:
  - Sparse orange dotted lines show the resizable widget's edges. The
    Resizable button and the project tree mark it in orange too.
  - Layout > Synchronized Resize is renamed "Resizing Applies Resizable
    Attribute", and it now works.
- A window's Modal/Nonmodal buttons are now one choice: Normal / Stays on
  top / Modal.
- Widgets in a Flex:
  - A single Flex Size field (0 = not fixed).
  - Resizable is greyed out inside a Flex or Grid, where it has no effect.
- All Flex and Grid number fields are formula fields: whole pixels, mouse
  wheel steps.
- Positioning guides show every alignment a dragged widget meets.
- The selection stays in step everywhere. Edit > Select None (Ctrl+Shift+A)
  clears it.
- Clearer names: Build Errors, Use Positioning Guides, Show Overlapping Areas,
  Layout > Layouts. The User settings tab is now Style.
- Tooltips for the Settings > Layout fields, the Size Range row, Resizable,
  and a menu item's Divider button (it was labelled Hotspot).
- Generated code:
  - Keeps your indentation.
  - Puts the opening brace of `if` blocks and callbacks on its own line.
- `.fl` files save multi-line callbacks as readable blocks. Older files still
  load.
- The Run window says in red when a program ended with an error (green when
  it ended normally). Double-clicking a stack-trace line jumps to it.
- Help menu: Getting Started, Tutorials, Technical Reference, README, About.
- New > Text has the Markdown Editor; Text Display is under New > Browsers.

### Fixes

- The mouse wheel only acts on the widget under the mouse. Before, it could
  change some other widget in the same group or window.
- A Flex shows changes to its gap, margins or fixed sizes made at runtime
  right away.
- Fluid keeps RGB colours set on a widget (they used to be read back as
  black).
- A window or group has only one resizable widget, and the design window
  follows a change to it at once.
- Grid and Grid Child edits take effect at once, can be undone and mark the
  project modified.
- Fluid's design window can always be resized.
- File > New From Template shows the Instance Name field again.
- Layout suites saved as a User Preference are restored when Fluid starts.
  Suites stored in the project mark it modified when they change.
- F5 no longer fails with "Permission denied" for a design in the home
  folder.
- Markdown viewer: a list number stays on its line when that line starts with
  an image.
- Markdown viewer: above 100% zoom, a code span or bold text no longer
  overlaps the text before it.
- Windows (GDI): a full circle drawn with `arc()` is drawn whole (it used to
  be one pixel).
- Cairo: the program's `antialias()` choice is no longer reset by fills and
  lines.

### Removed

- MergeBack (menu item, setting, tag lines in generated code,
  `-m`/`-mb`/`-mi`). Editing in the Code Editor replaces it. Projects with
  `mergeback 1` still load.

## v1.1.3: Fluid shows you where the compiler found the error

- **Compiler errors point at the design.** When F5's build fails, Fluid
  selects the node that wrote the line the first error is about, opens
  its properties and shows the Code View scrolled to that line. The
  Code View marks the compiler's messages in red, the line numbers and
  the word each message points at, until the design changes, and shows
  the messages themselves, as the compiler wrote them, under the lines
  they are about and in a tooltip on those lines (Settings > General >
  Errors). Double-clicking any other message about the generated code
  in the Run window does the same for that one; this works with dmd's
  and gdc's messages.

  ![The Code View with the compiler's messages under the lines they are about](https://raw.githubusercontent.com/sxmboer/fldtk/main/docs/tutorial02/fig09.png)
- **Five code nodes instead of nine.** Besides widgets, a design now has
  just Function, Class, Code, Conditional and Comment nodes. A Code node
  is raw D written where it stands: imports and module variables at the
  top, fields in a Class, statements in a Function or among a window's
  widgets. A Conditional wraps its children in `if`, `else`,
  `static if`, `version` or `debug`, at any level. Older `.fl` files are
  converted as Fluid reads them. See
  [`docs/FLUID_DIALECT.md`](FLUID_DIALECT.md#the-five-code-nodes).
- **Files built into your program.** Fluid's dub projects name the
  design's folder as a string import path, so a Code node can embed a
  file with D's `import("logo.png")` or `enum help = import("help.md");`.
- **Enums for choices.** Name the options of a radio-button group, a
  Choice or a menu in an enum, and read and set the choice as a member of
  that enum: `sizes.selectedRadioButton!Size`, `choice.add!Size()`,
  `choice.selected!Size`, `menubar.add!Size("View/Size")`. An
  `@ItemText("Extra large")` on a member gives its item a text of its
  own. `selectedButtons` gives a group's check buttons that are on.
- **`foreach` over widgets and items.** `group.widgets`,
  `window.allWidgets`, `browser.lines`, `tree.allItems`,
  `menubar.items("File")` and `grid.rowWidgets(0)` are arrays, so
  `foreach` and Phobos work on them:
  `window.allWidgets.filter!(w => w.changed)`.
- **Work in the background.** `runInBackground()` runs a slow
  computation on another thread and hands its result to a function on
  the GUI thread, greys out the button that started it until it is done,
  and can report progress to a progress bar
  (`examples/howto_run_in_background.d`).
- **Drawing that cleans up after itself.** `useColor()`, `useFont()`,
  `useLineStyle()`, `clipTo()` and `saveMatrix()` change the drawing
  state until the end of the block, then put it back, also on an early
  `return` or an exception.
- **Pen support for Windows, Wayland, and X11.** Pressure, tilt and the
  eraser now reach programs on X11 too.
- **Smoother windows.** Windows made in Fluid are double buffered, so
  they don't flicker while they are redrawn.
- **A native Markdown viewer.** A Markdown View widget, with D code
  highlighted, shows documents in your own programs, with Back, Forward,
  find, text size and Reload (F5).
- **Documentation inside Fluid.** Fluid shows Help > fldtk README, the
  tutorials and the new [Technical Reference](TECHNICAL_REFERENCE.md)
  in that viewer. The Technical Reference describes every widget with a
  picture of it (taken from `test/widget_gallery`); right-click a node in
  the tree and choose Help on it to open the reference at that kind of
  widget or code node. A link to a `.fl` file opens that design in
  Fluid, so the tutorials' finished designs open with a click.
  Tutorials 1 to 4 are updated, and Tutorial 3 now ends with the chosen
  option kept as a member of an enum.

## v1.1.1 and v1.1.2: ready to use straight from dub

- **Fluid in one command.** `dub run fldtk:fluid` fetches fldtk, builds
  Fluid and starts it, from any folder. Fluid's own dialogs are generated
  automatically during the build, with no setup step first.
- **The demos in one command.** `dub run fldtk:demo` builds every demo
  program and starts the demo program, which starts the others from one
  window.
- **Programs that just run.** A program that adds fldtk with
  `dub add fldtk` builds and runs with a plain `dub run`: the fldtk
  library is placed next to the program, and the program finds it there.
- **Your choice of compiler.** fldtk, Fluid, fldtk-options and the demo
  programs build with dmd (the default) and, on Linux, with LDC or GDC; set `DC=ldc2` or
  `DC=gdc` to switch. LDC and GDC also build optimized releases. See
  [Choosing the compiler](BUILDING.md#choosing-the-compiler).

## v1.1.0: press F5 to run the compiled application almost instantly

Fluid is now fully integrated with the dub infrastructure for a seamless,
truly **lightning-fast** workflow.

Fluid now takes care of all the hassle to set up a dub project, add the
necessary library dependency and so on. You can literally get a brand new GUI
project going in under a minute. By just pressing **F5** Fluid will export the
D code, compile and run. With the fast compile times of dmd, your
application will launch in seconds for testing. Adding a GUI to an existing
program? Fluid will honor an existing dub project and add the necessary
infrastructure. The run console monitors the compilation and offers control to
stop the program.

![The Run (F5) button in Fluid](https://raw.githubusercontent.com/sxmboer/fldtk/main/docs/run-button.png)

Fluid offers two project modes: a single file, the generated .d file building on its own, for a quick and easy
start, or a full dub project folder with as many files as you like.

Once saved, a Fluid-generated dub project can be launched from a terminal by `dub run`.

And after you close Fluid, your program is simply there: a native binary
in the project folder that you start like any other program, with no
interpreter, virtual machine, browser or runtime to install first.

### Also new in v1.1.0

- **Your program's output, live.** What your program prints with
  `writeln()` shows in the Run window line by line, as it happens.
- **Change To.** Turn a widget into another kind in place, such as a
  Slider into a Value Slider, from the right-click menu in the tree or on
  the canvas, or from the Style tab. The tree's right-click menu also
  has Cut, Copy, Paste, Duplicate, Delete, Earlier and Later.
- **Copy widgets by dragging.** Ctrl-drag a selection to copy it.
- **Smarter placement.** New widgets land where you expect them, inside
  groups and when you add several in a row.
- **Generated code that reads like hand-written code.** Alignment, When
  and colors appear as names (`alignLeft`, `whenRelease | whenChanged`,
  `red`), and default settings are no longer written out. A unittest
  places every kind of node in every kind of container, so nothing in a
  design goes missing from the generated code.
- **Drop pictures and files.** A picture dragged from another program,
  such as a browser or an office program, arrives as an image, on Linux
  (X11 and Wayland) and on Windows. Dropped files arrive as plain paths,
  one per line, on every platform.
- **fldtk-options: one place for every program's settings.** A new
  program (`dub build fldtk:options`) shows and changes the settings
  every fldtk program reads when it starts, for you or for every user of
  the computer: the scheme, the zoom, tooltips, visible keyboard focus,
  dragging text and, on Linux, Wayland or X11 and Xlib or Cairo drawing.
  It also works from the command line (`fldtk-options -h`).
- **Sharp at any zoom.** Lines, rectangles, arcs and loops have the
  width the zoom asks for, and images are resampled smoothly, on screen,
  in print and in SVG output. The zoom can be set in steps of 1%.
- **Text in every script, in print too.** PostScript output prints text
  in every script, right to left included. With Cairo, every font face
  Pango knows is available, each under its own name.
- **Number widgets that behave.** The mouse wheel works on every number
  widget: 10 steps a notch, 1 with Shift, 100 with Ctrl, always within
  the range. A Value Output is for output only.
- **Four tutorials.** Tutorials 1 to 3 are rewritten around F5 and dub
  projects, and Tutorial 4 is new: a bill splitter built from a Spinner,
  a Value Input, a Value Slider and Value Outputs.
- **More complete.** A great number of gaps were closed and bugs fixed,
  among them dashed lines and filled polygons in OpenGL, window shapes
  from a pixmap, round indicators in the Gleam scheme, and window titles
  that change at runtime on Windows.
- **Changed:** `Chart.insert()` and `replace()` count positions from 0,
  as D does. `ValueOutput.soft()` is removed. After updating fldtk, run
  `dub build` in the fldtk folder once: a program's build no longer
  rebuilds the library.

## v1.0.5

- **Tutorials.** [`docs/TUTORIALS.md`](TUTORIALS.md) starts a series of
  step-by-step tutorials for newcomers: a first Fluid program, a Fluid
  program as a dub project of its own, and buttons, shortcuts and groups
  (built on Windows). More are planned.
- **Simpler builds for your own programs.** A dub project selects fldtk's
  new `program` configuration and links the one `libfldtk.so` in the
  fldtk folder, so rebuilding fldtk updates every program; `fluid -c`
  writes that into its dub header. A `Makefile` at the repository root
  turns `example.fl` or `example.d` into a program with just
  `make example`.
- **PDF output.** `PdfFileSurface` writes widgets and windows to PDF, with
  vector lines, selectable text and images at their own resolution:
  through Cairo and Pango on Linux, through "Microsoft Print to PDF" on
  Windows.
- **The mouse wheel changes values.** Every value widget (sliders,
  rollers, dials, counters, spinners, adjusters, value inputs and
  outputs, the positioner) follows one rule: up or right increases, 10
  steps a notch, 1 with Shift, 100 with Ctrl. A vertical slider now has
  its maximum at the top.
- **Zoom on every platform.** Ctrl +/- steps through the zoom levels,
  Ctrl-Shift +/- by 1%, Ctrl-0 resets; the chosen zoom is remembered on
  Windows as well as Linux, and `FLDTK_SCALING_FACTOR` sets the starting
  zoom.
- **More complete.** PNG decodes every colour type including interlaced
  and colour-keyed images; SVG gradients follow the specification; GL
  windows can be captured and printed, and GL text works without
  textures and rotated; X11 works under window managers without EWMH;
  typed non-ASCII text works without an input method.

## v1.0.3 and v1.0.4

- **Wayland support is ahead of FLTK's.** fldtk's native Wayland driver
  needs no libdecor (and so no GTK): it draws its own title bar where the
  compositor leaves that to the program. Fractional desktop scales are
  drawn exactly, window icons, the desktop bell, clipboard change
  notification and OpenGL through EGL all work.
- **Multi-monitor setups with a different scale per monitor** (Wayland
  and Windows).
- **Multi-touch screens and pens.** Every finger can be followed on its
  own, pinch, turn, two-finger scroll and swipe gestures arrive as events
  on Windows, Wayland and X11; pens report pressure, tilt, twist, hover
  and the eraser on Windows and Wayland.
- **Modern looks.** Every icon and picture fldtk and Fluid draw themselves
  is SVG, so they look clean at any scale.
- **Fluid speaks D only**: a widget's code sections are the ones that
  mean something in D, `setup` and `finalize`.
- **Every FLTK demo, plus new ones.** All of FLTK's test and example
  programs run in fldtk (`source/test/`, `source/examples/`), except the
  one for the obsolete XForms compatibility layer, plus fldtk's own
  (`pen_test`, `touch_test`, `svg_animation`, `gl_text`, `value_wheel`,
  ...).
