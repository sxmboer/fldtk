/*
 * Port of `src/drivers/Quartz/Fl_Quartz_Graphics_Driver*.cxx` and
 * `Fl_Font.H` (FLTK 1.5.0): the macOS graphics driver, drawing through a
 * CoreGraphics context (`CGContextRef`) with text by CoreText.
 *
 * As on Windows (`fl.gdi_graphics_driver`), this driver is
 * `fl.graphics_driver.currentDriver` for all on-screen drawing; it is
 * created by `fl.platform_macos.ensureGraphicsDriver()`. The window
 * driver (`fl.platform_macos.makeCurrent()`) gives it the context to
 * draw into with `gc()`, with the context's transformation matrix
 * already mapping FLTK units, origin at the top left, to the window's
 * pixels (the FLTK scale and the Retina backing factor included). So,
 * as in FLTK, every primitive takes plain FLTK-unit coordinates:
 * `wantsUnscaledVertices()` and `resolutionIndependent()` are true, and
 * images hand their own pixels over (`drawImageScaled()`), which
 * CoreGraphics scales, keeping them sharp on Retina displays.
 *
 * The order and the names of the C++ methods are kept, translated to
 * fldtk's `GraphicsDriver` interface:
 *   rect.cxx        rect(), rectf(), line(), xyline(), yxline(), loop(),
 *                   polygon(), pushClip(), popClip(), restoreClip()
 *   color.cxx       color()
 *   line_style.cxx  lineStyle(), quartzRestoreLineStyle()
 *   arci.cxx        arc(), pie()
 *   vertex.cxx      endPoints(), endLine(), endLoop(), endPolygon(),
 *                   endComplexPolygon()
 *   font.cxx        the font descriptor cache, draw(), textWidth(),
 *                   textExtents(), heightFor(), setFonts()
 *   image.cxx       drawImage(), drawImageScaled(), drawBitmap(),
 *                   drawCGImage()
 *
 * Deviations from FLTK, for milestone 1 of the port:
 *  - fldtk's clip stack holds single rectangles (see `fl.draw.pushClip()`),
 *    so the `flCocoaRegion` rectangle lists become one `CGRect` per level.
 *  - Images aren't cached as `CGImage`s per `Fl_RGB_Image` (fldtk hands
 *    the driver raw pixel buffers): each draw makes a `CGImage` from a
 *    copy of the pixels, as FLTK's `innards()` does for `fl_draw_image()`.
 */
module fl.quartz_graphics_driver;

version (OSX):

import core.stdc.stdlib : malloc, free;
import core.stdc.string : memcpy;
import std.math : PI, floor, fabs;

import fl.quartz;
import fl.graphics_driver : GraphicsDriver, Point;
import fl.enumerations : Color, Font, Fontsize, helvetica, normalSize,
    lineSolid, lineDash, lineDot, lineDashDot, lineDashDotDot;
import fl.core : currentScale, getColor;

/// `struct flCocoaRegion`'s role: one level of the clip stack. `empty`
/// clips everything away (FLTK's `XRectangleRegion(0,0,0,0)`).
struct ClipLevel
{
    CGRect rect;
}

/// Port of `Fl_Quartz_Font_Descriptor` (`Fl_Font.H`): a CoreText font at
/// one size, with its ascent/descent and a lazily filled table of
/// character widths, the Unicode BMP being split in 512 blocks of 128.
final class QuartzFontDescriptor
{
    CTFontRef fontref;
    short ascent, descent;
    short q_width;
    float*[512] width;
    Fontsize size;

    ~this()
    {
        if (fontref)
        {
            CFRelease(fontref);
            foreach (p; width) if (p) free(p);
        }
    }
}

/// Port of `Fl_Quartz_Graphics_Driver`.
class QuartzGraphicsDriver : GraphicsDriver
{
    protected CGContextRef gc_;
    protected bool high_resolution_;
    protected float quartz_line_width_ = 1.0f;
    protected CGLineCap quartz_line_cap_ = kCGLineCapButt;
    protected CGLineJoin quartz_line_join_ = kCGLineJoinMiter;
    protected CGFloat[16] pattern_;
    protected int quartz_line_pattern_size;
    private Color color_;
    private ClipLevel[] rstack_;

    /// `has_feature(PRINTER)`: true for a driver drawing to a printed
    /// page or PDF (not ported yet: always false).
    protected bool printer_;

    // -- Fl_Quartz_Graphics_Driver.cxx --------------------------------

    /// Ported from `Fl_Quartz_Graphics_Driver::gc(void*)`: the context
    /// every primitive draws into. Setting it also resets this driver's
    /// clip stack, as `make_current()`'s `fl_clip_region(0)` does.
    void gc(CGContextRef ctxt)
    {
        gc_ = ctxt;
        rstack_ = null;
    }

    CGContextRef gc() { return gc_; }

    void high_resolution(bool b) { high_resolution_ = b; }
    bool high_resolution() const { return high_resolution_; }

    /// The clip stack, saved and restored around drawing to an offscreen
    /// (`fl.draw.beginOffscreen()`): each FLTK image surface has its own
    /// graphics driver, hence its own stack.
    package(fl) ClipLevel[] saveClipStack() { auto s = rstack_; rstack_ = null; return s; }
    package(fl) void restoreClipStack(ClipLevel[] s) { rstack_ = s; }

    override int antialias() { return 1; }
    override void antialias(int state) { }

    override bool wantsUnscaledVertices() const { return true; }
    override bool resolutionIndependent() const { return true; }

    /// Ported from `fl_cgrectmake_cocoa()`: a CGRect matching exactly
    /// what is denoted x,y,w,h, for clipping purposes.
    static CGRect fl_cgrectmake_cocoa(int x, int y, int w, int h)
    {
        return CGRectMake(x - 0.5, y - 0.5, w, h);
    }

    /// The FLTK scale (`Fl_Graphics_Driver::scale()`).
    protected float scale() const { return currentScale(); }

    /// Ported from `Fl_Quartz_Image_Surface_Driver::translate()`/
    /// `untranslate()`, which `fl.image_surface.ImageSurface` calls.
    void translateAll(int x, int y)
    {
        if (!gc_) return;
        CGContextRestoreGState(gc_);
        CGContextSaveGState(gc_);
        CGContextTranslateCTM(gc_, x, y);
        CGContextSaveGState(gc_);
    }

