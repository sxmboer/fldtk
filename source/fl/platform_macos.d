/*
 * The macOS platform layer: windows, the event loop, keyboard and mouse
 * input, cursors, screens and the clipboard, through AppKit. The macOS
 * counterpart of `fl.platform_x11` and `fl.platform_win32`, with the
 * same free functions, called from `fl.core` and `fl.window`.
 *
 * Ported from FLTK 1.5.0's `src/Fl_cocoa.mm`, with the parts of
 * `src/drivers/Cocoa/Fl_Cocoa_Window_Driver.cxx`,
 * `src/drivers/Cocoa/Fl_Cocoa_Screen_Driver.cxx` and
 * `src/Fl_get_key_mac.cxx` they need. The Objective-C classes of
 * `Fl_cocoa.mm` (`FLWindow`, `FLView`, `FLWindowDelegate`,
 * `FLAppDelegate`, `FLaboutItemTarget`) are D classes with
 * `extern (Objective-C)` linkage (https://dlang.org/spec/objc_interface.html),
 * keeping their names and selectors; the C++ driver methods become free
 * functions named after fldtk's platform API (`Fl_Cocoa_Window_Driver::
 * makeWindow()` is `createWindow()`, `make_current()` is
 * `makeCurrent()`, ...). FLTK's `Fl_X` and `Fl_Cocoa_Window_Driver`
 * fields are merged in `WindowRecord`.
 *
 * Drawing follows FLTK on macOS 10.14 and later, whose views are
 * layer-backed (`views_use_CA`): each window's view draws into its own
 * bitmap (`FLView.aux_bitmap`), which `drawRect:` copies to the screen.
 * `flushDamage()` (FLTK's `Fl::flush()`) asks the views of damaged
 * windows to display; their `drawRect:` runs the window's `draw()`
 * through `makeCurrent()`, which points the Quartz driver
 * (`fl.quartz_graphics_driver`) at the bitmap.
 *
 * Milestone 1 of the port left out, compared with FLTK: drag and drop,
 * the system menu bar, enabling/disabling input methods
 * (`enable_im()`), window icons and shapes, OpenGL windows and printing
 * (`fl.printer_macos`) and pen input (`fl.macos_pen_driver`), all ported
 * since; touch input, the capture of title bars, and the `add_fd()` select() thread (file
 * descriptors are polled between events instead, as on Windows).
 */
module fl.platform_macos;

version (OSX):

import core.attribute : selector;
import core.stdc.stdlib : malloc, free, calloc;
import std.string : toStringz, fromStringz;
import std.math : lround, round, floor;

import fl.cocoa;
import fl.quartz;
import fl.quartz_graphics_driver : QuartzGraphicsDriver;
import fl.window : FlWindow = Window, resizeBugFix_;
import fl.enumerations : Event, Keysym, EventState, stateShift, stateCtrl, stateAlt, stateMeta,
    stateCapsLock, stateButton1, stateButton2, stateButton3, stateButton4, stateButton5,
    button, backSpace, tab, enter, escape, home, left, up, right, down, pageUp, pageDown,
    end, insert, deleteKey, capsLock, numLock, shiftL, shiftR, kp, kpEnter, kpLast,
    controlL, controlR, altL, altR, metaL, metaR, menu, help, f, fLast, isoKey,
    volumeDown, volumeMute, volumeUp, kana, eisu, yen, jisUnderscore, pause, scrollLock, print,
    Beep, CursorShape = Cursor, damageAll, damageOverlay, fdRead, GesturePhase;
import fl.image : Image, RGBImage;
import fl.bitmap : Bitmap;
import fl.pixmap : Pixmap;
import fl.rect : Rect;
import fl.widget : Widget;
import fl.overlay_window : OverlayWindow;
import fl.gl_window : GlWindow;
import glWindow = fl.gl_window;
import fl.graphics_driver : currentDriver;
import fldraw = fl.draw;
import fl.core;
import fl.sys_menu_bar : SysMenuBar, sysMenuBar_, MacAppMenu;
import fl.macos_sys_menu_bar : localizedWithName, initSysMenuBar, newWindow, removeWindow, renameWindow, selectWindow,
    menuItemDoCallback, menuItemCustomCallback, menuItemDirectCallback;
static import fl.macos_sys_menu_bar;

// ---------------------------------------------------------------------
// State (the file-scope variables of Fl_cocoa.mm)
// ---------------------------------------------------------------------

private __gshared NSApplication NSApp;

/// height of menubar-containing screen used to convert between Cocoa
/// and FLTK global screen coordinates
private int mainScreenHeight_;
/// through_drawRect = YES means the drawRect: message was sent to the
/// view, thus the graphics context was prepared by the system
private bool throughDrawRect_;
/// through_Fl_X_flush = YES means flushWindow() was called
private bool throughFlush_;
/// we need this to compensate for a missing(?) mouse capture
private NSWindow capture_;
/// the window drawing goes to (FLTK's `fl_window`)
private FLWindow currentXid_;
/// the moved window which brings its subwins with it
private FlWindow startingMovedWindow_;

/// `Fl_Cocoa_Screen_Driver::next_marked_length` and the insertion
/// point location (`insertion_point_location()`).
private int nextMarkedLength_;
private int insertionX_, insertionY_, insertionHeight_;
private bool insertionValid_;

private enum : short { FLTKBreakLoopEvent = 1, FLTKDataReadyEvent }

private QuartzGraphicsDriver quartzDriver_;

/// One shown window: FLTK's `Fl_X` (`xid`, `w`, `next`, `region`)
/// merged with the `Fl_Cocoa_Window_Driver` fields.
private struct WindowRecord
{
    FLWindow xid;
    FlWindow widget;
    WindowRecord* next;

    NSCursor cursor;
    CGContextRef gc;
    bool hasSubRect;
    CGRect subRect;
    int waitForExpose;
    // window_flags_
    bool mappedToRetina, changedResolution, viewResized, throughResize;

    // The accumulated damage rectangle since the last draw (FLTK's
    // `Fl_X::region`), in FLTK units, as on X11 and Windows.
    bool hasDamageRegion;
    int damageX, damageY, damageW, damageH;
    bool fullRepaintPending;

    /// Where the window was before it went fullscreen over several
    /// screens (FLTK's `no_fullscreen_x()` ...), `w == 0` when unset.
    Rect noFullscreen;
    /// Where a borderless window was before `maximizeOn()`.
    Rect unmaximized;

    // Declared so the compiler doesn't generate them: the generated ones
    // need TypeInfo of the Objective-C class fields, which LDC
    // references but doesn't emit (an undefined `__Class` symbol at link
    // time). Records are only ever compared by address.
    bool opEquals(ref const WindowRecord other) const { return &this is &other; }
    size_t toHash() const nothrow @safe { return 0; }
}

private WindowRecord* first_;

private WindowRecord* find(NSWindow xid)
{
    for (auto rec = first_; rec !is null; rec = rec.next)
        if (rec.xid is xid) return rec;
    return null;
}

private WindowRecord* recordFor(const(FlWindow) win)
{
    if (win is null) return null;
    for (auto rec = first_; rec !is null; rec = rec.next)
        if (rec.widget is win) return rec;
    return null;
}

/// `fl_xid()`: the `FLWindow` of a shown window.
package(fl) FLWindow xidOf(const(FlWindow) win)
{
    auto rec = recordFor(win);
    return rec !is null ? rec.xid : null;
}

/// Backs `fl.core.firstWindow()`.
FlWindow firstWindowWidget()
{
    return first_ !is null ? first_.widget : null;
}

/// Backs `fl.core.nextWindow()`.
FlWindow nextWindowWidget(FlWindow window)
{
    for (auto rec = first_; rec !is null; rec = rec.next)
        if (rec.widget is window) return rec.next !is null ? rec.next.widget : null;
    return null;
}

/// Backs `fl.core.firstWindow(Window)`.
void makeWindowFirst(FlWindow window)
{
    WindowRecord** pp = &first_;
    while (*pp !is null && (*pp).widget !is window)
        pp = &(*pp).next;
    if (*pp is null || *pp is first_) return;
    auto rec = *pp;
    *pp = rec.next;
    rec.next = first_;
    first_ = rec;
}

/// Runs `dg`, reporting any D exception instead of letting it unwind
/// through AppKit's Objective-C frames, as `fl.platform_win32.wndProc()`
/// does through Win32's.
package(fl) void guarded(scope void delegate() dg) nothrow
{
    try dg();
    catch (Throwable t)
    {
        try
        {
            import std.stdio : stderr;
            stderr.writeln("fldtk: unhandled ", typeid(t).name, " in a Cocoa callback: ", t.toString());
            stderr.flush();
        }
        catch (Throwable) {}
    }
}

/// An autoreleased NSString with `s`'s text.
package(fl) NSString nsString(const(char)[] s)
{
    return NSString.stringWithUTF8String(toStringz(s));
}

package(fl) string dString(NSString s)
{
    if (s is null) return "";
    auto p = s.UTF8String();
    return p is null ? "" : fromStringz(p).idup;
}

/// The FLTK scale (`Fl::screen_driver()->scale(0)`): macOS has one
/// scale for all screens.
private float scale0() { return screenScale(0); }

// -- for fl.gl_window_driver (Fl_Cocoa_Gl_Window_Driver's uses of
// Fl_Cocoa_Window_Driver) -----------------------------------------------

/// The content view of shown window `win`, or null.
package(fl) NSView contentViewOf(const(FlWindow) win)
{
    auto rec = recordFor(win);
    return rec !is null ? rec.xid.contentView() : null;
}

/// Whether `win` is on a Retina display (`mapped_to_retina()`).
package(fl) bool mappedToRetina(const(FlWindow) win)
{
    auto rec = recordFor(win);
    return rec !is null && rec.mappedToRetina;
}

/// Whether `win` moved between displays of different resolutions since
/// the last call (`changed_resolution()`, then `changed_resolution(false)`).
package(fl) bool takeChangedResolution(const(FlWindow) win)
{
    auto rec = recordFor(win);
    if (rec is null || !rec.changedResolution) return false;
    rec.changedResolution = false;
    return true;
}

/// The part of subwindow `win` inside its parents (`subRect()`), in
/// FLTK units of `win`: false if it is all visible.
package(fl) bool subRectOf(const(FlWindow) win, out CGRect r)
{
    auto rec = recordFor(win);
    if (rec is null || !rec.hasSubRect) return false;
    r = rec.subRect;
    return true;
}

/// The FLTK scale of the screens (one for all on macOS).
package(fl) float glScale() { return scale0(); }

// ---------------------------------------------------------------------
// The graphics driver
// ---------------------------------------------------------------------

/// Creates the Quartz driver and makes it `fl.graphics_driver.
/// currentDriver`, as `fl.platform_win32.ensureGraphicsDriver()` does
/// with GDI: every `fl.draw` primitive goes through it on macOS.
package(fl) void ensureGraphicsDriver()
{
    if (quartzDriver_ !is null) return;
    quartzDriver_ = new QuartzGraphicsDriver;
    currentDriver = quartzDriver_;
}

/// The one process-wide Quartz driver, for `fl.draw`'s text leaves and
/// offscreens and for `fl.image_surface.ImageSurface`.
package(fl) QuartzGraphicsDriver plainGraphicsDriver()
{
    ensureGraphicsDriver();
    return quartzDriver_;
}

// ---------------------------------------------------------------------
// Application start (Fl_Cocoa_Screen_Driver::open_display_platform())
// ---------------------------------------------------------------------

private extern (C) nothrow @nogc
{
    struct objc_image_info { uint version_; uint flags; }
    Class objc_readClassPair(Class cls, const(objc_image_info)* info);
    void* dlsym(void* handle, const(char)* symbol);
    void* dlopen(const(char)* path, int mode);
}
private enum void* RTLD_DEFAULT = cast(void*) -2;
private enum int RTLD_LAZY = 1;

/// The Objective-C classes fldtk defines.
private immutable string[11] objcClasses =
    ["FLWindow", "FLView", "FLWindowDelegate", "FLAppDelegate", "FLaboutItemTarget", "FLMenuItem",
     "PrintWithTitlebarItem",
     // fl.macos_native_file_chooser's
     "FLopenDelegate", "FLsaveDelegate", "FLHiddenFilesAction",
     // fl.printer_macos's
     "print_panel_delegate"];

/**
 * Registers this module's Objective-C classes with the runtime. LDC
 * (1.43) emits each class's structures (`_OBJC_CLASS_$_FLView`, ...)
 * but no `__objc_classlist` entry, so the runtime never registers them
 * when the program loads: messages to them work, but `objc_getClass()`
 * doesn't find them and the runtime can't map their metaclass back to
 * the class, which aborts the program ("no class for metaclass") as
 * soon as AppKit observes a window. `objc_readClassPair()` registers a
 * class written by a compiler; the class structures are found by name
 * (an executable exports its global symbols), since a D declaration of
 * them would clash with the compiler's own. A class the runtime already
 * knows (a compiler that emits the list) is left alone. Must run before
 * the first message to any of these classes.
 */
private void registerClasses()
{
    __gshared objc_image_info info;
    foreach (name; objcClasses)
    {
        if (objc_getClass(name.toStringz) !is null) continue;
        auto cls = dlsym(RTLD_DEFAULT, ("OBJC_CLASS_$_" ~ name).toStringz);
        if (cls !is null)
            objc_readClassPair(cls, &info);
        else
        {
            import std.stdio : stderr;
            stderr.writeln("fldtk: Objective-C class ", name, " not found; was the program linked with -dead_strip?");
        }
    }
}

private bool isBundled()
{
    static int value = 2;
    if (value == 2)
    {
        value = 1;
        NSBundle bundle = NSBundle.mainBundle();
        if (bundle !is null)
        {
            NSString exe = bundle.executablePath().stringByStandardizingPath();
            NSString bpath = bundle.bundlePath().stringByStandardizingPath();
            NSString exeDir = exe.stringByDeletingLastPathComponent();
            if (bpath.isEqualToString(exe) || bpath.isEqualToString(exeDir)) value = 0;
        }
        else
            value = 0;
    }
    return value == 1;
}

/// Ported from `foreground_and_activate()`, with
/// `setActivationPolicy:` (macOS 10.6) in place of the deprecated
/// Carbon `TransformProcessType()`.
private void foregroundAndActivate()
{
    if (!isBundled()) // only transform the application type for unbundled apps
        NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
    NSApp.activateIgnoringOtherApps(true);
}

/// Ported from `Fl_Cocoa_Screen_Driver::open_display_platform()`.
void openDisplay()
{
    static bool opened = false;
    if (opened) return;
    opened = true;

    registerClasses();
    ensureGraphicsDriver();
    bool needNewApp = NSApp is null;
    NSApp = NSApplication.sharedApplication();
    NSAutoreleasePool.alloc().init(); // never released
    NSApp.setDelegate(FLAppDelegate.alloc().init());
    if (needNewApp)
    {
        NSApp.finishLaunching();
        // Unbundled app may require this so delegate receives applicationDidFinishLaunching:
        // even if doc states this is sent at the end of finishLaunching.
        if (!isBundled())
            NSApp.nextEventMatchingMask(NSEventMaskAny, null, NSDefaultRunLoopMode, false);
    }
    if (macOSVersion() < 140000)
    {
        // empty the event queue but keep system events for drag&drop of files at launch
        NSEvent ignored;
        do
            ignored = NSApp.nextEventMatchingMask(NSEventMaskAny & ~NSEventMaskSystemDefined,
                NSDate.dateWithTimeIntervalSinceNow(0), NSDefaultRunLoopMode, true);
        while (ignored !is null);
    }
    if (!NSApp.isActive()) foregroundAndActivate();
    if (NSApp.servicesMenu() is null) createAppleMenu();
    mainScreenHeight_ = cast(int) CGDisplayBounds(CGMainDisplayID()).size.height;
    auto center = NSNotificationCenter.defaultCenter();
    center.addObserver(windowDelegateInstance(), sel_registerName("anyWindowWillClose:"),
        NSWindowWillCloseNotification, null);
    center.addObserver(windowDelegateInstance(), sel_registerName("viewDidResize:"),
        NSViewFrameDidChangeNotification, null);
    if (!NSThread.isMultiThreaded())
    {
        // With old OS X versions, it is necessary to create one thread for secondary pthreads to be
        // allowed to use cocoa, especially to create an NSAutoreleasePool.
        // We create a thread that does nothing so it completes very fast:
        NSThread.detachNewThreadSelector(sel_registerName("doNothing:"), windowDelegateInstance(), null);
    }
    // the system colors and the FL_COMMAND shortcuts' labels
    fl.core.flLocalAlt = "\u2325\\";   // U+2325 (option key)
    fl.core.flLocalCtrl = "\u2303\\";  // U+2303 (up arrowhead)
    fl.core.flLocalMeta = "\u2318\\";  // U+2318 (place of interest sign)
    fl.core.flLocalShift = "\u21E7\\"; // U+21E7 (upwards white arrow)
}

/// Ported from `Fl_Darwin_System_Driver::calc_mac_os_version()`: the
/// running macOS version, as 100604 for 10.6.4 (macOS 11 and later
/// are 110000, 120000, ...).
int macOSVersion()
{
    static int version_;
    if (version_) return version_;
    auto v = NSProcessInfo.processInfo().operatingSystemVersion();
    version_ = cast(int)(v.majorVersion * 10000 + v.minorVersion * 100 + v.patchVersion);
    return version_;
}

/// Ported from `attempt_close_all_windows()`.
private void attemptCloseAllWindows()
{
    import fl.widget_tracker : WidgetTracker;

    while (first_ !is null)
    {
        FlWindow win = firstWindowWidget();
        if (win.parent() !is null) win = win.topWindow();
        auto wt = new WidgetTracker(win); // track the window object
        dispatch(Event.close, win);
        if (wt.exists() && win.shown()) // the user didn't close win
            break;
    }
    if (firstWindowWidget() is null)
    {
        programShouldQuit(true);
        breakMacEventLoop(); // necessary when called through menu and in Fl::wait()
    }
}

/// Ported from `Fl_Cocoa_Screen_Driver::breakMacEventLoop()`: posts an
/// application-defined event, which ends the current wait. Safe from
/// any thread, so it also backs `fl.core.awake()`.
private void breakMacEventLoop()
{
    NSEvent event = NSEvent.otherEventWithType(NSEventTypeApplicationDefined, NSMakePoint(0, 0), 0, 0,
        0, null, FLTKBreakLoopEvent, 0, 0);
    NSApp.postEvent(event, false);
}

/// Backs `fl.core.awake()`.
package(fl) void wakeMainThread()
{
    if (NSApp is null) return;
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    breakMacEventLoop();
}

