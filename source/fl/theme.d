/**
 * The box primitive behind themes: one rounded rectangle, drawn from a
 * small block of numbers and colours (`BoxParams`) and the theme-wide
 * settings in `Theme` (light angle, shadow blur, focus ring, background
 * and selection colours). THEMING-ROADMAP.md describes the primitive and
 * its parameters.
 *
 * `renderBox()` draws a box into a `ThemeTile`: drop shadow, face
 * gradient, highlight and shadow edges, border and focus ring, each
 * computed per device pixel from the signed distance (SDF) to the
 * shape, so every edge is antialiased and sharp at any scale. The box's
 * edges are snapped to device pixels the way `fl.draw` places widget
 * edges, so a box drawn over a widget's area covers exactly that area.
 * `renderLine()` and `renderDot()` draw marks (check marks, chevrons,
 * radio dots) the same way.
 *
 * A tile holds premultiplied RGBA. It starts transparent, so a box can
 * be drawn without knowing what lies behind it; `ThemeTile.draw()` puts
 * it on screen through `fl.draw`'s image drawing, which blends it over
 * what is there on every platform (`AlphaBlend()` with GDI, RENDER on
 * the X server with Xlib, Cairo's own compositing on Wayland and with
 * `FLDTK_GRAPHICS=cairo`). A tile filled with an opaque colour
 * first is drawn as plain RGB.
 *
 * `drawThemedBox()` is the one-call form: it renders the box into a
 * tile sized to the box plus its shadow and focus ring, keeps the
 * pixels in a cache keyed by everything that decides them, and draws
 * the tile. A box of the same size, state and parameters is rendered
 * once.
 *
 * A theme in use (`theme("modern")`, `-theme dark`, `FLDTK_THEME`, or
 * `theme(t)` with a program's own `Theme`) puts its colours into the
 * colour table and its drawing functions on the up, down, thin, round
 * and oval boxes and frames, so every widget drawing those boxtypes takes
 * the theme's look. `Widget.drawBox()` tells the drawing function which
 * widget it draws for (`fl.draw.boxContext()`), and from that it picks
 * the part (button, field or frame) and the state: disabled, pressed,
 * hover (the widget under the pointer, `fl.core.belowmouse()`, which
 * redraws on entering and leaving), and the focus ring. A colour the
 * program set on a widget replaces the theme's face colour.
 * A box fills its widget's area; its shadow and focus ring reach beyond
 * it, and it is blended over what is behind it, so a redraw of the
 * widget redraws that part of the window (`redrawBehindMargin()`) and
 * whatever is behind it is drawn first. The built-in themes are `themeNames`; the user's own are in
 * `theme.prefs` (`loadTheme()`, `saveTheme()`).
 */
module fl.theme;

import fl.enumerations : Boxtype, Color, Font, fl_down, helvetica, helveticaBold, helveticaBoldItalic,
    helveticaItalic;
import fldraw = fl.draw;
import fl.core : currentScale;
import fl.widget : Widget;
import fl.preferences : Preferences, rootCoreSystemL, rootCoreUserL, rootUserL;
import std.conv : to;
import std.traits : EnumMembers, Unqual;
import std.algorithm : clamp, max, min, swap;
import std.math : PI, abs, ceil, cos, floor, isNaN, sin, sqrt;

// ---------------------------------------------------------------------
// Colours
// ---------------------------------------------------------------------

/// A colour with channels from 0 to 1.
struct Rgb { double r = 0, g = 0, b = 0; }

private immutable Rgb white = Rgb(1, 1, 1);
private immutable Rgb black = Rgb(0, 0, 0);

/**
 * Theme colours are `uint`s: 0xRRGGBB for an opaque colour, the way
 * colours are usually written. The top byte holds how transparent the
 * colour is (0 opaque, 255 invisible); `rgba()` makes such a colour and
 * `alphaOf()` reads its opacity. In `theme.prefs` a colour is `#rrggbb`,
 * or `#rrggbbaa` with its opacity as the last two digits (`ff` opaque).
 * Transparency applies to what the theme draws itself: the faces,
 * borders and focus ring. The window background, text and selection
 * colours go into the colour table and are drawn opaque.
 */
uint rgba(uint rgb, double alpha)
{
    return (cast(uint)(255 - toByte(alpha)) << 24) | (rgb & 0xffffff);
}

/// The opacity of theme colour `c`, from 0 (invisible) to 1 (opaque).
double alphaOf(uint c)
{
    return (255 - (c >> 24)) / 255.0;
}

/// 0xRRGGBB to Rgb; a colour's transparency (`rgba()`) is left out.
Rgb rgb(uint hex)
{
    return Rgb(((hex >> 16) & 0xff) / 255.0, ((hex >> 8) & 0xff) / 255.0, (hex & 0xff) / 255.0);
}

/// The colour `t` of the way from `a` to `b`.
Rgb mix(Rgb a, Rgb b, double t)
{
    return Rgb(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t);
}

private ubyte toByte(double v) { return cast(ubyte) clamp(cast(int)(v * 255 + 0.5), 0, 255); }

/// An fldtk Color, for drawing text and lines in a theme colour.
Color toColor(Rgb c) { return fldraw.rgbColor(toByte(c.r), toByte(c.g), toByte(c.b)); }

// ---------------------------------------------------------------------
// The theme
// ---------------------------------------------------------------------

/// How one part draws its box. The names are THEMING-ROADMAP.md's
/// parameter table.
struct BoxParams
{
    uint face;              /// base colour, with its transparency (`rgba()`); the gradient is derived from it
    double radius = 0;      /// corner radius in px
    double relief = 0;      /// 0..1: how far the gradient ends move toward white and black
    double bevel = 0;       /// width of the highlight and shadow edges in px
    double light = 0;       /// 0..1: opacity of the highlight edge
    double dark = 0;        /// 0..1: opacity of the shadow edge
    double press = 0;       /// 0..1: how much the face darkens when pressed
    double hover = 0;       /// -1..1: how much the face lifts toward white under the pointer (negative darkens)
    double drop = 0;        /// drop-shadow offset in px, away from the light
    double dropAlpha = 0;   /// 0..1: drop-shadow opacity
    uint border;            /// outline colour, with its transparency
    double borderWidth = 0; /// outline width in px
    uint hoverBorder;       /// outline colour under the pointer, with its transparency
}

/// The parts of a widget that have a parameter block of their own.
enum BoxPart { button, field, frame }

/// What a box looks like at a given moment. A focus ring is drawn on
/// top of any of them.
enum BoxState { normal, hover, pressed, disabled }

/// Everything that decides the look.
struct Theme
{
    double lightAngle = 0;   /// where the light comes from: 0 top, 90 right, -90 left, ±180 bottom
    double blur = 4;         /// drop-shadow softness in px
    double focusWidth = 2;   /// focus-ring width in px
    double focusSize = 2;    /// focus-ring size relative to the box, in px per side: positive larger, negative smaller
    /// The family of the font widgets draw their labels and text in
    /// when they use the standard one (`helvetica`, plain, bold or
    /// italic), e.g. "Noto Sans"; empty for the system's own. A family
    /// that isn't installed falls back to a similar one. Sizes stay the
    /// widgets' own.
    string fontName;
    /// The colour of labels and text, in that font: on the background
    /// and in every part, so it has to read on all of their faces.
    uint text;
    uint background;         /// window background
    uint selection;          /// selected text and lines, check marks, slider fill
    uint focusColor;         /// focus ring, with its transparency (`rgba()`)
    BoxParams[BoxPart.max + 1] parts;

    /// The unit vector pointing toward the light, in screen
    /// coordinates (y down).
    void lightVector(out double lx, out double ly) const
    {
        double a = lightAngle * PI / 180;
        lx = sin(a);
        ly = -cos(a);
    }

    /// The text colour of block `p` in state `st`: a disabled label
    /// fades toward the background.
    Rgb textColor(BoxState st) const
    {
        Rgb c = rgb(text);
        return st == BoxState.disabled ? mix(c, rgb(background), 0.55) : c;
    }
}

// ---------------------------------------------------------------------
// Tiles: pixels at device resolution
// ---------------------------------------------------------------------

/// `v` window units at `s` device pixels per unit, rounded down the way
/// `fl.draw` places widget edges (its `scaledFloor()`), so a tile and
/// the boxes in it line up with what fldtk draws around them.
private int deviceFloor(double v, double s)
{
    int r = cast(int)(abs(v) * s + 0.001);
    return v >= 0 ? r : -r;
}

/**
 * A rectangle of pixels at device resolution: the area (x, y, w, h), in
 * the window's units, at `scale` device pixels per unit. Shapes are
 * given in window units and land in the tile at their place. Pixels
 * are premultiplied RGBA floats; a new tile is transparent.
 */
struct ThemeTile
{
    int x, y, w, h;    /// the area, in window units
    double scale;      /// device pixels per unit
    int left, top;     /// the area's top-left corner in device pixels
    int pw, ph;        /// size in device pixels
    float[] px;        /// pw * ph premultiplied RGBA pixels, row by row

    this(int x, int y, int w, int h, double scale)
    {
        this.x = x; this.y = y; this.w = w; this.h = h; this.scale = scale;
        left = deviceFloor(x, scale);
        top = deviceFloor(y, scale);
        pw = max(1, deviceFloor(x + w, scale) - left);
        ph = max(1, deviceFloor(y + h, scale) - top);
        px = new float[cast(size_t) pw * ph * 4];
        px[] = 0;
    }

    /// Fills the tile with opaque colour `c`.
    void fill(Rgb c)
    {
        for (size_t k = 0; k < px.length; k += 4)
        {
            px[k] = c.r; px[k + 1] = c.g; px[k + 2] = c.b; px[k + 3] = 1;
        }
    }

