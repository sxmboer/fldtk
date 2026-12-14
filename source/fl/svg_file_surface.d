/*
 * Ported from FL/Fl_SVG_File_Surface.H + src/drivers/SVG/
 * Fl_SVG_File_Surface.cxx (FLTK 1.5.0).
 *
 * **Scope**: FLTK's `Fl_SVG_Graphics_Driver` overrides ~35
 * `Fl_Graphics_Driver` virtuals. This port's
 * `fl.graphics_driver.GraphicsDriver` covers rect/line/color/polygon,
 * line style (dash/width/cap/join), clipping, arcs/pies, the vertex-path
 * `end_*()` family, text including rotated text, and images
 * (`drawImage()`/`drawBitmap()`, base64-PNG `<image>` elements -- see
 * those two overrides' own doc comments for the documented
 * simplifications vs. FLTK: no `<defs>`/`<use>` reuse caching, PNG only,
 * no JPEG). `SvgGraphicsDriver` below implements exactly that surface.
 *
 * **`circle()`/`fl_arc(double,...)` need no driver method at all**,
 * unlike FLTK's own `Fl_Graphics_Driver::circle()`/`arc(double,...)`
 * virtuals: in this port those two are pure vertex-path *compositions*
 * (they call `transformedVertex()`/`appendVertexPoint()` in a loop,
 * only usable inside a `beginPolygon()`/`beginLoop()` bracket --
 * see `fl.draw.circle()`'s own doc comment), so they route correctly
 * for free once `endPolygon()`/`endLoop()` dispatch. Only the *standalone*
 * `fl_arc(int,...)`/`fl_pie(int,...)` overloads (used outside any
 * begin/end bracket, e.g. by `fl.dial`'s `fillDial` mode) are genuine
 * `fl.draw` leaves and need a real `arc()`/`pie()` driver method.
 *
 * **`SvgFileSurface.draw(Widget)`/`drawDecoratedWindow()` (inherited
 * from `fl.widget_surface.WidgetSurface`) are safe on a general widget**:
 * every primitive a widget's `draw()` can reach, including images, is
 * dispatched to this driver.
 *
 * Also simplified relative to FLTK: no display-scale-factor
 * wrapping (`<g transform="scale(...)">`) -- `fl.core.screenScale(int)`
 * is real, but this surface doesn't consult it yet, same simplification
 * already made by
 * `fl.image_surface.ImageSurface`'s ignored `highRes` parameter -- so
 * only one `<g transform="translate(0,0)">` wrapper exists here, not
 * FLTK's nested pair, and `close()` emits one closing `</g>`, not
 * two.
 */
module fl.svg_file_surface;

import std.stdio : File;
import std.math : PI, cos, sin, abs;
import std.array : appender, array;
import std.algorithm : map;
import std.format : formattedWrite;
import fl.enumerations : Color, lineSolid, lineDash, lineDot, lineDashDot;
import fl.graphics_driver : GraphicsDriver, Point;
import fl.widget_surface : WidgetSurface;
import fldraw = fl.draw;

/**
 * Ported (the slice covered by `fl.graphics_driver.GraphicsDriver` --
 * see this module's own top comment) from `Fl_SVG_Graphics_Driver`
 * (`src/drivers/SVG/Fl_SVG_File_Surface.cxx`). Each override emits one
 * SVG element per call, in the current `color()`, matching FLTK's
 * own element shapes (a stroked `<rect>` for `rect()`, a filled one for
 * `rectf()`, `<line>` for the axis-aligned leaves, a closed `<path>`
 * for `polygon()`/the vertex-path `end_*()` family, `<text>` for
 * `draw()`).
 */
class SvgGraphicsDriver : GraphicsDriver
{
    private File file_;
    private ubyte r_, g_, b_;

    /// Line style state, set by `lineStyle()` and consulted by
    /// `rect()`/`line()`/`endLine()`/`endLoop()`/`arc()`/`pie()` --
    /// this class's own equivalent of the real X11 GC's persistent
    /// line-attribute state the native path relies on (`fl.draw`
    /// itself tracks none of this centrally, see `lineStyle()`'s
    /// own "DELIBERATE SIMPLIFICATION" note -- each caller is
    /// responsible for restoring `lineSolid`/width 0 when done, and
    /// this driver just remembers whatever was set last, same as the
    /// GC would).
    private int lineWidth_ = 1;
    private string linecap_ = "butt";
    private string linejoin_ = "miter";
    /// The last `lineStyle()` call's style bits and explicit dashes (empty
    /// = derive them from the style). Kept as numbers, not a pre-formatted
    /// string, so `arc()`/`pie()` can rescale the pattern into the local
    /// unit-circle coordinate space their own `<g transform="...
    /// scale(...)">` wrapper uses (see `dashArrayString()`'s own doc
    /// comment) -- matching FLTK's own `compute_dasharray(scale, ...)`
    /// recomputation for exactly this case.
    private int lineStyle_;
    private const(ubyte)[] userDashes_;

