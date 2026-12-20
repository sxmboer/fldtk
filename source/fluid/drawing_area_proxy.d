/*
 * The stand-in shown on the design canvas for a `GlWindow` or a
 * `CairoWindow`: an area of the window's size, framed, with the kind of
 * drawing that goes there written in its middle. What the area shows in
 * the program is drawn by the program's own draw callback
 * (`setDrawCb()`), so the canvas has nothing more to show. Generated
 * code creates the real class; only the canvas uses this one.
 */
module fluid.drawing_area_proxy;

import fl;

final class DrawingAreaProxy : Box
{
    private string caption_;
    private bool dark_;

    /// `gl`: an OpenGL area (dark), else a Cairo area (light).
    this(int x, int y, int w, int h, bool gl)
    {
        super(x, y, w, h);
        box(Boxtype.downBox);
        dark_ = gl;
        caption_ = gl ? "OpenGL drawing" : "Cairo drawing";
    }

    protected override void draw()
    {
        immutable Color face = dark_ ? rgbColor(32, 32, 40) : white;
        drawBox(box(), face);
        int X = x() + boxDx(box()), Y = y() + boxDy(box());
        int W = w() - boxDw(box()), H = h() - boxDh(box());
        pushClip(X, Y, W, H);
        // A cross from corner to corner, as an empty drawing area.
        fl_color(dark_ ? rgbColor(70, 70, 85) : rgbColor(225, 225, 225));
        fl_line(X, Y, X + W - 1, Y + H - 1);
        fl_line(X, Y + H - 1, X + W - 1, Y);
        fl_font(helveticaItalic, 12);
        fl_color(dark_ ? rgbColor(190, 190, 205) : gray0 + 12);
        fl_draw(caption_, X, Y, W, H, alignCenter);
        popClip();
    }
}
