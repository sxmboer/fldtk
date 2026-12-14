// macOS backend check: several windows, screens, subwindows and idle
// callbacks. Compares fldtk's state with AppKit's and prints PASS or FAIL
// for each step:
//   three windows stack in the order they are shown, show() brings one
//   back to the front, firstWindow() follows;
//   a window moved to the second screen is on it (fldtk's screenNum() and
//   its NSWindow's screen), then back;
//   a subwindow moved and resized follows, in AppKit's coordinates;
//   an idle callback runs while the event loop waits, and stops once
//   removed.
// The screen steps are skipped with one screen.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/windows.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_windows && build/check_windows
import std.format : format;
import std.math : abs;
import std.stdio;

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

NSWindow nsWindowOf(Window win)
{
    return NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
}

/// The index in NSScreen.screens of the screen holding `nsw`, or -1.
long screenIndex(NSWindow nsw)
{
    NSArray screens = NSScreen.screens();
    NSScreen screen = nsw.screen();
    foreach (i; 0 .. screens.count())
        if (cast(void*) screens.objectAtIndex(i) is cast(void*) screen) return i;
    return -1;
}

void main()
{
    // -- stacking --------------------------------------------------------
    Window[3] wins;
    foreach (i, ref w; wins)
    {
        w = new Window(100 + cast(int) i * 60, 100 + cast(int) i * 60, 300, 200, format("window %s", i + 1));
        w.end();
        w.show();
        settle(0.4);
    }
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(0.5);
    auto order = () => format("%s %s %s", nsWindowOf(wins[0]).orderedIndex(), nsWindowOf(wins[1]).orderedIndex(),
        nsWindowOf(wins[2]).orderedIndex());
    check("the last window shown is in front", nsWindowOf(wins[2]).orderedIndex() < nsWindowOf(wins[1]).orderedIndex()
        && nsWindowOf(wins[1]).orderedIndex() < nsWindowOf(wins[0]).orderedIndex(), order());
    check("firstWindow() is the last window shown", fl.core.firstWindow() is wins[2]);
    wins[0].show();
    settle(0.5);
    check("show() brings a shown window back to the front", nsWindowOf(wins[0]).orderedIndex()
        < nsWindowOf(wins[2]).orderedIndex(), order());
    check("firstWindow() follows", fl.core.firstWindow() is wins[0]);
    check("it is the key window", nsWindowOf(wins[0]).isKeyWindow());

    // -- moving between screens ------------------------------------------
    auto win = wins[0];
    if (fl.core.screenCount() < 2)
        writeln("SKIP moving between screens: one screen");
    else
    {
        int sx, sy, sw, sh;
        fl.core.screenWorkArea(sx, sy, sw, sh, 1);
        int ox = win.x(), oy = win.y();
        win.position(sx + 50, sy + 50);
        settle(0.8);
        check("position() on the second screen: screenNum() is 1", win.screenNum() == 1,
            format("screenNum %s at %s,%s", win.screenNum(), win.x(), win.y()));
        long expected = screenIndex(nsWindowOf(win));
        int fx, fy, fw, fh;
        fl.core.screenXYWH(fx, fy, fw, fh, 1);
        NSRect frame = (cast(NSScreen) cast(void*) NSScreen.screens().objectAtIndex(expected >= 0 ? expected : 0)).frame();
        check("its NSWindow is on that screen", expected >= 0 && cast(int) frame.size.width == fw
            && cast(int) frame.size.height == fh,
            format("NSScreen %s, %sx%s vs fldtk screen 1 %sx%s", expected, frame.size.width, frame.size.height, fw, fh));
        check("the window keeps its size", win.w() == 300 && win.h() == 200, format("%sx%s", win.w(), win.h()));
        win.position(ox, oy);
        settle(0.8);
        check("back on the first screen", win.screenNum() == 0 && win.x() == ox && win.y() == oy,
            format("screenNum %s at %s,%s", win.screenNum(), win.x(), win.y()));
    }

    // -- a subwindow moved and resized -----------------------------------
    auto parentWin = new Window(500, 300, 360, 260, "subwindow parent");
    auto sub = new Window(20, 20, 100, 80);
    auto redBox = new Box(0, 0, 100, 80);
    redBox.box(Boxtype.flatBox);
    redBox.color(red);
    sub.end();
    parentWin.end();
    parentWin.show();
    settle(0.8);
    sub.resize(150, 120, 160, 100);
    settle(0.5);
    NSRect content = nsWindowOf(parentWin).contentRectForFrameRect(nsWindowOf(parentWin).frame());
    NSRect subFrame = nsWindowOf(sub).frame();
    // AppKit's origin is the bottom left of the main screen
    double wantX = content.origin.x + 150;
    double wantY = content.origin.y + content.size.height - 120 - 100;
    check("a moved and resized subwindow is where fldtk says, in AppKit",
        abs(subFrame.origin.x - wantX) < 1.5 && abs(subFrame.origin.y - wantY) < 1.5
        && cast(int) subFrame.size.width == 160 && cast(int) subFrame.size.height == 100,
        format("frame %s,%s %sx%s, wanted %s,%s 160x100", subFrame.origin.x, subFrame.origin.y,
            subFrame.size.width, subFrame.size.height, wantX, wantY));
    parentWin.position(parentWin.x() + 40, parentWin.y() + 30);
    settle(0.6);
    content = nsWindowOf(parentWin).contentRectForFrameRect(nsWindowOf(parentWin).frame());
    subFrame = nsWindowOf(sub).frame();
    check("the subwindow moves with its parent",
        abs(subFrame.origin.x - (content.origin.x + 150)) < 1.5
        && abs(subFrame.origin.y - (content.origin.y + content.size.height - 220)) < 1.5,
        format("frame %s,%s", subFrame.origin.x, subFrame.origin.y));

    // -- idle callbacks ---------------------------------------------------
    int idleCalls;
    void idle() { idleCalls++; }
    fl.core.addIdle(&idle);
    settle(0.5);
    int counted = idleCalls;
    check("an idle callback runs while the event loop waits", counted > 5, format("%s calls", counted));
    fl.core.removeIdle(&idle);
    settle(0.3);
    int after = idleCalls;
    settle(0.3);
    check("removeIdle() stops it", idleCalls == after, format("%s then %s", after, idleCalls));

    parentWin.hide();
    foreach (w; wins) w.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
