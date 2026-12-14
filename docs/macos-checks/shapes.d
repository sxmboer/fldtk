// macOS backend check: window shapes (Window.shape()). Has each shaped
// window's view draw into a bitmap, as AppKit shows it
// (cacheDisplayInRect:toBitmapImageRep:), and reads its alpha, and prints
// PASS or FAIL for each step:
//   a shape from an RGBA image: no border, a transparent window, opaque
//   inside the shape, transparent outside, partly transparent where the
//   image's alpha is; a shape from a Bitmap; a shape from an RGB image
//   (black is outside); the shape scaled with the window; a shape from a
//   Pixmap; real clicks (CGEventPost) on the shape's transparent part
//   reaching the window below, on its opaque part the shaped window; the
//   window's shadow on (how the shadow looks isn't checked).
//
// The clicks need the Accessibility permission for the terminal running
// it, and move the mouse cursor: don't touch the mouse while it runs.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/shapes.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_shapes && build/check_shapes
import std.format : format;
import std.math : sqrt;
import std.stdio;
import core.thread : Thread;
import core.time : msecs;

extern (C) nothrow @nogc
{
    int CGWarpMouseCursorPosition(CGPoint p);
    void* CGEventCreateMouseEvent(void* source, uint type, CGPoint p, uint button);
    void CGEventPost(uint tap, void* event);
    void CFRelease(const(void)* cf);
}

/// A real click at (x, y) of the screen, in FLTK units, as the mouse
/// would make: the window server chooses the window it goes to.
void realClick(int x, int y)
{
    CGWarpMouseCursorPosition(CGPoint(x, y));
    Thread.sleep(100.msecs);
    foreach (type; [1u, 2u]) // left mouse down, up
    {
        auto e = CGEventCreateMouseEvent(null, type, CGPoint(x, y), 0);
        CGEventPost(0, e);
        CFRelease(e);
        Thread.sleep(50.msecs);
    }
}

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

enum size = 200;

/// A disc: opaque inside radius 80, transparent beyond 90, alpha 128 in
/// between (d = 4), or white inside and black outside (d = 3).
RGBImage disc(int d)
{
    auto pixels = new ubyte[size * size * d];
    foreach (y; 0 .. size)
        foreach (x; 0 .. size)
        {
            double r = sqrt(cast(double)((x - 100) * (x - 100) + (y - 100) * (y - 100)));
            ubyte level = r < 80 ? 255 : r < 90 ? 128 : 0;
            auto p = pixels.ptr + (y * size + x) * d;
            if (d == 4)
            {
                p[0 .. 3] = 200;
                p[3] = level;
            }
            else
                p[0 .. 3] = level == 128 ? 255 : level; // no soft edge for RGB
        }
    return new RGBImage(pixels, size, size, d);
}

/// A bitmap whose set bits are the left half.
Bitmap leftHalf()
{
    int rowBytes = (size + 7) / 8;
    auto bits = new ubyte[rowBytes * size];
    foreach (y; 0 .. size)
        foreach (x; 0 .. size / 2)
            bits[y * rowBytes + x / 8] |= cast(ubyte)(1 << (x % 8));
    return new Bitmap(bits, size, size);
}

/// A window shaped by `img`, with a red box filling it.
Window shaped(int x, int y, const(Image) img, string label)
{
    auto win = new Window(x, y, size, size, label);
    auto box = new Box(0, 0, size, size);
    box.box(Boxtype.flatBox);
    box.color(red);
    win.end();
    win.shape(img);
    win.show();
    return win;
}

/// The view's alpha at (x, y) in FLTK units, as AppKit would show it.
int[] alphaAt(Window win, int[2][] points)
{
    auto nsw = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
    NSView view = nsw.contentView();
    NSRect bounds = view.bounds();
    NSBitmapImageRep rep = view.bitmapImageRepForCachingDisplayInRect(bounds);
    view.cacheDisplayInRect(bounds, rep);
    double sx = rep.pixelsWide() / bounds.size.width, sy = rep.pixelsHigh() / bounds.size.height;
    int bpp = cast(int)(rep.bitsPerPixel() / 8);
    int[] alphas;
    foreach (pt; points)
    {
        auto p = rep.bitmapData() + cast(int)(pt[1] * sy) * rep.bytesPerRow() + cast(int)(pt[0] * sx) * bpp;
        alphas ~= rep.samplesPerPixel() == 4 ? p[3] : 255;
    }
    return alphas;
}

