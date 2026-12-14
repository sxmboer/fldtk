// macOS backend check: window states and system services. Runs a sequence
// of steps, each checked against both fldtk's state and AppKit's (through
// the window's NSWindow), and prints PASS or FAIL for each:
//   maximize/unMaximize, fullscreen/fullscreenOff, iconize/show,
//   border(false)/border(true) on a shown window (refused while fullscreen),
//   copy to and paste from the general pasteboard (it overwrites the
//   clipboard: save it first, see docs/MACOS_PORT.md's "Checks"),
//   awake() from another thread, addFd() on a pipe, cursors (FLTK's
//   pixmaps for wait, help and the diagonal arrows; it moves the mouse
//   cursor over the window),
//   a subwindow's pixels in a capture of its window.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/features.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_features && build/check_features
import core.thread : Thread;
import core.time : msecs;
import std.format : format;
import std.process : execute, pipeProcess, Redirect, wait;
import std.stdio;

import fl;
import fl.cocoa : NSApplication, NSWindow, NSWindowStyleMaskFullScreen, NSWindowStyleMaskTitled,
    NSWindowDocumentIconButton, NSCursor, CGPoint;

extern (C) int CGWarpMouseCursorPosition(CGPoint p);

int failures;

void check(string what, bool ok, string detail = null)
{
    writeln(ok ? "PASS " : "FAIL ", what, detail.length ? " (" ~ detail ~ ")" : "");
    stdout.flush();
    if (!ok) failures++;
}

NSWindow nsWindowOf(Window win)
{
    return NSApplication.sharedApplication().windowWithWindowNumber(cast(long) win.osId());
}

/// Runs the event loop for `seconds`: AppKit animates zooming, fullscreen
/// transitions and miniaturizing.
void settle(double seconds)
{
    import std.datetime.stopwatch : StopWatch, AutoStart;

    auto sw = StopWatch(AutoStart.yes);
    while (sw.peek.total!"msecs" < seconds * 1000)
        fl.core.wait(0.05);
}