    /// Clip nesting depth, used only to generate distinct SVG element
    /// IDs (`FLclip0`, `FLclip1`, ...) -- ported from `Fl_SVG_Graphics_
    /// Driver::clip_count_`. Unlike FLTK, this class keeps no
    /// separate clip-rectangle stack of its own: `fl.draw`'s own
    /// `clipStack_` already tracks nesting correctly and only calls
    /// `pushClip()`/`popClip()` here in matching, balanced pairs (see
    /// `fl.draw.ClipEntry.driverNotified`'s own doc comment) -- an SVG
    /// `<g clip-path="...">` is *itself* already properly nested by
    /// construction as long as opens/closes balance, so there's
    /// nothing else to track.
    private int clipCount_;

    this(File f)
    {
        file_ = f;
    }

    /// The underlying file this driver writes SVG elements to. Ported
    /// from `Fl_SVG_Graphics_Driver::file()`.
    File file() { return file_; }

    override void color(Color c)
    {
        fldraw.colorToRgb8(c, r_, g_, b_);
    }

    override void rectf(int x, int y, int w, int h)
    {
        file_.writef("<rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" fill=\"rgb(%d,%d,%d)\" />\n",
            x, y, w, h, r_, g_, b_);
    }

    /// Coordinates name pixel edges, as for `rectf()` and clipping, so a
    /// line of odd width is moved half a pixel to run through the middle
    /// of the pixels it covers on screen. Without it, a 1-pixel line is
    /// spread over two pixel columns, and a clip cuts it in half.
    private double strokeOffset() const { return lineWidth_ % 2 ? 0.5 : 0.0; }

    override void rect(int x, int y, int w, int h)
    {
        double o = strokeOffset();
        file_.writef(
            "<rect x=\"%g\" y=\"%g\" width=\"%d\" height=\"%d\" fill=\"none\" stroke=\"rgb(%d,%d,%d)\" stroke-width=\"%d\" stroke-dasharray=\"%s\" stroke-linecap=\"%s\" stroke-linejoin=\"%s\" />\n",
            x + o, y + o, w - 1, h - 1, r_, g_, b_, lineWidth_, dashArrayString(), linecap_, linejoin_);
    }

    override void line(int x, int y, int x1, int y1)
    {
        double o = strokeOffset();
        file_.writef(
            "<line x1=\"%g\" y1=\"%g\" x2=\"%g\" y2=\"%g\" style=\"stroke:rgb(%d,%d,%d);stroke-width:%d;stroke-linecap:%s;stroke-linejoin:%s;stroke-dasharray:%s\" />\n",
            x + o, y + o, x1 + o, y1 + o, r_, g_, b_, lineWidth_, linecap_, linejoin_, dashArrayString());
    }

    /// `fl.draw.fl_xyline(int,int,int)`'s dispatch target -- a plain
    /// horizontal `line()`, matching FLTK (`Fl_Graphics_Driver`
    /// itself has no separate `xyline()`/`yxline()` SVG override;
    /// they're not part of this port's minimal `GraphicsDriver` either,
    /// so this class supplies the equivalent directly).
    override void xyline(int x, int y, int x1)
    {
        line(x, y, x1, y);
    }

    /// See `xyline()` above -- the vertical counterpart.
    override void yxline(int x, int y, int y1)
    {
        line(x, y, x, y1);
    }

    override void polygon(int x, int y, int x1, int y1, int x2, int y2)
    {
        file_.writef("<path d=\"M %d %d L %d %d L %d %d z\" fill=\"rgb(%d,%d,%d)\" />\n",
            x, y, x1, y1, x2, y2, r_, g_, b_);
    }

    override void polygon(int x, int y, int x1, int y1, int x2, int y2, int x3, int y3)
    {
        file_.writef("<path d=\"M %d %d L %d %d L %d %d L %d %d z\" fill=\"rgb(%d,%d,%d)\" />\n",
            x, y, x1, y1, x2, y2, x3, y3, r_, g_, b_);
    }

    /// Ported from `Fl_SVG_Graphics_Driver::line_style()`, adapted to
    /// this port's simpler `lineStyle()` bit layout (`(style>>8)&3`
    /// for cap, `(style>>12)&3` for join -- see `fl.draw.fl_line_
    /// style()`'s own body, which this table mirrors exactly) rather
    /// than FLTK's own `FL_CAP_*`/`FL_JOIN_*` bitmask comparisons. The
    /// dash pattern is worked out per output in `dashArrayString()`.
    override void lineStyle(int style, int width, const(ubyte)[] dashes)
    {
        lineStyle_ = style;
        userDashes_ = dashes;
        lineWidth_ = width == 0 ? 1 : (width > 0 ? width : -width);
        static immutable string[4] capNames = ["butt", "butt", "round", "square"];
        static immutable string[4] joinNames = ["miter", "miter", "round", "bevel"];
        linecap_ = capNames[(style >> 8) & 3];
        linejoin_ = joinNames[(style >> 12) & 3];
    }

