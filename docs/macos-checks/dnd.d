// macOS backend check: drag and drop. Prints PASS or FAIL for each step.
//
// The drop target part calls the window view's dragging methods
// (draggingEntered:, draggingUpdated:, performDragOperation:,
// draggingExited:) as AppKit does, with a stand-in NSDraggingInfo whose
// pasteboard holds a text or two file URLs: the widget under the mouse
// gets Event.dndEnter, dndDrag, dndRelease and Event.paste, or refuses
// the drag.
//
// The drag source part drags selected text from one Input to another with
// real mouse events (CGEventPost): fl.core.dnd() starts an AppKit drag
// session, the other Input gets the text, and the source Input gets the
// mouse button's release, after dnd() returned. AppKit runs the drag
// within the event wait that follows, which returns once the drag ends:
// the mouse events come from another thread.
//
// Needs the Accessibility permission for the terminal running it (System
// Settings > Privacy & Security > Accessibility), to post mouse events. It
// moves the mouse cursor: don't touch the mouse while it runs.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/dnd.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_dnd && build/check_dnd
import core.attribute : selector;
import core.thread : Thread;
import core.time : msecs;
import std.format : format;
import std.stdio;
import std.string : toStringz;

import fl;
import fl.cocoa;

extern (C) nothrow @nogc
{
    int CGWarpMouseCursorPosition(CGPoint p);
    void* CGEventCreateMouseEvent(void* source, uint type, CGPoint p, uint button);
    void CGEventPost(uint tap, void* event);
    void CFRelease(const(void)* cf);

    struct objc_image_info { uint version_; uint flags; }
    Class objc_readClassPair(Class cls, const(objc_image_info)* info);
    void* objc_getClass(const(char)* name);
    void* dlsym(void* handle, const(char)* symbol);
}

enum : uint { leftMouseDown = 1, leftMouseUp = 2, leftMouseDragged = 6 }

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
        fl.core.wait(0.02);
}

/// A stand-in for the NSDraggingInfo AppKit gives a drag destination.
extern (Objective-C) class FakeDraggingInfo : NSObject, NSDraggingInfo
{
    NSPasteboard pasteboard;

    override static FakeDraggingInfo alloc() @selector("alloc");
    override FakeDraggingInfo init() @selector("init");

    NSPasteboard draggingPasteboard() @selector("draggingPasteboard") { return pasteboard; }
    NSPoint draggingLocation() @selector("draggingLocation") { return NSPoint(0, 0); }
}

/// The dragging methods of fldtk's FLView, called on the window's view.
extern (Objective-C) extern class DropTargetView : NSView
{
    NSDragOperation draggingEntered(NSDraggingInfo info) @selector("draggingEntered:");
    NSDragOperation draggingUpdated(NSDraggingInfo info) @selector("draggingUpdated:");
    BOOL performDragOperation(NSDraggingInfo info) @selector("performDragOperation:");
    void draggingExited(NSDraggingInfo info) @selector("draggingExited:");
}

/// Registers FakeDraggingInfo with the Objective-C runtime, which LDC 1.43
/// doesn't do (see docs/MACOS_PORT.md, "The LDC class registration workaround").
void registerFakeDraggingInfo()
{
    __gshared objc_image_info info;
    if (objc_getClass("FakeDraggingInfo") !is null) return;
    auto cls = dlsym(cast(void*) -2 /* RTLD_DEFAULT */, "OBJC_CLASS_$_FakeDraggingInfo");
    if (cls !is null) objc_readClassPair(cast(Class) cls, &info);
}

/// A box that records the drag-and-drop events it gets, and what was dropped.
class DropBox : Box
{
    bool accept;
    Event[] events;
    string dropped;

    this(int x, int y, int w, int h, string label, bool accept)
    {
        super(Boxtype.downBox, x, y, w, h, label);
        this.accept = accept;
    }

    override int handle(Event e)
    {
        switch (e)
        {
            case Event.dndEnter, Event.dndDrag, Event.dndLeave, Event.dndRelease:
                events ~= e;
                return accept ? 1 : 0;
            case Event.paste:
                events ~= e;
                dropped = eventText();
                return 1;
            default:
                return super.handle(e);
        }
    }
}

