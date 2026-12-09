# Tutorial 6: menus and files, a tiny notepad

[All tutorials](TUTORIALS.md)

This tutorial makes a small text editor: a window with a menu bar and a
text editor widget. The menus open and save files, cut and paste, and
switch the editor's options on and off. The menu items are designed
in Fluid; what they do is written in a module of your own, as in
[Tutorial 2](TUTORIAL02.md). The program asks before it throws away
unsaved changes.

It assumes you have done Tutorials 1 to 5.

## 1. Setting up the project

In Fluid click ![Window](../source/fluid/pixmaps_svg/flWindow.svg) (Window) and
click Create a main() Function. Press F5, save the design as `notepad` in a
new folder `tutorial06`, and click Set Up Project (not Single File), as in Tutorial 2.

Select the window. On the D tab, set its Name to window. On the GUI tab, set its Label to Notepad and its size (W and H) to 640 by 480.



## 2. The menu bar

Select the window and click
![Menu Bar](../source/fluid/pixmaps_svg/flMenubar.svg) (Menu Bar). The newly created menu bar should span the width of the window and be 22 points in height. In the D tab, set its Name to menubar. 

Menu bars in fldtk are not limited to top bars; they can be created anywhere and have any size. When a menu bar is created when there are already other widgets in the window, it will be created elsewhere in the window roughly at the size of a button. A window can have multiple menu bars and can programmatically be distinguished by their D name. 

A menu can have multiple hierarchies. A menu bar can hold 
**Submenu**s and both can have **Menu Item**s. We will generate the typical menu structure for a file editor. With the menu bar
selected, click ![Submenu](../source/fluid/pixmaps_svg/flSubmenu.svg)
(Submenu) and set its Label to `&File`. With the submenu selected,
click ![Menu Item](../source/fluid/pixmaps_svg/flMenuitem.svg) (Menu
Item) five times, and set the Labels:

| Label | Shortcut | Divider |
|---|---|---|
| `&New` | Ctrl+N | |
| `&Open...` | Ctrl+O | |
| `&Save` | Ctrl+S | |
| `Save &As...` | Ctrl+Shift+S | ticked |
| `&Quit` | Ctrl+Q | |

- **`&`** underlines the letter after it. Alt+F opens the File menu;
  with the menu open, a single letter picks an item: O for Open...
- **Shortcut** (GUI tab): click the field and press the keys. A
  shortcut picks the item without opening the menu.
- **Divider** (GUI tab, Attributes) draws a line under the item, here
  between Save As... and Quit.
- `...` after a label is a convention: the item opens a dialog before
  it does anything.

Add two more submenus to the menu bar, `&Edit` and `&View`. It is important to do so after selecting the menu bar; otherwise the new submenus become sub-submenus under the File menu. Give Edit
four Menu Items:

| Label | Shortcut | Divider |
|---|---|---|
| `&Undo` | Ctrl+Z | ticked |
| `Cu&t` | Ctrl+X | |
| `&Copy` | Ctrl+C | |
| `&Paste` | Ctrl+V | |

The Project Tree should look like this now:

![The File menu in the tree](tutorial06/fig01.png)

In the Designer window, the menu is already responsive.
You can check what it will look like in the final program when you click on the menu items. Note that the shortcuts are automatically listed in the right side of the menu items.

![File menu opened](tutorial06/fig02.png)

The File and Edit menus contain regular **Menu Items** that act as triggers in a similar way as buttons do: when clicked, a callback function will be called. We will work on the View menu in section 9 of this tutorial. The View menu will hold different types of menu items.

## 3. The edit widget

With the window selected, click
![Text Editor](../source/fluid/pixmaps_svg/flTextEdit.svg) (Text
Editor in the Text section). Set its Name to `editor`. It will automatically be positioned inconveniently to overlap with the menu bar. Grab it with the mouse and drag it to the upper left corner until you see the top and left bars light up red. That red color indicates the editor is touching both sides. Then, click and drag the lower right handle all the way to the lower right corner of the window. When you see arched lines, you have sized the editor larger than the window. In the GUI, the editor dimensions should now be X 0, Y 22, W 640 and H 458. Tick Resizable (GUI tab, Attributes), so the editor grows
and shrinks with the window as explained in the previous tutorial.

The Fluid windows should now look like this:

![windows step3](tutorial06/fig03.png)



A Text Editor shows text, but doesn't hold it. The text is in a
`TextBuffer`, which every Text Editor gets when it is made, empty.
`editor.buffer` is that buffer. When you Run the program at this point, you can start entering text. However, none of the menu items actually have any callbacks hooked up yet, so you cannot save the buffer to a file or open a new file or activate any function in the edit menu. However, the text buffer itself already supports basic functions such as Cut/Copy/Paste and Undo using the regular keyboard shortcuts as built in features of the text editor.  