    /// The SVG `stroke-dasharray` value for the current line style,
    /// `"none"` if solid. Ported from `Fl_SVG_Graphics_Driver::
    /// compute_dasharray()`: explicit dashes are used as given; otherwise
    /// the pattern is made of the line width times 3 (dash), 1 (dot) and 1
    /// (gap) for flat caps, or times 2.5, 0.6 and 1.5 for round and square
    /// caps (whose ends extend each dash). `scale`, if not 1, divides each
    /// length -- used by `arc()`/`pie()` to express the pattern in the
    /// local, pre-`<g transform="scale(...)">` unit-circle coordinate space
    /// they draw in (matching FLTK's own `compute_dasharray(scale, ...)`/
    /// `compute_dasharray(1., ...)` pair around `arc_pie()`) -- `line()`/
    /// `rect()` use the default `scale = 1`.
    private string dashArrayString(double scale = 1.0)
    {
        import std.format : format;
        import std.array : join;

        if (userDashes_.length)
            return userDashes_.map!(v => format("%.3f", v / scale)).join(",");

        immutable dashPart = lineStyle_ & 0xff;
        if (dashPart == lineSolid) return "none";

        immutable bool isFlat = ((lineStyle_ >> 8) & 3) <= 1;
        immutable float w = lineWidth_;
        string dot = format("%.3f", (isFlat ? w : w * 0.6f) / scale);
        string gap = format("%.3f", (isFlat ? w : w * 1.5f) / scale);
        string big = format("%.3f", (isFlat ? 3 * w : w * 2.5f) / scale);
        switch (dashPart)
        {
        case lineDot: return [dot, gap].join(",");
        case lineDash: return [big, gap].join(",");
        case lineDashDot: return [big, gap, dot, gap].join(",");
        default: return [big, gap, dot, gap, dot, gap].join(",");
        }
    }

    override void pushClip(int x, int y, int w, int h)
    {
        import std.conv : to;

        string id = "FLclip" ~ clipCount_.to!string;
        clipCount_++;
        file_.writef(
            "<clipPath id=\"%s\"><rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\"/></clipPath><g clip-path=\"url(#%s)\">\n",
            id, x, y, w, h, id);
    }

    override void popClip()
    {
        file_.writef("</g>\n");
    }

    override void arc(int x, int y, int w, int h, double a1, double a2)
    {
        arcPie('A', x, y, w, h, a1, a2);
    }

    override void pie(int x, int y, int w, int h, double a1, double a2)
    {
        arcPie('P', x, y, w, h, a1, a2);
    }

    /// Ported from `Fl_SVG_Graphics_Driver::arc_pie()`. Draws into a
    /// local unit-circle coordinate space via a `<g transform=
    /// "translate(cx,cy) scale(sx,sy)">` wrapper (an ellipse becomes a
    /// plain circle of radius 0.5 once uniformly stretched by sx/sy),
    /// which is why `lineWidth_`/the dash array must be rescaled by
    /// `(sx+sy)/2` first -- see `dashArrayString()`'s own doc comment.
    /// `AorP` selects an outline-only `<circle>`/`<path arc>` ('A') vs.
    /// a filled pie wedge closed back through the center ('P'), matching
    /// FLTK's own single shared helper for `arc()`/`pie()`.
    private void arcPie(char AorP, int x, int y, int w, int h, double a1, double a2)
    {
        if (w <= 0 || h <= 0) return;
        bool full = abs(a1 - a2) == 360;
        double a1r = (-a1) / 180.0 * PI;
        double a2r = (-a2) / 180.0 * PI;
        double cx = x + 0.5 * w;
        double cy = y + 0.5 * h;
        // An outline runs through the middle of the outermost pixels; a
        // pie covers them.
        double sx = AorP == 'A' ? w - 1 : w;
        double sy = AorP == 'A' ? h - 1 : h;
        double scale = (sx + sy) / 2;
        double strokeWidth = scale != 0 ? lineWidth_ / scale : lineWidth_;

        file_.writef("<g transform=\"translate(%g,%g) scale(%g,%g)\">\n", cx, cy, sx, sy);
        if (full)
        {
            file_.writef("<circle cx=\"0\" cy=\"0\" r=\"0.5\" style=\"fill");
            if (AorP == 'A')
                file_.writef(":none;stroke-width:%g;stroke-linecap:%s;stroke-dasharray:%s;stroke",
                    strokeWidth, linecap_, dashArrayString(scale));
        }
        else
        {
            double x1 = 0.5 * cos(a1r), y1 = 0.5 * sin(a1r);
            double x2 = 0.5 * cos(a2r), y2 = 0.5 * sin(a2r);
            int fA = abs(a2r - a1r) > PI ? 1 : 0;
            if (AorP == 'A')
                file_.writef(
                    "<path d=\"M %g,%g A 0.5,0.5 0 %d,0 %g,%g\" style=\"fill:none;stroke-width:%g;stroke-linecap:%s;stroke-dasharray:%s;stroke",
                    x1, y1, fA, x2, y2, strokeWidth, linecap_, dashArrayString(scale));
            else
                file_.writef("<path d=\"M 0,0 L %g,%g A 0.5,0.5 0 %d,0 %g,%g z\" style=\"fill",
                    x1, y1, fA, x2, y2);
        }
        file_.writef(":rgb(%d,%d,%d)\"/></g>\n", r_, g_, b_);
    }

    override void endPoints(const(Point)[] pts)
    {
        // One filled pixel per point: a zero-length stroke with flat
        // caps draws nothing.
        foreach (p; pts)
            file_.writef("<rect x=\"%d\" y=\"%d\" width=\"1\" height=\"1\" fill=\"rgb(%d,%d,%d)\" />\n",
                p.x, p.y, r_, g_, b_);
    }

    override void endLine(const(Point)[] pts)
    {
        if (pts.length == 0) return;
        file_.writef(
            "<path d=\"%s\" fill=\"none\" stroke=\"rgb(%d,%d,%d)\" stroke-width=\"%d\" stroke-dasharray=\"%s\" stroke-linecap=\"%s\" stroke-linejoin=\"%s\" />\n",
            pathData(pts, strokeOffset()), r_, g_, b_, lineWidth_, dashArrayString(), linecap_, linejoin_);
    }