extern (Objective-C) class FLAppDelegate : NSObject
{
    override static FLAppDelegate alloc() @selector("alloc");
    override FLAppDelegate init() @selector("init");

    BOOL applicationSupportsSecureRestorableState(NSApplication app)
        @selector("applicationSupportsSecureRestorableState:")
    {
        // Avoids macOS 14 warning message when app is launched from command line
        return macOSVersion() >= 140000;
    }

    void applicationDidFinishLaunching(NSNotification notification) @selector("applicationDidFinishLaunching:")
    {
        if (macOSVersion() >= 101300 && NSApp.isRunning()) NSApp.stop(null);
    }

    NSUInteger applicationShouldTerminate(NSApplication sender) @selector("applicationShouldTerminate:")
    {
        guarded({ attemptCloseAllWindows(); });
        return NSTerminateCancel;
    }

    void applicationDidBecomeActive(NSNotification notify) @selector("applicationDidBecomeActive:")
    {
        guarded({
            // update clipboard status
            clipboardCheck();
            /* Cocoa organizes the Z depth of windows on a global priority. FLTK however
             expects the window manager to organize Z level by application. The trickery
             below will change Z order during activation and deactivation. */
            fixupWindowLevels();
            dispatch(Event.appActivate, null);
        });
    }

    void applicationDidUpdate(NSNotification aNotification) @selector("applicationDidUpdate:")
    {
        guarded({ syncInputSources(); });
    }

    void applicationDidChangeScreenParameters(NSNotification unused)
        @selector("applicationDidChangeScreenParameters:")
    {
        guarded({ // react to changes in screen numbers and positions
            mainScreenHeight_ = cast(int) CGDisplayBounds(CGMainDisplayID()).size.height;
            screens_ = null;
            dispatch(Event.screenConfigurationChanged, null);
        });
    }

    void applicationWillResignActive(NSNotification notify) @selector("applicationWillResignActive:")
    {
        guarded({
            FLWindow top;
            // sort in all regular windows
            for (auto x = first_; x !is null; x = x.next)
                if (x.widget !is null && x.xid !is null && !x.widget.modal() && !x.widget.nonModal())
                {
                    if (top is null) top = x.xid;
                }
            // now sort in all modals, finally all non-modals
            foreach (pass; 0 .. 2)
                for (auto x = first_; x !is null; x = x.next)
                {
                    if (x.widget is null || x.xid is null || !x.xid.isVisible()) continue;
                    if (pass == 0 ? x.widget.modal() : x.widget.nonModal())
                    {
                        x.xid.setLevel(NSNormalWindowLevel);
                        if (top !is null) x.xid.orderWindow(NSWindowAbove, top.windowNumber());
                    }
                }
            dispatch(Event.appDeactivate, null);
        });
    }

    void applicationWillHide(NSNotification notify) @selector("applicationWillHide:")
    {
        guarded({
            for (auto x = first_; x !is null; x = x.next)
                if (x.widget.parent() is null) dispatch(Event.hide, x.widget);
        });
    }

    void applicationWillUnhide(NSNotification notify) @selector("applicationWillUnhide:")
    {
        guarded({
            for (auto x = first_; x !is null; x = x.next)
                if (x.widget.parent() is null && !x.xid.isMiniaturized()) dispatch(Event.show, x.widget);
        });
    }
}

/// Ported from `PrintWithTitlebarItem`: the application menu's item
/// toggling whether "Print Front Window" prints the title bar. Its
/// represented object is the "Print Front Window" item, which it renames.
extern (Objective-C) class PrintWithTitlebarItem : NSMenuItem
{
    override static PrintWithTitlebarItem alloc() @selector("alloc");
    override PrintWithTitlebarItem initWithTitle(NSString title, SEL action, NSString key)
        @selector("initWithTitle:action:keyEquivalent:");

    void toggleCallback() @selector("toggleCallback")
    {
        auto item = cast(NSMenuItem) representedObject();
        string title;
        if (state() == NSControlStateValueOn)
        {
            setState(NSControlStateValueOff);
            title = MacAppMenu.printNoTitlebar;
        }
        else
        {
            setState(NSControlStateValueOn);
            title = MacAppMenu.print;
        }
        item.setTitle(localizedWithName(title, ""));
    }
}

private __gshared PrintWithTitlebarItem printWithTitlebarItem_;

/// What the "Print Front Window" item does: `fl.printer_macos`'s
/// `printOrCopyWindow()`, given by that module (importing it here would
/// make a cycle of modules with module constructors). The item is only
/// shown when it is set.
package(fl) __gshared int function(FlWindow win, bool grabDecoration, int mode) printOrCopyWindow_;

/// Ported from `FLaboutItemTarget`: the target of the Apple menu's
/// About, Print Front Window and Quit items.
extern (Objective-C) class FLaboutItemTarget : NSObject
{
    override static FLaboutItemTarget alloc() @selector("alloc");
    override FLaboutItemTarget init() @selector("init");

    BOOL validateMenuItem(NSMenuItem item) @selector("validateMenuItem:")
    {
        // invalidate the Quit item of the application menu when running modal
        if (modal() is null || item.action() != sel_registerName("terminate:")) return true;
        return false;
    }

    void showPanel() @selector("showPanel")
    {
        NSApp.orderFrontStandardAboutPanel(null);
    }

    void printPanel() @selector("printPanel")
    {
        bool grabDecoration = printWithTitlebarItem_.state() == NSControlStateValueOn;
        guarded({ printOrCopyWindow_(fl.core.firstWindow(), grabDecoration, 1); });
    }

    void terminate(NSObject sender) @selector("terminate:")
    {
        guarded({ attemptCloseAllWindows(); });
    }
}

/// Ported from `createAppleMenu()`. Labels are those of `MacAppMenu`.
/// The Print Front Window items are there when `fl.printer_macos` is in
/// the program (it sets `printOrCopyWindow_`).
private void createAppleMenu()
{
    static bool created = false;
    if (created) return;
    created = true;

    NSString nsappname = cast(NSString) NSBundle.mainBundle().objectForInfoDictionaryKey(nsString("CFBundleName"));
    string appname = nsappname !is null ? dString(nsappname) : dString(NSProcessInfo.processInfo().processName());
    NSMenu appleMenu = NSMenu.alloc().initWithTitle(nsString(""));
    auto about = FLaboutItemTarget.alloc().init();
    NSMenuItem menuItem = appleMenu.addItemWithTitle(localizedWithName(MacAppMenu.about, appname),
        sel_registerName("showPanel"), nsString(""));
    menuItem.setTarget(about);
    appleMenu.addItem(NSMenuItem.separatorItem());
    // Print front window
    NSString title = localizedWithName(MacAppMenu.print, appname);
    if (title.length() > 0 && printOrCopyWindow_ !is null)
    {
        menuItem = appleMenu.addItemWithTitle(title, sel_registerName("printPanel"), nsString(""));
        menuItem.setTarget(about);
        menuItem.setEnabled(true);
        // Toggle "Print Window with titlebar" / "Print Window"
        title = localizedWithName(MacAppMenu.toggleTitlebarPrint, appname);
        printWithTitlebarItem_ = PrintWithTitlebarItem.alloc().initWithTitle(title,
            sel_registerName("toggleCallback"), nsString(""));
        appleMenu.addItem(printWithTitlebarItem_);
        printWithTitlebarItem_.setTarget(printWithTitlebarItem_);
        printWithTitlebarItem_.setRepresentedObject(menuItem);
        printWithTitlebarItem_.setState(NSControlStateValueOn);
        printWithTitlebarItem_.setEnabled(true);
        appleMenu.addItem(NSMenuItem.separatorItem());
    }
    // Services Menu
    NSMenu services = NSMenu.alloc().initWithTitle(nsString(""));
    menuItem = appleMenu.addItemWithTitle(localizedWithName(MacAppMenu.services, appname), null, nsString(""));
    appleMenu.setSubmenu(services, menuItem);
    appleMenu.addItem(NSMenuItem.separatorItem());
    // Hide AppName
    appleMenu.addItemWithTitle(localizedWithName(MacAppMenu.hide, appname), sel_registerName("hide:"), nsString("h"));
    // Hide Others
    menuItem = appleMenu.addItemWithTitle(localizedWithName(MacAppMenu.hideOthers, appname),
        sel_registerName("hideOtherApplications:"), nsString("h"));
    menuItem.setKeyEquivalentModifierMask(NSEventModifierFlagOption | NSEventModifierFlagCommand);
    // Show All
    appleMenu.addItemWithTitle(localizedWithName(MacAppMenu.show, appname), sel_registerName("unhideAllApplications:"), nsString(""));
    appleMenu.addItem(NSMenuItem.separatorItem());
    // Quit AppName
    menuItem = appleMenu.addItemWithTitle(localizedWithName(MacAppMenu.quit, appname), sel_registerName("terminate:"),
        nsString("q"));
    menuItem.setTarget(about);

    /* Put menu into the menubar */
    menuItem = NSMenuItem.alloc().initWithTitle(nsString(""), null, nsString(""));
    menuItem.setSubmenu(appleMenu);
    NSMenu mainmenu = NSMenu.alloc().initWithTitle(nsString(""));
    mainmenu.addItem(menuItem);
    NSApp.setMainMenu(mainmenu);
    NSApp.setServicesMenu(services);
    services.release();
    mainmenu.release();
    appleMenu.release();
    menuItem.release();
    initSysMenuBar(); // the handler of the shortcuts of the application menu
}

// ---------------------------------------------------------------------
// FLMenuItem
// ---------------------------------------------------------------------

/**
 * Ported from `FLMenuItem`, the `NSMenuItem` of an `Fl_Menu_Item` of the
 * system menu bar, which is its own target, so that choosing it runs the
 * `MenuItem`'s callback. The work is done by `fl.macos_sys_menu_bar`.
 *
 * Other modules create one with `newFLMenuItem()` and never name the
 * class. The reason is an LDC 1.43 bug: the compiler crashes when two
 * modules define Objective-C classes in D, or one uses a class the other
 * defines, if both are compiled in the same run with one object file per
 * module, as `dub build` does. So all of fldtk's Objective-C classes are
 * in this module.
 */
extern (Objective-C) class FLMenuItem : NSMenuItem
{
    override static FLMenuItem alloc() @selector("alloc");
    override FLMenuItem initWithTitle(NSString title, SEL action, NSString key)
        @selector("initWithTitle:action:keyEquivalent:");

    /// The action of the items of the system menu bar.
    void doCallback() @selector("doCallback")
    {
        guarded({ menuItemDoCallback(this); });
    }

    /// The action of the items added by `MacAppMenu.customApplicationMenuItems()`.
    void customCallback() @selector("customCallback")
    {
        guarded({ menuItemCustomCallback(this); });
    }

    /// The action of the "About" item that `SysMenuBar.about()` sets.
    void directCallback() @selector("directCallback")
    {
        guarded({ menuItemDirectCallback(this); });
    }

    BOOL validateMenuItem(NSMenuItem item) @selector("validateMenuItem:")
    {
        bool valid = true;
        guarded({ valid = fl.macos_sys_menu_bar.validateMenuItem(item); });
        return valid;
    }
}

/// A new `FLMenuItem`, retained (see `FLMenuItem` on why the type is hidden).
package(fl) NSMenuItem newFLMenuItem(NSString title, SEL action)
{
    return FLMenuItem.alloc().initWithTitle(title, action, nsString(""));
}

// ---------------------------------------------------------------------
// The file panels' delegates (Fl_Native_File_Chooser_MAC.mm)
// ---------------------------------------------------------------------

// The bodies of these classes' methods are functions of
// fl.macos_native_file_chooser, given to the functions that make them:
// importing that module here would make a cycle of modules with module
// constructors (through fl.file_chooser and fl.core).

/// `fl.macos_native_file_chooser.openDelegateShows()`.
package(fl) alias OpenDelegateShows = bool function(NSPopUpButton popup, Object patterns, NSString filename);
/// `fl.macos_native_file_chooser.saveDelegateFilename()`.
package(fl) alias SaveDelegateFilename = NSString function(bool saveasConfirm, NSString filename, bool okFlag);
/// `fl.macos_native_file_chooser.saveDelegateChangedPopup()`.
package(fl) alias SaveDelegateChangedPopup = void function(NSSavePanel dialog, NSPopUpButton sender);

/// Ported from `FLopenDelegate`: shows only the files that match the
/// pattern chosen in the open panel's popup, and folders.
extern (Objective-C) class FLopenDelegate : NSObject
{
    NSPopUpButton nspopup;
    /// The chooser keeps it alive while the panel is up.
    Object filterPattern;
    OpenDelegateShows shows;

    override static FLopenDelegate alloc() @selector("alloc");
    override FLopenDelegate init() @selector("init");

    BOOL shouldShowFilename(NSObject sender, NSString filename) @selector("panel:shouldShowFilename:")
    {
        bool show = true;
        guarded({ show = shows(nspopup, filterPattern, filename); });
        return show;
    }

    BOOL shouldEnableURL(NSObject sender, NSURL url) @selector("panel:shouldEnableURL:")
    {
        bool show = true;
        guarded({ show = shows(nspopup, filterPattern, url.path()); });
        return show;
    }
}

/// A new, autoreleased `FLopenDelegate` (`-[FLopenDelegate
/// setPopup:filter_pattern:]`).
package(fl) NSObject newOpenDelegate(NSPopUpButton popup, Object patterns, OpenDelegateShows shows)
{
    auto d = FLopenDelegate.alloc().init();
    d.nspopup = popup;
    d.filterPattern = patterns;
    d.shows = shows;
    d.autorelease();
    return d;
}

/// Ported from `FLsaveDelegate`: lets the save panel replace a file
/// without asking unless `saveasConfirm` is set, and changes the file
/// name's extension to the type chosen in the popup (`useFilterExt`).
extern (Objective-C) class FLsaveDelegate : NSObject
{
    NSSavePanel dialog;
    BOOL saveasConfirm;
    SaveDelegateFilename filenameOf;
    SaveDelegateChangedPopup popupChanged;

    override static FLsaveDelegate alloc() @selector("alloc");
    override FLsaveDelegate init() @selector("init");

    NSString userEnteredFilename(NSObject sender, NSString filename, BOOL okFlag)
        @selector("panel:userEnteredFilename:confirmed:")
    {
        NSString name = filename;
        guarded({ name = filenameOf(saveasConfirm, filename, okFlag); });
        return name;
    }

    void changedPopup(NSObject sender) @selector("changedPopup:")
    {
        guarded({ popupChanged(dialog, cast(NSPopUpButton) cast(void*) sender); });
    }
}

/// A new, autoreleased `FLsaveDelegate` for `panel` (`-[FLsaveDelegate
/// panel:]` and `option:`).
package(fl) NSObject newSaveDelegate(NSSavePanel panel, bool saveasConfirm, SaveDelegateFilename filenameOf,
    SaveDelegateChangedPopup popupChanged)
{
    auto d = FLsaveDelegate.alloc().init();
    d.dialog = panel;
    d.saveasConfirm = saveasConfirm;
    d.filenameOf = filenameOf;
    d.popupChanged = popupChanged;
    d.autorelease();
    return d;
}

/// Ported from `FLHiddenFilesAction`: the "Show hidden files" button's
/// target.
extern (Objective-C) class FLHiddenFilesAction : NSObject
{
    NSSavePanel panel;
    NSButton button;

    override static FLHiddenFilesAction alloc() @selector("alloc");
    override FLHiddenFilesAction init() @selector("init");

    void action() @selector("action")
    {
        panel.setShowsHiddenFiles(button.intValue() != 0);
    }
}

/// The target of `button`, which shows `panel`'s hidden files; one for
/// the program, never released, as in FLTK.
package(fl) NSObject hiddenFilesTarget(NSSavePanel panel, NSButton button)
{
    static FLHiddenFilesAction target;
    if (target is null) target = FLHiddenFilesAction.alloc().init();
    target.panel = panel;
    target.button = button;
    return target;
}


// ---------------------------------------------------------------------
// The print panel's delegate (Fl_Cocoa_Printer_Driver.mm)
// ---------------------------------------------------------------------

/// Ported from `print_panel_delegate`: stores the print panel's answer,
/// when it was a sheet, where its context info points.
extern (Objective-C) class print_panel_delegate : NSObject
{
    override static print_panel_delegate alloc() @selector("alloc");
    override print_panel_delegate init() @selector("init");

    void printPanelDidEnd(NSPrintPanel printPanel, NSInteger returnCode, NSInteger* contextInfo)
        @selector("printPanelDidEnd:returnCode:contextInfo:")
    {
        *contextInfo = returnCode;
    }
}

/// A new `print_panel_delegate`, retained, for `fl.printer_macos`.
package(fl) NSObject newPrintPanelDelegate()
{
    return print_panel_delegate.alloc().init();
}

// ---------------------------------------------------------------------
// FLWindow
// ---------------------------------------------------------------------

/// Ported from `@interface FLWindow : NSWindow`: an NSWindow that knows
/// its FLTK window.
extern (Objective-C) class FLWindow : NSWindow
{
    /// `Fl_Window *w`. The D object is kept alive by `WindowRecord.widget`
    /// (memory the GC scans), not by this Objective-C instance variable.
    FlWindow w;

    override static FLWindow alloc() @selector("alloc");
    override FLWindow initWithContentRect(NSRect r, NSUInteger style, NSUInteger backing, BOOL defer)
        @selector("initWithContentRect:styleMask:backing:defer:");

    override void close() @selector("close")
    {
        auto view = cast(FLView) contentView();
        if (view !is null) view.resetAuxBitmap();
        if (auto button = standardWindowButton(NSWindowDocumentIconButton)) button.setImage(null);
        super.close();
        if (view !is null)
            while (true)
            {
                NSArray a = view.trackingAreas();
                if (a.count() == 0) break;
                view.removeTrackingArea(cast(NSTrackingArea) a.objectAtIndex(0));
            }
        // when a fullscreen window is closed, windowDidResize may be sent after the close message was sent
        // and before the FLWindow receives the final dealloc message
        w = null;
    }

    override BOOL canBecomeKeyWindow() @selector("canBecomeKeyWindow")
    {
        auto m = modal();
        if (m !is null && m !is w)
            return false; // prevent the caption to be redrawn as active on click
                          //  when another modal window is currently the key win
        return !(w is null || w.output() || w.tooltipWindow() || w.menuWindow() || w.parent() !is null);
    }

    override BOOL canBecomeMainWindow() @selector("canBecomeMainWindow")
    {
        auto m = modal();
        if (m !is null && m !is w)
            return false;
        return !(w is null || w.tooltipWindow() || w.menuWindow() || w.parent() !is null);
    }

    /* With Mac OS 10.11 the green window button makes window fullscreen (covers system menu bar and dock).
     When there are subwindows, they are by default constrained not to cover the menu bar
     (this is arguably a Mac OS bug).
     Overriding the constrainFrameRect:toScreen: method removes this constraint.
     */
    override NSRect constrainFrameRect(NSRect frameRect, NSScreen screen) @selector("constrainFrameRect:toScreen:")
    {
        if (parentWindow() !is null) return frameRect; // do not constrain subwindows
        return super.constrainFrameRect(frameRect, screen); // will prevent a window from going above the menu bar
    }

    override void makeKeyWindow() @selector("makeKeyWindow")
    {
        // Necessary in this scenario at least:
        // transition of a subwindow-containing window from multiscreen-fullscreen mode to normal mode.
        if (canBecomeKeyWindow()) super.makeKeyWindow();
    }
}

/// `[FLWindow recursivelySendToSubwindows:applyToSelf:]`, with a D
/// function in place of the selector.
private void recursivelySendToSubwindows(FLWindow self, void function(FLWindow) fn, bool applyToSelf)
{
    if (applyToSelf) fn(self);
    NSArray children = self.childWindows();
    auto flwindowClass = objc_getClass("FLWindow");
    foreach (i; 0 .. children.count())
    {
        auto child = children.objectAtIndex(i);
        if (child.isKindOfClass(flwindowClass))
            recursivelySendToSubwindows(cast(FLWindow) child, fn, true);
    }
}

/// Ported from `[FLWindow setSubwindowFrame]`: have the cocoa position
/// and size of a (sub)window follow its FLTK data.
private void setSubwindowFrame(FLWindow self)
{
    FlWindow w = self.w;
    if (w is null || !w.visibleR()) return;
    FlWindow parent = w.window();
    NSPoint pt = fltkToCocoa(w, w.x(), w.y(), w.h());
    float s = scale0();
    int bt = parent !is null ? 0 : windowFrameSizes(w);
    NSRect rp = NSMakeRect(round(pt.x), round(pt.y), round(s * w.w()), round(s * w.h()) + bt);
    if (!NSEqualRects(rp, self.frame()))
        self.setFrame(rp, false);
    if (parent !is null && self.parentWindow() is null)
    { // useful when subwin is first shown, not when moved
        FLWindow pxid = xidOf(parent);
        pxid.addChildWindow(self, NSWindowAbove);
        self.orderWindow(NSWindowAbove, pxid.windowNumber());
    }
}

/// Ported from `[FLWindow checkSubwindowFrame]`: makes sure a subwindow
/// doesn't leak out of its parent window.
private void checkSubwindowFrame(FLWindow self)
{
    FlWindow w = self.w;
    if (w is null || w.parent() is null) return;
    FlWindow from = w, parent;
    CGRect full = CGRectMake(0, 0, w.w(), w.h()); // full subwindow area
    CGRect srect = full; // will become new subwindow clip
    int fromx = 0, fromy = 0;
    while ((parent = from.window()) !is null)
    { // loop over all parent windows
        fromx -= from.x(); // parent origin in subwindow's coordinates
        fromy -= from.y();
        CGRect prect = CGRectMake(fromx, fromy, parent.w(), parent.h());
        srect = CGRectIntersection(prect, srect); // area of subwindow inside its parent
        from = parent;
    }
    auto d = recordFor(w);
    if (d is null) return;
    CGRect currentClip = d.hasSubRect ? d.subRect : full; // current subwindow clip
    if (!CGRectEqualToRect(srect, currentClip))
    { // if new clip differs from current clip
        if (CGRectEqualToRect(srect, full))
            d.hasSubRect = false;
        else
        {
            d.hasSubRect = true;
            d.subRect = srect;
            if (srect.size.width == 0 && srect.size.height == 0) d.subRect.origin = CGPoint(0, 0);
        }
        w.redraw();
        auto view = cast(FLView) self.contentView();
        if (view.auxBitmap) view.display(); // subwindow needs redrawn
    }
}

