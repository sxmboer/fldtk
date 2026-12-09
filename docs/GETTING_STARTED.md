# Getting started with Fluid

[//]: # (This file is best viewed using a markdown reader https://md-reader.github.io/install)

A two-minute look at what Fluid is and how its windows work together.
The [tutorials](TUTORIALS.md) then show it step by step.

## 1. A designer for widgets and callbacks

Fluid is fldtk's graphical designer. You lay out windows, buttons,
input fields and other widgets with the mouse, and for each widget
write the few lines of D that run when it is used: its callback.

![The window with two buttons](tutorial01/fig05.png)

![The first button's callback](tutorial01/fig08.png)

fldtk began as a D port of [FLTK](https://www.fltk.org/), and Fluid as
a port of FLTK's designer, FLUID.

## 2. From design to D code

A design is saved as a `.fl` file. Fluid turns it into one D module,
a `.d` file, which the D compiler builds into a program together with
the fldtk library and any modules of your own:

![From .fl file to program](fluid_flow_chart_paths.svg)

Fluid is a convenient way to write ordinary D code, not a layer on top
of it. A program starts in a function, so a design starts with one,
`main()` unless you name it otherwise, and everything in the design
becomes plain D code in that function. A window with two buttons
becomes:

```d
void main(string[] args)
{
    {
        auto w = new Window(480, 320);

        {
            auto o = new Button(25, 25, 64, 22, "Hi");
            o.callback((raw_)
            {
                writeln("Hello, World!");
            });
        }

        {
            auto o = new Button(89, 25, 64, 22, "Bye");
            o.callback((raw_)
            {
                message("Goodbye to you as well");
            });
        }

        w.end();
        w.show(args);
    }

    fl.run();
}
```

Besides widgets, a design can hold code of its own: functions,
classes, declarations, imports. So a small program can live entirely
in its `.fl` file, and a larger one imports the generated module from
modules of its own.

## 3. The windows

| Window | What it is for |
|---|---|
| **Main window** | The project tree: every function, window, widget and piece of code in the design, nested as in the program. The menus are here too. |
| **Design window** | One for each window in the design, showing it as the program will. Here you place, move and resize widgets. |
| **Widget Bin** | A button for every kind of widget and code node; a click adds one to the selected window or group. Alt+B shows it. |
| **Properties** | The settings of the selected widget or code node; double-click one to open it. |
| **Code Editor** | The generated D code, kept up to date as you edit, with the selected item's part highlighted. The code you wrote, such as callbacks, can be edited right there. Alt+C shows it. |
| **Run window** | What the build and the running program print, opened by F5. |

![The project tree](tutorial01/fig06.png)

![The Widget Bin](tutorial01/fig02.png)

![The Code Editor](tutorial02/fig15.png)

## 4. Designing, trying, running, fixing

**Designing.** The design window shows the real widgets, so what you
see is what the program shows. Live Resize, at the bottom of the
Properties window, opens a working copy in a green frame. You can
resize it, type in it and click it to see how the widgets behave,
but callbacks don't run there.

![Live Resize](tutorial01/fig16.png)

**Running.** F5, from any Fluid window, saves the design, writes the D
code, builds it with dub and starts the program. The Run window shows
the build and anything the program prints.

![The Run window after the build](tutorial01/fig18.png)

**Build errors.** When the code doesn't compile, Fluid marks every line
the compiler complains about in the Code Editor, with the message under
it, and selects the widget or code node the first error is in.
Double-clicking an error in the Run window goes to its line.

![The Code Editor with the errors marked](tutorial04/fig11.png)

**Errors while running.** When the program stops with an error, such
as an exception or using a variable that holds no object, the Run
window says so in red with a stack trace. Fluid jumps to the line of
the generated code where it happened and marks it in the Code Editor
with the error's message. Double-clicking a line of the stack trace
goes there too.

## 5. Tree, design window and Properties

The project tree, the design windows and the Properties window always
show the same selection. Select a widget in one, and the others follow.
Double-click it, in the tree or in its design window, and the
Properties window shows its settings. Its Help button, or Help on
in the tree's right-click menu, opens the
[Technical Reference](TECHNICAL_REFERENCE.md) at that kind of widget.

A widget's settings are on three tabs:

- **GUI**: what the widget shows and where. Its label and image,
  alignment, position and size, values (minimum, maximum, step),
  keyboard shortcut, whether it is visible, active or resizable, and
  its tooltip.

  ![The GUI tab](tutorial01/fig07.png)

- **Style**: how it looks. Fonts, colours and box types, for the label
  and the text.

  ![The Style tab](tutorial04/fig01.png)

- **D**: the code. The widget's name (the variable that holds it), its
  class, its callback, its user data and when the callback is called.

  ![The D tab](tutorial04/fig06.png)

A widget in a Grid gets a Grid Child tab as well, and a Grid has a Grid
tab. For a code node, such as a Function, the Properties window shows
its code instead.

## Where next

- [Tutorials](TUTORIALS.md): six step-by-step lessons, from a first
  window with two buttons to a notepad with menus and files.
- [Technical Reference](TECHNICAL_REFERENCE.md): every widget and code
  node, also reachable from Help on any item in the tree.
