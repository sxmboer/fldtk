# FLTK issues found while porting (third batch)

Entries found after the previous batch was shared with the FLTK team. New
entries go here, in the newest `FLTK_ISSUES_n.md`.

## Process

- An entry names the FLTK file and line, what is wrong, and why.
- **Reproduced in FLTK** says whether the bug has been shown in FLTK
  itself, built from a recent git pull of `~/Repositories/fltk`, rather
  than only read in its source or observed in fldtk's port of it:
  - **Yes, at `<commit>`**: an FLTK program built from that commit shows
    the bug. The entry says which program and what to do.
  - **No**: tried at that commit and it doesn't show. The entry says
    what was tried; the bug is then fldtk's own, or needs another setup.
  - **Not yet**: found by reading the source or seen in fldtk only.

  An entry is shared with the FLTK team only once it reads **Yes**.
- **FLTK status** is the outcome on FLTK's side: Open, Reported (with a
  link), Fixed (with the commit), or Not a bug.
- Nothing is filed on FLTK's tracker without explicit review first —
  filing is a visible action on a project fldtk doesn't maintain.
- Once an entry's outcome is known, its entry is updated rather than
  deleted.

| Entry | Reproduced in FLTK | FLTK status |
|---|---|---|
| `capture_gl_rectangle()` reads the back buffer after the swap | Not yet | Fixed |
| nanosvg applies `gradientTransform` after fitting an `objectBoundingBox` gradient to the shape | Not yet | Open |
| Help dialog's Find keeps finding the same match | Yes, at `3a049d826` | Open |
| Cairo text sits too low on a line with a CJK or emoji character | Not yet | Open |
| `Fl_Text_Display` without a style table highlights marked text as well as underlining it | Not yet | Open |
| `Fl_Group::draw_child()` skips a group whose children's outside labels reach into the clip | Not yet | Open |
| `Fl_Float_Input` refuses a pasted `1e5` that can be typed | Not yet | Open |
| Fluid's Size Range fields show the Values row's tooltips | Not yet | Open |
| Fluid's window Modal and Nonmodal buttons can both be on | Yes, at `17b5466d8` and in a 2026-07-21 build | Open |
| `Fl_Cairo_Graphics_Driver`: `fl_antialias(0)` is undone by the next rectangle, thin line or line style | Not yet | Open |
| macOS `Fl::get_key()`/`Fl::event_key(int)` miss lowercase letters and report another key for keys not in the table | Not yet | Open |
| Quartz and Xlib `line_style()`: dash lengths computed in a `char` wrap for wide lines | Not yet | Open |

### `Fl_Gl_Window_Driver::capture_gl_rectangle()` (`src/Fl_Gl_Window.cxx`): reads the back buffer after the swap

**Reproduced in FLTK:** Not yet. Seen in fldtk, whose capture was a
line-for-line port of this function: on X11 at a scale of 120%, the first
capture of a GL window came back black (or as an older frame) and a
second capture was right (`build/gl_capture`, "captureWindow()" pressed
twice).

**FLTK status:** Fixed in `270a82ca9`: `capture_gl_rectangle()` now
makes the window current, calls `draw()` (and `draw_overlay()`) and
reads the pixels without swapping. Before the fix:

`capture_gl_rectangle()` (lines 591-627) calls `glw->flush()`, which
draws a frame into the back buffer and swaps it to the screen, and then
calls `glReadPixels()`. For a double-buffered context the read buffer is
`GL_BACK`, whose contents after `swap_buffers()` are undefined: with a
flipping swap it holds the previous frame, or nothing yet after a
resize. Reading before the swap gives the frame just drawn.
`fl_capture_window()`, printing and image surfaces all reach GL through
this function.

**In the port**: `fl.gl_window.GlWindow.capture()` follows FLTK's fix:
it draws the window and reads the frame without swapping.

### `nsvg__createGradient()` (`nanosvg/nanosvg.h`): `gradientTransform` applied after the bounding-box mapping