/// An Input that records the events it gets (not the moves).
class LoggingInput : Input
{
    Event[] events;
    /// Set if the release came while a drag event was being handled, that
    /// is, inside the dnd() that drag event called.
    bool releasedInsideDrag;
    private bool inDrag_;

    this(int x, int y, int w, int h, string label) { super(x, y, w, h, label); }

    override int handle(Event e)
    {
        if (e != Event.move && e != Event.enter && e != Event.leave
            && (events.length == 0 || events[$ - 1] != e || e != Event.drag))
            events ~= e;
        if (e == Event.release && inDrag_) releasedInsideDrag = true;
        if (e != Event.drag) return super.handle(e);
        inDrag_ = true;
        scope (exit) inDrag_ = false;
        return super.handle(e);
    }
}

NSString ns(string s) { return NSString.stringWithUTF8String(s.toStringz); }

/// A private pasteboard holding `items`: (type, string) pairs, one
/// pasteboard item each.
NSPasteboard pasteboardWith(string[2][] items)
{
    NSPasteboard pb = NSPasteboard.pasteboardWithUniqueName();
    pb.clearContents();
    // a fixed-size array: appending to a D array of Objective-C objects
    // needs class TypeInfo, which they don't have
    NSObject[4] objects;
    assert(items.length <= objects.length);
    foreach (i, item; items)
    {
        auto pbItem = NSPasteboardItem.alloc().init();
        pbItem.setString(ns(item[1]), ns(item[0]));
        objects[i] = pbItem;
    }
    pb.writeObjects(NSArray.arrayWithObjects(cast(const(NSObject)*) objects.ptr, items.length));
    return pb;
}

/// Drops `pb` on the window's view with the mouse at the center of `target`,
/// as AppKit does: entered, updated, then the drop. Returns
/// [entered, updated, performed] (operations, and 1 or 0 for the drop).
NSUInteger[3] dropOn(Window win, Widget target, NSPasteboard pb)
{
    CGWarpMouseCursorPosition(CGPoint(win.x() + target.x() + target.w() / 2,
        win.y() + target.y() + target.h() / 2));
    settle(0.2);
    auto info = FakeDraggingInfo.alloc().init();
    info.pasteboard = pb;
    auto view = cast(DropTargetView) cast(void*) NSApplication.sharedApplication()
        .windowWithWindowNumber(cast(NSInteger) win.osId()).contentView();
    NSUInteger[3] r;
    r[0] = view.draggingEntered(info);
    r[1] = view.draggingUpdated(info);
    r[2] = view.performDragOperation(info) ? 1 : 0;
    settle(0.2);
    return r;
}

void postMouse(uint type, int x, int y)
{
    auto e = CGEventCreateMouseEvent(null, type, CGPoint(x, y), 0 /* left button */);
    CGEventPost(0 /* HID event tap */, e);
    CFRelease(e);
}