    /// **Not part of FLTK's own override list** -- see
    /// `GraphicsDriver.endLoop()`'s own doc comment. A reasonable,
    /// not-FLTK-sourced choice: `fl.draw.endLoop()` already
    /// re-closes the point list (re-appends the start point) before
    /// dispatching here, so this is just a stroked path through the
    /// same points `endLine()` would draw -- matching what the native
    /// `XDrawLines()` path actually draws for a "loop" (an outline, not
    /// a fill).
    override void endLoop(const(Point)[] pts)
    {
        endLine(pts);
    }

    override void endPolygon(const(Point)[] pts)
    {
        polygonPath(pts);
    }

    override void endComplexPolygon(const(Point)[] pts)
    {
        polygonPath(pts);
    }

    /// An SVG document has no "screen" to be device-pixel-dense
    /// relative to -- same reasoning as `PostscriptGraphicsDriver.
    /// wantsUnscaledVertices()`'s own doc comment (FLTK has no
    /// dedicated SVG graphics-driver class, but its output shares the
    /// same document-coordinate-space contract as PostScript's, not a
    /// screen's device-pixel one). See `GraphicsDriver.
    /// wantsUnscaledVertices()`'s own doc comment for the full story.
    override bool wantsUnscaledVertices() const { return true; }

    override bool resolutionIndependent() const { return true; }

    /// The `d` attribute through `pts`, each moved by `offset` (see
    /// `strokeOffset()`).
    private string pathData(const(Point)[] pts, double offset = 0.0)
    {
        auto app = appender!string;
        formattedWrite(app, "M %g %g", pts[0].x + offset, pts[0].y + offset);
        foreach (p; pts[1 .. $]) formattedWrite(app, " L %g %g", p.x + offset, p.y + offset);
        return app.data;
    }

    private void polygonPath(const(Point)[] pts)
    {
        if (pts.length == 0) return;
        file_.writef("<path d=\"%s z\" fill=\"rgb(%d,%d,%d)\" />\n", pathData(pts), r_, g_, b_);
    }

    /**
     * Ported from `Fl_SVG_Graphics_Driver::draw()`/`font_()`. Reads the
     * *current* font/size directly from `fl.draw.fl_font()`/`fl_size()`
     * at draw time (both always real/undispatched, see `GraphicsDriver`'s
     * own doc comment) rather than caching a family/bold/style string at
     * `font()`-call time the way FLTK does -- this port's minimal
     * `GraphicsDriver` has no `font()` dispatch hook at all (native
     * `fl_font()` already has to run unconditionally to keep real Xft
     * metrics valid, so there's nothing to intercept), so recomputing
     * the mapping here, once per `draw()` call, is simpler than adding
     * one just to cache it. Same family/bold/italic-vs-oblique mapping
     * as FLTK's own `font_()` (`face/4` selects Helvetica/Courier/
     * Times, `face%4`'s bits select bold/italic -- see `fl.enumerations.
     * Font`'s own doc comment for why this numbering is safe to rely on).
     * `textLength` comes from `fl.draw.width()`, the same real,
     * undispatched metric FLTK's own `width()` override delegates to
     * the display driver for.
     */
    override void draw(const(char)[] str, int nChars, int x, int y)
    {
        auto face = fldraw.fl_font();
        auto size = fldraw.fl_size();
        int famNum = face / 4;
        string family = famNum == 0 ? "Helvetica" : (famNum == 1 ? "Courier" : "Times");
        int modulo = face % 4;
        bool useBold = modulo == 1 || modulo == 3;
        bool useItalic = modulo >= 2;
        string boldAttr = useBold ? " font-weight=\"bold\"" : "";
        string styleAttr = useItalic
            ? (famNum != 2 ? " font-style=\"oblique\"" : " font-style=\"italic\"") : "";
        int textLen = cast(int) fldraw.width(str[0 .. nChars]);

        file_.writef(
            "<text x=\"%d\" y=\"%d\" font-family=\"%s\"%s%s font-size=\"%d\" xml:space=\"preserve\" fill=\"rgb(%d,%d,%d)\" textLength=\"%d\">",
            x, y, family, boldAttr, styleAttr, size, r_, g_, b_, textLen);
        foreach (c; str[0 .. nChars])
        {
            if (c == '&') file_.writef("&amp;");
            else if (c == '<') file_.writef("&lt;");
            else if (c == '>') file_.writef("&gt;");
            else file_.writef("%c", c);
        }
        file_.writef("</text>\n");
    }