**Reproduced in FLTK:** Not yet. Found reading the source; fldtk's port
behaved the same before the fix: with
`<linearGradient x1="0" x2="1" gradientTransform="rotate(90)">` on
`<rect x="10" y="20" width="100" height="40">`, the gradient runs top to
bottom but covers only 0.1 to 0.5 of its range, instead of 0 to 1. nanosvg is vendored by FLTK, so this may belong
upstream of FLTK, at github.com/memononen/nanosvg.

**FLTK status:** Open at `3a049d826`.

In `gradientUnits="objectBoundingBox"` (the default) the SVG specification
lays the gradient out in the shape's bounding-box units, applies
`gradientTransform` there, and then maps the box onto the shape.
`nsvg__createGradient()` (lines 821-904) first converts the gradient's
coordinates to user space with the box (lines 856-892), then multiplies
`data->xform` (line 896): the transform acts in user space, so a
`rotate(90)` turns the gradient about the user-space origin rather than
the box's corner in box units, and its length is the box's width
where the specification gives the height. A radial gradient's radius is scaled by the
box's diagonal (`sl`, line 867), so on a non-square shape it stays a
circle where the specification gives an ellipse.

**Deviated from in the port**: `fl.nanosvg.createGradient()` builds the
gradient in box units, multiplies `gradientTransform`, then the box, then
the shape's transform.

### `Fl_Help_Dialog` find callback (`src/Fl_Help_Dialog.fl` line 123): Find keeps finding the same match

**Reproduced in FLTK:** Yes, at `3a049d826`: in FLTK's help dialog,
pressing Enter in the find field again stays on the same match.

**FLTK status:** Open at `3a049d826`.

The callback is `find_pos_ = view_->find(find_->value(), find_pos_);`.
`Fl_Help_View::find(s, p)` searches from byte offset `p` inclusive and
returns the offset where the match starts, so the next Find starts at that
same match and returns it again: pressing Enter in the find field never
moves past the first match after the current position.

**Deviated from in the port**: `fl.html_dialog`'s `findCB()` continues at
the match's offset plus one, and starts over at 0 after the last match.

### `Fl_Cairo_Graphics_Driver::draw(const char*, int, float, float)` (`src/drivers/Cairo/Fl_Cairo_Graphics_Driver.cxx` line 1241): text sits too low on a line with a fallback-font character

**Reproduced in FLTK:** Not yet. Seen in fldtk, whose Cairo driver
placed text the same way: in `build/editor` with `FLDTK_GRAPHICS=cairo`,
a line starting with 京 had the bottom pixels of every character cut off,
and an underscore drew as a space.

**FLTK status:** Open.

The text is placed by translating up by `fd->ascent`, the ascent of the
font's fontset metrics, on the assumption that the layout's baseline is
that far below its top. Pango lays a line out with the largest ascent of
the fonts it actually uses, so a character taken from a fallback font
with a larger ascent (CJK, emoji) moves the baseline down: for "Sans 14px",
`pango_layout_get_baseline()` is 15 px for `R@390_` and 17 px for `京_`.
Everything on such a line is drawn that much below the requested
baseline, and a widget that clips to its line height (`Fl_Text_Display`,
`Fl_Input`) cuts off the bottom. `text_extents()` has the same offset in
its `dy`.

**Deviated from in the port**: `fl.cairo_graphics_driver`'s `showText()`
and `textExtents()` use `pango_layout_get_baseline()` of the layout being
drawn.

### `Fl_Text_Display::draw_string()` (`src/Fl_Text_Display.cxx` lines 2383-2412): marked text highlighted and underlined without a style table

**Reproduced in FLTK:** Not yet. Found by reading the source.

**FLTK status:** Open.

With a style table, a primary selection in a focused display gets the
plain background while there is marked text (`has_marked_text() &&
Fl::compose_state`, line 2385), so the input method's provisional text
shows only the underline drawn at line 2485. The branch for a display
without a style table (`else if (style & PRIMARY_MASK)`, line 2409) has
no such test: there the marked text gets `selection_color()` behind it
and the underline as well. On Wayland, typing a dead key or composing
with an input method in a plain `Fl_Text_Editor` shows the provisional
text highlighted like a selection.

**Deviated from in the port**: `fl.text_display`'s `drawString()` uses the
plain background for marked text in both branches.