    /// Fills each row of the tile with the opaque colour `colorAt`
    /// gives for the row's centre, in window units: for a background
    /// that changes from top to bottom.
    void fillRows(scope Rgb delegate(double y) colorAt)
    {
        foreach (j; 0 .. ph)
        {
            Rgb c = colorAt((top + j + 0.5) / scale);
            foreach (i; 0 .. pw)
            {
                size_t k = (cast(size_t) j * pw + i) * 4;
                px[k] = c.r; px[k + 1] = c.g; px[k + 2] = c.b; px[k + 3] = 1;
            }
        }
    }

    /// Paints colour `c` with opacity `a` over pixel `k` (a pixel index).
    void blend(size_t k, Rgb c, double a)
    {
        if (a <= 0) return;
        if (a > 1) a = 1;
        k *= 4;
        immutable float keep = 1 - a;
        px[k]     = c.r * a + px[k]     * keep;
        px[k + 1] = c.g * a + px[k + 1] * keep;
        px[k + 2] = c.b * a + px[k + 2] * keep;
        px[k + 3] = a + px[k + 3] * keep;
    }

    /// The tile as 8-bit pixels for `fl.draw`: RGB (`d` = 3) when every
    /// pixel is opaque, otherwise RGBA with straight alpha (`d` = 4).
    ubyte[] bytes(out int d) const
    {
        bool opaque = true;
        for (size_t k = 3; k < px.length; k += 4)
            if (px[k] < 1) { opaque = false; break; }
        immutable size_t n = cast(size_t) pw * ph;
        if (opaque)
        {
            d = 3;
            auto b = new ubyte[n * 3];
            foreach (i; 0 .. n)
            {
                b[i * 3]     = toByte(px[i * 4]);
                b[i * 3 + 1] = toByte(px[i * 4 + 1]);
                b[i * 3 + 2] = toByte(px[i * 4 + 2]);
            }
            return b;
        }
        d = 4;
        auto b = new ubyte[n * 4];
        foreach (i; 0 .. n)
        {
            immutable float a = px[i * 4 + 3];
            if (a <= 0) continue; // stays 0, 0, 0, 0
            b[i * 4]     = toByte(px[i * 4] / a);
            b[i * 4 + 1] = toByte(px[i * 4 + 1] / a);
            b[i * 4 + 2] = toByte(px[i * 4 + 2] / a);
            b[i * 4 + 3] = toByte(a);
        }
        return b;
    }

    /// Puts the tile on screen at its place, one device pixel per
    /// pixel, blended over what is there.
    void draw() const
    {
        int d;
        auto b = bytes(d);
        drawPixels(b, pw, ph, d, x, y, w, h);
    }
}

/// The scale a tile for the current drawing surface is rendered at: the
/// screen's, or 4 pixels per unit for a page or an SVG file, whose
/// units aren't screen pixels.
double tileScale()
{
    return fldraw.drawsResolutionIndependent() ? 4 : currentScale();
}

/// Draws `pw` x `ph` pixels of depth `d` over the area (x, y, w, h).
private void drawPixels(const(ubyte)[] b, int pw, int ph, int d, int x, int y, int w, int h)
{
    if (fldraw.drawsResolutionIndependent())
        fldraw.drawImageScaled(b.ptr, pw, ph, d, pw * d, x, y, w, h);
    else
        fldraw.drawImageFixed(b.ptr, pw, ph, pw * d, d, x, y);
}

// ---------------------------------------------------------------------
// Signed distances
// ---------------------------------------------------------------------

/// Distance from (px, py) to a rounded rectangle centred at the origin
/// with half-size (hx, hy) and corner radius r: negative inside.
double sdRoundRect(double px, double py, double hx, double hy, double r)
{
    double qx = abs(px) - hx + r;
    double qy = abs(py) - hy + r;
    double outside = sqrt(max(qx, 0.0) ^^ 2 + max(qy, 0.0) ^^ 2);
    double inside = min(max(qx, qy), 0.0);
    return outside + inside - r;
}

/// Signed distance from (px, py) to an ellipse centred on the origin with
/// half-axes hx and hy, close to exact near its edge.
double sdEllipse(double px, double py, double hx, double hy)
{
    immutable k0 = sqrt((px / hx) ^^ 2 + (py / hy) ^^ 2);
    immutable k1 = sqrt((px / (hx * hx)) ^^ 2 + (py / (hy * hy)) ^^ 2);
    if (k1 < 1e-12) return -min(hx, hy);
    return k0 * (k0 - 1) / k1;
}

/// Distance from (px, py) to the segment (ax, ay)-(bx, by).
double sdSegment(double px, double py, double ax, double ay, double bx, double by)
{
    double dx = bx - ax, dy = by - ay;
    double len2 = dx * dx + dy * dy;
    double t = len2 > 0 ? clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0.0, 1.0) : 0;
    double ex = px - ax - dx * t, ey = py - ay - dy * t;
    return sqrt(ex * ex + ey * ey);
}

/// How much of a pixel at distance d lies inside: one pixel of
/// antialiasing.
double coverage(double d) { return clamp(0.5 - d, 0.0, 1.0); }

private double smooth(double t) { return t * t * (3 - 2 * t); }

// ---------------------------------------------------------------------
// The box primitive
// ---------------------------------------------------------------------

/// The parts of a box that are drawn one after another: the drop
/// shadow under it, its body (face, highlight and shadow edges,
/// border) and the focus ring on top. A box's shadow lies under the
/// boxes beside it (`renderBox()`), and a group's focus rings go on top
/// of all its children (`beginChildRings()`).
enum Layer : ubyte { shadow = 1, body = 2, ring = 4, all = 7 }

/**
 * Draws the box primitive into `t` at (x, y, w, h) in window units:
 * drop shadow, face gradient, highlight edge, shadow edge, border and,
 * with `focus`, a focus ring sized relative to it by the theme. The
 * box's edges are snapped to device pixels. `sunken` draws it concave,
 * as fields are; a pressed box is concave too. `radius` overrides the
 * block's own (pass h / 2 for a circle). `frameOnly` leaves out the
 * face, for a frame around something drawn inside it. `layers` picks
 * which of the box's `Layer`s are drawn. The drop shadow lies under
 * the boxes `beside`, drawn before or after it: it is left out where
 * they cover it. An `oval` box is the ellipse filling (x, y, w, h).
 */
void renderBox(ref ThemeTile t, double x, double y, double w, double h, const ref Theme th,
               const ref BoxParams p, BoxState st, bool focus = false, bool sunken = false,
               double radius = double.nan, bool frameOnly = false, int layers = Layer.all,
               const TileShape[] beside = null, bool oval = false)
{
    immutable s = t.scale;
    // The box in tile pixels, its edges on device pixels.
    immutable double bl = deviceFloor(x, s) - t.left, br = deviceFloor(x + w, s) - t.left;
    immutable double bt = deviceFloor(y, s) - t.top, bb = deviceFloor(y + h, s) - t.top;
    immutable hx = (br - bl) / 2, hy = (bb - bt) / 2;
    if (hx <= 0 || hy <= 0) return;
    immutable cx = bl + hx, cy = bt + hy;
    immutable r = clamp((isNaN(radius) ? p.radius : radius) * s, 0.0, min(hx, hy));
    double lx, ly;
    th.lightVector(lx, ly);
    immutable concave = sunken || st == BoxState.pressed;

    Rgb bg = rgb(th.background);
    Rgb face = rgb(p.face);
    Rgb border = rgb(p.border);
    immutable faceA = alphaOf(p.face);
    double borderA = alphaOf(p.border);
    double relief = p.relief, light = p.light, dark = p.dark;
    final switch (st)
    {
    case BoxState.normal:
        break;
    case BoxState.hover:
        face = p.hover >= 0 ? mix(face, white, p.hover) : mix(face, black, -p.hover);
        border = rgb(p.hoverBorder);
        borderA = alphaOf(p.hoverBorder);
        break;
    case BoxState.pressed:
        face = mix(face, black, p.press);
        break;
    case BoxState.disabled:
        face = mix(face, bg, 0.5);
        border = mix(border, bg, 0.5);
        relief = 0;
        light *= 0.4;
        dark *= 0.4;
        break;
    }

    // Face gradient along the light direction, ends on the corners.
    Rgb lit = mix(face, white, relief), unlit = mix(face, black, relief);
    if (concave) swap(lit, unlit);
    double half = (abs(2 * hx * lx) + abs(2 * hy * ly)) / 2;
    if (half < 1e-6) half = 1;

    // Edges: the shape shifted away from where its band should be.
    immutable bevel = p.bevel * s;
    immutable hlx = (concave ? lx : -lx) * bevel, hly = (concave ? ly : -ly) * bevel;
    immutable edges = bevel > 0;

    immutable drop = p.drop * s, blur = max(th.blur * s, 1.0);
    immutable shadow = (layers & Layer.shadow) && !concave && st != BoxState.disabled
        && p.dropAlpha > 0;
    immutable body = (layers & Layer.body) != 0;
    focus = focus && (layers & Layer.ring);
    immutable sdx = -lx * drop, sdy = -ly * drop;

    immutable bw = p.borderWidth * s;
    immutable fw = th.focusWidth * s, fs = th.focusSize * s;
    immutable ring = rgb(th.focusColor), ringA = alphaOf(th.focusColor);

    // Only the pixels the box can reach.
    double reach = 1 + max(shadow ? abs(drop) + blur : 0, focus ? max(fs + fw, 0.0) : 0);
    int i0 = max(0, cast(int) floor(cx - hx - reach)), i1 = min(t.pw, cast(int)(cx + hx + reach) + 1);
    int j0 = max(0, cast(int) floor(cy - hy - reach)), j1 = min(t.ph, cast(int)(cy + hy + reach) + 1);

    foreach (j; j0 .. j1)
        foreach (i; i0 .. i1)
        {
            immutable size_t k = cast(size_t) j * t.pw + i;
            immutable px = i + 0.5 - cx, py = j + 0.5 - cy;
            double shape(double qx, double qy)
            {
                return oval ? sdEllipse(qx, qy, hx, hy) : sdRoundRect(qx, qy, hx, hy, r);
            }
            immutable d = shape(px, py);
            immutable cov = coverage(d);

            // The shadow lies under the box: a see-through face doesn't
            // show it.
            if (shadow)
            {
                double ds = shape(px - sdx, py - sdy);
                double under = 1;
                foreach (ref b; beside)
                {
                    immutable bhx = (b.r - b.l) / 2.0, bhy = (b.b - b.t) / 2.0;
                    if (bhx <= 0 || bhy <= 0) continue;
                    immutable brad = clamp(b.radius, 0.0, min(bhx, bhy));
                    under *= 1 - coverage(sdRoundRect(i + 0.5 - b.l - bhx, j + 0.5 - b.t - bhy,
                                                      bhx, bhy, brad)) * b.alpha;
                }
                t.blend(k, black, smooth(clamp(0.5 - ds / blur, 0.0, 1.0)) * p.dropAlpha
                                  * (faceA < 1 ? 1 - cov : 1) * under);
            }

            if (body && cov > 0)
            {
                double g = clamp(0.5 - (px * lx + py * ly) / (2 * half), 0.0, 1.0);
                if (!frameOnly) t.blend(k, mix(lit, unlit, g), cov * faceA);
                if (edges && light > 0)
                    t.blend(k, white, cov * (1 - coverage(shape(px - hlx, py - hly))) * light * faceA);
                if (edges && dark > 0)
                    t.blend(k, black, cov * (1 - coverage(shape(px + hlx, py + hly))) * dark * faceA);
                if (bw > 0)
                    t.blend(k, border, clamp(bw / 2 + 0.5 - abs(d + bw / 2), 0.0, 1.0) * borderA);
            }

            if (focus && fw > 0)
                t.blend(k, ring, clamp(fw / 2 + 0.5 - abs(d - fs - fw / 2), 0.0, 1.0) * ringA);
        }
}

