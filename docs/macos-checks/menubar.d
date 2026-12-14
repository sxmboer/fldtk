// macOS backend check: the system menu bar (SysMenuBar). Builds a menu
// bar, then inspects the native menus through AppKit (NSApp.mainMenu)
// rather than through System Events, and prints PASS or FAIL for each:
//   the bar's menus and items in the native menu bar, key equivalents,
//   items run from the native menu (plain, toggle, radio), a shortcut
//   typed in a window (a synthesized Cmd+O), changes to the menu array,
//   the Window menu following windows as they open, get renamed and close,
//   SysMenuBar.about(), MacAppMenu.customApplicationMenuItems(), and,
//   last, Cmd+Q (a synthesized key event), which closes every window.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/menubar.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_menubar && build/check_menubar
import std.format : format;
import std.stdio;
import std.string : fromStringz, toStringz;

import fl;
import fl.cocoa;

int failures;

void check(string what, bool ok, string detail = null)
{
    writeln(ok ? "PASS " : "FAIL ", what, detail.length ? " (" ~ detail ~ ")" : "");
    stdout.flush();
    if (!ok) failures++;
}

/// Runs the event loop for `seconds`.
void settle(double seconds)
{
    import std.datetime.stopwatch : StopWatch, AutoStart;

    auto sw = StopWatch(AutoStart.yes);
    while (sw.peek.total!"msecs" < seconds * 1000)
        fl.core.wait(0.05);
}

string str(NSString s)
{
    if (s is null) return null;
    auto p = s.UTF8String();
    return p is null ? null : fromStringz(p).idup;
}

NSMenu mainMenu() { return NSApplication.sharedApplication().mainMenu(); }

/// The titles of the native menu bar's menus, the application menu excluded.
string[] barTitles()
{
    string[] titles;
    foreach (i; 1 .. mainMenu().numberOfItems())
        titles ~= str(mainMenu().itemAtIndex(i).title());
    return titles;
}

/// The native submenu titled `title` in the menu bar, or null.
NSMenu barMenu(string title)
{
    auto item = mainMenu().itemWithTitle(NSString.stringWithUTF8String(title.toStringz));
    return item !is null ? item.submenu() : null;
}

/// The index of the item titled `title` in `menu`, or -1.
NSInteger indexOf(NSMenu menu, string title)
{
    if (menu is null) return -1;
    foreach (i; 0 .. menu.numberOfItems())
        if (str(menu.itemAtIndex(i).title()) == title) return i;
    return -1;
}

NSMenuItem itemOf(NSMenu menu, string title)
{
    auto i = indexOf(menu, title);
    return i >= 0 ? menu.itemAtIndex(i) : null;
}

/// Chooses the item titled `title` of `menu`, as a click would.
void choose(NSMenu menu, string title)
{
    auto i = indexOf(menu, title);
    if (i >= 0) menu.performActionForItemAtIndex(i);
}

/// Posts a Cmd+`key` key down (and up) to `win`, as if typed.
void postCommandKey(Window win, string key, ushort keyCode)
{
    auto app = NSApplication.sharedApplication();
    auto chars = NSString.stringWithUTF8String(key.toStringz);
    foreach (type; [NSEventTypeKeyDown, NSEventTypeKeyUp])
    {
        auto event = NSEvent.keyEventWithType(type, NSPoint(0, 0), NSEventModifierFlagCommand, 0,
            cast(NSInteger) win.osId(), null, chars, chars, false, keyCode);
        app.postEvent(event, false);
    }
}

int opened, saved, about, preferences;

