// macOS backend check: pen input (fl.pen on fl.macos_pen_driver), with
// synthesized tablet events. Each event is made the way AppKit makes a
// tablet's: a mouse event of the window (NSEvent's mouseEventWithType,
// so that it has the window), turned into a CoreGraphics event, given a
// tablet subtype, pressure, tilt and buttons, turned back into an NSEvent
// and posted to the program. A proximity event is the same, with the
// type NSEventTypeTabletProximity. Prints PASS or FAIL for each:
//   the driver's traits; a new pen coming near (penDetected to every
//   subscriber, its pen ID); penEnter on the widget under it; hovering
//   with pressure and tilt; touch, draw and lift, the widget keeping the
//   pen while it draws out of it; the pen's traits found from its events;
//   barrel buttons; going from one subscriber to another (penLeave,
//   penEnter); a subscriber refusing the pen, then a plain button, getting
//   it as a mouse; a subscriber in a subwindow, in its own coordinates;
//   the pen going out of range and coming back (penOutOfRange,
//   penInRange); the eraser end; another pen (penDetected again).
//
// Posts events to its own window only: the real mouse and keyboard
// aren't used, and no permission is needed.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/pen.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_pen && build/check_pen
import core.attribute : selector;
import std.algorithm.searching : canFind, countUntil;
import std.format : format;
import std.math : abs;
import std.stdio;

import fl;
import fl.cocoa;
import fl.quartz;

extern (C) nothrow @nogc
{
    alias CGEventRef = void*;
    CGEventRef CGEventCreateCopy(CGEventRef e);
    void CGEventSetType(CGEventRef e, uint type);
    void CGEventSetIntegerValueField(CGEventRef e, uint field, long value);
    void CGEventSetDoubleValueField(CGEventRef e, uint field, double value);
    CGEventRef CGEventCreate(void* source);
    CGPoint CGEventGetLocation(CGEventRef e);
    int CGWarpMouseCursorPosition(CGPoint p);
}

// CGEventField values (CGEventTypes.h)
enum : uint
{
    kCGMouseEventPressure = 2,
    kCGMouseEventButtonNumber = 3,
    kCGMouseEventSubtype = 7,
    kCGTabletEventPointButtons = 18,
    kCGTabletEventTiltX = 20,
    kCGTabletEventTiltY = 21,
    kCGTabletEventTangentialPressure = 23,
    kCGTabletProximityEventVendorID = 28,
    kCGTabletProximityEventPointerType = 37,
    kCGTabletProximityEventEnterProximity = 38,
}
enum kCGEventMouseSubtypeTabletPoint = 1;

/// NSEvent's `CGEvent` property, which fl.cocoa doesn't declare.
extern (Objective-C) extern class NSEventWithCG : NSObject
{
    void* CGEvent() @selector("CGEvent");
}

int failures;

void check(string what, bool ok, string detail = null)
{
    writeln(ok ? "PASS " : "FAIL ", what, detail.length ? " (" ~ detail ~ ")" : "");
    stdout.flush();
    if (!ok) failures++;
}

/// Runs the event loop for `seconds`.
void settle(double seconds = 0.15)
{
    import std.datetime.stopwatch : StopWatch, AutoStart;

    auto sw = StopWatch(AutoStart.yes);
    while (sw.peek.total!"msecs" < seconds * 1000)
        fl.core.wait(0.02);
}

/// A pen event a widget received, with the pen's data then.
struct Got
{
    Event event;
    double x, y, xRoot, yRoot, pressure, tiltX, tiltY, barrel;
    Pen.State state, trigger;
    int penId;
}

/// A box that records the pen events it gets; it claims the pen when
/// `claims`.
class Recorder : Box
{
    Got[] got;
    bool claims = true;
    int mousePushes;

    this(int x, int y, int w, int h, string l)
    {
        super(x, y, w, h, l);
        box(Boxtype.flatBox);
        color(white);
    }

