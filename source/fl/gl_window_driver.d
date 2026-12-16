/*
 * Port of `src/Fl_Gl_Window_Driver.H` + `src/Fl_Gl_Choice.cxx` +
 * `src/drivers/X11/Fl_X11_Gl_Window_Driver.{H,cxx}` (FLTK 1.5.0), merged into one module of free functions plus
 * module-level state, one concrete module per FLTK driver pair
 * rather than a virtual `Fl_Gl_Window_Driver`/`Fl_X11_Gl_Window_Driver`
 * hierarchy -- `fl.gl_choice` gets the same treatment. This mirrors the
 * existing `fl.platform_x11` <-> `fl.window` relationship exactly (free
 * functions operating on a
 * widget passed in, rather than a separate per-window driver object).
 * On Linux, each function forwards to `fl.wayland_gl_window_driver`
 * (EGL, the port of `Fl_Wayland_Gl_Window_Driver`) when the program runs
 * on the Wayland backend, as `fl.platform` does for windows.
 *
 * FLTK keeps most of this state as `static` members of
 * `Fl_Gl_Window_Driver` (`context_list`, `nContext`, `first`,
 * `cached_window`, `copy`) precisely because it's genuinely
 * process-global, shared across every `Fl_Gl_Window`/GL context in the
 * program -- not per-window state. That maps directly onto plain
 * module-level variables here, the same translation CONVENTIONS.md's
 * "D module-level variables are thread-local by default" note already
 * covers for other single-threaded-by-convention global state in this
 * port (GL context/window creation only ever happens on the main
 * thread here, matching FLTK's own single-threaded-GUI assumption
 * -- no `__gshared` needed).
 *
 * **Scope**: visual selection, context create/set/delete, buffer swap +
 * swap interval, `waitGL()`, `glStart()`, `glVisual()`, `getProcAddress()`,
 * `captureGlRectangle()`. (`Fl_Gl_Window_Driver::invalidate()`'s own
 * body is purely overlay-related bookkeeping, so it isn't ported here
 * at all; `fl.gl_window.GlWindow.invalidate()` implements the rest of
 * `Fl_Gl_Window::invalidate()` directly instead of calling into this
 * module.) GL text, both the texture path and the bitmap-font
 * display-list path (FLTK's `draw_string_legacy()`, `gl_bitmap_font()`,
 * `get_list()`), lives in `fl.gl`.
 * `switchToGl1()`/`switchBack()` are real, below -- called from
 * `GlWindow.drawBegin()`/`drawEnd()` whenever `mode() & modeOpengl3`. The
 * overlay methods
 * (`makeOverlay`/`hideOverlay`/`makeOverlayCurrent`/`redrawOverlay`/
 * `canDoOverlay`) live directly on `fl.gl_window.GlWindow` itself, not
 * this module, matching where `Fl_Gl_Window`'s own public methods of
 * the same names sit FLTK (only `swapBuffers()`'s
 * `glCopyPixels()`-based overlay-copy branch, from
 * `Fl_X11_Gl_Window_Driver::swap_buffers()`, actually lives in this
 * driver module -- see that function's own doc comment).
 *
 * **macOS (NSOpenGL) support**: ported from `Fl_Cocoa_Gl_Window_Driver`
 * (`src/drivers/Cocoa/Fl_Cocoa_Gl_Window_Driver.mm`), in the `version
 * (OSX)` block after `find()`: an `NSOpenGLContext` drawing into the
 * window's content view. macOS gives `modeOpengl3` windows a core
 * profile, without the fixed-function calls fldtk draws widgets with:
 * `afterShow()` adds a transparent GL1 view and context above the scene
 * for them, and `switchToGl1()`/`switchBack()` switch to it and back,
 * instead of detaching the GL3 shader as on Linux and Windows.
 *
 * **Windows (WGL) support**: ported from `Fl_WinAPI_Gl_Window_Driver`
 * (`src/drivers/WinAPI/Fl_WinAPI_Gl_Window_Driver.cxx`), matching this
 * module's own scope exactly -- the base-class-default methods that
 * file's real FLTK source confirms Windows never overrides at all
 * (`waitGL()`, `gl_visual()`'s X11-only `fl_visual`/`fl_colormap`
 * reassignment, `before_show()`) stay no-ops/base-behavior here too, not
 * guessed. **Real hardware overlay-plane support
 * (`Fl_WinAPI_Gl_Window_Driver`'s own `#if HAVE_GL_OVERLAY` block --
 * `wglDescribeLayerPlane()`/`wglSetLayerPaletteEntries()`/
 * `wglSwapLayerBuffers()`) is deliberately NOT ported**: it's a real,
 * separate mechanism from the software-simulated (`glCopyPixels()`-
 * based) overlay this port already has for X11, needs hardware/driver
 * support that's been effectively obsolete for decades, and FLTK's
 * own base-class fallback (no hardware overlay -- `can_do_overlay()`
 * returns false, `swap_buffers()`/`make_overlay_current()` skip the
 * `#if` block entirely) is exactly what X11 already uses here
 * unconditionally. So Windows reuses the *same* software-simulated
 * overlay path X11 does (`GlWindow`'s own `redrawOverlay()`/
 * `makeOverlayCurrent()`/etc, and this module's `swapBuffers()` below)
 * rather than a second, hardware-specific implementation -- observably
 * identical to a real Windows FLTK build on any GPU without a working
 * overlay plane, which by now is effectively all of them.
 */
module fl.gl_window_driver;

version (linux) version = FldtkGl;
version (Windows) version = FldtkGl;
version (OSX) version = FldtkGl;

version (FldtkGl):

import fl.opengl;
import fl.gl_choice : GlChoice;
import fl.enumerations : Mode, modeIndex, modeRgb8, modeAlpha, modeAccum, modeDouble,
    modeDepth32, modeDepth, modeStencil, modeStereo, modeMultisample;
import fl.window : FlWindow = Window;
import fl.image : RGBImage;

version (linux)
{
    import fl.glx;
    import fl.xlib : XVisualInfo, Colormap, Display, Window, AllocNone, XRootWindow,
        XCreateColormap;
    import platformX11 = fl.platform_x11;
    version (FLDTK_HAVE_WAYLAND)
    {
        import platform = fl.platform;
        import eglDriver = fl.wayland_gl_window_driver;

        /// Whether GL goes through EGL on Wayland rather than GLX.
        private bool onWayland() { return platform.backend() == platform.Backend.wayland; }
    }
    else
        private bool onWayland() { return false; }

    /// An OpenGL context (FLTK's `GLContext`): a `GLXContext` on X11, an
    /// `EGLContext` on Wayland.
    alias GLContext = void*;
}
else version (Windows)
{
    import core.sys.windows.windows;

    /// An OpenGL context (FLTK's `GLContext`), an `HGLRC` on Windows.
    alias GLContext = HGLRC;
}
else version (OSX)
{
    import fl.cocoa;
    import fl.quartz : CGRect;
    import fl.enumerations : modeOpengl3, modeSingle;
    import platformMac = fl.platform_macos;

    private extern (C) void* dlsym(void* handle, const(char)* symbol) nothrow @nogc;

    /// An OpenGL context (FLTK's `GLContext`): an `NSOpenGLContext` on
    /// macOS, kept as a pointer so that this type means the same thing
    /// in every module.
    alias GLContext = void*;
}