    /**
     * Draws `str` at `(x,y)`, rotated `angle` degrees counterclockwise.
     * Ported from `Fl_SVG_Graphics_Driver::draw(int, const char*, int,
     * int, int)` (`src/drivers/SVG/Fl_SVG_File_Surface.cxx`) -- wraps
     * the plain 3-arg `draw()` above in an SVG `<g>` group with a
     * `translate(x,y) rotate(-angle)` transform (SVG rotates clockwise
     * for positive angles, opposite of `fl_draw()`'s own counterclockwise
     * convention, hence the negation, matching FLTK exactly), then
     * draws the text at the now-local origin `(0,0)`. This is one of the
     * two overriders `GraphicsDriver.draw(int,...)`'s own doc comment
     * anticipates (SVG's `transform="rotate()"`, PostScript's native
     * `rotate` operator) -- unlike this port's screen/offscreen
     * Xft-backed text path, SVG output needs no display connection or
     * font-shaping library to rotate text, so this was reachable
     * immediately once the dispatch hook itself existed.
     */
    override void draw(int angle, const(char)[] str, int nChars, int x, int y)
    {
        file_.writef("<g transform=\"translate(%d,%d) rotate(%d)\">", x, y, -angle);
        draw(str, nChars, 0, 0);
        file_.writef("</g>\n");
    }

    /**
     * Draws an 8-bit-per-channel image as an embedded base64-PNG
     * `<image>` element. Ported from `Fl_SVG_Graphics_Driver::
     * draw_image()` (`src/drivers/SVG/Fl_SVG_File_Surface.cxx`), which
     * FLTK builds by wrapping `buf` in a temporary `Fl_RGB_Image`
     * and re-entering `draw_rgb()`/`define_rgb_png()` polymorphically --
     * this port's `GraphicsDriver.drawImage()` is already the one
     * unified leaf every image draw funnels through (see that method's
     * own doc comment, and `PostscriptGraphicsDriver.drawImage()` for
     * the same collapse already made there), so `emitPngImage()` below
     * just emits the `<image>` element directly instead of re-entering
     * anything.
     *
     * Two deliberate simplifications vs. FLTK:
     *  - No `<defs>`/`<use>` identity-based caching -- FLTK's own
     *    `draw_rgb()` keys a reuse cache on `Fl_Graphics_Driver::
     *    id(rgb)`, a pointer this port's unified `drawImage()` leaf
     *    never receives (its caller already reduced the image to a raw
     *    buffer). Each call emits its own `<image>`; correct, just
     *    larger output for a widget that redraws the same image
     *    repeatedly.
     *  - PNG only, no JPEG variant -- FLTK prefers JPEG for opaque
     *    images and falls back to PNG only when alpha is present
     *    (JPEG has none); PNG alone already covers every `d` here, and
     *    a second embedded-image codec isn't scope this port needs.
     *
     * Negative `d`/`l` (the horizontally-/vertically-flipped source
     * layouts `fl.draw.drawImage()`'s own doc comment documents in
     * full) wrap the `<image>` in one or two `<g transform="...
     * scale(...)">` groups, ported line-for-line from FLTK's own
     * variable reassignment (including emitting the two closing `</g>`
     * tags in FLTK's own fixed textual order rather than strict
     * innermost-first nesting order -- harmless, since neither `<g>`
     * carries a distinguishing id for a parser to mismatch).
     */
    override void drawImage(const(ubyte)* buf, int x, int y, int w, int h, int d, int l)
    {
        if (w <= 0 || h <= 0 || buf is null) return;

        int ad = d < 0 ? -d : d;
        if (d < 0)
        {
            file_.writef("<g transform=\"translate(%d,%d) scale(-1,1)\">\n", x, y);
            buf -= (w - 1) * ad;
            x = -w;
            y = 0;
        }
        int al = l == 0 ? w * ad : (l < 0 ? -l : l);
        if (l < 0)
        {
            file_.writef("<g transform=\"translate(%d,%d) scale(1,-1)\">\n", x, y);
            buf -= (h - 1) * al;
            x = 0;
            y = -h;
        }

        emitPngImage(buf, x, y, w, h, ad, al, w, h);

        if (d < 0) file_.writef("</g>\n");
        if (l < 0) file_.writef("</g>\n");
    }

    /**
     * Draws a 1-bit bitmap as an embedded base64-PNG `<image>` element,
     * the current `color()` showing through set bits, fully transparent
     * elsewhere. Ported from `Fl_SVG_Graphics_Driver::draw_bitmap()`:
     * the whole bitmap at `(x - cx, y - cy)`, one unit per pixel,
     * clipped to `(x, y, w, h)`, as on screen.
     *
     * Bit order matches `fl.bitmap.Bitmap.array` directly (bit 0 =
     * leftmost pixel, LSB-first) -- no reversal needed here, unlike
     * `PostscriptGraphicsDriver.drawBitmap()`'s `swapByte()` (PostScript
     * `imagemask` wants MSB-first; PNG's own row-major byte order has no
     * such requirement).
     */
    override void drawBitmap(const(ubyte)* bits, int dataW, int dataH, int x, int y, int w, int h, int cx, int cy)
    {
        if (dataW <= 0 || dataH <= 0 || bits is null) return;

        auto rgba = new ubyte[dataW * dataH * 4];
        int rowBytes = (dataW + 7) / 8;
        foreach (row; 0 .. dataH)
        {
            const(ubyte)* p = bits + row * rowBytes;
            foreach (byteIdx; 0 .. rowBytes)
            {
                ubyte q = p[byteIdx];
                int last = dataW - 8 * byteIdx;
                if (last > 8) last = 8;
                foreach (k; 0 .. last)
                {
                    if (q & 1)
                    {
                        size_t off = (cast(size_t) row * dataW + byteIdx * 8 + k) * 4;
                        rgba[off] = r_;
                        rgba[off + 1] = g_;
                        rgba[off + 2] = b_;
                        rgba[off + 3] = 255;
                    }
                    q >>= 1;
                }
            }
        }

        import fl.draw : pushClip, popClip;

        pushClip(x, y, w, h);
        emitPngImage(rgba.ptr, x - cx, y - cy, dataW, dataH, 4, dataW * 4, dataW, dataH);
        popClip();
    }

