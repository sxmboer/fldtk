// macOS backend check: drawing. Quartz primitives (arcs, pies, polygons,
// a polygon with a hole, line styles, clipping), fonts and rotated text, an
// alpha-blended image, an offscreen ImageSurface, and composite widgets (a
// text editor, a tree, a formatted browser) in one window; saves the window
// to build/check_drawing.png.
//
// Build and run from the fldtk folder, after `dub build` (see
// docs/MACOS_PORT.md's "Checks"):
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/drawing.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_drawing && build/check_drawing
import fl;
import fl.draw;
import fl.png_image : writePng;
import fl.image : RGBImage;
import fl.image_surface : ImageSurface, SurfaceDevice;
import std.stdio;

class Canvas : Widget
{
    RGBImage alphaImg, offImg;

    this(int x, int y, int w, int h)
    {
        super(x, y, w, h);
        // a 32x32 RGBA gradient with transparency
        auto px = new ubyte[32 * 32 * 4];
        foreach (j; 0 .. 32) foreach (i; 0 .. 32)
        {
            auto p = px[(j * 32 + i) * 4 .. $];
            p[0] = cast(ubyte)(i * 8); p[1] = cast(ubyte)(j * 8); p[2] = 200; p[3] = cast(ubyte)(i * 8);
        }
        alphaImg = new RGBImage(px, 32, 32, 4);
    }

    override void draw()
    {
        fl_color(white);
        fl_rectf(x(), y(), w(), h());
        int X = x() + 10, Y = y() + 10;
        // arcs and pies
        fl_color(red);
        fl_pie(X, Y, 50, 50, 0, 270);
        fl_color(blue);
        fl_arc(X + 60, Y, 50, 50, 0, 360);
        fl_arc(X + 120, Y, 70, 40, 45, 300);
        // polygon and line styles
        fl_color(darkGreen);
        fl_polygon(X + 200, Y + 50, X + 230, Y, X + 260, Y + 50);
        fl_color(black);
        lineStyle(lineDash, 2);
        fl_line(X, Y + 70, X + 260, Y + 70);
        lineStyle(lineDot, 1);
        fl_line(X, Y + 80, X + 260, Y + 80);
        lineStyle(lineSolid, 4);
        fl_line(X, Y + 90, X + 260, Y + 130);
        lineStyle(lineSolid);
        // vertex path: complex polygon with a hole
        fl_color(magenta);
        beginComplexPolygon();
        vertex(X + 280, Y); vertex(X + 340, Y); vertex(X + 340, Y + 60); vertex(X + 280, Y + 60);
        fl_gap();
        vertex(X + 295, Y + 15); vertex(X + 295, Y + 45); vertex(X + 325, Y + 45); vertex(X + 325, Y + 15);
        endComplexPolygon();
        // text: fonts, sizes, rotated
        fl_color(black);
        fl_font(timesBold, 20);
        fl_draw("Times Bold 20", X, Y + 160);
        fl_font(courier, 14);
        fl_draw("Courier 14 iiiWWW", X, Y + 180);
        fl_font(helvetica, 12);
        fl_draw(45, "rotated 45", X + 280, Y + 180);
        // clipping: the red rectangle is clipped to the left half
        pushClip(X + 150, Y + 140, 40, 40);
        fl_color(red);
        fl_rectf(X + 150, Y + 140, 80, 40);
        popClip();
        fl_color(black);
        fl_rect(X + 150, Y + 140, 80, 40);
        // images
        alphaImg.draw(X + 240, Y + 140);
        if (offImg) offImg.draw(X + 290, Y + 80);
    }
}

void main()
{
    auto win = new DoubleWindow(560, 420, "fldtk on macOS: drawing");
    auto canvas = new Canvas(0, 0, 360, 220);
    auto ed = new TextEditor(370, 10, 180, 200);
    auto buf = new TextBuffer;
    buf.text("Line one\nLine two: a TextEditor\nwith a scrollbar\n" ~ "more\n".replicateLines(20));
    ed.buffer(buf);
    auto tree = new Tree(10, 230, 260, 180);
    tree.add("Flintstones/Fred");
    tree.add("Flintstones/Wilma");
    tree.add("Simpsons/Homer");
    auto br = new HoldBrowser(280, 230, 270, 180);
    foreach (s; ["@bBold line", "@iItalic line", "plain line", "@C1red line"]) br.add(s);
    br.select(3);
    win.end();
    win.show();

    // an offscreen surface, drawn into and turned into an image
    auto surf = new ImageSurface(60, 40, 1);
    SurfaceDevice.pushCurrent(surf);
    fl_color(yellow);
    fl_rectf(0, 0, 60, 40);
    fl_color(black);
    fl_font(helvetica, 12);
    fl_draw("offscr", 5, 25);
    SurfaceDevice.popCurrent();
    canvas.offImg = surf.image();
    canvas.redraw();

    foreach (i; 0 .. 30) fl.core.wait(0.05);
    auto img = captureWindow(win, 0, 0, win.w(), win.h());
    if (img is null) writeln("capture failed");
    else writefln("capture %sx%s -> %s", img.dataW(), img.dataH(), writePng("build/check_drawing.png", img));
    win.hide();
}

string replicateLines(string s, int n)
{
    string r;
    foreach (i; 0 .. n) r ~= s;
    return r;
}
