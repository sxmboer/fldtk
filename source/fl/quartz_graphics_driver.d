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
 * Deviations from FLTK:
 *  - fldtk's clip stack holds single rectangles (see `fl.draw.pushClip()`),
 *    so the `flCocoaRegion` rectangle lists become one `CGRect` per level.
 *  - An image's CGImage is kept in the image's `Image.driverCache_`
 *    (`drawImageCached()`), FLTK's `Fl_RGB_Image::id_`, and always made
 *    from a copy of the pixels, which the GC can't free under Quartz.
 *    A bitmap's mask is kept in its `id` slot (`fl.draw.drawBitmapFixed()`).
 *  - Dash lengths are doubles: FLTK stores them in a `char`, which wraps
 *    for line widths of 43 and more.
 */
module fl.quartz_graphics_driver;

version (OSX):

import core.stdc.stdlib : malloc, free;
import std.math : PI, floor, fabs;

import fl.quartz;
import fl.graphics_driver : GraphicsDriver, Point;
import fl.enumerations : Color, Font, Fontsize, helvetica, normalSize,
    lineSolid, lineDash, lineDot, lineDashDot, lineDashDotDot;
import fl.core : currentScale, getColor;

/// Port of `Fl_Quartz_Font_Descriptor` (`Fl_Font.H`): a CoreText font at
/// one size, with its ascent and descent and a table of character
/// widths, filled on demand 128 characters at a time.
final class QuartzFontDescriptor
{
    CTFontRef fontref;
    short ascent, descent;
    /// The width of 'W', for characters no font has.
    short qWidth;

    enum blockSize = 128;
    /// The widths of the BMP characters, one block of `blockSize` per
    /// 128 code points, null until a character in it is measured; NaN for
    /// a character the font lacks, measured in a substitute when needed.
    private float[][0x10000 / blockSize] widths_;

    /// Ported from `Fl_Quartz_Font_Descriptor()` and
    /// `Fl_Quartz_Graphics_Driver::descriptor_init()`.
    this(string name, Fontsize size)
    {
        import std.string : toStringz;

        CFStringRef str = CFStringCreateWithCString(null, name.toStringz, kCFStringEncodingUTF8);
        scope (exit) CFRelease(str);
        fontref = CTFontCreateWithName(str, size, null);
        static immutable UniChar[2] wDot = ['W', '.'];
        CGGlyph[2] glyph;
        CTFontGetGlyphsForCharacters(fontref, wDot.ptr, glyph.ptr, 2);
        CGSize[2] advances;
        CTFontGetAdvancesForGlyphs(fontref, kCTFontOrientationHorizontal, glyph.ptr, advances.ptr, 2);
        double w = advances[0].width;
        if (fabs(advances[0].width - advances[1].width) < 1E-2)
        { // a fixed-width font: rescaled slightly, so the character width is a whole number
            CFRelease(fontref);
            fontref = CTFontCreateWithName(str, size / (w / floor(w + 0.5)), null);
            w = CTFontGetAdvancesForGlyphs(fontref, kCTFontOrientationHorizontal, glyph.ptr, null, 1);
        }
        ascent = cast(short)(CTFontGetAscent(fontref) + 0.5);
        descent = cast(short)(CTFontGetDescent(fontref) + 0.5);
        qWidth = cast(short)(w + 0.5);
        QuartzGraphicsDriver.initAttributes();
        if (ascent == 0)
        { // this may happen with some third party fonts
            static immutable UniChar[2] wj = ['W', 'j'];
            CFStringRef sample = CFStringCreateWithCharacters(null, wj.ptr, 2);
            scope (exit) CFRelease(sample);
            CTLineRef line = QuartzGraphicsDriver.textLine(sample, fontref);
            scope (exit) CFRelease(line);
            CGFloat lineAscent, lineDescent;
            CTLineGetTypographicBounds(line, &lineAscent, &lineDescent, null);
            ascent = cast(short)(lineAscent + 0.5);
            descent = cast(short)(lineDescent + 0.5);
        }
    }

    ~this()
    {
        if (fontref) CFRelease(fontref);
    }

    /// The block of widths holding the BMP character `c`'s, measured now
    /// if it wasn't yet.
    float[] widthBlock(wchar c)
    {
        auto block = &widths_[c / blockSize];
        if (*block is null)
        {
            *block = new float[blockSize];
            foreach (j, ref width; *block)
            {
                UniChar ch = cast(UniChar)(c / blockSize * blockSize + j);
                CGGlyph glyph;
                width = CTFontGetGlyphsForCharacters(fontref, &ch, &glyph, 1)
                    ? CTFontGetAdvancesForGlyphs(fontref, kCTFontOrientationHorizontal, &glyph, null, 1)
                    : float.nan;
            }
        }
        return *block;
    }
}