// ---------------------------------------------------------------------
// FLView
// ---------------------------------------------------------------------

/// Ported from `@interface FLView : NSView <NSTextInputClient>`: the
/// content view of every FLTK window, which draws it and receives its
/// mouse, keyboard and text input events. See `Fl_cocoa.mm`'s "How FLTK
/// handles Mac OS text input" for the text input part.
extern (Objective-C) class FLView : NSView, NSTextInputClient, NSDraggingSource
{
    /// YES means keypress is being processed by handleEvent
    BOOL inKeyEvent;
    /// YES means Fl::handle(FL_KEYBOARD,) is needed after handleEvent processing
    BOOL needHandle;
    NSRange selectedRange_;
    /// all drawing to view goes there and is finally copied to the CALayer
    CGContextRef auxBitmap;

    override static FLView alloc() @selector("alloc");
    override FLView initWithFrame(NSRect r) @selector("initWithFrame:");

    BOOL didViewResolutionChange() @selector("didViewResolutionChange")
    {
        // determine whether window is mapped to a retina display
        FLWindow cw = cast(FLWindow) window();
        FlWindow win = cw !is null ? cw.w : null;
        auto d = recordFor(win);
        if (d is null) return false;
        bool previous = d.mappedToRetina;
        NSSize s = convertSizeToBacking(NSMakeSize(10, 10)); // 10.7
        d.mappedToRetina = cast(int)(s.width + 0.5) > 10;
        BOOL retval = d.waitForExpose == 0 && previous != d.mappedToRetina;
        if (retval)
        {
            d.changedResolution = true;
            if (cast(GlWindow) win is null)
            {
                resetAuxBitmap();
                win.redraw();
            }
        }
        return retval;
    }

    void createAuxBitmap(CGContextRef gc, BOOL r) @selector("createAuxBitmap:retina:")
    {
        // bitmap context-related functions (e.g., CGBitmapContextGetBytesPerRow) can't be used here
        // with macOS 11.0 "Big Sur"
        static CGColorSpaceRef cspace;
        if (!cspace) cspace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        int W = cast(int) frame().size.width, H = cast(int) frame().size.height;
        if (r) { W *= 2; H *= 2; }
        auxBitmap = CGBitmapContextCreate(null, W, H, 8, 0, cspace,
            kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
        CGContextClearRect(auxBitmap, CGRectMake(0, 0,
            CGBitmapContextGetWidth(auxBitmap), CGBitmapContextGetHeight(auxBitmap)));
        if (r) CGContextScaleCTM(auxBitmap, 2, 2);
    }

    void resetAuxBitmap() @selector("resetAuxBitmap")
    {
        if (auxBitmap) CGContextRelease(auxBitmap);
        auxBitmap = null;
    }

    /* Used by all GL or non-GL windows.
     * Gets called when a window is created, resized, or moved between retina and non-retina displays.
     * For non-GL windows, also called by flushWindow() because of the display message sent to the view.
     */
    void drawRect(NSRect rect) @selector("drawRect:")
    {
        guarded({
            FLWindow cw = cast(FLWindow) window();
            FlWindow win = cw !is null ? cw.w : null;
            if (win is null) return; // may happen after closing full-screen window
            auto d = recordFor(win);
            if (d is null) return;
            if (!throughFlush_ && !auxBitmap)
            {
                didViewResolutionChange();
                if (d.waitForExpose) d.waitForExpose = 0;
                d.hasDamageRegion = false;
                win.clearDamage(damageAll);
            }
            if (auto glw = cast(GlWindow) win)
            { // a GL window has no view bitmap: it draws through its GL context
                throughDrawRect_ = true;
                if (win.damage()) glWindow.flushGlWindow(glw);
                throughDrawRect_ = false;
                return;
            }
            CGContextRef destination = NSGraphicsContext.currentContext().CGContext();
            if (!auxBitmap) createAuxBitmap(destination, d.mappedToRetina);
            throughDrawRect_ = true;
            if (win.damage()) drawWindow(win);
            if (destination)
            {
                CGImageRef img = CGBitmapContextCreateImage(auxBitmap);
                CGContextDrawImage(destination, frame(), img);
                CGImageRelease(img);
            }
            releaseContext();
            if (!throughFlush_) win.clearDamage();
            throughDrawRect_ = false;
        });
    }

    override BOOL acceptsFirstResponder() @selector("acceptsFirstResponder")
    {
        return window().parentWindow() is null; // 10.2
    }

    override BOOL performKeyEquivalent(NSEvent theEvent) @selector("performKeyEquivalent:")
    {
        /* The condition below is always false (and therefore the return statement doesn't run)
         for the FLTK library unless it contains class Fl_Native_Input with which FLTK windows
         may contain subviews inside their contentView. When such subview has focus, the condition
         below becomes true.
         */
        if (window().firstResponder() !is this) return false;
        NSUInteger mods = theEvent.modifierFlags();
        NSString pureChars = theEvent.charactersIgnoringModifiers();
        // detect Function+e to open character palette
        if ((mods & NSEventModifierFlagFunction) && pureChars.isEqualToString(nsString("e")))
        {
            NSApp.orderFrontCharacterPalette(this);
            return true;
        }
        bool handled;
        guarded({
            cocoaKeyboardHandler(theEvent);
            FlWindow w = (cast(FLWindow) theEvent.window()).w;
            NSString s = theEvent.characters();
            if ((mods & NSEventModifierFlagShift) && (mods & NSEventModifierFlagCommand))
                s = s.uppercaseString(); // US keyboards return lowercase letter in s if cmd-shift-key is hit
            setEventText(s);
            markComposeState(0);
            handled = dispatch(Event.keyDown, w) != 0;
            if (!handled)
            {
                // detect Ctrl+Command+Space to open character palette, if not used before as shortcut
                if ((mods & NSEventModifierFlagControl) && (mods & NSEventModifierFlagCommand)
                    && !(mods & (NSEventModifierFlagShift | NSEventModifierFlagOption))
                    && pureChars.isEqualToString(nsString(" ")))
                {
                    NSApp.orderFrontCharacterPalette(this);
                    handled = true;
                }
                else if (theEvent.keyCode() != 24 || !s.isEqualToString(nsString("=")))
                {
                    // It seems difficult to predict what [theEvent characters] returns for keyboard layouts
                    // where character '+' is in uppercase and the keystroke is Cmd-Shift-+.
                    // Some layouts return '+': French, Vietnamese, Russian, Greek, Arabic, Serbian;
                    // other layouts return '=': US, Korean, Thai. For them, this Kludge is necessary.
                    handled = true;
                }
            }
        });
        return handled ? true : super.performKeyEquivalent(theEvent);
    }

    BOOL acceptsFirstMouse(NSEvent theEvent) @selector("acceptsFirstMouse:")
    {
        FlWindow w = (cast(FLWindow) theEvent.window()).w;
        FlWindow first = firstWindowWidget();
        return first is w || first is null || !first.modal();
    }

    void resetCursorRects() @selector("resetCursorRects")
    {
        FLWindow cw = cast(FLWindow) window();
        auto i = cw !is null ? recordFor(cw.w) : null;
        if (i is null) return; // fix for STR #3128
        // We have to have at least one cursor rect for invalidateCursorRectsForView
        // to work, hence the "else" clause.
        addCursorRect(frame(), i.cursor !is null ? i.cursor : NSCursor.arrowCursor());
    }

    void mouseUp(NSEvent e) @selector("mouseUp:") { cocoaMouseHandler(e); }
    void rightMouseUp(NSEvent e) @selector("rightMouseUp:") { cocoaMouseHandler(e); }
    void otherMouseUp(NSEvent e) @selector("otherMouseUp:") { cocoaMouseHandler(e); }
    void mouseDown(NSEvent e) @selector("mouseDown:") { cocoaMouseHandler(e); }
    void rightMouseDown(NSEvent e) @selector("rightMouseDown:") { cocoaMouseHandler(e); }
    void otherMouseDown(NSEvent e) @selector("otherMouseDown:") { cocoaMouseHandler(e); }
    void mouseMoved(NSEvent e) @selector("mouseMoved:") { if (belowmouse() !is null) cocoaMouseHandler(e); }
    void mouseEntered(NSEvent e) @selector("mouseEntered:") { cocoaMouseHandler(e); }
    void mouseExited(NSEvent e) @selector("mouseExited:") { cocoaMouseHandler(e); }
    void mouseDragged(NSEvent e) @selector("mouseDragged:") { cocoaMouseHandler(e); }
    void rightMouseDragged(NSEvent e) @selector("rightMouseDragged:") { cocoaMouseHandler(e); }
    void otherMouseDragged(NSEvent e) @selector("otherMouseDragged:") { cocoaMouseHandler(e); }
    void tabletProximity(NSEvent e) @selector("tabletProximity:") { cocoaTabletHandler(e); }
    void tabletPoint(NSEvent e) @selector("tabletPoint:") { cocoaTabletHandler(e); }
    void scrollWheel(NSEvent e) @selector("scrollWheel:") { cocoaMouseWheelHandler(e); }
    void magnifyWithEvent(NSEvent e) @selector("magnifyWithEvent:") { cocoaMagnifyHandler(e); }
    void rotateWithEvent(NSEvent e) @selector("rotateWithEvent:") { cocoaRotateHandler(e); }

    // -- drag and drop: the destination (NSDraggingDestination) --------------

    NSDragOperation draggingEntered(NSDraggingInfo sender) @selector("draggingEntered:")
    {
        bool accepted;
        guarded({ accepted = dragEnterOrUpdate(this, Event.dndEnter); });
        return accepted ? NSDragOperationCopy : NSDragOperationNone;
    }

    NSDragOperation draggingUpdated(NSDraggingInfo sender) @selector("draggingUpdated:")
    {
        bool accepted;
        guarded({ accepted = dragEnterOrUpdate(this, Event.dndDrag); });
        return accepted ? NSDragOperationCopy : NSDragOperationNone;
    }

    BOOL performDragOperation(NSDraggingInfo sender) @selector("performDragOperation:")
    {
        bool done;
        guarded({ done = performDrop(this, sender.draggingPasteboard()); });
        return done;
    }

    void draggingExited(NSDraggingInfo sender) @selector("draggingExited:")
    {
        guarded({
            if (dndTargetWindow_ !is null)
            {
                dispatch(Event.dndLeave, dndTargetWindow_);
                dndTargetWindow_ = null;
            }
        });
    }

    NSDragOperation draggingSourceOperationMaskForLocal(BOOL isLocal)
        @selector("draggingSourceOperationMaskForLocal:")
    {
        return NSDragOperationGeneric;
    }

    // -- drag and drop: the source (NSDraggingSource) ----------------------

    /// What a drag started by `dnd()` allows: a copy, or nothing outside
    /// this program for a `dnd(true)` drag.
    NSDragOperation draggingSession(NSObject session, NSDraggingContext context)
        @selector("draggingSession:sourceOperationMaskForDraggingContext:")
    {
        if (dndLocalOnly_ && context == NSDraggingContextOutsideApplication) return NSDragOperationNone;
        return NSDragOperationCopy;
    }

    /// The end of a drag started by `dnd()`: the widget that started it
    /// gets the release of the mouse button, which AppKit kept.
    void draggingSession(NSObject session, NSPoint screenPoint, NSDragOperation operation)
        @selector("draggingSession:endedAtPoint:operation:")
    {
        guarded({
            Widget w = pushed();
            if (w !is null)
            {
                auto oldEvent = eNumber_;
                eNumber_ = Event.release;
                w.handle(Event.release);
                eNumber_ = oldEvent;
                pushed(null);
            }
        });
    }

    override void updateTrackingAreas() @selector("updateTrackingAreas")
    {
        if (window().parentWindow() is null)
        {
            while (true)
            {
                NSArray a = trackingAreas(); // 10.5
                if (a.count() == 0) break;
                removeTrackingArea(cast(NSTrackingArea) a.objectAtIndex(0)); // 10.5
            }
            NSTrackingArea tracking = NSTrackingArea.alloc().initWithRect(frame(),
                NSTrackingActiveAlways | NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved, this, null);
            if (tracking !is null)
            {
                addTrackingArea(tracking); // 10.5
                tracking.release();
            }
        }
        super.updateTrackingAreas();
    }

    void keyDown(NSEvent theEvent) @selector("keyDown:")
    {
        if (!theEvent.window().isKindOfClass(objc_getClass("FLWindow"))) return; // occurs with #1431
        guarded({
            FlWindow window = (cast(FLWindow) theEvent.window()).w;
            firstWindow(window);
            cocoaKeyboardHandler(theEvent);
            inKeyEvent = true;
            needHandle = false;
            if (cast(GlWindow) focus() !is null)
            { // ignore text input methods for GL windows
                needHandle = true;
                setEventText(theEvent.characters());
            }
            else
                inputContext().handleEvent(theEvent);
            if (needHandle) dispatch(Event.keyDown, window);
            inKeyEvent = false;
        });
    }

    override void keyUp(NSEvent theEvent) @selector("keyUp:")
    {
        if (!theEvent.window().isKindOfClass(objc_getClass("FLWindow"))) // issue #1170
            return super.keyUp(theEvent);
        guarded({
            FlWindow window = (cast(FLWindow) theEvent.window()).w;
            firstWindow(window);
            cocoaKeyboardHandler(theEvent);
            NSString s = theEvent.characters();
            if (s.length() >= 1) setEventText(s.substringToIndex(1));
            dispatch(Event.keyUp, window);
        });
    }

    void flagsChanged(NSEvent theEvent) @selector("flagsChanged:")
    {
        guarded({
            static NSUInteger prevMods = 0;
            NSUInteger mods = theEvent.modifierFlags();
            FlWindow window = (cast(FLWindow) theEvent.window()).w;
            NSUInteger tMods = prevMods ^ mods;
            Event sendEvent = Event.noEvent;
            if (tMods)
            {
                ushort keycode = theEvent.keyCode();
                eKeysym_ = eOriginalKeysym_ = macKeyLookUp[keycode & 0x7f];
                if (eKeysym_)
                    sendEvent = prevMods < mods ? Event.keyDown : Event.keyUp;
                eText_ = "";
                prevMods = mods;
            }
            modsToEventState(mods);
            if (sendEvent != Event.noEvent) dispatch(sendEvent, window);
        });
    }

    // -- NSTextInputClient ----------------------------------------

    void doCommandBySelector(SEL aSelector) @selector("doCommandBySelector:")
    {
        guarded({
            NSString s = NSApp.currentEvent().characters();
            if (s.length()) s = s.substringFromIndex(s.length() - 1);
            setEventText(s); // use the last character of the event; necessary for deadkey + Tab
            FlWindow target = (cast(FLWindow) window()).w;
            dispatch(Event.keyDown, target);
        });
    }

    void insertText(NSObject aString, NSRange replacement) @selector("insertText:replacementRange:")
    {
        guarded({
            NSString received = aString.isKindOfClass(objc_getClass("NSAttributedString"))
                ? (cast(NSAttributedString) aString).string() : cast(NSString) aString;
            FlWindow target = (cast(FLWindow) window()).w;
            if (macOSVersion() >= 101400 && replacement.length > 0 && replacement.location != NSNotFound)
            {
                // occurs after a key was pressed and maintained and an auxiliary window appeared
                // prevents marking dead key from deactivation
                inputContext().discardMarkedText();
            }
            if (replacement.location != NSNotFound)
                while (replacement.length--)
                { // delete replacementRange.length characters before insertion point
                    auto savedKeysym = eKeysym_;
                    eKeysym_ = backSpace;
                    dispatch(Event.keyDown, target);
                    eKeysym_ = savedKeysym;
                }
            if (inKeyEvent && nextMarkedLength_ && eText_.length)
            {
                // if setMarkedText + insertText is sent during handleEvent, text cannot be concatenated
                // in single FL_KEYBOARD event
                dispatch(Event.keyDown, target);
                eText_ = "";
            }
            if (inKeyEvent && eText_.length) appendEventText(received);
            else setEventText(received);
            nextMarkedLength_ = 0;
            // We can get called outside of key events (e.g., from the character palette, from CJK text input).
            bool palette = !(inKeyEvent || composeState());
            if (palette) eKeysym_ = 0;
            // YES if key has text attached
            bool hasTextKey = eKeysym_ <= '~' || eKeysym_ == isoKey
                || (eKeysym_ >= kp && eKeysym_ <= kpLast && eKeysym_ != kpEnter);
            // insertText sent during handleEvent of a key without text cannot be processed in a single
            // FL_KEYBOARD event. Occurs with deadkey followed by non-text key. Occurs also with emoji palette.
            if (!inKeyEvent || !hasTextKey)
            {
                dispatch(Event.keyDown, target);
                eText_ = "";
            }
            else
                needHandle = true;
            selectedRange_ = NSMakeRange(100, 0); // 100 is an arbitrary value
            // for some reason, with the palette, the window does not redraw until the next mouse move or
            // button push
            if (palette) flushDamage();
        });
    }

    void setMarkedText(NSObject aString, NSRange newSelection, NSRange replacement)
        @selector("setMarkedText:selectedRange:replacementRange:")
    {
        guarded({
            NSString received = aString.isKindOfClass(objc_getClass("NSAttributedString"))
                ? (cast(NSAttributedString) aString).string() : cast(NSString) aString;
            FlWindow target = (cast(FLWindow) window()).w;
            if (replacement.location != NSNotFound)
                while (replacement.length--)
                { // delete replacementRange.length characters before insertion point
                    eKeysym_ = backSpace;
                    markComposeState(0);
                    nextMarkedLength_ = 0;
                    dispatch(Event.keyDown, target);
                    eKeysym_ = 'a'; // pretend a letter key was hit
                }
            if (inKeyEvent && nextMarkedLength_ && eText_.length)
            {
                // if setMarkedText + setMarkedText is sent during handleEvent, text cannot be concatenated
                // in single FL_KEYBOARD event
                dispatch(Event.keyDown, target);
                eText_ = "";
            }
            if (inKeyEvent && eText_.length) appendEventText(received);
            else setEventText(received);
            nextMarkedLength_ = cast(int) fromStringz(received.UTF8String()).length;
            if (!inKeyEvent) dispatch(Event.keyDown, target);
            else needHandle = true;
            selectedRange_ = NSMakeRange(100, newSelection.length);
        });
    }

    void unmarkText() @selector("unmarkText")
    {
        resetMarkedText();
    }

    NSRange selectedRange() @selector("selectedRange")
    {
        auto w = focus();
        if (w !is null && w.useAccentsMenu()) return selectedRange_;
        return NSMakeRange(NSNotFound, 0);
    }

    NSRange markedRange() @selector("markedRange")
    {
        return NSMakeRange(composeState() > 0 ? 0 : NSNotFound, composeState());
    }

    BOOL hasMarkedText() @selector("hasMarkedText")
    {
        return composeState() > 0;
    }

    NSAttributedString attributedSubstringForProposedRange(NSRange aRange, NSRangePointer actualRange)
        @selector("attributedSubstringForProposedRange:actualRange:")
    {
        return null;
    }

    NSArray validAttributesForMarkedText() @selector("validAttributesForMarkedText")
    {
        return null;
    }

    NSRect firstRectForCharacterRange(NSRange aRange, NSRangePointer actualRange)
        @selector("firstRectForCharacterRange:actualRange:")
    {
        NSRect glyphRect;
        guarded({
            auto foc = focus();
            FlWindow wfocus = (cast(FLWindow) window()).w;
            if (foc is null) foc = wfocus;
            glyphRect.size.width = 0;
            int x, y, height;
            if (insertionPointLocation(x, y, height))
            {
                glyphRect.origin.x = x;
                glyphRect.origin.y = y;
            }
            else
            {
                if (foc.asWindow() !is null)
                {
                    glyphRect.origin.x = 0;
                    glyphRect.origin.y = foc.h();
                }
                else
                {
                    glyphRect.origin.x = foc.x();
                    glyphRect.origin.y = foc.y() + foc.h();
                }
                height = 12;
            }
            glyphRect.size.height = height;
            FlWindow win = foc.asWindow();
            if (win is null) win = foc.window();
            while (win !is null && win !is wfocus)
            {
                glyphRect.origin.x += win.x();
                glyphRect.origin.y += win.y();
                win = win.window();
            }
            // Convert the rect to screen coordinates
            float s = scale0();
            glyphRect.origin.x *= s;
            glyphRect.origin.y *= s;
            glyphRect.origin.y = wfocus.h() * s - glyphRect.origin.y;
            glyphRect.origin = window().convertRectToScreen(NSMakeRect(glyphRect.origin.x,
                glyphRect.origin.y, 0, 0)).origin;
            glyphRect.size.height *= s;
            if (actualRange) *actualRange = aRange;
        });
        return glyphRect;
    }

    NSUInteger characterIndexForPoint(NSPoint aPoint) @selector("characterIndexForPoint:")
    {
        return 0;
    }

    NSInteger windowLevel() @selector("windowLevel")
    {
        return window().level();
    }
}

/// `+[FLView prepareEtext:]`: fills Fl::e_text with UTF-8 encoded aString.
private void setEventText(NSString aString)
{
    eText_ = dString(aString);
}

/// `+[FLView concatEtext:]`: extends Fl::e_text with aString.
private void appendEventText(NSString aString)
{
    eText_ ~= dString(aString);
}

// ---------------------------------------------------------------------
// FLWindowDelegate
// ---------------------------------------------------------------------

private __gshared FLWindowDelegate windowDelegate_;

/// `+[FLWindowDelegate singleInstance]`: the delegate of every window.
private FLWindowDelegate windowDelegateInstance()
{
    if (windowDelegate_ is null)
        windowDelegate_ = FLWindowDelegate.alloc().init();
    return windowDelegate_;
}

/// Ported from `@interface FLWindowDelegate : NSObject <NSWindowDelegate>`,
/// the delegate of every FLTK window, and the observer of the
/// window-close and view-resize notifications.
extern (Objective-C) class FLWindowDelegate : NSObject
{
    override static FLWindowDelegate alloc() @selector("alloc");
    override FLWindowDelegate init() @selector("init");

    void windowDidMove(NSNotification notif) @selector("windowDidMove:")
    {
        guarded({
            FLWindow nsw = cast(FLWindow) notif.object();
            FlWindow window = nsw.w;
            if (window is null) return;
            if (window.parent() is null) startingMovedWindow_ = window;
            auto view = cast(FLView) nsw.contentView();
            if (view.didViewResolutionChange())
            { // necessary with macOS 10.14.2 and later
                if (cast(GlWindow) window !is null && useHighResGL()) view.setNeedsDisplay(true);
            }
            if (window is startingMovedWindow_)
            {
                // we update 'main_screen_height' here because it's wrong just after screen config changes
                mainScreenHeight_ = cast(int) CGDisplayBounds(CGMainDisplayID()).size.height;
                int X, Y;
                cocoaToFltk(window, X, Y);
                if (window.x() != X || window.y() != Y)
                {
                    // the window is where the system put it: record that only
                    resizeBugFix_ = window;
                    window.resize(X, Y, window.w(), window.h());
                }
                updateEventXY(nsw);
                if (window.parent() !is null) recursivelySendToSubwindows(nsw, &checkSubwindowFrame, true);
                startingMovedWindow_ = null;
            }
            if (window.parent() is null)
            {
                int nscreen = fl.core.screenNum(window.x(), window.y(), window.w(), window.h());
                window.rawScreenNum(nscreen);
            }
        });
    }

    /// Ported from `view_did_resize:`, called whenever the view of a
    /// window changes size: the user resized a desktop window, the
    /// program called `Window.resize()` (`through_resize`), or the scale
    /// changed. fldtk's `Window.resize()` has already resized the
    /// widgets in the last two cases, before calling `resizeWindow()`.
    void viewDidResize(NSNotification notif) @selector("viewDidResize:")
    {
        if (!notif.object().isKindOfClass(objc_getClass("FLView"))) return;
        guarded({
            FLView view = cast(FLView) notif.object();
            FLWindow nsw = cast(FLWindow) view.window();
            if (nsw is null || nsw.w is null) return;
            FlWindow window = nsw.w;
            auto d = recordFor(window);
            if (d is null) return;

            int X, Y, W, H;
            d.viewResized = true;
            if (!FlWindow.isARescale() && !d.throughResize)
            {
                cocoaToFltk(window, X, Y);
                NSRect r = view.frame();
                float s = scale0();
                W = cast(int) lround(r.size.width / s);
                H = cast(int) lround(r.size.height / s);
                resizeBugFix_ = window;
                window.resize(X, Y, W, H);
            }
            d.viewResized = false;
            updateEventXY(nsw);
            if (auto glw = cast(GlWindow) window)
            {
                // FLTK calls Fl_Gl_Window::resize() here when the program
                // resized the window (through_resize), which updates the GL
                // context now that the view has its new size; fldtk's
                // Window.resize() already ran, so only the update is left
                if (d.throughResize)
                {
                    import glWindowDriver = fl.gl_window_driver;
                    glWindowDriver.resize(glw, glw.w(), glw.h());
                }
            }
            else
            {
                view.resetAuxBitmap();
                window.redraw();
            }
            if (window.parent() is null && window.border() && window.isResizable())
            {
                if (nsw.isZoomed() && !window.fullscreenActive()) window.setMaximizedFlag();
                else window.clearMaximizedFlag();
            }
        });
    }

    void windowDidResignKey(NSNotification notif) @selector("windowDidResignKey:")
    {
        guarded({
            FLWindow nsw = cast(FLWindow) notif.object();
            FlWindow window = nsw.w;
            if (window is null) return;
            /* Fullscreen windows obscure all other windows so we need to return
             to a "normal" level when the user switches to another window or another app */
            if (window.fullscreenActive())
            {
                nsw.setLevel(NSNormalWindowLevel);
                fixupWindowLevels();
            }
            // Situations such as opening a character palette produce windowDidResignKey but
            // [NSApp keyWindow] remains set to the resigning window. In that case, don't send FL_UNFOCUS
            // Fl::handle(FL_UNFOCUS, window) is `fl_xfocus = 0; fl_fix_focus();`
            if (NSApp.keyWindow() !is nsw) fixFocus(null);
        });
    }

    void windowDidBecomeKey(NSNotification notif) @selector("windowDidBecomeKey:")
    {
        guarded({
            FLWindow nsw = cast(FLWindow) notif.object();
            FlWindow w = nsw.w;
            if (w is null) return;
            /* Restore previous fullscreen level */
            if (w.fullscreenActive() && !(nsw.styleMask() & NSWindowStyleMaskFullScreen))
            {
                nsw.setLevel(NSStatusWindowLevel);
                fixupWindowLevels();
            }
            // Fl::handle(FL_FOCUS, w) is `fl_xfocus = w; fl_fix_focus();`
            fixFocus(w);
        });
    }

    void windowDidBecomeMain(NSNotification notif) @selector("windowDidBecomeMain:")
    {
        guarded({
            FLWindow nsw = cast(FLWindow) notif.object();
            FlWindow window = nsw.w;
            if (window is null) return;
            firstWindow(window);
            if (window.parent() is null) nsw.orderFront(null);
            selectWindow(window);
        });
    }

    void windowDidDeminiaturize(NSNotification notif) @selector("windowDidDeminiaturize:")
    {
        guarded({
            FLWindow nsw = cast(FLWindow) notif.object();
            FlWindow window = nsw.w;
            if (window is null) return;
            dispatch(Event.show, window);
            // necessary when resolutions before miniaturization and after deminiaturization differ
            // or if GUI was resized while window was minimized
            recursivelySendToSubwindows(nsw, &setSubwindowFrame, true);
            updateEventXY(nsw);
            flushDamage(); // Process redraws set by FL_SHOW.
        });
    }

    void windowDidMiniaturize(NSNotification notif) @selector("windowDidMiniaturize:")
    {
        guarded({
            FLWindow nsw = cast(FLWindow) notif.object();
            if (nsw.w !is null) dispatch(Event.hide, nsw.w);
        });
    }

    void windowWillEnterFullScreen(NSNotification notif) @selector("windowWillEnterFullScreen:")
    {
        FLWindow nsw = cast(FLWindow) notif.object();
        if (nsw.w !is null) nsw.w.setFullscreenFlag();
    }

    void windowWillExitFullScreen(NSNotification notif) @selector("windowWillExitFullScreen:")
    {
        FLWindow nsw = cast(FLWindow) notif.object();
        if (nsw.w !is null) nsw.w.clearFullscreenFlag();
    }

    BOOL windowShouldClose(NSObject fl) @selector("windowShouldClose:")
    {
        guarded({
            FlWindow win = (cast(FLWindow) fl).w;
            if (win !is null) dispatch(Event.close, win); // this might or might not close the window
        });
        // the system doesn't need to send [fl close] because FLTK does it when needed
        return false;
    }

    void anyWindowWillClose(NSNotification notif) @selector("anyWindowWillClose:")
    {
        guarded({
            auto nsw = cast(NSWindow) notif.object();
            if (nsw.isKeyWindow())
            {
                // If the closing window is the key window,
                // find a bordered top-level window to become the new key window
                FlWindow w = firstWindowWidget();
                while (w !is null && (w.parent() !is null || !w.border() || !w.visible()))
                    w = nextWindowWidget(w);
                if (w !is null) xidOf(w).makeKeyWindow();
            }
        });
    }

    void doNothing(NSObject unused) @selector("doNothing:")
    {
    }

    BOOL windowShouldPopUpDocumentPathMenu(NSWindow window, NSMenu menu)
        @selector("window:shouldPopUpDocumentPathMenu:")
    {
        return false;
    }
}

// ---------------------------------------------------------------------
// Coordinates
// ---------------------------------------------------------------------

/// Ported from `CocoatoFLTK()`: coordinates of the win top left in FLTK
/// units.
private void cocoaToFltk(FlWindow win, out int x, out int y)
{
    FLWindow nsw = xidOf(win);
    NSPoint ori = nsw.convertRectToScreen(NSMakeRect(0, nsw.contentView().frame().size.height, 0, 0)).origin;
    float s = scale0();
    x = cast(int) lround(ori.x / s);
    y = cast(int) lround((mainScreenHeight_ - ori.y) / s);
    while (win.parent() !is null)
    {
        win = win.window();
        x -= win.x();
        y -= win.y();
    }
}

/// Ported from `FLTKtoCocoa()`: Cocoa coordinates of the point in
/// window win at (x,y) FLTK units.
private NSPoint fltkToCocoa(FlWindow win, int x, int y, int H)
{
    float s = scale0();
    while (win.parent() !is null)
    {
        win = win.window();
        x += win.x();
        y += win.y();
    }
    return NSMakePoint(round(x * s), mainScreenHeight_ - round((y + H) * s));
}

/// Ported from `update_e_xy_and_e_xy_root()`.
private void updateEventXY(NSWindow nsw)
{
    NSPoint pt = nsw.mouseLocationOutsideOfEventStream();
    float s = scale0();
    eX_ = cast(int)(pt.x / s);
    eY_ = cast(int)((nsw.contentView().frame().size.height - pt.y) / s);
    pt = NSEvent.mouseLocation();
    eXRoot_ = cast(int)(pt.x / s);
    eYRoot_ = cast(int)((mainScreenHeight_ - pt.y) / s);
}

// ---------------------------------------------------------------------
// Mouse and keyboard events
// ---------------------------------------------------------------------

/// Ported from `mods_to_e_state()`: converts the current mouse chord
/// into the FLTK modifier state.
private EventState modsToEventState(NSUInteger mods)
{
    EventState state = 0;
    if (mods & NSEventModifierFlagCommand) state |= stateMeta;
    if (mods & NSEventModifierFlagOption) state |= stateAlt;
    if (mods & NSEventModifierFlagControl) state |= stateCtrl;
    if (mods & NSEventModifierFlagShift) state |= stateShift;
    if (mods & NSEventModifierFlagCapsLock) state |= stateCapsLock;
    EventState ret = (eState_ & 0xff000000) | state;
    eState_ = ret;
    return ret;
}

/// Ported from `cocoaMouseWheelHandler()`.
private void cocoaMouseWheelHandler(NSEvent theEvent)
{
    guarded({
        FlWindow window = (cast(FLWindow) theEvent.window()).w;
        if (window is null) return;
        firstWindow(window);
        // Under OSX, mousewheel deltas are floats, separate into low res and high res scrolling
        float s = scale0();
        bool precise = theEvent.hasPreciseScrollingDeltas(); // macOS 10.7 and later
        float edx = -(precise ? theEvent.scrollingDeltaX() / 10.0 : theEvent.deltaX()) / s;
        float edy = -(precise ? theEvent.scrollingDeltaY() / 10.0 : theEvent.deltaY()) / s;
        bool swapped = (eState_ & stateShift) != 0;
        if (swapped)
        {
            float t = edx;
            edx = edy;
            edy = t;
        }
        // allow both horizontal and vertical movements to be processed by the widget
        if (edx != 0.0f)
        {
            setWheelDelta(edx, 0, swapped);
            dispatch(Event.mouseWheel, window);
        }
        if (edy != 0.0f)
        {
            setWheelDelta(0, edy, swapped);
            dispatch(Event.mouseWheel, window);
        }
    });
}

/// Ported from `cocoaMagnifyHandler()`.
private void cocoaMagnifyHandler(NSEvent theEvent)
{
    guarded({
        FlWindow window = (cast(FLWindow) theEvent.window()).w;
        if (window is null || !window.shown()) return;
        firstWindow(window);
        eDy_ = cast(int)(theEvent.magnification() * 1000); // 10.5.2
        // fldtk's gesture fields, which FLTK doesn't have: the zoom factor,
        // the fingers and the phase, as the other backends set them
        eZoom_ = 1 + theEvent.magnification();
        eFingers_ = 2; // a trackpad pinch
        ePhase_ = gesturePhase(theEvent);
        // FLTK sends only the changes; fldtk also sends the beginning and
        // the end of the gesture, which carry no change
        if (eDy_ || ePhase_ != GesturePhase.update)
        {
            modsToEventState(theEvent.modifierFlags());
            updateEventXY(theEvent.window());
            dispatch(Event.zoomGesture, window);
        }
        eZoom_ = 1;
    });
}

/// The `GesturePhase` of a gesture event (`NSEvent.phase`).
private GesturePhase gesturePhase(NSEvent theEvent)
{
    switch (theEvent.phase())
    {
        case 1: return GesturePhase.begin;   // NSEventPhaseBegan
        case 8: return GesturePhase.end;     // NSEventPhaseEnded
        case 16: return GesturePhase.cancel; // NSEventPhaseCancelled
        default: return GesturePhase.update; // changed, stationary
    }
}

/**
 * Sends `Event.rotateGesture` for two fingers turning on the trackpad,
 * with `eventRotation()` in degrees, clockwise positive (AppKit's are
 * counterclockwise). FLTK doesn't handle `rotateWithEvent:`; fldtk's
 * other backends send this event for the same gesture.
 */
private void cocoaRotateHandler(NSEvent theEvent)
{
    guarded({
        auto nsw = cast(FLWindow) theEvent.window();
        FlWindow window = nsw !is null ? nsw.w : null;
        if (window is null || !window.shown()) return;
        firstWindow(window);
        eRotation_ = -theEvent.rotation();
        eFingers_ = 2;
        ePhase_ = gesturePhase(theEvent);
        if (eRotation_ != 0 || ePhase_ != GesturePhase.update)
        {
            modsToEventState(theEvent.modifierFlags());
            updateEventXY(theEvent.window());
            dispatch(Event.rotateGesture, window);
        }
        eRotation_ = 0;
    });
}

/// `Fl::Private::e_x_down`/`e_y_down`.
private int pushX_, pushY_;

/// Ported from `cocoaTabletHandler()`: gives a tablet event to the pen
/// driver (`fl.macos_pen_driver`). Returns whether a widget took it.
private bool cocoaTabletHandler(NSEvent theEvent)
{
    import fl.macos_pen_driver : handleTabletEvent;

    bool ret;
    guarded({
        auto nsw = cast(FLWindow) theEvent.window();
        FlWindow theWindow = nsw !is null && nsw.isKindOfClass(objc_getClass("FLWindow")) ? nsw.w : null;
        ret = handleTabletEvent(theEvent, theWindow);
    });
    return ret;
}

/// Ported from `cocoaMouseHandler()`.
private void cocoaMouseHandler(NSEvent theEvent)
{
    static immutable int[6] keysym = [0, button + 1, button + 3, button + 2, button + 4, button + 5];
    // Handle tablet proximity and point subevents
    NSEventType ttype = theEvent.type();
    if (ttype != NSEventTypeMouseEntered // does not have a subtype
        && ttype != NSEventTypeMouseExited) // does not have a subtype
    {
        short subtype = theEvent.subtype();
        if (subtype == NSEventSubtypeTabletPoint || subtype == NSEventSubtypeTabletProximity)
        {
            if (cocoaTabletHandler(theEvent)) return;
            // else fall through into mouse event handling
        }
    }
    guarded({
        auto nsw = cast(FLWindow) theEvent.window();
        FlWindow window = nsw !is null ? nsw.w : null;
        if (window is null || !window.shown()) return;

        NSPoint pos = theEvent.locationInWindow();
        float s = scale0();
        pos.x /= s;
        pos.y /= s;
        pos.y = window.h() - pos.y;
        NSInteger btn = theEvent.buttonNumber() + 1;
        if (btn < 0 || btn > 5) btn = 0;
        NSUInteger mods = theEvent.modifierFlags();
        Event sendEvent = Event.noEvent;

        NSEventType etype = theEvent.type();
        if (etype == NSEventTypeLeftMouseDown || etype == NSEventTypeRightMouseDown
            || etype == NSEventTypeOtherMouseDown)
        {
            if (btn == 1) eState_ |= stateButton1;
            else if (btn == 3) eState_ |= stateButton2;
            else if (btn == 2) eState_ |= stateButton3;
            else if (btn == 4) eState_ |= stateButton4;
            else if (btn == 5) eState_ |= stateButton5;
        }
        else if (etype == NSEventTypeLeftMouseUp || etype == NSEventTypeRightMouseUp
            || etype == NSEventTypeOtherMouseUp)
        {
            if (btn == 1) eState_ &= ~stateButton1;
            else if (btn == 3) eState_ &= ~stateButton2;
            else if (btn == 2) eState_ &= ~stateButton3;
            else if (btn == 4) eState_ &= ~stateButton4;
            else if (btn == 5) eState_ &= ~stateButton5;
        }

        switch (etype)
        {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            sendEvent = Event.push;
            eIsClick_ = true;
            pushX_ = cast(int) pos.x;
            pushY_ = cast(int) pos.y;
            if (theEvent.clickCount() > 1)
                eClicks_++;
            else
                eClicks_ = 0;
            goto case;
        case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseUp:
        case NSEventTypeOtherMouseUp:
            if (sendEvent == Event.noEvent) sendEvent = Event.release;
            eKeysym_ = keysym[btn];
            goto case;
        case NSEventTypeMouseMoved:
            if (sendEvent == Event.noEvent) sendEvent = Event.move;
            goto case;
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDragged:
        case NSEventTypeOtherMouseDragged:
            if (sendEvent == Event.noEvent)
            {
                sendEvent = Event.move; // Fl::handle will convert into FL_DRAG
                import std.math : fabs;
                if (fabs(pos.x - pushX_) > 5 || fabs(pos.y - pushY_) > 5)
                    eIsClick_ = false;
            }
            modsToEventState(mods);
            updateEventXY(theEvent.window());
            dispatch(sendEvent, window);
            break;
        case NSEventTypeMouseEntered:
            if (theEvent.window() !is null) updateEventXY(theEvent.window());
            dispatch(Event.enter, window);
            break;
        case NSEventTypeMouseExited:
            dispatch(Event.leave, window);
            break;
        default:
            break;
        }
    });
}

/// Ported from `cocoaKeyboardHandler()`: sets the keysym of a key event;
/// the text, if any, is filled in later.
private void cocoaKeyboardHandler(NSEvent theEvent)
{
    // get the modifiers
    NSUInteger mods = theEvent.modifierFlags();
    // get the key code
    uint keyCode = theEvent.keyCode();
    uint maskedCode = keyCode & 0x7f;
    modsToEventState(mods); // process modifier keys
    Keysym sym = macKeyLookUp[maskedCode];
    if (sym < 0xff00)
    { // a "simple" key
        // find the result of this key without modifier
        NSString sim = theEvent.charactersIgnoringModifiers();
        UniChar one = 0;
        if (sim !is null && sim.length())
            CFStringGetCharacters(cast(CFStringRef) cast(void*) sim, CFRangeMake(0, 1), &one);
        // charactersIgnoringModifiers doesn't ignore shift, remove it when it's on
        if (one >= 'A' && one <= 'Z') one += 32;
        if (one > 0 && one <= 0x7f && (sym < '0' || sym > '9')) sym = one;
    }
    eKeysym_ = eOriginalKeysym_ = sym;
    // If there is text associated with this key, it will be filled in later.
    eText_ = "";
}

/// The Mac virtual key codes (`Carbon/HIToolbox/Events.h`'s `kVK_*`) and
/// their FLTK keysyms -- `vktab[]` of `Fl_get_key_mac.cxx`.
private immutable ushort[2][] keyTable = [
    [0x31, ' '], [0x27, '\''], [0x2B, ','], [0x1B, '-'], [0x2F, '.'], [0x2C, '/'],
    [0x1D, '0'], [0x12, '1'], [0x13, '2'], [0x14, '3'], [0x15, '4'], [0x17, '5'],
    [0x16, '6'], [0x1A, '7'], [0x1C, '8'], [0x19, '9'], [0x29, ';'], [0x18, '='],
    [0x00, 'A'], [0x0B, 'B'], [0x08, 'C'], [0x02, 'D'], [0x0E, 'E'], [0x03, 'F'],
    [0x05, 'G'], [0x04, 'H'], [0x22, 'I'], [0x26, 'J'], [0x28, 'K'], [0x25, 'L'],
    [0x2E, 'M'], [0x2D, 'N'], [0x1F, 'O'], [0x23, 'P'], [0x0C, 'Q'], [0x0F, 'R'],
    [0x01, 'S'], [0x11, 'T'], [0x20, 'U'], [0x09, 'V'], [0x0D, 'W'], [0x07, 'X'],
    [0x10, 'Y'], [0x06, 'Z'],
    [0x21, '['], [0x2A, '\\'], [0x1E, ']'], [0x32, '`'],
    [0x49, volumeDown], [0x4A, volumeMute], [0x48, volumeUp],
    [0x33, backSpace], [0x30, tab], [0x0A, isoKey], [0x24, enter], [0x35, escape],
    [0x68, kana], [0x66, eisu], [0x5D, yen], [0x5E, jisUnderscore],
    [0x73, home], [0x7B, left], [0x7E, up], [0x7C, right], [0x7D, down], [0x74, pageUp],
    [0x79, pageDown], [0x77, end],
    [0x6e, menu], [0x72, help], [0x47, numLock],
    [0x4C, kpEnter], [0x43, kp + '*'], [0x45, kp + '+'],
    [0x5F, kp + ','],
    [0x4E, kp + '-'], [0x41, kp + '.'], [0x4B, kp + '/'],
    [0x52, kp + '0'], [0x53, kp + '1'], [0x54, kp + '2'], [0x55, kp + '3'],
    [0x56, kp + '4'], [0x57, kp + '5'], [0x58, kp + '6'], [0x59, kp + '7'],
    [0x5B, kp + '8'], [0x5C, kp + '9'], [0x51, kp + '='],
    [0x7A, f + 1], [0x78, f + 2], [0x63, f + 3], [0x76, f + 4],
    [0x60, f + 5], [0x61, f + 6], [0x62, f + 7], [0x64, f + 8],
    [0x65, f + 9], [0x6D, f + 10], [0x67, f + 11], [0x6F, f + 12],
    [0x69, f + 13], [0x6B, f + 14], [0x71, f + 15], [0x6A, f + 16],
    [0x40, f + 17], [0x4F, f + 18], [0x50, f + 19], [0x5A, f + 20],
    [0x38, shiftL], [0x3C, shiftR], [0x3B, controlL], [0x3E, controlR],
    [0x39, capsLock], [0x37, metaL], [0x36, metaR],
    [0x3A, altL], [0x3D, altR], [0x75, deleteKey],
];

/// Ported from `Fl_Darwin_System_Driver::compute_macKeyLookUp()`: the
/// FLTK keysym of each Mac key code.
private immutable ushort[128] macKeyLookUp = () {
    ushort[128] table;
    foreach (e; keyTable) table[e[0]] = e[1];
    return table;
}();

/// Ported from `fltk2mac()`: the Mac key code of an FLTK keysym, or -1.
/// FLTK binary-searches `vktab[]`, which isn't sorted by keysym, so
/// some keys were never found; this searches it all. Letters are looked
/// up in either case.
private int macKeyCode(int fltk)
{
    if (fltk >= 'a' && fltk <= 'z') fltk -= 32;
    foreach (e; keyTable)
        if (e[1] == fltk) return e[0];
    return -1;
}

/// Ported from `Fl_Cocoa_Screen_Driver::event_key()`.
package(fl) bool eventKey(Keysym k)
{
    return getKey(k);
}

/// Ported from `Fl_Cocoa_Screen_Driver::get_key()`.
package(fl) bool getKey(Keysym k)
{
    if (k > button && k <= button + 5)
    {
        static immutable EventState[5] b = [stateButton1, stateButton2, stateButton3, stateButton4, stateButton5];
        return (eState_ & b[k - button - 1]) != 0;
    }
    int vk = macKeyCode(k);
    if (vk < 0) return false;
    return CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, cast(CGKeyCode) vk); // 10.4
}

