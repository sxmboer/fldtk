// macOS backend check: bitmaps, pixmaps, the overlay rectangle, and
// pasting an image. Reads what the window's view draws
// (cacheDisplayInRect:toBitmapImageRep:) and prints PASS or FAIL for each
// step:
//   a Bitmap: its set bits in the label color, the others not drawn;
//   a Pixmap: its colors, and the background where it is transparent;
//   overlayRect() draws a rectangle over the window, overlayClear() takes
//   it away;
//   an image another program put on the clipboard (TIFF, through
//   osascript): clipboardContains(clipboardImage), and paste() delivering
//   an RGBImage of the right size and color.
//
// It replaces the clipboard with an image: save the clipboard first, and
// restore it afterwards (text only, see docs/MACOS_PORT.md's "Checks").
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/images.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_images && build/check_images
import std.file : remove, write;
import std.format : format;
import std.process : execute;
import std.stdio;

import fl;
import fl.cocoa;
static import fl.draw;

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

/// The colors (r, g, b) of the window's view at `points`, in FLTK units.
ubyte[3][] colorsAt(Window win, int[2][] points)
{
    auto nsw = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
    NSView view = nsw.contentView();
    NSRect bounds = view.bounds();
    NSBitmapImageRep rep = view.bitmapImageRepForCachingDisplayInRect(bounds);
    view.cacheDisplayInRect(bounds, rep);
    double sx = rep.pixelsWide() / bounds.size.width, sy = rep.pixelsHigh() / bounds.size.height;
    int bpp = cast(int)(rep.bitsPerPixel() / 8);
    ubyte[3][] colors;
    foreach (pt; points)
    {
        auto p = rep.bitmapData() + cast(int)((pt[1] + 0.5) * sy) * rep.bytesPerRow() + cast(int)((pt[0] + 0.5) * sx) * bpp;
        colors ~= [p[0], p[1], p[2]];
    }
    return colors;
}

bool near(ubyte[3] c, int r, int g, int b)
{
    import std.math : abs;
    return abs(c[0] - r) < 40 && abs(c[1] - g) < 40 && abs(c[2] - b) < 40;
}

// The view comes back in the display's color space: fldtk's pure red
// reads about (234, 51, 35), its pure green about (117, 251, 76).
bool reddish(ubyte[3] c) { return c[0] > 180 && c[1] < 100 && c[2] < 100; }
bool greenish(ubyte[3] c) { return c[1] > 200 && c[0] < 160 && c[2] < 130; }

/// The overlay's edges: a solid white line under a dotted black one, so
/// on a white window only the black dots show. The points of a stretch
/// of its left and right edges.
int[2][] edgePoints()
{
    int[2][] points;
    foreach (y; 30 .. 50)
    {
        points ~= [150, y];
        points ~= [269, y];
    }
    return points;
}

/// A box that keeps what a paste gave it.
class PasteBox : Box
{
    string type;
    Object data;
    this(int x, int y, int w, int h) { super(x, y, w, h); }
    override int handle(Event e)
    {
        if (e == Event.paste)
        {
            type = eventClipboardType();
            data = eventClipboard();
            return 1;
        }
        return super.handle(e);
    }
}

/// A 40 x 30 BMP file, 24 bits, of one color.
ubyte[] bmp(ubyte r, ubyte g, ubyte b)
{
    enum w = 40, h = 30, rowBytes = (w * 3 + 3) / 4 * 4, dataSize = rowBytes * h;
    ubyte[] f;
    void u16(uint v) { f ~= cast(ubyte) v; f ~= cast(ubyte)(v >> 8); }
    void u32(uint v) { u16(v & 0xffff); u16(v >> 16); }
    f ~= cast(ubyte[]) "BM";
    u32(54 + dataSize); u32(0); u32(54);
    u32(40); u32(w); u32(h); u16(1); u16(24); u32(0); u32(dataSize); u32(2835); u32(2835); u32(0); u32(0);
    foreach (y; 0 .. h)
    {
        foreach (x; 0 .. w) f ~= [b, g, r];
        foreach (k; w * 3 .. rowBytes) f ~= 0;
    }
    return f;
}

