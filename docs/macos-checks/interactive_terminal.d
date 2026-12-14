// Check of fl.interactive_terminal (an fldtk addition): programs run on a
// pseudo-terminal in an InteractiveTerminal. Prints PASS or FAIL for each
// step:
//   output (with ANSI colors) shown, the program's end and exit status,
//   onExit; a program found through PATH; env replacing the environment;
//   discardStderr; input echoed by the pseudo-terminal and read by the
//   program, Ctrl+D ending cat; Ctrl+C interrupting a program;
//   stopInteractive(); the pseudo-terminal's size (stty size) and its
//   change when the widget is resized; typing (key events posted to the
//   window) reaching a shell.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/interactive_terminal.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz \
//       -of=build/check_interactive_terminal && build/check_interactive_terminal
import std.algorithm.searching : canFind, count;
import std.format : format;
import std.stdio;
import std.string : toStringz, strip;

import fl;
import fl.cocoa;

int failures;

void check(string what, bool ok, string detail = null)
{
    writeln(ok ? "PASS " : "FAIL ", what, detail.length ? " (" ~ detail ~ ")" : "");
    stdout.flush();
    if (!ok) failures++;
}

/// Runs the event loop until `done()` or `seconds` pass.
void runUntil(bool delegate() done, double seconds = 5)
{
    import std.datetime.stopwatch : StopWatch, AutoStart;

    auto sw = StopWatch(AutoStart.yes);
    while (!done() && sw.peek.total!"msecs" < seconds * 1000)
        fl.core.wait(0.05);
}

/// Empties the terminal: its screen and its scrollback history (clear()
/// moves the screen into the history, as in FLTK).
void clearAll(InteractiveTerminal term)
{
    term.clear();
    term.clearHistory();
}

/// Starts `exe args` in a cleared terminal and waits for it to end;
/// returns the terminal's text.
string runToEnd(InteractiveTerminal term, string exe, string[] args, string[string] env = null,
    bool discardStderr = false)
{
    clearAll(term);
    term.startInteractive(exe, args, env, discardStderr);
    runUntil(() => !term.running());
    fl.core.wait(0.1);
    return term.text();
}

void main()
{
    auto win = new Window(100, 100, 640, 400, "interactive terminal check");
    auto term = new InteractiveTerminal(0, 0, 640, 400);
    win.end();
    win.resizable(term);
    win.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    fl.core.wait(0.5);

    // -- output, end, exit status, onExit ---------------------------------
    int exits = -100;
    term.onExit = (int status) { exits = status; };
    string t = runToEnd(term, "/bin/sh", ["-c", `printf 'hello\n'; printf '\033[31mred\033[0m\n'`]);
    check("a program's output is shown", t.canFind("hello"), t.strip);
    check("ANSI sequences are interpreted, not shown", t.canFind("red") && !t.canFind("[31m"), t.strip);
    check("its end is seen: not running, exit status 0, onExit called", !term.running()
        && term.exitStatus() == 0 && exits == 0, format("status %s, onExit %s", term.exitStatus(), exits));
    t = runToEnd(term, "/bin/sh", ["-c", "exit 3"]);
    check("the exit status is the program's (3)", term.exitStatus() == 3, format("%s", term.exitStatus()));

    // -- PATH, env, stderr ------------------------------------------------
    t = runToEnd(term, "sh", ["-c", "echo found"]);
    check("a program without a path is found through PATH", t.canFind("found"), t.strip);
    t = runToEnd(term, "sh", ["-c", `echo "FOO=$FOO HOME=[$HOME]"`], ["FOO": "bar", "PATH": "/bin:/usr/bin"]);
    check("env is the whole environment (FOO set, HOME not)", t.canFind("FOO=bar HOME=[]"), t.strip);
    t = runToEnd(term, "/bin/sh", ["-c", "echo out; echo err >&2"], null, true);
    check("discardStderr: standard error is not shown", t.canFind("out") && !t.canFind("err"), t.strip);
    t = runToEnd(term, "/bin/sh", ["-c", "echo out; echo err >&2"]);
    check("by default standard error is shown too", t.canFind("out") && t.canFind("err"), t.strip);

    // -- input through the pseudo-terminal ----------------------------------
    clearAll(term);
    term.startInteractive("/bin/cat");
    fl.core.wait(0.3);
    term.sendInput("abc\r");
    runUntil(() => term.text().count("abc") >= 2, 2);
    t = term.text();
    check("sendInput(): echoed by the pseudo-terminal, then written back by cat", t.count("abc") >= 2, t.strip);
    term.sendInput("\x04"); // Ctrl+D: end of file
    runUntil(() => !term.running(), 3);
    check("Ctrl+D ends cat (exit status 0)", !term.running() && term.exitStatus() == 0,
        format("running %s, status %s", term.running(), term.exitStatus()));

    clearAll(term);
    term.startInteractive("/bin/sleep", ["30"]);
    fl.core.wait(0.3);
    term.sendInput("\x03"); // Ctrl+C
    runUntil(() => !term.running(), 3);
    check("Ctrl+C interrupts a program (SIGINT: status 130)", !term.running() && term.exitStatus() == 130,
        format("running %s, status %s", term.running(), term.exitStatus()));

    term.startInteractive("/bin/sleep", ["30"]);
    fl.core.wait(0.3);
    term.stopInteractive();
    check("stopInteractive() ends a program (SIGTERM: status 143)", !term.running() && term.exitStatus() == 143,
        format("running %s, status %s", term.running(), term.exitStatus()));

    // -- the pseudo-terminal's size ------------------------------------------------
    t = runToEnd(term, "/bin/stty", ["size"]);
    string want = format("%s %s", term.displayRows(), term.displayColumns());
    check("stty size is the display's rows and columns", t.canFind(want), format("'%s', want '%s'", t.strip, want));
    clearAll(term);
    term.startInteractive("/bin/sh", ["-c", "read x; stty size"]);
    fl.core.wait(0.3);
    win.size(800, 500);
    fl.core.wait(0.5);
    want = format("%s %s", term.displayRows(), term.displayColumns());
    term.sendInput("\r");
    runUntil(() => !term.running());
    t = term.text();
    check("resizing the widget resizes the pseudo-terminal", t.canFind(want), format("'%s', want '%s'", t.strip, want));

    // -- typing: key events posted to the window reach a shell ----------------------
    clearAll(term);
    term.startInteractive("/bin/sh");
    fl.core.wait(0.5);
    term.takeFocus();
    auto app = NSApplication.sharedApplication();
    foreach (ch; "echo typed$((6*7))\r")
    {
        auto s = NSString.stringWithUTF8String([ch, '\0'].ptr);
        foreach (type; [NSEventTypeKeyDown, NSEventTypeKeyUp])
            app.postEvent(NSEvent.keyEventWithType(type, NSPoint(0, 0), 0, 0, cast(NSInteger) win.osId(), null,
                s, s, false, ch == '\r' ? 36 : 0), false);
    }
    runUntil(() => term.text().canFind("typed42"), 3);
    check("typing in the window reaches the shell", term.text().canFind("typed42"), term.text().strip);
    term.stopInteractive();

    win.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