/// Draws a round-capped line of width `lw` from (x0, y0) to (x1, y1),
/// in window units.
void renderLine(ref ThemeTile t, double x0, double y0, double x1, double y1, double lw, Rgb c)
{
    immutable s = t.scale;
    double ax = x0 * s - t.left, ay = y0 * s - t.top, bx = x1 * s - t.left, by = y1 * s - t.top;
    double hw = lw * s / 2;
    int i0 = max(0, cast(int) floor(min(ax, bx) - hw - 1)), i1 = min(t.pw, cast(int)(max(ax, bx) + hw + 2));
    int j0 = max(0, cast(int) floor(min(ay, by) - hw - 1)), j1 = min(t.ph, cast(int)(max(ay, by) + hw + 2));
    foreach (j; j0 .. j1)
        foreach (i; i0 .. i1)
            t.blend(cast(size_t) j * t.pw + i, c, coverage(sdSegment(i + 0.5, j + 0.5, ax, ay, bx, by) - hw));
}

/// Fills a circle of radius `rad` at (x, y), in window units.
void renderDot(ref ThemeTile t, double x, double y, double rad, Rgb c)
{
    renderLine(t, x, y, x, y, rad * 2, c);
}

// ---------------------------------------------------------------------
// Drawing a box, with a cache
// ---------------------------------------------------------------------

/// Everything that decides a cached tile's pixels.
private struct BoxKey
{
    BoxParams p;
    double lightAngle, blur, focusWidth, focusSize;
    uint background, selection, focusColor;
    BoxState st;
    bool focus, sunken, frameOnly, opaque;
    ubyte layers;
    bool oval;
    uint behind;         // the colour filled in first, when opaque
    double radius, scale;
    int pw, ph;          // the tile, in device pixels
    int bl, bt, br, bb;  // the box in it
    TileShape[] beside;  // boxes the shadow lies under

    // By value, `beside` included.
    bool opEquals(const ref BoxKey o) const { return this.tupleof == o.tupleof; }
    size_t toHash() const nothrow @safe
    {
        size_t h;
        foreach (ref f; this.tupleof) h = hashOf(f, h);
        return h;
    }
}

/// A box beside the one drawn, in tile pixels, for `renderBox()`.
struct TileShape
{
    int l, t, r, b;
    double radius;
    double alpha;
}

private struct CachedTile
{
    ubyte[] bytes;
    int d;
}

/// Rendered tiles. When they reach `tileCacheLimit` bytes the cache is
/// emptied and fills again with the tiles in use.
private __gshared CachedTile[BoxKey] tileCache;
private __gshared size_t tileCacheBytes;
private enum size_t tileCacheLimit = 32 * 1024 * 1024;

/// How many rendered tiles the cache holds.
size_t themeTileCacheSize() { return tileCache.length; }

/// Empties the cache of rendered tiles.
void clearThemeTileCache()
{
    tileCache = null;
    tileCacheBytes = 0;
}

/// The space, in window units, a box needs beyond its own edges on
/// each side for its drop shadow and focus ring.
int boxMargin(const ref Theme th, const ref BoxParams p, BoxState st, bool focus, bool sunken)
{
    immutable shadow = !sunken && st != BoxState.pressed && st != BoxState.disabled && p.dropAlpha > 0;
    double reach = max(shadow ? abs(p.drop) + max(th.blur, 1.0) : 0,
                       focus ? max(th.focusSize + th.focusWidth, 0.0) : 0);
    return reach > 0 ? cast(int) ceil(reach) + 1 : 0;
}

/// Draws the area (tx, ty, tw, tileH) with the box (x, y, w, h) in it,
/// rendered once and then taken from the cache. An `opaque` tile is
/// filled with `behind` (0xRRGGBB) first.
private void drawTile(int tx, int ty, int tw, int tileH, int x, int y, int w, int h,
                      const ref Theme th, const ref BoxParams p, BoxState st, bool focus,
                      bool sunken, double radius, bool frameOnly, bool opaque, uint behind,
                      int layers = Layer.all, const BoxShape[] beside = null, bool oval = false)
{
    if (tw <= 0 || tileH <= 0) return;
    immutable s = tileScale();

    BoxKey key;
    key.p = p;
    key.lightAngle = th.lightAngle; key.blur = th.blur;
    key.focusWidth = th.focusWidth; key.focusSize = th.focusSize;
    key.background = th.background; key.selection = th.selection;
    key.focusColor = th.focusColor;
    key.st = st; key.focus = focus; key.sunken = sunken;
    key.frameOnly = frameOnly; key.opaque = opaque; key.behind = opaque ? behind : 0;
    key.layers = cast(ubyte) layers;
    key.oval = oval;
    key.radius = isNaN(radius) ? p.radius : radius;
    key.scale = s;
    immutable left = deviceFloor(tx, s), top = deviceFloor(ty, s);
    key.pw = max(1, deviceFloor(tx + tw, s) - left);
    key.ph = max(1, deviceFloor(ty + tileH, s) - top);
    key.bl = deviceFloor(x, s) - left; key.br = deviceFloor(x + w, s) - left;
    key.bt = deviceFloor(y, s) - top;  key.bb = deviceFloor(y + h, s) - top;
    foreach (b; beside)
        key.beside ~= TileShape(deviceFloor(b.x, s) - left, deviceFloor(b.y, s) - top,
                                deviceFloor(b.x + b.w, s) - left, deviceFloor(b.y + b.h, s) - top,
                                b.radius * s, b.alpha);

    auto hit = key in tileCache;
    if (hit is null)
    {
        auto t = ThemeTile(tx, ty, tw, tileH, s);
        if (opaque) t.fill(rgb(behind));
        if (w > 0 && h > 0)
            renderBox(t, x, y, w, h, th, p, st, focus, sunken, key.radius, frameOnly, layers,
                      key.beside, oval);
        CachedTile c;
        c.bytes = t.bytes(c.d);
        if (tileCacheBytes + c.bytes.length > tileCacheLimit) clearThemeTileCache();
        tileCache[key] = c;
        tileCacheBytes += c.bytes.length;
        hit = key in tileCache;
    }
    drawPixels(hit.bytes, key.pw, key.ph, hit.d, tx, ty, tw, tileH);
}

/**
 * Draws the box primitive at (x, y, w, h), in window units, onto the
 * current drawing surface, blended over what is there; the drop shadow
 * and focus ring reach `boxMargin()` beyond it. The arguments are those
 * of `renderBox()`. The rendered pixels are cached, so drawing the same
 * box again costs one copy to the screen.
 */
void drawThemedBox(int x, int y, int w, int h, const ref Theme th, const ref BoxParams p,
                   BoxState st, bool focus = false, bool sunken = false, double radius = double.nan)
{
    if (w <= 0 || h <= 0) return;
    immutable m = boxMargin(th, p, st, focus, sunken);
    drawTile(x - m, y - m, w + 2 * m, h + 2 * m, x, y, w, h, th, p, st, focus, sunken, radius,
             false, false, 0);
}

// ---------------------------------------------------------------------
// The theme in use
// ---------------------------------------------------------------------

/// The built-in themes, by the names `theme()`, `-theme` and
/// `FLDTK_THEME` take: Classic (grey, square, bevelled), Modern (light,
/// rounded), Dark and Flat (white, outlines only).
immutable string[] themeNames = ["classic", "modern", "dark", "flat"];

