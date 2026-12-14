// macOS backend check: input. Posts synthesized mouse and key NSEvents to
// the application, which go through AppKit to FLView's handlers and the
// text input system, then prints what the widgets received. FLTK reads the
// pointer position from the cursor, not from the event, so the real cursor
// is moved to each click (CGWarpMouseCursorPosition): don't move the mouse
// while it runs.
//
// Build and run from the fldtk folder, after `dub build` (see
// docs/MACOS_PORT.md's "Checks"):
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/input.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_input && build/check_input
import core.attribute : selector;
import fl;
import fl.cocoa : NSPoint, NSObject, NSString, NSApplication, NSUInteger, NSInteger, NSTimeInterval,
    BOOL, NSEventType, NSEventModifierFlagCommand, CGPoint;
static import fl.cocoa;
import std.stdio;
import std.string : toStringz;

extern (Objective-C) extern class NSEvent : NSObject
{
    static NSEvent mouseEventWithType(NSEventType type, NSPoint location, NSUInteger flags, NSTimeInterval time,
        NSInteger wNum, NSObject context, NSInteger eNum, NSInteger clickCount, float pressure)
        @selector("mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:");
    static NSEvent keyEventWithType(NSEventType type, NSPoint location, NSUInteger flags, NSTimeInterval time,
        NSInteger wNum, NSObject context, NSString keys, NSString ukeys, BOOL isARepeat, ushort code)
        @selector("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:");
}

void post(NSEvent e)
{
    // [NSApp postEvent:e atStart:NO]
    (cast(fl.cocoa.NSApplication) NSApplication.sharedApplication()).postEvent(cast(fl.cocoa.NSEvent) cast(void*) e, false);
}

extern (C) int CGWarpMouseCursorPosition(CGPoint p);

/// Moves the real cursor to (x, y) of the window, in FLTK units: FLTK
/// reads the pointer position from the cursor, not from the event.
void warp(Window win, int x, int y)
{
    CGWarpMouseCursorPosition(CGPoint(win.x() + x, win.y() + y));
}

void pump() { foreach (i; 0 .. 6) fl.core.wait(0.03); }

void main()
{
    auto win = new Window(300, 200, "input check");
    int clicks;
    auto btn = new Button(20, 20, 120, 40, "Click me");
    btn.callback((w) { clicks++; });
    auto input = new Input(60, 100, 200, 30, "In:");
    win.end();
    win.show();
    pump();

    long wn = cast(long) win.osId();
    float H = win.h();
    // click the button's center: window coordinates, origin bottom left
    auto at = NSPoint(80, H - 40);
    warp(win, 80, 40);
    pump();
    post(NSEvent.mouseEventWithType(1, at, 0, 0, wn, null, 0, 1, 1)); // left mouse down
    post(NSEvent.mouseEventWithType(2, at, 0, 0, wn, null, 0, 1, 0)); // left mouse up
    pump();
    writeln("button clicks: ", clicks);

    // focus the input with a click, then type "Hé1" and a Backspace, then Cmd-A Backspace? no: just text
    at = NSPoint(150, H - 115);
    warp(win, 150, 115);
    pump();
    post(NSEvent.mouseEventWithType(1, at, 0, 0, wn, null, 0, 1, 1));
    post(NSEvent.mouseEventWithType(2, at, 0, 0, wn, null, 0, 1, 0));
    pump();
    writeln("focus is the input: ", fl.core.focus() is input);
    struct K { string ch; ushort code; }
    foreach (k; [K("H", 0x04), K("\u00e9", 0x13), K("1", 0x12), K("2", 0x13), K("\x7f", 0x33)])
    {
        auto s = NSString.stringWithUTF8String(k.ch.toStringz);
        post(NSEvent.keyEventWithType(10, at, 0, 0, wn, null, s, s, false, k.code)); // key down
        post(NSEvent.keyEventWithType(11, at, 0, 0, wn, null, s, s, false, k.code)); // key up
        pump();
    }
    writeln("input value: '", input.value(), "' (expected 'Hé1')");
    win.hide();
}