void main()
{
    auto rgba = shaped(100, 100, disc(4), "RGBA shape");
    auto bitmap = shaped(350, 100, leftHalf(), "Bitmap shape");
    auto rgb = shaped(600, 100, disc(3), "RGB shape");
    settle(1);

    // -- an RGBA image ---------------------------------------------------
    auto nsw = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) rgba.osId());
    check("shape() removes the border", !rgba.border() && !(nsw.styleMask() & NSWindowStyleMaskTitled));
    check("a shaped window is transparent", !nsw.isOpaque());
    auto a = alphaAt(rgba, [[100, 100], [5, 5], [195, 100], [100, 15]]); // (100, 15): 85 from the center
    check("RGBA shape: opaque inside", a[0] == 255, format("center alpha %s", a[0]));
    check("RGBA shape: transparent outside", a[1] == 0 && a[2] == 0, format("corner %s, right edge %s", a[1], a[2]));
    check("RGBA shape: partly transparent where the image is", a[3] > 60 && a[3] < 200,
        format("soft edge alpha %s", a[3]));

    // -- a Bitmap -----------------------------------------------------------
    a = alphaAt(bitmap, [[50, 100], [150, 100]]);
    check("Bitmap shape: set bits inside, the rest outside", a[0] == 255 && a[1] == 0,
        format("left %s, right %s", a[0], a[1]));

    // -- an RGB image: black is outside --------------------------------------
    a = alphaAt(rgb, [[100, 100], [5, 5]]);
    check("RGB shape: white inside, black outside", a[0] == 255 && a[1] == 0,
        format("center %s, corner %s", a[0], a[1]));

    // -- the shape follows the window's size ------------------------------
    rgba.resize(rgba.x(), rgba.y(), 2 * size, 2 * size);
    settle(0.5);
    a = alphaAt(rgba, [[200, 200], [10, 10], [200, 30]]); // (200, 30): 170 from the center, the edge doubled
    check("a resized window's shape is scaled with it", a[0] == 255 && a[1] == 0 && a[2] > 60 && a[2] < 200,
        format("center %s, corner %s, soft edge %s", a[0], a[1], a[2]));

    // -- a Pixmap ------------------------------------------------------------
    string[] xpm = ["200 200 2 1", "x c #ffffff", ". c None"];
    foreach (y; 0 .. size)
    {
        char[] row;
        foreach (x; 0 .. size)
            row ~= ((x - 100) * (x - 100) + (y - 100) * (y - 100) < 80 * 80) ? 'x' : '.';
        xpm ~= row.idup;
    }
    auto byPixmap = shaped(100, 360, new Pixmap(xpm), "Pixmap shape");
    settle(0.8);
    a = alphaAt(byPixmap, [[100, 100], [5, 5]]);
    check("Pixmap shape: its colors inside, None outside", a[0] == 255 && a[1] == 0,
        format("center %s, corner %s", a[0], a[1]));

    // -- clicks on the transparent part go to the window below ---------------
    int belowClicks, shapedClicks;
    auto below = new Window(350, 360, 300, 300, "below the shaped window");
    auto belowButton = new Button(0, 0, 300, 300, "below");
    belowButton.callback((Widget w) { belowClicks++; });
    below.end();
    below.show();
    settle(0.5);
    auto onTop = new Window(400, 410, size, size, "clickable shape");
    auto topButton = new Button(0, 0, size, size, "shaped");
    topButton.callback((Widget w) { shapedClicks++; });
    onTop.end();
    onTop.shape(disc(4));
    onTop.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(0.8);
    // the opaque part first: a click on the window below raises it above the shaped one
    realClick(onTop.x() + 100, onTop.y() + 100); // the center
    settle(0.5);
    check("a click on the shape's opaque part reaches the shaped window", shapedClicks == 1 && belowClicks == 0,
        format("below %s, shaped %s", belowClicks, shapedClicks));
    realClick(onTop.x() + 8, onTop.y() + 8); // a corner: outside the disc
    settle(0.5);
    check("a click on its transparent part reaches the window below", belowClicks == 1 && shapedClicks == 1,
        format("below %s, shaped %s", belowClicks, shapedClicks));

    // -- the shadow --------------------------------------------------------------
    check("a shaped window has a shadow", NSApplication.sharedApplication()
        .windowWithWindowNumber(cast(NSInteger) onTop.osId()).hasShadow());

    foreach (w; [rgba, bitmap, rgb, byPixmap, onTop, below]) w.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