/// Ported from `darwin_key_table[]` (`Fl_Cocoa_Screen_Driver.cxx`): the
/// names macOS menus show for special keys.
string keyName(uint key)
{
    import std.conv : to;

    if (key > f && key <= fLast)
        return "F" ~ to!string(key - f);
    switch (key)
    {
    case ' ': return "Space";
    case backSpace: return "\u232B"; // erase to the left
    case tab: return "\u21E5";       // rightwards arrow to bar
    case enter: return "\u21A9";     // leftwards arrow with hook
    case pause: return "Pause";
    case scrollLock: return "Scroll_Lock";
    case escape: return "\u238B";    // broken circle with northwest arrow
    case home: return "\u2196";      // north west arrow
    case left: return "\u2190";
    case up: return "\u2191";
    case right: return "\u2192";
    case down: return "\u2193";
    case pageUp: return "\u21DE";    // upwards arrow with double stroke
    case pageDown: return "\u21DF";  // downwards arrow with double stroke
    case end: return "\u2198";       // south east arrow
    case print: return "Print";
    case insert: return "Insert";
    case menu: return "Menu";
    case numLock: return "Num_Lock";
    case kpEnter: return "\u2324";   // up arrow head between two horizontal bars
    case shiftL: return "Shift_L";
    case shiftR: return "Shift_R";
    case controlL: return "Control_L";
    case controlR: return "Control_R";
    case capsLock: return "\u21EA";  // upwards white arrow from bar
    case metaL: return "Meta_L";
    case metaR: return "Meta_R";
    case altL: return "Alt_L";
    case altR: return "Alt_R";
    case deleteKey: return "\u2326"; // erase to the right
    default: break;
    }
    if (key >= kp && key <= kpLast)
        return "KP_" ~ cast(char)(key & 127);
    return null;
}

