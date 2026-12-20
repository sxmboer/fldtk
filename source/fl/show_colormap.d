/*
 * Ported from FL/fl_show_colormap.H + src/fl_show_colormap.cxx (FLTK
 * 1.5.0). A small modal popup ("pretty much
 * unchanged from Forms", per FLTK's own comment) showing all 256
 * legacy colormap entries as an 8x32 grid of swatches; click, drag, or
 * arrow-key/Enter/Escape to pick one and return it as a `Color`.
 * Hovering over a swatch shows a tooltip with its number, its name if
 * it has one, its current RGB value, and, for the colors that can come
 * from the desktop (foreground, background 2, selection, the background
 * color) or are computed from the background color (the gray ramp),
 * where they come from: the desktop's colors where the program reads
 * them (`fl.core.getSystemColors()`), otherwise fldtk's defaults.
 *
 * `ColorMenu` holds `fl.core.grab()` while open: a single-widget grab
 * owner, like `fl.menu_popup`'s popup engine, not the `modal()`
 * mechanism `fl.ask`'s dialogs use (see `fl.core.grab()`'s doc comment
 * for why the two are separate).
 */
module fl.show_colormap;

import fl.enumerations;
import fl.widget : Widget;
import fl.group : FlGroup;
import fl.double_window : DoubleWindow;
import fl.draw : drawBoxAt;
import fl.core;
static import fl.tooltip;

private enum boxsize = 14;
private enum border = 4;

private final class ColorMenu : DoubleWindow
{
    Color initial_;
    Color which_;
    Color previous_;
    bool done_;

    this(Color oldcol)
    {
        super(boxsize * 8 + 1 + 2 * border, boxsize * 32 + 1 + 2 * border);
        clearBorder();
        setModal();
        initial_ = which_ = oldcol;
    }

    private void drawbox(Color c)
    {
        if (c > 255) return;
        int X = (c % 8) * boxsize + border;
        int Y = (c / 8) * boxsize + border;
        // FLTK gates this on `#if BORDER_WIDTH < 3` -- FLTK's
        // `BORDER_WIDTH` config constant defaults to 2 (config.h.in)
        // and this port has no equivalent knob, so only the `< 3`
        // branch is reachable and is the only one ported.
        if (c == which_)
            drawBoxAt(Boxtype.downBox, X + 1, Y + 1, boxsize - 1, boxsize - 1, c);
        else
            drawBoxAt(Boxtype.borderBox, X, Y, boxsize + 1, boxsize + 1, c);
    }

    override void draw()
    {
        if (damage() != damageChild)
        {
            drawBoxAt(Boxtype.upBox, 0, 0, w(), h(), color());
            for (int c = 0; c < 256; c++) drawbox(cast(Color) c);
        }
        else
        {
            drawbox(previous_);
            drawbox(which_);
        }
        previous_ = which_;
    }

    override int handle(Event event)
    {
        int c = which_;
        switch (event)
        {
        case Event.move:
            {
                int X = fl.core.eventX() - border, Y = fl.core.eventY() - border;
                if (X >= 0 && X < 8 * boxsize && Y >= 0 && Y < 32 * boxsize)
                {
                    X /= boxsize;
                    Y /= boxsize;
                    fl.tooltip.enterArea(this, X * boxsize + border, Y * boxsize + border,
                        boxsize, boxsize, swatchTip(8 * Y + X));
                }
                else
                    fl.tooltip.exit(this);
            }
            return 1;
        case Event.leave:
            fl.tooltip.exit(this);
            return 1;
        case Event.push:
            fl.tooltip.dismissNow();
            goto case Event.drag;
        case Event.drag:
            {
                int X = fl.core.eventXRoot() - x() - border;
                if (X >= 0) X = X / boxsize;
                int Y = fl.core.eventYRoot() - y() - border;
                if (Y >= 0) Y = Y / boxsize;
                if (X >= 0 && X < 8 && Y >= 0 && Y < 32)
                    c = 8 * Y + X;
                else
                    c = initial_;
            }
            break;
        case Event.release:
            done_ = true;
            return 1;
        case Event.keyDown: // aka FL_KEYBOARD; see fl.enumerations.keyboard
            switch (fl.core.eventKey())
            {
            case up: if (c > 7) c -= 8; break;
            case down: if (c < 256 - 8) c += 8; break;
            case left: if (c > 0) c--; break;
            case right: if (c < 255) c++; break;
            case escape: which_ = initial_; done_ = true; return 1;
            case kpEnter:
            case enter: done_ = true; return 1;
            default: return 0;
            }
            break;
        default:
            return 0;
        }
        if (c != which_)
        {
            which_ = cast(Color) c;
            damage(damageChild);
            int bx = (c % 8) * boxsize + border;
            int by = (c / 8) * boxsize + border;
            int px = x();
            int py = y();
            int scrX, scrY, scrW, scrH;
            fl.core.screenXYWH(scrX, scrY, scrW, scrH);
            if (px < scrX) px = scrX;
            if (px + bx + boxsize + border >= scrX + scrW) px = scrX + scrW - bx - boxsize - border;
            if (py < scrY) py = scrY;
            if (py + by + boxsize + border >= scrY + scrH) py = scrY + scrH - by - boxsize - border;
            // Keeps the picked swatch on the mouse's monitor. FLTK
            // compares against 0 here, which pulls the popup onto the
            // primary monitor from any monitor left of or above it
            // (negative coordinates); measured from scrX/scrY instead.
            if (px + bx < scrX + border) px = scrX + border - bx;
            if (py + by < scrY + border) py = scrY + border - by;
            position(px, py);
        }
        return 1;
    }

