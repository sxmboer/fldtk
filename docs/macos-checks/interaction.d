// macOS backend check: real input. Drives the program through System Events
// (osascript), as a user would, and prints PASS or FAIL for each step:
//   the title bar's full-screen and minimize buttons, typing into an input, a dead
//   key (Option+E then E), Cmd+A Cmd+C and Cmd+V, and the mouse wheel over
//   a Scroll, and, last, Cmd+Q, which closes the window. Cmd+Q is typed only
//   if this program is the active one, so that it can't quit another.
//
// Needs the Accessibility permission for the terminal running it (System
// Settings > Privacy & Security > Accessibility). It moves the mouse cursor,
// types into its own window and overwrites the clipboard: save the clipboard
// first and don't touch the mouse or keyboard while it runs (see
// docs/MACOS_PORT.md's "Checks").
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/interaction.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_interaction && build/check_interaction
import std.format : format;
import std.process : execute, pipeProcess, tryWait, Redirect, thisProcessID;
import std.stdio;

import fl;
import fl.cocoa : NSApplication, NSWindow, CGPoint;

extern (C) nothrow @nogc
{
    int CGWarpMouseCursorPosition(CGPoint p);
    void* CGEventCreateScrollWheelEvent(void* source, uint units, uint wheelCount, int wheel1, ...);
    void CGEventPost(uint tap, void* event);
    void CFRelease(const(void)* cf);
}

int failures;

void check(string what, bool ok, string detail = null)
{
    writeln(ok ? "PASS " : "FAIL ", what, detail.length ? " (" ~ detail ~ ")" : "");
    stdout.flush();
    if (!ok) failures++;
}

/// Runs an AppleScript against this process through System Events,
/// running the event loop meanwhile: System Events reads the window's
/// buttons by asking this program (the Accessibility API), which only
/// answers while its main thread runs. Returns the error, or null.
string systemEvents(string script)
{
    auto p = pipeProcess(["osascript", "-e", format(
        `tell application "System Events" to tell (first process whose unix id is %s)`
        ~ "\n%s\nend tell", thisProcessID, script)], Redirect.stdout | Redirect.stderrToStdout);
    for (;;)
    {
        auto r = tryWait(p.pid);
        if (r.terminated)
        {
            string output;
            foreach (line; p.stdout.byLine) output ~= line.idup;
            return r.status == 0 ? null : output;
        }
        fl.core.wait(0.05);
    }
}

/// Runs the event loop for `seconds`.
void settle(double seconds)
{
    import std.datetime.stopwatch : StopWatch, AutoStart;

    auto sw = StopWatch(AutoStart.yes);
    while (sw.peek.total!"msecs" < seconds * 1000)
        fl.core.wait(0.05);
}

void main()
{
    auto win = new Window(200, 150, 420, 320, "interaction check");
    win.resizable(win);
    auto input = new Input(70, 20, 330, 30, "Text:");
    auto scroll = new Scroll(20, 70, 380, 230);
    foreach (i; 0 .. 30)
        new Box(20, 70 + i * 40, 340, 35, format("line %s", i)).box(Boxtype.downBox);
    scroll.end();
    win.end();
    win.show();
    settle(1);
    auto nsw = NSApplication.sharedApplication().windowWithWindowNumber(cast(long) win.osId());

    // -- the full-screen button ----------------------------------------
    // A resizable window's green button enters full screen (a fixed-size
    // window's zooms instead: AXZoomButton). The title bar hides in a
    // full-screen space, so the check leaves it with fullscreenOff().
    import fl.cocoa : NSWindowStyleMaskFullScreen;

    string err = systemEvents(`click (first button of window 1 whose subrole is "AXFullScreenButton")`);
    settle(2.5);
    check("full-screen button: the window is fullscreen", err is null && win.fullscreenActive()
        && (nsw.styleMask() & NSWindowStyleMaskFullScreen) != 0, err);
    win.fullscreenOff();
    settle(2.5);
    check("fullscreenOff(): back to 420x320", !win.fullscreenActive() && win.w() == 420 && win.h() == 320,
        format("%sx%s", win.w(), win.h()));

    // -- the minimize button --------------------------------------------
    err = systemEvents(`click (first button of window 1 whose subrole is "AXMinimizeButton")`);
    settle(1.5);
    check("minimize button: the window is miniaturized", err is null && nsw.isMiniaturized(), err);
    win.show();
    settle(1.5);
    check("show(): the window is back", !nsw.isMiniaturized());

    // -- typing ---------------------------------------------------------
    systemEvents("set frontmost to true");
    settle(0.5);
    input.takeFocus();
    input.value("");
    systemEvents(`keystroke "hello"`);
    settle(0.8);
    check("typing: the input gets the text", input.value() == "hello", input.value());

    // -- a dead key -----------------------------------------------------
    systemEvents(`keystroke "e" using option down` ~ "\n" ~ `keystroke "e"`);
    settle(0.8);
    check("dead key: Option+E then E types an accented e", input.value() == "hello\u00e9", input.value());

    // -- Cmd+A, Cmd+C, Cmd+V --------------------------------------------
    string typed = input.value();
    systemEvents(`keystroke "a" using command down` ~ "\n" ~ `keystroke "c" using command down`);
    settle(0.8);
    auto pb = execute(["pbpaste"]).output;
    check("Cmd+A Cmd+C: the pasteboard holds the input's text", pb == typed, pb);
    input.value("");
    systemEvents(`keystroke "v" using command down`);
    settle(0.8);
    check("Cmd+V: the input gets the pasteboard's text", input.value() == typed, input.value());

    // -- the mouse wheel ------------------------------------------------
    scroll.scrollTo(0, 200);
    settle(0.3);
    int before = scroll.yposition();
    CGWarpMouseCursorPosition(CGPoint(win.x() + 200, win.y() + 180));
    settle(0.3);
    foreach (k; 0 .. 3)
    {
        auto e = CGEventCreateScrollWheelEvent(null, 1 /* lines */, 1, -3);
        CGEventPost(0 /* HID event tap */, e);
        CFRelease(e);
        settle(0.2);
    }
    settle(0.5);
    check("mouse wheel: the Scroll scrolls", scroll.yposition() != before,
        format("yposition %s -> %s", before, scroll.yposition()));

    // -- Cmd+Q, last: it closes every window ------------------------------
    systemEvents("set frontmost to true");
    settle(0.5);
    if (!NSApplication.sharedApplication().isActive())
        check("Cmd+Q closes the window", false, "this program isn't the active one: Cmd+Q not typed");
    else
    {
        systemEvents(`keystroke "q" using command down`);
        settle(1);
        check("Cmd+Q closes the window", !win.shown());
    }
    if (win.shown()) win.hide();
    writeln(failures ? format("%s check(s) failed", failures) : "all checks passed");
}