// ---------------------------------------------------------------------
// Input methods (Fl_Cocoa_Screen_Driver)
// ---------------------------------------------------------------------

/// Ported from `Fl_Cocoa_Screen_Driver::reset_marked_text()`.
package(fl) void resetMarkedText()
{
    markComposeState(0);
    nextMarkedLength_ = 0;
    insertionValid_ = false;
}

private bool insertionPointLocation(out int px, out int py, out int pheight)
{
    if (!insertionValid_) return false;
    px = insertionX_;
    py = insertionY_;
    pheight = insertionHeight_;
    return true;
}

/// Ported from `Fl_Cocoa_Screen_Driver::set_spot()`.
package(fl) void setSpot(int font, int size, int X, int Y, int W, int H)
{
    insertionValid_ = true;
    insertionX_ = X;
    insertionY_ = Y;
    insertionHeight_ = size;
}

/// Ported from `Fl_Cocoa_Screen_Driver::reset_spot()`.
package(fl) void resetSpot()
{
    resetMarkedText();
}

/// Ported from `Fl_Cocoa_Screen_Driver::compose()`: backs
/// `fl.core.compose()` on macOS, where the text input system
/// (`FLView`'s `setMarkedText:`) tells how long the marked text is.
package(fl) bool compose(out int del)
{
    int ks = eKeysym_;
    bool hasTextKey = composeState() || ks <= '~' || ks == isoKey || ks == jisUnderscore || ks == yen
        || (ks >= kp && ks <= kpLast && ks != kpEnter);
    bool condition = (eState_ & (stateMeta | stateCtrl)) != 0
        || (ks >= shiftL && ks <= altR) // called from flagsChanged
        || !hasTextKey;
    if (condition)
    {
        del = 0;
        return false;
    } // this stuff is to be treated as a function key
    del = composeState();
    markComposeState(nextMarkedLength_);
    return true;
}

// ---------------------------------------------------------------------
// Window levels
// ---------------------------------------------------------------------

private NSInteger maxNormalWindowLevel()
{
    NSInteger maxLevel = 0;
    for (auto x = first_; x !is null; x = x.next)
    {
        FLWindow cw = x.xid;
        FlWindow win = x.widget;
        if (win is null || cw is null || !cw.isVisible()) continue;
        if (win.modal() || win.nonModal()) continue;
        NSInteger level = cw.level();
        if (level >= maxLevel) maxLevel = level;
    }
    return maxLevel;
}

/// appropriate window level for modal windows
private NSInteger modalWindowLevel()
{
    NSInteger level = maxNormalWindowLevel();
    if (level < NSStatusWindowLevel) return NSStatusWindowLevel;
    // Need some room for non-modal windows
    level += 2;
    // We cannot exceed this
    if (level > CGShieldingWindowLevel()) return CGShieldingWindowLevel();
    return level;
}

/// appropriate window level for non-modal windows
private NSInteger nonModalWindowLevel()
{
    NSInteger level = maxNormalWindowLevel();
    if (level < NSFloatingWindowLevel) return NSFloatingWindowLevel;
    level += 1;
    if (level > CGShieldingWindowLevel()) return CGShieldingWindowLevel();
    return level;
}

/// makes sure modal and non-modal windows stay on top
private void fixupWindowLevels()
{
    NSInteger modalLevel = modalWindowLevel();
    NSInteger nonModalLevel = nonModalWindowLevel();
    FLWindow prevModal, prevNonModal;
    for (auto x = first_; x !is null; x = x.next)
    {
        FLWindow cw = x.xid;
        FlWindow win = x.widget;
        if (win is null || cw is null || !cw.isVisible()) continue;
        if (win.modal())
        {
            if (cw.level() != modalLevel)
            {
                cw.setLevel(modalLevel);
                // changing level puts then in front, so make sure the
                // stacking isn't messed up
                if (prevModal !is null) cw.orderWindow(NSWindowBelow, prevModal.windowNumber());
            }
            prevModal = cw;
        }
        else if (win.nonModal())
        {
            if (cw.level() != nonModalLevel)
            {
                cw.setLevel(nonModalLevel);
                if (prevNonModal !is null) cw.orderWindow(NSWindowBelow, prevNonModal.windowNumber());
            }
            prevNonModal = cw;
        }
    }
}

// ---------------------------------------------------------------------
// Windows (Fl_Cocoa_Window_Driver)
// ---------------------------------------------------------------------

/// Ported from `get_window_frame_sizes()`: gets the border sizes and
/// returns the titlebar height.
private int windowFrameSizes(FlWindow win, int* pbx = null, int* pby = null)
{
    if (pbx) *pbx = 0;
    if (pby) *pby = 0;
    if (win !is null && !win.border()) return 0;
    FLWindow flw = xidOf(win);
    if (flw !is null)
        return cast(int)(flw.frame().size.height - flw.contentView().frame().size.height);
    static int top = 0, left, bottom;
    if (!top)
    {
        auto pool = NSAutoreleasePool.alloc().init();
        scope (exit) pool.drain();
        NSRect inside = NSMakeRect(20, 20, 100, 100);
        NSRect outside = NSWindow.frameRectForContentRect(inside, NSWindowStyleMaskTitled);
        left = cast(int)(outside.origin.x - inside.origin.x);
        bottom = cast(int)(outside.origin.y - inside.origin.y);
        top = cast(int)(outside.size.height - inside.size.height) - bottom;
    }
    if (pbx) *pbx = left;
    if (pby) *pby = bottom;
    return top;
}

/// Ported from `Fl_Cocoa_Window_Driver::decoration_sizes()`.
package(fl) void decorationSizes(FlWindow win, out int top, out int left, out int right, out int bottom)
{
    top = windowFrameSizes(win, &left, &bottom);
    right = left;
}

/// Ported from `fake_X_wm()`: positions the window fully inside the
/// screen its center is on, if possible, avoiding the Dock and the menu
/// bar.
private int fakeXWm(FlWindow w, ref int X, ref int Y, out int bt, out int bx, out int by)
{
    int W, H, xoff, yoff, dx, dy;
    int ret = 0;
    if (w.border() && w.parent() is null)
    {
        int minw, minh, maxw, maxh;
        w.getSizeRange(&minw, &minh, &maxw, &maxh);
        ret = (maxw != minw || maxh != minh) ? 2 : 1;
        bt = windowFrameSizes(w, &bx, &by);
    }
    if (w.parent() !is null) return 0;
    // The coordinates of the whole window, including non-client area
    xoff = bx;
    yoff = by + bt;
    dx = 2 * bx;
    dy = 2 * by + bt;
    float s = scale0();
    X = cast(int) round(w.x() * s) - xoff;
    Y = cast(int) round(w.y() * s) - yoff;
    W = cast(int)(w.w() * s) + dx;
    H = cast(int)(w.h() * s) + dy;

    // find the screen, that the center of this window will fall into
    int R = X + W, B = Y + H; // right and bottom
    int cx = (X + R) / 2, cy = (Y + B) / 2; // center of window;
    NSArray a = NSScreen.screens();
    int count = cast(int) a.count();
    NSScreen gd;
    bool inside(NSRect r, int px, int py)
    {
        r.origin.y = mainScreenHeight_ - (r.origin.y + r.size.height); // use FLTK's multiscreen coordinates
        return px >= r.origin.x && px <= r.origin.x + r.size.width
            && py >= r.origin.y && py <= r.origin.y + r.size.height;
    }
    // the center, then the top left, top right, bottom left, bottom right
    int[2][5] probes = [[cx, cy], [X, Y], [R, Y], [X, Y + H], [R, Y + H]];
    foreach (p; probes)
    {
        foreach (i; 0 .. count)
            if (inside((cast(NSScreen) a.objectAtIndex(i)).frame(), p[0], p[1]))
            {
                gd = cast(NSScreen) a.objectAtIndex(i);
                break;
            }
        if (gd !is null) break;
    }
    // if we still have not found a screen, we will use the main
    // screen, the one that has the application menu bar.
    if (gd is null && count) gd = cast(NSScreen) a.objectAtIndex(0);
    if (gd !is null)
    {
        NSRect r = gd.visibleFrame();
        r.origin.y = mainScreenHeight_ - (r.origin.y + r.size.height); // use FLTK's multiscreen coordinates
        if (R > r.origin.x + r.size.width) X -= cast(int)(R - (r.origin.x + r.size.width));
        if (B > r.size.height + r.origin.y) Y -= cast(int)(B - (r.size.height + r.origin.y));
        if (X < r.origin.x) X = cast(int) r.origin.x;
        if (Y < r.origin.y) Y = cast(int) r.origin.y;
    }
    // Return the client area's top left corner in (X,Y)
    X += xoff;
    Y += yoff;
    X = cast(int)(X / s);
    Y = cast(int)(Y / s);
    return ret;
}

/// Ported from `q_set_window_title()`.
private void setWindowTitle(NSWindow nsw, string name, string mininame)
{
    nsw.setTitle(nsString(name));
    if (mininame.length) nsw.setMiniwindowTitle(nsString(mininame));
}

/// Ported from `Fl_Cocoa_Window_Driver::makeWindow()`: creates the
/// NSWindow and FLView of `w`, a top-level window or a subwindow.
void createWindow(FlWindow w)
{
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    openDisplay();
    SysMenuBar.createWindowMenu(); // effective once at most
    NSInteger level = NSNormalWindowLevel;
    NSUInteger style;
    if (w.parent() !is null)
    {
        // a subwindow has no border and can't be iconic
        FlWindow.showNextWindowIconic(false);
        if (xidOf(w.topWindow()) is null)
        {
            w.setVisible();
            return;
        }
    }
    bool hasBorder = w.border() && w.parent() is null;
    if (hasBorder)
    {
        style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
        if (w.isResizable()) style |= NSWindowStyleMaskResizable;
    }
    else
        style = NSWindowStyleMaskBorderless;
    bool showIconic = w.parent() is null && FlWindow.showNextWindowIconic();
    if (showIconic)
    { // prevent window from being out of work area when created iconized
        int sx, sy, sw, sh;
        fl.core.screenWorkArea(sx, sy, sw, sh, w.x(), w.y());
        if (w.x() < sx || w.y() < sy)
            w.resizeBoundsOnly(w.x() < sx ? sx : w.x(), w.y() < sy ? sy : w.y(), w.w(), w.h());
    }
    int xp = w.x();
    int yp = w.y();

    int xwm = xp, ywm = yp, bt, bx, by;

    if (!fakeXWm(w, xwm, ywm, bt, bx, by))
    {
        // menu windows and tooltips
        if (w.modal() || w.tooltipWindow())
            level = modalWindowLevel();
    }
    if (w.modal())
    {
        style &= ~NSWindowStyleMaskMiniaturizable;
        level = modalWindowLevel();
    }
    else if (w.nonModal())
        level = nonModalWindowLevel();

    if (w.forcePosition())
    {
        if (grab() is null)
        {
            xp = xwm;
            yp = ywm;
            w.resizeBoundsOnly(xp, yp, w.w(), w.h());
        }
        xp -= bx;
        yp -= by + bt;
    }

    auto x = new WindowRecord;
    x.widget = w;

    NSRect crect;
    float s = scale0();
    crect.origin.x = round(s * w.x()); // correct origin set later for subwindows
    crect.origin.y = mainScreenHeight_ - round(s * (w.y() + w.h()));
    crect.size.width = cast(int)(s * w.w());
    crect.size.height = cast(int)(s * w.h());
    FLWindow cw = FLWindow.alloc().initWithContentRect(crect, style, NSBackingStoreBuffered, false);
    cw.w = w;
    cw.setRestorable(false);
    cw.setFrameOrigin(crect.origin);
    if (macOSVersion() >= 101200)
    {
        auto menuStyle = SysMenuBar.windowMenuStyle();
        if (!w.parent() && (style & NSWindowStyleMaskTitled) && (style & NSWindowStyleMaskResizable)
            && !w.modal() && !w.nonModal() && menuStyle > SysMenuBar.WindowMenuStyle.tabbingModeNone)
            cw.setTabbingMode(menuStyle == SysMenuBar.WindowMenuStyle.tabbingModePreferred
                ? NSWindowTabbingModePreferred : NSWindowTabbingModeAutomatic);
        else
            cw.setTabbingMode(NSWindowTabbingModeDisallowed);
    }
    if (w.parent() is null)
    {
        cw.setHasShadow(true);
        cw.setAcceptsMouseMovedEvents(true);
    }
    if (w.shape() !is null)
    {
        cw.setOpaque(false); // shaped windows must be non opaque
        cw.setBackgroundColor(NSColor.clearColor()); // and with transparent background color
    }
    x.xid = cw;
    x.waitForExpose = 1;
    if (w.parent() is null)
    {
        x.next = first_;
        first_ = x;
    }
    else if (first_ !is null)
    {
        x.next = first_.next;
        first_.next = x;
    }
    else
    {
        x.next = null;
        first_ = x;
    }
    FLView myview = FLView.alloc().initWithFrame(crect);
    cw.setContentView(myview);
    myview.release();
    cw.setLevel(level);

    setWindowTitle(cw, w.label(), w.iconlabel());
    setIcons(w); // is a window or default icon present?
    if (!w.forcePosition())
    {
        if (w.modal() || w.nonModal())
            cw.center();
        else if (!w.fullscreenActive())
        {
            static NSPoint delta = NSPoint(0, 0);
            delta = cw.cascadeTopLeftFromPoint(delta);
        }
        crect = cw.frame(); // synchronize FLTK's and the system's window coordinates
        w.resizeBoundsOnly(cast(int) round(crect.origin.x / s),
            cast(int) round((mainScreenHeight_ - crect.origin.y) / s) - w.h(), w.w(), w.h());
    }
    if (w.parent() is null)
        w.rawScreenNum(fl.core.screenNum(w.x(), w.y(), w.w(), w.h()));

    // Install DnD handlers
    NSString[2] dragTypes = [NSPasteboardTypeString, NSPasteboardTypeFileURL];
    myview.registerForDraggedTypes(NSArray.arrayWithObjects(cast(const(NSObject)*) dragTypes.ptr, 2));

    if (w.getSizeRange()) sizeRangeChanged(w);

    if (w.modal()) fl.core.modal(w);

    w.markShown(cast(void*) cw);
    if (w.border() || (!w.modal() && !w.tooltipWindow() && !w.output()))
        fixFocus(w); // Fl::handle(FL_FOCUS, w)
    cw.setDelegate(windowDelegateInstance());
    if (showIconic)
    {
        FlWindow.showNextWindowIconic(false);
        w.handle(Event.show); // create subwindows if any
        cw.miniaturize(null);
    }
    else if (w.parent() !is null)
    { // a subwindow
        cw.setIgnoresMouseEvents(true); // needs OS X 10.2
        // next 2 statements so a subwindow doesn't leak out of its parent window
        cw.setOpaque(false);
        cw.setBackgroundColor(NSColor.clearColor()); // transparent background color
        startingMovedWindow_ = w;
        setSubwindowFrame(cw);
        startingMovedWindow_ = null;
        // needed if top window was first displayed miniaturized
        FLWindow pxid = xidOf(w.topWindow());
        pxid.makeFirstResponder(pxid.contentView());
    }
    else
    { // a top-level window
        if (cw.canBecomeKeyWindow()) cw.makeKeyAndOrderFront(null);
        else cw.orderFront(null);
        if (w.fullscreenActive()) fullscreenOn(w);
    }
    if (sysMenuBar_ !is null && SysMenuBar.windowMenuStyle() && !w.parent() && w.border() && !w.modal() && !w.nonModal())
        newWindow(w);
    if (!showIconic) w.handle(Event.show);
    if (w.parent() is null) myview.didViewResolutionChange(); // to set mappedToRetina to its current state
}