/// Ported from `Fl_Gl_Window::flush()`'s local `SWAP_TYPE` values
/// (`src/Fl_Gl_Window.cxx`) -- what's left in the back buffer after
/// `glXSwapBuffers()`. Only `undefined_`/`copy_` are reachable
/// (`swapType()` always returns `copy_` below, matching FLTK's own X11
/// driver default -- see that function's doc comment); the other two
/// exist so `fl.gl_window`'s real `flush()` port can use the same enum
/// without renumbering.
private enum : char
{
    undefined_ = 1,
    swap_ = 2,
    copy_ = 3,
    nodamage_ = 4,
}

/// `Fl_X11_Gl_Choice` in FLTK (a plain data holder, `vis`/
/// `colormap` on `GlChoice` itself -- see that module's doc comment).
private GlChoice first_;

/// `Fl_Gl_Window_Driver::context_list`/`nContext` -- every GL context
/// created by `createGlContext()`, in creation order. `context_list[0]`
/// (the *first* one ever created) is what every subsequently created
/// context shares display lists/textures with, matching FLTK's
/// `create_gl_context()` (`shared_ctx = context_list ? context_list[0]
/// : 0`).
private GLContext[] contextList_;

/// `Fl_Gl_Window_Driver::cached_window` -- de-dupes redundant
/// `glXMakeCurrent()` calls in `setGlContext()` when the same
/// (window, context) pair is already current.
private void* cachedWindow_;

/// The window made current last is no longer current
/// (`fl.wayland_gl_window_driver` switched contexts itself).
package(fl) void forgetCachedWindow()
{
    cachedWindow_ = null;
}

void addContext(GLContext ctx)
{
    if (!ctx) return;
    contextList_ ~= ctx;
}

void delContext(GLContext ctx)
{
    foreach (i, c; contextList_)
    {
        if (c == ctx)
        {
            contextList_ = contextList_[0 .. i] ~ contextList_[i + 1 .. $];
            break;
        }
    }
    // The last context took its display lists with it (FLTK calls
    // gl_remove_displaylist_fonts() here).
    if (contextList_.length == 0)
    {
        import fl.gl : forgetDisplaylistFonts;
        forgetDisplaylistFonts();
    }
}

/// Ported from `Fl_Gl_Window_Driver::find_begin()` -- searches already-
/// created choices for one matching this exact (mode, alist) pair
/// before `find()` goes to the trouble of calling `glXChooseVisual()`
/// again.
GlChoice findBegin(int mode, const(int)* alist)
{
    for (auto g = first_; g !is null; g = g.next)
        if (g.mode == mode && g.alist == alist)
            return g;
    return null;
}