## 4. What Fluid makes of a menu

Open the Code Editor (Alt+C) and select the menu bar:

![The menu bar in the Code Editor](tutorial06/fig04.png)

The Code Editor shows what D code Fluid will generate when the program is compiled.
It shows the syntax highlighted D code.
The highlighted code with a background is the code related to the widget selected in the Project tree.
The yellow-highlighted portions are the parts you can edit manually directly in the Code Editor.
When you do, the corresponding settings in the Properties window will change on the fly to produce the code you want. It can sometimes be easier to edit the code directly. Go ahead and modify some parameter names, coordinates etc, to see how the Design window changes. When you do things that are not valid code, such as deleting one of the four coordinates of a widget, the old values will be reset when the cursor leaves that area.

When you use the cursors to move around in the Code Editor and you move out of a highlighted area, Fluid will automatically move the cursor to the next editable field in the code and highlight the corresponding widget in the project tree and design window. When you keep the Properties window open, you will see it jump around in its tabs as well.

The code Fluid generates for the menu structure is an array of `MenuItems`:  

 


```D
auto menubarMenu = [
    MenuItem("&File", 0, null, menuSubmenu, Labeltype.normalLabel, 0, 14, 0),
    MenuItem("&New", stateCtrl|'n', null, 0, Labeltype.normalLabel, 0, 14, 0),
    ...
    MenuItem(null),
    MenuItem("&Edit", 0, null, menuSubmenu, Labeltype.normalLabel, 0, 14, 0),
    ...
    MenuItem(null),
];
menubar = new MenuBar(0, 0, 640, 22);
menubar.menu(menubarMenu);
```

These items are not exactly the same as widgets. Each `MenuItem` holds a label, a
shortcut, a callback (`null` for now) and flags: `menuSubmenu` for a
menu, `menuDivider` for an item with a line under it. A submenu's
items follow it in the array, and `MenuItem(null)` closes it. The last
`MenuItem(null)` ends the whole array. It is relatively easy in D to add and remove array entries and it is possible to change the menu structure dynamically during the execution of the program depending on how the GUI should function. Keep in mind, however, that GUIs that constantly change become a maze to a user. If a functionality needs to be blocked, it is better to mark its menu item as inactive rather than deleting it entirely from the menu. A frustrated user will look endlessly for the missing feature, whereas a greyed-out menu item tells them immediately that that feature is currently not available. 

## 5. The callbacks

As stated, MenuItems can define callbacks to provide functionality. Like a button, each item gets a callback in the D tab. Each one only calls
a function in a module of your own. Define the callbacks according to the following table. It is easiest to click through them one by one and copy and paste the corresponding callback into the respective D tabs:

| Item | Callback |
|---|---|
| New | `newFile();` |
| Open... | `openFile();` |
| Save | `saveFile();` |
| Save As... | `saveFileAs();` |
| Quit | `quit();` |
| Undo | `editUndo();` |
| Cut | `editCut();` |
| Copy | `editCopy();` |
| Paste | `editPaste();` |


At this point, when you try to run the program, you will get an error like `Error: undefined identifier newFile` as none of the callback functions have been defined yet:

![undefined callback](tutorial06/fig05.png)

The Code Editor now shows each callback in its item, in this example the `newFile` callback:

```D
MenuItem("&New", stateCtrl|'n', (o)
{
    newFile();
}, 0, Labeltype.normalLabel, 0, 14, 0),
```

In a menu item's callback, `o` is the menu bar, not the item.


## 6. The File menu in `actions.d`

For the next step, ensure that no widgets are selected in the Project Tree by clicking somewhere beneath it or choose Edit > Select None and add a Code node. This node should enter at the very top of the Tree and, in it, you will refer to the business logic by typing `import actions;` either in the Code Editor or in the Properties window for that Code node.

```D
import actions;
```

![The tree with the Code node](tutorial06/fig06.png)

The callback functions have already been defined in a module with all the business logic in the fldtk project folder. Save [`actions.d`](tutorial06/actions.d) to the folder `source` in
your project folder, next to `notepad.d`, not in the project folder
itself: dub only compiles the `.d` files in `source` for a dub project. With `actions.d` in
the `source` folder, the build should go through and launch the editor. 



**Using the widgets.** `actions.d` starts with:

```D
import fl;
import std.path : baseName;
import notepad;

string fileName;   // the file being edited, empty for a new text
bool changed;      // true when the text has changes that aren't saved
```