/// Ported from `Fl_Cocoa_Window_Driver::show()`'s already-shown branch:
/// brings the window to the front, deminiaturized, or shows a hidden
/// subwindow again (`map()`).
void raiseWindow(FlWindow win)
{
    auto i = recordFor(win);
    if (i is null) return;
    if (win.parent() is null)
    {
        if (i.xid.isMiniaturized())
        {
            win.redraw();
            i.xid.deminiaturize(null);
        }
        if (capture_ is null) i.xid.makeKeyAndOrderFront(null);
    }
    else
    {
        // Fl_Cocoa_Window_Driver::map(): after a subwindow has been unmapped, it has lost its parent
        // window and its frame may be wrong
        win.setVisible();
        if (i.xid.parentWindow() is null) setSubwindowFrame(i.xid);
    }
}

/// Ported from `Fl_Cocoa_Window_Driver::unmap()`.
void unmapWindow(FlWindow win)
{
    FLWindow xid = xidOf(win);
    if (xid is null) return;
    if (win.parent() !is null && xid.parentWindow() !is null)
        xid.parentWindow().removeChildWindow(xid); // necessary with at least 10.5
    xid.orderOut(null);
}

/// Ported from `Fl_Cocoa_Window_Driver::iconize()`.
package(fl) void iconizeWindow(FlWindow win)
{
    if (auto xid = xidOf(win)) xid.miniaturize(null);
}

/// Ported from `Fl_Cocoa_Window_Driver::os_id()`: the window number.
package(fl) size_t windowNumber(const(FlWindow) win)
{
    auto xid = xidOf(win);
    return xid !is null ? cast(size_t) xid.windowNumber() : 0;
}

/// Ported from `Fl_Cocoa_Window_Driver::hide()` and `destroy()`, with
/// the bookkeeping of `Fl_Window_Driver::hide_common()` that fldtk's
/// other backends do here (subwindows, modal, focus, `Event.hide`).
void destroyWindow(FlWindow win)
{
    WindowRecord** pp = &first_;
    while (*pp !is null && (*pp).widget !is win)
        pp = &(*pp).next;
    if (*pp is null) return;
    auto ip = *pp;

    // MacOS X manages a single pointer per application. Make sure that hiding
    // a toplevel window will not leave us with some random pointer shape, or
    // worst case, an invisible pointer
    if (win.parent() is null) NSCursor.arrowCursor().set_();

    win.markHidden();

    // hide the subwindows first
    bool restarted = true;
    while (restarted)
    {
        restarted = false;
        for (auto p = first_; p !is null; p = p.next)
            if (p.widget.window() is win)
            {
                p.widget.hide();
                p.widget.setVisible();
                restarted = true;
                break;
            }
    }

    // unlink (pp may have moved while subwindows were removed)
    pp = &first_;
    while (*pp !is null && *pp !is ip) pp = &(*pp).next;
    if (*pp !is null) *pp = ip.next;
    removeWindow(win);

    if (fl.core.modal() is win)
    {
        FlWindow next;
        for (auto p = first_; p !is null; p = p.next)
            if (p.widget.modal()) { next = p.widget; break; }
        fl.core.modal(next);
    }

    fl.core.throwFocus(win);
    win.handle(Event.hide);

    releaseContext(ip);
    if (ip.xid is currentXid_) currentXid_ = null;
    if (ip.cursor !is null) ip.cursor.release();
    FLWindow xid = ip.xid;
    if (xid.parentWindow() !is null) xid.parentWindow().removeChildWindow(xid); // necessary until 10.6 at least
    // close releases the window too (releasedWhenClosed, YES for a window
    // made with alloc/init): releasing it again here frees it while AppKit's
    // autorelease pool still holds it, a crash when the pool drains.
    xid.close();
}

/// Ported from `Fl_Cocoa_Window_Driver::resize()`: the part after
/// fldtk's `Window.resize()` has resized the widgets, which makes the
/// Cocoa window follow.
package(fl) void resizeWindow(FlWindow win, int X, int Y, int W, int H, bool isMove, bool isResize,
    int exactDevX = int.min, int exactDevY = int.min)
{
    auto d = recordFor(win);
    if (d is null || d.viewResized || !win.visibleR() || d.throughResize) return;
    NSPoint pt = fltkToCocoa(win, X, Y, H);
    FLWindow xid = d.xid;
    d.throughResize = true;
    if (isResize)
    {
        NSRect r;
        float s = scale0();
        int bt = windowFrameSizes(win);
        r.origin = pt;
        r.size.width = round(W * s);
        r.size.height = round(H * s) + bt;
        if (!NSEqualRects(r, xid.frame()))
        {
            // update the physical Cocoa view
            xid.setFrame(r, true);
            xid.contentView().displayIfNeededIgnoringOpacity();
        }
        win.redraw();
    }
    else
    {
        if (win.parent() !is null) startingMovedWindow_ = win;
        if (!NSEqualPoints(xid.frame().origin, pt))
            xid.setFrameOrigin(pt); // set cocoa coords to FLTK position
        if (win.parent() !is null) startingMovedWindow_ = null;
    }
    d.throughResize = false;

    // make sure subwindow doesn't leak outside parent
    if (win.parent() !is null) checkSubwindowFrame(xid);
}

/// Ported from `Fl_Cocoa_Window_Driver::size_range()`: tells the OS what
/// window sizes we want to allow.
package(fl) void sizeRangeChanged(FlWindow win)
{
    auto i = recordFor(win);
    if (i is null) return;
    float s = scale0();
    int bt = windowFrameSizes(win);
    int minw, minh, maxw, maxh;
    win.getSizeRange(&minw, &minh, &maxw, &maxh);
    NSSize minSize = NSMakeSize(cast(int)(minw * s + .5), cast(int)(minh * s + .5) + bt);
    NSSize maxSize = NSMakeSize(maxw ? cast(int)(maxw * s + .5) : 32000, maxh ? cast(int)(maxh * s + .5) + bt : 32000);
    i.xid.setMinSize(minSize);
    i.xid.setMaxSize(maxSize);
}

/// Ported from `Fl_Cocoa_Window_Driver::label()`.
package(fl) void updateWindowLabel(FlWindow win)
{
    if (auto xid = xidOf(win))
    {
        setWindowTitle(xid, win.label(), win.iconlabel());
        renameWindow(win);
    }
}

/// Ported from `rgb_to_nsimage()`: an autoreleased `NSImage` of `rgb`'s
/// pixels, at its drawing size, or null. Made through a `CGImage`, as
/// cursor images are (FLTK fills an `NSBitmapImageRep`).
private NSImage rgbToNSImage(const(RGBImage) rgb)
{
    if (rgb is null || rgb.d() < 1 || rgb.d() > 4 || rgb.array.length == 0) return null;
    CGImageRef cgimg = QuartzGraphicsDriver.createCGImage(rgb.array.ptr, rgb.dataW(), rgb.dataH(), rgb.d(), rgb.ld());
    if (!cgimg) return null;
    scope (exit) CGImageRelease(cgimg);
    NSImage image = NSImage.alloc().initWithCGImage(cgimg, NSMakeSize(rgb.w(), rgb.h()));
    image.autorelease();
    return image;
}

/**
 * Ported from `Fl_Cocoa_Window_Driver::icons()` and the part of
 * `makeWindow()`/`restore_window_title_and_icon()` that shows the icon:
 * a titled window with a label shows its first icon, or the first
 * default icon (`Window.defaultIcons()`), as the title bar's document
 * icon. FLTK keeps an `NSImage` per window and one for the default icon;
 * here it is made each time from the window's icons, as the Windows
 * backend makes its `HICON`s, so it also applies at once to a shown
 * window, as on the other platforms (FLTK's Cocoa driver shows a changed
 * icon only after the window is made again or leaves fullscreen).
 */
package(fl) void setIcons(FlWindow win)
{
    FLWindow cw = xidOf(win);
    if (cw is null) return;
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    auto imgs = win.iconsForWM();
    if (imgs.length == 0) imgs = FlWindow.defaultIconsForWM();
    NSImage icon = imgs.length ? rgbToNSImage(imgs[0]) : null;
    NSButton iconButton = cw.standardWindowButton(NSWindowDocumentIconButton);
    if (icon !is null && (cw.styleMask() & NSWindowStyleMaskTitled) && win.label().length > 0)
    {
        cw.setRepresentedFilename(nsString("/" ~ dString(cw.title())));
        iconButton = cw.standardWindowButton(NSWindowDocumentIconButton);
        if (iconButton !is null)
        {
            icon.setSize(iconButton.frame().size);
            iconButton.setImage(icon);
        }
    }
    else if (iconButton !is null)
    { // the icon was cleared (icons([]) with no default icon)
        iconButton.setImage(null);
        cw.setRepresentedFilename(nsString(""));
    }
}

// ---------------------------------------------------------------------
// Window shapes (Fl_Cocoa_Window_Driver::shape(), draw_begin(), draw_end())
// ---------------------------------------------------------------------

/// Not used on macOS: `Window.shape()` calls `setWindowShape()` instead
/// of building the 1-bit mask the X11 and Windows backends take.
package(fl) void applyWindowShapeMask(FlWindow win, int w, int h, const(ubyte)[] bits)
{
}

/// Ported from `MyProviderReleaseData()`: frees a mask's pixels, which
/// Core Graphics keeps until it releases the mask, perhaps on another
/// thread, hence C memory rather than GC memory.
private extern (C) void releaseShapeData(void* info, const(void)* data, size_t size) nothrow @nogc
{
    free(cast(void*) data);
}

// bitwise inversion of all 4-bit quantities
private immutable ubyte[16] swapped = [0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15];

private ubyte swapByte(ubyte b)
{
    // reverse the order of bits of byte b: 1->8 becomes 8->1
    return cast(ubyte)((swapped[b & 0xF] << 4) | swapped[b >> 4]);
}

/// Ported from `Fl_Cocoa_Window_Driver::shape_bitmap_()`: a 1-bit mask
/// of `b`'s set bits.
private CGImageRef shapeBitmapMask(const(Bitmap) b)
{
    int w = b.dataW(), h = b.dataH();
    int bytesPerRow = (w + 7) / 8;
    if (w <= 0 || h <= 0 || b.array.length < bytesPerRow * h) return null;
    // complement mask bits and perform bitwise inversion of all bytes and also reverse top and bottom
    auto from = cast(ubyte*) malloc(bytesPerRow * h);
    foreach (i; 0 .. h)
    {
        const(ubyte)* p = b.array.ptr + bytesPerRow * i;
        ubyte* q = from + (h - 1 - i) * bytesPerRow;
        foreach (k; 0 .. bytesPerRow) q[k] = swapByte(cast(ubyte) ~cast(int) p[k]);
    }
    CGDataProviderRef provider = CGDataProviderCreateWithData(null, from, bytesPerRow * h, &releaseShapeData);
    CGImageRef mask = CGImageMaskCreate(w, h, 1, 1, bytesPerRow, provider, null, false);
    CGDataProviderRelease(provider);
    return mask;
}

/// Ported from `Fl_Cocoa_Window_Driver::shape_alpha_()`: an 8-bit mask
/// of `img`'s channel at `offset` (alpha), or of its gray level for an
/// RGB image.
private CGImageRef shapeAlphaMask(const(RGBImage) img, int offset)
{
    int d = img.d(), w = img.dataW(), h = img.dataH();
    int bytesPerRow = img.ld() ? img.ld() : w * d;
    if (w <= 0 || h <= 0 || img.array.length < bytesPerRow * (h - 1) + w * d) return null;
    // reverse top and bottom and convert to gray scale if img->d() == 3 and complement bits
    auto from = cast(ubyte*) malloc(w * h);
    foreach (i; 0 .. h)
    {
        const(ubyte)* p = img.array.ptr + bytesPerRow * i + offset;
        ubyte* q = from + (h - 1 - i) * w;
        foreach (k; 0 .. w)
        {
            if (d == 3)
            {
                uint u = p[0] + p[1] + p[2];
                q[k] = cast(ubyte) ~(u / 3);
            }
            else
                q[k] = cast(ubyte) ~cast(int) p[0];
            p += d;
        }
    }
    CGDataProviderRef provider = CGDataProviderCreateWithData(null, from, w * h, &releaseShapeData);
    CGImageRef mask = CGImageMaskCreate(w, h, 8, 8, w, provider, null, false);
    CGDataProviderRelease(provider);
    return mask;
}

/// Releases the mask of `win`'s shape, if it has one.
package(fl) void releaseWindowShape(FlWindow win) nothrow @nogc
{
    if (win.shapeMask_ !is null) CGImageRelease(cast(CGImageRef) win.shapeMask_);
    win.shapeMask_ = null;
}

/**
 * Ported from `Fl_Cocoa_Window_Driver::shape()`: makes the mask of
 * `img`, which `drawBegin()` clips the window's drawing to: a `Bitmap`'s
 * set bits, an image's alpha channel (or gray level, without one), a
 * `Pixmap`'s non-transparent pixels (`shape_pixmap_()`). `Window.shape()`
 * removes the border, and `createWindow()` makes the window transparent.
 */
package(fl) void setWindowShape(FlWindow win, const(Image) img)
{
    releaseWindowShape(win);
    if (img is null) return;
    CGImageRef mask;
    if (auto pixmap = cast(const(Pixmap)) img)
        mask = shapeAlphaMask(new RGBImage(pixmap), 3); // shape_pixmap_()
    else if (auto bitmap = cast(const(Bitmap)) img)
        mask = shapeBitmapMask(bitmap);
    else if (auto rgb = cast(const(RGBImage)) img)
    {
        int d = rgb.d();
        if (d == 2 || d == 4) mask = shapeAlphaMask(rgb, d - 1);
        else if (d == 1 || d == 3) mask = shapeAlphaMask(rgb, 0);
    }
    win.shapeMask_ = cast(void*) mask;
}

/// Ported from `Fl_Cocoa_Window_Driver::draw_begin()`: clips what
/// `win.draw()` draws to the window's shape.
package(fl) void drawBegin(FlWindow win)
{
    if (win.shapeMask_ is null) return;
    auto driver = cast(QuartzGraphicsDriver) currentDriver;
    if (driver is null || !driver.gc()) return;
    CGContextRef myGc = driver.gc();
    CGContextClipToMask(myGc, CGRectMake(0, 0, win.w(), win.h()), cast(CGImageRef) win.shapeMask_);
    CGContextSaveGState(myGc);
}

/// Ported from `Fl_Cocoa_Window_Driver::draw_end()`.
package(fl) void drawEnd(FlWindow win)
{
    if (win.shapeMask_ is null) return;
    auto driver = cast(QuartzGraphicsDriver) currentDriver;
    if (driver is null || !driver.gc()) return;
    CGContextRestoreGState(driver.gc());
}

/// Ported from `calc_win_style()`.
private NSUInteger windowStyle(FlWindow win)
{
    NSUInteger style;
    if (win.border() && !win.fullscreenActive())
    {
        style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
        if (win.isResizable()) style |= NSWindowStyleMaskResizable;
        if (!win.modal()) style |= NSWindowStyleMaskMiniaturizable;
    }
    else
        style = NSWindowStyleMaskBorderless;
    return style;
}

private bool fullscreenScreenBorder_; // the multi-screened window had a border before

/// Ported from `Fl_Cocoa_Window_Driver::fullscreen_on()`: a bordered
/// window goes to a full-screen space of its own; a borderless one, or
/// one spanning several screens, covers its screens.
package(fl) void fullscreenOn(FlWindow win)
{
    auto rec = recordFor(win);
    if (rec is null) return;
    FLWindow nswin = rec.xid;
    win.setFullscreenFlag();
    bool hasBorder = win.border();
    if (win.fullscreenScreenTop() >= 0 && hasBorder)
    {
        fullscreenScreenBorder_ = true;
        hasBorder = false;
    }
    if (hasBorder)
    {
        if (fullscreenScreenBorder_)
        { // from "All Screens" fullscreen to single-screen fullscreen
            win.clearFullscreenFlag();
            nswin.setLevel(NSNormalWindowLevel);
            nswin.setStyleMask(windowStyle(win)); //10.6
            win.setFullscreenFlag();
        }
        nswin.toggleFullScreen(null);
    }
    else
    {
        if (nswin.styleMask() & NSWindowStyleMaskFullScreen)
        {
            // from single-screen fullscreen to "All Screens" fullscreen, with border
            bool allScreensOn = (nswin.collectionBehavior() & NSWindowCollectionBehaviorFullScreenNone) != 0;
            if (allScreensOn)
                nswin.setCollectionBehavior(nswin.collectionBehavior() & ~NSWindowCollectionBehaviorFullScreenNone);
            nswin.toggleFullScreen(null);
            if (allScreensOn)
                nswin.setCollectionBehavior(nswin.collectionBehavior() | NSWindowCollectionBehaviorFullScreenNone);
            if (rec.noFullscreen.w == 0)
                rec.noFullscreen = Rect(win.x(), win.y(), win.w(), win.h());
            win.setFullscreenFlag();
        }
        nswin.setStyleMask(NSWindowStyleMaskBorderless); // 10.6
        if (nswin.isKeyWindow())
        {
            if (nswin.level() != NSStatusWindowLevel)
            {
                nswin.setLevel(NSStatusWindowLevel);
                fixupWindowLevels();
            }
        }
        else if (nswin.level() != NSNormalWindowLevel)
        {
            nswin.setLevel(NSNormalWindowLevel);
            fixupWindowLevels();
        }
        int sx, sy, sw, sh, X, Y, W, H;
        int top = win.fullscreenScreenTop();
        int bottom = win.fullscreenScreenBottom();
        int left = win.fullscreenScreenLeft();
        int right = win.fullscreenScreenRight();
        if (top < 0 || bottom < 0 || left < 0 || right < 0)
        {
            top = fl.core.screenNum(win.x(), win.y(), win.w(), win.h());
            bottom = left = right = top;
        }
        fl.core.screenXYWH(sx, sy, sw, sh, top);
        Y = sy;
        fl.core.screenXYWH(sx, sy, sw, sh, bottom);
        H = sy + sh - Y;
        fl.core.screenXYWH(sx, sy, sw, sh, left);
        X = sx;
        fl.core.screenXYWH(sx, sy, sw, sh, right);
        W = sx + sw - X;
        win.resize(X, Y, W, H);
    }
    dispatch(Event.fullscreen, win);
}

