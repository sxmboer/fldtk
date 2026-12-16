/*
 * Pen input on macOS: port of `src/drivers/Cocoa/Fl_Cocoa_Pen_Driver.mm`
 * (FLTK 1.5.0), through AppKit's tablet events. The dispatch to widgets
 * is `fl.pen`'s, shared with the other drivers.
 *
 * A tablet's pen moves the mouse, so AppKit sends mouse events for it,
 * marked with a tablet subtype (`NSEventSubtypeTabletPoint`,
 * `NSEventSubtypeTabletProximity`) and carrying the pen's pressure, tilt
 * and buttons; it also sends tablet events of their own
 * (`NSEventTypeTabletProximity` when a pen comes near the tablet or goes
 * away, `NSEventTypeTabletPoint`). `fl.platform_macos`'s mouse handler
 * gives the mouse events with a tablet subtype to `handleTabletEvent()`
 * first, and `FLView`'s `tabletProximity:`/`tabletPoint:` give it the
 * tablet events. When a subscriber takes the event, the mouse handler
 * stops there; otherwise the event goes on as a mouse event.
 *
 * As in FLTK, AppKit doesn't tell what a pen can report: the first five
 * events after a new pen comes near are looked at, and a value other
 * than its default (pressure other than 1, a tilt, ...) adds the trait.
 * A pen is identified by the vendor ID of its proximity event, as in
 * FLTK.
 *
 * Differences from FLTK: the in-range, changed and detected events,
 * leaving the widget under the pen when it goes out of range, and the
 * widget the pen pushed are handled by `fl.pen.dispatchPenFrame()`, as on
 * the other platforms; a subwindow's events are put in its toplevel
 * window's coordinates, which `fl.pen` expects; the handler returns
 * whether a subscriber took the event (FLTK's returns true as soon as
 * a subscriber claimed the pen, even if it ignored the event).
 */
module fl.macos_pen_driver;

version (OSX):

import fl.cocoa;
import fl.pen;
import fl.window : FlWindow = Window;
import fl.core : screenScale;

/// One pen, by the vendor ID of its proximity events.
private final class MacPen : PenTool
{
}

private MacPen[int] pens_;

private NSPointingDeviceType deviceType_ = NSPointingDeviceTypePen;

// The trait list keeps track of traits for every pen ID that appears while
// handling events.
// AppKit does not tell us what traits are available per pen or tablet, so
// we use the first 5 motion events to discover event values that are not
// the default value, and enter that knowledge into the traits database.
private Pen.Trait[int] traitList_;
private int traitCountdown_ = 5;
private int currentPenId_ = -1;
private Pen.Trait currentPenTrait_ = Pen.Trait.driverAvailable;
private enum Pen.Trait driverTraits_ = Pen.Trait.driverAvailable | Pen.Trait.penId
    | Pen.Trait.eraser | Pen.Trait.pressure | Pen.Trait.barrelPressure | Pen.Trait.tiltX
    | Pen.Trait.tiltY | Pen.Trait.twist;
    // Notably missing: proximity

/// The pen whose events come now.
private MacPen tool_;

package(fl) Pen.Trait traits() { return driverTraits_; }

package(fl) Pen.Trait penTraits(int penId)
{
    if (penId == 0) return currentPenTrait_;
    if (auto t = penId in traitList_) return *t;
    return Pen.Trait.driverAvailable;
}

private MacPen penOf(int penId)
{
    if (auto p = penId in pens_) return *p;
    auto pen = new MacPen;
    pen.penId = penId;
    pen.capabilities = driverTraits_;
    pens_[penId] = pen;
    return pen;
}

/// Converts the NSEvent button number to a `Pen.State`.
private Pen.State buttonToTrigger(NSInteger button)
{
    switch (button)
    {
        case 1: return Pen.State.button0;
        case 2: return Pen.State.button1;
        case 3: return Pen.State.button2;
        case 4: return Pen.State.button3;
        default: return Pen.State.none;
    }
}

/**
 * A tablet event, or a mouse event of a tablet, for `eventWindow` (the
 * window of the event's `FLWindow`, or null): FLTK's
 * `fl_cocoa_tablet_handler()`. `capabilityMask` is useless, because it
 * is vendor defined. If a modal window is open, AppKit sends window
 * specific events only there. Returns true when a subscriber took it.
 */