void main()
{
    // -- a Bitmap and a Pixmap ---------------------------------------------
    // 16 x 16 bitmap: the left 8 columns set
    auto bits = new ubyte[2 * 16];
    foreach (y; 0 .. 16) bits[y * 2] = 0xff;
    auto bitmap = new Bitmap(bits, 16, 16);
    string[] xpm = [
        "16 16 2 1",
        "g c #00ff00",
        ". c None",
    ] ~ () {
        string[] rows;
        foreach (y; 0 .. 16) rows ~= "gggggggg........"; // left half green, right half transparent
        return rows;
    }();
    auto pixmap = new Pixmap(xpm);

    auto win = new Window(200, 200, 300, 200, "images check");
    win.color(white);
    auto bitmapBox = new Box(20, 20, 16, 16);
    bitmapBox.image(bitmap);
    bitmapBox.labelcolor(red);
    bitmapBox.alignment(alignInside);
    auto pixmapBox = new Box(60, 20, 16, 16);
    pixmapBox.image(pixmap);
    pixmapBox.alignment(alignInside);
    auto pasteBox = new PasteBox(100, 100, 50, 50);
    win.end();
    win.show();
    settle(1);

    auto c = colorsAt(win, [[23, 28], [32, 28]]);
    check("Bitmap: set bits in the label color", reddish(c[0]), format("%s", c[0]));
    check("Bitmap: unset bits not drawn (the background)", near(c[1], 255, 255, 255), format("%s", c[1]));
    c = colorsAt(win, [[63, 28], [72, 28]]);
    check("Pixmap: its color", greenish(c[0]), format("%s", c[0]));
    check("Pixmap: the background where it is transparent", near(c[1], 255, 255, 255), format("%s", c[1]));

    // -- the overlay rectangle ------------------------------------------------
    win.makeCurrent();
    fl.draw.overlayRect(150, 20, 120, 60);
    settle(0.3);
    int marked;
    foreach (cc; colorsAt(win, edgePoints()))
        if (near(cc, 0, 0, 0)) marked++;
    check("overlayRect() draws over the window (black dots on its edges)", marked >= 10,
        format("%s of 40 edge points black", marked));
    win.makeCurrent();
    fl.draw.overlayClear();
    settle(0.3);
    marked = 0;
    foreach (cc; colorsAt(win, edgePoints()))
        if (!near(cc, 255, 255, 255)) marked++;
    check("overlayClear() takes it away", marked == 0, format("%s of 40 edge points still drawn", marked));

    // -- pasting an image put on the clipboard by another program ---------------
    enum bmpPath = "/tmp/fldtk_images_check.bmp", tiffPath = "/tmp/fldtk_images_check.tiff";
    write(bmpPath, bmp(0, 0, 255));
    scope (exit) { remove(bmpPath); remove(tiffPath); }
    auto conv = execute(["sips", "-s", "format", "tiff", bmpPath, "--out", tiffPath]);
    auto put = execute(["osascript", "-e",
        format(`set the clipboard to (read (POSIX file "%s") as TIFF picture)`, tiffPath)]);
    check("an image is put on the clipboard (sips, osascript)", conv.status == 0 && put.status == 0, put.output);
    settle(0.3);
    check("clipboardContains(clipboardImage)", clipboardContains(clipboardImage));
    paste(pasteBox, 1, clipboardImage);
    settle(0.3);
    auto img = cast(RGBImage) pasteBox.data;
    check("paste(): the widget gets an image", pasteBox.type == clipboardImage && img !is null,
        format("type '%s'", pasteBox.type));
    if (img !is null)
    {
        check("the pasted image is 40 x 30", img.w() == 40 && img.h() == 30, format("%sx%s", img.w(), img.h()));
        auto p = img.array.ptr + (15 * 40 + 20) * img.d();
        check("the pasted image is blue", img.d() >= 3 && p[0] < 40 && p[1] < 40 && p[2] > 200,
            format("d %s, %s %s %s", img.d(), p[0], p[1], p[2]));
    }

    win.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