/// The built-in theme `name` (one of `themeNames`, lowercase), or
/// `Theme.init` for another name.
Theme builtinTheme(string name)
{
    Theme t;
    t.focusWidth = 2;
    t.focusSize = -3; // inside the box, clear of the border
    switch (name)
    {
    case "classic":
        t.text = 0x000000;
        t.background = 0xc0c0c0; t.selection = 0x000080; t.blur = 1;
        t.focusWidth = 1; t.focusSize = -4;
        t.parts[BoxPart.button] = BoxParams(0xc0c0c0, 0, 0.10, 2, 0.85, 0.50, 0.06, 0.06, 0, 0,
                                            0x404040, 1, 0x404040);
        t.parts[BoxPart.field]  = BoxParams(0xffffff, 0, 0, 2, 0.85, 0.50, 0, 0, 0, 0,
                                            0x404040, 1, 0x404040);
        t.parts[BoxPart.frame]  = BoxParams(0xc0c0c0, 0, 0, 1, 0.85, 0.50, 0, 0, 0, 0,
                                            0x808080, 1, 0x808080);
        break;
    case "modern":
        t.text = 0x1f2328;
        t.background = 0xf3f4f6; t.selection = 0x3b82f6; t.blur = 4;
        t.parts[BoxPart.button] = BoxParams(0xe8eaed, 6, 0.08, 1, 0.80, 0.18, 0.08, 0.04, 1, 0.12,
                                            0xa0a4a8, 1, 0x3b82f6);
        t.parts[BoxPart.field]  = BoxParams(0xffffff, 4, 0, 1, 0, 0.08, 0, 0, 0, 0,
                                            0xa0a4a8, 1, 0x3b82f6);
        t.parts[BoxPart.frame]  = BoxParams(0xfafbfc, 8, 0, 0, 0, 0, 0, 0, 1, 0.06,
                                            0xd0d4d8, 1, 0xd0d4d8);
        break;
    case "dark":
        t.text = 0xe6e6e6;
        t.background = 0x2b2f35; t.selection = 0x5b9cf6; t.blur = 5;
        t.parts[BoxPart.button] = BoxParams(0x3a3f47, 6, 0.12, 1, 0.22, 0.45, 0.15, 0.08, 2, 0.40,
                                            0x1c1f24, 1, 0x5b9cf6);
        t.parts[BoxPart.field]  = BoxParams(0x25292f, 4, 0, 1, 0.10, 0.40, 0, 0, 0, 0,
                                            0x1c1f24, 1, 0x5b9cf6);
        t.parts[BoxPart.frame]  = BoxParams(0x31353c, 8, 0, 0, 0, 0, 0, 0, 2, 0.25,
                                            0x1c1f24, 1, 0x1c1f24);
        break;
    case "flat":
        t.text = 0x202020;
        t.background = 0xffffff; t.selection = 0x3b82f6; t.blur = 4;
        t.parts[BoxPart.button] = BoxParams(0xffffff, 4, 0, 0, 0, 0, 0.10, -0.04, 0, 0,
                                            0xc0c4c8, 1, 0x808890);
        t.parts[BoxPart.field]  = BoxParams(0xffffff, 4, 0, 0, 0, 0, 0, 0, 0, 0,
                                            0xc0c4c8, 1, 0x808890);
        t.parts[BoxPart.frame]  = BoxParams(0xffffff, 4, 0, 0, 0, 0, 0, 0, 0, 0,
                                            0xe0e2e4, 1, 0xe0e2e4);
        break;
    default:
        return Theme.init;
    }
    t.focusColor = t.selection;
    return t;
}

/// Whether `name` (lowercase) is one of `themeNames`.
bool isThemeName(string name)
{
    foreach (n; themeNames)
        if (n == name) return true;
    return false;
}

// ---------------------------------------------------------------------
// Theme files
// ---------------------------------------------------------------------

private __gshared string themeFolder_; // the tests' folder, in place of the user's and system's

/// The `theme.prefs` files: the user's (`~/.config/fldtk/theme.prefs`
/// on Linux), then the system's.
private Preferences[] themeFiles()
{
    if (themeFolder_.length) return [new Preferences(themeFolder_, "fldtk", "theme", rootUserL)];
    version (unittest) return null;
    else return [new Preferences(rootCoreUserL, "fldtk", "theme"),
                 new Preferences(rootCoreSystemL, "fldtk", "theme")];
}

/// Whether `name` can name a theme of the user's: letters, digits,
/// spaces, '-' and '_', starting with a letter or digit, and not a
/// built-in name, "none" or "custom" (in any case).
bool isUserThemeName(string name)
{
    import std.ascii : isAlphaNum;
    import std.uni : toLower;
    if (!name.length || !isAlphaNum(name[0])) return false;
    foreach (c; name)
        if (!isAlphaNum(c) && c != ' ' && c != '-' && c != '_') return false;
    immutable n = name.toLower;
    return n != "none" && n != "custom" && !isThemeName(n);
}

/// The names of the themes in the user's and the system's `theme.prefs`,
/// the user's first, as written there; a name in both is listed once.
string[] userThemeNames()
{
    import std.uni : icmp;
    string[] names;
    foreach (f; themeFiles())
        foreach (i; 0 .. f.groups())
        {
            string n = f.group(i);
            if (!isUserThemeName(n)) continue;
            bool seen;
            foreach (m; names)
                if (icmp(m, n) == 0) seen = true;
            if (!seen) names ~= n;
        }
    return names;
}

// Finds theme `name` (any case): a built-in one, else a group of the
// user's or the system's theme.prefs. `found` is its name as written.
private bool findTheme(string name, out Theme t, out string found)
{
    import std.uni : icmp, toLower;
    immutable n = name.toLower;
    if (isThemeName(n))
    {
        t = builtinTheme(n);
        found = n;
        return true;
    }
    if (!isUserThemeName(name)) return false;
    foreach (f; themeFiles())
        foreach (i; 0 .. f.groups())
            if (icmp(f.group(i), name) == 0)
            {
                found = f.group(i);
                t = builtinTheme("modern");
                auto g = new Preferences(f, found);
                readFields(g, t);
                // A theme without a ring colour rings in its selection colour.
                if (!g.entryExists("focusColor")) t.focusColor = t.selection;
                foreach (part; [EnumMembers!BoxPart])
                    readFields(new Preferences(g, part.to!string), t.parts[part]);
                return true;
            }
    return false;
}

/**
 * Reads theme `name` (any case) into `t`: one of `themeNames`, or a
 * theme in the user's `theme.prefs` (`~/.config/fldtk/theme.prefs` on
 * Linux) or the system's. Returns false for a name found in neither.
 *
 * In `theme.prefs` a theme is a group named after it, with its
 * settings as keys named like the fields of `Theme`, and a group per
 * part (`button`, `field`, `frame`) with the fields of `BoxParams`.
 * Colours are written `#rrggbb`, or `#rrggbbaa` for one that lets
 * what is behind it show through (`rgba()`). A key left out takes the
 * Modern theme's value, except `focusColor`, which takes the theme's
 * `selection`:
 * ---
 * [./ocean]
 * background:#eef3f7
 * selection:#1f7ae0
 * fontName:Noto Sans
 *
 * [./ocean/button]
 * face:#e3ebf2
 * radius:10
 * ---
 */
bool loadTheme(string name, out Theme t)
{
    string found;
    return findTheme(name, t, found);
}

/// Writes `t` to the user's `theme.prefs` as theme `name`, replacing a
/// theme of that name (in any case). Returns false, writing nothing,
/// when `name` is not a valid name (`isUserThemeName()`), and false
/// when the file cannot be written.
bool saveTheme(string name, const Theme t)
{
    import std.uni : icmp;
    if (!isUserThemeName(name)) return false;
    auto files = themeFiles();
    if (!files.length) return false;
    auto f = files[0];
    foreach_reverse (i; 0 .. f.groups())
        if (icmp(f.group(i), name) == 0) f.deleteGroup(f.group(i));
    auto g = new Preferences(f, name);
    writeFields(g, t);
    foreach (part; [EnumMembers!BoxPart])
        writeFields(new Preferences(g, part.to!string), t.parts[part]);
    return f.flush() == 0;
}

// Reads the numbers, colours and names of struct `s` (a Theme or
// BoxParams) from the keys of group `g` named like its fields; a missing
// or unreadable key leaves the field as it is. Every uint is a colour.
private void readFields(S)(Preferences g, ref S s)
{
    import std.string : strip;
    static foreach (m; __traits(allMembers, S))
    {{
        static if (is(typeof(__traits(getMember, s, m)) T) && !is(T == function)
                   && __traits(compiles, __traits(getMember, s, m) = T.init))
        {
            string v;
            if (g.entryExists(m))
            {
                g.get(m, v, null);
                v = v.strip;
                static if (is(T == uint))
                {
                    if (v.length && v[0] == '#') v = v[1 .. $];
                    if (v.length == 6 || v.length == 8)
                    {
                        try
                        {
                            immutable c = v[0 .. 6].to!uint(16);
                            __traits(getMember, s, m) = v.length == 8
                                ? rgba(c, v[6 .. 8].to!uint(16) / 255.0) : c;
                        }
                        catch (Exception) {}
                    }
                }
                else static if (is(T == double) || is(T == int))
                {
                    try __traits(getMember, s, m) = v.to!T;
                    catch (Exception) {}
                }
                else static if (is(T == string)) __traits(getMember, s, m) = v;
            }
        }
    }}
}

// Writes the numbers, colours and names of struct `s` as keys of group `g`.
private void writeFields(S)(Preferences g, const ref S s)
{
    import std.format : format;
    static foreach (m; __traits(allMembers, S))
    {{
        static if (is(typeof(__traits(getMember, s, m)) T0) && !is(T0 == function))
        {
            alias T = Unqual!T0;
            static if (is(T == uint))
            {
                immutable c = __traits(getMember, s, m);
                g.set(m, alphaOf(c) < 1 ? format("#%06x%02x", c & 0xffffff, toByte(alphaOf(c)))
                                        : format("#%06x", c));
            }
            else static if (is(T == double)) g.set(m, __traits(getMember, s, m));
            else static if (is(T == int)) g.set(m, __traits(getMember, s, m));
            else static if (is(T == string)) g.set(m, __traits(getMember, s, m));
        }
    }}
}

// ---------------------------------------------------------------------
// The chosen theme
// ---------------------------------------------------------------------

private __gshared Theme current_;   // the theme drawing now
private __gshared Theme wanted_;    // the theme chosen, drawn once applied
private __gshared bool active_;     // its colours and boxtypes are in place
private __gshared string name_;     // the theme chosen: its name, "custom", or null
private __gshared bool chosen_;     // chosen by the program (theme(), -theme)