/// Ported from `Fl_Cocoa_Window_Driver::fullscreen_off()`.
package(fl) void fullscreenOff(FlWindow win, int X, int Y, int W, int H)
{
    auto rec = recordFor(win);
    if (rec is null) return;
    FLWindow nswin = rec.xid;
    win.clearFullscreenFlag();
    if (nswin.styleMask() & NSWindowStyleMaskFullScreen)
    {
        nswin.toggleFullScreen(null);
        if (rec.noFullscreen.w)
        {
            with (rec.noFullscreen) win.resize(x, y, w, h);
            rec.noFullscreen = Rect.init;
        }
    }
    else
    {
        // Transition from multi-screen fullscreen mode to normal mode
        NSInteger level = NSNormalWindowLevel;
        if (win.modal()) level = modalWindowLevel();
        else if (win.nonModal()) level = nonModalWindowLevel();
        /* Hide (orderOut) and later show (orderFront) the window to avoid a crash that
         occurs in a very specific situation: the dock is at bottom and
         H is larger than the maximum value for the display.
         See "Crashing regression in MacOS code" in fltk.coredev.
         */
        bool hasFocus = nswin.isKeyWindow();
        nswin.orderOut(null);
        nswin.setLevel(level);
        nswin.setStyleMask(windowStyle(win)); //10.6
        // restore_window_title_and_icon()
        setWindowTitle(nswin, win.label(), win.iconlabel());
        setIcons(win);
        win.resize(X, Y, W, H);
        if (hasFocus) nswin.makeKeyAndOrderFront(null);
        else nswin.orderFront(null);
    }
    dispatch(Event.fullscreen, win);
    fullscreenScreenBorder_ = false;
}

/// Ported from `Fl_Cocoa_Window_Driver::use_border()`: gives a shown
/// top-level window the style of its `border()`, with its title and icon
/// back when the border comes back. A fullscreen or maximized window
/// keeps its border: the change is undone.
package(fl) void useBorder(FlWindow win)
{
    FLWindow nswin = xidOf(win);
    if (nswin is null || win.parent() !is null) return;
    if (win.fullscreenActive() || win.maximizeActive())
    {
        // prevent changing border while window is fullscreen or maximized
        static bool active = false;
        if (!active)
        {
            active = true;
            win.border(!win.border());
            active = false;
        }
        return;
    }
    nswin.setStyleMask(windowStyle(win)); // 10.6
    if (win.border())
    { // restore_window_title_and_icon()
        setWindowTitle(nswin, win.label(), win.iconlabel());
        setIcons(win);
    }
    win.redraw();
}

/// Ported from `Fl_Cocoa_Window_Driver::maximize()`; a borderless
/// window covers its screen's work area (`Fl_Window_Driver::maximize()`).
package(fl) void maximizeOn(FlWindow win)
{
    auto rec = recordFor(win);
    if (rec is null) return;
    FLWindow xid = rec.xid;
    if (win.border())
        xid.performZoom(null);
    else
    {
        int X, Y, W, H;
        fl.core.screenWorkArea(X, Y, W, H, win.screenNum());
        rec.unmaximized = Rect(win.x(), win.y(), win.w(), win.h());
        win.resize(X, Y, W, H);
        win.setMaximizedFlag();
    }
}

/// Ported from `Fl_Cocoa_Window_Driver::un_maximize()`.
package(fl) void maximizeOff(FlWindow win)
{
    auto rec = recordFor(win);
    if (rec is null) return;
    FLWindow xid = rec.xid;
    if (win.border())
        xid.performZoom(null);
    else
    {
        win.clearMaximizedFlag();
        if (rec.unmaximized.w)
            with (rec.unmaximized) win.resize(x, y, w, h);
        rec.unmaximized = Rect.init;
    }
}

/// Ported from `Fl_Cocoa_Window_Driver::wait_for_expose()` for
/// macOS 10.13 and later, where a window is drawn as soon as it's
/// ordered front: nothing to wait for.
package(fl) void waitForExpose(FlWindow win)
{
}

// ---------------------------------------------------------------------
// Drawing
// ---------------------------------------------------------------------

/// Ported from `Fl_Cocoa_Window_Driver::make_current()`: makes all
/// drawing go into `win`'s view bitmap, in FLTK units at the FLTK scale,
/// origin at the top left of the (sub)window.
package(fl) void makeCurrent(FlWindow win)
{
    releaseContext();
    auto i = recordFor(win);
    if (i is null) return;
    // a GL window draws through its GL context, not into a view bitmap:
    // Fl_Gl_Window::make_current() doesn't call Fl_Window::make_current()
    if (cast(GlWindow) win !is null) return;
    currentXid_ = i.xid;
    quartzDriver_.highResolution(i.mappedToRetina);

    FLView view = cast(FLView) currentXid_.contentView();
    if (!throughDrawRect_) // detect direct calls from the app
        view.setNeedsDisplay(true);
    if (!view.auxBitmap) view.createAuxBitmap(null, i.mappedToRetina);
    CGContextRef gc = view.auxBitmap;
    i.gc = gc;
    CGContextSaveGState(gc); // native context
    // antialiasing must be deactivated because it applies to rectangles too
    // and escapes even clipping!!!
    // it gets activated when needed (e.g., draw text)
    CGContextSetShouldAntialias(gc, false);
    CGFloat hgt = currentXid_.contentView().frame().size.height;
    float s = scale0();
    CGContextTranslateCTM(gc, 0.5f * s, hgt - 0.5f * s);
    CGContextScaleCTM(gc, 1.0f, -1.0f); // now 0,0 is top-left point of the window
    CGContextScaleCTM(gc, s, s); // apply current scaling factor
    // for subwindows, limit drawing to inside of parent window
    // half pixel offset is necessary for clipping as done by fl_cgrectmake_cocoa()
    if (i.hasSubRect)
        CGContextClipToRect(gc, CGRectOffset(i.subRect, -0.5, -0.5));
    // this is the context with origin at top left of (sub)window
    CGContextSaveGState(gc);
    quartzDriver_.gc(gc); // fl_clip_region(0)
    quartzDriver_.restoreClip();
    fl.core.currentScale(s);
}

/// Ported from `Fl_Cocoa_Window_Driver::q_release_context()`: gives the
/// Quartz context back to the system.
package(fl) void releaseContext(WindowRecord* x = null)
{
    if (quartzDriver_ is null) return;
    CGContextRef gc = quartzDriver_.gc();
    if (x !is null && x.gc != gc) return;
    if (!gc) return;
    CGContextRestoreGState(gc); // match the CGContextSaveGState's of make_current
    CGContextRestoreGState(gc);
    CGContextFlush(gc);
    quartzDriver_.gc(null);
}

/// `Fl_Window::flush()` for a window drawn by `drawRect:`: its damaged
/// part, then the overlay of an `OverlayWindow` (whose erasure redraws
/// the whole window, the view bitmap holding no copy without it).
private void drawWindow(FlWindow win)
{
    auto rec = recordFor(win);
    if (rec is null) return;
    auto overlayWin = cast(OverlayWindow) win;
    bool overlayBitSet = overlayWin !is null && (win.damage() & damageOverlay) != 0;
    bool eraseOverlay = overlayWin !is null && (overlayBitSet || overlayWin.overlayActive());
    if (overlayBitSet)
        win.clearDamage(win.damage() & ~damageOverlay);
    if (eraseOverlay) win.damage(damageAll);

    makeCurrent(win);
    FlWindow.setCurrentForDraw(win);
    bool clipped = rec.hasDamageRegion && !eraseOverlay && !rec.fullRepaintPending;
    if (clipped) fldraw.pushClip(rec.damageX, rec.damageY, rec.damageW, rec.damageH);
    win.draw();
    if (clipped) fldraw.popClip();
    if (overlayWin !is null && overlayWin.overlayActive())
        overlayWin.drawOverlay();
    win.clearDamage();
    rec.hasDamageRegion = false;
    rec.fullRepaintPending = false;
}

/// Ported from `Fl_Cocoa_Window_Driver::flush()`: has the view of `win`
/// display, which sends it `drawRect:`.
private void flushWindow(WindowRecord* rec)
{
    if (auto glw = cast(GlWindow) rec.widget)
    { // a GL window draws through its GL context (Fl_Window_Driver::flush())
        glWindow.flushGlWindow(glw);
        return;
    }
    throughFlush_ = true;
    NSView view = rec.xid.contentView();
    view.display();
    throughFlush_ = false;
}

/// Ported from `Fl::flush()`: draws every window with damage.
package(fl) void flushDamage()
{
    for (auto rec = first_; rec !is null; rec = rec.next)
        if (rec.widget.damage() && rec.widget.visibleR())
            flushWindow(rec);
}

/// Backs `fl.core.flush()`.
void flush()
{
    flushDamage();
}

/// Records damage to `(x, y, w, h)` of `win`, in FLTK units, as the
/// region the next draw clips to (FLTK's `Fl_X::region`).
package(fl) void accumulateDamageRect(FlWindow win, int x, int y, int w, int h)
{
    auto rec = recordFor(win);
    if (rec is null || rec.fullRepaintPending) return;
    if (!rec.hasDamageRegion)
    {
        rec.hasDamageRegion = true;
        rec.damageX = x;
        rec.damageY = y;
        rec.damageW = w;
        rec.damageH = h;
    }
    else
    {
        int x2 = rec.damageX + rec.damageW, y2 = rec.damageY + rec.damageH;
        if (x < rec.damageX) rec.damageX = x;
        if (y < rec.damageY) rec.damageY = y;
        if (x + w > x2) x2 = x + w;
        if (y + h > y2) y2 = y + h;
        rec.damageW = x2 - rec.damageX;
        rec.damageH = y2 - rec.damageY;
    }
}

/// The whole window is damaged: drop the damage region.
package(fl) void clearDamageRegion(FlWindow win)
{
    if (auto rec = recordFor(win))
    {
        rec.hasDamageRegion = false;
        rec.fullRepaintPending = true;
    }
}

/// Ported from `rect_to_NSBitmapImageRep_layer()`: the RGB pixels of
/// `(x, y, w, h)` of `win`, in pixels at the FLTK scale, read from the
/// window's view bitmap (which holds 2 pixels per point on a Retina
/// display: those are averaged down).
package(fl) ubyte[] captureWindowPixels(FlWindow win, int x, int y, int w, int h)
{
    auto rec = recordFor(win);
    if (rec is null || w <= 0 || h <= 0) return null;
    auto view = cast(FLView) rec.xid.contentView();
    if (view is null || !view.auxBitmap) return null;
    int k = rec.mappedToRetina ? 2 : 1;
    auto big = fldraw.readPixelsFromDrawable(cast(size_t) view.auxBitmap, x * k, y * k, w * k, h * k, 0);
    if (big is null || big.length < cast(size_t) w * h * 3 * k * k) return null;
    if (k == 1) return big;
    auto pixels = new ubyte[w * h * 3];
    foreach (row; 0 .. h)
        foreach (col; 0 .. w)
            foreach (c; 0 .. 3)
            {
                int sum = 0;
                foreach (dy; 0 .. 2)
                    foreach (dx; 0 .. 2)
                        sum += big[((row * 2 + dy) * w * 2 + col * 2 + dx) * 3 + c];
                pixels[(row * w + col) * 3 + c] = cast(ubyte)(sum / 4);
            }
    return pixels;
}

// ---------------------------------------------------------------------
// Cursors
// ---------------------------------------------------------------------

/// Ported from `Fl_Cocoa_Window_Driver::set_cursor(Fl_Cursor)`. Returns
/// false for the cursors macOS has none of, which fldtk then draws.
bool setCursor(FlWindow win, CursorShape c)
{
    auto i = recordFor(win);
    if (i is null) return false;
    if (i.cursor !is null)
    {
        i.cursor.release();
        i.cursor = null;
    }
    NSCursor cursor;
    switch (c)
    {
    case CursorShape.default_:
    case CursorShape.arrow: cursor = NSCursor.arrowCursor(); break;
    case CursorShape.cross: cursor = NSCursor.crosshairCursor(); break;
    case CursorShape.insert: cursor = NSCursor.IBeamCursor(); break;
    case CursorShape.hand: cursor = NSCursor.pointingHandCursor(); break;
    case CursorShape.move: cursor = NSCursor.openHandCursor(); break;
    case CursorShape.ns: cursor = NSCursor.resizeUpDownCursor(); break;
    case CursorShape.we: cursor = NSCursor.resizeLeftRightCursor(); break;
    case CursorShape.n: cursor = NSCursor.resizeUpCursor(); break;
    case CursorShape.e: cursor = NSCursor.resizeRightCursor(); break;
    case CursorShape.w: cursor = NSCursor.resizeLeftCursor(); break;
    case CursorShape.s: cursor = NSCursor.resizeDownCursor(); break;
    default:
        return false;
    }
    i.cursor = cast(NSCursor) cursor.retain();
    i.xid.invalidateCursorRectsForView(i.xid.contentView());
    return true;
}

/// Ported from `Fl_Cocoa_Window_Driver::set_cursor(const Fl_RGB_Image*, int, int)`.
bool setCursorImage(FlWindow win, const(RGBImage) image, int hotx, int hoty)
{
    auto i = recordFor(win);
    if (i is null) return false;
    if (i.cursor !is null)
    {
        i.cursor.release();
        i.cursor = null;
    }
    if (hotx < 0 || hotx >= image.w() || hoty < 0 || hoty >= image.h()) return false;
    auto ready = cast(RGBImage) image.copy();
    ready.normalize();
    int d = ready.d();
    if (d < 1 || d > 4 || ready.array.length == 0) return false;
    CGImageRef cgimg = QuartzGraphicsDriver.createCGImage(ready.array.ptr, ready.dataW(), ready.dataH(), d, ready.ld());
    if (!cgimg) return false;
    scope (exit) CGImageRelease(cgimg);
    NSImage nsimage = NSImage.alloc().initWithCGImage(cgimg, NSMakeSize(image.w(), image.h())); // 10.6
    scope (exit) nsimage.release();
    i.cursor = NSCursor.alloc().initWithImage(nsimage, NSMakePoint(hotx, hoty));
    i.xid.invalidateCursorRectsForView(i.xid.contentView());
    return true;
}

// ---------------------------------------------------------------------
// The event loop (Fl_Darwin_System_Driver::wait())
// ---------------------------------------------------------------------

/// Ported from `[FLApplication sendEvent:]`.
private void applicationSendEvent(NSEvent theEvent)
{
    if (fl.core.sendSystemHandlers(cast(void*) theEvent)) return;
    NSEventType type = theEvent.type();
    if (type == NSEventTypeLeftMouseDown)
    {
        auto g = grab();
        if (g !is null)
        {
            auto win = theEvent.window();
            if (win !is null && win.isKindOfClass(objc_getClass("FLWindow")) && g !is (cast(FLWindow) win).w)
            {
                // a click event out of a menu window, so we should close this menu
                // done here to catch also clicks on window title bar/resize box
                cocoaMouseHandler(theEvent);
            }
        }
    }
    else if (type == NSEventTypeApplicationDefined)
    {
        return; // FLTKBreakLoopEvent: ends the wait; awake() callbacks run after it
    }
    else if (type == NSEventTypeKeyUp)
    {
        // The default sendEvent turns key downs into performKeyEquivalent when
        // modifiers are down, but swallows the key up if the modifiers include
        // command.  This one makes all modifiers consistent by always sending key ups.
        // FLView treats performKeyEquivalent to keyDown, but performKeyEquivalent is
        // still needed for the system menu.
        if (auto kw = NSApp.keyWindow()) kw.sendEvent(theEvent);
        return;
    }
    NSApp.sendEvent(theEvent);
}

/// Polls the `fl.core.addFd()` file descriptors, as `fl.platform_win32`
/// does, in place of FLTK's `DataReady` select() thread.
private bool pollFds()
{
    import core.sys.posix.poll : pollfd, poll, POLLIN, POLLOUT, POLLERR, POLLHUP;
    import fl.enumerations : fdWrite, fdExcept;

    auto entries = fdEntries();
    if (entries.length == 0) return false;
    auto fds = new pollfd[entries.length];
    foreach (k, ref e; entries)
    {
        fds[k].fd = e.fd;
        if (e.when & fdRead) fds[k].events |= POLLIN;
        if (e.when & fdWrite) fds[k].events |= POLLOUT;
    }
    if (poll(fds.ptr, cast(uint) fds.length, 0) <= 0) return false;
    bool any;
    foreach (k, ref e; entries)
        if (fds[k].revents & (POLLIN | POLLOUT | POLLERR | POLLHUP))
        {
            any = true;
            e.callback(e.fd);
        }
    return any;
}

/// The longest wait while file descriptors are watched, between polls.
private enum double fdPollInterval = 0.05;

/// Ported from `do_queued_events()`: dispatches the events arriving
/// within `time` seconds.
private bool doQueuedEvents(double time)
{
    import core.time : dur;

    bool gotEvents = false;
    if (pollFds()) time = 0;
    // Elapse timeouts and calculate waiting time
    processTimeouts();
    double ttw = timeToWait(dur!"seconds"(24 * 3600)).total!"usecs" / 1e6;
    if (ttw < time) time = ttw;
    if (time < 0) time = 0;
    if (fdEntries().length && time > fdPollInterval) time = fdPollInterval;
    unlockForWait();
    NSEvent event;
    while ((event = NSApp.nextEventMatchingMask(NSEventMaskAny, NSDate.dateWithTimeIntervalSinceNow(time),
        NSDefaultRunLoopMode, true)) !is null)
    {
        gotEvents = true;
        lockForWait();
        applicationSendEvent(event); // will then call [NSApplication sendevent:]
        unlockForWait();
        time = 0;
    }
    lockForWait();
    return gotEvents;
}

/// Ported from `Fl_Darwin_System_Driver::wait()`: runs the pending
/// timeouts, checks and idle callback, draws what needs drawing, then
/// waits at most `seconds` for events and dispatches them.
double wait(double seconds)
{
    openDisplay();
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    doWidgetDeletion();
    processTimeouts();
    runChecks();
    runIdle();
    if (first_ is null && fdEntries().length == 0) return 0.0;
    flushDamage();
    if (idleActive()) // 'idle' may have been set within flush()
        seconds = 0.0;
    bool retval = doQueuedEvents(seconds);
    releaseContext();
    drainAwakeQueue();
    doWidgetDeletion();
    return retval ? 1.0 : 0.0;
}

void wait()
{
    wait(1e20);
}

bool check()
{
    wait(0.0);
    return first_ !is null;
}

/// Ported from `Fl::run()`.
void run()
{
    while (first_ !is null && !programShouldQuit()) wait(1e20);
}

/// Whether events are waiting (`Fl::ready()`).
package(fl) bool eventsReady()
{
    if (NSApp is null) return false;
    return NSApp.nextEventMatchingMask(NSEventMaskAny, NSDate.distantPast(), NSDefaultRunLoopMode, false) !is null;
}