### `Fl_Xlib_Graphics_Driver::pie_unscaled()` (`src/drivers/Xlib/Fl_Xlib_Graphics_Driver_arci.cxx` line 39) and `Fl_GDI_Graphics_Driver::pie_unscaled()` (`src/drivers/GDI/Fl_GDI_Graphics_Driver_arci.cxx`): a pie grows with the line width

**Reproduced in FLTK:** Not yet. Seen in fldtk's port of the same code
(`source/test/arc_width.d`).

**FLTK status:** Open.

On X11 a pie is drawn as `XDrawArc()` plus `XFillArc()`, and the
`XDrawArc()` uses the GC's current line width and dashes. GDI's `Pie()`
strokes its edge with the selected pen. After `fl_line_style(FL_SOLID, 8)`
a `fl_pie()` is therefore about 8 pixels larger than the same pie drawn
with the default line, while the Cairo and GDI+ drivers only fill it and
keep it the same size. A pie is a fill, so its size should not depend on
the line style.

**Deviated from in the port**: `fl.draw`'s `fl_pie()` (X11) and
`fl.gdi_graphics_driver`'s `pieUnscaled()` draw the edge with the default
line and put the line style back afterwards.

### `Fl_Group::draw_child()` and `update_child()` (`src/Fl_Group.cxx` lines 944-965): a child group is skipped although its children's outside labels reach into the clip

**Reproduced in FLTK:** Not yet. Seen in fldtk's port of the same code:
Fluid's Settings dialog after dragging another window across it, and
`smoke-tests/group_label_overhang.d`.

To test it in FLTK, save this program as `group_label_overhang.cxx`, the
FLTK version of `smoke-tests/group_label_overhang.d`:

```C++
#include <FL/Fl.H>
#include <FL/Fl_Window.H>
#include <FL/Fl_Group.H>
#include <FL/Fl_Input.H>
#include <FL/Fl_Button.H>

static Fl_Window *win;
static Fl_Group *group;
static Fl_Input *input;

static void change_cb(Fl_Widget *, void *) {
  input->label(input->label()[0] == '1'
               ? "2222 this label reaches out of its group:"
               : "1111 this label reaches out of its group:");
  // Repaint only the strip left of the group.
  win->damage(FL_DAMAGE_ALL, 0, group->y(), group->x(), group->h());
}

int main(int argc, char **argv) {
  win = new Fl_Window(520, 200, "Group label overhang");
  group = new Fl_Group(260, 30, 240, 80);
  group->box(FL_ENGRAVED_FRAME);
  input = new Fl_Input(330, 55, 150, 25, "1111 this label reaches out of its group:");
  group->end();
  Fl_Button *change = new Fl_Button(20, 150, 140, 30, "Change label");
  change->callback(change_cb);
  win->end();
  win->show(argc, argv);
  return Fl::run();
}
```

Build it against the local FLTK build and run it:

    B=~/Repositories/fltk/build
    c++ -I$B -I$HOME/Repositories/fltk -o group_label_overhang group_label_overhang.cxx -L$B/lib $($B/bin/fltk-config --ldflags)
    ./group_label_overhang

Press "Change label". Only the strip left of the group's frame is
repainted. If the bug is in FLTK, the label's start (the part left of the
frame) goes blank, and the label reads only from the frame onwards.

**FLTK status:** Open.

Both functions draw a child only if `fl_not_clipped()` is true for the
child's own box. When the child is an `Fl_Group`, its `draw_children()`
draws the outside labels of its own children in the space between each
child and the group's edge. A label larger than that space overflows it,
and its text then lies outside the group's box. A repaint of only that
area (an expose from a window dragged across it, or a
`damage(FL_DAMAGE_ALL, x, y, w, h)` of it) clears the background there but
never draws the label, since the group is clipped away; the area stays
blank until a larger repaint.

**Deviated from in the port**: `fl.group`'s `drawChild()`/`updateChild()`
also draw a group that doesn't clip its children when one of its
children, or such a child's outside label measured with
`measureLabel()`, is in the clip (`paintsInClip()`).

### `Fl_Input_::handle()` `FL_PASTE` (`src/Fl_Input_.cxx` lines 1273-1291): `Fl_Float_Input` refuses a pasted number that can be typed