/// Whether widgets draw the extras of FLTK scheme `name` (a gtk+ divider
/// next to a choice's arrow, a plastic light button's light): that scheme
/// is set and no theme is in use. A theme draws its own look over any
/// scheme.
package(fl) bool schemeLook(string name)
{
    import fl.core : isScheme;
    return !active_ && isScheme(name);
}

/// Whether a theme draws the boxes.
bool themeActive() { return active_; }

/// The theme in use; `Theme.init` when none is.
Theme currentTheme() { return active_ ? current_ : Theme.init; }

/// The name of the theme in use: one of `themeNames`, the name of a
/// theme in `theme.prefs` as written there, "custom" for a program's
/// own `Theme`, or `null` for none (the scheme's look).
string themeName() { return name_; }

/**
 * Makes theme `name` (any case) the look of every window: a built-in
 * one (`themeNames`) or one from `theme.prefs` (see `loadTheme()`). It
 * draws the boxes and sets the window background, field, text and
 * selection colours. "none" or an empty name takes the theme away, back
 * to the scheme's look. Returns false, and changes nothing, for a name
 * it doesn't find. A theme is drawn in place of the scheme
 * (`fl.core.scheme()`), which comes back when the theme goes. A program
 * calls it before showing its first window, or later to restyle the
 * windows on screen; the user's own theme and scheme settings no
 * longer apply once a program has chosen.
 */
bool theme(string name)
{
    import std.uni : toLower;
    import fl.core : reloadScheme;
    Theme t;
    string found;
    if (name.length && name.toLower != "none" && !findTheme(name, t, found)) return false;
    chosen_ = true;
    wanted_ = t;
    name_ = found.length ? found : null;
    reloadScheme();
    return true;
}

/// Makes `t`, a program's own theme, the look of every window, as
/// `theme(name)` does for a built-in one; `themeName()` then returns
/// "custom".
void theme(const Theme t)
{
    import fl.core : reloadScheme;
    wanted_ = t;
    chosen_ = true;
    name_ = "custom";
    reloadScheme();
}

/// Whether the program chose a theme (`theme()`, or `-theme` on the
/// command line).
package(fl) bool themeChosen() { return chosen_; }

/// Whether a theme should draw: `fl.core.reloadScheme()` asks.
package(fl) bool themeWanted() { return name_.length != 0; }

/// Applies the user's theme (the `Theme` startup setting: the
/// `FLDTK_THEME` environment variable, then the user's and the system's
/// value, as `fldtk-options` writes them). Returns whether there was
/// one. Called by `fl.core.applySystemScheme()` when the program chose
/// neither a scheme nor a theme.
package(fl) bool applySystemTheme()
{
    import fl.core : reloadScheme, startupSetting;
    Theme t;
    string found;
    if (!findTheme(startupSetting("FLDTK_THEME", "Theme"), t, found)) return false;
    wanted_ = t;
    name_ = found;
    reloadScheme();
    return true;
}

/// Back to no theme and nothing chosen, for `fl.core.resetForTest()`.
package(fl) void resetTheme()
{
    removeTheme();
    wanted_ = Theme.init;
    name_ = null;
    chosen_ = false;
}

/// The colour table as it was before a theme set its colours.
private __gshared ubyte[3][256] savedColors_;

/// The four standard faces a theme's font replaces: plain, bold, italic,
/// bold italic.
private immutable Font[4] themedFaces = [helvetica, helveticaBold, helveticaItalic, helveticaBoldItalic];

/// Their names as they were before a theme renamed them (null: built in).
private __gshared string[4] savedFonts_;
private __gshared bool fontsRenamed_;

// Gives the standard faces the theme's font, or back the names they had.
private void applyThemeFont(string family)
{
    import fl.draw : fontRename, restoreFont, setFont;
    if (!fontsRenamed_ && family.length)
    {
        foreach (i, f; themedFaces) savedFonts_[i] = fontRename(f);
        fontsRenamed_ = true;
    }
    if (!fontsRenamed_) return;
    if (family.length)
        foreach (i, f; themedFaces) setFont(f, " BIP"[i] ~ family);
    else
    {
        foreach (i, f; themedFaces) restoreFont(f, savedFonts_[i]);
        fontsRenamed_ = false;
    }
}

/// Puts the chosen theme in place: its colours into the colour table,
/// its font on the standard faces, and its drawing functions on the
/// standard up, down, thin, round and oval boxes and frames. Called by `fl.core.reloadScheme()`.
package(fl) void applyTheme()
{
    import fl.core : background, background2, foreground, getColor, setBoxtype, setColor;
    import fl.enumerations : Boxtype, selectionColor;

    if (!active_)
        foreach (i; 0 .. 256)
            getColor(cast(Color) i, savedColors_[i][0], savedColors_[i][1], savedColors_[i][2]);
    const t = wanted_;
    current_ = t;
    active_ = true;
    clearThemeTileCache();

    static ubyte r(uint c) { return cast(ubyte)(c >> 16); }
    static ubyte g(uint c) { return cast(ubyte)(c >> 8); }
    static ubyte b(uint c) { return cast(ubyte) c; }
    background(r(t.background), g(t.background), b(t.background));
    immutable field = t.parts[BoxPart.field].face;
    background2(r(field), g(field), b(field));
    foreground(r(t.text), g(t.text), b(t.text));
    setColor(selectionColor, r(t.selection), g(t.selection), b(t.selection));
    applyThemeFont(t.fontName);

    foreach (bt; [Boxtype.upBox, Boxtype.downBox, Boxtype.thinUpBox, Boxtype.thinDownBox,
                  Boxtype.roundUpBox, Boxtype.roundDownBox, Boxtype.ovalBox, Boxtype.upFrame, Boxtype.downFrame,
                  Boxtype.thinUpFrame, Boxtype.thinDownFrame])
        register(bt);
}

/// Sets the themed drawing function of boxtype `bt`, and its inset:
/// what lies inside the widget's area before its contents start, i.e.
/// three pixels, so text keeps clear of the box's edge. The border and bevel are painted over the face and take
/// no room, so changing them leaves the size of a widget's contents
/// (browser lines, slider knobs) alone; a wide border or bevel, like a
/// focus ring inside the box, may lie under the text. A function of its
/// own, so each closure keeps its own `bt`.
private void register(Boxtype bt)
{
    import fl.core : setBoxtype;
    enum ubyte d = 3;
    setBoxtype(bt, (int x, int y, int w, int h, Color c) { drawThemedBoxtype(bt, x, y, w, h, c); },
               d, d, 2 * d, 2 * d,
               (Boxtype b, int fx, int fy, int fw, int fh, Color fg, Color bg) {});
}

/// Takes the theme away: the colour table and the standard font as they
/// were before. The
/// boxtypes are put back by `fl.core.reloadScheme()`.
package(fl) void removeTheme()
{
    import fl.core : setColor;
    if (!active_) return;
    foreach (i; 0 .. 256)
        setColor(cast(Color) i, savedColors_[i][0], savedColors_[i][1], savedColors_[i][2]);
    applyThemeFont(null);
    active_ = false;
    clearThemeTileCache();
}

private bool isDownType(Boxtype bt)
{
    return bt == Boxtype.downBox || bt == Boxtype.thinDownBox || bt == Boxtype.roundDownBox
        || bt == Boxtype.downFrame || bt == Boxtype.thinDownFrame;
}

private bool isFrameType(Boxtype bt)
{
    with (Boxtype)
        return bt == upFrame || bt == downFrame || bt == thinUpFrame || bt == thinDownFrame
            || bt == engravedFrame || bt == embossedFrame || bt == borderFrame || bt == shadowFrame
            || bt == roundedFrame || bt == ovalFrame;
}

/// Whether a theme draws boxtype `bt`.
private bool isThemedType(Boxtype bt)
{
    with (Boxtype)
        return bt == upBox || bt == downBox || bt == thinUpBox || bt == thinDownBox
            || bt == roundUpBox || bt == roundDownBox || bt == ovalBox || bt == upFrame || bt == downFrame
            || bt == thinUpFrame || bt == thinDownFrame;
}

/// `c` (an fldtk Color) as 0xRRGGBB.
private uint hexOf(Color c)
{
    import fl.core : getColor;
    ubyte r, g, b;
    getColor(c, r, g, b);
    return (cast(uint) r << 16) | (cast(uint) g << 8) | b;
}

/// The face colour a box of `part` gets for colour `c`: the theme's,
/// unless `c` is one the program chose.
private uint faceFor(BoxPart part, Color c)
{
    import fl.enumerations : backgroundColor, background2Color;
    if (c == backgroundColor || c == background2Color) return current_.parts[part].face;
    return hexOf(c);
}

/**
 * For a widget that draws shapes of its own with a drop shadow (a
 * clock's hands): where the theme's buttons cast their shadow, (dx, dy)
 * in window units away from the light, and its colour on a face of
 * colour `face`, which with `onBox` is the face of a themed box drawn
 * in that colour. False when no theme is in use, or its buttons cast
 * no shadow.
 */
package(fl) bool shapeShadow(Color face, bool onBox, out double dx, out double dy, out Color shadow)
{
    if (!active_) return false;
    immutable p = current_.parts[BoxPart.button];
    if (p.dropAlpha <= 0 || p.drop == 0) return false;
    double lx, ly;
    current_.lightVector(lx, ly);
    dx = -lx * p.drop;
    dy = -ly * p.drop;
    shadow = toColor(mix(rgb(onBox ? faceFor(BoxPart.button, face) : hexOf(face)), black, p.dropAlpha));
    return true;
}

/// Whether widget `w` lights up: it is under the pointer, no other
/// widget holds the mouse, and it is one the user acts on (not a
/// group or a plain box).
private bool hovered(Widget w)
{
    import fl.core : belowmouse, pushed;
    import fl.box : Box;
    if (w is null || belowmouse() !is w) return false;
    if (w.asGroup() !is null || cast(Box) w !is null) return false;
    auto p = pushed();
    return p is null || p is w;
}