package(fl) bool handleTabletEvent(NSEvent event, FlWindow eventWindow)
{
    // Quick access to the main type.
    auto type = event.type();

    // There seems nothing useful here. Ignore for now.
    if (type == NSEventTypeMouseEntered || type == NSEventTypeMouseExited)
        return false;

    // Sort out tablet-only events and mouse plus tablet events.
    bool isMouse = type != NSEventTypeTabletPoint && type != NSEventTypeTabletProximity;

    // Set the subtype if one is available. Only NSEventSubtypeTabletPoint and
    // NSEventSubtypeTabletProximity matter in this context
    short subtype = isMouse ? event.subtype() : NSEventSubtypeMouseEvent;

    // Is this a change in proximity event?
    bool isProximity = type == NSEventTypeTabletProximity || subtype == NSEventSubtypeTabletProximity;

    // Is this a pen pointer event?
    bool isPoint = type == NSEventTypeTabletPoint || subtype == NSEventSubtypeTabletPoint;

    // Check if any of the pen down, move, drag, or up events was triggered.
    bool isDown = type == NSEventTypeLeftMouseDown || type == NSEventTypeRightMouseDown
        || type == NSEventTypeOtherMouseDown;
    bool isUp = type == NSEventTypeLeftMouseUp || type == NSEventTypeRightMouseUp
        || type == NSEventTypeOtherMouseUp;
    bool isDrag = type == NSEventTypeLeftMouseDragged || type == NSEventTypeRightMouseDragged
        || type == NSEventTypeOtherMouseDragged;
    bool isMotion = isDrag || type == NSEventTypeMouseMoved;

    // Find out if we can get the pen position
    bool hasPosition = eventWindow !is null && (isUp || isDown || isMotion || isProximity || isPoint);

    if (isProximity)
    {
        tool_ = penOf(cast(int) event.vendorID());
        deviceType_ = event.pointingDeviceType();
    }
    if (tool_ is null) tool_ = penOf(0); // a pen already near when the program started
    MacPen tool = tool_;
    auto ev = &tool.ev;

    // Event has extended pen data set:
    if (hasPosition)
    {
        // Get the position data, in the toplevel window's coordinates.
        FlWindow top = eventWindow;
        int dx = 0, dy = 0;
        while (top.parent !is null && top.window() !is null)
        {
            dx += top.x();
            dy += top.y();
            top = top.window();
        }
        auto pt = event.locationInWindow();
        double s = screenScale(0);
        ev.x = pt.x / s + dx;
        ev.y = eventWindow.h() - pt.y / s + dy;
        ev.rx = ev.x + top.x();
        ev.ry = ev.y + top.y();
        tool.focusWin = top;
        if (!isProximity)
        {
            // Get the pressure data.
            ev.pressure = event.pressure();
            ev.barrelPressure = event.tangentialPressure();
            // Get the tilt
            auto tilt = event.tilt();
            ev.tiltX = -tilt.x;
            ev.tiltY = tilt.y;
            // Other stuff
            ev.twist = event.rotation(); // TODO: untested
            // ev.proximity = event.proximity(); // not supported in AppKit
        }
        NSUInteger mask = event.buttonMask();
        if (deviceType_ == NSPointingDeviceTypeEraser)
            ev.state = mask & 1 ? Pen.State.eraserDown : Pen.State.eraserHovers;
        else
            ev.state = mask & 1 ? Pen.State.tipDown : Pen.State.tipHovers;
        if (mask & 0x0002) ev.state |= Pen.State.button0;
        if (mask & 0x0004) ev.state |= Pen.State.button1;
        if (mask & 0x0008) ev.state |= Pen.State.button2;
        if (mask & 0x0010) ev.state |= Pen.State.button3;
    }

    PenFrame f;
    if (type == NSEventTypeTabletProximity)
    {
        if (event.isEnteringProximity())
        {
            // Check if this is the first time we see this pen
            if (currentPenId_ != tool.penId)
            {
                currentPenId_ = tool.penId;
                if ((tool.penId in traitList_) is null) // not found, create a new entry
                {
                    traitList_[currentPenId_] = Pen.Trait.driverAvailable;
                    traitCountdown_ = 5;
                }
                traitList_[0] = traitList_[currentPenId_]; // set current pen traits
            }
            f.proximityIn = true;
        }
        else
            f.proximityOut = true;
    }

    if (hasPosition && traitCountdown_)
    {
        traitCountdown_--;
        if (ev.tiltX != 0.0) currentPenTrait_ |= Pen.Trait.tiltX;
        if (ev.tiltY != 0.0) currentPenTrait_ |= Pen.Trait.tiltY;
        if (ev.pressure != 1.0) currentPenTrait_ |= Pen.Trait.pressure;
        if (ev.barrelPressure != 0.0) currentPenTrait_ |= Pen.Trait.barrelPressure;
        if (tool.penId != 0) currentPenTrait_ |= Pen.Trait.penId;
        if (ev.twist != 0.0) currentPenTrait_ |= Pen.Trait.twist;
        traitList_[currentPenId_] = currentPenTrait_;
        tool.capabilities = currentPenTrait_;
    }

    if (hasPosition)
    {
        NSInteger button = event.buttonNumber();
        if (isDown)
        {
            if (button == 0) f.down = true;
            else f.buttonsPressed = buttonToTrigger(button);
        }
        else if (isUp)
        {
            if (button == 0) f.up = true;
            else f.buttonsReleased = buttonToTrigger(button);
        }
        else if (isMotion)
            f.motion = true;
    }
    else if (!f.proximityIn && !f.proximityOut)
        return false;

    PenPlatform platform;
    platform.sendsMouseEvents = true; // the event goes on as a mouse event when not taken
    return dispatchPenFrame(tool, f, platform);
}
