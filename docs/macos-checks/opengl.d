// macOS backend check: OpenGL windows (GlWindow on NSOpenGLContext). Reads
// back what the windows drew (GlWindow.capture(), glReadPixels before the
// buffers are swapped) and prints PASS or FAIL for each step:
//   a legacy (fixed-function) GL window: the context, what draw() cleared
//   to, at the Retina scale when useHighResGL() is on, a child widget drawn
//   over the scene, GL text (gl_draw()); a resize; the swap interval; a
//   mode change on the shown window; a GL subwindow in a plain window;
//   a modeOpengl3 window: a core profile (3.2 or later), and the
//   transparent GL1 view above it for its widgets.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/opengl.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz \
//       -of=build/check_opengl && build/check_opengl
import std.format : format;
import std.stdio;
import std.string : fromStringz;

import fl;
import fl.cocoa;
import fl.opengl;
import fl.gl : gl_font, gl_draw, gl_color;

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

/// A GL window cleared to one color, with optional text.
class ClearWindow : GlWindow
{
    float r, g, b;
    string text;
    int draws;
    string glVersion;

    this(int x, int y, int w, int h, float r, float g, float b)
    {
        super(x, y, w, h);
        this.r = r;
        this.g = g;
        this.b = b;
    }

    override void draw()
    {
        draws++;
        if (glVersion is null) glVersion = fromStringz(cast(const(char)*) glGetString(GL_VERSION)).idup;
        if (!valid())
        {
            // a viewport the size of the window, GL units in pixels: gl_draw()'s
            // text needs the viewport to be the window (not ortho()'s larger
            // one), as in FLTK
            glViewport(0, 0, pixelW(), pixelH());
            glMatrixMode(GL_PROJECTION);
            glLoadIdentity();
            glOrtho(0, pixelW(), 0, pixelH(), -1, 1);
            glMatrixMode(GL_MODELVIEW);
            glLoadIdentity();
        }
        glClearColor(r, g, b, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        if (text.length)
        {
            gl_color(white);
            gl_font(helvetica, 24);
            gl_draw(text, cast(int)(10 * pixelsPerUnit()), cast(int)(10 * pixelsPerUnit())); // pixels, from the bottom left
        }
        super.draw(); // the child widgets, through fldtk's GL graphics driver
    }
}

/// The color at (x, y) of `img`, in its pixels.
ubyte[3] pixel(RGBImage img, int x, int y)
{
    int ld = img.ld() ? img.ld() : img.w() * img.d();
    auto p = img.array.ptr + y * ld + x * img.d();
    return [p[0], p[1], p[2]];
}

bool near(ubyte[3] c, int r, int g, int b)
{
    import std.math : abs;
    return abs(c[0] - r) < 30 && abs(c[1] - g) < 30 && abs(c[2] - b) < 30;
}

void main()
{
    // -- a legacy GL window ---------------------------------------------
    auto win = new ClearWindow(100, 100, 300, 200, 1, 0, 0);
    win.label("opengl check");
    win.mode(modeRgb | modeDouble);
    win.begin(); // Fl_Gl_Window's constructor ends the group, as in FLTK
    auto child = new Box(Boxtype.flatBox, 200, 120, 80, 60, null);
    child.color(blue);
    win.end();
    win.text = "GL";
    win.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(1);

    check("the window has a GL context, and drew", win.context() !is null && win.draws > 0,
        format("%s draws", win.draws));
    check("a legacy context (2.1)", win.glVersion.length && win.glVersion[0] == '2', win.glVersion);
    float ppu = win.pixelsPerUnit();
    auto nsw = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
    bool retina = nsw.backingScaleFactor() > 1.5;
    check("pixelsPerUnit() is 2 on a Retina screen (useHighResGL() is on), else 1",
        ppu == (retina && useHighResGL() ? 2 : 1), format("%s, backing scale %s", ppu, nsw.backingScaleFactor()));
    auto img = win.capture(0, 0, 300, 200);
    check("capture() has the window's pixel size", img !is null && img.w() == cast(int)(300 * ppu)
        && img.h() == cast(int)(200 * ppu), img is null ? "null" : format("%sx%s", img.w(), img.h()));
    if (img !is null)
    {
        int s = cast(int) ppu;
        check("draw() cleared the window to red", near(pixel(img, 20 * s, 20 * s), 255, 0, 0),
            format("%s", pixel(img, 20 * s, 20 * s)));
        check("the child widget is drawn over the scene (blue)", near(pixel(img, 240 * s, 150 * s), 0, 0, 255),
            format("%s", pixel(img, 240 * s, 150 * s)));
        // the text's area, near the bottom left: some white pixels
        int white_;
        foreach (y; 160 * s .. 190 * s)
            foreach (x; 10 * s .. 50 * s)
                if (near(pixel(img, x, y), 255, 255, 255)) white_++;
        check("gl_draw() text is drawn", white_ > 20, format("%s white pixels", white_));
    }

    // -- resize ------------------------------------------------------------
    int drawsBefore = win.draws;
    win.size(400, 260);
    settle(0.8);
    img = win.capture(0, 0, 400, 260);
    check("a resized window is drawn again, at its new size", win.draws > drawsBefore && img !is null
        && img.w() == cast(int)(400 * ppu) && near(pixel(img, cast(int)(390 * ppu), cast(int)(10 * ppu)), 255, 0, 0),
        img is null ? "null" : format("%s draws, %sx%s", win.draws - drawsBefore, img.w(), img.h()));

    // -- the swap interval -------------------------------------------------
    win.makeCurrent();
    win.swapInterval(1);
    check("swapInterval(1), then swapInterval() is 1", win.swapInterval() == 1, format("%s", win.swapInterval()));

    // -- a mode change on the shown window -----------------------------------
    auto oldContext = win.context();
    win.mode(modeRgb | modeDouble | modeDepth);
    win.r = 0; win.g = 1; win.b = 0;
    win.redraw();
    settle(0.8);
    img = win.capture(0, 0, 400, 260);
    check("mode() on a shown window: a new context, drawing", win.context() !is null && win.context() !is oldContext
        && img !is null && near(pixel(img, 20, 20), 0, 255, 0), img is null ? "null" : format("%s", pixel(img, 20, 20)));

    // -- a GL subwindow in a plain window --------------------------------------
    auto plain = new Window(500, 100, 300, 200, "GL subwindow");
    auto sub = new ClearWindow(50, 50, 120, 90, 0, 0, 1);
    sub.end();
    plain.end();
    plain.show();
    settle(1);
    img = sub.capture(0, 0, 120, 90);
    check("a GL subwindow draws", sub.draws > 0 && img !is null && near(pixel(img, 10, 10), 0, 0, 255),
        img is null ? "null" : format("%s draws, %s", sub.draws, pixel(img, 10, 10)));

    // -- a modeOpengl3 window ---------------------------------------------------
    auto gl3 = new ClearWindow(100, 420, 300, 200, 1, 1, 0);
    gl3.label("OpenGL 3");
    gl3.mode(modeRgb | modeDouble | modeOpengl3);
    gl3.begin();
    auto gl3child = new Box(Boxtype.flatBox, 20, 20, 80, 40, null);
    gl3child.color(blue);
    gl3.end();
    gl3.show();
    settle(1);
    check("modeOpengl3: a core profile, 3.2 or later", gl3.glVersion.length && gl3.glVersion[0] >= '3',
        gl3.glVersion);
    auto view = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) gl3.osId()).contentView();
    check("modeOpengl3: a transparent GL1 view above the scene, for the widgets", view.subviews().count() == 1,
        format("%s subviews", view.subviews().count()));
    img = gl3.capture(0, 0, 300, 200);
    check("modeOpengl3: draw() cleared the window to yellow", img !is null
        && near(pixel(img, cast(int)(200 * ppu), cast(int)(150 * ppu)), 255, 255, 0),
        img is null ? "null" : format("%s", pixel(img, cast(int)(200 * ppu), cast(int)(150 * ppu))));

    gl3.hide();
    plain.hide();
    win.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