    void untranslateAll()
    {
        if (gc_) CGContextRestoreGState(gc_);
    }

    // -- Fl_Quartz_Graphics_Driver_color.cxx --------------------------

    override void color(Color i)
    {
        color_ = i;
        ubyte r, g, b, a;
        float fa = 1.0f;
        if (i & 0xFFFFFF00)
        {
            // translate rgb colors into color index
            r = cast(ubyte)(i >> 24);
            g = cast(ubyte)(i >> 16);
            b = cast(ubyte)(i >> 8);
        }
        else
        {
            // translate index into rgb (getColor() restores the alpha value)
            getColor(i, r, g, b, a);
            fa = a / 255.0f;
        }
        if (!gc_) return; // no context yet? We will assign the color later.
        float fr = r / 255.0f;
        float fg = g / 255.0f;
        float fb = b / 255.0f;
        CGContextSetRGBFillColor(gc_, fr, fg, fb, fa);
        CGContextSetRGBStrokeColor(gc_, fr, fg, fb, fa);
    }

    Color color() const { return color_; }

    // -- Fl_Quartz_Graphics_Driver_rect.cxx ---------------------------

    void point(int x, int y)
    {
        CGContextFillRect(gc_, CGRectMake(x - 0.5, y - 0.5, 1, 1));
    }

    override void rect(int x, int y, int w, int h)
    {
        if (w <= 0 || h <= 0 || !gc_) return;
        CGRect r = CGRectMake(x, y, w - 1, h - 1);
        CGContextStrokeRect(gc_, r);
    }

    void focus_rect(int x, int y, int w, int h)
    {
        CGContextSaveGState(gc_);
        float s = scale();
        CGContextScaleCTM(gc_, 1 / s, 1 / s);
        CGFloat lw = (s >= 1 ? floor(s) : 1);
        CGContextSetLineWidth(gc_, lw);
        CGFloat[2] dots = [lw, lw];
        CGContextSetLineDash(gc_, 0, dots.ptr, 2);
        CGContextStrokeRect(gc_, CGRectMake(x * s, y * s, (w - 1) * s, (h - 1) * s));
        CGContextRestoreGState(gc_);
    }

    override void rectf(int x, int y, int w, int h)
    {
        if (w <= 0 || h <= 0 || !gc_) return;
        CGRect r = CGRectMake(x - 0.5, y - 0.5, w, h);
        CGContextFillRect(gc_, r);
    }