    /// `dataW` x `dataH` pixels in an `<image>` element sized to the
    /// `w` x `h` unit box.
    override void drawImageScaled(const(ubyte)* buf, int dataW, int dataH, int d, int l, int x, int y, int w, int h)
    {
        if (dataW <= 0 || dataH <= 0 || w <= 0 || h <= 0 || buf is null) return;
        emitPngImage(buf, x, y, dataW, dataH, d, l == 0 ? dataW * d : l, w, h);
    }

    /// Shared by `drawImage()`/`drawBitmap()` above: PNG-encodes
    /// `(w,h,d,l)`-shaped pixel data (`fl.png_image.encodePngBytes()`)
    /// and base64-encodes the result (`std.base64.Base64`, a cleaner
    /// choice than transliterating FLTK's own custom streaming
    /// `to_base64()`/`write_by_3()` pair -- this port already holds the
    /// whole PNG in memory by this point, so there's no libpng write
    /// callback to stream through and nothing FLTK's streaming
    /// design was solving here) into a `data:image/png;base64,...`
    /// `<image>` element, matching FLTK's own 80-column line
    /// wrapping (`to_base64()`'s `lline >= 80` check) purely for the
    /// output file's own readability -- not semantically required.
    private void emitPngImage(const(ubyte)* buf, int x, int y, int w, int h, int d, int l, int boxW, int boxH)
    {
        import fl.png_image : encodePngBytes;
        import std.base64 : Base64;

        size_t needed = cast(size_t)(h - 1) * l + w * d;
        auto pngBytes = encodePngBytes(buf[0 .. needed], w, h, d, l);
        string b64 = Base64.encode(pngBytes);

        file_.writef("<image x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" preserveAspectRatio=\"none\" href=\"data:image/png;base64,\n",
            x, y, boxW, boxH);
        for (size_t i = 0; i < b64.length; i += 80)
            file_.writef("%s\n", b64[i .. (i + 80 < b64.length ? i + 80 : b64.length)]);
        file_.writef("\"/>\n");
    }
}

/**
 * Ported from `Fl_SVG_File_Surface` (`FL/Fl_SVG_File_Surface.H`) --
 * see this module's own top comment for what's cut relative to
 * FLTK. Usage mirrors FLTK's own documented example, e.g.:
 * ---
 * auto f = File("out.svg", "w");
 * auto surf = new SvgFileSurface(200, 150, f);
 * SurfaceDevice.pushCurrent(surf);
 * fl_color(red);
 * fl_rectf(10, 10, 60, 40);
 * SurfaceDevice.popCurrent();
 * surf.close(); // the .svg file isn't complete until this runs
 * ---
 */
class SvgFileSurface : WidgetSurface
{
    private int width_, height_;
    private SvgGraphicsDriver svgDriver_;
    private bool closed_;

    /// Ported from `Fl_SVG_File_Surface(int, int, FILE*, int
    /// (*)(FILE*))` -- the `closef` custom-close-function parameter
    /// isn't ported (no caller needs it; `close()`/`~this()` always
    /// `File.close()` the file directly, matching what FLTK's own
    /// default -- `closef == NULL` -- already does). Writes the SVG
    /// header immediately, matching FLTK.
    this(int w, int h, File f)
    {
        auto driver = new SvgGraphicsDriver(f);
        super(driver);
        svgDriver_ = driver;
        width_ = w;
        height_ = h;
        f.writef("<?xml version=\"1.0\" encoding=\"utf-8\" standalone=\"no\"?>\n"
                ~ "<!DOCTYPE svg PUBLIC \"-//W3C//DTD SVG 1.1//EN\" \n"
                ~ "\"http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd\">\n"
                ~ "<svg width=\"%dpx\" height=\"%dpx\" viewBox=\"0 0 %d %d\"\n"
                ~ "xmlns=\"http://www.w3.org/2000/svg\" version=\"1.1\">\n",
            w, h, w, h);
        f.writef("<g transform=\"translate(0,0)\">\n");
    }

    /// Ported from `~Fl_SVG_File_Surface()`: `if (driver()) close();`.
    ~this()
    {
        import core.memory : GC;

        // close() writes through the driver, another GC object, which the
        // collector may have finalized first (see CONVENTIONS.md)
        if (GC.inFinalizer()) return;
        if (!closed_) close();
    }

    /// The underlying file. Ported from `Fl_SVG_File_Surface::file()`.
    File file() { return svgDriver_.file(); }

    /// Ported from `Fl_SVG_File_Surface::close()`. Closes the one
    /// `<g>` wrapper this port's constructor opened (see this module's
    /// own top comment on why there's only one, not FLTK's nested
    /// pair) and the outer `<svg>`, then closes the file. Safe to call
    /// more than once (matches `~this()`'s own guard).
    int close()
    {
        if (closed_) return 0;
        closed_ = true;
        auto f = svgDriver_.file();
        f.writef("</g></svg>\n");
        f.close();
        return 0;
    }