Notice the cross reference in `actions.d` to notepad on the third line. `import notepad;` gives `actions.d` the variables Fluid makes for the
named widgets: `window`, `menubar` and `editor`. `notepad.d` imports
`actions` as well, so the two modules import each other. D allows
that and this ensures that the GUI and the business logic use the same memory addresses for the same variables. In the now working notepad app, do File->Open and use the dialog to open the source/actions.d file. You are highly encouraged to browse through this file and see how fldtk handles the various file operations. They will be explained in detail below. In it, you will also encounter several functions performed on the text buffer explained in the following table.

**The text buffer.** Loading, saving and clearing go through the
editor's buffer:

| Call | Does |
|---|---|
| `editor.buffer.text("")` | removes all the text by setting the buffer to an empty string |
| `editor.buffer.text()` | returns all the text as a string |
| `editor.buffer.loadfile(name)` | replaces the text with a file's; returns 0 when it worked |
| `editor.buffer.savefile(name)` | writes the text to a file; returns 0 when it worked |
| `editor.buffer.append("...")` | adds text at the end |

**Noticing changes.** `addModifyCallback()` gives the buffer a function
to call at every change, typed or from code. Give the editor this
setup code (D tab, "setup"). Until you add this function, the program is not aware that you changed anything and will not prompt you to save the file when you try to close the window. Note that this is a specific callback function defined by the **TextEditor** widget, not a regular callback:

```D
editor.buffer.addModifyCallback((pos, nInserted, nDeleted, nRestyled, deletedText) {
    if (nInserted > 0 || nDeleted > 0)
        setChanged(true);
});
```

![defining the Modified callback](tutorial06/fig07.png)

The function gets five values about the change; it only needs to know
whether text was inserted or deleted. `setChanged()` sets `changed`,
and `updateTitle()` puts a `*` in front of the file name in the title:

```D
void setChanged(bool c)
{
    changed = c;
    updateTitle();
}

void updateTitle()
{
    string name = fileName.length ? baseName(fileName) : "Untitled";
    window.label = (changed ? "*" : "") ~ name ~ " - Notepad";
}
```

Launch the app again; you will see the star appear in the window title when you enter some text.

**Opening and saving.** `fileChooser()` shows the file chooser and
returns the chosen file, or `null` for Cancel. `alert()` reports what
went wrong:

```D
void openFile()
{
    if (!okToDiscard())
        return;
    string name = fileChooser("Open", "*", null);
    if (name is null)
        return;
    if (editor.buffer.loadfile(name) != 0)
    {
        alert("Can't open " ~ name);
        return;
    }
    fileName = name;
    setChanged(false);
}
```

`saveFile()` asks for a name through `saveFileAs()` when the text has
none yet. Both return whether the text was saved; `okToDiscard()`,
below, needs that.

**Asking first.** New, Open... and Quit would throw away unsaved
changes. `okToDiscard()` asks first:

```D
bool okToDiscard()
{
    if (!changed)
        return true;
    int answer = choice("The text has unsaved changes.", "Cancel", "Save", "Don't Save");
    if (answer == 1)
        return saveFile();
    return answer == 2;
}
```

To test, start the app again, type something and then do File->Quit or press Ctrl+Q. You should be prompted for the choice to cancel, save, or discard the contents of the text buffer.

![Asking before discarding changes](tutorial06/fig08.png)

`choice()` shows up to three buttons, from right to left, and returns
0, 1 or 2 for the one clicked. The middle one, here Save, is the
default: Return picks it. Escape and the window's close button return
0, here Cancel.

**Quitting.** Quit hides the window. When a program's last window is
hidden, `fl.run()` returns and the program ends:

```D
void quit()
{
    if (okToDiscard())
        window.hide();
}
```

## 7. Closing the window

Quit asks first, but the window manager's close button or pressing Escape do not: they hide the window straight away, changes or not. The close button runs the
window's own callback, and that callback hides the window unless you
set another one by overriding it with our own `quit` function. To do so, select the window and set its callback (in the D tab) to:

```D
quit();
```

Test it again and you will see that the close button and Escape now also cause the program to ask you to save the file first. 

## 8. The Edit menu

The editor already handles Ctrl+Z, Ctrl+X, Ctrl+C and Ctrl+V itself. The
Edit menu shows these commands to users who don't know the keys, and
calls the editor's own functions for them:

```D
void editUndo()  { TextEditor.kfUndo(0, editor); }
void editCut()   { TextEditor.kfCut(0, editor); }
void editCopy()  { TextEditor.kfCopy(0, editor); }
void editPaste() { TextEditor.kfPaste(0, editor); }
```