/// Port of `Fl_Quartz_Graphics_Driver`.
class QuartzGraphicsDriver : GraphicsDriver
{
    protected CGContextRef gc_;
    protected bool highResolution_;
    protected float lineWidth_ = 1.0f;
    protected CGLineCap lineCap_ = kCGLineCapButt;
    protected CGLineJoin lineJoin_ = kCGLineJoinMiter;
    protected CGFloat[16] pattern_;
    protected int patternSize_;
    private Color color_;
    /// The clip stack, one rectangle per level, in place of FLTK's
    /// `flCocoaRegion` rectangle lists (fldtk clips to single rectangles,
    /// see `fl.draw.pushClip()`). An empty rectangle clips everything away.
    private CGRect[] clipStack_;

    /// `has_feature(PRINTER)`: true for a `QuartzPrinterGraphicsDriver`,
    /// which draws to a printed page or to the clipboard's PDF.
    protected bool printer_;

    // -- Fl_Quartz_Graphics_Driver.cxx --------------------------------

    /// Ported from `Fl_Quartz_Graphics_Driver::gc(void*)`: the context
    /// every primitive draws into. Setting it also resets this driver's
    /// clip stack, as `make_current()`'s `fl_clip_region(0)` does.
    void gc(CGContextRef ctxt)
    {
        gc_ = ctxt;
        clipStack_ = null;
    }

    CGContextRef gc() { return gc_; }

    void highResolution(bool b) { highResolution_ = b; }
    bool highResolution() const { return highResolution_; }

    /// The clip stack, saved and restored around drawing to an offscreen
    /// (`fl.draw.beginOffscreen()`): each FLTK image surface has its own
    /// graphics driver, hence its own stack.
    package(fl) CGRect[] saveClipStack() { auto s = clipStack_; clipStack_ = null; return s; }
    package(fl) void restoreClipStack(CGRect[] s) { clipStack_ = s; }

    override int antialias() { return 1; }
    override void antialias(int state) { }

    override bool wantsUnscaledVertices() const { return true; }
    override bool resolutionIndependent() const { return true; }

    /// Ported from `fl_cgrectmake_cocoa()`: a CGRect matching exactly
    /// what is denoted x,y,w,h, for clipping purposes.
    static CGRect clipRectFor(int x, int y, int w, int h)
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

