// macOS backend check: modal windows, popup menus and tooltips. Posts
// mouse and key events (NSApp postEvent:) and prints PASS or FAIL for
// each step:
//   a modal window: modal() is it, it is above the main window, which
//   can't become key and doesn't get clicks, while the modal window does;
//   hiding it ends modal();
//   a popup menu (MenuButton.popup()): its menu window is shown in front
//   of the main window (at the same window level, as in FLTK) without
//   taking the keyboard, Down then Return pick the
//   first item, Escape picks nothing;
//   a tooltip: shown when the mouse rests on its widget, above the main
//   window, not key, gone when the mouse leaves.
//
// It moves the mouse cursor, since FLTK reads the pointer position from
// the cursor: don't touch the mouse while it runs.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/popups.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_popups && build/check_popups
import std.format : format;
import std.stdio;
import std.string : toStringz;

import fl;
import fl.cocoa;
static import fl.tooltip;

extern (C) int CGWarpMouseCursorPosition(CGPoint p);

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
        fl.core.wait(0.03);
}

NSWindow nsWindowOf(Window win)
{
    return NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
}

/// Clicks (x, y) of `win`, in FLTK units: the real cursor moves there,
/// then a press and a release are posted to the window.
void click(Window win, int x, int y)
{
    CGWarpMouseCursorPosition(CGPoint(win.x() + x, win.y() + y));
    settle(0.1);
    auto at = NSPoint(x, win.h() - y);
    auto app = NSApplication.sharedApplication();
    app.postEvent(NSEvent.mouseEventWithType(NSEventTypeLeftMouseDown, at, 0, 0, cast(NSInteger) win.osId(),
        null, 0, 1, 1), false);
    app.postEvent(NSEvent.mouseEventWithType(NSEventTypeLeftMouseUp, at, 0, 0, cast(NSInteger) win.osId(),
        null, 0, 1, 0), false);
    settle(0.3);
}

/// Posts a key press (down and up) to `win`.
void key(Window win, string chars, ushort keyCode)
{
    auto s = NSString.stringWithUTF8String(chars.toStringz);
    auto app = NSApplication.sharedApplication();
    foreach (type; [NSEventTypeKeyDown, NSEventTypeKeyUp])
        app.postEvent(NSEvent.keyEventWithType(type, NSPoint(0, 0), 0, 0, cast(NSInteger) win.osId(), null,
            s, s, false, keyCode), false);
}

/// The first shown window `pred` accepts, or null.
Window shownWindow(bool delegate(Window) pred)
{
    for (auto w = fl.core.firstWindow(); w !is null; w = fl.core.nextWindow(w))
        if (pred(w)) return w;
    return null;
}

void main()
{
    auto win = new Window(200, 200, 400, 260, "popups check");
    int mainClicks, modalClicks;
    string picked;
    auto mainButton = new Button(20, 20, 150, 40, "Main button");
    mainButton.callback((Widget w) { mainClicks++; });
    auto menu = new MenuButton(20, 80, 150, 30, "Menu");
    menu.add("Alpha", 0, (Widget w) { picked = "Alpha"; });
    menu.add("Beta", 0, (Widget w) { picked = "Beta"; });
    auto tipped = new Button(20, 140, 150, 40, "Tooltip here");
    tipped.tooltip("A tooltip");
    win.end();
    win.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(1);

    // -- a modal window ---------------------------------------------------
    auto dialog = new Window(250, 100, "modal");
    auto modalButton = new Button(20, 30, 150, 40, "Modal button");
    modalButton.callback((Widget w) { modalClicks++; });
    dialog.end();
    dialog.setModal();
    dialog.show();
    settle(0.8);
    check("modal() is the modal window", fl.core.modal() is dialog);
    check("the modal window is above the main window", nsWindowOf(dialog).level() > nsWindowOf(win).level(),
        format("levels %s and %s", nsWindowOf(dialog).level(), nsWindowOf(win).level()));
    check("the main window can't become key", !nsWindowOf(win).canBecomeKeyWindow());
    click(win, 95, 40);
    check("a click in the main window is ignored", mainClicks == 0, format("%s clicks", mainClicks));
    click(dialog, 95, 50);
    check("a click in the modal window works", modalClicks == 1, format("%s clicks", modalClicks));
    dialog.hide();
    settle(0.5);
    check("hiding the modal window ends modal()", fl.core.modal() is null);
    check("the main window can become key again", nsWindowOf(win).canBecomeKeyWindow());
    click(win, 95, 40);
    check("the main window gets clicks again", mainClicks == 1, format("%s clicks", mainClicks));

    // -- a popup menu -------------------------------------------------------
    bool menuShown, menuAbove, menuNotKey;
    fl.core.addTimeout(0.6, () {
        auto menuWin = shownWindow((Window w) => w.menuWindow());
        menuShown = menuWin !is null && nsWindowOf(menuWin).isVisible();
        if (menuShown)
        {
            // FLTK leaves menu windows at the normal level, ordered in front
            menuAbove = nsWindowOf(menuWin).orderedIndex() < nsWindowOf(win).orderedIndex();
            menuNotKey = !nsWindowOf(menuWin).isKeyWindow();
        }
        key(win, "\uF701", 125); // Down
        key(win, "\r", 36);      // Return
    });
    auto item = menu.popup();
    settle(0.3);
    check("popup(): a menu window is shown", menuShown);
    check("popup(): the menu is in front of the main window, not key", menuAbove && menuNotKey,
        format("above %s, not key %s", menuAbove, menuNotKey));
    check("popup(): Down then Return pick the first item", item !is null && picked == "Alpha",
        format("picked '%s'", picked));
    check("popup(): the menu window is gone", shownWindow((Window w) => w.menuWindow()) is null);

    picked = null;
    fl.core.addTimeout(0.6, () { key(win, "\x1b", 53); }); // Escape
    item = menu.popup();
    settle(0.3);
    check("popup(): Escape picks nothing", item is null && picked is null, format("picked '%s'", picked));

    // -- a tooltip ------------------------------------------------------------
    fl.tooltip.delay(0.3);
    CGWarpMouseCursorPosition(CGPoint(win.x() + 95, win.y() + 160));
    NSApplication.sharedApplication().postEvent(NSEvent.mouseEventWithType(NSEventTypeMouseMoved,
        NSPoint(95, win.h() - 160), 0, 0, cast(NSInteger) win.osId(), null, 0, 0, 0), false);
    settle(1.2);
    auto tip = shownWindow((Window w) => w.tooltipWindow());
    check("a tooltip shows when the mouse rests on its widget", tip !is null);
    if (tip !is null)
    {
        check("the tooltip is above the main window", nsWindowOf(tip).level() > nsWindowOf(win).level(),
            format("levels %s and %s", nsWindowOf(tip).level(), nsWindowOf(win).level()));
        check("the tooltip doesn't take the keyboard", !nsWindowOf(tip).isKeyWindow()
            && nsWindowOf(win).isKeyWindow());
    }
    CGWarpMouseCursorPosition(CGPoint(win.x() + 300, win.y() + 230));
    NSApplication.sharedApplication().postEvent(NSEvent.mouseEventWithType(NSEventTypeMouseMoved,
        NSPoint(300, win.h() - 230), 0, 0, cast(NSInteger) win.osId(), null, 0, 0, 0), false);
    settle(0.8);
    check("the tooltip goes when the mouse leaves", shownWindow((Window w) => w.tooltipWindow()) is null);

    win.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