These are the functions the keys call; `kf` is for "key function".
The `edit` in front of the names keeps them apart from fldtk's own
`copy()` and `paste()`, which work on the clipboard.

Next, we will return to the View menu to demonstrate special menu features and additional capabilities of the **TextEditor** widget. 

## 9. The View menu: ticks and radio items

A **Checkbox Menu Item**
(![Checkbox Menu Item](../source/fluid/pixmaps_svg/flCheckMenuitem.svg))
has a tick mark that each pick turns on or off, as a Check Button does.
Give View three, with their code right in the callbacks:

| Label | Divider |
|---|---|
| `&Word wrap` | |
| `&Line numbers` | |
| `&Overwrite` | ticked |

The item has turned its tick on or off by the time its callback runs.
The callback reads it from the menu bar: `mvalue()` is the item
picked last, and its `value()` is 1 when it is ticked. `actions.d`
has a function for that:

```D
bool pickedIsOn()
{
    return menubar.mvalue.value != 0;
}
```

The callbacks:

```D
// Word wrap
if (pickedIsOn())
    editor.wrapMode(WrapMode.wrapAtBounds, 0);
else
    editor.wrapMode(WrapMode.wrapNone, 0);
```

```D
// Line numbers
editor.linenumberWidth(pickedIsOn() ? 40 : 0);
editor.redraw();
```

```D
// Overwrite
editor.insertMode(!pickedIsOn());
```

Here `editor` is the variable Fluid makes in `notepad.d` for the widget
named `editor`, the same one `actions.d` uses.

`linenumberWidth()` sets the width of the column with the line
numbers; 0 hides it.

The Insert key also switches overwrite mode, without changing the
tick. After Insert, the tick shows the wrong mode until the next pick.

Hit F5 and the program should compile and you should see the three toggles spring to action when you select them.

A **Radio Menu Item**
(![Radio Menu Item](../source/fluid/pixmaps_svg/flRadioMenuitem.svg))
is one of a set, as a Radio Button is ([Tutorial 3](TUTORIAL03.md)):
picking one clears the others. Add a Submenu `&Cursor` to View, with
six Radio Menu Items. Each item's callback sets its own style, so
it doesn't have to ask which item was picked. The callbacks call the editor's function `cursorStyle()` directly, so they don't require any further business logic:

| Label | Callback |
|---|---|
| `&Normal` | `editor.cursorStyle(CursorStyle.normalCursor);` |
| `&Caret` | `editor.cursorStyle(CursorStyle.caretCursor);` |
| `&Dim` | `editor.cursorStyle(CursorStyle.dimCursor);` |
| `&Block` | `editor.cursorStyle(CursorStyle.blockCursor);` |
| `&Heavy` | `editor.cursorStyle(CursorStyle.heavyCursor);` |
| `&Simple` | `editor.cursorStyle(CursorStyle.simpleCursor);` |

Normal is the editor's style to start with: set Normal's Value to 1
(GUI tab, Values), so it starts with its default dot as the selected one.

The Project Tree should now look like this:

![final project tree](tutorial06/fig09.png) 

## 10. Running it

Press F5. Type some text: the title gets a `*`. Try the menus, their
shortcuts, and Alt with an underlined letter. Close the window with
unsaved changes, and choose Cancel.

The finished design is the same as
[`notepad.fl`](tutorial06/notepad.fl) in fldtk's `docs/tutorial06`
folder, with [`actions.d`](tutorial06/actions.d) next to it. To run
it, copy `notepad.fl` into a folder of your own and `actions.d` into
a folder `source` in it, as [Where fldtk and the tutorials
are](TUTORIALS.md#where-fldtk-and-the-tutorials-are) explains. With
`actions.d` anywhere else, the build fails.

The editor has a blinking cursor. Cursor blinking can be set in the `fldtk-options` program, but each fldtk program can also switch blinking off or change its speed itself. As an exercise, add some menu items to play with that feature. Hint: `fl.cursorBlink(ms)` sets how many milliseconds the cursor is shown and then hidden; 0 stops the blinking.

## Summary

You have built a menu bar in Fluid, with menus, items, shortcuts,
underlined letters and dividers, ticked items and radio items. A menu
is one array of `MenuItem`s, not a set of widgets, and every item has
a callback, as a button does. A callback holds a line or two of code
itself, or calls a function in a module of your own. That module
imports the design's module to use its named widgets. The text lives
in a `TextBuffer`, which loads and saves files and reports every
change. `choice()` asks before changes are
lost, and the window's own callback makes its close button ask too.

This concludes Tutorial 6.