/**
 * Draws the mark of the current line of a list or tree at (x, y, w, h),
 * or a widget's focus mark that isn't around its own box (a counter's
 * text, a tab): a focus ring of the theme's colour, width and opacity
 * just inside the area, its corners rounded like the buttons'. Returns
 * false, drawing nothing, when no theme is in use.
 */
package(fl) bool drawItemFocus(int x, int y, int w, int h)
{
    if (!active_) return false;
    if (w <= 0 || h <= 0) return true;
    Theme th = current_;
    th.focusSize = -th.focusWidth; // the ring lies just inside the line
    BoxParams p;                    // no face, edge, border or shadow
    drawTile(x, y, w, h, x, y, w, h, th, p, BoxState.normal, true, false,
             min(current_.parts[BoxPart.button].radius, min(w, h) / 2.0), true, false, 0);
    return true;
}

/// The widget whose focus ring the theme drew last, while it still has
/// one (`themeRingDrawn()`).
private __gshared Object ringDrawn_;

/// Whether the theme in use drew the focus ring of widget `w`, which
/// then needs no other focus indicator. Called by
/// `fl.widget.Widget.drawFocus()`.
package(fl) bool themeRingDrawn(const Object w)
{
    return active_ && w !is null && ringDrawn_ is w;
}

/// Whether (x, y, w, h) is the area of widget `wd`'s own box: the
/// widget's, or for a compact button the group's it joins.
private bool isOwnArea(Widget wd, int x, int y, int w, int h)
{
    import fl.button : Button;
    auto b = cast(Button) wd;
    if (b !is null && b.compact() && wd.parent() !is null)
    {
        auto p = wd.parent();
        immutable px = p.asWindow() !is null ? 0 : p.x(), py = p.asWindow() !is null ? 0 : p.y();
        return x == px && y == py && w == p.w() && h == p.h();
    }
    return x == wd.x() && y == wd.y() && w == wd.w() && h == wd.h();
}

/// Draws themed boxtype `bt` at (x, y, w, h) in colour `c`. The widget
/// drawing it (`fldraw.boxWidget()`) decides the part and the state: an
/// up box of a group is a frame, of another widget a button; a widget's
/// own up box drawn down over its whole area is that button pressed;
/// any other down box (a check box, a button's light) is a sunken
/// field, or for a group a sunken frame. A menu's window is a square
/// frame outlined like the buttons.
private void drawThemedBoxtype(Boxtype bt, int x, int y, int w, int h, Color c)
{
    import fl.enumerations : Boxtype;

    if (w <= 0 || h <= 0) return;
    auto wd = cast(Widget) fldraw.boxWidget();
    immutable Color raw = wd !is null ? fldraw.boxColor() : c;
    immutable frame = isFrameType(bt);
    // The area of the widget's own box: a compact button's is its group's
    // (`Button.compact()`), of which it draws its part.
    immutable whole = wd !is null && isOwnArea(wd, x, y, w, h);

    // A menu's window is a rectangle on the screen: it gets the frame's
    // face, square, with the buttons' outline as its edge.
    if (wd !is null && (wd.flags() & Widget.Flag.menuWindow) && !isFrameType(bt))
    {
        BoxParams mp = current_.parts[BoxPart.frame];
        mp.face = faceFor(BoxPart.frame, raw);
        mp.dropAlpha = 0;
        mp.border = mp.hoverBorder = current_.parts[BoxPart.button].border;
        mp.borderWidth = max(mp.borderWidth, 1.0);
        drawTile(x, y, w, h, x, y, w, h, current_, mp, BoxState.normal, false, false, 0,
                 false, true, mp.face);
        return;
    }

    BoxParams p;
    BoxState st;
    bool sunken, foc;
    resolveBox(bt, wd, raw, whole, p, st, sunken, foc);
    immutable round = bt == Boxtype.roundUpBox || bt == Boxtype.roundDownBox;
    immutable oval = bt == Boxtype.ovalBox;
    if (foc) ringDrawn_ = wd;
    else if (wd !is null && ringDrawn_ is wd && (whole || !isThemedType(wd.box()))) ringDrawn_ = null;
    // A compact button draws its part of its group's box. Its focus ring
    // and, under the pointer, its outline go around the button itself,
    // on top of its dividers (`buttonOverlays()`).
    immutable joined = whole && (x != wd.x() || y != wd.y() || w != wd.w() || h != wd.h());
    immutable boxFoc = foc && !joined;
    immutable ownHover = joined && st == BoxState.hover;
    BoxParams outline;
    if (ownHover)
    {
        outline = p;
        outline.bevel = outline.light = outline.dark = outline.dropAlpha = 0;
        p.hoverBorder = p.border; // its part of the group's box only lifts
    }
    if (joined)
    {
        overlaysOf_ = wd;
        overlays_ = null;
    }

    immutable m = frame ? 0 : boxMargin(current_, p, st, boxFoc, sunken);
    immutable rad = round ? min(w, h) / 2.0 : double.nan;
    int layers = Layer.all;
    // The rings of a group's children go on top of them all.
    if (boxFoc && ringGroups_.length && wd.parent() is ringGroups_[$ - 1])
    {
        pendingRings_ ~= ringOverlay(wd.parent(), x, y, w, h, p, st, sunken, rad, oval);
        layers &= ~Layer.ring;
    }
    // The shadow lies under the boxes beside this one.
    BoxShape[] beside = frame || m == 0 ? null : besideBoxes(wd, x, y, w, h, m);
    drawTile(x - m, y - m, w + 2 * m, h + 2 * m, x, y, w, h, current_, p, st, boxFoc, sunken,
             rad, frame, false, 0, layers, beside, oval);
    if (joined)
    {
        immutable bx = wd.x(), by = wd.y(), bw = wd.w(), bh = wd.h();
        immutable brad = round ? min(bw, bh) / 2.0 : double.nan;
        if (ownHover)
            overlays_ ~= Overlay(wd.parent(), bx, by, bw, bh, bx, by, bw, bh, outline,
                                 BoxState.hover, false, false, true, oval, brad, Layer.body);
        if (foc)
            overlays_ ~= ringOverlay(wd.parent(), bx, by, bw, bh, p, st, sunken, brad, oval);
    }
    // Remembered until the widget's group has drawn it; a window has
    // no group, so the list is cut back now and then.
    if (innerBoxes_.length >= 1024) innerBoxes_ = null;
    if (wd !is null && !whole)
        innerBoxes_ ~= InnerBox(wd, BoxShape(x, y, w, h,
            oval ? min(w, h) / 2.0 : isNaN(rad) ? p.radius : rad, frame ? 0 : alphaOf(p.face)));
}

/// How widget `wd` (or none) draws themed boxtype `bt` in colour `raw`
/// (`whole`: over its own area): the part's parameters with its face
/// colour, the state, whether it is sunken and whether it carries the
/// focus ring. See `drawThemedBoxtype()`.
private void resolveBox(Boxtype bt, Widget wd, Color raw, bool whole, out BoxParams p,
                        out BoxState st, out bool sunken, out bool foc)
{
    import fl.core : focus, visibleFocus;
    import fl.enumerations : selectionColor;

    immutable down = isDownType(bt), frame = isFrameType(bt);
    immutable group = wd !is null && wd.asGroup() !is null;
    BoxPart part;
    st = BoxState.normal;
    if (frame)
    {
        part = BoxPart.frame;
        sunken = down;
    }
    else if (!down)
        part = group ? BoxPart.frame : BoxPart.button;
    else if (wd !is null && !group
             && ((wd.box() != bt && fl_down(wd.box()) == bt && whole) || fldraw.boxPressed()))
    {
        part = BoxPart.button;
        st = BoxState.pressed;
    }
    else
    {
        part = group ? BoxPart.frame : BoxPart.field;
        sunken = true;
    }

    p = current_.parts[part];
    if (!(st == BoxState.pressed && raw == selectionColor))
        p.face = faceFor(part, raw);
    if (frame) p.dropAlpha = 0;

    if (!fldraw.boxActive()) st = BoxState.disabled;
    else if (st == BoxState.normal && !frame && hovered(wd)) st = BoxState.hover;
    // The ring goes around the widget: on a box inside it (a light
    // button's light) only when the widget's own box isn't themed (a
    // check button's box, with no box of its own around it).
    foc = wd !is null && !frame && !group && st != BoxState.disabled
        && focus() is wd && visibleFocus() && wd.visibleFocus()
        && (whole || !isThemedType(wd.box()));
}

// ---------------------------------------------------------------------
// Drawing boxes side by side layer by layer
// ---------------------------------------------------------------------

/// The shape of a box that lies next to the one being drawn, in window
/// units, and how opaque its face is: the shadow of the box being drawn
/// lies under it.
struct BoxShape
{
    int x, y, w, h;
    double radius = 0;
    double alpha = 1;
}

/// A box a widget drew inside itself in its current draw.
private struct InnerBox { Widget wd; BoxShape shape; }
private __gshared InnerBox[] innerBoxes_;

/// A layer of a box drawn over what is drawn after the box: a focus
/// ring, or a compact button's outline. `group` is the box's widget's
/// group; (tx, ty, tw, th) is the tile, (x, y, w, h) the box in it.
private struct Overlay
{
    Widget group;
    int tx, ty, tw, th, x, y, w, h;
    BoxParams p;
    BoxState st;
    bool focus, sunken, frameOnly, oval;
    double radius;
    int layers;

    void draw() const
    {
        drawTile(tx, ty, tw, th, x, y, w, h, current_, p, st, focus, sunken, radius, frameOnly,
                 false, 0, layers, null, oval);
    }
}