    override int handle(Event e)
    {
        if (e >= Event.penDetected && e <= Event.penButtonRelease)
        {
            got ~= Got(e, Pen.eventX(), Pen.eventY(), Pen.eventXRoot(), Pen.eventYRoot(), Pen.eventPressure(),
                Pen.eventTiltX(), Pen.eventTiltY(), Pen.eventBarrelPressure(), Pen.eventState(), Pen.eventTrigger(),
                Pen.eventPenId());
            if (e == Event.penEnter) return claims ? 1 : 0;
            return 1;
        }
        if (e == Event.push)
        {
            mousePushes++;
            return 1;
        }
        if (e == Event.release || e == Event.drag) return 1;
        return super.handle(e);
    }

    Event[] events() { Event[] r; foreach (g; got) r ~= g.event; return r; }
    Got* last(Event e)
    {
        foreach_reverse (ref g; got) if (g.event == e) return &g;
        return null;
    }
    void clear() { got = null; }
}

/// The pen as the tablet would report it.
struct PenData
{
    double pressure = 0, tiltX = 0, tiltY = 0, barrel = 0;
    uint buttons; // the tablet's button bits: 1 the tip, 2 the lower barrel button, ...
}

/// Posts a tablet event of type `type` (an NSEventType) at `(x, y)` of
/// `win`, which must be shown.
void post(Window win, uint type, double x, double y, PenData d = PenData.init, int vendor = 0, uint pointerType = 0,
    bool entering = false)
{
    bool proximity = type == NSEventTypeTabletProximity;
    // a mouse event of the window, for AppKit to fill in the window
    auto base = NSEvent.mouseEventWithType(proximity ? NSEventTypeMouseMoved : type, NSPoint(x, win.h() - y), 0, 0,
        cast(NSInteger) win.osId(), null, 0, 1, cast(float) d.pressure);
    auto ce = CGEventCreateCopy((cast(NSEventWithCG) cast(void*) base).CGEvent());
    if (proximity)
    {
        CGEventSetType(ce, NSEventTypeTabletProximity);
        CGEventSetIntegerValueField(ce, kCGTabletProximityEventVendorID, vendor);
        CGEventSetIntegerValueField(ce, kCGTabletProximityEventPointerType, pointerType);
        CGEventSetIntegerValueField(ce, kCGTabletProximityEventEnterProximity, entering);
    }
    else
    {
        CGEventSetIntegerValueField(ce, kCGMouseEventSubtype, kCGEventMouseSubtypeTabletPoint);
        if (type == NSEventTypeRightMouseDown || type == NSEventTypeRightMouseUp)
            CGEventSetIntegerValueField(ce, kCGMouseEventButtonNumber, 1);
        CGEventSetDoubleValueField(ce, kCGMouseEventPressure, d.pressure);
        CGEventSetIntegerValueField(ce, kCGTabletEventPointButtons, d.buttons);
        CGEventSetDoubleValueField(ce, kCGTabletEventTiltX, d.tiltX);
        CGEventSetDoubleValueField(ce, kCGTabletEventTiltY, d.tiltY);
        CGEventSetDoubleValueField(ce, kCGTabletEventTangentialPressure, d.barrel);
    }
    NSApplication.sharedApplication().postEvent(NSEvent.eventWithCGEvent(ce), false);
    CFRelease(ce);
    settle();
}

/// Puts the real mouse cursor at `(x, y)` of `win`: fldtk's mouse handling
/// reads the pointer's position from the cursor, as FLTK's does, so a pen
/// event turned into a mouse event is at the cursor's position.
void cursorAt(Window win, double x, double y)
{
    CGWarpMouseCursorPosition(CGPoint(win.xRoot() + x, win.yRoot() + y));
    settle(0.5); // the window's mouse entered and exited events come late
}

enum int wacom = 0x056a; // a vendor ID, which the driver takes as the pen's ID