    override void line(int x, int y, int x1, int y1)
    {
        if (!gc_) return;
        if (quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextStrokePath(gc_);
        if (quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void xyline(int x, int y, int x1)
    {
        if (!gc_) return;
        if (printer_ || quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y);
        CGContextStrokePath(gc_);
        if (high_resolution() || scale() >= 2)
        {
            /* On retina displays, all xyline() and yxline() functions produce lines that are half-unit
             (or one pixel) too short at both ends. This is corrected by filling at both ends rectangles
             of size one unit by line-width.
             */
            CGContextFillRect(gc_, CGRectMake(x - 0.5, y - quartz_line_width_ / 2, 1, quartz_line_width_));
            CGContextFillRect(gc_, CGRectMake(x1 - 0.5, y - quartz_line_width_ / 2, 1, quartz_line_width_));
        }
        if (printer_ || quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void yxline(int x, int y, int y1)
    {
        if (!gc_) return;
        if (printer_ || quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x, y1);
        CGContextStrokePath(gc_);
        if (high_resolution() || scale() >= 2)
        {
            CGContextFillRect(gc_, CGRectMake(x - quartz_line_width_ / 2, y - 0.5, quartz_line_width_, 1));
            CGContextFillRect(gc_, CGRectMake(x - quartz_line_width_ / 2, y1 - 0.5, quartz_line_width_, 1));
        }
        if (printer_ || quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void loop(int x, int y, int x1, int y1, int x2, int y2)
    {
        if (!gc_) return;
        if (quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextAddLineToPoint(gc_, x2, y2);
        CGContextClosePath(gc_);
        CGContextStrokePath(gc_);
        if (quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void loop(int x, int y, int x1, int y1, int x2, int y2, int x3, int y3)
    {
        if (!gc_) return;
        if (quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextAddLineToPoint(gc_, x2, y2);
        CGContextAddLineToPoint(gc_, x3, y3);
        CGContextClosePath(gc_);
        CGContextStrokePath(gc_);
        if (quartz_line_width_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    /// Ported from `overlay_rect()`.
    void overlay_rect(int x, int y, int w, int h)
    {
        float s = scale();
        if (s < 2) s = 0;
        CGContextSetLineWidth(gc_, 0.05);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x + w - 1 + s / 8, y);
        CGContextAddLineToPoint(gc_, x + w - 1 + s / 8, y + h - 1 - s / 8);
        CGContextAddLineToPoint(gc_, x, y + h - 1 - s / 8);
        CGContextClosePath(gc_);
        CGContextStrokePath(gc_);
        CGContextSetLineWidth(gc_, quartz_line_width_);
    }

    override void polygon(int x, int y, int x1, int y1, int x2, int y2)
    {
        if (!gc_) return;
        CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextAddLineToPoint(gc_, x2, y2);
        CGContextClosePath(gc_);
        CGContextFillPath(gc_);
        CGContextSetShouldAntialias(gc_, false);
    }

    override void polygon(int x, int y, int x1, int y1, int x2, int y2, int x3, int y3)
    {
        if (!gc_) return;
        CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextAddLineToPoint(gc_, x2, y2);
        CGContextAddLineToPoint(gc_, x3, y3);
        CGContextClosePath(gc_);
        CGContextFillPath(gc_);
        CGContextSetShouldAntialias(gc_, false);
    }

    /// Ported from `push_clip()`, `intersect_region_and_rect()` included:
    /// `fl.draw.pushClip()` already passes the intersection with the
    /// enclosing clip, which intersecting again leaves unchanged.
    override void pushClip(int x, int y, int w, int h)
    {
        CGRect r;
        if (w > 0 && h > 0)
        {
            r = fl_cgrectmake_cocoa(x, y, w, h);
            if (rstack_.length)
            {
                CGRect test = CGRectIntersection(rstack_[$ - 1].rect, r);
                r = CGRectIsEmpty(test) ? CGRectMake(0, 0, 0, 0) : test;
            }
        }
        else // make empty clip region:
            r = CGRectMake(0, 0, 0, 0);
        rstack_ ~= ClipLevel(r);
        restore_clip();
    }

    override void popClip()
    {
        if (rstack_.length) rstack_.length -= 1;
        restore_clip();
    }

    /// Ported from `restore_clip()`: back to the context's base state
    /// (saved by the window or offscreen when it became current), then
    /// color, line style and the top clip rectangle again.
    void restore_clip()
    {
        if (!gc_) return;
        CGContextRestoreGState(gc_);
        CGContextSaveGState(gc_);
        color(color_);
        quartz_restore_line_style();
        if (rstack_.length) // apply program clip
            CGContextClipToRects(gc_, &rstack_[$ - 1].rect, 1);
    }

    // -- Fl_Quartz_Graphics_Driver_line_style.cxx ---------------------

    void quartz_restore_line_style()
    {
        CGContextSetLineWidth(gc_, quartz_line_width_);
        CGContextSetLineCap(gc_, quartz_line_cap_);
        CGContextSetLineJoin(gc_, quartz_line_join_);
        CGContextSetLineDash(gc_, 0, quartz_line_pattern_size ? pattern_.ptr : null, quartz_line_pattern_size);
    }

    override void lineStyle(int style, int width, const(ubyte)[] dashes)
    {
        static immutable CGLineCap[4] Cap = [kCGLineCapButt, kCGLineCapButt, kCGLineCapRound, kCGLineCapSquare];
        static immutable CGLineJoin[4] Join = [kCGLineJoinMiter, kCGLineJoinMiter, kCGLineJoinRound, kCGLineJoinBevel];
        if (width < 1) width = 1;
        quartz_line_width_ = cast(float) width;
        quartz_line_cap_ = Cap[(style >> 8) & 3];
        // when printing kCGLineCapSquare seems better for solid lines
        if (printer_ && style == lineSolid && dashes.length == 0)
            quartz_line_cap_ = kCGLineCapSquare;
        quartz_line_join_ = Join[(style >> 12) & 3];
        size_t nd = 0;
        while (nd < dashes.length && dashes[nd]) nd++;
        if (nd)
        {
            if (nd > pattern_.length) nd = pattern_.length;
            foreach (k; 0 .. nd) pattern_[k] = dashes[k];
            quartz_line_pattern_size = cast(int) nd;
        }
        else if (style & 0xff)
        {
            char dash, dot, gap;
            // adjust lengths to account for cap:
            if (style & 0x200)
            {
                dash = cast(char)(2 * width);
                dot = 1;
                gap = cast(char)(2 * width - 1);
            }
            else
            {
                dash = cast(char)(3 * width);
                dot = gap = cast(char) width;
            }
            int n = 0;
            switch (style & 0xff)
            {
            case lineDash: pattern_[n++] = dash; pattern_[n++] = gap; break;
            case lineDot: pattern_[n++] = dot; pattern_[n++] = gap; break;
            case lineDashDot:
                pattern_[n++] = dash; pattern_[n++] = gap; pattern_[n++] = dot; pattern_[n++] = gap;
                break;
            case lineDashDotDot:
                pattern_[n++] = dash; pattern_[n++] = gap; pattern_[n++] = dot; pattern_[n++] = gap;
                pattern_[n++] = dot; pattern_[n++] = gap;
                break;
            default: break;
            }
            quartz_line_pattern_size = n;
        }
        else
            quartz_line_pattern_size = 0;
        if (gc_) quartz_restore_line_style();
    }

    // -- Fl_Quartz_Graphics_Driver_arci.cxx ---------------------------

    override void arc(int x, int y, int w, int h, double a1, double a2)
    {
        if (w <= 0 || h <= 0 || !gc_) return;
        a1 = (-a1) / 180.0f * PI;
        a2 = (-a2) / 180.0f * PI;
        float cx = x + 0.5f * w - 0.5f, cy = y + 0.5f * h - 0.5f;
        CGContextSetShouldAntialias(gc_, true);
        if (w != h)
        {
            CGContextSaveGState(gc_);
            CGContextTranslateCTM(gc_, cx, cy);
            CGContextScaleCTM(gc_, w - 1.0f, h - 1.0f);
            CGContextAddArc(gc_, 0, 0, 0.5, a1, a2, 1);
            CGContextRestoreGState(gc_);
        }
        else
        {
            float r = (w + h) * 0.25f - 0.5f;
            CGContextAddArc(gc_, cx, cy, r, a1, a2, 1);
        }
        CGContextStrokePath(gc_);
        CGContextSetShouldAntialias(gc_, false);
    }

    override void pie(int x, int y, int w, int h, double a1, double a2)
    {
        if (w <= 0 || h <= 0 || !gc_) return;
        a1 = (-a1) / 180.0f * PI;
        a2 = (-a2) / 180.0f * PI;
        float cx = x + 0.5f * w - 0.5f, cy = y + 0.5f * h - 0.5f;
        CGContextSetShouldAntialias(gc_, true);
        if (w != h)
        {
            CGContextSaveGState(gc_);
            CGContextTranslateCTM(gc_, cx, cy);
            CGContextScaleCTM(gc_, w, h);
            CGContextAddArc(gc_, 0, 0, 0.5, a1, a2, 1);
            CGContextAddLineToPoint(gc_, 0, 0);
            CGContextClosePath(gc_);
            CGContextRestoreGState(gc_);
        }
        else
        {
            float r = (w + h) * 0.25f;
            CGContextAddArc(gc_, cx, cy, r, a1, a2, 1);
            CGContextAddLineToPoint(gc_, cx, cy);
            CGContextClosePath(gc_);
        }
        CGContextFillPath(gc_);
        CGContextSetShouldAntialias(gc_, false);
    }

    // -- Fl_Quartz_Graphics_Driver_vertex.cxx -------------------------

    override void endPoints(const(Point)[] pts)
    {
        if (!gc_) return;
        foreach (p; pts) point(p.x, p.y);
    }

    override void endLoop(const(Point)[] pts)
    {
        end_line_or_loop(pts, true);
    }

    override void endLine(const(Point)[] pts)
    {
        end_line_or_loop(pts, false);
    }

    private void end_line_or_loop(const(Point)[] pts, bool is_loop)
    {
        if (pts.length < 2)
        {
            endPoints(pts);
            return;
        }
        if (!gc_) return;
        CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, pts[0].x, pts[0].y);
        foreach (p; pts[1 .. $]) CGContextAddLineToPoint(gc_, p.x, p.y);
        if (is_loop) CGContextClosePath(gc_);
        CGContextStrokePath(gc_);
        CGContextSetShouldAntialias(gc_, false);
    }

    override void endPolygon(const(Point)[] pts)
    {
        if (pts.length < 3)
        {
            endLine(pts);
            return;
        }
        if (!gc_) return;
        CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, pts[0].x, pts[0].y);
        foreach (p; pts[1 .. $]) CGContextAddLineToPoint(gc_, p.x, p.y);
        CGContextClosePath(gc_);
        CGContextFillPath(gc_);
        CGContextSetShouldAntialias(gc_, false);
    }

    override void endComplexPolygon(const(Point)[] pts)
    {
        endPolygon(pts);
    }

    /// `end_complex_polygon()` after `gap()`: one subpath per part, filled
    /// together with the nonzero winding rule, as FLTK's single path of
    /// gap-joined parts is.
    override void endComplexPolygonParts(const(Point)[] pts, const(int)[] counts)
    {
        if (pts.length < 3)
        {
            endLine(pts);
            return;
        }
        if (!gc_) return;
        CGContextSetShouldAntialias(gc_, true);
        size_t start = 0;
        foreach (n; counts.length ? counts : [cast(int) pts.length])
        {
            if (n <= 0 || start + n > pts.length) break;
            auto part = pts[start .. start + n];
            CGContextMoveToPoint(gc_, part[0].x, part[0].y);
            foreach (p; part[1 .. $]) CGContextAddLineToPoint(gc_, p.x, p.y);
            CGContextClosePath(gc_);
            start += n;
        }
        CGContextFillPath(gc_);
        CGContextSetShouldAntialias(gc_, false);
    }

    // -- Fl_Quartz_Graphics_Driver_font.cxx ---------------------------

    private static immutable CGAffineTransform font_mx = CGAffineTransform(1, 0, 0, -1, 0, 0);
    private static CFMutableDictionaryRef attributes;

    private struct FontKey { Font face; Fontsize size; }
    private QuartzFontDescriptor[FontKey] fonts_;
    private QuartzFontDescriptor font_descriptor_;
    private Font font_;
    private Fontsize size_;

    /// Drops the cached descriptors of `fnum`, whose name changed
    /// (`Fl::set_font()`'s `font_name()` half).
    void invalidateFontCache(Font fnum)
    {
        foreach (key; fonts_.keys.dup)
            if (key.face == fnum)
            {
                if (fonts_[key] is font_descriptor_) font_descriptor_ = null;
                fonts_.remove(key);
            }
    }

    /// The PostScript name of `fnum`: `fl.draw.getFont()`'s name without
    /// its leading style character.
    private static string fontNameOf(Font fnum)
    {
        import fl.draw : getFont;

        string raw = getFont(fnum);
        if (raw.length > 1 && (raw[0] == ' ' || raw[0] == 'B' || raw[0] == 'I' || raw[0] == 'P'))
            return raw[1 .. $];
        return raw;
    }

    /// Ported from the file-scope `find()`.
    private QuartzFontDescriptor find(Font fnum, Fontsize size)
    {
        auto key = FontKey(fnum, size);
        if (auto p = key in fonts_) return *p;
        auto f = new QuartzFontDescriptor;
        descriptor_init(fontNameOf(fnum), size, f);
        fonts_[key] = f;
        return f;
    }

    /// Ported from `font(Fl_Font, Fl_Fontsize)`.
    void selectFont(Font fnum, Fontsize size)
    {
        if (fnum == -1)
        {
            font_ = 0;
            size_ = 0;
            font_descriptor_ = null;
            return;
        }
        font_ = fnum;
        size_ = size;
        font_descriptor_ = find(fnum, size);
    }

    /// Ported from `valid_font_descriptor()`: avoids a crash if no font
    /// has been selected by the user yet.
    private QuartzFontDescriptor valid_font_descriptor()
    {
        if (font_descriptor_ is null) selectFont(helvetica, normalSize);
        return font_descriptor_;
    }

    int fontHeight()
    {
        auto fl_fontsize = valid_font_descriptor();
        return fl_fontsize.ascent + fl_fontsize.descent;
    }

    int fontDescent()
    {
        auto fl_fontsize = valid_font_descriptor();
        return fl_fontsize.descent + 1;
    }

    int heightFor(Font face, Fontsize size)
    {
        auto f = find(face, size);
        return f.ascent + f.descent;
    }

    override void draw(const(char)[] str, int n, int x, int y)
    {
        draw(str, n, cast(float) x, y + 0.5f);
    }

    override void draw(int angle, const(char)[] str, int n, int x, int y)
    {
        if (!gc_) return;
        CGContextSaveGState(gc_);
        CGContextTranslateCTM(gc_, x, y);
        CGContextRotateCTM(gc_, -angle * (PI / 180));
        draw(str, n, 0.0f, 0.0f);
        CGContextRestoreGState(gc_);
    }

    void rtl_draw(const(char)[] c, int n, int x, int y)
    {
        int dx, dy, w, h;
        textExtents(c, n, dx, dy, w, h);
        draw(c, n, x - w - dx, y);
    }

    /// Ported from `width(const char*, int)`.
    double textWidth(const(char)[] txt, int n)
    {
        import fl.text_buffer : utf8Len1;

        if (n <= 0) return 0;
        if (n > txt.length) n = cast(int) txt.length;
        int len1 = utf8Len1(txt[0]);
        if (len1 > 0 && n > len1)
        { // a text with several codepoints: compute its typographical width
            CFStringRef str = CFStringCreateWithBytes(null, cast(const(UInt8)*) txt.ptr, n,
                kCFStringEncodingUTF8, false);
            if (str)
            {
                CFDictionarySetValue(attributes, kCTFontAttributeName, valid_font_descriptor().fontref);
                CFAttributedStringRef mastr = CFAttributedStringCreate(kCFAllocatorDefault, str, attributes);
                CFRelease(str);
                CTLineRef ctline = CTLineCreateWithAttributedString(mastr);
                CFRelease(mastr);
                double d = CTLineGetTypographicBounds(ctline, null, null, null);
                CFRelease(ctline);
                return d;
            }
        }
        auto uniStr = mac_Utf8_to_Utf16(txt[0 .. n]);
        return width(cast(const(UniChar)*) uniStr.ptr, cast(int) uniStr.length);
    }

    /// Ported from `width(unsigned int)`.
    double codepointWidth(uint wc)
    {
        UniChar[2] utf16;
        int l = 1;
        if (wc <= 0xFFFF)
            utf16[0] = cast(UniChar) wc;
        else
        {
            uint v = wc - 0x10000;
            utf16[0] = cast(UniChar)(0xD800 + (v >> 10));
            utf16[1] = cast(UniChar)(0xDC00 + (v & 0x3FF));
            l = 2;
        }
        return width(utf16.ptr, l);
    }

    /// Ported from `mac_Utf8_to_Utf16()`.
    private static wstring mac_Utf8_to_Utf16(const(char)[] txt)
    {
        import std.utf : toUTF16, UTFException;

        try return toUTF16(txt);
        catch (UTFException)
        {
            // malformed UTF-8: one UTF-16 unit per byte, as fl_utf8toUtf16() does (CP1252-ish)
            wchar[] w;
            foreach (c; txt) w ~= cast(wchar) c;
            return cast(wstring) w;
        }
    }

    /// Ported from `descriptor_init()`.
    private void descriptor_init(string name, Fontsize size, QuartzFontDescriptor d)
    {
        import std.string : toStringz;

        d.size = size;
        CFStringRef str = CFStringCreateWithCString(null, name.toStringz, kCFStringEncodingUTF8);
        d.fontref = CTFontCreateWithName(str, size, null);
        CGGlyph[2] glyph;
        static immutable UniChar[2] A = ['W', '.'];
        CTFontGetGlyphsForCharacters(d.fontref, A.ptr, glyph.ptr, 2);
        CGSize[2] advances;
        double w;
        CTFontGetAdvancesForGlyphs(d.fontref, kCTFontOrientationHorizontal, glyph.ptr, advances.ptr, 2);
        w = advances[0].width;
        if (fabs(advances[0].width - advances[1].width) < 1E-2)
        { // this is a fixed-width font
            // slightly rescale fixed-width fonts so the character width has an integral value
            CFRelease(d.fontref);
            CGFloat fsize = size / (w / floor(w + 0.5));
            d.fontref = CTFontCreateWithName(str, fsize, null);
            w = CTFontGetAdvancesForGlyphs(d.fontref, kCTFontOrientationHorizontal, glyph.ptr, null, 1);
        }
        CFRelease(str);
        d.ascent = cast(short)(CTFontGetAscent(d.fontref) + 0.5);
        d.descent = cast(short)(CTFontGetDescent(d.fontref) + 0.5);
        d.q_width = cast(short)(w + 0.5);
        d.width[] = null;
        if (!attributes)
        {
            static CFNumberRef zero_ref;
            float zero = 0.0;
            zero_ref = CFNumberCreate(null, kCFNumberFloat32Type, &zero);
            // deactivate kerning for all fonts, so that string width = sum of character widths
            // which allows fast fl_width() implementation.
            attributes = CFDictionaryCreateMutable(kCFAllocatorDefault, 3,
                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
            CFDictionarySetValue(attributes, kCTKernAttributeName, zero_ref);
        }
        if (d.ascent == 0)
        { // this may happen with some third party fonts
            CFDictionarySetValue(attributes, kCTFontAttributeName, d.fontref);
            static immutable UniChar[2] Wj = ['W', 'j'];
            CFStringRef wj = CFStringCreateWithCharacters(null, Wj.ptr, 2);
            CFAttributedStringRef mastr = CFAttributedStringCreate(kCFAllocatorDefault, wj, attributes);
            CFRelease(wj);
            CTLineRef ctline = CTLineCreateWithAttributedString(mastr);
            CFRelease(mastr);
            CGFloat fascent, fdescent;
            CTLineGetTypographicBounds(ctline, &fascent, &fdescent, null);
            CFRelease(ctline);
            d.ascent = cast(short)(fascent + 0.5);
            d.descent = cast(short)(fdescent + 0.5);
        }
    }

    /// Ported from `surrogate_width()`: the width of a pair of UniChars
    /// in the surrogate range.
    private static CGFloat surrogate_width(const(UniChar)* txt, QuartzFontDescriptor fl_fontsize)
    {
        CTFontRef font2 = fl_fontsize.fontref;
        bool must_release = false;
        CGGlyph[2] glyphs;
        bool b = CTFontGetGlyphsForCharacters(font2, txt, glyphs.ptr, 2);
        CGSize a;
        if (!b)
        { // the current font doesn't contain this char
            CFStringRef str = CFStringCreateWithCharactersNoCopy(null, txt, 2, kCFAllocatorNull);
            // find a font that contains it
            font2 = CTFontCreateForString(font2, str, CFRangeMake(0, 2));
            must_release = true;
            CFRelease(str);
            b = CTFontGetGlyphsForCharacters(font2, txt, glyphs.ptr, 2);
        }
        if (b) CTFontGetAdvancesForGlyphs(font2, kCTFontOrientationHorizontal, glyphs.ptr, &a, 1);
        else a.width = fl_fontsize.q_width;
        if (must_release) CFRelease(font2);
        return a.width;
    }

    private static CGFloat variation_selector_width(CFStringRef str16, QuartzFontDescriptor fl_fontsize)
    {
        CGFloat retval;
        CFDictionarySetValue(attributes, kCTFontAttributeName, fl_fontsize.fontref);
        CFAttributedStringRef mastr = CFAttributedStringCreate(kCFAllocatorDefault, str16, attributes);
        CTLineRef ctline = CTLineCreateWithAttributedString(mastr);
        CFRelease(mastr);
        retval = CTLineGetOffsetForStringIndex(ctline, 2, null);
        CFRelease(ctline);
        return retval;
    }

    /// Ported from `width(const UniChar*, int)`.
    double width(const(UniChar)* txt, int n)
    {
        double retval = 0;
        UniChar uni;
        auto fl_fontsize = valid_font_descriptor();
        for (int i = 0; i < n; i++)
        { // loop over txt
            uni = txt[i];
            if (uni >= 0xD800 && uni <= 0xDBFF)
            { // handles the surrogate range
                retval += surrogate_width(&txt[i], fl_fontsize);
                i++; // because a pair of UniChar's represent a single character
                continue;
            }
            if (i + 1 < n && txt[i + 1] >= 0xFE00 && txt[i + 1] <= 0xFE0F)
            { // handles variation selectors
                CFStringRef substr = CFStringCreateWithCharacters(null, txt + i, 2);
                retval += variation_selector_width(substr, fl_fontsize);
                CFRelease(substr);
                i++;
                continue;
            }
            enum int block = 0x10000 / 512; // block size
            // r: index of the character block containing uni
            uint r = uni >> 7; // change 7 if sizeof(width) is changed
            if (!fl_fontsize.width[r])
            { // this character block has not been hit yet
                // allocate memory to hold width of each character in the block
                fl_fontsize.width[r] = cast(float*) malloc(float.sizeof * block);
                UniChar ii = cast(UniChar)(r * block);
                CGSize advance_size;
                CGGlyph glyph;
                for (int j = 0; j < block; j++)
                { // loop over the block
                    // ii spans all characters of this block
                    bool b = CTFontGetGlyphsForCharacters(fl_fontsize.fontref, &ii, &glyph, 1);
                    if (b)
                        CTFontGetAdvancesForGlyphs(fl_fontsize.fontref, kCTFontOrientationHorizontal,
                            &glyph, &advance_size, 1);
                    else
                        advance_size.width = -1e9; // calculate this later
                    // the width of one character of this block of characters
                    fl_fontsize.width[r][j] = advance_size.width;
                    ii++;
                }
            }
            // sum the widths of all characters of txt
            double wdt = fl_fontsize.width[r][uni & (block - 1)];
            if (wdt == cast(float) -1e9)
            {
                CGSize advance_size;
                CGGlyph glyph;
                CTFontRef font2 = fl_fontsize.fontref;
                bool must_release = false;
                bool b = CTFontGetGlyphsForCharacters(font2, &uni, &glyph, 1);
                if (!b)
                { // the current font doesn't contain this char
                    CFStringRef str = CFStringCreateWithCharactersNoCopy(null, &uni, 1, kCFAllocatorNull);
                    // find a font that contains it
                    font2 = CTFontCreateForString(font2, str, CFRangeMake(0, 1));
                    must_release = true;
                    CFRelease(str);
                    b = CTFontGetGlyphsForCharacters(font2, &uni, &glyph, 1);
                }
                if (b) CTFontGetAdvancesForGlyphs(font2, kCTFontOrientationHorizontal, &glyph, &advance_size, 1);
                else advance_size.width = 0.0;
                // the width of the 'uni' character
                wdt = fl_fontsize.width[r][uni & (block - 1)] = advance_size.width;
                if (must_release) CFRelease(font2);
            }
            retval += wdt;
        }
        return retval;
    }

    /// Ported from `text_extents()`. Measures against a scratch bitmap
    /// context when no drawing context is current.
    void textExtents(const(char)[] str8, int n, out int dx, out int dy, out int w, out int h)
    {
        auto fl_fontsize = valid_font_descriptor();
        if (n > str8.length) n = cast(int) str8.length;
        auto txt = mac_Utf8_to_Utf16(str8[0 .. n]);
        CFStringRef str16 = CFStringCreateWithCharactersNoCopy(null, cast(const(UniChar)*) txt.ptr,
            txt.length, kCFAllocatorNull);
        CFDictionarySetValue(attributes, kCTFontAttributeName, fl_fontsize.fontref);
        CFAttributedStringRef mastr = CFAttributedStringCreate(kCFAllocatorDefault, str16, attributes);
        CFRelease(str16);
        CTLineRef ctline = CTLineCreateWithAttributedString(mastr);
        CFRelease(mastr);
        CGContextRef gc = gc_ ? gc_ : scratchContext();
        CGContextSetTextPosition(gc, 0, 0);
        CGContextSetShouldAntialias(gc, true);
        CGRect rect = CTLineGetImageBounds(ctline, gc);
        CGContextSetShouldAntialias(gc, false);
        CFRelease(ctline);
        dx = cast(int) floor(rect.origin.x + 0.5);
        dy = cast(int) floor(-rect.origin.y - rect.size.height + 0.5);
        w = cast(int)(rect.size.width + 0.5);
        h = cast(int)(rect.size.height + 0.5);
    }

    private static CGContextRef scratch_;
    private static CGContextRef scratchContext()
    {
        if (!scratch_)
        {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            scratch_ = CGBitmapContextCreate(null, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
            CGColorSpaceRelease(cs);
        }
        return scratch_;
    }

    /// Ported from the file-scope `flcolortocgcolor()`.
    private static CGColorRef flcolortocgcolor(Color i)
    {
        ubyte r, g, b;
        getColor(i, r, g, b);
        CGFloat[4] components = [r / 255.0f, g / 255.0f, b / 255.0f, 1.0];
        static CGColorSpaceRef cspace = null;
        if (cspace == null)
            cspace = CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB);
        return CGColorCreate(cspace, components.ptr);
    }

    /// Ported from `draw(const char*, int, float, float)`.
    void draw(const(char)[] str, int n, float x, float y)
    {
        if (!gc_ || n <= 0) return;
        auto fl_fontsize = valid_font_descriptor();
        if (n > str.length) n = cast(int) str.length;
        // convert to UTF-16 first
        auto uniStr = mac_Utf8_to_Utf16(str[0 .. n]).dup;
        CGContextRef gc = gc_;
        CFMutableStringRef str16 = CFStringCreateMutableWithExternalCharactersNoCopy(null,
            cast(UniChar*) uniStr.ptr, uniStr.length, uniStr.length, kCFAllocatorNull);
        if (str16 == null) return; // shd not happen
        CGColorRef color = flcolortocgcolor(color_);
        CFDictionarySetValue(attributes, kCTFontAttributeName, fl_fontsize.fontref);
        CFDictionarySetValue(attributes, kCTForegroundColorAttributeName, color);
        CFAttributedStringRef mastr = CFAttributedStringCreate(kCFAllocatorDefault, str16, attributes);
        CFRelease(str16);
        CFRelease(color);
        CTLineRef ctline = CTLineCreateWithAttributedString(mastr);
        CFRelease(mastr);
        CGContextSetTextMatrix(gc, font_mx);
        CGContextSetTextPosition(gc, x, y);
        CGContextSetShouldAntialias(gc, true);
        CTLineDraw(ctline, gc);
        CGContextSetShouldAntialias(gc, false);
        CFRelease(ctline);
    }

    /// The `built_in_table_PS[]` PostScript font names, FLTK's 16 fonts.
    static immutable string[16] builtInFonts = [
        "ArialMT", "Arial-BoldMT", "Arial-ItalicMT", "Arial-BoldItalicMT",
        "Courier", "Courier-Bold", "Courier-Oblique", "Courier-BoldOblique",
        "TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "TimesNewRomanPS-ItalicMT",
        "TimesNewRomanPS-BoldItalicMT", "Symbol", "Monaco",
        "AndaleMono", // there is no bold Monaco font on standard Mac
        "ZapfDingbatsITC",
    ];

    /// Ported from `set_fonts()`: the PostScript names of every installed
    /// font, sorted by family and then regular, bold, italic, bold italic.
    static string[] installedFontNames()
    {
        import std.algorithm.sorting : sort;

        int[1] value = [1];
        const(void)* key = kCTFontCollectionRemoveDuplicatesOption;
        CFNumberRef one = CFNumberCreate(null, kCFNumberIntType, value.ptr);
        const(void)* val = one;
        CFDictionaryRef dict = CFDictionaryCreate(null, &key, &val, 1, null, null);
        CTFontCollectionRef fcref = CTFontCollectionCreateFromAvailableFonts(dict);
        CFRelease(dict);
        CFRelease(one);
        CFArrayRef arrayref = CTFontCollectionCreateMatchingFontDescriptors(fcref);
        CFRelease(fcref);
        CFIndex count = CFArrayGetCount(arrayref);
        string[] tabfontnames;
        foreach (i; 0 .. count)
        {
            auto fdesc = cast(CTFontDescriptorRef) CFArrayGetValueAtIndex(arrayref, i);
            CTFontRef font = CTFontCreateWithFontDescriptor(fdesc, 0.0, null);
            CFStringRef cfname = CTFontCopyPostScriptName(font);
            CFRelease(font);
            CFDataRef cfdata = CFStringCreateExternalRepresentation(null, cfname, kCFStringEncodingUTF8, '?');
            CFIndex l = CFDataGetLength(cfdata);
            tabfontnames ~= (cast(const(char)*) CFDataGetBytePtr(cfdata))[0 .. l].idup;
            CFRelease(cfdata);
            CFRelease(cfname);
        }
        CFRelease(arrayref);
        tabfontnames.sort!((a, b) => name_compare(a, b) < 0);
        return tabfontnames;
    }

    /// Ported from `skip()`: skips over bold/italic/oblique qualifiers
    /// part of PostScript font names.
    private static size_t skip(string p, size_t i, ref int derived)
    {
        import std.algorithm.searching : startsWith;

        auto s = p[i .. $];
        if (s.startsWith("-BoldItalic")) { derived = 3; return i + 11; }
        if (s.startsWith("-BoldOblique")) { derived = 3; return i + 12; }
        if (s.startsWith("-Bold")) { derived = 1; return i + 5; }
        if (s.startsWith("-Italic")) { derived = 2; return i + 7; }
        if (s.startsWith("-Oblique")) { derived = 2; return i + 8; }
        if (s.startsWith("-Regular")) return i + 8;
        if (s.startsWith("-Roman")) return i + 6;
        return i;
    }

    /// Ported from `name_compare()`: compares font family names ignoring
    /// bold, italic and oblique qualifiers; identical families are
    /// ordered regular, bold, italic, bolditalic.
    private static int name_compare(string n1, string n2)
    {
        int derived1 = 0, derived2 = 0;
        size_t i = 0, j = 0;
        while (true)
        {
            if (i < n1.length && n1[i] == '-') i = skip(n1, i, derived1);
            if (j < n2.length && n2[j] == '-') j = skip(n2, j, derived2);
            char c1 = i < n1.length ? n1[i] : 0;
            char c2 = j < n2.length ? n2[j] : 0;
            if (c1 < c2) return -1;
            if (c1 > c2) return +1;
            if (c1 == 0) return derived1 - derived2;
            i++;
            j++;
        }
    }

    // -- Fl_Quartz_Graphics_Driver_image.cxx --------------------------

    private extern (C) static void dataReleaseCB(void* info, const(void)* data, size_t size) nothrow @nogc
    {
        free(cast(void*) data);
    }

    /// Ported from `innards()` (no callback form: fldtk's callback image
    /// drawing collects the lines first, see `fl.draw.drawImage()`).
    private void innards(const(ubyte)* buf, int X, int Y, int W, int H, int delta, int linedelta)
    {
        import std.math : abs;

        if (!gc_ || buf is null || W <= 0 || H <= 0 || delta == 0) return;
        if (!linedelta) linedelta = W * abs(delta);

        if (delta < 0) buf -= (W - 1) * (-delta);
        if (linedelta < 0) buf -= (H - 1) * abs(linedelta);
        // Always duplicate the image data because Quartz delays using that data which may have
        // been released when used (see #1372).
        size_t rowBytes = W * abs(delta);
        ubyte* tmpBuf = cast(ubyte*) malloc(H * rowBytes);
        ubyte* p = tmpBuf;
        for (int i = 0; i < H; i++)
        {
            memcpy(p, buf + i * abs(linedelta), rowBytes);
            p += rowBytes;
        }
        // create an image context
        CGColorSpaceRef lut = abs(delta) <= 2 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB();
        CGDataProviderRef src = CGDataProviderCreateWithData(null, tmpBuf, rowBytes * H, &dataReleaseCB);
        CGImageRef img = CGImageCreate(W, H, 8, 8 * abs(delta), rowBytes, lut,
            (abs(delta) & 1) ? kCGImageAlphaNone : kCGImageAlphaLast, src, null, false,
            kCGRenderingIntentDefault);
        CGColorSpaceRelease(lut);
        CGDataProviderRelease(src);
        // draw the image into the destination context
        if (img)
        {
            CGContextSaveGState(gc_);
            CGContextTranslateCTM(gc_, X, Y);
            if (linedelta < 0)
            {
                CGContextTranslateCTM(gc_, 0, H - 1);
                CGContextScaleCTM(gc_, 1, -1);
            }
            if (delta < 0)
            {
                CGContextTranslateCTM(gc_, W - 1, 0);
                CGContextScaleCTM(gc_, -1, 1);
            }
            draw_CGImage(img, 0, 0, W, H, 0, 0, W, H);
            CGImageRelease(img);
            CGContextRestoreGState(gc_);
        }
    }

    /// Ported from `draw_image(const uchar*, ...)`.
    override void drawImage(const(ubyte)* buf, int x, int y, int w, int h, int d, int l)
    {
        innards(buf, x, y, w, h, d, l);
    }

    /// `draw_rgb()`'s drawing: the `dataW` x `dataH` pixels stretched
    /// over the FLTK-unit box `(x, y, w, h)`.
    override void drawImageScaled(const(ubyte)* buf, int dataW, int dataH, int d, int l,
        int x, int y, int w, int h)
    {
        if (!gc_ || buf is null || dataW <= 0 || dataH <= 0 || d <= 0 || d > 4) return;
        CGImageRef cgimg = createCGImage(buf, dataW, dataH, d, l);
        if (cgimg)
        {
            draw_CGImage(cgimg, x, y, w, h, 0, 0, w, h);
            CGImageRelease(cgimg);
        }
    }

    /// Ported from `cache(Fl_RGB_Image*)`, keeping a copy of the pixels
    /// (FLTK's `PRINTER` branch), since fldtk's buffers are temporary.
    static CGImageRef createCGImage(const(ubyte)* buf, int dataW, int dataH, int d, int l)
    {
        int ld = l ? l : dataW * d;
        CGColorSpaceRef lut = d <= 2 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB();
        size_t total = cast(size_t) ld * dataH;
        void* copy = malloc(total);
        memcpy(copy, buf, total);
        CGDataProviderRef src = CGDataProviderCreateWithData(null, copy, total, &dataReleaseCB);
        CGImageRef cgimg = CGImageCreate(dataW, dataH, 8, d * 8, ld, lut,
            (d & 1) ? kCGImageAlphaNone : kCGImageAlphaLast, src, null, false, kCGRenderingIntentDefault);
        CGColorSpaceRelease(lut);
        CGDataProviderRelease(src);
        return cgimg;
    }

    /// Ported from `create_bitmask()`.
    static CGImageRef create_bitmask(int w, int h, const(ubyte)* array)
    {
        static immutable ubyte[16] reverse = /* Bit reversal lookup table */
            [0x00, 0x88, 0x44, 0xcc, 0x22, 0xaa, 0x66, 0xee, 0x11, 0x99, 0x55, 0xdd, 0x33, 0xbb, 0x77, 0xff];
        int rowBytes = (w + 7) >> 3;
        ubyte* bmask = cast(ubyte*) malloc(rowBytes * h);
        ubyte* dst = bmask;
        const(ubyte)* src = array;
        for (int i = rowBytes * h; i > 0; i--, src++)
            *dst++ = cast(ubyte)(((reverse[*src & 0x0f] & 0xf0) | (reverse[(*src >> 4) & 0x0f] & 0x0f)) ^ 0xff);
        CGDataProviderRef srcp = CGDataProviderCreateWithData(null, bmask, rowBytes * h, &dataReleaseCB);
        CGImageRef id_ = CGImageMaskCreate(w, h, 1, 1, rowBytes, srcp, null, false);
        CGDataProviderRelease(srcp);
        return id_;
    }

    /// Ported from `draw_bitmap()`.
    override void drawBitmap(const(ubyte)* bits, int dataW, int dataH, int x, int y, int w, int h, int cx, int cy)
    {
        if (!gc_ || bits is null || w <= 0 || h <= 0) return;
        CGImageRef mask = create_bitmask(dataW, dataH, bits);
        if (mask)
        {
            draw_CGImage(mask, x, y, w, h, cx, cy, dataW, dataH);
            CGImageRelease(mask);
        }
    }

    /// Ported from `draw_CGImage()`: draws the `sw` x `sh` image `cgimg`
    /// with its point `(srcx, srcy)` at `(x, y)`, clipped to `(x, y, w, h)`.
    void draw_CGImage(CGImageRef cgimg, int x, int y, int w, int h, int srcx, int srcy, int sw, int sh)
    {
        CGRect rect = CGRectMake(x, y, w, h);
        CGContextSaveGState(gc_);
        CGContextClipToRect(gc_, CGRectOffset(rect, -0.5, -0.5));
        // move graphics context to origin of vertically reversed image
        // The 0.5 here cancels the 0.5 offset present in Quartz graphics contexts.
        // Thus, image and surface pixels are in phase.
        CGContextTranslateCTM(gc_, rect.origin.x - srcx - 0.5, rect.origin.y - srcy + sh - 0.5);
        CGContextScaleCTM(gc_, 1, -1);
        CGContextDrawImage(gc_, CGRectMake(0, 0, sw, sh), cgimg);
        CGContextRestoreGState(gc_);
    }

    /// Ported from `copy_offscreen()`: draws `(srcx, srcy, w, h)` of the
    /// bitmap context `src` at `(x, y)`, all in FLTK units. `s` is the
    /// offscreen's pixels per FLTK unit, which FLTK reads from the
    /// offscreen's CTM: fldtk sets that CTM only while the offscreen is
    /// current (`fl.draw.beginOffscreen()`).
    void copy_offscreen(int x, int y, int w, int h, CGContextRef src, int srcx, int srcy, float s)
    {
        if (!gc_ || !src || s <= 0) return;
        int sw = cast(int) CGBitmapContextGetWidth(src);
        int sh = cast(int) CGBitmapContextGetHeight(src);
        CGImageRef img = CGBitmapContextCreateImage(src);
        draw_CGImage(img, x, y, w, h, srcx, srcy, cast(int)(sw / s), cast(int)(sh / s));
        CGImageRelease(img);
    }
}