    // Opens centred on the mouse for a true-color `Color` (`which_ > 255`),
    // or with the initial swatch under the mouse for a palette index.
    Color run()
    {
        if (which_ > 255)
            position(fl.core.eventXRoot() - w() / 2, fl.core.eventYRoot() - h() / 2);
        else
            position(fl.core.eventXRoot() - (initial_ % 8) * boxsize - boxsize / 2 - border,
                fl.core.eventYRoot() - (initial_ / 8) * boxsize - boxsize / 2 - border);
        show();
        fl.core.grab(this);
        done_ = false;
        while (!done_) fl.core.wait();
        fl.core.grab(null);
        fl.tooltip.dismissNow();
        return which_;
    }
}

/// The tooltip of swatch `c`: its number and name, a note for the colors
/// computed from the system's colors, and its current RGB value.
private string swatchTip(int c)
{
    import std.format : format;

    static immutable string[16] basic = ["Foreground", "Red", "Green", "Yellow", "Blue",
        "Magenta", "Cyan", "Background 2", "Inactive", "Muted red", "Muted green",
        "Muted yellow", "Muted blue", "Muted magenta", "Muted cyan", "Selection"];
    enum source = "the desktop's if the program reads it,\notherwise fldtk's default.";
    string name, note;
    if (c < 16)
    {
        name = basic[c];
        if (c == foregroundColor) note = "The text color: " ~ source;
        else if (c == background2Color) note = "The background of text fields and lists:\n" ~ source;
        else if (c == selectionColor) note = "The selection color: " ~ source;
    }
    else if (c < grayRamp)
    {
        name = "Free color";
        note = "For a program's own colors (fl.core.setColor()).";
    }
    else if (c < colorCube)
    {
        switch (c)
        {
        case gray0: name = "Gray 0"; break;
        case dark3: name = "Dark 3"; break;
        case dark2: name = "Dark 2"; break;
        case dark1: name = "Dark 1"; break;
        case backgroundColor: name = "Background"; break;
        case light1: name = "Light 1"; break;
        case light2: name = "Light 2"; break;
        case light3: name = "Light 3"; break;
        default: name = format("Gray %d of %d", c - grayRamp, numGray - 1); break;
        }
        note = c == backgroundColor
            ? "The window background color: " ~ source ~ "\nThe grays 32 to 55 are computed from it."
            : "Computed from the window background color (49):\nit changes when that color changes.";
    }
    else
    {
        switch (c)
        {
        case black: name = "Black"; break;
        case red: name = "Red"; break;
        case green: name = "Green"; break;
        case yellow: name = "Yellow"; break;
        case blue: name = "Blue"; break;
        case magenta: name = "Magenta"; break;
        case cyan: name = "Cyan"; break;
        case darkRed: name = "Dark red"; break;
        case darkGreen: name = "Dark green"; break;
        case darkYellow: name = "Dark yellow"; break;
        case darkBlue: name = "Dark blue"; break;
        case darkMagenta: name = "Dark magenta"; break;
        case darkCyan: name = "Dark cyan"; break;
        case white: name = "White"; break;
        default: break;
        }
    }
    ubyte r, g, b;
    getColor(cast(Color) c, r, g, b);
    string text = name.length ? format("Color %d: %s", c, name) : format("Color %d", c);
    if (note.length) text ~= "\n" ~ note;
    return text ~ format("\n#%02x%02x%02x", r, g, b);
}

unittest
{
    assert(swatchTip(white) == "Color 255: White\n#ffffff");
    assert(swatchTip(215) == "Color 215\n#ffffbf");
    import std.algorithm : canFind;
    assert(swatchTip(46).canFind("Gray 14 of 23") && swatchTip(46).canFind("window background color (49)"));
    assert(swatchTip(light2).canFind("Light 2"));
    assert(swatchTip(backgroundColor).canFind("otherwise fldtk's default"));
}

/**
 * Pops up a window to let the user pick a colormap entry. `oldcol` is
 * highlighted when the grid is shown; returns the chosen entry.
 */
Color showColormap(Color oldcol)
{
    FlGroup.current(null);
    auto m = new ColorMenu(oldcol);
    scope (exit) FlGroup.current(null);
    auto result = m.run();
    m.hide();
    destroy(m);
    return result;
}