void comeNear(Window win, double x, double y, int vendor = wacom, uint pointerType = NSPointingDeviceTypePen)
{
    post(win, NSEventTypeTabletProximity, x, y, PenData.init, vendor, pointerType, true);
}

void goAway(Window win, double x, double y, int vendor = wacom, uint pointerType = NSPointingDeviceTypePen)
{
    post(win, NSEventTypeTabletProximity, x, y, PenData.init, vendor, pointerType, false);
}

void main()
{
    auto win = new Window(300, 200, 420, 320, "pen check");
    auto a = new Recorder(10, 10, 150, 120, "A");
    auto b = new Recorder(200, 10, 150, 120, "B");
    auto refuser = new Recorder(10, 160, 120, 60, "refuses");
    refuser.claims = false;
    auto plain = new Button(200, 160, 120, 60, "plain");
    int plainClicks;
    plain.callback((w) { plainClicks++; });
    auto sub = new Window(10, 240, 200, 70);
    auto inSub = new Recorder(20, 10, 150, 50, "in subwindow");
    sub.end();
    win.end();
    win.show();
    settle(0.8);
    // the real cursor out of the window, so that it doesn't move the mouse
    // over widgets; put back at the end
    auto here = CGEventCreate(null);
    CGPoint cursorWas = CGEventGetLocation(here);
    CFRelease(here);
    scope (exit) CGWarpMouseCursorPosition(cursorWas);
    cursorAt(win, win.w() + 40, win.h() / 2);

    check("the driver is available, with pressure, tilt and the eraser",
        Pen.driverTraits(Pen.Trait.driverAvailable) && Pen.driverTraits(Pen.Trait.pressure)
        && Pen.driverTraits(Pen.Trait.tiltX) && Pen.driverTraits(Pen.Trait.eraser),
        format("%s", Pen.driverTraits()));

    Pen.subscribe(a);
    Pen.subscribe(b);
    Pen.subscribe(refuser);
    Pen.subscribe(inSub);

    // -- a new pen comes near over A --------------------------------------------
    comeNear(win, 50, 50);
    check("a new pen coming near: penDetected to every subscriber",
        a.events.canFind(Event.penDetected) && b.events.canFind(Event.penDetected)
        && inSub.events.canFind(Event.penDetected), format("A %s, B %s", a.events, b.events));
    check("penDetected's pen ID is the tablet's vendor ID", a.got.length && a.got[0].penId == wacom,
        format("%s", a.got.length ? a.got[0].penId : -1));
    check("the widget under the pen gets penEnter", a.events.canFind(Event.penEnter) && !b.events.canFind(Event.penEnter),
        format("%s", a.events));

    // -- hovering -----------------------------------------------------------------
    a.clear();
    post(win, NSEventTypeMouseMoved, 60, 55, PenData(0.0, 0.25, -0.5));
    auto h = a.last(Event.penHover);
    check("hovering: penHover, at the pen's position", h !is null && abs(h.x - 60) < 0.6 && abs(h.y - 55) < 0.6,
        h ? format("%s,%s", h.x, h.y) : "none");
    check("penHover's tilt (FLTK's signs: x negated)", h !is null && abs(h.tiltX + 0.25) < 0.01 && abs(h.tiltY + 0.5) < 0.01,
        h ? format("%s,%s", h.tiltX, h.tiltY) : "none");
    check("hovering: the tip hovers", h !is null && h.state == Pen.State.tipHovers, h ? format("%s", h.state) : "none");
    check("the root position is the window's plus the pen's",
        h !is null && abs(h.xRoot - (win.xRoot() + 60)) < 0.6 && abs(h.yRoot - (win.yRoot() + 55)) < 0.6,
        h ? format("%s,%s, window at %s,%s", h.xRoot, h.yRoot, win.xRoot(), win.yRoot()) : "none");

    // -- touch, draw out of the widget, lift -----------------------------------------
    a.clear();
    b.clear();
    post(win, NSEventTypeLeftMouseDown, 60, 55, PenData(0.4, 0.1, 0.1, 0, 1));
    auto t = a.last(Event.penTouch);
    check("touching: penTouch, with the pressure, triggered by the tip",
        t !is null && abs(t.pressure - 0.4) < 0.01 && t.state == Pen.State.tipDown && t.trigger == Pen.State.tipDown,
        t ? format("pressure %s state %s trigger %s", t.pressure, t.state, t.trigger) : format("%s", a.events));
    check("the touched widget is pushed", fl.core.pushed() is a);
    post(win, NSEventTypeLeftMouseDragged, 120, 60, PenData(0.7, 0.1, 0.1, 0, 1));
    post(win, NSEventTypeLeftMouseDragged, 250, 60, PenData(0.9, 0.1, 0.1, 0, 1)); // over B
    auto d = a.last(Event.penDraw);
    check("drawing: penDraw, with the pressure, even out of the widget",
        d !is null && abs(d.pressure - 0.9) < 0.01 && abs(d.x - 250) < 0.6, d ? format("pressure %s x %s", d.pressure, d.x) : "none");
    check("drawing over another subscriber doesn't give it the pen", b.got.length == 0, format("%s", b.events));
    post(win, NSEventTypeLeftMouseUp, 250, 60, PenData(0, 0.1, 0.1, 0, 0));
    auto l = a.last(Event.penLift);
    check("lifting: penLift, the tip hovering", l !is null && l.state == Pen.State.tipHovers, l ? format("%s", l.state) : "none");
    check("lifting: the widget is no longer pushed", fl.core.pushed() is null);
    check("the pen's traits: its ID, pressure and tilt, found from its events",
        Pen.penTraits(Pen.Trait.penId) && Pen.penTraits(Pen.Trait.pressure) && Pen.penTraits(Pen.Trait.tiltX)
        && Pen.penTraits(Pen.Trait.tiltY), format("%s", Pen.penTraits()));

    // -- from A to B --------------------------------------------------------------------
    a.clear();
    b.clear();
    post(win, NSEventTypeMouseMoved, 260, 70);
    check("moving to another subscriber: penLeave on the first, penEnter on the second",
        a.events.canFind(Event.penLeave) && b.events.canFind(Event.penEnter), format("A %s, B %s", a.events, b.events));

    // -- barrel buttons ---------------------------------------------------------------------
    b.clear();
    post(win, NSEventTypeRightMouseDown, 260, 70, PenData(0, 0, 0, 0, 2));
    auto bp = b.last(Event.penButtonPush);
    check("the lower barrel button: penButtonPush, triggered by button0",
        bp !is null && bp.trigger == Pen.State.button0 && (bp.state & Pen.State.button0), bp ? format("%s %s", bp.trigger, bp.state)
        : format("%s", b.events));
    post(win, NSEventTypeRightMouseUp, 260, 70, PenData(0, 0, 0, 0, 0));
    auto br = b.last(Event.penButtonRelease);
    check("releasing it: penButtonRelease", br !is null && br.trigger == Pen.State.button0, format("%s", b.events));
    check("no widget is pushed after the button", fl.core.pushed() is null);

    // -- a subscriber refusing the pen, and a plain widget ---------------------------------------
    // a refused pen, or one over a plain widget, is a mouse: its events go on
    // to fldtk's mouse handling, which reads the cursor's position
    bool onlyEnters(Recorder r)
    {
        foreach (e; r.events) if (e != Event.penEnter) return false;
        return r.got.length > 0;
    }
    refuser.clear();
    cursorAt(win, 60, 190);
    post(win, NSEventTypeMouseMoved, 60, 190);
    check("a subscriber refusing penEnter gets no other pen event", onlyEnters(refuser), format("%s", refuser.events));
    post(win, NSEventTypeLeftMouseDown, 60, 190, PenData(0.5, 0, 0, 0, 1));
    post(win, NSEventTypeLeftMouseUp, 60, 190, PenData(0, 0, 0, 0, 0));
    check("... and gets the pen as a mouse", refuser.mousePushes == 1 && onlyEnters(refuser),
        format("%s pushes, %s", refuser.mousePushes, refuser.events));
    cursorAt(win, 260, 190);
    post(win, NSEventTypeMouseMoved, 260, 190);
    post(win, NSEventTypeLeftMouseDown, 260, 190, PenData(0.5, 0, 0, 0, 1));
    post(win, NSEventTypeLeftMouseUp, 260, 190, PenData(0, 0, 0, 0, 0));
    check("a widget that isn't subscribed gets the pen as a mouse (a button's click)", plainClicks == 1,
        format("%s clicks", plainClicks));
    cursorAt(win, win.w() + 40, win.h() / 2);

    // -- a subscriber in a subwindow --------------------------------------------------------------
    inSub.clear();
    post(sub, NSEventTypeMouseMoved, 40, 30);
    post(sub, NSEventTypeMouseMoved, 45, 32);
    auto sh = inSub.last(Event.penHover);
    check("a subscriber in a subwindow gets the pen, in the subwindow's coordinates",
        sh !is null && abs(sh.x - 45) < 0.6 && abs(sh.y - 32) < 0.6, sh ? format("%s,%s", sh.x, sh.y) : format("%s", inSub.events));

    // -- out of range, and back ---------------------------------------------------------------------
    a.clear();
    inSub.clear();
    goAway(win, 55, 272); // proximity events go to the toplevel window
    check("going out of range: penOutOfRange to every subscriber, penLeave on the widget under it",
        a.events.canFind(Event.penOutOfRange) && inSub.events.canFind(Event.penOutOfRange)
        && inSub.events.canFind(Event.penLeave), format("A %s, in subwindow %s", a.events, inSub.events));
    a.clear();
    comeNear(win, 50, 50);
    check("coming near again: penInRange, then penEnter", a.events.canFind(Event.penInRange)
        && a.events.canFind(Event.penEnter) && !a.events.canFind(Event.penDetected), format("%s", a.events));

    // -- the eraser -----------------------------------------------------------------------------------
    goAway(win, 50, 50);
    a.clear();
    comeNear(win, 50, 50, wacom, NSPointingDeviceTypeEraser);
    post(win, NSEventTypeMouseMoved, 55, 50);
    auto eh = a.last(Event.penHover);
    check("the eraser end hovers", eh !is null && eh.state == Pen.State.eraserHovers, eh ? format("%s", eh.state) : format("%s", a.events));
    post(win, NSEventTypeLeftMouseDown, 55, 50, PenData(0.5, 0, 0, 0, 1));
    auto et = a.last(Event.penTouch);
    check("the eraser touches: penTouch triggered by the eraser",
        et !is null && et.state == Pen.State.eraserDown && et.trigger == Pen.State.eraserDown,
        et ? format("%s %s", et.state, et.trigger) : format("%s", a.events));
    post(win, NSEventTypeLeftMouseUp, 55, 50, PenData(0, 0, 0, 0, 0));
    goAway(win, 55, 50, wacom, NSPointingDeviceTypeEraser);

    // -- another pen ------------------------------------------------------------------------------------
    a.clear();
    comeNear(win, 50, 50, 0x1234);
    check("another pen: penDetected, with its ID", a.events.canFind(Event.penDetected)
        && a.got.length && a.got[0].penId == 0x1234, format("%s, ID %s", a.events, a.got.length ? a.got[0].penId : -1));
    goAway(win, 50, 50, 0x1234);

    Pen.unsubscribe(a);
    Pen.unsubscribe(b);
    Pen.unsubscribe(refuser);
    Pen.unsubscribe(inSub);
    win.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