void main()
{
    MenuItem[] items = [
        MenuItem("&File", 0, null, menuSubmenu),
            MenuItem("&Open", stateCommand | 'o', (Widget w) { opened++; }),
            MenuItem("&Save", stateCommand | stateShift | 's', (Widget w) { saved++; }, menuDivider),
            MenuItem("Toggle", 0, null, menuToggle),
            MenuItem("Radio A", 0, null, menuRadio | menuValue),
            MenuItem("Radio B", 0, null, menuRadio),
            MenuItem("Hidden", 0, null, menuInvisible),
            MenuItem("Disabled", 0, null, menuInactive),
            MenuItem(null),
        MenuItem("Edit", 0, null, menuSubmenu),
            MenuItem("Undo", stateCommand | 'z', null),
            MenuItem(null),
        MenuItem("Help", 0, null, menuSubmenu),
            MenuItem("Manual", 0, null),
            MenuItem(null),
        MenuItem(null),
    ];

    auto win = new Window(100, 100, 400, 300, "menubar check");
    auto bar = new SysMenuBar(0, 0, 400, 30);
    bar.menu(items);
    win.end();

    check("the bar isn't a child of the window", bar.parent() is null);
    check("isGlobal()", bar.isGlobal());
    check("sysMenuBar() is the bar", sysMenuBar() is bar);

    SysMenuBar.about((Widget w) { about++; });
    MenuItem[] custom = [
        MenuItem("Preferences…", 0, (Widget w) { preferences++; }, menuDivider),
        MenuItem(null),
    ];
    MacAppMenu.customApplicationMenuItems(custom);

    win.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(1);

    // -- structure ---------------------------------------------------
    check("menus: File, Edit, Window, Help", barTitles() == ["File", "Edit", "Window", "Help"],
        format("%s", barTitles()));
    NSMenu file = barMenu("File");
    check("File has its items, without '&' and the invisible one",
        file !is null && indexOf(file, "Open") >= 0 && indexOf(file, "Save") >= 0 && indexOf(file, "Hidden") < 0);
    check("a divider makes a separator", file !is null && indexOf(file, "Save") >= 0
        && file.itemAtIndex(indexOf(file, "Save") + 1).isSeparatorItem());
    auto open = itemOf(file, "Open");
    check("Open's key equivalent is Cmd+O", open !is null && str(open.keyEquivalent()) == "o"
        && open.keyEquivalentModifierMask() == NSEventModifierFlagCommand,
        open is null ? "no item" : format("'%s' %x", str(open.keyEquivalent()), open.keyEquivalentModifierMask()));
    auto save = itemOf(file, "Save");
    check("Save's key equivalent is Cmd+Shift+S", save !is null && str(save.keyEquivalent()) == "s"
        && save.keyEquivalentModifierMask() == (NSEventModifierFlagCommand | NSEventModifierFlagShift),
        save is null ? "no item" : format("'%s' %x", str(save.keyEquivalent()), save.keyEquivalentModifierMask()));
    auto disabled = itemOf(file, "Disabled");
    check("an inactive item is disabled", disabled !is null && !disabled.isEnabled());
    check("radio A starts checked", itemOf(file, "Radio A") !is null
        && itemOf(file, "Radio A").state() == NSControlStateValueOn);

    // -- running items from the native menu ---------------------------
    choose(file, "Open");
    settle(0.2);
    check("choosing Open runs its callback", opened == 1, format("%s", opened));
    choose(file, "Toggle");
    settle(0.2);
    int toggleIndex = bar.findIndex("&File/Toggle");
    check("choosing Toggle sets its value", bar.menu()[toggleIndex].value() != 0);
    check("Toggle's native item is checked", itemOf(barMenu("File"), "Toggle").state() == NSControlStateValueOn);
    choose(barMenu("File"), "Radio B");
    settle(0.2);
    check("choosing Radio B selects it", bar.menu()[bar.findIndex("&File/Radio B")].value() != 0
        && bar.menu()[bar.findIndex("&File/Radio A")].value() == 0);
    check("Radio B's native item is checked, Radio A's isn't",
        itemOf(barMenu("File"), "Radio B").state() == NSControlStateValueOn
        && itemOf(barMenu("File"), "Radio A").state() == NSControlStateValueOff);

    // -- a shortcut typed in a window -----------------------------------
    postCommandKey(win, "o", 31);
    settle(0.5);
    check("Cmd+O in the window runs Open", opened == 2, format("%s", opened));

    // -- changes to the menu array ----------------------------------------
    bar.add("Edit/Redo", stateCommand | stateShift | 'z', null);
    check("add() adds the native item", indexOf(barMenu("Edit"), "Redo") >= 0);
    bar.replace(bar.findIndex("Edit/Redo"), "Again");
    check("replace() renames the native item", indexOf(barMenu("Edit"), "Again") >= 0
        && indexOf(barMenu("Edit"), "Redo") < 0);
    bar.remove(bar.findIndex("Edit/Again"));
    check("remove() removes the native item", indexOf(barMenu("Edit"), "Again") < 0);
    check("the Window menu survives the changes", barTitles() == ["File", "Edit", "Window", "Help"],
        format("%s", barTitles()));

    // -- the Window menu ----------------------------------------------
    NSMenu windowMenu = barMenu("Window");
    check("the Window menu has Minimize", indexOf(windowMenu, "Minimize") >= 0);
    check("the Window menu lists the window", indexOf(windowMenu, "menubar check") >= 0);
    win.label("menubar renamed");
    settle(0.3);
    windowMenu = barMenu("Window");
    check("renaming the window renames its entry", indexOf(windowMenu, "menubar renamed") >= 0
        && indexOf(windowMenu, "menubar check") < 0);
    auto second = new Window(200, 200, 200, 100, "second window");
    second.end();
    second.show();
    settle(0.5);
    windowMenu = barMenu("Window");
    check("a new window gets an entry", indexOf(windowMenu, "second window") >= 0);
    auto secondItem = itemOf(windowMenu, "second window");
    check("the new window's entry is checked", secondItem !is null && secondItem.state() == NSControlStateValueOn);
    choose(windowMenu, "menubar renamed");
    settle(0.5);
    check("choosing a window's entry makes it the key window",
        NSApplication.sharedApplication().keyWindow() !is null
        && NSApplication.sharedApplication().keyWindow().windowNumber() == cast(NSInteger) win.osId());
    second.hide();
    settle(0.5);
    check("a hidden window loses its entry", indexOf(barMenu("Window"), "second window") < 0);

    // -- the application menu -------------------------------------------
    NSMenu appMenu = mainMenu().itemAtIndex(0).submenu();
    string appName = str(NSProcessInfo.processInfo().processName());
    check("the application menu starts with About", str(appMenu.itemAtIndex(0).title()) == "About " ~ appName,
        str(appMenu.itemAtIndex(0).title()));
    appMenu.performActionForItemAtIndex(0);
    settle(0.2);
    check("SysMenuBar.about() sets About's callback", about == 1, format("%s", about));
    // after About, a separator, the two Print Front Window items and a separator, as in FLTK
    check("custom items come after About and the Print Front Window items", appMenu.itemAtIndex(1).isSeparatorItem()
        && str(appMenu.itemAtIndex(2).title()) == MacAppMenu.print && appMenu.itemAtIndex(4).isSeparatorItem()
        && str(appMenu.itemAtIndex(5).title()) == "Preferences…", str(appMenu.itemAtIndex(5).title()));
    appMenu.performActionForItemAtIndex(5);
    settle(0.2);
    check("choosing a custom item runs its callback", preferences == 1, format("%s", preferences));
    check("the application menu has Quit", indexOf(appMenu, "Quit " ~ appName) >= 0);

    // -- Cmd+Q, last: it quits ------------------------------------------
    if (failures) writefln("%s failure(s) before Cmd+Q", failures);
    postCommandKey(win, "q", 12);
    settle(1);
    check("Cmd+Q closes every window", !win.shown() && firstWindow() is null);
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
