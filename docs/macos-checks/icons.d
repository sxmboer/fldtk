// macOS backend check: window icons. Reads the title bar's document icon
// button through AppKit, and the color at the center of its image, and
// prints PASS or FAIL for each step:
//   a window's own icon (RGBA, and RGB), the default icon for a window
//   without one, no icon for a window without a label or without a border,
//   icon() and freeIcons() on a shown window, the icon after fullscreen.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/icons.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_icons && build/check_icons
import std.format : format;
import std.stdio;
import std.string : fromStringz;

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

string str(NSString s)
{
    if (s is null) return null;
    auto p = s.UTF8String();
    return p is null ? null : fromStringz(p).idup;
}

/// A `size` x `size` icon of one color, with alpha (d = 4) or without (3).
RGBImage square(ubyte r, ubyte g, ubyte b, int d = 4, int size = 32)
{
    auto pixels = new ubyte[size * size * d];
    foreach (i; 0 .. size * size)
    {
        pixels[i * d] = r;
        pixels[i * d + 1] = g;
        pixels[i * d + 2] = b;
        if (d == 4) pixels[i * d + 3] = 255;
    }
    return new RGBImage(pixels, size, size, d);
}

NSButton iconButton(Window win)
{
    auto nsw = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
    return nsw !is null ? nsw.standardWindowButton(NSWindowDocumentIconButton) : null;
}

/// The window's icon as "red", "green", "blue", another color, or "none".
string iconColor(Window win)
{
    auto button = iconButton(win);
    NSImage image = button !is null ? button.image() : null;
    if (image is null) return "none";
    auto rep = NSBitmapImageRep.alloc().initWithData(image.TIFFRepresentation());
    if (rep is null) return "unreadable";
    scope (exit) rep.release();
    auto spp = rep.samplesPerPixel();
    auto p = rep.bitmapData() + (rep.pixelsHigh() / 2) * rep.bytesPerRow() + (rep.pixelsWide() / 2) * (rep.bitsPerPixel() / 8);
    if (spp < 3) return "gray";
    if (p[0] > 200 && p[1] < 60 && p[2] < 60) return "red";
    if (p[0] < 60 && p[1] > 200 && p[2] < 60) return "green";
    if (p[0] < 60 && p[1] < 60 && p[2] > 200) return "blue";
    return format("rgb(%s,%s,%s)", p[0], p[1], p[2]);
}

void main()
{
    // -- a window's own icon --------------------------------------------
    auto own = new Window(100, 100, 300, 120, "icons check");
    own.end();
    own.icon(square(255, 0, 0));
    own.show();
    settle(1);
    check("a window's own icon is the title bar's document icon", iconColor(own) == "red", iconColor(own));
    auto nsw = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) own.osId());
    check("the window represents \"/<label>\", which shows the icon",
        str(nsw.representedFilename()) == "/icons check", str(nsw.representedFilename()));
    auto button = iconButton(own);
    check("the icon has the button's size", button !is null && button.image() !is null
        && button.image().size().width == button.frame().size.width
        && button.image().size().height == button.frame().size.height,
        button is null || button.image() is null ? "no image"
            : format("%sx%s in %sx%s", button.image().size().width, button.image().size().height,
                button.frame().size.width, button.frame().size.height));
    check("the window keeps its title", str(nsw.title()) == "icons check", str(nsw.title()));

    // -- an RGB icon (no alpha) ------------------------------------------
    auto rgb = new Window(100, 260, 300, 120, "RGB icon");
    rgb.end();
    rgb.icon(square(0, 255, 0, 3));
    rgb.show();
    settle(0.5);
    check("an RGB icon (no alpha)", iconColor(rgb) == "green", iconColor(rgb));

    // -- the default icon ------------------------------------------------
    Window.defaultIcon(square(0, 0, 255));
    auto byDefault = new Window(450, 100, 300, 120, "default icon");
    byDefault.end();
    byDefault.show();
    settle(0.5);
    check("a window without an icon shows the default icon", iconColor(byDefault) == "blue",
        iconColor(byDefault));
    check("the default icon doesn't replace a window's own", iconColor(own) == "red", iconColor(own));

    // -- no icon without a label, or without a border -----------------------
    auto unlabeled = new Window(450, 260, 300, 120);
    unlabeled.end();
    unlabeled.icon(square(255, 0, 0));
    unlabeled.show();
    auto borderless = new Window(450, 420, 300, 120, "no border");
    borderless.end();
    borderless.border(false);
    borderless.icon(square(255, 0, 0));
    borderless.show();
    settle(0.5);
    check("a window without a label has no icon", iconColor(unlabeled) == "none", iconColor(unlabeled));
    check("a window without a border has no icon", iconColor(borderless) == "none", iconColor(borderless));

    // -- icon() and freeIcons() on a shown window ----------------------------
    own.icon(square(0, 255, 0));
    settle(0.3);
    check("icon() on a shown window changes its icon at once", iconColor(own) == "green", iconColor(own));
    own.freeIcons();
    settle(0.3);
    check("freeIcons() on a shown window falls back to the default icon", iconColor(own) == "blue",
        iconColor(own));
    Window.defaultIcon(null);
    own.freeIcons();
    settle(0.3);
    check("with no default icon either, the icon goes", iconColor(own) == "none", iconColor(own));

    // -- after fullscreen ----------------------------------------------------
    own.icon(square(255, 0, 0));
    own.fullscreen();
    settle(2.5);
    own.fullscreenOff();
    settle(2.5);
    check("the icon is back after fullscreen", iconColor(own) == "red", iconColor(own));

    foreach (w; [own, rgb, byDefault, unlabeled, borderless]) w.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