void main()
{
    auto win = new Window(200, 200, 460, 300, "dnd check");
    auto accepting = new DropBox(20, 20, 200, 100, "accepts", true);
    auto source = new LoggingInput(80, 160, 300, 30, "From:");
    auto destination = new LoggingInput(80, 220, 300, 30, "To:");
    win.end();
    win.show();
    // A refused drag leaves the window as belowmouse(), and a window, as any
    // FlGroup, offers an event it doesn't know (Event.dndRelease) to its
    // children in turn: an Input would take the drop. So the refusing box
    // gets a window of its own.
    auto other = new Window(700, 200, 240, 140, "dnd check, refusing");
    auto refusing = new DropBox(20, 20, 200, 100, "refuses", false);
    other.end();
    other.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(1);
    registerFakeDraggingInfo();

    // -- the drop target ------------------------------------------------
    auto r = dropOn(win, accepting, pasteboardWith([["public.utf8-plain-text", "dropped\r\ntext é"]]));
    check("a widget that accepts: entered and updated answer Copy",
        r[0] == NSDragOperationCopy && r[1] == NSDragOperationCopy, format("%s", r));
    check("a widget that accepts: the drop is performed", r[2] == 1);
    // The first event is dndDrag if the mouse already made the box
    // belowmouse(): Widget.send() then turns dndEnter into dndDrag, as
    // Fl_Widget::send() does.
    check("the widget gets dndEnter (or dndDrag), dndDrag, dndRelease, then paste",
        accepting.events.length == 4
        && (accepting.events[0] == Event.dndEnter || accepting.events[0] == Event.dndDrag)
        && accepting.events[1 .. $] == [Event.dndDrag, Event.dndRelease, Event.paste],
        format("%s", accepting.events));
    check("a dropped text arrives with \\r\\n turned into \\n", accepting.dropped == "dropped\ntext é",
        format("%(%s%)", [accepting.dropped]));

    accepting.events = null;
    r = dropOn(win, accepting, pasteboardWith([
        ["public.file-url", "file:///tmp/fldtk%20check/a.txt"],
        ["public.file-url", "file:///tmp/b.txt"]]));
    check("dropped files arrive as their paths, one per line",
        r[2] == 1 && accepting.dropped == "/tmp/fldtk check/a.txt\n/tmp/b.txt",
        format("%(%s%)", [accepting.dropped]));

    r = dropOn(other, refusing, pasteboardWith([["public.utf8-plain-text", "refused"]]));
    check("a widget that refuses: entered and updated answer None",
        r[0] == NSDragOperationNone && r[1] == NSDragOperationNone, format("%s", r));
    check("a widget that refuses: no drop, no paste",
        r[2] == 0 && refusing.dropped is null, format("%s", refusing.events));

    accepting.events = null;
    CGWarpMouseCursorPosition(CGPoint(win.x() + 300, win.y() + 280)); // off the box
    settle(0.3);
    {
        CGWarpMouseCursorPosition(CGPoint(win.x() + 120, win.y() + 70));
        settle(0.2);
        auto info = FakeDraggingInfo.alloc().init();
        info.pasteboard = pasteboardWith([["public.utf8-plain-text", "left"]]);
        auto view = cast(DropTargetView) cast(void*) NSApplication.sharedApplication()
            .windowWithWindowNumber(cast(NSInteger) win.osId()).contentView();
        view.draggingEntered(info);
        view.draggingExited(info);
        settle(0.2);
    }
    // The box can get dndLeave twice: from belowmouse(null), then from its
    // window, which offers the event it has no case for to its children,
    // starting at the focused one, as Fl_Group::handle() does.
    import std.algorithm.searching : all;
    check("a drag that leaves the window: dndEnter (or dndDrag), then dndLeave",
        accepting.events.length >= 2
        && (accepting.events[0] == Event.dndEnter || accepting.events[0] == Event.dndDrag)
        && accepting.events[1 .. $].all!(e => e == Event.dndLeave),
        format("%s", accepting.events));

    // -- the drag source: real mouse events -------------------------------
    other.hide();
    settle(0.3);
    source.events = null;
    destination.events = null;
    source.value("dragged text");
    source.takeFocus();
    source.insertPosition(0, cast(int) "dragged text".length); // select it all
    destination.value("");
    settle(0.3);
    int sx = win.x() + source.x() + 40, sy = win.y() + source.y() + source.h() / 2;
    int dx = win.x() + destination.x() + 150, dy = win.y() + destination.y() + destination.h() / 2;
    CGWarpMouseCursorPosition(CGPoint(sx, sy));
    settle(0.2);
    shared bool posted;
    auto mouse = new Thread({
        postMouse(leftMouseDown, sx, sy);
        Thread.sleep(300.msecs);
        foreach (k; 1 .. 21) // the drag starts after a few pixels, then follows the mouse
        {
            postMouse(leftMouseDragged, sx + (dx - sx) * k / 20, sy + (dy - sy) * k / 20);
            Thread.sleep(50.msecs);
        }
        Thread.sleep(300.msecs);
        postMouse(leftMouseUp, dx, dy);
        posted = true;
    });
    mouse.start();
    while (!posted) fl.core.wait(0.05);
    mouse.join();
    settle(1);
    check("dragging the selection to another Input copies the text there",
        destination.value() == "dragged text", format("%(%s%); source got %s; destination got %s",
        [destination.value()], source.events, destination.events));
    check("the source Input got the release: no widget is pushed", pushed() is null);
    check("dnd() returns before the drag ends, as in FLTK on macOS", !source.releasedInsideDrag);

    if (other.shown()) other.hide();
    win.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