**Reproduced in FLTK:** Not yet. Found reading fldtk's port of the same
code (`fl.input_.Input_.handle()`, `Event.paste`), which matches FLTK
line for line.

**FLTK status:** Open at `3a049d826`.

Typing into an `Fl_Float_Input` checks each character on its own
(`Fl_Input::handle_key()`, `src/Fl_Input.cxx` line 397): digits, the
characters of `legal_fp_chars` (`.eE+-`, plus the locale's decimal
point and signs when built with `HAVE_LOCALECONV`), and `0x` followed by
hex digits. Pasting checks the whole text against a number pattern
instead: an optional sign, digits, and only then an optional `.`
followed by digits and an optional exponent. The exponent is only looked
for inside the `if (*p == '.')` branch, so:

- `1e5` can be typed but not pasted (beep, nothing inserted), while
  `1.e5` and `1.0e5` paste;
- `0x1F` can be typed but not pasted;
- with a locale whose decimal point is `,` (`HAVE_LOCALECONV` and
  `setlocale(LC_NUMERIC, ...)`), `1,5` can be typed but not pasted.

`strtod()` accepts all of these, so the paste check is stricter than
both the typing check and the conversion the value goes through. Moving
the exponent test out of the `.` branch fixes the first case; the other
two need the paste check to accept what the typing check does.

To test it in FLTK, save this program as `float_input_paste.cxx`:

```C++
#include <FL/Fl.H>
#include <FL/Fl_Window.H>
#include <FL/Fl_Float_Input.H>
#include <FL/Fl_Output.H>

int main(int argc, char **argv) {
  Fl_Window win(340, 110, "Float input paste");
  Fl_Output source(110, 20, 200, 25, "Copy from:");
  source.value("1e5   1.e5   0x1F");
  Fl_Float_Input input(110, 60, 200, 25, "Paste into:");
  win.end();
  win.show(argc, argv);
  return Fl::run();
}
```

Build it against the local FLTK tree:

    B=~/Repositories/fltk/build
    c++ -I$B -I$HOME/Repositories/fltk -o float_input_paste float_input_paste.cxx -L$B/lib $($B/bin/fltk-config --ldflags)

Run it, select `1e5` in the top field, copy it with Ctrl+C, click the
bottom field and paste with Ctrl+V: it beeps and stays empty. Typing
`1e5` there works. Selecting and pasting `1.e5` works; `0x1F` is
refused like `1e5`.

**Deviated from in the port**: fldtk's number fields take decimal numbers
only, as `std.conv.to!int` and `to!double` read them (D's conversions
read neither `0x1F` nor `1,5`). Typing (`fl.input.Input.handleKey()`)
and pasting (`fl.input_.Input_.handle()`, `Event.paste`) accept the same
numbers, `1e5` included.

### Fluid's widget panel (`fluid/panels/widget_panel.fl` lines 1453, 1471, 1509, 1527): the Size Range fields show the Values row's tooltips

**Reproduced in FLTK:** Not yet. Found reading the source.

**FLTK status:** Open at `17b5466d8`.

The four fields of a window's Size Range row (Minimum Size width and
height, Maximum Size width and height) carry the tooltips of the four
Values fields above them in the same file (lines 1157-1253): "The size
of the slider.", "The minimum value of the widget.", "The maximum value
of the widget." and "The resolution of the widget value." None of them
describes a window's size range. The two "set" buttons in the same row
(lines 1474 and 1530), which copy the window's current size into the
minimum or maximum, have no tooltip at all, so what "set" does can't be
found out from the panel.

To see it in FLTK: start `fluid`, make a window, open its properties
(GUI tab), and hover over the Size Range fields.

### Fluid's widget panel (`fluid/panels/widget_panel.fl` lines 1651 and 1664): a window's Modal and Nonmodal buttons can both be on

**Reproduced in FLTK:** Yes. With a `fluid` built on 2026-07-21 (the
two callbacks are the same at `17b5466d8`), both buttons stay lit
together, also after the Properties window is closed and reopened, and
the saved file holds only `modal`. With `fluid` at `17b5466d8`, loading
that file shows only Modal on.

**FLTK status:** Open at `17b5466d8`.

