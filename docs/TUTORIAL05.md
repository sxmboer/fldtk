# Tutorial 5: form design, resizing and scaling

[All tutorials](TUTORIALS.md)

This tutorial makes a form for entering a new client: a name, an
address, a ZIP code, a state and a city, with Cancel and Enter buttons.
Along the way it shows the tools Fluid has for laying out a design
neatly: the grid, which widgets snap to, the arrow keys, which move
them from one grid point to the next, and the Layout settings behind
them. Then it makes the form behave when its window is resized: the
fields get wider, and the window can't get smaller than the form, nor
taller. The Enter button stays inactive until a name is
filled in. Every fldtk program can be zoomed with Ctrl+ and Ctrl-, and
at the end the form is saved as a template, to start new designs from.
It assumes you have done Tutorials 1 to 4.

## 1. Choosing a layout with a grid

Start Fluid.

If installed as a dub package:
```
dub run fldtk:fluid
```
or, if cloned from GitHub, run it from the repository directory.

fldtk uses an internal coordinate system in which each group and widget is
placed by x (horizontal) and y (vertical) coordinates and is sized according to
its w(idth) and h(eight) parameters. Graphical User Interfaces are more
aesthetically appealing when the components are placed neatly and orderly with
consistent margins and line up with respect to each other. Fluid offers two
basic systems to aid in the design of the layout: using a Grid and using margins
and gaps between widgets (the FLTK layout). When a grid is set, placing new widgets prioritizes
putting the corners on grid points. When no grid is set (0, 0), Fluid places new widgets
according to the gap spacings.

Each layout holds three presets, Application, Dialog and Toolbox, with the same
settings in three sizes: Application is the largest, Toolbox the most compact.
Note that, no matter which system is used in Fluid to design the GUI, the
coordinates of each widget remain absolute. That is, widgets are not placed at
relative positions with respect to each other.

In this tutorial, we will first explore the grid system.

Choose Layout > Grid and Size Settings... (Ctrl+G). This opens Edit >
Settings... on its Layout tab:

![The Layout tab](tutorial05/fig01.png)

The two layouts that come as the Fluid defaults (marked by a beaker) can
be changed temporarily, but changes will not be retained when Fluid is
restarted. However, the default layouts can be copied to a personal profile and
customized. A custom layout can be saved as a personal setting, as part of the
current project, or saved to an external file. To make a copy, click the **+**
button. Fluid asks for a name and suggests `Copy of ... 'the current layout'` but
you can pick any name you like.