/// The focus ring of the box (x, y, w, h) that a child of `group` draws.
private Overlay ringOverlay(Widget group, int x, int y, int w, int h, const ref BoxParams p,
                            BoxState st, bool sunken, double radius, bool oval)
{
    immutable mg = boxMargin(current_, p, st, true, sunken);
    return Overlay(group, x - mg, y - mg, w + 2 * mg, h + 2 * mg, x, y, w, h, p, st, true, sunken,
                   false, oval, radius, Layer.ring);
}

private __gshared Widget[] ringGroups_;   // groups deferring their children's focus rings
private __gshared Overlay[] pendingRings_;

/// The overlays of the compact button `overlaysOf_` drew last.
private __gshared Widget overlaysOf_;
private __gshared Overlay[] overlays_;

/// Draws the focus ring and the outline of compact button `b`, which
/// go around the button itself, over its dividers: at the end of its
/// group's children when the group defers their rings
/// (`beginChildRings()`), otherwise now. `Button.drawButtonBox()` calls
/// it after drawing its part of the group's box and its dividers.
package(fl) void buttonOverlays(Widget b)
{
    if (overlaysOf_ !is b) return;
    overlaysOf_ = null;
    auto list = overlays_;
    overlays_ = null;
    immutable defer = ringGroups_.length && b.parent() is ringGroups_[$ - 1];
    foreach (ref o; list)
        if (defer) pendingRings_ ~= o;
        else o.draw();
}

/// Whether the rectangles lie on top of each other rather than side by
/// side: they share more than a sliver (a tab overlapping the next by
/// a pixel is still beside it).
private bool onTop(int ax, int ay, int aw, int ah, int bx, int by, int bw, int bh)
{
    immutable ow = min(ax + aw, bx + bw) - max(ax, bx), oh = min(ay + ah, by + bh) - max(ay, by);
    return ow > 2 && oh > 2;
}

/// The shape of widget `w`'s own box, or false when it has none that
/// covers what lies under it (no box, a frame, a window).
private bool shapeOf(Widget w, out BoxShape s)
{
    import fl.enumerations : Boxtype;
    if (!w.visible() || w.type() >= Widget.windowTypeTag) return false;
    immutable bt = w.box();
    if (bt == Boxtype.noBox || isFrameType(bt)) return false;
    s = BoxShape(w.x(), w.y(), w.w(), w.h(), 0, 1);
    if (!isThemedType(bt)) return true;
    immutable group = w.asGroup() !is null;
    immutable part = group ? BoxPart.frame : isDownType(bt) ? BoxPart.field : BoxPart.button;
    immutable round = bt == Boxtype.roundUpBox || bt == Boxtype.roundDownBox || bt == Boxtype.ovalBox;
    s.radius = round ? min(w.w(), w.h()) / 2.0 : current_.parts[part].radius;
    s.alpha = alphaOf(faceFor(part, w.color()));
    return true;
}

/// The boxes that lie beside the box (x, y, w, h) that widget `wd`
/// draws, within `reach` of it: the boxes of `wd`'s siblings, and the
/// boxes `wd` drew inside itself before this one. A box it lies on (a
/// slider's track under its knob, a frame behind a row of buttons)
/// is left out, so the shadow falls on it.
private BoxShape[] besideBoxes(Widget wd, int x, int y, int w, int h, int reach)
{
    BoxShape[] r;
    immutable rx = x - reach, ry = y - reach, rw = w + 2 * reach, rh = h + 2 * reach;
    void consider(const ref BoxShape s)
    {
        if (onTop(s.x, s.y, s.w, s.h, x, y, w, h)) return;
        if (s.x >= rx + rw || s.x + s.w <= rx || s.y >= ry + rh || s.y + s.h <= ry) return;
        r ~= s;
    }
    if (wd is null) return r;
    foreach (ref e; innerBoxes_)
        if (e.wd is wd) consider(e.shape);
    if (auto g = wd.parent() is null ? null : wd.parent().asGroup())
        foreach (c; g.array())
        {
            BoxShape s;
            if (c !is wd && shapeOf(c, s)) consider(s);
        }
    return r;
}

/// Forgets the boxes widget `w` drew inside itself. `Group` calls it
/// after drawing a child.
package(fl) void widgetDrawn(Widget w)
{
    import std.algorithm : remove;
    if (innerBoxes_.length) innerBoxes_ = innerBoxes_.remove!(e => e.wd is w);
}

/// Starts deferring the focus rings of group `g`'s children, which
/// `endChildRings()` then draws on top of them all. Returns false,
/// deferring nothing, when no theme is in use.
package(fl) bool beginChildRings(Widget g)
{
    if (!active_) return false;
    ringGroups_ ~= g;
    return true;
}

/// Draws the focus rings and outlines deferred since `beginChildRings(g)`.
package(fl) void endChildRings(Widget g)
{
    if (!ringGroups_.length || ringGroups_[$ - 1] !is g) return;
    import std.algorithm : remove;
    ringGroups_ = ringGroups_[0 .. $ - 1];
    foreach (ref o; pendingRings_)
        if (o.group is g) o.draw();
    pendingRings_ = pendingRings_.remove!(r => r.group is g);
}

/**
 * Draws a menu's highlighted row or open title at (x, y, w, h) in
 * colour `c`: a box with the corners and gradient of the theme's
 * buttons, outlined in a darker shade of `c`, blended over what is
 * there. Returns false, drawing nothing, when no theme is in use.
 */
package(fl) bool drawMenuHighlight(int x, int y, int w, int h, Color c)
{
    if (!active_) return false;
    if (w <= 0 || h <= 0) return true;
    BoxParams p = current_.parts[BoxPart.button];
    p.face = hexOf(c);
    p.bevel = p.light = p.dark = 0;
    p.dropAlpha = 0;
    immutable Rgb edge = mix(rgb(p.face), black, 0.25);
    p.border = p.hoverBorder = (cast(uint) toByte(edge.r) << 16) | (cast(uint) toByte(edge.g) << 8)
        | toByte(edge.b);
    drawTile(x, y, w, h, x, y, w, h, current_, p, BoxState.normal, false, false,
             min(p.radius, min(w, h) / 2.0), false, false, 0);
    return true;
}

/// How far beyond its area a redraw of widget `w` reaches: -1 for a
/// plain redraw of the widget itself, otherwise the margin of the part
/// of the window to redraw around it. Only a theme redraws behind, and
/// only for a widget whose box is themed or see-
/// through (`noBox`, such as a check button around its indicator), or
/// a slider whose knob is themed (a scrollbar's, whose shadow reaches
/// past the scrollbar's flat box).
package(fl) int redrawBehindMargin(Widget w)
{
    import fl.enumerations : Boxtype;
    import fl.slider : Slider;
    if (!active_) return -1;
    if (w.asGroup() !is null && !isThemedType(w.box())) return -1;
    auto sl = cast(Slider) w;
    immutable knob = sl !is null
        && isThemedType(sl.slider() != Boxtype.noBox ? sl.slider() : cast(Boxtype)(sl.box() & ~1));
    if (!isThemedType(w.box()) && w.box() != Boxtype.noBox && !knob) return -1;
    int m;
    foreach (ref p; current_.parts)
        m = max(m, boxMargin(current_, p, BoxState.normal, true, false));
    return m;
}

/// Redraws the widgets whose hover state changed when the pointer
/// moved from `from` to `to`. Called by `fl.core.belowmouse()`.
package(fl) void hoverMoved(Widget from, Widget to)
{
    if (!active_) return;
    foreach (w; [from, to])
        if (w !is null && w.asGroup() is null) w.redraw();
}

// ---------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------

unittest
{
    // A tile covers the device pixels fl.draw gives the same area.
    auto t = ThemeTile(3, 3, 10, 10, 1.5);
    assert(t.left == 4 && t.top == 4);
    assert(t.pw == deviceFloor(13, 1.5) - 4 && t.pw == 15);
    // A new tile is transparent.
    int d;
    auto b = t.bytes(d);
    assert(d == 4 && b.length == 15 * 15 * 4);
    foreach (v; b) assert(v == 0);
}

unittest
{
    // A flat, square box with no edges fills its area exactly: opaque
    // inside, nothing outside, at a fractional scale too.
    Theme th;
    BoxParams p;
    p.face = 0x336699;
    foreach (s; [1.0, 1.25, 2.0])
    {
        auto t = ThemeTile(0, 0, 20, 20, s);
        renderBox(t, 4, 4, 12, 12, th, p, BoxState.normal);
        int inL = deviceFloor(4, s), inR = deviceFloor(16, s);
        foreach (j; 0 .. t.ph)
            foreach (i; 0 .. t.pw)
            {
                float a = t.px[(cast(size_t) j * t.pw + i) * 4 + 3];
                bool inside = i >= inL && i < inR && j >= inL && j < inR;
                assert(inside ? a == 1 : a == 0);
            }
        // Premultiplied: the colour channels never exceed alpha.
        size_t k = (cast(size_t) inL * t.pw + inL) * 4;
        assert(abs(t.px[k] - 0x33 / 255.0) < 1e-6 && abs(t.px[k + 2] - 0x99 / 255.0) < 1e-6);
    }
}

unittest
{
    // A drop shadow lies under an opaque box beside it: none of it is
    // drawn where that box is, and it is still drawn next to it.
    Theme th;
    BoxParams p;
    p.face = 0x336699;
    p.drop = 3;
    p.dropAlpha = 0.5;
    auto plain = ThemeTile(0, 0, 40, 40, 1);
    renderBox(plain, 10, 10, 10, 10, th, p, BoxState.normal, false, false, double.nan, false,
              Layer.shadow);
    auto masked = ThemeTile(0, 0, 40, 40, 1);
    immutable beside = [TileShape(20, 10, 30, 20, 0, 1)];
    renderBox(masked, 10, 10, 10, 10, th, p, BoxState.normal, false, false, double.nan, false,
              Layer.shadow, beside);
    float alphaAt(ref ThemeTile t, int i, int j) { return t.px[(cast(size_t) j * t.pw + i) * 4 + 3]; }
    // Light from the top: the shadow falls below the box, and a little
    // to its sides, into the box beside it.
    assert(alphaAt(plain, 20, 18) > 0 && alphaAt(masked, 20, 18) == 0);
    assert(alphaAt(masked, 15, 22) > 0 && alphaAt(masked, 15, 22) == alphaAt(plain, 15, 22));
}

