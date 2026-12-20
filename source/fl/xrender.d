/*
 * Minimal `extern(C)` bindings for libXrender (X11/extensions/Xrender.h):
 * what `fl.draw` needs to blend an image with alpha onto a window or
 * offscreen pixmap on the X server, `XRenderComposite()` with
 * `PictOpOver`. Infrastructure, not a port of an FLTK header -- the same
 * role as `fl.xlib` and `fl.xft`, which declare the Xlib types used here
 * and the `XRenderColor` struct Xft takes. libXrender is installed
 * wherever Xft is, which depends on it.
 */
module fl.xrender;

version (linux):

import core.stdc.config : c_ulong;

import fl.xlib : Bool, Colormap, Display, Drawable, Visual, XID, XRectangle;

extern (C):
@nogc:
nothrow:

alias Picture = XID;
alias PictFormat = XID;

/// The channel layout of a direct-colour `XRenderPictFormat`.
struct XRenderDirectFormat
{
    short red, redMask;
    short green, greenMask;
    short blue, blueMask;
    short alpha, alphaMask;
}

/// A picture format: how the pixels of a drawable are laid out.
struct XRenderPictFormat
{
    PictFormat id;
    int type;
    int depth;
    XRenderDirectFormat direct;
    Colormap colormap;
}

/// `XRenderFindStandardFormat()`'s formats.
enum int PictStandardARGB32 = 0;
enum int PictStandardRGB24 = 1;

/// Compositing operators for `XRenderComposite()`.
enum int PictOpSrc = 1;
enum int PictOpOver = 3;

/// Whether the display has the RENDER extension.
Bool XRenderQueryExtension(Display* dpy, int* eventBase, int* errorBase);

/// The picture format of windows of visual `visual`.
XRenderPictFormat* XRenderFindVisualFormat(Display* dpy, const(Visual)* visual);

/// One of the standard formats (`PictStandardARGB32`, ...).
XRenderPictFormat* XRenderFindStandardFormat(Display* dpy, int format);

/// A picture drawing into `drawable` in `format`. `attributes` is an
/// `XRenderPictureAttributes*`; this binding only passes null, with
/// `valueMask` 0.
Picture XRenderCreatePicture(Display* dpy, Drawable drawable, const(XRenderPictFormat)* format,
                             c_ulong valueMask, const(void)* attributes);

void XRenderFreePicture(Display* dpy, Picture picture);

/// Clips what is drawn into `picture` to the rectangles, offset by
/// (xOrigin, yOrigin).
void XRenderSetPictureClipRectangles(Display* dpy, Picture picture, int xOrigin, int yOrigin,
                                     const(XRectangle)* rects, int n);

/// Composites the `width` x `height` area of `src` at (srcX, srcY) onto
/// `dst` at (dstX, dstY) with operator `op`; `mask` may be 0 (None).
void XRenderComposite(Display* dpy, int op, Picture src, Picture mask, Picture dst,
                      int srcX, int srcY, int maskX, int maskY, int dstX, int dstY,
                      uint width, uint height);