The numbers of your copy are those of Grid's Application preset:
windows keep 12 pixels free along each edge (the margins), the grid
points are 12 pixels apart, and new widgets keep a gap of 6 pixels from
the widget next to them. [The Layout settings](#the-layout-settings)
below describes them all. Close the Settings window.

Note that the Layout menu offers several group operations: Aligning, Spacing,
Sizing, and Centering. The Layout menu also offers a shortcut to select between
the three presets, Application, Dialog and Toolbox, and under Layout > Layouts,
between the layouts.

![The layouts under Layout > Layouts](tutorial05/fig02.png)

## 2. Creating the window

Click ![Window](../source/fluid/pixmaps_svg/flWindow.svg) (Window) and
click Create a Function, as in Tutorial 1. The window shows red dots:
the grid. It starts at the margins, 12 pixels from the left and top
edges, and stops before the right and bottom margins.

![A new window with its grid](tutorial05/fig03.png)

Double-click the window to open its properties. The example below shows a
window with a Width of `400` and a Height of `160`.

## 3. Adding the fields

The goal is a form that resembles this figure:

![The finished form](tutorial05/fig04.png)

1. **The name.** With the window selected, click
   ![Input](../source/fluid/pixmaps_svg/flInput.svg) (Input, in the Text
   group of the Widget Bin). In an empty window, a new widget starts in
   the top left corner, where the margins meet. Its label, `input:`,
   sits to the left of the field, outside the window, so it can't be
   seen yet. In the design, Fluid shows `Text Input` in a field, to
   show where its text goes; in the program, the fields start empty.

   Drag the field to the right. It doesn't follow the mouse smoothly
   but jumps from one grid point to the next: its corner always lands
   on a dot. Leave room on its left for the longest label of the form,
   `ZIP, ST, City`. Now drag its right edge to the last column of dots:
   the edge snaps to the dots too. On the GUI tab, set its Label to
   `Name`.

2. **The address.** Turn on New > Place New Widgets Below (see
   Tutorial 3), keep the Name field selected and click Input again.
   The new field lands below the Name field, at the same left edge, on
   the next row of dots that leaves at least the gap of 6 pixels free.
   Drag its right edge to the last column of dots and set its Label to
   `Address`.

3. **The ZIP code.** With the Address field selected, click Input once
   more: the third field lands below the second. Set its Label to
   `ZIP, ST, City`: one label for the three fields of this row. Drag
   its right edge to the left until the field is about as wide as a
   ZIP code.

4. **The state and the city.** Turn Place New Widgets Below off again.
   Now a new widget goes to the right of the selected one. With the ZIP
   field selected, click Input: the new field lands to its right, at the
   gap from it. Clear its Label, so it has none. Then, with this field
   selected, click Input again, for the city, and clear its Label too.

   The state field only needs room for two letters. Select it and press
   Shift+Left: Shift with an arrow key changes the size, and Shift+Left
   makes the field one grid point narrower. Press it again until it is
   small enough. Then select the city field and move it with the arrow
   keys: the right arrow key moves it one grid point to the right. Keep
   one grid point free between the state and the city, and with
   Shift+Right make the city's right edge line up with that of the
   Name field.

Note that when a grid is set, Shift+arrow moves the lower right
corner of the widget over by one grid point, thus changing the size of the
widget. Without Shift, all corners are moved by one grid point, thus moving
the widget. To override the grid positioning, Ctrl can be held down to move the
corners by only a single pixel.
Without a grid, the arrow keys move a widget by one pixel and Ctrl with
an arrow key by the layout's gap; Shift+arrow changes the size by one
pixel, and Ctrl+Shift+arrow, like resizing with the mouse, in steps of
the layout's Increment.

The fields can be as wide as you like. What makes a form look neat is
that edges line up, and the grid makes that easy: the right edges of
Name, Address and the city field all end on the same column of dots,
the last one, and the left edges of Name, Address and ZIP on the same
column too. And all the fields are equally high: a new widget gets the
height the Layout settings give it, here 24 pixels.

## 4. Adding the buttons

1. **Cancel.** Select the ZIP field, turn Place New Widgets Below on,
   and click ![Button](../source/fluid/pixmaps_svg/flButton.svg)
   (Button). The button lands below ZIP, with its left edge in line
   with the fields. Set its Label to `Cancel`.
2. **Enter.** Select the city field and click
   ![Return Button](../source/fluid/pixmaps_svg/flReturnButton.svg)
   (Return Button, in the Buttons group): it lands below the city
   field. A Return Button is a button that the Enter key presses too;
   it shows the ↵ symbol. Set its Label to `Enter`.

Make both buttons as wide as the city field, with Shift and the arrow
keys: Enter then lines up with the city field on both sides.

## 5. Collecting the client information

The form is for entering a new client, so the program needs what was
typed in the five fields, together: one client. In D, a `struct` groups
values that belong together into a type of your own.

### A simple solution

1. **The struct.** Choose Edit > Select None (Ctrl+Shift+A), so that
   nothing is selected, and click
   ![Code](../source/fluid/pixmaps_svg/flCode.svg) (Code) in the Widget
   Bin: with nothing selected, the new node goes to the top level of the
   project. Replace its code with:

   ```D
   struct Client
   {
       string name;
       string address;
       string zip;
       string state;
       string city;
   }
   ```

   As in Tutorial 3, a Code node at the top level is written outside
   every function, so the whole file can use `Client`; where it sits
   among the other top-level nodes doesn't matter. `name`, `address` and
   the others are its fields: each `Client` has all five, each holding a
   `string`, a piece of text.

2. **The names.** On the D tab, set the Name: of the window to
   `clientForm`, of the five fields to `clientName`, `address`, `zip`,
   `state` and `city`, and of the Enter button to `enter`. The project
   tree shows them after the kind of widget:

   ![The names in the project tree](tutorial05/fig05.png)

3. **Enter waits for a name.** (Optional) A new client without a name makes no
   sense, so the Enter button should only work once a name is typed.
   Select the Enter button, and on the GUI tab, under Attributes, turn
   Active off. The button is drawn grey: an inactive widget can't be
   clicked, and the Enter key doesn't press it. Give the Name field
   this callback:

   ```D
   if (o.value.length > 0)
       enter.activate();
   else
       enter.deactivate();
   ```

   Click When and turn on whenChanged, as in Tutorial 4, so the callback
   runs at every typed or erased letter. In a widget's own callback, `o`
   is the widget itself: `o.value` is the text in the Name field, and
   `.length` its number of characters. `activate()` and `deactivate()`
   make a widget active or inactive; every widget has them.

   As needed, you can add additional tests such as the ZIP code should have 5
   numbers, the State should have two capital letters, and so on, before
   allowing the Enter button to become active and data to be entered.
   
4. **Enter.** Give the Enter button this callback:

   ```D
   auto client = Client(clientName.value, address.value, zip.value, state.value, city.value); // auto: the type comes from the value
   writeln(client);
   clientForm.hide();
   ```

   `Client(...)` makes a `Client` and fills its fields, in the order the
   struct lists them, with the text of the five fields of the form.
   `writeln` prints a whole struct at once, its name and the value of
   each field:

   ```
   Client("Jane Smith", "12 Main Street", "12345", "NY", "Albany")
   ```

   Then the callback closes the window. When the last window of a
   program closes, the program ends.

5. **Cancel.** Give the Cancel button the callback:

   ```D
   clientForm.hide();
   ```

That is a complete program, the same as
[`newclient_simple.fl`](tutorial05/newclient_simple.fl). However, all the
program does, at this point, is to print the client information to the terminal. In a real application such as
a database, a quotation, or a billing program, the client information needs to
be returned to the calling function.

### The form as a function

In a larger program, the form is one window among many, and the part of the
program that needs a new client wants to ask for one and get one back, without
knowing how the form works: `auto client = newClient();`. So the form becomes
a function that returns a `Client`.

1. **The function.** Double-click the function that holds the window,
   `main()`, in the tree. Set its Name and Parameters to `newClient()` and
   its Return Type to `Client`. It is now an ordinary function, which
   builds the form and returns a `Client`.

   ![The function's properties](tutorial05/fig06.png)

2. **Buttons without callbacks.** Clear the callbacks of the Enter and
   Cancel buttons, so they have none. A button without a callback
   doesn't do nothing: it still reports that it was pressed, by putting
   itself in a queue, and `showAndWait()` below picks it up from there.

3. **Waiting for a button.** With `newClient()` selected, click
   ![Code](../source/fluid/pixmaps_svg/flCode.svg) (Code). Replace the
   `writeln("Hello, World!");` it holds by copying and pasting the
   following three lines:

   ```D
   if (clientForm.showAndWait() !is enter)   // Cancel, Escape or the close button
       return Client.init;
   return Client(clientName.value, address.value, zip.value, state.value, city.value);
   ```

   The node lands at the end of `newClient()`, below the window, where
   it belongs. `showAndWait()` shows the window and waits until the user
   is done with it: until a button in it without a callback is pressed,
   or the window is closed, with its close button or the Escape key.
   Then it hides the window and returns the button that was pressed, or
   `null` when the window was closed. While it waits, the program's
   other windows take no input: the user finishes the form first.

   If that button isn't Enter, the user cancelled, and the function
   returns `Client.init`, the initial value of every `Client`: one whose
   five fields are empty. Otherwise it returns the client the fields
   hold.

4. **The program.** Choose Edit > Select None, and click
   ![Function](../source/fluid/pixmaps_svg/flFunction.svg) (Function).
   Leave its Name and Parameters blank, so it is `main()`, and click Close.
   With `main()` selected, click
   ![Code](../source/fluid/pixmaps_svg/flCode.svg) (Code). Replace the
   `writeln("Hello, World!");` it holds by copying and pasting the
   following lines:

   ```D
   auto client = newClient();
   if (client == Client.init)
       writeln("Cancelled");
   else
       writeln(client);
   ```

   `main()` asks for a new client and gets one back. If it is equal to
   an empty client, the user cancelled. A real program would store the
   client, or send it somewhere; with a struct, that is one value to
   pass along instead of five.

   In a real program, the writeln commands to print the output to the
   terminal are not needed. So, the code to run this window and retrieve
   a user-defined client record is just one line of code:

   ```D
   auto client = newClient();
   ```


## 6. Saving and running

Press F5 and save the design as `newclient`, as a Single File project
(see Tutorial 4). The form appears with the Enter button grey. Type a
name: Enter becomes active. Erase the name, and it turns grey again.
Fill in the whole form:

![The form filled in](tutorial05/fig07.png)

Press the Enter key: the form closes, and the Run window shows the
client:

![The client in the Run window](tutorial05/fig08.png)

Run it again and click Cancel, or press Escape: the Run window shows
`Cancelled`.

Now start it again and try to make the window bigger by dragging its
edge or corner. It can't be done: the window keeps its size. A window
can only be resized once it, or one of its widgets, is marked
resizable, or it has a Size Range, and none of these is set yet.

## 7. Making the form stretch

### Making the window resizable

Select the window, and on the GUI tab under Attributes, turn on
Resizable.

![The window made resizable](tutorial05/fig09.png)

Press F5 and make the window larger.

![Everything grows in proportion](tutorial05/fig10.png)

A window that is its own resizable widget stretches everything in it
in proportion, like a picture: the fields get wider, but also taller,
and the gaps between them grow. Make it lower, and they get flatter:

![Lower: everything shrinks in proportion](tutorial05/fig11.png)

That is rarely what a form needs: a text field gets no better by
getting taller, and a flattened one is hard to read.
Usually, a user would like to stretch a window to increase the size of a
browser or a multi-line input field, but not all the widgets.

### Trying the city field

Select the city field and turn on Resizable for it. A resizable widget
in the window takes precedence over the window's own Resizable, which
can stay on: it only takes effect again when no widget in the window is
resizable.

![The city field made resizable](tutorial05/fig12.png)

Fluid marks the resizable widget of a window or group in two ways: its
icon in the project tree gets an orange frame, and in the design window
orange dotted lines run along its edges, across the whole window. The
rule below explains what those lines mean.

![The orange frame in the tree and the orange lines in the design window](tutorial05/fig13.png)

Press F5 and make the window wider.

![Wider: the long fields and Enter stretch](tutorial05/fig14.png)

Name, Address and the city get wider, as they should, and Cancel, ZIP
and the state stay as they are. But the Enter button gets wider too.
Now make the window taller:

![Taller: the fields of the bottom row grow tall](tutorial05/fig15.png)

The three fields of the bottom row grow taller with the window. To
understand why, the following explains how groups and the widgets in
them respond when the window is resized.

### The rule

A window or group has at most one resizable widget. Its rectangle
divides the window into zones, separately across and down. When the
window gets wider:

- every edge left of the resizable widget, or on its left edge, stays
  where it is;
- every edge right of it, or on its right edge, moves by the full
  amount the window grew;
- every edge in between moves part of the way, in proportion: an edge
  halfway across the resizable widget moves half as far.

Getting taller works the same way with top and bottom edges. A widget
whose left and right edges both stay keeps its place and size; one
whose edges both move by the full amount moves along without changing
size; one with an edge that stays and an edge that moves gets wider.

The orange dotted lines in the design window are the borders of these
zones: they run along the edges of the resizable widget, across the
whole window or group.

With the city field as the resizable widget:

- Name and Address start left of the city field and end on its right
  edge, so they get wider. ZIP, the state and Cancel lie entirely left
  of it and stay as they are.
- Enter starts on the city field's left edge and ends on its right
  edge, so it gets wider exactly as much as the city field.
- Down, Name and Address lie above the city field and stay. The tops
  of the bottom row's fields are on the city field's top edge and stay,
  while their bottoms are on its bottom edge and move the full amount:
  all three grow taller. The buttons lie below it and move down.

The next section stops the window from getting taller, which takes
care of the bottom row.
[Keeping the button sizes fixed](#keeping-the-button-sizes-fixed),
below, shows how to keep Enter from getting wider too.

To try a resize without building the whole program, select the window, open its
properties and click Live Resize at the bottom: Fluid opens a working
copy of the window without the functionality of the callback functions.
You can resize it to see how the widgets change accordingly.
Click on Exit Live Resize in the resize window to close it.

Resizing the window in Fluid itself only changes the window's size in the
design, without moving or resizing what is in it. Turn on Layout > Resizing
Applies Resizable Attribute to have the design window resize its widgets by the
same resizing rules, for instance to make a whole design larger at once.
If you want the whole window to scale proportionally, turn this option
on in the Layout menu, turn on Resizable for the window itself, and
make sure no widget directly in the window has it turned on. Beware that the grid points, when used, do not scale with
a window or group.

### Groups

The rule is the same for a group: a group in the window resizes what
is in it by its own resizable widget, and a group can itself be the
resizable widget of the window or of the group it is in. A group with
no resizable widget of its own stretches everything in it
proportionally, as the window did. A window with no resizable widget, not
marked resizable itself and without a Size Range, can't be resized at
all, which is what step 6 showed.

The demo programs in fldtk's `source/test` folder show more resizing
behavior (build them with `rdmd buildsamples.d test`, see
[`BUILDING.md`](BUILDING.md)): `resize_example1` to `resize_example5c`
go through the rule step by step, `resizebox` lets you try a resizable
box in different places, and `pack`, `tile` and
`scroll` show groups that arrange or scroll their widgets.

## 8. Limiting the size

The window can't get much smaller than the form now: unless told
otherwise, a window can only shrink by part of its resizable widget.
But it can get as tall as the screen, and that only makes the bottom
row of fields taller. A form like this one only needs to get wider.

Select the window, and on the GUI tab find the Size Range row. Click
**set** next to Minimum Size: it copies the window's current width and
height, `400` and `160`, into the two fields.

The **set** next to Maximum Size does the same for the maximum. Drag
the right edge of the design window until the Width in the Position
row says `600`, and click **set** next to Maximum Size: `600` and
`160`.

![A minimum of 400 by 160 and a maximum of 600 by 160](tutorial05/fig16.png)

Press F5. The window can now be made wider, up to 600 pixels, but
never narrower than the form, nor taller or lower.

![The window at its maximum size](tutorial05/fig17.png)

A 0 means no limit. Set the maximum width to `0`, keep the maximum
height at `160`, and press F5 again: now the window can be made as
wide as the screen, and still not taller.

![No maximum width](tutorial05/fig18.png)

The finished design is the same as
[`newclient_resizable.fl`](tutorial05/newclient_resizable.fl) in fldtk's
`docs/tutorial05` folder ([where that is](TUTORIALS.md#where-fldtk-and-the-tutorials-are)).

## 9. Scaling with Ctrl+ and Ctrl-

Start the form once more, click in it and press Ctrl and + (or Ctrl and
=, the same key on most keyboards). Everything gets larger: the window,
the fields, the text and the buttons. For a moment a small window shows
the new zoom factor. Ctrl and - makes everything smaller again, and
Ctrl and 0 goes back to 100%.

![The design window in Fluid at 120%](tutorial05/fig19.png)

Ctrl+ and Ctrl- step through 50%, 67%, 80%, 90%, 100%, 110%, 120% and
so on, up to 300%. With Shift as well, they change the zoom by 1% at a
time. Every fldtk program does this, Fluid included, without a line of
code, and every fldtk program starts with the zoom chosen last. The
Size Range zooms along: at 120%, the window can't get smaller than 120%
of the form. A window that is maximized or full screen isn't zoomed.

The zoom is on top of the scale of the desktop itself, so on a screen
the desktop already scales to 200%, a program at 100% is drawn at
twice its size. `fldtk-options` (see [`BUILDING.md`](BUILDING.md))
sets the zoom programs start with, and turns the small zoom window off.
A program that has to keep its size can switch the keys off with
`keyboardScreenScaling(false);`, for instance at the start of `main()`.

Note that, when you scale your fldtk windows to a custom scale, that scale is
not saved as part of your GUI design. Another user will likely launch the
application at the default 100% scale. So, if a window is too small and you
want it to be bigger, be sure to adjust the Width and Height of the window as
described above.

## 10. Saving the form as a template

An address form is something many programs need. A template is a
design that new designs start from, so you don't have to make it again.

1. Set the window's Label to `New @INSTANCE@`. What that does comes
   below.

   ![The form, ready to be a template](tutorial05/fig20.png)

2. Make sure the design window is open and not covered by another
   window: Fluid takes a picture of it.
3. Choose File > Save As Template.... A dialog lists the templates you
   have, with New Template selected at the top. Type `address` as the
   Template Name, and click Save.

   ![Saving the template](tutorial05/fig21.png)

Fluid saves the design as `address.fl`, and the picture as
`address.png`, in its templates folder (a space in the name becomes an
underscore):

- on Linux: `~/.config/fldtk/fluid/templates/`
- on Windows: `%APPDATA%\fldtk\fluid\templates\`

A template is an ordinary `.fl` file, so you can also copy a design
into that folder yourself, or copy templates to another computer.
Also be aware that the functions and callbacks are saved along with the
GUI design, so your templates can essentially be fully functional plug-in GUI
functions.

To start a design from the templates, choose File > New From Template...
(Ctrl+Shift+N). Click `address` to see its picture, type `Member` as
the Instance Name, and click New.

![New From Template](tutorial05/fig22.png)

Fluid opens a copy of the template as a new design, without a file
name, so the template itself stays as it is: the first F5 or File >
Save asks where to save the new design. Its window is titled
`New Member`:

![The new design made from the template](tutorial05/fig23.png)

A template can hold the text `@INSTANCE@` anywhere: in a comment, a
label, a name. Whatever you type as the Instance Name replaces every
`@INSTANCE@`; left empty, the template is used as it is. The form you
made for clients became a New Member form this way, and the same
template could make a New Supplier form, or a New Employee form. Fluid
comes with one template of its own, `fldtkLicense`, a license comment
that starts with `@INSTANCE@`, to be replaced by the name of your
program.

Blank, at the top of the list, starts an empty design, as File > New
does. The dialog's Delete Template button removes a template you no
longer need.

## Summary

You have chosen a layout with a grid and made a copy of it of your own,
placed fields that snap to the grid and line up by themselves, moved
and resized them with the arrow keys, and placed new widgets below or
beside the selected one, at the layout's gap. You have made the Enter
button inactive until a name is typed, with `activate()` and
`deactivate()` in the Name field's callback. You have collected the
fields in a `struct`, and made the form a function that returns it,
with `showAndWait()`: the client on Enter, an empty one on Cancel. You have seen by what rule a
window resizes what is in it, made it stretch with a resizable field,
and limited its size with a Size Range. Every fldtk program zooms with
Ctrl+ and Ctrl-, and the form is now a template for new designs.

This concludes Tutorial 5. Additional information is provided below.

## Keeping the button sizes fixed

With the city field resizable, the Enter button gets wider with the
window: it starts on the city field's left edge and ends on its right
edge. Within the window alone there is no way around that, since
whatever makes the city field wider makes Enter wider too. A group
solves it without moving anything: the buttons go into a group of their
own, and the group resizes them by its own resizable widget.

1. Select both the Cancel and Enter buttons, and choose Edit > Group (F7). The
   two buttons are now in a group that spans the bottom row, from
   Cancel's left edge to Enter's right edge.
2. Select the Cancel button and click
   ![Box](../source/fluid/pixmaps_svg/flBox.svg)
   (Box, in the Other group): the new box goes into the same group.
   Clear its Label to make it invisible, and move the corners such that
   the box spans the exact area between the two buttons.
   In the example this means X is set to 228, Y 120, W 24 and H 24.

   ![The new box in the group, before it is cleared and moved](tutorial05/fig24.png)

3. Turn on Resizable for the box. It becomes the resizable widget of
   the group; the city field stays that of the window. Both have an
   orange frame in the project tree now:

   ![The city field, resizable in the window, and the box, resizable in the group](tutorial05/fig25.png)

Check the rule twice. In the window, the group starts left of the city
field and ends on its right edge, so it gets wider by as much as the
city field, like Name and Address. Inside the group, the box is the
resizable widget: Cancel lies left of it and stays, and Enter starts at
its right edge, so it moves the full amount without changing size.
Cancel stays in the bottom left corner, Enter in the bottom right, and
the box, which nobody sees, takes up the extra width between them:

![Enter keeps its size and moves](tutorial05/fig26.png)

The finished design is
[`newclient_group.fl`](tutorial05/newclient_group.fl) in fldtk's
`docs/tutorial05` folder.

## The Layout settings

The Layout tab of Edit > Settings... (Layout > Grid and Size
Settings..., Ctrl+G) has these parts. Every number is in pixels.

- **Layout**: the layout in use. **+** makes a copy of it, under a new
  name. The menu button right of it renames or deletes a layout of
  your own, and chooses where it is stored:
  - **User Preference**: in your Fluid preferences, for all your
    designs. A copy starts out stored here.
  - **Store in .fl Project File**: in the design's `.fl` file, so the
    layout goes wherever the design goes, also into a template made
    from it. Opening the design brings the layout back.
  - **Store in External File**: in a file of its own. **Save...**
    writes a layout to a file and **Load...** reads one, for sharing
    layouts between computers or people.

  The two layouts that come with Fluid are stored in Fluid itself:
  Fluid Built-In. They can't be renamed, deleted or stored elsewhere.
- **Preset**: Application, Dialog or Toolbox, the three sizes of
  settings in each layout.
- **Window**, Margins: the space kept free along the left, top, right
  and bottom edge of a window. A new widget in an empty window starts
  at the left and top margins.
- **Window**, Grid: the distance between grid points, across and down.
  With both above 1, the window shows the grid as red dots, dragged
  edges snap to it and the arrow keys step by it. 0 or 1: no grid.
- **Group**, Margins and Grid: the same, inside a Group. A group has a
  grid of its own, starting at the group's margins; inside it, the
  window's dots make way for those of the group.
- **Tabs**, Margins: room for the tab bar above or below the pages of a
  Tabs.
- **Widget**, Minimum: the smallest width and height a new widget gets.
- **Widget**, Increment: a new widget's width and height are the
  Minimum plus a whole number of Increments, and resizing a widget with
  the mouse where there is no grid goes in these steps. 0: no steps.
- **Widget**, Gap: the space between a new widget and the selected one
  it is placed beside (Horizontal row) or below (Vertical row). 0: new
  widgets touch, as the buttons of Tutorial 3 need.
- **Label Font** and **Text Font**: the font and size new widgets get
  for their label and for the text they hold.

A change takes effect at once: the design windows show the new grid
straight away. Turning off Edit > Use Positioning Guides (Ctrl+Shift+G)
hides the grid and switches the snapping off, for moving a widget
freely; turn it on again to bring them back.

Keep in mind that, while editing the cascading style sheet (.css) of a web
page changes the layout of that page, changing the layout settings in Fluid
does not affect widgets that have already been placed. They only help you in
positioning and editing, and they have no effect on how the fldtk library
places the widgets in the compiled code. Therefore, it is advised to pick a
layout before starting the design of a GUI and, for consistency, stick with
it. A Flex or a Grid is different: its margins, gaps and sizes are settings
of the group itself, which go into the program and stay in effect while it
runs (see [Grid and Flex](#grid-and-flex)).

## Without a grid: guides

With a layout that has no grid, such as the default FLTK layout, widgets move
and resize freely, and Fluid helps you line them up with guides instead. While
you drag a widget, or one of its edges, red lines appear when it comes near a
place worth snapping to, and the widget snaps there:

- the edges and margins of the window, or of the group the widget is
  in. In this case an arrow will point to the edge of the group when the
  widget is dragged to the margin distance;
- the same left, right, top or bottom edge as another widget beside
  it. This helps line up and make widgets the same height or width;
- the layout's gap from another widget, side by side or one above the
  other;
- the width or height that suits the widget best, given its label and
  the layout's Minimum and Increment. This is indicated by a numerical span.

To try it, choose Layout > Layouts > FLTK:

![Choosing the FLTK layout, which has no grid](tutorial05/fig27.png)

The grid's dots are gone. Drag the Name field around a little. As it
moves, red lines and arrows show the places it can snap to; here, red
arrows show it at the layout's margins from the window's top and right
edges. Edit > Undo (Ctrl+Z) puts it back.

![The guides while Name is dragged](tutorial05/fig28.png)

Resizing works the same way. Drag the right edge of the Address field:
when it comes in line with the right edge of the Name field, a red mark
appears at Name's corner, and the edge snaps there:

![Address lined up with Name](tutorial05/fig29.png)

Choose your own layout again afterwards. Without a grid, the arrow keys
move a widget by one pixel and Ctrl with an arrow key by the layout's
gap; Shift+arrow changes the size by one pixel, and Ctrl+Shift+arrow,
like resizing with the mouse, in steps of the layout's Increment.

## Tidying up with the Layout menu

Without a grid, or for widgets placed before one was chosen, the Layout
menu lines up several widgets at once. Click the widget the others
should follow, Ctrl+click the others, and choose a command:

![Name, Address, the city field and the button group selected](tutorial05/fig30.png)

![Layout > Align > Right](tutorial05/fig31.png)

![The right edges in line with Name's](tutorial05/fig32.png)

**Align** moves them to the same left, center, right, top, middle or bottom as
the widget clicked first, and **Make Same Size** gives them its width,
height or both. **Space Evenly** spreads them out across or down so
the spaces between them are equal; select them in order, from left to
right or top to bottom, as it places them in that order. **Center In
Group** centers them in their window or group. Edit > Undo takes a
command back.

## Grid and Flex

The invisible box is the classic way to make a form stretch, and it
works for any design. For a layout made of rows and columns, fldtk
also has two groups that arrange their widgets themselves, so there is
no rule to work out at all: they place and size everything in them
whenever they are resized.

- A ![Flex](../source/fluid/pixmaps_svg/flFlex.svg) **Flex** puts its
  widgets in one column, or in one row. It divides its space among
  them, keeping a margin along its edges and a gap between them. A
  widget with a Size in the Flex row (GUI tab) is fixed at that size,
  and the others share what is left. A row of buttons in a Flex, with
  an empty box in front whose Size is 0, stays at the right end
  whatever the width.
- A ![Grid](../source/fluid/pixmaps_svg/flGrid.svg) **Grid** puts its
  widgets in the cells of a table of rows and columns. Its own Grid tab
  in the properties sets the number of rows and columns, the margins
  and the gaps, and for each row and column a weight: how much of any
  extra space it gets. A column with weight 0 keeps its width. The Grid
  Child tab of a widget in a Grid sets its cell, how many cells it
  spans, and how it sits in them.

Both are in the Groups part of the Widget Bin. A new Flex is a column;
the choice next to its Class on the D tab makes it a row (HORIZONTAL).
A new Grid has three rows and three columns, and each widget made in
it goes to the next free cell. Inside a Flex or a Grid, the group
decides where its widgets go, so dragging them around has little
effect: change the settings instead.

Those settings allow fine tuning: margins and gaps, a fixed size for
any widget in a Flex, and in a Grid the size and weight of every row
and column and how each widget sits in its cells. They are not just
part of the design, either. A Flex or a Grid lays out its widgets again
whenever it is resized or one of its settings changes, also while the
program runs. A callback can change them like any other property, for
instance `form.gap(6);` to bring the rows of a form closer together,
and the form rearranges itself at once.

### Laying out the form with a Flex

[`newclient_flex.fl`](tutorial05/newclient_flex.fl) in fldtk's
`docs/tutorial05` folder is the form of this tutorial built from Flex
groups:

![The form built from Flex groups, and the D tab of the column](tutorial05/fig33.png)

- The Flex `form` fills the window and is its resizable widget. It is
  a column (VERTICAL, on the D tab) of four: Name, Address, and two
  rows.
- Its Margins (GUI tab) are 96 on the left, to leave room for the
  labels, 12 at the top and 16 on the right and at the bottom. Its Gap is
  12, the space between the rows:

  ![The Margins and Gap of the column](tutorial05/fig34.png)

- Each of its four children has a Size of 24: their height. For a
  widget in a Flex, the GUI tab shows the Flex row, with Size, in place
  of the usual position and size. 0 means the widget isn't fixed:

  ![The Size of a widget in a Flex](tutorial05/fig35.png)

- The two rows are Flex groups too, made rows on the D tab
  (HORIZONTAL):

  ![A row: a Flex made HORIZONTAL](tutorial05/fig36.png)

  The first holds ZIP, ST and City with a Gap of 12: ZIP has a Size of
  96, ST of 36, and City of 0, so it takes what is left:

  ![City, with a Size of 0](tutorial05/fig37.png)

  The second holds Cancel, an empty Box and Enter, with a Gap of
  0: Cancel and Enter have a Size of 132, and the Box takes the
  rest.

Run it and make the window wider. Name, Address and City get wider, and
Cancel and Enter keep their size, Enter at the right end. Only the Flex
`form` is marked Resizable, which the orange frame around its icon in
the project tree shows; without it, the window would grow and the form
would stay as it is. Inside the Flex groups there is no rule to check:
which widgets are fixed says it all.

### Laying out the form with a Grid

[`newclient_grid.fl`](tutorial05/newclient_grid.fl) is the same form
built on a Grid of four rows and three columns. The Grid `form` fills
the window and is its resizable widget:

![The form built on a Grid](tutorial05/fig38.png)

The Grid tab of the grid sets:

- **Rows** 4 and **Columns** 3.
- **Margins** 96, 12, 16 and 16, as for the Flex, and **Gaps** of 12
  between the rows and between the columns.
- Under **Row** and **Column**, **Index** picks one row or column.
  **Height** or **Width** is its smallest size, **Weight** its share of
  any extra space, and **Gap** the space after it when it differs from
  the grid's. Every row here has Height 24 and Weight 0. The columns
  are as wide as ZIP, ST and City, 96, 36 and 132, with Weights 0, 0
  and 100: only the City column grows.

![The Grid tab](tutorial05/fig39.png)

The Grid Child tab of each widget in it sets where it goes:

- Name and Address are in column 0 of rows 0 and 1, with a
  **Column Span** of 3: they span all three columns. ZIP, ST and City are in row
  2, each in a column of its own.
- Cancel is in row 3, column 0, with a Column Span of 2. Its **Align**
  Horizontal is left and its **Min. Size** 132 by 24, so it keeps
  its width at the left of its two cells.
- Enter is in row 3, column 2, with Align Horizontal right and a
  Min. Size of 132 by 24. It stays at the right end of the City
  column, which grows.

![The Grid Child tab of the Enter button](tutorial05/fig40.png)

Run it: the form stretches as the Flex version does. A Flex suits a
single row or column, such as a toolbar or a row of buttons. A Grid suits
a design whose widgets line up in both directions, such as this form.