unittest
{
    // An opaque colour is written as usual; rgba() and alphaOf() agree.
    assert(alphaOf(0x3b82f6) == 1 && alphaOf(rgba(0x3b82f6, 0)) == 0);
    assert(rgba(0x3b82f6, 1) == 0x3b82f6 && (rgba(0x3b82f6, 0.5) & 0xffffff) == 0x3b82f6);
    assert(abs(alphaOf(rgba(0x3b82f6, 0.5)) - 0.5) < 0.003);
    assert(rgb(rgba(0xff0000, 0.2)) == Rgb(1, 0, 0));

    // A see-through face lets what is behind it show, and hides the
    // shadow under it: the middle of the box covers half.
    Theme th;
    BoxParams p;
    p.face = rgba(0xffffff, 0.5); p.drop = 2; p.dropAlpha = 1;
    auto t = ThemeTile(0, 0, 40, 40, 1);
    renderBox(t, 10, 10, 20, 20, th, p, BoxState.normal);
    immutable size_t mid = (20 * 40 + 20) * 4;
    assert(abs(t.px[mid + 3] - 0.5) < 0.003 && abs(t.px[mid] - 0.5) < 0.003); // alpha is a byte

    // A see-through focus ring blends at its opacity.
    th.focusWidth = 2; th.focusSize = 2; th.focusColor = rgba(0x0000ff, 0.25);
    p.face = 0xffffff; p.dropAlpha = 0;
    auto r = ThemeTile(0, 0, 40, 40, 1);
    renderBox(r, 10, 10, 20, 20, th, p, BoxState.normal, true);
    immutable size_t ringPx = (20 * 40 + 7) * 4; // 3 px left of the box: inside the ring
    assert(abs(r.px[ringPx + 3] - 0.25) < 0.003 && abs(r.px[ringPx + 2] - 0.25) < 0.003);
}

unittest
{
    // Rendering onto a transparent tile and then over a background gives
    // what rendering straight onto that background gives: the drawn
    // tile looks the same wherever it lands.
    Theme th;
    th.background = 0xd0d0d0; th.selection = 0x2060c0; th.lightAngle = -30;
    BoxParams p;
    p.face = 0xe8eaed; p.radius = 6; p.relief = 0.1; p.bevel = 1; p.light = 0.8; p.dark = 0.2;
    p.drop = 1; p.dropAlpha = 0.2; p.border = 0x808080; p.borderWidth = 1;
    Rgb bg = rgb(th.background);

    auto clear = ThemeTile(0, 0, 40, 24, 1.5);
    renderBox(clear, 5, 5, 30, 14, th, p, BoxState.normal, true);
    auto solid = ThemeTile(0, 0, 40, 24, 1.5);
    solid.fill(bg);
    renderBox(solid, 5, 5, 30, 14, th, p, BoxState.normal, true);

    for (size_t k = 0; k < clear.px.length; k += 4)
    {
        float a = clear.px[k + 3];
        assert(abs(clear.px[k]     + bg.r * (1 - a) - solid.px[k])     < 1e-5);
        assert(abs(clear.px[k + 1] + bg.g * (1 - a) - solid.px[k + 1]) < 1e-5);
        assert(abs(clear.px[k + 2] + bg.b * (1 - a) - solid.px[k + 2]) < 1e-5);
        assert(solid.px[k + 3] == 1);
    }
    int d;
    solid.bytes(d);
    assert(d == 3);
}

unittest
{
    // The margin covers the shadow and the focus ring.
    Theme th;
    th.blur = 4; th.focusSize = 2; th.focusWidth = 2;
    BoxParams p;
    p.drop = 2; p.dropAlpha = 0.3;
    assert(boxMargin(th, p, BoxState.normal, false, false) == 7);
    assert(boxMargin(th, p, BoxState.pressed, false, false) == 0);
    assert(boxMargin(th, p, BoxState.pressed, true, false) == 5);
    p.dropAlpha = 0;
    assert(boxMargin(th, p, BoxState.normal, false, false) == 0);
}

unittest
{
    // A built-in theme: its colours and drawing functions go in over the
    // scheme, and taking it away puts the colour table and the scheme's
    // boxtypes back. Themes and schemes don't share names.
    import fl.core : getBoxtype, getColor, resetForTest, scheme;
    import fl.enumerations : backgroundColor, background2Color;
    resetForTest();
    auto plainUp = getBoxtype(Boxtype.upBox);
    ubyte r0, g0, b0;
    getColor(background2Color, r0, g0, b0);

    assert(!scheme("dark") && scheme() is null);
    assert(!theme("gleam") && themeName() is null);

    assert(theme("Dark") && themeName() == "dark" && themeActive());
    assert(currentTheme().background == 0x2b2f35);
    assert(getBoxtype(Boxtype.upBox) !is plainUp);
    assert(hexOf(background2Color) == 0x25292f);
    assert(faceFor(BoxPart.button, backgroundColor) == 0x3a3f47);
    assert(faceFor(BoxPart.button, 0xff000000) == 0xff0000); // a colour the program chose

    // A scheme chosen under a theme stays the scheme, and the theme
    // keeps drawing.
    scheme("gleam");
    assert(scheme() == "gleam" && themeName() == "dark" && getBoxtype(Boxtype.upBox) !is plainUp);

    Theme mine = builtinTheme("flat");
    mine.selection = 0x00aa00;
    theme(mine);
    assert(themeName() == "custom" && currentTheme().selection == 0x00aa00);

    scheme("none");
    theme("none");
    assert(!themeActive() && themeName() is null && getBoxtype(Boxtype.upBox) is plainUp);
    ubyte r1, g1, b1;
    getColor(background2Color, r1, g1, b1);
    assert(r1 == r0 && g1 == g0 && b1 == b0);
    resetForTest();
}

unittest
{
    // Every built-in theme has a name and differs from Theme.init.
    foreach (n; themeNames)
        assert(isThemeName(n) && builtinTheme(n) != Theme.init);
    assert(builtinTheme("gtk+") == Theme.init);
}

unittest
{
    // A theme's font renames the four standard faces, and taking it away
    // gives them back the names they had, a program's own included.
    import fl.draw : fontRename, getFont, setFont;
    import fl.core : resetForTest;
    scope (exit) resetForTest();
    immutable builtIn = getFont(helvetica);
    setFont(helveticaBold, "BMy Font");
    applyThemeFont("Noto Sans");
    assert(getFont(helvetica) == " Noto Sans" && getFont(helveticaBold) == "BNoto Sans"
           && getFont(helveticaItalic) == "INoto Sans" && getFont(helveticaBoldItalic) == "PNoto Sans");
    applyThemeFont("Serif");          // another theme's font
    assert(getFont(helveticaItalic) == "ISerif");
    applyThemeFont(null);             // a theme without one
    assert(fontRename(helvetica) is null && getFont(helvetica) == builtIn);
    assert(getFont(helveticaBold) == "BMy Font");
    applyThemeFont(null);             // nothing renamed: nothing changes
    assert(getFont(helveticaBold) == "BMy Font");
    import fl.draw : restoreFont;
    restoreFont(helveticaBold, null);
}

unittest
{
    // Themes in theme.prefs: saved, listed, read back, chosen by name.
    import std.file : exists, mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.path : buildPath;
    import std.process : thisProcessID;
    import fl.core : resetForTest;

    themeFolder_ = buildPath(tempDir, "fldtk-theme-test-" ~ thisProcessID.to!string);
    mkdirRecurse(themeFolder_);
    scope (exit)
    {
        rmdirRecurse(themeFolder_);
        themeFolder_ = null;
        resetForTest();
    }

    assert(userThemeNames().length == 0);
    Theme t = builtinTheme("dark");
    t.lightAngle = -45;
    t.selection = 0x1f7ae0;
    t.parts[BoxPart.button].radius = 10;
    t.parts[BoxPart.frame].border = 0x010203;
    t.parts[BoxPart.button].face = rgba(0x3a3f47, 0.5);
    t.focusColor = rgba(0xff8800, 0.25);
    t.fontName = "Noto Sans";
    assert(saveTheme("Ocean", t));
    assert(!saveTheme("modern", t) && !saveTheme("None", t) && !saveTheme("a/b", t)
           && !saveTheme(" x", t) && !saveTheme("", t));
    assert(userThemeNames() == ["Ocean"]);

    Theme back;
    assert(loadTheme("ocean", back) && back == t);
    assert(loadTheme("Modern", back) && back == builtinTheme("modern"));
    assert(!loadTheme("gleam", back));

    // Saving again under another case replaces it.
    t.blur = 2;
    assert(saveTheme("OCEAN", t) && userThemeNames() == ["OCEAN"]);

    // A key left out takes Modern's value; a bad one is skipped.
    write(buildPath(themeFolder_, "theme.prefs"),
          "[.]\n\n[./mini]\nbackground:#102030\nselection:#ff0000\nblur:soft\n\n"
          ~ "[./mini/field]\nface:#abcdef80\nborder:#12345\n");
    assert(userThemeNames() == ["mini"]);
    assert(loadTheme("MINI", back));
    Theme want = builtinTheme("modern");
    want.background = 0x102030;
    want.selection = want.focusColor = 0xff0000; // no focusColor: the selection's
    want.parts[BoxPart.field].face = rgba(0xabcdef, 0x80 / 255.0);
    assert(back == want);

    assert(theme("Mini") && themeActive() && themeName() == "mini");
    assert(currentTheme().background == 0x102030);
    assert(!theme("ocean") && themeName() == "mini");
    theme("none");
    assert(!themeActive());
}
