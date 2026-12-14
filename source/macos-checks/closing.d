// macOS backend check: closing. Sends the window performClose:, which its
// title bar's close button sends, then lets run() return and the program
// end, as in the demo programs. A window released twice on closing made
// this crash (SIGSEGV) when an autorelease pool drained.
//
// Build and run from the fldtk folder (see docs/MACOS_PORT.md's "Checks"):
//   dub run :macos-checks --compiler=ldc2 --config=closing
import fl;
import std.stdio;

extern (C) void* objc_getClass(const(char)*);
extern (C) void* sel_registerName(const(char)*);
extern (C) void* objc_msgSend(void*, void*, ...);

void main()
{
    auto win = new Window(300, 200, "closing check");
    new Button(20, 20, 120, 40, "Button");
    win.end();
    win.show();
    addTimeout(0.5, {
        auto app = objc_msgSend(objc_getClass("NSApplication"), sel_registerName("sharedApplication"));
        auto key = objc_msgSend(app, sel_registerName("keyWindow"));
        objc_msgSend(key, sel_registerName("performClose:"), null);
        writeln("closed with performClose:, window shown: ", win.shown());
    });
    fl.core.run();
    writeln("run() returned");
}