    void focusRect(int x, int y, int w, int h)
    {
        if (!gc_) return;
        CGContextSaveGState(gc_);
        scope (exit) CGContextRestoreGState(gc_);
        float s = scale();
        CGContextScaleCTM(gc_, 1 / s, 1 / s);
        CGFloat lw = (s >= 1 ? floor(s) : 1);
        CGContextSetLineWidth(gc_, lw);
        CGFloat[2] dots = [lw, lw];
        CGContextSetLineDash(gc_, 0, dots.ptr, 2);
        CGContextStrokeRect(gc_, CGRectMake(x * s, y * s, (w - 1) * s, (h - 1) * s));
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
        if (lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextStrokePath(gc_);
        if (lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void xyline(int x, int y, int x1)
    {
        if (!gc_) return;
        if (printer_ || lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y);
        CGContextStrokePath(gc_);
        if (highResolution() || scale() >= 2)
        {
            /* On retina displays, all xyline() and yxline() functions produce lines that are half-unit
             (or one pixel) too short at both ends. This is corrected by filling at both ends rectangles
             of size one unit by line-width.
             */
            CGContextFillRect(gc_, CGRectMake(x - 0.5, y - lineWidth_ / 2, 1, lineWidth_));
            CGContextFillRect(gc_, CGRectMake(x1 - 0.5, y - lineWidth_ / 2, 1, lineWidth_));
        }
        if (printer_ || lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void yxline(int x, int y, int y1)
    {
        if (!gc_) return;
        if (printer_ || lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x, y1);
        CGContextStrokePath(gc_);
        if (highResolution() || scale() >= 2)
        {
            CGContextFillRect(gc_, CGRectMake(x - lineWidth_ / 2, y - 0.5, lineWidth_, 1));
            CGContextFillRect(gc_, CGRectMake(x - lineWidth_ / 2, y1 - 0.5, lineWidth_, 1));
        }
        if (printer_ || lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void loop(int x, int y, int x1, int y1, int x2, int y2)
    {
        if (!gc_) return;
        if (lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextAddLineToPoint(gc_, x2, y2);
        CGContextClosePath(gc_);
        CGContextStrokePath(gc_);
        if (lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    override void loop(int x, int y, int x1, int y1, int x2, int y2, int x3, int y3)
    {
        if (!gc_) return;
        if (lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, true);
        CGContextMoveToPoint(gc_, x, y);
        CGContextAddLineToPoint(gc_, x1, y1);
        CGContextAddLineToPoint(gc_, x2, y2);
        CGContextAddLineToPoint(gc_, x3, y3);
        CGContextClosePath(gc_);
        CGContextStrokePath(gc_);
        if (lineWidth_ > 1.5f) CGContextSetShouldAntialias(gc_, false);
    }

    /// Ported from `overlay_rect()`.
    void overlayRect(int x, int y, int w, int h)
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
        CGContextSetLineWidth(gc_, lineWidth_);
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
            r = clipRectFor(x, y, w, h);
            if (clipStack_.length)
            {
                CGRect test = CGRectIntersection(clipStack_[$ - 1], r);
                r = CGRectIsEmpty(test) ? CGRectMake(0, 0, 0, 0) : test;
            }
        }
        else // make empty clip region:
            r = CGRectMake(0, 0, 0, 0);
        clipStack_ ~= r;
        restoreClip();
    }

    override void popClip()
    {
        if (clipStack_.length) clipStack_.length -= 1;
        restoreClip();
    }

    /// Ported from `restore_clip()`: back to the context's base state
    /// (saved by the window or offscreen when it became current), then
    /// color, line style and the top clip rectangle again.
    void restoreClip()
    {
        if (!gc_) return;
        CGContextRestoreGState(gc_);
        CGContextSaveGState(gc_);
        color(color_);
        restoreLineStyle();
        if (clipStack_.length) // apply program clip
            CGContextClipToRect(gc_, clipStack_[$ - 1]);
    }

    // -- Fl_Quartz_Graphics_Driver_line_style.cxx ---------------------

    void restoreLineStyle()
    {
        CGContextSetLineWidth(gc_, lineWidth_);
        CGContextSetLineCap(gc_, lineCap_);
        CGContextSetLineJoin(gc_, lineJoin_);
        CGContextSetLineDash(gc_, 0, patternSize_ ? pattern_.ptr : null, patternSize_);
    }

    override void lineStyle(int style, int width, const(ubyte)[] dashes)
    {
        static immutable CGLineCap[4] Cap = [kCGLineCapButt, kCGLineCapButt, kCGLineCapRound, kCGLineCapSquare];
        static immutable CGLineJoin[4] Join = [kCGLineJoinMiter, kCGLineJoinMiter, kCGLineJoinRound, kCGLineJoinBevel];
        if (width < 1) width = 1;
        lineWidth_ = cast(float) width;
        lineCap_ = Cap[(style >> 8) & 3];
        // when printing kCGLineCapSquare seems better for solid lines
        if (printer_ && style == lineSolid && dashes.length == 0)
            lineCap_ = kCGLineCapSquare;
        lineJoin_ = Join[(style >> 12) & 3];
        size_t n = 0;
        void put(CGFloat[] lengths...)
        {
            pattern_[n .. n + lengths.length] = lengths;
            n += lengths.length;
        }
        size_t nd = 0;
        while (nd < dashes.length && nd < pattern_.length && dashes[nd]) nd++;
        if (nd)
        {
            foreach (dash; dashes[0 .. nd]) put(dash);
        }
        else if (style & 0xff)
        {
            // lengths adjusted for the cap; FLTK stores them in a char, which
            // wraps for widths of 43 and more
            bool capped = (style & 0x200) != 0;
            CGFloat dash = capped ? 2 * width : 3 * width;
            CGFloat dot = capped ? 1 : width;
            CGFloat gap = capped ? 2 * width - 1 : width;
            switch (style & 0xff)
            {
            case lineDash: put(dash, gap); break;
            case lineDot: put(dot, gap); break;
            case lineDashDot: put(dash, gap, dot, gap); break;
            case lineDashDotDot: put(dash, gap, dot, gap, dot, gap); break;
            default: break;
            }
        }
        patternSize_ = cast(int) n;
        if (gc_) restoreLineStyle();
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
            scope (exit) CGContextRestoreGState(gc_);
            CGContextTranslateCTM(gc_, cx, cy);
            CGContextScaleCTM(gc_, w - 1.0f, h - 1.0f);
            CGContextAddArc(gc_, 0, 0, 0.5, a1, a2, 1);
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
            scope (exit) CGContextRestoreGState(gc_);
            CGContextTranslateCTM(gc_, cx, cy);
            CGContextScaleCTM(gc_, w, h);
            CGContextAddArc(gc_, 0, 0, 0.5, a1, a2, 1);
            CGContextAddLineToPoint(gc_, 0, 0);
            CGContextClosePath(gc_);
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
        endLineOrLoop(pts, true);
    }

    override void endLine(const(Point)[] pts)
    {
        endLineOrLoop(pts, false);
    }

    private void endLineOrLoop(const(Point)[] pts, bool isLoop)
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
        if (isLoop) CGContextClosePath(gc_);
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

    private static immutable CGAffineTransform textMatrix_ = CGAffineTransform(1, 0, 0, -1, 0, 0);

    /// The attributes of every text line: no kerning, so that a string's
    /// width is the sum of its characters' widths, which allows the fast
    /// `width()` below; the font, and the color when drawing, are set
    /// per line.
    private static CFMutableDictionaryRef attributes_;

    /// Creates `attributes_`, once (`descriptor_init()`).
    package(fl) static void initAttributes()
    {
        if (attributes_) return;
        float zero = 0;
        CFNumberRef zeroRef = CFNumberCreate(null, kCFNumberFloat32Type, &zero);
        scope (exit) CFRelease(zeroRef);
        attributes_ = CFDictionaryCreateMutable(kCFAllocatorDefault, 3,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionarySetValue(attributes_, kCTKernAttributeName, zeroRef);
    }

    private struct FontKey { Font face; Fontsize size; }
    private QuartzFontDescriptor[FontKey] fonts_;
    private QuartzFontDescriptor fontDescriptor_;

    /// Drops the cached descriptors of `fnum`, whose name changed
    /// (`Fl::set_font()`'s `font_name()` half).
    void invalidateFontCache(Font fnum)
    {
        foreach (key; fonts_.keys)
            if (key.face == fnum)
            {
                if (fonts_[key] is fontDescriptor_) fontDescriptor_ = null;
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

    /// The descriptor of `fnum` at `size`, made on first use (the
    /// file-scope `find()`).
    private QuartzFontDescriptor findDescriptor(Font fnum, Fontsize size)
    {
        auto key = FontKey(fnum, size);
        if (auto p = key in fonts_) return *p;
        return fonts_[key] = new QuartzFontDescriptor(fontNameOf(fnum), size);
    }

    /// Ported from `font(Fl_Font, Fl_Fontsize)`.
    void selectFont(Font fnum, Fontsize size)
    {
        fontDescriptor_ = fnum == -1 ? null : findDescriptor(fnum, size);
    }

    /// The current font, Helvetica at the normal size if none was
    /// selected yet (`valid_font_descriptor()`).
    private QuartzFontDescriptor validFontDescriptor()
    {
        if (fontDescriptor_ is null) selectFont(helvetica, normalSize);
        return fontDescriptor_;
    }

    int fontHeight()
    {
        auto fd = validFontDescriptor();
        return fd.ascent + fd.descent;
    }

    int fontDescent()
    {
        return validFontDescriptor().descent + 1;
    }

    int heightFor(Font face, Fontsize size)
    {
        auto fd = findDescriptor(face, size);
        return fd.ascent + fd.descent;
    }

    override void draw(const(char)[] str, int n, int x, int y)
    {
        draw(str, n, cast(float) x, y + 0.5f);
    }

    override void draw(int angle, const(char)[] str, int n, int x, int y)
    {
        if (!gc_) return;
        CGContextSaveGState(gc_);
        scope (exit) CGContextRestoreGState(gc_);
        CGContextTranslateCTM(gc_, x, y);
        CGContextRotateCTM(gc_, -angle * (PI / 180));
        draw(str, n, 0.0f, 0.0f);
    }

    void rtlDraw(const(char)[] c, int n, int x, int y)
    {
        int dx, dy, w, h;
        textExtents(c, n, dx, dy, w, h);
        draw(c, n, x - w - dx, y);
    }

    /// A CoreText line of `str` in `font` (and `color`, when drawing);
    /// the caller releases it.
    package(fl) static CTLineRef textLine(CFStringRef str, CTFontRef font, CGColorRef color = null)
    {
        CFDictionarySetValue(attributes_, kCTFontAttributeName, font);
        if (color) CFDictionarySetValue(attributes_, kCTForegroundColorAttributeName, color);
        CFAttributedStringRef attributed = CFAttributedStringCreate(kCFAllocatorDefault, str, attributes_);
        scope (exit) CFRelease(attributed);
        return CTLineCreateWithAttributedString(attributed);
    }

    /// The width of `txt[0 .. n]`, ported from `width(const char*, int)`:
    /// a text with several code points is measured as a whole, by
    /// CoreText; a single code point from the per-character table.
    double textWidth(const(char)[] txt, int n)
    {
        import fl.text_buffer : utf8Len1;

        if (n <= 0) return 0;
        if (n > txt.length) n = cast(int) txt.length;
        int len1 = utf8Len1(txt[0]);
        if (len1 > 0 && n > len1)
        {
            CFStringRef str = CFStringCreateWithBytes(null, cast(const(UInt8)*) txt.ptr, n,
                kCFStringEncodingUTF8, false);
            if (str)
            {
                scope (exit) CFRelease(str);
                CTLineRef line = textLine(str, validFontDescriptor().fontref);
                scope (exit) CFRelease(line);
                return CTLineGetTypographicBounds(line, null, null, null);
            }
        }
        return width(toUtf16(txt[0 .. n]));
    }

    /// The width of the code point `wc` (`width(unsigned int)`).
    double codepointWidth(dchar wc)
    {
        import std.utf : encode;

        wchar[2] utf16;
        return width(utf16[0 .. encode(utf16, wc)]);
    }

    /// `txt` in UTF-16, for CoreText (`mac_Utf8_to_Utf16()`). Malformed
    /// UTF-8 is read byte per character, as `fl_utf8toUtf16()` does.
    private static const(wchar)[] toUtf16(const(char)[] txt)
    {
        import std.algorithm.iteration : map;
        import std.array : array;
        import std.utf : toUTF16, UTFException;

        try return toUTF16(txt);
        catch (UTFException)
            return txt.map!(c => cast(wchar) c).array;
    }

    /// The advance of the glyph of `chars` (one character, possibly a
    /// surrogate pair) in `font`, or in the font CoreText substitutes
    /// when `font` lacks it; `missing` when no font has it.
    private static double glyphAdvance(CTFontRef font, const(wchar)[] chars, double missing)
    {
        auto uchars = cast(const(UniChar)*) chars.ptr;
        CGGlyph[2] glyphs;
        if (!CTFontGetGlyphsForCharacters(font, uchars, glyphs.ptr, chars.length))
        { // the current font doesn't contain this char: find a font that contains it
            CFStringRef str = CFStringCreateWithCharactersNoCopy(null, uchars, chars.length, kCFAllocatorNull);
            scope (exit) CFRelease(str);
            CTFontRef substitute = CTFontCreateForString(font, str, CFRangeMake(0, chars.length));
            scope (exit) CFRelease(substitute);
            if (!CTFontGetGlyphsForCharacters(substitute, uchars, glyphs.ptr, chars.length)) return missing;
            return CTFontGetAdvancesForGlyphs(substitute, kCTFontOrientationHorizontal, glyphs.ptr, null, 1);
        }
        return CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, glyphs.ptr, null, 1);
    }

    /// The width of a character followed by a variation selector
    /// (`variation_selector_width()`).
    private static double variationSelectorWidth(const(wchar)[] pair, QuartzFontDescriptor fd)
    {
        CFStringRef str = CFStringCreateWithCharacters(null, cast(const(UniChar)*) pair.ptr, 2);
        scope (exit) CFRelease(str);
        CTLineRef line = textLine(str, fd.fontref);
        scope (exit) CFRelease(line);
        return CTLineGetOffsetForStringIndex(line, 2, null);
    }

    /// The width of `txt`, the sum of its characters' widths, ported from
    /// `width(const UniChar*, int)`. The widths of the BMP characters come
    /// from the descriptor's table, filled 128 characters at a time.
    double width(const(wchar)[] txt)
    {
        import std.math : isNaN;

        double total = 0;
        auto fd = validFontDescriptor();
        for (size_t i = 0; i < txt.length; i++)
        {
            wchar uni = txt[i];
            if (uni >= 0xD800 && uni <= 0xDBFF && i + 1 < txt.length)
            { // a surrogate pair: a single character
                total += glyphAdvance(fd.fontref, txt[i .. i + 2], fd.qWidth);
                i++;
                continue;
            }
            if (i + 1 < txt.length && txt[i + 1] >= 0xFE00 && txt[i + 1] <= 0xFE0F)
            { // a variation selector
                total += variationSelectorWidth(txt[i .. i + 2], fd);
                i++;
                continue;
            }
            auto block = fd.widthBlock(uni);
            float* w = &block[uni % QuartzFontDescriptor.blockSize];
            if (isNaN(*w)) // a character this font doesn't have, measured in a substitute
                *w = glyphAdvance(fd.fontref, txt[i .. i + 1], 0);
            total += *w;
        }
        return total;
    }

    /// Ported from `text_extents()`: the bounds of the ink of `str8`.
    /// Measures against a scratch bitmap context when no drawing context
    /// is current.
    void textExtents(const(char)[] str8, int n, out int dx, out int dy, out int w, out int h)
    {
        auto fd = validFontDescriptor();
        if (n > str8.length) n = cast(int) str8.length;
        auto txt = toUtf16(str8[0 .. n]);
        CFStringRef str = CFStringCreateWithCharactersNoCopy(null, cast(const(UniChar)*) txt.ptr,
            txt.length, kCFAllocatorNull);
        scope (exit) CFRelease(str);
        CTLineRef line = textLine(str, fd.fontref);
        scope (exit) CFRelease(line);
        CGContextRef gc = gc_ ? gc_ : scratchContext();
        CGContextSetTextPosition(gc, 0, 0);
        CGContextSetShouldAntialias(gc, true);
        CGRect rect = CTLineGetImageBounds(line, gc);
        CGContextSetShouldAntialias(gc, false);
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
            scope (exit) CGColorSpaceRelease(cs);
            scratch_ = CGBitmapContextCreate(null, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
        }
        return scratch_;
    }

    /// The opaque CGColor of the FLTK color `i`; the caller releases it
    /// (`flcolortocgcolor()`).
    private static CGColorRef cgColorOf(Color i)
    {
        static CGColorSpaceRef cspace;
        if (!cspace) cspace = CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB);
        ubyte r, g, b;
        getColor(i, r, g, b);
        CGFloat[4] components = [r / 255.0, g / 255.0, b / 255.0, 1.0];
        return CGColorCreate(cspace, components.ptr);
    }

    /// Draws `str[0 .. n]` with its baseline's left end at `(x, y)`, in
    /// the current font and color (`draw(const char*, int, float, float)`).
    void draw(const(char)[] str, int n, float x, float y)
    {
        if (!gc_ || n <= 0) return;
        auto fd = validFontDescriptor();
        if (n > str.length) n = cast(int) str.length;
        auto txt = toUtf16(str[0 .. n]);
        CFStringRef utf16 = CFStringCreateWithCharacters(null, cast(const(UniChar)*) txt.ptr, txt.length);
        if (!utf16) return;
        scope (exit) CFRelease(utf16);
        CGColorRef color = cgColorOf(color_);
        scope (exit) CFRelease(color);
        CTLineRef line = textLine(utf16, fd.fontref, color);
        scope (exit) CFRelease(line);
        CGContextSetTextMatrix(gc_, textMatrix_);
        CGContextSetTextPosition(gc_, x, y);
        CGContextSetShouldAntialias(gc_, true);
        CTLineDraw(line, gc_);
        CGContextSetShouldAntialias(gc_, false);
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

        int one = 1;
        CFNumberRef oneRef = CFNumberCreate(null, kCFNumberIntType, &one);
        scope (exit) CFRelease(oneRef);
        const(void)* key = kCTFontCollectionRemoveDuplicatesOption;
        const(void)* value = oneRef;
        CFDictionaryRef options = CFDictionaryCreate(null, &key, &value, 1, null, null);
        scope (exit) CFRelease(options);
        CTFontCollectionRef collection = CTFontCollectionCreateFromAvailableFonts(options);
        scope (exit) CFRelease(collection);
        CFArrayRef descriptors = CTFontCollectionCreateMatchingFontDescriptors(collection);
        scope (exit) CFRelease(descriptors);

        string[] fontNames;
        foreach (i; 0 .. CFArrayGetCount(descriptors))
        {
            auto descriptor = cast(CTFontDescriptorRef) CFArrayGetValueAtIndex(descriptors, i);
            CTFontRef font = CTFontCreateWithFontDescriptor(descriptor, 0.0, null);
            scope (exit) CFRelease(font);
            CFStringRef name = CTFontCopyPostScriptName(font);
            scope (exit) CFRelease(name);
            CFDataRef utf8 = CFStringCreateExternalRepresentation(null, name, kCFStringEncodingUTF8, '?');
            scope (exit) CFRelease(utf8);
            fontNames ~= (cast(const(char)*) CFDataGetBytePtr(utf8))[0 .. CFDataGetLength(utf8)].idup;
        }
        fontNames.sort!((a, b) => compareFontNames(a, b) < 0);
        return fontNames;
    }

    /// Ported from `skip()`: the index in `name` past the bold, italic,
    /// oblique, regular or roman qualifier at `i`, setting `derived` to
    /// 1 (bold), 2 (italic) or 3 (both).
    private static size_t skipStyleSuffix(string name, size_t i, ref int derived)
    {
        import std.algorithm.searching : startsWith;

        static immutable suffixes = [
            ["-BoldItalic", "3"], ["-BoldOblique", "3"], ["-Bold", "1"], ["-Italic", "2"],
            ["-Oblique", "2"], ["-Regular", "0"], ["-Roman", "0"],
        ];
        foreach (s; suffixes)
            if (name[i .. $].startsWith(s[0]))
            {
                if (s[1] != "0") derived = s[1][0] - '0';
                return i + s[0].length;
            }
        return i;
    }

    /// Ported from `name_compare()`: compares font family names ignoring
    /// bold, italic and oblique qualifiers; identical families are
    /// ordered regular, bold, italic, bold italic.
    private static int compareFontNames(string n1, string n2)
    {
        int derived1 = 0, derived2 = 0;
        size_t i = 0, j = 0;
        while (true)
        {
            if (i < n1.length && n1[i] == '-') i = skipStyleSuffix(n1, i, derived1);
            if (j < n2.length && n2[j] == '-') j = skipStyleSuffix(n2, j, derived2);
            char c1 = i < n1.length ? n1[i] : 0;
            char c2 = j < n2.length ? n2[j] : 0;
            if (c1 != c2) return c1 < c2 ? -1 : 1;
            if (c1 == 0) return derived1 - derived2;
            i++;
            j++;
        }
    }

    // -- Fl_Quartz_Graphics_Driver_image.cxx --------------------------

    /// `size` bytes from the C heap, for a CGImage's data provider, which
    /// frees them with `freeCopiedData()` once CoreGraphics is done with
    /// them: Quartz may read image data after the draw call returns (see
    /// FLTK issue #1372), so it never reads a D buffer directly.
    private static ubyte[] allocImageData(size_t size)
    {
        return (cast(ubyte*) malloc(size))[0 .. size];
    }

    private extern (C) static void freeCopiedData(void* info, const(void)* data, size_t size) nothrow @nogc
    {
        free(cast(void*) data);
    }

    /// A CGImage of `rows` (a copy of them), `bpp` bytes per pixel: gray,
    /// gray and alpha, RGB or RGBA, as `fl_draw_image()` takes them.
    private static CGImageRef imageOfRows(ubyte[] rows, int w, int h, int bpp)
    {
        CGColorSpaceRef lut = bpp <= 2 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB();
        scope (exit) CGColorSpaceRelease(lut);
        CGDataProviderRef src = CGDataProviderCreateWithData(null, rows.ptr, rows.length, &freeCopiedData);
        scope (exit) CGDataProviderRelease(src);
        return CGImageCreate(w, h, 8, 8 * bpp, rows.length / h, lut,
            (bpp & 1) ? kCGImageAlphaNone : kCGImageAlphaLast, src, null, false, kCGRenderingIntentDefault);
    }

    /// A CGImage of a copy of `dataW` x `dataH` pixels of `d` bytes from
    /// `buf`, `l` bytes per row (0 for `dataW * d`); the caller releases
    /// it. Ported from `cache(Fl_RGB_Image*)`'s printer branch, which
    /// copies too.
    static CGImageRef createCGImage(const(ubyte)* buf, int dataW, int dataH, int d, int l)
    {
        size_t ld = l ? l : dataW * d;
        auto rows = allocImageData(ld * dataH);
        rows[] = buf[0 .. rows.length];
        return imageOfRows(rows, dataW, dataH, d);
    }

    /// Ported from `innards()`: draws `W` x `H` pixels of `d` bytes from
    /// `buf`, `l` bytes per row, at `(X, Y)`. A negative `d` or `l` flips
    /// the image horizontally or vertically, as in `fl_draw_image()`.
    /// (The callback form collects the rows first, see `fl.draw.drawImage()`.)
    private void drawPixels(const(ubyte)* buf, int X, int Y, int W, int H, int d, int l)
    {
        import std.math : abs;

        if (!gc_ || buf is null || W <= 0 || H <= 0 || d == 0) return;
        int bpp = abs(d);
        if (!l) l = W * bpp;
        if (d < 0) buf -= (W - 1) * bpp;
        if (l < 0) buf -= (H - 1) * abs(l);
        size_t rowBytes = W * bpp;
        auto rows = allocImageData(H * rowBytes);
        foreach (i; 0 .. H)
            rows[i * rowBytes .. (i + 1) * rowBytes] = buf[i * abs(l) .. i * abs(l) + rowBytes];
        CGImageRef img = imageOfRows(rows, W, H, bpp);
        if (!img) return;
        scope (exit) CGImageRelease(img);
        CGContextSaveGState(gc_);
        scope (exit) CGContextRestoreGState(gc_);
        CGContextTranslateCTM(gc_, X, Y);
        if (l < 0)
        {
            CGContextTranslateCTM(gc_, 0, H - 1);
            CGContextScaleCTM(gc_, 1, -1);
        }
        if (d < 0)
        {
            CGContextTranslateCTM(gc_, W - 1, 0);
            CGContextScaleCTM(gc_, -1, 1);
        }
        drawCGImage(img, 0, 0, W, H, 0, 0, W, H);
    }

    /// Ported from `draw_image(const uchar*, ...)`.
    override void drawImage(const(ubyte)* buf, int x, int y, int w, int h, int d, int l)
    {
        drawPixels(buf, x, y, w, h, d, l);
    }

    /// `draw_rgb()`'s drawing: the `dataW` x `dataH` pixels stretched
    /// over the FLTK-unit box `(x, y, w, h)`.
    override void drawImageScaled(const(ubyte)* buf, int dataW, int dataH, int d, int l,
        int x, int y, int w, int h)
    {
        Object cache;
        drawImageCached(buf, dataW, dataH, d, l, x, y, w, h, cache);
    }

    /// `drawImageScaled()` through the CGImage `cache` holds, made from
    /// `buf` if it holds none for it yet: an image keeps its CGImage
    /// between draws (`Image.driverCache_`), as `Fl_RGB_Image::id_` does
    /// (`Fl_Quartz_Graphics_Driver::draw_rgb()`/`cache()`).
    override void drawImageCached(const(ubyte)* buf, int dataW, int dataH, int d, int l,
        int x, int y, int w, int h, ref Object cache)
    {
        if (!gc_ || buf is null || dataW <= 0 || dataH <= 0 || d <= 0 || d > 4) return;
        auto cached = cast(QuartzImage) cache;
        if (cached is null || !cached.isOf(buf, dataW, dataH, d, l))
            cache = cached = new QuartzImage(buf, dataW, dataH, d, l);
        if (cached.image) drawCGImage(cached.image, x, y, w, h, 0, 0, w, h);
    }

    /// Ported from `create_bitmask()`: a CGImage mask of the 1-bit bitmap
    /// `bits` (rows of `(w + 7) / 8` bytes, the leftmost pixel in the low
    /// bit), painting where a bit is set.
    static CGImageRef createBitmask(int w, int h, const(ubyte)* bits)
    {
        static ubyte reversed(ubyte b) // the bits of b in reverse order
        {
            b = cast(ubyte)((b & 0xf0) >> 4 | (b & 0x0f) << 4);
            b = cast(ubyte)((b & 0xcc) >> 2 | (b & 0x33) << 2);
            return cast(ubyte)((b & 0xaa) >> 1 | (b & 0x55) << 1);
        }
        int rowBytes = (w + 7) >> 3;
        auto mask = allocImageData(rowBytes * h);
        foreach (i, ref b; mask)
            b = cast(ubyte)(reversed(bits[i]) ^ 0xff); // a mask paints where its samples are 0
        CGDataProviderRef src = CGDataProviderCreateWithData(null, mask.ptr, mask.length, &freeCopiedData);
        scope (exit) CGDataProviderRelease(src);
        return CGImageMaskCreate(w, h, 1, 1, rowBytes, src, null, false);
    }

    /// Ported from `draw_bitmap()`, for a bitmap with no cached mask.
    override void drawBitmap(const(ubyte)* bits, int dataW, int dataH, int x, int y, int w, int h, int cx, int cy)
    {
        if (!gc_ || bits is null || w <= 0 || h <= 0) return;
        CGImageRef mask = createBitmask(dataW, dataH, bits);
        if (!mask) return;
        scope (exit) CGImageRelease(mask);
        drawCGImage(mask, x, y, w, h, cx, cy, dataW, dataH);
    }

    /// Ported from `draw_CGImage()`: draws the `sw` x `sh` image `cgimg`
    /// with its point `(srcx, srcy)` at `(x, y)`, clipped to `(x, y, w, h)`.
    void drawCGImage(CGImageRef cgimg, int x, int y, int w, int h, int srcx, int srcy, int sw, int sh)
    {
        if (!gc_) return;
        CGRect rect = CGRectMake(x, y, w, h);
        CGContextSaveGState(gc_);
        scope (exit) CGContextRestoreGState(gc_);
        CGContextClipToRect(gc_, CGRectOffset(rect, -0.5, -0.5));
        // move graphics context to origin of vertically reversed image
        // The 0.5 here cancels the 0.5 offset present in Quartz graphics contexts.
        // Thus, image and surface pixels are in phase.
        CGContextTranslateCTM(gc_, rect.origin.x - srcx - 0.5, rect.origin.y - srcy + sh - 0.5);
        CGContextScaleCTM(gc_, 1, -1);
        CGContextDrawImage(gc_, CGRectMake(0, 0, sw, sh), cgimg);
    }

    /// Ported from `copy_offscreen()`: draws `(srcx, srcy, w, h)` of the
    /// bitmap context `src` at `(x, y)`, all in FLTK units. `s` is the
    /// offscreen's pixels per FLTK unit, which FLTK reads from the
    /// offscreen's CTM: fldtk sets that CTM only while the offscreen is
    /// current (`fl.draw.beginOffscreen()`).
    void copyOffscreen(int x, int y, int w, int h, CGContextRef src, int srcx, int srcy, float s)
    {
        if (!gc_ || !src || s <= 0) return;
        int sw = cast(int) CGBitmapContextGetWidth(src);
        int sh = cast(int) CGBitmapContextGetHeight(src);
        CGImageRef img = CGBitmapContextCreateImage(src);
        scope (exit) CGImageRelease(img);
        drawCGImage(img, x, y, w, h, srcx, srcy, cast(int)(sw / s), cast(int)(sh / s));
    }

    /// A CGImage of pixels drawn several times, for `drawImageCached()`:
    /// a copy of `dataW` x `dataH` pixels of `d` bytes, `l` bytes per row.
    static final class QuartzImage
    {
        CGImageRef image;
        /// The pixels it was made from. Also keeps that GC memory from
        /// being freed and reused for other pixels while this is cached,
        /// which `isOf()` would mistake for the same pixels.
        private const(ubyte)* source_;
        private int w_, h_, d_, l_;

        this(const(ubyte)* buf, int dataW, int dataH, int d, int l)
        {
            source_ = buf;
            w_ = dataW;
            h_ = dataH;
            d_ = d;
            l_ = l;
            image = createCGImage(buf, dataW, dataH, d, l);
        }

        /// Whether this was made from these pixels.
        bool isOf(const(ubyte)* buf, int dataW, int dataH, int d, int l) const
        {
            return buf is source_ && dataW == w_ && dataH == h_ && d == d_ && l == l_;
        }

        ~this()
        {
            if (image) CGImageRelease(image);
        }
    }
}

/// Ported from `Fl_Quartz_Printer_Graphics_Driver`: the Quartz driver of
/// `fl.printer.Printer` and `fl.widget_surface.CopySurface`. Lines are
/// antialiased, and solid lines get square caps.
class QuartzPrinterGraphicsDriver : QuartzGraphicsDriver
{
    this() { printer_ = true; }
}