void main()
{
    auto win = new Window(100, 100, 400, 300, "features check");
    win.resizable(win);
    auto input = new Input(60, 20, 300, 30, "Text:");
    auto sub = new Window(20, 200, 80, 60);
    auto redBox = new Box(0, 0, 80, 60);
    redBox.box(Boxtype.flatBox);
    redBox.color(red);
    sub.end();
    win.end();
    win.show();
    settle(1);

    int sx, sy, sw, sh;
    screenWorkArea(sx, sy, sw, sh, win.screenNum());
    NSWindow nsw = nsWindowOf(win);
    check("the window has an NSWindow", nsw !is null);

    // -- maximize ----------------------------------------------------
    win.maximize();
    settle(1.5);
    check("maximize: maximizeActive()", win.maximizeActive());
    check("maximize: the NSWindow is zoomed", nsw.isZoomed());
    check("maximize: the window fills the work area's width", win.w() >= sw - 2,
        format("w %s, work area %s", win.w(), sw));
    win.unMaximize();
    settle(1.5);
    check("unMaximize: !maximizeActive()", !win.maximizeActive());
    check("unMaximize: back to 400x300", win.w() == 400 && win.h() == 300,
        format("%sx%s", win.w(), win.h()));

    // -- fullscreen --------------------------------------------------
    win.fullscreen();
    settle(2.5);
    check("fullscreen: fullscreenActive()", win.fullscreenActive());
    check("fullscreen: the NSWindow is in full-screen mode",
        (nsw.styleMask() & NSWindowStyleMaskFullScreen) != 0);
    // No size check: AppKit sizes a fullscreen window, below the camera
    // housing on a MacBook with a notch.
    win.fullscreenOff();
    settle(2.5);
    check("fullscreenOff: !fullscreenActive()", !win.fullscreenActive());
    check("fullscreenOff: back to 400x300", win.w() == 400 && win.h() == 300,
        format("%sx%s", win.w(), win.h()));

    // -- iconize -----------------------------------------------------
    win.iconize();
    settle(1.5);
    check("iconize: the NSWindow is miniaturized", nsw.isMiniaturized());
    win.show();
    settle(1.5);
    check("show: the NSWindow is deminiaturized", !nsw.isMiniaturized());

    // -- border() on a shown window -----------------------------------
    {
        import std.string : fromStringz;

        auto iconPixels = new ubyte[16 * 16 * 4];
        iconPixels[] = 255;
        win.icon(new RGBImage(iconPixels, 16, 16, 4));
        settle(0.3);
        win.border(false);
        settle(0.5);
        check("border(false): the title bar goes", !(nsw.styleMask() & NSWindowStyleMaskTitled));
        win.border(true);
        settle(0.5);
        check("border(true): the title bar is back", (nsw.styleMask() & NSWindowStyleMaskTitled) != 0);
        string title = fromStringz(nsw.title().UTF8String()).idup;
        check("border(true): with the window's title", title == "features check", title);
        auto button = nsw.standardWindowButton(NSWindowDocumentIconButton);
        check("border(true): with the window's icon", button !is null && button.image() !is null);
        win.fullscreen();
        settle(2.5);
        win.border(false);
        check("border(false) while fullscreen is refused", win.border());
        win.fullscreenOff();
        settle(2.5);
        check("after fullscreen: still titled", (nsw.styleMask() & NSWindowStyleMaskTitled) != 0
            && win.w() == 400 && win.h() == 300, format("%sx%s", win.w(), win.h()));
    }

    // -- clipboard ---------------------------------------------------
    enum copied = "fldtk clipboard check \u00e9\u00e0\u00fc";
    copy(copied, 1);
    auto pb = execute(["pbpaste"]);
    check("copy: the pasteboard holds the text", pb.output == copied, pb.output);
    enum other = "set by another program";
    auto pbcopy = pipeProcess(["pbcopy"], Redirect.stdin);
    pbcopy.stdin.write(other);
    pbcopy.stdin.close();
    wait(pbcopy.pid);
    input.value("");
    input.takeFocus();
    paste(input, 1);
    settle(0.3);
    check("paste: the input gets another program's text", input.value() == other, input.value());
    check("clipboardContains(plain text)", clipboardContains(clipboardPlainText));

    // -- awake() from another thread ---------------------------------
    shared bool awoken;
    auto t = new Thread({
        Thread.sleep(200.msecs);
        fl.core.awake({ awoken = true; });
    });
    t.start();
    settle(1);
    t.join();
    check("awake() from another thread runs its handler", awoken);

    // -- addFd() -----------------------------------------------------
    import core.sys.posix.unistd : pipe, write, read, close;

    int[2] fds;
    pipe(fds);
    bool fdReady;
    ubyte got;
    addFd(fds[0], fdRead, (fd) { read(fd, &got, 1); fdReady = true; });
    auto writer = new Thread({
        Thread.sleep(200.msecs);
        ubyte b = 42;
        write(fds[1], &b, 1);
    });
    writer.start();
    settle(1);
    writer.join();
    removeFd(fds[0]);
    close(fds[0]);
    close(fds[1]);
    check("addFd() calls back when the pipe has data", fdReady && got == 42);

    // -- cursors -----------------------------------------------------
    win.cursor(Cursor.hand);
    // macOS has no wait, help or diagonal cursors: FLTK's pixmaps are drawn
    // (fallbackCursor()); the mouse must be over the window for them to show
    CGWarpMouseCursorPosition(CGPoint(win.x() + 200, win.y() + 150));
    settle(0.3);
    foreach (c; [Cursor.wait, Cursor.help, Cursor.nwse, Cursor.nesw])
    {
        win.cursor(c);
        settle(0.4);
        auto image = NSCursor.currentCursor().image();
        auto size = image !is null ? image.size() : typeof(image.size()).init;
        int[2] want = c == Cursor.wait ? [13, 18] : c == Cursor.help ? [16, 27] : [15, 15];
        check(format("cursor(%s): FLTK's %sx%s pixmap is the cursor", c, want[0], want[1]),
            cast(int) size.width == want[0] && cast(int) size.height == want[1],
            format("%sx%s", size.width, size.height));
    }
    win.cursor(Cursor.wait);
    auto px = new ubyte[16 * 16 * 4];
    foreach (k; 0 .. 16 * 16) px[k * 4 .. k * 4 + 4] = [255, 0, 0, 255];
    win.cursor(new RGBImage(px, 16, 16, 4), 8, 8);
    settle(0.3);
    win.cursor(Cursor.default_);
    check("cursors: system, drawn and image cursors set without failing", true);

    // -- a subwindow in a capture ------------------------------------
    win.redraw();
    settle(0.5);
    auto img = captureWindow(win, 0, 0, win.w(), win.h());
    bool redSeen;
    if (img !is null && img.d() >= 3)
    {
        int s = img.dataW() / win.w(); // pixels per unit
        int ld = img.ld() ? img.ld() : img.dataW() * img.d();
        auto p = img.array[(230 * s) * ld + (60 * s) * img.d() .. $];
        redSeen = p[0] > 200 && p[1] < 60 && p[2] < 60;
    }
    check("captureWindow() shows the subwindow's red box", redSeen);
    check("the subwindow is shown", sub.shown());

    win.hide();
    writeln(failures ? format("%s check(s) failed", failures) : "all checks passed");
}

