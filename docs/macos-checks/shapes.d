// macOS backend check: window shapes (Window.shape()). Has each shaped
// window's view draw into a bitmap, as AppKit shows it
// (cacheDisplayInRect:toBitmapImageRep:), and reads its alpha, and prints
// PASS or FAIL for each step:
//   a shape from an RGBA image: no border, a transparent window, opaque
//   inside the shape, transparent outside, partly transparent where the
//   image's alpha is; a shape from a Bitmap; a shape from an RGB image
//   (black is outside); the shape scaled with the window.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/shapes.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-lz -of=build/check_shapes && build/check_shapes
import std.format : format;
import std.math : sqrt;
import std.stdio;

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

    foreach (w; [rgba, bitmap, rgb]) w.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