    /// Ported from `Fl_SVG_File_Surface::translate(int, int)`: opens a
    /// fresh `<g transform="translate(...)">` wrapper -- SVG has no
    /// mutable "current origin" to update in place, so a coordinate
    /// shift becomes a new nested group instead, closed again by
    /// `untranslate()`.
    protected override void translate(int x, int y)
    {
        svgDriver_.file().writef("<g transform=\"translate(%d,%d) \">\n", x, y);
    }

    /// Ported from `Fl_SVG_File_Surface::untranslate()` -- closes the
    /// `<g>` `translate()` opened.
    protected override void untranslate()
    {
        svgDriver_.file().writef("</g>\n");
    }

    /// Ported from `Fl_SVG_File_Surface::origin(int, int)`: closes the
    /// current `<g>` wrapper and opens a new one at the new origin
    /// (same "new nested group, not a mutable offset" reasoning as
    /// `translate()` above), then updates the inherited bookkeeping.
    override void origin(int x, int y)
    {
        svgDriver_.file().writef("</g><g transform=\"translate(%d,%d) \">\n", x, y);
        super.origin(x, y);
    }

    /// Ported from `Fl_SVG_File_Surface::printable_rect()` -- always
    /// succeeds with the surface's own full size, unlike
    /// `WidgetSurface`'s always-failing base.
    override int printableRect(out int w, out int h) const
    {
        w = width_;
        h = height_;
        return 0;
    }
}

unittest
{
    import fl.image_surface : SurfaceDevice;
    import fl.enumerations : red, blue, black, green;
    import graphicsDriver = fl.graphics_driver;
    import std.file : tempDir, exists, remove, readText;
    import std.path : buildPath;
    import std.uuid : randomUUID;
    import std.algorithm : canFind;

    auto path = buildPath(tempDir(), "fldtk-svg-test-" ~ randomUUID().toString() ~ ".svg");
    scope (exit) if (exists(path)) remove(path);

    {
        auto f = File(path, "w");
        auto surf = new SvgFileSurface(200, 150, f);
        // the driver drawing for the display: none on Linux without Cairo,
        // the GDI or Quartz driver once the display is open
        auto before = graphicsDriver.currentDriver;
        SurfaceDevice.pushCurrent(surf);
        assert(graphicsDriver.currentDriver !is null);

        fldraw.fl_color(red);
        fldraw.fl_rectf(10, 10, 60, 40);
        fldraw.fl_color(blue);
        fldraw.fl_rect(80, 10, 60, 40);
        fldraw.fl_color(black);
        fldraw.fl_line(10, 70, 190, 70);
        fldraw.fl_color(green);
        fldraw.fl_polygon(10, 100, 40, 140, 10, 140);

        SurfaceDevice.popCurrent();
        assert(graphicsDriver.currentDriver is before); // back to the display's

        surf.close();
    }

    assert(exists(path));
    auto text = readText(path);
    assert(text.canFind("<svg"));
    assert(text.canFind("<rect x=\"10\" y=\"10\" width=\"60\" height=\"40\" fill=\"rgb(255,0,0)\""));
    assert(text.canFind("stroke=\"rgb(0,0,255)\""));
    assert(text.canFind("<rect x=\"80.5\" y=\"10.5\" width=\"59\" height=\"39\" fill=\"none\""));
    assert(text.canFind("<line x1=\"10.5\" y1=\"70.5\" x2=\"190.5\" y2=\"70.5\""));
    assert(text.canFind("<path d=\"M 10 100"));
    assert(text.canFind("</svg>"));
}

unittest
{
    // Exercises line_style,
    // clipping, arc/pie, the vertex-path end_*() family (via
    // fl_begin_*()/vertex()/fl_end_*()), and plain text.
    import fl.image_surface : SurfaceDevice;
    import fl.enumerations : black, red, helvetica, lineDash;
    import graphicsDriver = fl.graphics_driver;
    import std.file : tempDir, exists, remove, readText;
    import std.path : buildPath;
    import std.uuid : randomUUID;
    import std.algorithm : canFind;

    auto path = buildPath(tempDir(), "fldtk-svg-test2-" ~ randomUUID().toString() ~ ".svg");
    scope (exit) if (exists(path)) remove(path);

    {
        auto f = File(path, "w");
        auto surf = new SvgFileSurface(200, 200, f);
        SurfaceDevice.pushCurrent(surf);

        fldraw.fl_color(black);
        fldraw.lineStyle(lineDash, 2);
        fldraw.fl_line(0, 0, 50, 0);
        fldraw.lineStyle(0); // back to solid, matching fl_line_style()'s own "caller restores" contract

        fldraw.pushClip(0, 0, 100, 100);
        fldraw.popClip();

        fldraw.fl_color(red);
        fldraw.fl_arc(10, 10, 40, 40, 0, 90);
        fldraw.fl_pie(60, 10, 40, 40, 0, 360);

        fldraw.beginPolygon();
        fldraw.vertex(20, 80);
        fldraw.vertex(60, 80);
        fldraw.vertex(40, 110);
        fldraw.endPolygon();

        fldraw.beginLine();
        fldraw.vertex(0, 150);
        fldraw.vertex(50, 150);
        fldraw.vertex(50, 190);
        fldraw.endLine();

        fldraw.fl_font(helvetica, 14);
        fldraw.fl_draw("Hi", 100, 150);

        SurfaceDevice.popCurrent();
        surf.close();
    }

    auto text = readText(path);
    assert(text.canFind("stroke-dasharray:6.000,2.000")); // lineDash at width 2, flat caps, in fl_line()'s CSS `style="..."` form
    assert(text.canFind("<clipPath id=\"FLclip0\">"));
    assert(text.canFind("<g clip-path=\"url(#FLclip0)\">"));
    assert(text.canFind("A 0.5,0.5 0")); // the outline arc() path
    assert(text.canFind("<circle cx=\"0\" cy=\"0\" r=\"0.5\"")); // the full-circle pie()
    assert(text.canFind("<path d=\"M 20 80 L 60 80 L 40 110 z\" fill=\"rgb(255,0,0)\""));
    assert(text.canFind("<line x1=\"0\" y1=\"0\" x2=\"50\" y2=\"0\"")); // width 2: no half-pixel offset
    assert(text.canFind("<path d=\"M 0.5 150.5 L 50.5 150.5 L 50.5 190.5\""));
    assert(text.canFind("<text x=\"100\" y=\"150\" font-family=\"Helvetica\""));
    assert(text.canFind(">Hi</text>"));
}