/// Ported from `Fl_Cocoa_Screen_Driver::beep()`.
void beep(Beep type)
{
    if (type == Beep.default_ || type == Beep.error) NSBeep();
}

/// Ported from `Fl_Cocoa_Screen_Driver::grab()`: while a menu (or
/// another grabbing window) is up, the first window stays the key window.
package(fl) void grabPointer(FlWindow win)
{
    if (capture_ is null)
    {
        auto first = firstWindowWidget();
        if (first !is null && xidOf(first) !is null)
        {
            capture_ = xidOf(first);
            xidOf(first).makeKeyWindow();
        }
    }
}

/// ditto, the grab ends.
package(fl) void ungrabPointer()
{
    capture_ = null;
}

// ---------------------------------------------------------------------
// Screens (Fl_Cocoa_Screen_Driver)
// ---------------------------------------------------------------------

private struct ScreenInfo
{
    int x, y, width, height;
    float dpiH, dpiV;
}

private ScreenInfo[] screens_;

/// Ported from `Fl_Cocoa_Screen_Driver::init()`.
private void initScreens()
{
    if (screens_.length) return;
    openDisplay();
    CGDirectDisplayID[16] displays;
    CGDisplayCount count;
    CGGetActiveDisplayList(16, displays.ptr, &count);
    foreach (i; 0 .. count)
    {
        CGRect r = CGDisplayBounds(displays[i]);
        ScreenInfo s;
        s.x = cast(int) r.origin.x;
        s.y = cast(int) r.origin.y;
        s.width = cast(int) r.size.width;
        s.height = cast(int) r.size.height;
        CGSize mm = CGDisplayScreenSize(displays[i]); // from 10.3
        s.dpiH = mm.width > 0 ? s.width / (mm.width / 25.4) : 75;
        s.dpiV = mm.height > 0 ? s.height / (mm.height / 25.4) : 75;
        screens_ ~= s;
    }
    if (screens_.length == 0) screens_ ~= ScreenInfo(0, 0, 1024, 768, 75, 75);
}

int screenCount()
{
    initScreens();
    return cast(int) screens_.length;
}

/// Ported from `Fl_Cocoa_Screen_Driver::screen_xywh()`.
void screenXYWH(out int X, out int Y, out int W, out int H, int n)
{
    initScreens();
    if (n < 0 || n >= screens_.length) n = 0;
    float s = scale0();
    X = cast(int)(screens_[n].x / s);
    Y = cast(int)(screens_[n].y / s);
    W = cast(int)(screens_[n].width / s);
    H = cast(int)(screens_[n].height / s);
}

/// Ported from `Fl_Cocoa_Screen_Driver::screen_work_area()`: the work
/// area of the nth screen (screen #0 has the menubar).
void screenWorkArea(out int X, out int Y, out int W, out int H, int n)
{
    initScreens();
    if (n < 0 || n >= screens_.length) n = 0;
    NSArray a = NSScreen.screens();
    if (n >= a.count()) n = 0;
    NSRect r = (cast(NSScreen) a.objectAtIndex(n)).visibleFrame();
    float s = scale0();
    X = cast(int)(cast(int) r.origin.x / s);
    Y = cast(int)((mainScreenHeight_ - cast(int)(r.origin.y + r.size.height)) / s);
    W = cast(int)(cast(int) r.size.width / s);
    H = cast(int)(cast(int) r.size.height / s);
}

/// Ported from `Fl_Cocoa_Screen_Driver::screen_dpi()`.
void screenDpi(out float h, out float v, int n)
{
    initScreens();
    h = v = 0;
    if (n >= 0 && n < screens_.length)
    {
        h = screens_[n].dpiH;
        v = screens_[n].dpiV;
    }
}

/// The screen containing the point `(x, y)`, in FLTK units
/// (`Fl_Screen_Driver::screen_num(int, int)`).
int screenNum(int x, int y)
{
    int count = screenCount();
    foreach (i; 0 .. count)
    {
        int sx, sy, sw, sh;
        screenXYWH(sx, sy, sw, sh, i);
        if (x >= sx && x < sx + sw && y >= sy && y < sy + sh) return i;
    }
    return 0;
}

/// Ported from `Fl_Cocoa_Screen_Driver::get_mouse()`: the mouse pointer
/// position in FLTK units, and its screen.
int getMouse(out int x, out int y)
{
    openDisplay();
    NSPoint pt = NSEvent.mouseLocation();
    float s = scale0();
    x = cast(int)(pt.x / s);
    y = cast(int)((mainScreenHeight_ - pt.y) / s);
    return screenNum(x, y);
}

// ---------------------------------------------------------------------
// The clipboard (Fl_Cocoa_Screen_Driver::copy()/paste())
// ---------------------------------------------------------------------

private NSInteger ownChangeCount_ = -1;

/// Ported from `clipboard_check()`: when another application changed
/// the pasteboard since we last wrote it, we no longer own the
/// clipboard, and the clipboard notify handlers run.
package(fl) void clipboardCheck()
{
    static NSInteger lastCount = -1;
    if (NSApp is null) return;
    NSInteger newCount = NSPasteboard.generalPasteboard().changeCount();
    if (ownChangeCount_ >= 0 && newCount != ownChangeCount_)
    {
        ownChangeCount_ = -1;
        clearSelectionOwnership(1);
    }
    if (newCount == lastCount) return;
    bool first = lastCount < 0;
    lastCount = newCount;
    if (!first) triggerClipboardNotify(1);
}

/// Ported from `Fl_Cocoa_Screen_Driver::copy()`: writes our clipboard
/// text to the general pasteboard. The selection (clipboard 0) stays in
/// this program, only X11 has one.
package(fl) void setSelectionOwner(int clipboard)
{
    if (!clipboard) return;
    openDisplay();
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    NSPasteboard clip = NSPasteboard.generalPasteboard();
    clip.clearContents();
    clip.setString(nsString(clipboardContents(1)), NSPasteboardTypeString);
    ownChangeCount_ = clip.changeCount();
    markSelectionOwned(1);
}

/// Ported from `get_plain_text_from_clipboard()`.
package(fl) string pasteText()
{
    openDisplay();
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    NSPasteboard clip = NSPasteboard.generalPasteboard();
    NSString found = clip.availableTypeFromArray(NSArray.arrayWithObject(NSPasteboardTypeString));
    if (found is null) return null;
    NSString s = clip.stringForType(NSPasteboardTypeString);
    if (s is null) return null;
    import std.array : replace;
    // turn all \r characters into \n (Fl_Screen_Driver::convert_crlf())
    return dString(s).replace("\r\n", "\n").replace("\r", "\n");
}

/// Ported from `get_image_from_clipboard()`, the TIFF case: an
/// `RGBImage`, or null.
package(fl) Object pasteImage()
{
    openDisplay();
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    NSPasteboard clip = NSPasteboard.generalPasteboard();
    NSData data = clip.dataForType(NSPasteboardTypeTIFF);
    if (data is null) return null;
    NSBitmapImageRep bitmap = NSBitmapImageRep.alloc().initWithData(data);
    if (bitmap is null) return null;
    scope (exit) bitmap.release();
    int bytesPerPixel = cast(int) bitmap.bitsPerPixel() / 8;
    int bpr = cast(int) bitmap.bytesPerRow();
    int hh = cast(int) bitmap.pixelsHigh();
    int ww = cast(int) bitmap.pixelsWide();
    if (bytesPerPixel < 1 || bytesPerPixel > 4 || bitmap.bitmapData() is null) return null;
    auto imagedata = bitmap.bitmapData()[0 .. bpr * hh].dup;
    return new RGBImage(imagedata, ww, hh, bytesPerPixel, bpr == ww * bytesPerPixel ? 0 : bpr);
}

/// Ported from `Fl_Cocoa_Screen_Driver::clipboard_contains()`.
package(fl) bool clipboardContains(string type)
{
    openDisplay();
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    NSString[2] types = [NSPasteboardTypeTIFF, NSPasteboardTypePDF];
    NSArray wanted = type == clipboardImage
        ? NSArray.arrayWithObjects(cast(const(NSObject)*) types.ptr, 2)
        : NSArray.arrayWithObject(NSPasteboardTypeString);
    return NSPasteboard.generalPasteboard().availableTypeFromArray(wanted) !is null;
}

/// The clipboard is checked when the application becomes active
/// (`applicationDidBecomeActive:`), whatever the handlers are.
package(fl) void clipboardNotifyChange()
{
}

// ---------------------------------------------------------------------
// Input methods (Fl_Cocoa_Screen_Driver::enable_im()/disable_im())
// ---------------------------------------------------------------------

// Force a "Roman" or "ASCII" keyboard, which both the Mozilla and
// Safari people seem to think implies turning off advanced IME stuff
// (see nsTSMManager::SyncKeyScript in Mozilla and enableSecureTextInput
// in Safari/Webcore). Should be good enough for us then...

/// 1 after `enableIm()`, 0 after `disableIm()`, -1 before either
/// (`im_enabled`).
private int imEnabled_ = -1;
/// The text input document whose input sources were set last
/// (`FLAppDelegate`'s `currentDoc` in FLTK).
private void* currentDoc_;

private enum uint kTSMDocumentEnabledInputSourcesPropertyTag = 0x656e6973; // 'enis', from Carbon/TextServices.h

private extern (C) nothrow @nogc
{
    alias TSMGetActiveDocumentType = void* function();
    alias TSMSetDocumentPropertyType = int function(void* doc, uint tag, uint size, void* value);
    alias TSMRemoveDocumentPropertyType = int function(void* doc, uint tag);
    alias TISCreateInputSourceListType = CFArrayRef function(CFDictionaryRef properties, ubyte includeAllInstalled);
}

// Carbon functions and definitions, found at run time
private __gshared TSMGetActiveDocumentType tsmGetActiveDocument_;
private __gshared TSMSetDocumentPropertyType tsmSetDocumentProperty_;
private __gshared TSMRemoveDocumentPropertyType tsmRemoveDocumentProperty_;
private __gshared TISCreateInputSourceListType tisCreateInputSourceList_;
/// The addresses of the `CFStringRef` constants, each an array of one.
private __gshared const(void*)* kTISTypeKeyboardLayout_;
private __gshared const(void*)* kTISPropertyInputSourceType_;

/// Ported from `Fl_Darwin_System_Driver::get_carbon_function()`.
private void* carbonFunction(string name)
{
    static void* carbon;
    static bool opened;
    if (!opened)
    {
        opened = true;
        carbon = dlopen("/System/Library/Frameworks/Carbon.framework/Carbon", RTLD_LAZY);
    }
    return carbon !is null ? dlsym(carbon, name.toStringz) : null;
}

/// Ported from `input_method_startup()`: whether the Carbon functions
/// were found.
private bool inputMethodStartup()
{
    static int retval = -1; // -1: not initialized, 0: not usable, 1: ready for use
    if (retval == -1)
    {
        openDisplay();
        // These symbols require 10.5. They are no longer visible in Apple doc.
        // They do exist in Carbon.framework --> HIToolbox.framework --> TextServices.h
        tsmGetActiveDocument_ = cast(TSMGetActiveDocumentType) carbonFunction("TSMGetActiveDocument");
        tsmSetDocumentProperty_ = cast(TSMSetDocumentPropertyType) carbonFunction("TSMSetDocumentProperty");
        tsmRemoveDocumentProperty_ = cast(TSMRemoveDocumentPropertyType) carbonFunction("TSMRemoveDocumentProperty");
        // These symbols are no longer visible in Apple doc.
        // They do exist in Carbon.framework --> HIToolbox.framework --> TextInputSources.h
        tisCreateInputSourceList_ = cast(TISCreateInputSourceListType) carbonFunction("TISCreateInputSourceList");
        kTISTypeKeyboardLayout_ = cast(const(void*)*) carbonFunction("kTISTypeKeyboardLayout");
        kTISPropertyInputSourceType_ = cast(const(void*)*) carbonFunction("kTISPropertyInputSourceType");
        retval = tsmGetActiveDocument_ && tsmSetDocumentProperty_ && tsmRemoveDocumentProperty_
            && tisCreateInputSourceList_ && kTISTypeKeyboardLayout_ && kTISPropertyInputSourceType_ ? 1 : 0;
    }
    return retval == 1;
}

/**
 * Ported from `-[FLAppDelegate applicationDidUpdate:]`: once
 * `enableIm()` or `disableIm()` was called, gives the active text input
 * document all input sources, or only the keyboard layouts (no input
 * methods), when that document changed.
 */
private void syncInputSources()
{
    if (imEnabled_ == -1) return;
    // It is extremely unclear when Cocoa decides to create/update
    // the input context, but debugging reveals that it is done
    // by NSApplication:updateWindows. So check if the input context
    // has shifted after each such run so that we can update our
    // input methods status.
    void* newDoc = tsmGetActiveDocument_();
    if (newDoc is currentDoc_) return;
    if (imEnabled_)
        tsmRemoveDocumentProperty_(newDoc, kTSMDocumentEnabledInputSourcesPropertyTag);
    else
    {
        // FLTK previously used TISCreateASCIICapableInputSourceList(),
        // which mostly hits the mark. But it excludes things like Greek
        // and Cyrillic keyboards. So let's be more explicit.
        CFDictionaryRef filter = CFDictionaryCreate(null, kTISPropertyInputSourceType_,
            kTISTypeKeyboardLayout_, 1, null, null);
        CFArrayRef inputSources = tisCreateInputSourceList_(filter, false);
        CFRelease(filter);
        tsmSetDocumentProperty_(newDoc, kTSMDocumentEnabledInputSourcesPropertyTag,
            cast(uint) CFArrayRef.sizeof, &inputSources);
        CFRelease(inputSources);
    }
    currentDoc_ = newDoc;
}

/// Ported from `Fl_Cocoa_Screen_Driver::enable_im()`.
package(fl) void enableIm()
{
    if (!inputMethodStartup()) return;
    imEnabled_ = 1;
    currentDoc_ = null;
    NSApp.updateWindows(); // triggers [FLAppDelegate applicationDidUpdate]
}

/// Ported from `Fl_Cocoa_Screen_Driver::disable_im()`.
package(fl) void disableIm()
{
    if (!inputMethodStartup()) return;
    imEnabled_ = 0;
    currentDoc_ = null;
    NSApp.updateWindows(); // triggers [FLAppDelegate applicationDidUpdate]
}

// ---------------------------------------------------------------------
// Drag and drop (FLView's dragging methods, Fl_Cocoa_Screen_Driver::dnd())
// ---------------------------------------------------------------------

/// The window under a drag, between `draggingEntered:` and the drop or
/// `draggingExited:` (`fl_dnd_target_window`).
private FlWindow dndTargetWindow_;
/// Set by `dnd(true)`: the drag can't be dropped on another program.
private bool dndLocalOnly_;

/// Ported from `-[FLView draggingEntered:]` and `draggingUpdated:`: sends
/// `event` (`Event.dndEnter` or `Event.dndDrag`) to the view's window;
/// returns whether a widget accepts the drag there.
private bool dragEnterOrUpdate(NSView view, Event event)
{
    auto nsw = cast(FLWindow) view.window();
    FlWindow target = nsw !is null ? nsw.w : null;
    if (target is null) return false;
    updateEventXY(nsw);
    dndTargetWindow_ = target;
    bool accepted = dispatch(event, target) != 0;
    breakMacEventLoop();
    // if the drag started in this program, AppKit runs it without
    // returning to the event loop: draw the drop indicator now
    flush();
    return accepted;
}

/**
 * Ported from `-[FLView performDragOperation:]`: sends `Event.dndRelease`
 * to the view's window, then, if a widget accepts the drop, `Event.paste`
 * to the widget below the mouse with the dropped text: the paths of
 * dropped files, one per line, or a text.
 */
private bool performDrop(NSView view, NSPasteboard pboard)
{
    auto nsw = cast(FLWindow) view.window();
    FlWindow target = nsw !is null ? nsw.w : null;
    scope (exit) breakMacEventLoop();
    if (target is null || !dispatch(Event.dndRelease, target)) return false;
    updateEventXY(nsw);
    string text;
    if (pboard.types().containsObject(NSPasteboardTypeFileURL))
    {
        auto paths = droppedFiles(pboard);
        foreach (i, path; paths) text ~= (i ? "\n" : "") ~ path;
    }
    else if (pboard.types().containsObject(NSPasteboardTypeString))
    {
        import std.array : replace;
        // turn all \r characters into \n (Fl_Screen_Driver::convert_crlf())
        text = dString(pboard.stringForType(NSPasteboardTypeString)).replace("\r\n", "\n").replace("\r", "\n");
    }
    else
        return false;
    setPendingPasteReceiver(belowmouse());
    deliverPaste(text);
    dndTargetWindow_ = null;
    return true;
}

/// The paths of the files dropped on `pboard`. FLTK reads them as
/// `NSURL` objects (`readObjectsForClasses:options:`); here each item's
/// file URL is read as a string.
private string[] droppedFiles(NSPasteboard pboard)
{
    string[] paths;
    NSArray items = pboard.pasteboardItems();
    foreach (i; 0 .. items.count())
    {
        auto item = cast(NSPasteboardItem) items.objectAtIndex(i);
        NSString address = item.stringForType(NSPasteboardTypeFileURL);
        if (address is null) continue;
        NSURL url = NSURL.URLWithString(address);
        if (url is null || !url.isFileURL()) continue;
        const(char)* p = url.fileSystemRepresentation();
        if (p !is null) paths ~= fromStringz(p).idup;
    }
    return paths;
}

/// Ported from `defaultDragImage()`: the image shown under the mouse
/// during a drag, the "Delivery truck" emoji (U+1F69A). FLTK's
/// `imageFromText()`, the dragged text as the image, isn't ported:
/// `Fl::dnd()` never asks for it.
private NSImage defaultDragImage(out int width, out int height)
{
    import fl.image_surface : ImageSurface, SurfaceDevice;
    import fl.enumerations : helvetica, black;

    width = 50;
    height = 40;
    auto off = new ImageSurface(width, height, 1);
    scope (exit) destroy(off);
    SurfaceDevice.pushCurrent(off);
    fldraw.fl_font(helvetica, 20);
    fldraw.fl_color(black);
    fldraw.fl_draw("\U0001F69A", 1, 16);
    SurfaceDevice.popCurrent();
    CGImageRef cgimg = CGBitmapContextCreateImage(off.offscreen());
    if (!cgimg) return null;
    scope (exit) CGImageRelease(cgimg);
    auto image = NSImage.alloc().initWithCGImage(cgimg, NSMakeSize(width, height));
    image.autorelease();
    return image;
}

/**
 * Ported from `Fl_Cocoa_Screen_Driver::dnd()`: starts dragging the
 * selection (what `copy(..., 0)` put there) from the widget that has the
 * mouse button down. Unlike on Linux and Windows, it returns at once, as
 * FLTK's does: AppKit then runs the drag within the next event wait,
 * which returns once the drag ends, and the widget gets `Event.release`
 * (`draggingSession:endedAtPoint:operation:`). With `localOnly`, only
 * this program's windows accept the drop.
 */
package(fl) int dnd(bool localOnly)
{
    Widget w = pushed();
    if (w is null) return 0;
    FLWindow xid = xidOf(w.topWindow());
    if (xid is null) return 0;
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    auto myview = cast(FLView) xid.contentView();
    NSEvent theEvent = NSApp.currentEvent();
    if (myview is null || theEvent is null) return 0;
    dndLocalOnly_ = localOnly;

    int width, height;
    NSImage image = defaultDragImage(width, height);

    NSPoint pt = theEvent.locationInWindow();
    pt.x -= width / 2;
    pt.y -= height / 2;
    auto pbItem = NSPasteboardItem.alloc().init();
    pbItem.autorelease();
    pbItem.setString(nsString(clipboardContents(0)), NSPasteboardTypeString);
    auto dragItem = NSDraggingItem.alloc().initWithPasteboardWriter(pbItem);
    dragItem.autorelease();
    dragItem.setDraggingFrame(NSRect(pt, NSSize(width, height)), image);
    myview.beginDraggingSessionWithItems(NSArray.arrayWithObject(dragItem), theEvent, myview);
    return 1;
}