version (linux)
{
/**
 * Ported from `Fl_X11_Gl_Window_Driver::find()`. Builds a GLX
 * attribute list from an `Fl_Mode` bitmask (unless the caller supplied
 * a raw one directly via `alistp`), asks GLX for a matching visual,
 * and picks a colormap for it: the display's own default colormap when
 * the chosen visual happens to match the display's default visual
 * (the common case), otherwise a fresh one built specifically for that
 * visual.
 */
GlChoice find(int mode, const(int)* alistp)
{
    version (FLDTK_HAVE_WAYLAND) if (onWayland())
    {
        // Ported from Fl_Wayland_Gl_Window_Driver::find(): Wayland windows
        // are always double-buffered.
        mode |= modeDouble;
        if (auto g = findBegin(mode, alistp))
            return g;
        auto conf = eglDriver.chooseConfig(mode);
        if (conf is null) return null;
        auto g = new GlChoice(mode, alistp, first_);
        first_ = g;
        g.eglConf = conf;
        return g;
    }

    if (auto g = findBegin(mode, alistp))
        return g;

    int[32] list;
    const(int)* blist;

    if (alistp)
        blist = alistp;
    else
    {
        int n = 0;
        if (mode & modeIndex)
        {
            list[n++] = GLX_BUFFER_SIZE;
            list[n++] = 8;
        }
        else
        {
            list[n++] = GLX_RGBA;
            list[n++] = GLX_GREEN_SIZE;
            list[n++] = (mode & modeRgb8) ? 8 : 1;
            if (mode & modeAlpha)
            {
                list[n++] = GLX_ALPHA_SIZE;
                list[n++] = (mode & modeRgb8) ? 8 : 1;
            }
            if (mode & modeAccum)
            {
                list[n++] = GLX_ACCUM_GREEN_SIZE;
                list[n++] = 1;
                if (mode & modeAlpha)
                {
                    list[n++] = GLX_ACCUM_ALPHA_SIZE;
                    list[n++] = 1;
                }
            }
        }
        if (mode & modeDouble)
            list[n++] = GLX_DOUBLEBUFFER;
        if (mode & modeDepth32)
        {
            list[n++] = GLX_DEPTH_SIZE;
            list[n++] = 32;
        }
        else if (mode & modeDepth)
        {
            list[n++] = GLX_DEPTH_SIZE;
            list[n++] = 1;
        }
        if (mode & modeStencil)
        {
            list[n++] = GLX_STENCIL_SIZE;
            list[n++] = 1;
        }
        if (mode & modeStereo)
            list[n++] = GLX_STEREO;
        if (mode & modeMultisample)
        {
            list[n++] = GLX_SAMPLES_SGIS;
            list[n++] = 4;
        }
        list[n] = 0;
        blist = list.ptr;
    }

    platformX11.openDisplay();
    auto visp = glXChooseVisual(platformX11.x11Display(), platformX11.x11Screen(), cast(int*) blist);
    if (!visp)
    {
        if (mode & modeMultisample)
            return find(mode & ~modeMultisample, null);
        return null;
    }

    auto g = new GlChoice(mode, alistp, first_);
    first_ = g;
    g.vis = visp;

    import std.process : environment;

    if (visp.visualid == platformX11.fl_visual.visualid && environment.get("MESA_PRIVATE_CMAP") is null)
        g.colormap = platformX11.fl_colormap;
    else
        g.colormap = XCreateColormap(platformX11.x11Display(),
            XRootWindow(platformX11.x11Display(), platformX11.x11Screen()), visp.visual, AllocNone);

    return g;
}
}
else version (Windows)
{
/**
 * Ported from `Fl_WinAPI_Gl_Window_Driver::find()`. Unlike GLX's
 * attribute-list-based `glXChooseVisual()`, Windows has no equivalent
 * single call -- this walks every pixel format the system reports via
 * `DescribePixelFormat()` and picks the best one satisfying `mode`'s
 * requirements, ported verbatim from FLTK's own scoring loop
 * (prefers hardware-accelerated over generic/software, then a format
 * offering an overlay plane, then one supporting desktop composition,
 * then more color/depth bits, up to 32 total -- matching the real
 * source's own comments, including the historical `STR #3119`
 * reference). Queried against the whole screen's own DC
 * (`GetDC(null)`) rather than FLTK's `fl_graphics_driver->gc()`
 * preference -- this port has no equivalent "current gc" accessor
 * exposed from `fl.gdi_graphics_driver`, and the reported pixel-format
 * list is a property of the GPU driver, not of which specific DC is
 * queried, so this is an observably-identical simplification, not a
 * behavior change.
 */
GlChoice find(int mode, const(int)* alistp)
{
    if (auto g = findBegin(mode, alistp))
        return g;

    HDC gc = GetDC(null);
    scope (exit) ReleaseDC(null, gc);

    int pixelformat = 0;
    PIXELFORMATDESCRIPTOR chosenPfd;
    for (int i = 1; ; i++)
    {
        PIXELFORMATDESCRIPTOR pfd;
        if (!DescribePixelFormat(gc, i, PIXELFORMATDESCRIPTOR.sizeof, &pfd)) break;

        if ((~pfd.dwFlags & (PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL)) != 0) continue;
        if (pfd.iPixelType != ((mode & modeIndex) ? PFD_TYPE_COLORINDEX : PFD_TYPE_RGBA)) continue;
        if ((mode & modeAlpha) && !pfd.cAlphaBits) continue;
        if ((mode & modeAccum) && !pfd.cAccumBits) continue;
        if ((!(mode & modeDouble)) != (!(pfd.dwFlags & PFD_DOUBLEBUFFER))) continue;
        if ((!(mode & modeStereo)) != (!(pfd.dwFlags & PFD_STEREO))) continue;
        if ((mode & modeDepth) && !pfd.cDepthBits) continue;
        if ((mode & modeDepth32) && pfd.cDepthBits < 32) continue;
        if ((mode & modeStencil) && !pfd.cStencilBits) continue;

        if (pixelformat)
        {
            if (!(chosenPfd.dwFlags & PFD_GENERIC_FORMAT) && (pfd.dwFlags & PFD_GENERIC_FORMAT))
                continue;
            else if (!(chosenPfd.bReserved & 15) && (pfd.bReserved & 15)) { }
            else if ((chosenPfd.dwFlags & PFD_SUPPORT_COMPOSITION) && !(pfd.dwFlags & PFD_SUPPORT_COMPOSITION))
                continue;
            else if (pfd.cColorBits > 32 || chosenPfd.cColorBits > pfd.cColorBits)
                continue;
            else if (chosenPfd.cDepthBits > pfd.cDepthBits)
                continue;
        }
        pixelformat = i;
        chosenPfd = pfd;
    }

    if (!pixelformat) return null;

    auto g = new GlChoice(mode, alistp, first_);
    first_ = g;
    g.pixelformat = pixelformat;
    g.pfd = chosenPfd;
    return g;
}
}
else version (OSX)
{
/**
 * Ported from `mode_to_NSOpenGLPixelFormat()`: an `NSOpenGLPixelFormat`
 * for an `Fl_Mode` bitmask, or from the caller's raw attribute list
 * (`alistp`, `NSOpenGLPixelFormatAttribute` values ending with 0). A
 * `modeOpengl3` mode gets a 3.2 core profile, the only modern profile
 * macOS offers; any other gets the legacy (fixed-function) one.
 */
private NSOpenGLPixelFormat modeToNSOpenGLPixelFormat(int m, const(int)* alistp)
{
    NSOpenGLPixelFormatAttribute[32] attribs;
    int n = 0;
    if (!alistp)
    {
        if (m & modeIndex)
        {
            // no color index mode on macOS
        }
        else
        {
            attribs[n++] = NSOpenGLPFAColorSize;
            attribs[n++] = (m & modeRgb8) ? 32 : 1;
            if (m & modeAlpha)
            {
                attribs[n++] = NSOpenGLPFAAlphaSize;
                attribs[n++] = (m & modeRgb8) ? 8 : 1;
            }
            if (m & modeAccum)
            {
                attribs[n++] = NSOpenGLPFAAccumSize;
                attribs[n++] = 1;
            }
        }
        if (m & modeDouble)
            attribs[n++] = NSOpenGLPFADoubleBuffer;
        if (m & modeDepth32)
        {
            attribs[n++] = NSOpenGLPFADepthSize;
            attribs[n++] = 32;
        }
        else if (m & modeDepth)
        {
            attribs[n++] = NSOpenGLPFADepthSize;
            attribs[n++] = 24;
        }
        if (m & modeStencil)
        {
            attribs[n++] = NSOpenGLPFAStencilSize;
            attribs[n++] = 1;
        }
        if (m & modeStereo)
            attribs[n++] = NSOpenGLPFAStereo;
        if (m & modeMultisample)
        {
            attribs[n++] = NSOpenGLPFAMultisample; // 10.4
            attribs[n++] = NSOpenGLPFASampleBuffers;
            attribs[n++] = 1;
            attribs[n++] = NSOpenGLPFASamples;
            attribs[n++] = 4;
        }
        attribs[n++] = NSOpenGLPFAOpenGLProfile;
        attribs[n++] = (m & modeOpengl3) ? NSOpenGLProfileVersion3_2Core : NSOpenGLProfileVersionLegacy;
    }
    else
    {
        while (alistp[n] && n < 30)
        {
            attribs[n] = cast(NSOpenGLPixelFormatAttribute) alistp[n];
            n++;
        }
    }
    attribs[n] = 0;
    return NSOpenGLPixelFormat.alloc().initWithAttributes(attribs.ptr);
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::find()`.
GlChoice find(int mode, const(int)* alistp)
{
    platformMac.openDisplay(); // useful when called through gl_start()
    if (auto g = findBegin(mode, alistp))
        return g;
    NSOpenGLPixelFormat fmt = modeToNSOpenGLPixelFormat(mode, alistp);
    if (fmt is null) return null;
    auto g = new GlChoice(mode, alistp, first_);
    first_ = g;
    g.pixelformat = fmt;
    return g;
}

/// Ported from `remove_gl_context_opacity()`: the context's surface is
/// see-through where nothing is drawn.
private void removeGlContextOpacity(NSOpenGLContext ctx)
{
    int glOpacity;
    ctx.getValues(&glOpacity, NSOpenGLContextParameterSurfaceOpacity);
    if (glOpacity != 0)
    {
        glOpacity = 0;
        ctx.setValues(&glOpacity, NSOpenGLContextParameterSurfaceOpacity);
    }
}

/// Ported from `create_GLcontext_for_window()`: a context drawing into
/// the content view of `window`.
private NSOpenGLContext createGLcontextForWindow(NSOpenGLPixelFormat pixelformat, NSOpenGLContext sharedCtx,
    FlWindow window)
{
    NSOpenGLContext context = NSOpenGLContext.alloc().initWithFormat(pixelformat, sharedCtx);
    if (sharedCtx !is null && context is null)
        context = NSOpenGLContext.alloc().initWithFormat(pixelformat, null);
    if (context !is null)
    {
        import fl.core : useHighResGL;

        NSView view = platformMac.contentViewOf(window);
        if (view !is null)
        {
            view.setWantsBestResolutionOpenGLSurface(useHighResGL());
            context.setView(view);
        }
        CGRect sub;
        if (platformMac.subRectOf(window, sub))
            removeGlContextOpacity(context);
    }
    return context;
}

private NSOpenGLContext nsContext(GLContext ctx) { return cast(NSOpenGLContext) ctx; }

/// Ported from `Fl_Cocoa_Gl_Window_Driver::create_gl_context()`.
GLContext createGlContext(FlWindow win, GlChoice g)
{
    GLContext sharedCtx = contextList_.length ? contextList_[0] : null;
    // resets the pile of string textures used to draw strings
    // necessary before the first context is created
    if (!sharedCtx)
    {
        import fl.gl : gl_texture_reset;
        gl_texture_reset();
    }
    NSOpenGLContext context = createGLcontextForWindow(g.pixelformat, nsContext(sharedCtx), win);
    if (context is null) return null;
    addContext(cast(GLContext) context);
    context.makeCurrentContext();
    glClearColor(0.0, 0.0, 0.0, 1.0);
    applyScissor(win);
    return cast(GLContext) context;
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::set_gl_context()`.
void setGlContext(FlWindow win, GLContext context)
{
    NSOpenGLContext current = NSOpenGLContext.currentContext();
    if (nsContext(context) !is current || cast(void*) win != cachedWindow_)
    {
        cachedWindow_ = cast(void*) win;
        nsContext(context).makeCurrentContext();
    }
}

/// The GL1 contexts made by `afterShow()` above the GL3 scene of
/// `modeOpengl3` windows (FLTK's per-driver `gl1ctxt`), by window.
private void*[void*] gl1Contexts_;

private NSOpenGLContext gl1ContextOf(const(FlWindow) win)
{
    auto p = cast(void*) win in gl1Contexts_;
    return p !is null ? cast(NSOpenGLContext) *p : null;
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::delete_gl_context()`.
void deleteGlContext(FlWindow win, GLContext context)
{
    NSOpenGLContext current = NSOpenGLContext.currentContext();
    if (current is nsContext(context))
    {
        cachedWindow_ = null;
        current.clearDrawable();
    }
    nsContext(context).release();
    delContext(context);
    if (auto gl1ctxt = gl1ContextOf(win))
    {
        gl1ctxt.view().release();
        gl1ctxt.release();
        gl1Contexts_.remove(cast(void*) win);
    }
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::make_current_before()`:
/// detects whether the window moved between low and high resolution
/// displays.
void makeCurrentBefore(FlWindow win, GlChoice g)
{
    if (platformMac.takeChangedResolution(win))
    {
        auto glw = win.asGlWindow();
        if (glw is null) return;
        glw.invalidate();
        if (glw.context()) nsContext(glw.context()).update();
        if (auto gl1ctxt = gl1ContextOf(win)) gl1ctxt.update();
    }
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::resize()`.
void resize(FlWindow win, int W, int H)
{
    auto glw = win.asGlWindow();
    if (glw is null || !glw.context()) return;
    if (win.shown()) applyScissor(win);
    nsContext(glw.context()).update();
    if (auto gl1ctxt = gl1ContextOf(win)) gl1ctxt.update();
}

/// GL windows on macOS are single- or double-buffered as their mode says.
bool alwaysDoubleBuffered()
{
    return false;
}

/// The software overlay is drawn into the front buffer on macOS.
bool overlayInBackBuffer()
{
    return false;
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::apply_scissor()`: a subwindow
/// partly outside its parents only draws its visible part.
private void applyScissor(FlWindow win)
{
    if (glIsEnabled(GL_SCISSOR_TEST)) glDisable(GL_SCISSOR_TEST);
    CGRect extents;
    if (!platformMac.subRectOf(win, extents)) return;
    auto glw = win.asGlWindow();
    if (glw is null || !glw.context()) return;
    removeGlContextOpacity(nsContext(glw.context()));
    GLdouble[4] vals;
    glGetDoublev(GL_COLOR_CLEAR_VALUE, vals.ptr);
    glClearColor(0.0, 0.0, 0.0, 0.0);
    glClear(GL_COLOR_BUFFER_BIT);
    glClearColor(vals[0], vals[1], vals[2], vals[3]);
    float s = glw.pixelsPerUnit();
    glScissor(cast(int)(s * extents.origin.x), cast(int)(s * extents.origin.y),
        cast(int)(s * extents.size.width), cast(int)(s * extents.size.height));
    glEnable(GL_SCISSOR_TEST);
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::swap_buffers()`.
void swapBuffers(FlWindow win, int pixelW, int pixelH, bool overlayActive)
{
    auto glw = win.asGlWindow();
    if (glw is null || !glw.context()) return;
    if (overlayActive)
        copyBackToFrontForOverlay(pixelW, pixelH); // STR# 2944 [1]
    else
        nsContext(glw.context()).flushBuffer();
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::swap_interval(int)`.
void swapInterval(const FlWindow win, int n)
{
    auto glw = (cast(FlWindow) win).asGlWindow();
    if (glw is null || !glw.context()) return;
    int interval = n;
    nsContext(glw.context()).setValues(&interval, NSOpenGLContextParameterSwapInterval);
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::swap_interval() const`.
int swapInterval(const FlWindow win)
{
    int interval = -1;
    auto glw = (cast(FlWindow) win).asGlWindow();
    if (glw !is null && glw.context())
        nsContext(glw.context()).getValues(&interval, NSOpenGLContextParameterSwapInterval);
    return interval;
}

/// The base `Fl_Gl_Window_Driver::waitGL()`: nothing on macOS.
void waitGL()
{
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::gl_start()`: updates the
/// context `gl_start()` made current (`[gl_start_context update]`).
float glStart(FlWindow win, float scale)
{
    if (auto ctx = NSOpenGLContext.currentContext()) ctx.update();
    return scale;
}

/// `gl_start()` draws into the front buffer.
GLenum glStartBuffer()
{
    return GL_FRONT;
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::before_show()`: nothing
/// before; `afterShow()` runs once the window is shown.
void beforeShow(FlWindow win, GlChoice g)
{
}

/**
 * Ported from `Fl_Cocoa_Gl_Window_Driver::after_show()`: makes the GL
 * context at once, so that the window isn't drawn twice when first
 * shown; and for a `modeOpengl3` window, adds a transparent GL1 view
 * and context above the GL3 scene, to draw the child widgets and text
 * (macOS gives a GL3 window a core profile, where the fixed-function
 * calls fldtk draws widgets with don't exist).
 */
void afterShow(FlWindow win)
{
    auto glw = win.asGlWindow();
    if (glw is null) return;
    glw.makeCurrent();
    if ((glw.mode() & modeOpengl3) && gl1ContextOf(win) is null)
    {
        import fl.core : useHighResGL;

        // Create transparent GL1 scene above the GL3 scene to hold child widgets and/or text
        NSView view = platformMac.contentViewOf(win);
        if (view is null) return;
        NSView gl1view = NSView.alloc().initWithFrame(view.frame());
        gl1view.setAutoresizingMask(NSViewWidthSizable | NSViewHeightSizable);
        static NSOpenGLContext sharedGl1Ctxt;
        static NSOpenGLPixelFormat gl1pixelformat;
        if (gl1pixelformat is null)
            gl1pixelformat = modeToNSOpenGLPixelFormat(modeRgb8 | modeAlpha | modeSingle, null);
        NSOpenGLContext gl1ctxt = NSOpenGLContext.alloc().initWithFormat(gl1pixelformat, sharedGl1Ctxt);
        if (sharedGl1Ctxt is null)
        {
            sharedGl1Ctxt = gl1ctxt;
            sharedGl1Ctxt.retain();
        }
        view.addSubview(gl1view);
        if (useHighResGL()) gl1view.setWantsBestResolutionOpenGLSurface(true);
        gl1ctxt.setView(gl1view);
        removeGlContextOpacity(gl1ctxt);
        gl1Contexts_[cast(void*) win] = cast(void*) gl1ctxt;
    }
}

/// The base `Fl_Gl_Window_Driver::gl_visual()` (`gl_choice = c;`).
void glVisual(GlChoice c)
{
    glChoice_ = c;
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::GetProcAddress()`.
void* getProcAddress(const(char)* procName)
{
    return dlsym(cast(void*) -2 /* RTLD_DEFAULT */, procName);
}

/// The number of pixels per FLTK unit of GL window `win`: ported from
/// `Fl_Gl_Window_Driver::pixels_per_unit()`'s macOS branch -- twice the
/// FLTK scale on a Retina display when `Fl::use_high_res_GL()` is on.
float pixelsPerUnit(const FlWindow win)
{
    import fl.core : useHighResGL;

    int retina = (useHighResGL() && win.shown() && platformMac.mappedToRetina(win)) ? 2 : 1;
    return retina * platformMac.glScale();
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::switch_to_GL1()`: draws the
/// widgets of a `modeOpengl3` window in its GL1 context, cleared to
/// transparent.
void switchToGl1(FlWindow win)
{
    auto gl1ctxt = gl1ContextOf(win);
    if (gl1ctxt is null) return;
    gl1ctxt.makeCurrentContext();
    glClearColor(0.0, 0.0, 0.0, 0.0);
    glClear(GL_COLOR_BUFFER_BIT);
}

/// Ported from `Fl_Cocoa_Gl_Window_Driver::switch_back()`: back to the
/// window's own (GL3) context.
void switchBack(FlWindow win)
{
    auto glw = win.asGlWindow();
    if (glw is null || gl1ContextOf(win) is null) return;
    glFlush();
    nsContext(glw.context()).makeCurrentContext();
}
}

version (linux)
{
/// Ported from `Fl_X11_Gl_Window_Driver::create_gl_context()` and
/// `Fl_Wayland_Gl_Window_Driver::create_gl_context()`. `win` is unused
/// here (only the chosen visual or config matters) -- accepted so
/// `fl.gl_window.GlWindow.makeCurrent()` has one call shape shared with
/// the Windows implementation below, which does need it.
GLContext createGlContext(FlWindow win, GlChoice g)
{
    GLContext shared_ = contextList_.length ? contextList_[0] : null;
    GLContext ctx;
    version (FLDTK_HAVE_WAYLAND) if (onWayland())
        ctx = eglDriver.createContext(g.eglConf, shared_);
    if (!onWayland())
        ctx = glXCreateContext(platformX11.x11Display(), g.vis, cast(GLXContext) shared_, true);
    if (ctx)
        addContext(ctx);
    return ctx;
}

/// Ported from `Fl_X11_Gl_Window_Driver::set_gl_context()` and
/// `Fl_Wayland_Gl_Window_Driver::set_gl_context()`: makes `context`
/// current on window `win`.
void setGlContext(FlWindow win, GLContext context)
{
    version (FLDTK_HAVE_WAYLAND) if (onWayland())
        return eglDriver.setGlContext(win, context, cachedWindow_);
    auto current = glXGetCurrentContext();
    if (context != current || cast(void*) win != cachedWindow_)
    {
        cachedWindow_ = cast(void*) win;
        glXMakeCurrent(platformX11.x11Display(), win.xid(), cast(GLXContext) context);
    }
}

/// Ported from `Fl_X11_Gl_Window_Driver::delete_gl_context()` and
/// `Fl_Wayland_Gl_Window_Driver::delete_gl_context()`. `win` is the
/// window the context belongs to, if any; on Wayland its EGL surface
/// goes with the context.
void deleteGlContext(FlWindow win, GLContext context)
{
    version (FLDTK_HAVE_WAYLAND) if (onWayland())
    {
        eglDriver.deleteGlContext(win, context, cachedWindow_);
        delContext(context);
        return;
    }
    if (glXGetCurrentContext() == context)
    {
        cachedWindow_ = null;
        glXMakeCurrent(platformX11.x11Display(), 0, null);
    }
    glXDestroyContext(platformX11.x11Display(), cast(GLXContext) context);
    delContext(context);
}

/// Ported from `Fl_Wayland_Gl_Window_Driver::make_current_before()`
/// (a no-op on X11): on Wayland, gives `win` its EGL surface.
void makeCurrentBefore(FlWindow win, GlChoice g)
{
    version (FLDTK_HAVE_WAYLAND) if (onWayland())
        eglDriver.makeCurrentBefore(win.asGlWindow(), g.eglConf);
}

/// Ported from `Fl_Wayland_Gl_Window_Driver::resize()` (the X11 driver
/// has none): `win` is about to take the size `W` x `H`.
void resize(FlWindow win, int W, int H)
{
    version (FLDTK_HAVE_WAYLAND) if (onWayland())
        eglDriver.resize(win.asGlWindow(), W, H);
}

/// Whether every GL window is double-buffered whatever its mode, as on
/// Wayland (`Fl_Wayland_Gl_Window_Driver::mode_()`).
bool alwaysDoubleBuffered()
{
    return onWayland();
}

/// Whether the software overlay is drawn into the back buffer over a
/// freshly drawn scene, rather than into the front buffer: on Wayland,
/// where the back buffer doesn't survive a swap (see
/// `fl.wayland_gl_window_driver`'s module comment).
bool overlayInBackBuffer()
{
    return onWayland();
}
}
else version (Windows)
{
/// `Fl_WinAPI_Window_Driver::private_dc`'s equivalent -- a cached
/// per-`HWND` device context with its pixel format already set (real
/// Win32 constraint: `SetPixelFormat()` may be called at most once ever
/// for a given window), matching FLTK's own per-window `private_dc`
/// field (this port has no per-window driver object to hang it off of,
/// so it lives here instead, keyed by the window handle). Lazily
/// created by `createGlContext()` below; `deleteGlContext()`
/// deliberately does NOT release/remove it, matching FLTK's own
/// `Fl_WinAPI_Window_Driver::~Fl_WinAPI_Window_Driver()`, which likewise
/// never releases `private_dc` explicitly -- the window's own real
/// destruction reclaims it along with the `HWND` itself.
private HDC[HWND] privateDcCache_;

/// Ported from `Fl_WinAPI_Gl_Window_Driver::do_create_gl_context()` +
/// `create_gl_context()` (the `layer` parameter is always 0 here --
/// FLTK's own layer-context path is only reachable from the
/// hardware-overlay code this port deliberately doesn't port, see this
/// module's own top comment).
GLContext createGlContext(FlWindow win, GlChoice g)
{
    HWND hwnd = win.xid();
    HDC hdc = privateDcCache_.get(hwnd, null);
    if (hdc is null)
    {
        hdc = GetDCEx(hwnd, null, DCX_CACHE);
        SetPixelFormat(hdc, g.pixelformat, &g.pfd);
        privateDcCache_[hwnd] = hdc;
    }
    auto ctx = wglCreateContext(hdc);
    if (ctx)
    {
        if (contextList_.length)
            wglShareLists(contextList_[0], ctx);
        addContext(ctx);
    }
    return ctx;
}

/// Ported from `Fl_WinAPI_Gl_Window_Driver::set_gl_context()`.
void setGlContext(FlWindow win, GLContext context)
{
    auto current = wglGetCurrentContext();
    if (context != current || cast(void*) win != cachedWindow_)
    {
        cachedWindow_ = cast(void*) win;
        wglMakeCurrent(privateDcCache_.get(win.xid(), null), context);
    }
}

/// Ported from `Fl_WinAPI_Gl_Window_Driver::delete_gl_context()`.
/// `win` (the window the context belongs to) is unused on Windows.
void deleteGlContext(FlWindow win, GLContext context)
{
    if (wglGetCurrentContext() == context)
    {
        cachedWindow_ = null;
        wglMakeCurrent(null, null);
    }
    wglDeleteContext(context);
    delContext(context);
}

/// The base `Fl_Gl_Window_Driver::make_current_before()`: nothing to do
/// on Windows.
void makeCurrentBefore(FlWindow win, GlChoice g)
{
}

/// The base `Fl_Gl_Window_Driver::resize()`: nothing to do on Windows.
void resize(FlWindow win, int W, int H)
{
}

/// GL windows on Windows are single- or double-buffered as their mode
/// says.
bool alwaysDoubleBuffered()
{
    return false;
}

/// The software overlay is drawn into the front buffer on Windows.
bool overlayInBackBuffer()
{
    return false;
}
}

/**
 * The shared, 100% portable half of `swapBuffers()` (below) -- ported
 * from `Fl_X11_Gl_Window_Driver::swap_buffers()`'s software-simulated-
 * overlay branch (`Fl_Gl_Overlay.cxx`), pure immediate-mode GL calls
 * with no platform-specific dependency at all: a
 * `glCopyPixels()` of the back buffer onto the front buffer, bracketed
 * by pushing/restoring an identity ortho projection and the current
 * raster position via a temporary `GL_PROJECTION`/`GL_MODELVIEW` matrix
 * save/restore -- ported line-for-line, this bookkeeping has no simpler
 * D-native equivalent, it's just raw GL state juggling. This is what
 * lets `fl.gl_window.flushGlWindow()` draw fresh overlay content
 * directly into the front buffer afterward without losing the clean,
 * already-drawn back buffer underneath it (a real buffer-present call
 * would instead present *and discard* it) -- see `swapBuffers()`'s own
 * doc comment for the platform-specific "real swap" half this replaces
 * when no overlay is active.
 */
private void copyBackToFrontForOverlay(int pixelW, int pixelH)
{
    GLint matrixmode;
    GLfloat[4] pos;
    glGetIntegerv(GL_MATRIX_MODE, &matrixmode);
    glGetFloatv(GL_CURRENT_RASTER_POSITION, pos.ptr);
    glMatrixMode(GL_PROJECTION);
    glPushMatrix();
    glLoadIdentity();
    glMatrixMode(GL_MODELVIEW);
    glPushMatrix();
    glLoadIdentity();
    glScalef(2.0f / pixelW, 2.0f / pixelH, 1.0f);
    glTranslatef(-pixelW / 2.0f, -pixelH / 2.0f, 0.0f);
    glRasterPos2i(0, 0);
    glReadBuffer(GL_BACK);
    glDrawBuffer(GL_FRONT);
    glCopyPixels(0, 0, pixelW, pixelH, GL_COLOR);
    glPopMatrix(); // GL_MODELVIEW
    glMatrixMode(GL_PROJECTION);
    glPopMatrix();
    glMatrixMode(matrixmode);
    glRasterPos3f(pos[0], pos[1], pos[2]);
}

version (linux)
{
/// Ported from `Fl_X11_Gl_Window_Driver::swap_buffers()`. When
/// `overlayActive` is false this is just `glXSwapBuffers()`; when true,
/// see `copyBackToFrontForOverlay()`'s own doc comment above. On Wayland,
/// `fl.wayland_gl_window_driver.swapBuffers()`.
void swapBuffers(FlWindow win, int pixelW, int pixelH, bool overlayActive)
{
    version (FLDTK_HAVE_WAYLAND) if (onWayland())
        return eglDriver.swapBuffers(win.asGlWindow());
    Window xid = win.xid();
    if (!xid) return;
    if (overlayActive)
        copyBackToFrontForOverlay(pixelW, pixelH);
    else
        glXSwapBuffers(platformX11.x11Display(), xid);
}
}
else version (Windows)
{
/// Ported from `Fl_WinAPI_Gl_Window_Driver::swap_buffers()` (its base,
/// non-`HAVE_GL_OVERLAY` case -- see this module's own top comment for
/// why real hardware overlay-plane support isn't ported). When
/// `overlayActive` is false this is just `SwapBuffers()` on the
/// window's cached private DC; when true, see
/// `copyBackToFrontForOverlay()`'s own doc comment above.
void swapBuffers(FlWindow win, int pixelW, int pixelH, bool overlayActive)
{
    HWND hwnd = win.xid();
    if (!hwnd) return;
    if (overlayActive)
        copyBackToFrontForOverlay(pixelW, pixelH);
    else
        SwapBuffers(privateDcCache_.get(hwnd, null));
}
}

/// Ported from `Fl_X11_Gl_Window_Driver::swap_type()` -- FLTK's
/// X11 driver unconditionally returns `copy_` (`COPY`); the
/// environment-variable override (`GL_SWAP_TYPE`) lives in
/// `fl.gl_window`'s own `Fl_Gl_Window::flush()` port, not here.
char swapType()
{
    return copy_;
}

/// `Fl_Gl_Window_Driver::gl_start_context`'s own `gl_choice` -- the
/// process-wide default GL visual `glVisual()` below records, read by
/// `fl.gl.gl_start()` to know whether one was ever selected. `package(fl)`
/// rather than a getter/setter pair: `fl.gl` only ever reads it, never
/// writes it directly (writing goes through `glVisual()`, which also
/// applies the platform-specific side effect X11 needs).
package(fl) GlChoice glChoice_;

version (linux)
{
    // -- swap_interval: same three-extension dance as FLTK, ported
    // faithfully (Fl_X11_Gl_Window_Driver.cxx's own file-local statics
    // become module-level state here instead).

    private
    {
        // -1 = not yet initialized, 0 = none found, 1 = EXT, 2 = MESA, 3 = SGI
        byte swapIntervalType_ = -1;

        alias SetIntervalExt = void function(Display*, Window, int);
        alias SetIntervalMesa = int function(uint);
        alias GetIntervalMesa = int function();
        alias SetIntervalSgi = int function(int);

        SetIntervalExt setIntervalExt_;
        SetIntervalMesa setIntervalMesa_;
        GetIntervalMesa getIntervalMesa_;
        SetIntervalSgi setIntervalSgi_;

        void initSwapInterval()
        {
            if (swapIntervalType_ != -1) return;
            int major = 1, minor = 0;
            glXQueryVersion(platformX11.x11Display(), &major, &minor);
            swapIntervalType_ = 0;
            auto extensions = glXQueryExtensionsString(platformX11.x11Display(), platformX11.x11Screen());

            import std.string : fromStringz;
            import std.algorithm.searching : canFind;

            auto extensionsStr = fromStringz(extensions);
            if (extensionsStr.canFind("GLX_EXT_swap_control") && (major > 1 || minor >= 3))
            {
                setIntervalExt_ = cast(SetIntervalExt) glXGetProcAddressARB(cast(const(ubyte)*) "glXSwapIntervalEXT".ptr);
                swapIntervalType_ = 1;
            }
            else if (extensionsStr.canFind("GLX_MESA_swap_control"))
            {
                setIntervalMesa_ = cast(SetIntervalMesa) glXGetProcAddressARB(
                    cast(const(ubyte)*) "glXSwapIntervalMESA".ptr);
                getIntervalMesa_ = cast(GetIntervalMesa) glXGetProcAddressARB(
                    cast(const(ubyte)*) "glXGetSwapIntervalMESA".ptr);
                swapIntervalType_ = 2;
            }
            else if (extensionsStr.canFind("GLX_SGI_swap_control"))
            {
                setIntervalSgi_ = cast(SetIntervalSgi) glXGetProcAddressARB(cast(const(ubyte)*) "glXSwapIntervalSGI".ptr);
                swapIntervalType_ = 3;
            }
        }
    }

    /// Ported from `Fl_X11_Gl_Window_Driver::swap_interval(int)` and
    /// `Fl_Wayland_Gl_Window_Driver::swap_interval(int)`.
    void swapInterval(const FlWindow win, int interval)
    {
        version (FLDTK_HAVE_WAYLAND) if (onWayland())
            return eglDriver.swapInterval(interval);
        Window xid = win.xid();
        if (!xid) return;
        if (swapIntervalType_ == -1) initSwapInterval();
        final switch (swapIntervalType_)
        {
        case 1:
            if (setIntervalExt_) setIntervalExt_(platformX11.x11Display(), xid, interval);
            break;
        case 2:
            if (setIntervalMesa_) setIntervalMesa_(cast(uint) interval);
            break;
        case 3:
            if (setIntervalSgi_) setIntervalSgi_(interval);
            break;
        case 0:
            break;
        }
    }

    /// Ported from `Fl_X11_Gl_Window_Driver::swap_interval() const` and
    /// `Fl_Wayland_Gl_Window_Driver::swap_interval() const`.
    int swapInterval(const FlWindow win)
    {
        version (FLDTK_HAVE_WAYLAND) if (onWayland())
            return eglDriver.swapInterval();
        Window xid = win.xid();
        if (!xid) return -1;
        if (swapIntervalType_ == -1) initSwapInterval();
        int interval = -1;
        switch (swapIntervalType_)
        {
        case 1:
            uint val = 0;
            glXQueryDrawable(platformX11.x11Display(), xid, GLX_SWAP_INTERVAL_EXT, &val);
            interval = cast(int) val;
            break;
        case 2:
            if (getIntervalMesa_) interval = getIntervalMesa_();
            break;
        default:
            break;
        }
        return interval;
    }

    /// Ported from `Fl_X11_Gl_Window_Driver::waitGL()`; Wayland's driver
    /// keeps the base class's empty one.
    void waitGL()
    {
        if (!onWayland()) glXWaitGL();
    }

    /**
     * Backs `fl.gl.gl_start()`'s per-platform hook, for window `win`
     * drawn at `scale` pixels per FLTK unit; returns the pixels per unit
     * of what GL draws into. Ported from `Fl_X11_Gl_Window_Driver::
     * gl_start()` -- a `glXWaitX()`, so pending X drawing lands before GL
     * draws into the same window -- and, on Wayland, from
     * `Fl_Wayland_Gl_Window_Driver::gl_start()`, which sizes and clears
     * the transparent surface GL draws into there.
     */
    float glStart(FlWindow win, float scale)
    {
        version (FLDTK_HAVE_WAYLAND) if (onWayland())
            return eglDriver.glStart(win);
        glXWaitX();
        return scale;
    }

    /// The buffer `gl_start()` draws into: the front buffer, or on
    /// Wayland, where only a swapped back buffer is shown, the back
    /// buffer (`fl.wayland_gl_window_driver` swaps it).
    GLenum glStartBuffer()
    {
        return onWayland() ? GL_BACK : GL_FRONT;
    }

    /// Ported from `Fl_X11_Gl_Window_Driver::before_show()`: creates the
    /// window's real X resource against the GLX-chosen visual/colormap
    /// rather than the display default (see `createWindow()`'s own doc
    /// comment in fl.platform_x11 for why a per-call override is used
    /// instead of temporarily reassigning `fl_visual`/`fl_colormap`).
    /// Wayland's driver keeps the base class's empty one: the window is
    /// shown like any other.
    void beforeShow(FlWindow win, GlChoice g)
    {
        if (!onWayland()) platformX11.createWindow(win, g.vis, g.colormap);
    }

    /**
     * Ported from `Fl_X11_Gl_Window_Driver::gl_visual()` (which itself
     * chains to the base `Fl_Gl_Window_Driver::gl_visual()` in
     * `gl_start.cxx` first) -- backs `Fl::gl_visual()`: reassigns the
     * process-wide default visual/colormap (`fl.platform_x11.fl_visual`/
     * `fl_colormap`) to a GL-compatible one, so every window created
     * afterward (not just `Fl_Gl_Window`s) gets it, matching FLTK's
     * plain-global architecture exactly (see `fl_visual`'s own doc comment
     * in `fl.platform_x11`).
     */
    void glVisual(GlChoice c)
    {
        glChoice_ = c;
        version (FLDTK_HAVE_WAYLAND) if (onWayland())
            return eglDriver.glVisual(c.eglConf);
        platformX11.fl_visual = c.vis;
        platformX11.fl_colormap = c.colormap;
    }

    /// Ported from `Fl_Gl_Window_Driver::GetProcAddress()`'s X11/GLX
    /// branch (`HAVE_GLXGETPROCADDRESSARB` -- the only one relevant here,
    /// GLX always has this; FLTK's `dlsym()` fallback is Windows/older-
    /// GLX-only and not needed on any target this port builds for); on
    /// Wayland, `eglGetProcAddress()`.
    void* getProcAddress(const(char)* procName)
    {
        version (FLDTK_HAVE_WAYLAND) if (onWayland())
            return eglDriver.getProcAddress(procName);
        return glXGetProcAddressARB(cast(const(ubyte)*) procName);
    }

    /// The number of pixels per FLTK unit of GL window `win`: ported
    /// from `Fl_X11_Gl_Window_Driver::pixels_per_unit()`
    /// (`Fl::screen_driver()->scale(ns)`) and, on Wayland, from
    /// `Fl_Wayland_Gl_Window_Driver::pixels_per_unit()`, which multiplies
    /// in the screen's buffer scale.
    float pixelsPerUnit(const FlWindow win)
    {
        version (FLDTK_HAVE_WAYLAND) if (onWayland())
            return eglDriver.pixelsPerUnit(win);
        import fl.core : screenScale;
        return screenScale(win.screenNum());
    }
}
else version (Windows)
{
    // -- swap_interval: WGL's single WGL_EXT_swap_control extension,
    // resolved the same lazy, cached way as GLX's own three-extension
    // dance above -- ported from Fl_WinAPI_Gl_Window_Driver.cxx's own
    // file-local statics/init_swap_interval().

    private
    {
        // -1 = not yet initialized, 0 = none found, 1 = EXT
        byte swapIntervalType_ = -1;

        alias WglGetExtensionsStringProc = extern (Windows) const(char)* function();
        alias WglSwapIntervalProc = extern (Windows) BOOL function(int);
        alias WglGetSwapIntervalProc = extern (Windows) int function();

        WglSwapIntervalProc wglSwapIntervalExt_;
        WglGetSwapIntervalProc wglGetSwapIntervalExt_;

        void initSwapInterval()
        {
            if (swapIntervalType_ != -1) return;
            swapIntervalType_ = 0;

            auto wglGetExtensionsStringExt = cast(WglGetExtensionsStringProc)
                wglGetProcAddress("wglGetExtensionsStringEXT".ptr);
            if (wglGetExtensionsStringExt is null) return;

            import std.string : fromStringz;
            import std.algorithm.searching : canFind;

            auto extensions = wglGetExtensionsStringExt();
            if (extensions !is null && fromStringz(extensions).canFind("WGL_EXT_swap_control"))
            {
                wglSwapIntervalExt_ = cast(WglSwapIntervalProc) wglGetProcAddress("wglSwapIntervalEXT".ptr);
                wglGetSwapIntervalExt_ = cast(WglGetSwapIntervalProc) wglGetProcAddress("wglGetSwapIntervalEXT".ptr);
                swapIntervalType_ = 1;
            }
        }
    }

    /// Ported from `Fl_WinAPI_Gl_Window_Driver::swap_interval(int)`.
    /// `win` is unused -- WGL's swap interval is a per-*context*
    /// (current-context-wide) setting, not a per-window one, matching
    /// FLTK's own identical parameter-ignoring implementation.
    void swapInterval(const FlWindow win, int interval)
    {
        if (swapIntervalType_ == -1) initSwapInterval();
        if (swapIntervalType_ == 1 && wglSwapIntervalExt_ !is null)
            wglSwapIntervalExt_(interval);
    }

    /// Ported from `Fl_WinAPI_Gl_Window_Driver::swap_interval() const`.
    int swapInterval(const FlWindow win)
    {
        if (swapIntervalType_ == -1) initSwapInterval();
        if (swapIntervalType_ == 1 && wglGetSwapIntervalExt_ !is null)
            return wglGetSwapIntervalExt_();
        return -1;
    }

    /// Ported from the base `Fl_Gl_Window_Driver::waitGL()` -- Windows
    /// never overrides it (confirmed against the real source: no
    /// `Fl_WinAPI_Gl_Window_Driver::waitGL()` exists), so the base
    /// empty-`{}` default applies here too.
    void waitGL()
    {
    }

    /// Ported from the base `Fl_Gl_Window_Driver::gl_start()` -- Windows
    /// never overrides it either (confirmed against the real source: no
    /// `Fl_WinAPI_Gl_Window_Driver::gl_start()` exists), so the base
    /// empty-`{}` default applies here too.
    float glStart(FlWindow win, float scale)
    {
        return scale;
    }

    /// `gl_start()` draws into the front buffer.
    GLenum glStartBuffer()
    {
        return GL_FRONT;
    }

    /// Ported from the base `Fl_Gl_Window_Driver::before_show()` --
    /// Windows never overrides it either (confirmed against the real
    /// source: no `Fl_WinAPI_Gl_Window_Driver::before_show()` exists).
    /// Unlike X11, a Windows pixel format is set lazily on the window's
    /// own device context the first time a GL context is actually
    /// created for it (`createGlContext()` above), not at window-creation
    /// time -- so there is genuinely nothing to do here, matching
    /// FLTK's own empty base-class behavior rather than a narrowed
    /// port of it.
    void beforeShow(FlWindow win, GlChoice g)
    {
    }

    /**
     * Ported from the base `Fl_Gl_Window_Driver::gl_visual()`
     * (`gl_choice = c;`) -- Windows never overrides it with X11's own
     * additional `fl_visual`/`fl_colormap` reassignment (confirmed
     * against the real source: `Fl_WinAPI_Gl_Window_Driver` has no
     * `gl_visual()` override at all), since Windows has no equivalent
     * shared "default visual" concept for `Fl::gl_visual()` to
     * retarget -- each window's own pixel format is set individually,
     * lazily, in `createGlContext()`.
     */
    void glVisual(GlChoice c)
    {
        glChoice_ = c;
    }

    /// Ported from `Fl_WinAPI_Gl_Window_Driver::GetProcAddress()`.
    void* getProcAddress(const(char)* procName)
    {
        return cast(void*) wglGetProcAddress(procName);
    }

    /// The number of pixels per FLTK unit of GL window `win`.
    float pixelsPerUnit(const FlWindow win)
    {
        import fl.core : screenScale;
        return screenScale(win.screenNum());
    }
}

// -- switch_to_GL1/switch_back: detaches/restores whatever shader
// program a modeOpengl3 GlWindow's own draw() left bound, around the
// fixed-function-style 2D widget compositing GlWindow.drawBegin()/
// drawEnd() do (fl.gl_graphics_driver.GlGraphicsDriver's glRectf()/
// glBegin()/glColor4ub()/etc calls only work correctly with no custom
// shader active -- a bound GL3 vertex/fragment shader intercepts them
// instead, since it doesn't feed the generic vertex attributes those
// fixed-function calls use, producing wrong/missing geometry). Ported
// from Fl_Gl_Window_Driver::switch_to_GL1()/switch_back()
// (src/Fl_Gl_Choice.cxx) -- `glUseProgram` is resolved lazily via
// getProcAddress() above rather than fl.glew's own binding, matching
// FLTK's own mechanism exactly (a driver-internal ad-hoc lookup,
// not a dependency on GLEW at all -- GLEW is purely a *sample*-level
// convenience FLTK itself never needs inside the library).
private
{
    alias GlUseProgramFn = extern (System) void function(GLuint);
    GlUseProgramFn glUseProgramFn_;
    GLint currentProg_;
}

/**
 * Ported from `Fl_Gl_Window_Driver::switch_to_GL1()`: records whatever
 * shader program is currently bound (`GL_CURRENT_PROGRAM`) and detaches
 * it (`glUseProgram(0)`) so the fixed-function pipeline is active again.
 * Call from `GlWindow.drawBegin()`, guarded on `mode() & modeOpengl3`
 * (only `modeOpengl3` windows ever bind a custom shader in the first
 * place -- calling this unconditionally would be harmless too, since
 * `currentProg_` would just always read back `0`, but FLTK itself
 * gates the call, so this does too).
 */
version (OSX) {} else
void switchToGl1(FlWindow win)
{
    if (glUseProgramFn_ is null)
        glUseProgramFn_ = cast(GlUseProgramFn) getProcAddress("glUseProgram".ptr);
    glGetIntegerv(GL_CURRENT_PROGRAM, &currentProg_);
    if (currentProg_ && glUseProgramFn_ !is null)
        glUseProgramFn_(0);
}

/// Ported from `Fl_Gl_Window_Driver::switch_back()`: re-binds whatever
/// shader `switchToGl1()` detached. Call from `GlWindow.drawEnd()`,
/// matching `switchToGl1()`'s own `mode() & modeOpengl3` guard.
version (OSX) {} else
void switchBack(FlWindow win)
{
    if (currentProg_ && glUseProgramFn_ !is null)
        glUseProgramFn_(cast(GLuint) currentProg_);
}

/**
 * The reading half of `Fl_Gl_Window_Driver::capture_gl_rectangle()`:
 * reads a rectangle of the current GL context's frame, which
 * `fl.gl_window.GlWindow.capture()` (the public entry point) has just
 * drawn, as an `RGBImage`. `x`, `y`, `w`, `h` are in FLTK units,
 * `pixelH` is the window's height in pixels. Takes plain values rather
 * than the `GlWindow` to avoid a circular import with `fl.gl_window`.
 */
RGBImage captureGlRectangle(float pixelsPerUnit, int pixelH, int x, int y, int w, int h)
{
    if (pixelsPerUnit != 1)
    {
        x = cast(int)(x * pixelsPerUnit);
        y = cast(int)(y * pixelsPerUnit);
        w = cast(int)(w * pixelsPerUnit);
        h = cast(int)(h * pixelsPerUnit);
    }

    int byteWidth = w * 3;
    byteWidth = (byteWidth + 3) & ~3;
    auto baseAddress = new ubyte[byteWidth * h];
    glPushClientAttrib(GL_CLIENT_PIXEL_STORE_BIT);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    glPixelStorei(GL_PACK_ROW_LENGTH, 0);
    glPixelStorei(GL_PACK_SKIP_ROWS, 0);
    glPixelStorei(GL_PACK_SKIP_PIXELS, 0);
    glReadPixels(x, pixelH - (y + h), w, h, GL_RGB, GL_UNSIGNED_BYTE, baseAddress.ptr);
    glPopClientAttrib();

    // GL gives a bottom-to-top image; flip it top-to-bottom to match
    // Fl_RGB_Image's own row order.
    auto tmp = new ubyte[byteWidth];
    for (int i = 0; i < h / 2; i++)
    {
        auto p = baseAddress[i * byteWidth .. (i + 1) * byteWidth];
        auto q = baseAddress[(h - 1 - i) * byteWidth .. (h - i) * byteWidth];
        tmp[] = p[];
        p[] = q[];
        q[] = tmp[];
    }

    return new RGBImage(baseAddress, w, h, 3, byteWidth);
}
