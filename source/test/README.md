# Test programs

D versions of FLTK's `test/` programs, plus fldtk's own (see "Programs
not in FLTK" below) — a much larger, more
exhaustive set of programs than `source/examples/`, whose job is
closer to stress-testing widget behavior and edge cases than
demonstrating clean API usage. Many of these were written to reproduce
or guard against a specific bug, or to exercise a corner of a widget's
behavior a typical application would never touch.

Not every program here is meant to be *read* as a good example of how
to write an fldtk application — some intentionally do unusual things
to probe a specific behavior. If you're looking for idiomatic usage
examples instead, see `source/examples/`.

## Building

```
rdmd buildsamples.d test          # every test program
rdmd buildsamples.d test cube     # a single one, by name
```

Binaries land in `build/` under their own name (`build/cube`, ...). A
program is simply a `.d` file here that defines `main()` — there is no
manifest and nothing to register; add a file and it is picked up on
the next run. See `docs/BUILDING.md` at the repo root for the full build
model, including how a helper module shared between several programs
(`CubeView.d`, `fracviewer.d`, `resize_arrows.d`)
gets pulled in automatically.

On Windows, `list_visuals` (it lists X11 visuals) is skipped, printing
why when you build.

`forms` is FLTK's XForms demo written with fldtk's own widgets: the
XForms compatibility layer it was written for is not part of fldtk.

## Programs not in FLTK

- `svg_animation`: SVG images that move. Each frame the program writes
  the SVG text for what should be on screen and shows it as a new
  `SvgImage`, so the pictures (a wind gauge following a slider, and a
  sea at sunset whose waves grow with the wind) stay sharp at any scale.
- `gl_capture`: captures a single-buffered and a double-buffered window,
  each holding GL subwindows, three ways (`captureWindow()`,
  `ImageSurface.draw()`, printing), to show which paths include the GL
  pixels.
- `svg_gradients`: SVG gradients in bounding-box units, rotated, scaled
  and moved with `gradientTransform`, each labelled with how it should
  look.
- `gl_text`: text in a GL window, through textures or through the
  platform's bitmap fonts (switched while it runs), and rotated text
  drawn both in a plain window and over a GL scene.
- `value_wheel`: every value widget, changed with the mouse wheel (10
  steps a notch, 1 with Shift, 100 with Ctrl), with a readout of the
  last change.
- `bind_variables`: widgets bound to plain variables with `bind()`: a
  slider, a value output and a text field sharing one `int`, a check
  button on a `bool`, a text field on a `string`, and a value output
  following a variable a timer changes.
- `compact_buttons`: a bar of `compact()` buttons for each button kind
  with a frame (plain, radio, light, return) and one mixing kinds, with
  a scheme choice to see them in every box style.
- `arc_width`: `fl_rect()`, `fl_arc()` and `fl_pie()` at line widths
  from the default to 8, each on a grey square the size of its box, to
  show where a wide line falls and that a pie's size doesn't change.
- `markdown_viewer`: a `MarkdownDialog` showing a Markdown file, by
  default fldtk's `README.md`, with the contents bar listing its
  headings. Its links lead on through the tutorials and the other
  documents.
- `markdown_editor`: a Markdown editor, the text on the left and the
  formatted page on the right, which follows the typing and the
  scrolling. The Format menu writes the markup for every element the
  page shows, with the usual shortcuts (Ctrl+B bold, Ctrl+I italic,
  Ctrl+1 to 6 headings, Ctrl+K a link, ...; the welcome text lists
  them all); a link to another `.md` file opens it in the editor.
  `build/markdown_editor [file.md]`. Designed in Fluid
  (`markdown_editor.fl`): the window, the menus with their shortcuts
  and callbacks, and the functions for the files.
- `theme_designer`: the seed of the theme designer in
  `THEMING-ROADMAP.md`. A gallery of mock widgets (buttons, a choice,
  check and radio buttons, text fields, a slider, a frame) drawn with
  the roadmap's parametric box primitive, from one `Theme` struct in
  `theme_render.d`. The controls on the right are bound to that struct:
  presets (the roadmap's five, approximations of Windows 95 and 11,
  macOS, GTK, Motif and FLTK's five schemes, and Random, which makes a new
  theme to start from), light angle (or Follow the sun: from your
  latitude, longitude and the direction you face, the light follows the
  real sun and the background takes the sky's colours; Hours ahead shows
  the rest of the day), shadow blur, focus
  ring width and relative size (larger or smaller than the box), font and size, the
  background and selection colours, and per part (button, field, frame)
  the colours, radius, relief, bevel, edges, press, hover, drop shadow and
  border width. The top row shows normal, hover, pressed, focus and
  disabled side by side; the widgets below light up under the pointer,
  press, toggle and take the focus. Print as D writes the theme to the
  terminal. The FLTK scheme choice switches the scheme of the controls
  on the right, to compare an FLTK preset with the real scheme. Designed
  in Fluid (`theme_designer.fl`); the mock widget
  classes are in `theme_render.d`.
- `widget_gallery`: every widget of Fluid's widget bin, in the bin's
  order and in the default scheme, each with its bin icon and name, one
  tab per bin group: the pictures for `docs/TECHNICAL_REFERENCE.md`.
  `build/widget_gallery --capture docs/widgets`, run from the
  fldtk folder, writes those pictures as PNG files and quits. They are
  checked in; run it again when a widget's look changes.

## The `unittests` program

`unittests.d` plus its 14 `unittest_*.d` tab files together form one
program (`build/unittests`) — a browsable GUI harness of small,
focused widget tests, not to be confused with this project's own
`dub test` (Phobos-style `unittest {}` blocks in `source/fl/`). See
`README-unittests.md` for how to add a new tab.

Unlike every other multi-file program here, the tabs don't get pulled
in by `dmd -i` automatically — each one self-registers into
`unittests.d`'s registry via a module constructor
(`static this() { new UnitTest(...); }`) rather than being imported by
it, so there's no import edge to follow. `buildsamples.d` knows to
include `unittest_*.d` explicitly for this one program; see that
script's own `extraSources` table.

## Naming conventions

Matching FLTK's own convention, with `-` replaced by `_` throughout (D
file/module names can't contain a hyphen, unlike C++ filenames) — see
`source/examples/README.md`'s own "Naming conventions" section for the
full pattern (`xxx_simple.d`, `xxx_<technique>.d`, `howto_<technique>.d`).
Most files here are simply named after the widget or feature they
exercise (`table.d`, `scroll.d`, `clipboard.d`, ...).

## Bugs

Found one? Please report it:
https://github.com/sxmboer/fldtk
