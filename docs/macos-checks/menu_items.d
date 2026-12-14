// macOS backend check: the application menu's standard items and the
// Window menu's tab items. Runs items through AppKit
// (performActionForItemAtIndex:), and prints PASS or FAIL for each step:
//   Hide (Cmd+H) hides the program, which is then unhidden; Hide Others
//   (Cmd+Option+H) and Show All are there, with their actions, but aren't
//   run: they would hide or show the other programs;
//   with two resizable windows, the tab items are disabled until Merge All
//   Windows makes one tab group (if the user's "Prefer tabs when opening
//   documents" setting is "Always", macOS tabs the windows when they are
//   shown: Move Tab To New Window takes one out first); Show Next Tab and Show Previous Tab
//   select the other tab; Move Tab To New Window takes a tab out; Minimize
//   minimizes the main window.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/menu_items.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_menu_items && build/check_menu_items
import std.format : format;
import std.stdio;
import std.string : fromStringz;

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

NSWindow nsWindowOf(Window win)
{
    return NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
}

/// How many windows `win`'s tab group has (1 if it isn't tabbed).
size_t tabCount(Window win)
{
    NSArray tabs = nsWindowOf(win).tabbedWindows();
    return tabs is null ? 1 : tabs.count();
}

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

/// Whether the item titled `title` of `menu` is enabled, once the menu
/// validated its items.
bool enabled(NSMenu menu, string title)
{
    menu.update();
    auto item = itemOf(menu, title);
    return item !is null && item.isEnabled();
}

void choose(NSMenu menu, string title)
{
    auto i = indexOf(menu, title);
    if (i >= 0) menu.performActionForItemAtIndex(i);
}

void main()
{
    auto first = new Window(150, 150, 360, 220, "first tab");
    first.resizable(first);
    first.end();
    auto second = new Window(250, 250, 360, 220, "second tab");
    second.resizable(second);
    second.end();
    first.show();
    second.show();
    auto app = NSApplication.sharedApplication();
    app.activateIgnoringOtherApps(true);
    settle(1);

    // -- the application menu ---------------------------------------------
    NSMenu appMenu = app.mainMenu().itemAtIndex(0).submenu();
    string name = str(NSProcessInfo.processInfo().processName());
    auto hide = itemOf(appMenu, "Hide " ~ name);
    check("Hide is there, Cmd+H", hide !is null && str(hide.keyEquivalent()) == "h"
        && hide.keyEquivalentModifierMask() == NSEventModifierFlagCommand);
    auto others = itemOf(appMenu, "Hide Others");
    check("Hide Others is there, Cmd+Option+H, with its action", others !is null
        && str(others.keyEquivalent()) == "h"
        && others.keyEquivalentModifierMask() == (NSEventModifierFlagCommand | NSEventModifierFlagOption)
        && others.action() == sel_registerName("hideOtherApplications:"));
    auto all = itemOf(appMenu, "Show All");
    check("Show All is there, with its action", all !is null
        && all.action() == sel_registerName("unhideAllApplications:"));
    choose(appMenu, "Hide " ~ name);
    settle(1);
    check("Hide hides the program", app.isHidden());
    app.unhide(null);
    settle(1);
    check("unhidden again, its windows visible", !app.isHidden() && nsWindowOf(first).isVisible()
        && nsWindowOf(second).isVisible());
    app.activateIgnoringOtherApps(true);
    settle(0.5);

    // -- the Window menu's tab items -----------------------------------------
    NSMenu windowMenu = app.mainMenu().itemWithTitle(NSString.stringWithUTF8String("Window")).submenu();
    check("there is a Window menu", windowMenu !is null);
    if (windowMenu is null) return;
    check("resizable titled windows can be tabbed (tabbingMode Automatic)",
        nsWindowOf(first).tabbingMode() == NSWindowTabbingModeAutomatic);
    if (NSWindow.userTabbingPreference() == 1)
    { // "Prefer tabs when opening documents: Always"
        check("with \"Prefer tabs: Always\", the windows were tabbed when shown", tabCount(first) == 2,
            format("%s tabs", tabCount(first)));
        check("tabbed: Show Next Tab and Move Tab To New Window enabled, Merge All Windows not",
            enabled(windowMenu, "Show Next Tab") && enabled(windowMenu, "Move Tab To New Window")
            && !enabled(windowMenu, "Merge All Windows"));
        choose(windowMenu, "Move Tab To New Window");
        settle(1);
        app.activateIgnoringOtherApps(true);
        settle(0.5);
    }
    check("before merging: Show Next Tab is disabled, Merge All Windows enabled",
        !enabled(windowMenu, "Show Next Tab") && enabled(windowMenu, "Merge All Windows"),
        format("Show Next Tab %s, Merge All Windows %s", enabled(windowMenu, "Show Next Tab"),
            enabled(windowMenu, "Merge All Windows")));
    choose(windowMenu, "Merge All Windows");
    settle(1);
    check("Merge All Windows makes one tab group of the two windows", tabCount(first) == 2,
        format("%s tabs", tabCount(first)));
    check("after merging: Show Next Tab and Move Tab To New Window are enabled, Merge All Windows not",
        enabled(windowMenu, "Show Next Tab") && enabled(windowMenu, "Move Tab To New Window")
        && !enabled(windowMenu, "Merge All Windows"));
    NSWindow before = app.mainWindow();
    choose(windowMenu, "Show Next Tab");
    settle(0.6);
    NSWindow afterNext = app.mainWindow();
    check("Show Next Tab selects the other tab", afterNext !is null && before !is null
        && afterNext.windowNumber() != before.windowNumber());
    check("the Window menu's checked entry follows", () {
        auto title = str(afterNext.title());
        auto item = itemOf(windowMenu, title);
        return item !is null && item.state() == NSControlStateValueOn;
    }());
    choose(windowMenu, "Show Previous Tab");
    settle(0.6);
    check("Show Previous Tab goes back", app.mainWindow() !is null
        && app.mainWindow().windowNumber() == before.windowNumber());
    choose(windowMenu, "Move Tab To New Window");
    settle(1);
    check("Move Tab To New Window takes the tab out", tabCount(first) == 1, format("%s tabs", tabCount(first)));

    // -- Minimize ---------------------------------------------------------------
    app.activateIgnoringOtherApps(true);
    settle(0.5);
    NSWindow main = app.mainWindow();
    choose(windowMenu, "Minimize");
    settle(1.5);
    check("Minimize minimizes the main window", main !is null && main.isMiniaturized());
    if (main !is null) main.deminiaturize(null);
    settle(1);

    first.hide();
    second.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