unittest
{
    // drawImage()/drawBitmap() via a real RGBImage.draw()/
    // Bitmap.draw(), the same real call path a live widget with an
    // image label would use -- mirrors fl.postscript's own equivalent
    // unittest.
    import fl.image : RGBImage;
    import fl.bitmap : Bitmap;
    import fl.image_surface : SurfaceDevice;
    import fl.enumerations : red;
    import fl.png_image : PngImage;
    import std.file : tempDir, exists, remove, readText;
    import std.path : buildPath;
    import std.uuid : randomUUID;
    import std.algorithm : canFind, countUntil, count;
    import std.base64 : Base64;
    import std.array : replace;

    auto path = buildPath(tempDir(), "fldtk-svg-image-test-" ~ randomUUID().toString() ~ ".svg");
    scope (exit) if (exists(path)) remove(path);

    {
        auto f = File(path, "w");
        auto surf = new SvgFileSurface(100, 100, f);
        SurfaceDevice.pushCurrent(surf);

        // A 2x2 RGB image -- exercises the drawImage() path.
        ubyte[] rgb = [255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 0];
        auto img = new RGBImage(rgb, 2, 2, 3);
        img.draw(10, 10, 2, 2);

        // An 8x8 1-bit bitmap (checkerboard) -- exercises the
        // drawBitmap() path, in the current color().
        fldraw.fl_color(red);
        ubyte[] bits = [0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA];
        auto bm = new Bitmap(bits, 8, 8);
        bm.draw(30, 30, 8, 8);

        SurfaceDevice.popCurrent();
        surf.close();
    }

    auto text = readText(path);
    assert(text.canFind("href=\"data:image/png;base64,"));
    // Exactly two embedded images (the RGB image and the bitmap).
    assert(text.count("href=\"data:image/png;base64,") == 2);

    // Decode the first embedded PNG back and confirm it round-trips.
    string marker = "data:image/png;base64,";
    auto afterMarker = text[text.countUntil(marker) + marker.length .. $];
    string b64 = afterMarker[0 .. afterMarker.countUntil("\"/>")].replace("\n", "");
    auto pngBytes = Base64.decode(b64);
    auto decoded = new PngImage("roundtrip", pngBytes);
    assert(!decoded.fail());
    assert(decoded.w() == 2 && decoded.h() == 2 && decoded.d() == 3);
    assert(decoded.array[0 .. 3] == [255, 0, 0]); // red
    assert(decoded.array[3 .. 6] == [0, 255, 0]); // green
    assert(decoded.array[6 .. 9] == [0, 0, 255]); // blue
    assert(decoded.array[9 .. 12] == [255, 255, 0]); // yellow
}

unittest
{
    // An image drawn smaller than its pixel size keeps its own pixels:
    // an 8x8 PNG in a 4x4 <image> box.
    import fl.image : RGBImage;
    import fl.image_surface : SurfaceDevice;
    import std.file : tempDir, exists, remove, readText;
    import std.path : buildPath;
    import std.uuid : randomUUID;
    import std.algorithm : canFind;
    import std.base64 : Base64;
    import std.string : indexOf;
    import std.array : replace;

    auto path = buildPath(tempDir(), "fldtk-svg-native-test-" ~ randomUUID().toString() ~ ".svg");
    scope (exit) if (exists(path)) remove(path);

    {
        auto f = File(path, "w");
        auto surf = new SvgFileSurface(100, 100, f);
        SurfaceDevice.pushCurrent(surf);
        auto img = new RGBImage(new ubyte[8 * 8 * 3], 8, 8, 3);
        img.scale(4, 4, false, false);
        img.draw(10, 10);
        SurfaceDevice.popCurrent();
        surf.close();
    }

    auto text = readText(path);
    assert(text.canFind(`<image x="10" y="10" width="4" height="4" preserveAspectRatio="none"`));
    // The PNG's IHDR holds its pixel size: 8 x 8.
    auto start = text.indexOf("base64,") + 7;
    auto b64 = text[start .. text.indexOf('"', start)].replace("\n", "");
    auto png = Base64.decode(b64);
    assert(png[16 .. 24] == [0, 0, 0, 8, 0, 0, 0, 8]);
}