`cb_Modal` and `cb_Nonmodal` (generated as `widget_panel.cxx` lines
1591-1617) each set their own flag of the `Window_Node` and leave the
other alone, so a window can hold `modal` and `non_modal` at once. The
three real states (normal, non-modal, modal) are mutually exclusive, and
the rest of Fluid treats them so: `Window_Node::write_properties()`
(`fluid/nodes/Window_Node.cxx` lines 1228-1233) saves only `modal` when
both are set, and the code writer (lines 1191-1195 and 1438-1442)
emits only `set_modal()`. The panel shows a state the design file and
the generated code don't have, and after saving and reopening the
project the Nonmodal button is suddenly off. The tooltips ("Make the
window modal.", "Make the window non-modal.") don't say what Nonmodal
means either: the window stays above the program's other windows
without blocking them, while every window is already non-modal in the
everyday sense.

To see it in FLTK: start `fluid`, make a window, open its properties
(GUI tab), and turn on both Modal and Nonmodal. Close the Properties
window and reopen it: both are still on. Save the project: the file
says only `modal`, so reopening it shows only Modal on.

**Deviated from in the port**: fldtk's Fluid replaces the two buttons
with one choice, Normal / Stays on top / Modal, with a tooltip that
explains each.

### Fluid's widget panel (`fluid/panels/widget_panel.fl` lines 1050 and 1307-1420): the Flex Size, Margins and Gap fields step through 0 to 1

**Reproduced in FLTK:** Not yet.

**FLTK status:** Open at `17b5466d8`.

The Flex fields of the GUI tab, `widget_flex_size` (Size of a widget in
a Flex) and the five `Fl_Value_Input`s of `wp_gui_margins` (Left, Top,
Right, Bottom, Gap), set no `minimum`, `maximum` or `step`, so they keep
`Fl_Valuator`'s defaults: range 0 to 1, step 0. All six hold whole
pixel counts. Dragging the mouse in such a field
(`Fl_Value_Input::handle()`, `src/Fl_Value_Input.cxx` lines 72-84) goes
through `increment()`, which with step 0 moves by a hundredth of the
range, and `clamp()`, which keeps the value between 0 and 1: a margin
of 10 dragged once becomes a fraction below 1, then 0 or 1 once
truncated to an int. The Grid tab's margin and gap fields
(`fluid/panels/widget_panel/Grid_Tab.fl` lines 158-247) set
`maximum 1000 step 1`
and behave.

To see it in FLTK: start `fluid`, make a window with a Flex in it, open
its properties (GUI tab) and drag the mouse left or right in the Left
margin field: the value jumps into the range 0 to 1.

**Fixed in the port**: fldtk's Fluid makes the six fields formula
inputs, like X, Y, W and H, which hold whole numbers and step by 1 with
the mouse wheel.

### `Fl_Flex::need_layout(int)` (`FL/Fl_Flex.H` line 189): a gap or margin changed while the program runs doesn't show

**Reproduced in FLTK:** Not yet.

**FLTK status:** Open at `17b5466d8`.

`Fl_Flex::gap()`, `margin()` and `fixed()` call `need_layout(1)`, which
only sets the flag that `draw()` checks; nothing asks for a redraw. A
change made from a callback or a timer therefore stays invisible until
something else repaints the flex (the window is covered and uncovered,
or resized). `Fl_Grid::need_layout(int)` (`FL/Fl_Grid.H` line 286)
calls `redraw()` when the flag is set, so the same change to a grid
shows at once.

To see it in FLTK, build and run this, and click the button: the gap
should grow at once, but only does after the window is resized.

```cpp
// g++ flexgap.cxx -o flexgap `fltk-config --cxxflags --ldflags`
#include <FL/Fl.H>
#include <FL/Fl_Double_Window.H>
#include <FL/Fl_Flex.H>
#include <FL/Fl_Button.H>
int main() {
  Fl_Double_Window win(300, 200);
  Fl_Flex flex(0, 0, 300, 200, Fl_Flex::COLUMN);
  Fl_Button b("Gap 40");
  new Fl_Button(0, 0, 0, 0, "Two");
  flex.end();
  b.callback([](Fl_Widget *w, void *f) { ((Fl_Flex *)f)->gap(40); }, &flex);
  win.end();
  win.resizable(flex);
  win.show();
  return Fl::run();
}
```

**Fixed in the port**: fldtk's `Flex.needLayout(true)` calls `redraw()`,
as `Grid.needLayout()` does.

### `Fl_Cairo_Graphics_Driver` (`src/drivers/Cairo/Fl_Cairo_Graphics_Driver.cxx` lines 111-215, 331, 548-550, 736-739, 1376-1378): `fl_antialias(0)` is undone by the next rectangle, thin line or line style

**Reproduced in FLTK:** Not yet. Seen in fldtk's port, in
`source/test/arc_width.d` run with Cairo drawing: pressing A (antialiasing
off) changes nothing.

`antialias(int state)` (line 1409) sets the context's antialiasing, but
`rectf()`, `rect()`, `line()`, `xyline()`, `yxline()` and the clip and
image code switch antialiasing off for their own drawing and then set it
to `CAIRO_ANTIALIAS_DEFAULT`, whatever it was before; `line_style()`
(line 331) sets it to `CAIRO_ANTIALIAS_DEFAULT` for every solid style. So
a program that calls `fl_antialias(0)` and then fills a background with
`fl_rectf()` or sets a line width with `fl_line_style()` draws its next
arc or polygon antialiased all the same.

To see it in FLTK, build with Cairo, run this and compare the two
circles: both come out antialiased, though the right one is drawn with
antialiasing off.

```cpp
// g++ aa.cxx -o aa `fltk-config --cxxflags --ldflags`
#include <FL/Fl.H>
#include <FL/Fl_Double_Window.H>
#include <FL/Fl_Box.H>
#include <FL/fl_draw.H>
struct Circles : Fl_Box {
  Circles() : Fl_Box(0, 0, 220, 120) {}
  void draw() FL_OVERRIDE {
    fl_color(FL_WHITE); fl_rectf(x(), y(), w(), h());
    fl_color(FL_BLUE);
    fl_line_style(FL_SOLID, 3); fl_arc(10, 10, 100, 100, 0, 360);
    fl_antialias(0);
    fl_color(FL_WHITE); fl_rectf(110, 10, 100, 100);
    fl_color(FL_BLUE);
    fl_line_style(FL_SOLID, 3); fl_arc(110, 10, 100, 100, 0, 360);
    fl_antialias(1);
    fl_line_style(0);
  }
};
int main() {
  Fl_Double_Window win(220, 120);
  new Circles;
  win.end();
  win.show();
  return Fl::run();
}
```

**Fixed in the port**: fldtk's `CairoGraphicsDriver` keeps the setting
`antialias(int)` asked for and restores that instead of
`CAIRO_ANTIALIAS_DEFAULT` (`smooth()`).

### `fltk2mac()` (`src/Fl_get_key_mac.cxx` lines 34-92): `Fl::get_key()` and `Fl::event_key(int)` miss lowercase letters on macOS and report another key for keys not in the table

**Reproduced in FLTK:** Not yet (needs a Mac). Read in the source at
`17b5466d8`.

**FLTK status:** Open. Not on FLTK's tracker; the same problem on Wayland
was #404 ("Wayland: Fl::get_key(c) for lower case letters different
behaviour from X11"), fixed there.

`Fl_Cocoa_Screen_Driver::get_key()` and `event_key()` look the key up
with `fltk2mac()`, a binary search of `vktab`. Two things go wrong:

- `vktab` holds the letters as `'A'`..`'Z'` only. `Fl::event_key(int)`'s
  documentation (`FL/core/events.H` line 322) identifies keys by their
  unshifted values, so the letter keys are `'a'`..`'z'`, and those are
  not in the table. The X11 driver finds both cases
  (`XKeysymToKeycode()`), and the Windows driver maps `'a'`..`'z'` to
  `'A'`..`'Z'` before searching (`fltk2ms()`, `src/Fl_get_key_win32.cxx`
  line 106).
- When the key isn't found, the search ends with `a` at the first entry
  above it and returns `vktab[a].vk`, a different key's code, instead of
  "no key" (the Windows version returns 0). So `Fl::get_key('a')` reports
  the Volume Down key (the entry after the backquote), and
  `Fl::event_key(FL_Button+1)`, which X11 answers from the mouse state,
  reports Backspace. A key above `FL_Delete` (`0xffff`) leaves `a` equal
  to the table's length and reads one entry past its end.

To see it on a Mac, run #404's program and hold the A key: X11 prints
`key 'a' pressed`, macOS prints nothing for `'a'`.

```cpp
// g++ keys.cxx -o keys `fltk-config --cxxflags --ldflags`
#include <FL/Fl.H>
#include <FL/Fl_Window.H>
#include <stdio.h>
int main() {
  Fl_Window win(200, 200);
  win.show();
  while (Fl::wait(0.01) >= 0) {
    if (Fl::get_key('a')) printf("key 'a' pressed\n");
    if (Fl::get_key('A')) printf("key 'A' pressed\n");
  }
  return 0;
}
```

Fix: search the whole table, treat `'a'`..`'z'` as `'A'`..`'Z'`, and
return a key code that matches no key (or 0 from `get_key()`) when the
key isn't in the table.

**In the port**: fldtk has no macOS backend.

### `Fl_Quartz_Graphics_Driver::line_style()` (`src/drivers/Quartz/Fl_Quartz_Graphics_Driver_line_style.cxx` lines 59-75) and `Fl_Xlib_Graphics_Driver::line_style_unscaled()` (`src/drivers/Xlib/Fl_Xlib_Graphics_Driver_line_style.cxx` lines 36-55): dash lengths computed in a `char` wrap for wide lines

**Reproduced in FLTK:** Not yet. Read in the source at `17b5466d8`; the
local FLTK build draws with Cairo, whose driver keeps the lengths in a
wider type.

**FLTK status:** Open. Not on FLTK's tracker.

For `FL_DASH`, `FL_DOT`, `FL_DASHDOT` and `FL_DASHDOTDOT` without
explicit dashes, both drivers compute `char dash = char(3*w)` (or
`char(2*w)` with `FL_CAP_ROUND`), `gap = char(w)` (or `char(2*w-1)`):

- **Quartz**: `char` is signed on macOS (Intel and Apple silicon), so
  from a line width of 43 (64 with `FL_CAP_ROUND`) the dash length turns
  negative before it is copied into the `CGFloat` pattern given to
  `CGContextSetLineDash()`.
- **Xlib**: the width is in device pixels (`line_style_unscaled()`), and
  X reads the dash list as unsigned bytes, so lengths are right up to
  255 and wrap beyond: from 86 pixels (a width of 29 at 300%) a dash is
  `3*w - 256` pixels long. At a multiple of 256 pixels every length
  wraps to 0, and the `*dashes == 0` guard then draws a solid line.

To see it with an Xlib build (`-DFLTK_GRAPHICS_CAIRO=OFF`), run this: the
dashes should be 300 pixels long with 100-pixel gaps, and come out 44
pixels long.

```cpp
// g++ dash.cxx -o dash `fltk-config --cxxflags --ldflags`
#include <FL/Fl.H>
#include <FL/Fl_Double_Window.H>
#include <FL/Fl_Box.H>
#include <FL/fl_draw.H>
struct Dashes : Fl_Box {
  Dashes() : Fl_Box(0, 0, 900, 200) {}
  void draw() FL_OVERRIDE {
    fl_color(FL_WHITE); fl_rectf(x(), y(), w(), h());
    fl_color(FL_BLACK);
    fl_line_style(FL_DASH, 100);
    fl_line(0, 100, 900, 100);
    fl_line_style(0);
  }
};
int main() {
  Fl_Double_Window win(900, 200);
  new Dashes;
  win.end();
  win.show();
  return Fl::run();
}
```

Fix: compute the lengths in an `int`, clamp them to 1..127 for Quartz's
use of `char` (or compute straight into the `CGFloat` pattern) and to
1..255 for Xlib.

**Fixed in the port**: fldtk's X11 path (`fl.draw.dashPatternFor()`)
works the lengths out as `int`s and keeps them within 1..255, so a dash
for a line wider than 85 pixels is 255 pixels long instead of wrapping.
