# Tutorials

[//]: # (This file is best viewed using a markdown reader https://md-reader.github.io/install)

Step-by-step introductions to making programs with fldtk and Fluid,
from the very first one on. Each builds on what the ones before it
show, so they are best read in order.
[Getting Started](GETTING_STARTED.md) gives a short look at Fluid's
windows first.

| | Tutorial | What it shows |
|---|---|---|
| 1 | [A first Fluid program](TUTORIAL01.md) | A window with two buttons that print a line: designing it in Fluid, and building and starting it with F5. |
| 2 | [A Fluid program as a dub project](TUTORIAL02.md) | A program as a dub project, ready to grow: having Fluid set the project up, what each file in it is for, callbacks that call a module of your own, and building it with dub in a terminal. |
| 3 | [Buttons, shortcuts and a group, on Windows](TUTORIAL03.md) | Several buttons with labels, keyboard shortcuts and callbacks, grouping them into one bar, making them radio buttons, and keeping and reading the chosen option, at last as a member of an enum of your own; built on Windows. |
| 4 | [A bill splitter, on Wayland](TUTORIAL04.md) | Widgets for numbers: a Spinner, a Value Input, a Value Slider and Value Outputs, their ranges and steps, one callback shared by several widgets, when a callback runs, and a calculation in a function of your own. |
| 5 | [Form design, resizing and scaling](TUTORIAL05.md) | An address form: laying it out with the design window's grid and the Layout settings behind it (margins, grid, widget sizes and gaps), an OK button that stays inactive until a name is filled in, making the form stretch properly when its window is resized, with an invisible resizable box and a size range, zooming a program with Ctrl+ and Ctrl-, and saving the form as a template to start new designs from. |
| 6 | [Menus and files, a tiny notepad](TUTORIAL06.md) | A small text editor: a menu bar with submenus, shortcuts, underlined letters and dividers, what Fluid makes of a menu, a Text Editor and its text buffer, opening and saving files, asking before unsaved changes are lost, also at the window's close button, and ticked and radio menu items that switch the editor's options. |

### Coming soon

These tutorials are planned but not written yet:

| | Tutorial | What it will show |
|---|---|---|
| 7 | Separating the GUI from your own code | The GUI as one part of a program: a window as a class designed in Fluid, started by a `launchGUI` function that the program's own `main()` calls. |
| 8 | Drawing and timers, an altimeter | A widget of your own: an aircraft altimeter, a D class of a few dozen lines that draws its dial and hands, placed in Fluid as a Box with a subclass, and moved by a timer through a climb and a descent. |
| 9 | A console program in Fluid | A program without a window: a class with member functions and a few plain functions, laid out in the project tree, written in the Code Editor, and run with F5, its output in the Run window. |

All of them need a D compiler and dub. Tutorial 1 shows how dub fetches
fldtk and starts Fluid; [`BUILDING.md`](BUILDING.md) covers building
fldtk from its own folder, wherever that is.

## Where fldtk and the tutorials are

The tutorials, and the finished designs they mention (`fourbuttons_1.fl`
and the like, in `docs/tutorial03` and the other `docs/tutorialNN`
folders), come with fldtk itself. Where they are on your computer
depends on how you got fldtk:

- **With `dub run fldtk:fluid`**, as Tutorial 1 does. As of fldtk
  v1.1.1, this works without downloading anything first: dub fetches
  fldtk into its own package folder, builds it there and starts Fluid.
  That folder is out of the way, and `dub list fldtk` shows where it
  is, for instance `/home/you/.dub/packages/fldtk/1.1.3/fldtk/` on
  Linux, or `C:\Users\you\AppData\Local\dub\packages\fldtk\1.1.3\fldtk\`
  on Windows.
- **As a clone of fldtk's git repository**, in a folder of your own
  choosing. Then that folder is fldtk's folder.

Either way, the easiest way to read the tutorials is from Fluid itself:
choose Help > fldtk README... and follow the link to the tutorials.
The links in them work there too, and clicking the name of a finished
design, such as [`fourbuttons_1.fl`](tutorial03/fourbuttons_1.fl), opens
it in Fluid, wherever fldtk is. Fluid asks first if the design you have
open has unsaved changes. The designs are in the `docs` folder next to
the tutorials, so `docs/tutorial03/fourbuttons_1.fl` for Tutorial 3.

The finished designs are there to read and compare, not to work in.
F5 saves a design before building it, so running one where it is
changes the tutorial's own file, and the program's files end up in
fldtk's folder. A design that uses `.d` files of your own, as from
Tutorial 2 on, can't be built there at all: Fluid makes no dub
project inside fldtk's folder, and builds a design there as a single
file, without your modules. To run or change a finished design, give
it a folder of its own:

1. Make a new folder outside fldtk's folder, for instance
   `~/fluidtutorials/tutorial06-finished`.
2. Copy the design (`notepad.fl`) into it. Make a folder `source` in
   it, and copy the tutorial's `.d` files (`actions.d`) into that
   folder, not next to the design: dub only compiles the `.d` files in
   `source`, so anywhere else the build fails.
3. Open the copied design in Fluid and press F5. Choose Set Up
   Project, as in [Tutorial 2](TUTORIAL02.md), and the folder becomes
   a dub project with the design's code and your modules in `source`.

The folder then looks like this:

```
tutorial06-finished/
  notepad.fl
  source/
    actions.d
```
