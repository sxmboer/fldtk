/*
 * Printing on macOS: `Printer`, which `fl.printer` picks on macOS, and
 * `QuartzPagedDevice`, its page handling, which
 * `fl.pdf_file_surface.PdfFileSurface` shares. Ported from FLTK 1.5.0's
 * `src/drivers/Cocoa/Fl_Cocoa_Printer_Driver.mm`
 * (`Fl_Cocoa_Printer_Driver`), keeping its names and order, and from
 * `fl_print_or_copy_window()` (`src/print_button.cxx`), which the
 * application menu's "Print Front Window" item runs.
 *
 * As in FLTK, `beginJob()` shows the system's print panel, as a sheet on
 * the front window when there is one, and each page is drawn by a
 * `QuartzPrinterGraphicsDriver` into the CoreGraphics context of a
 * printing session (`PMPrintSession`), whose matrix maps points
 * (1/72 inch), origin at the top left corner of the printable area.
 * `scale()`, `origin()` and `rotate()` change that matrix.
 *
 * Differences from FLTK:
 *  - While a page is current, `fl.core.currentScale()` is 1, as it is on
 *    Windows (`fl.printer_win32`): `fl.draw`'s scaled computations then
 *    agree with the page's units instead of the screen's.
 *  - The page methods do nothing outside a job (FLTK's would message a
 *    null context), and `endJob()` does nothing when no job is open.
 *  - FLTK's `print_panel_delegate` is defined in `fl.platform_macos`,
 *    which holds all of fldtk's Objective-C classes (LDC 1.43 crashes
 *    compiling two modules that define some), and made with its
 *    `newPrintPanelDelegate()`.
 *  - Printing a window with its title bar prints the window only: fldtk
 *    doesn't capture title bars on macOS (`Window.decoratedH()` is
 *    `h()`).
 */
module fl.printer_macos;

version (OSX):

import std.math : PI;
import std.format : format;

import fl.cocoa;
import fl.quartz;
import fl.quartz_graphics_driver : QuartzGraphicsDriver, QuartzPrinterGraphicsDriver;
import fl.paged_device : PagedDevice;
import fl.image_surface : SurfaceDevice;
import fl.window : Window;
import fl.enumerations : lineSolid;
import fldraw = fl.draw;
static import fl.core;
static import fl.platform_macos;

/// The application menu's "Print Front Window" item prints through this
/// module (see `fl.platform_macos.printOrCopyWindow_`).
shared static this()
{
    fl.platform_macos.printOrCopyWindow_ = &printOrCopyWindow;
}

/**
 * Ported from `Fl_Cocoa_Printer_Driver`'s page handling: drawing into
 * the pages of a printing session. `Printer` and, on macOS,
 * `fl.pdf_file_surface.PdfFileSurface` start the session; this class
 * has no public constructor.
 */
class QuartzPagedDevice : PagedDevice
{
    protected float scaleX_ = 1;
    protected float scaleY_ = 1;
    protected float angle_ = 0; // rotation angle in radians
    protected PMPrintSession printSession_;
    protected PMPageFormat pageFormat_;
    protected PMPrintSettings printSettings_;
    /// The screen's drawing scale while a page is current, restored by
    /// `doEndCurrent()`.
    private float screenScale_ = 1;

    protected this(QuartzGraphicsDriver driver)
    {
        super(driver);
        xOffset_ = 0;
        yOffset_ = 0;
    }

    private QuartzGraphicsDriver quartzDriver() { return cast(QuartzGraphicsDriver) driver(); }
    private CGContextRef gc() { return quartzDriver().gc(); }

    /// Takes the session, settings and page format of `info` and starts
    /// the document: the end of `begin_job()`. Returns 0, or 2 with
    /// `errMessage` set.
    protected final int beginSession(NSPrintInfo info, out string errMessage)
    {
        printSession_ = cast(PMPrintSession) info.PMPrintSession();  //from 10.5
        pageFormat_ = cast(PMPageFormat) info.PMPageFormat();        //from 10.5
        printSettings_ = cast(PMPrintSettings) info.PMPrintSettings(); //from 10.5
        return beginSessionDocument(errMessage);
    }

    /// `PMSessionBeginCGDocumentNoDialog()` on the session taken.
    protected final int beginSessionDocument(out string errMessage)
    {
        OSStatus status = PMSessionBeginCGDocumentNoDialog(printSession_, printSettings_, pageFormat_); //from 10.4
        if (status != noErr)
        {
            errMessage = statusMessage(status);
            printSession_ = null;
            return 2;
        }
        yOffset_ = xOffset_ = 0;
        return 0;
    }

    /// The description of a printing system error.
    protected static string statusMessage(OSStatus status)
    {
        NSError nserr = NSError.errorWithDomain(NSCocoaErrorDomain, status, null);
        NSString s = nserr.localizedDescription();
        return s !is null ? fl.platform_macos.dString(s) : format("Error %d", status);
    }

    override void margins(out int left, out int top, out int right, out int bottom)
    {
        if (pageFormat_ is null) return;
        PMPaper paper;
        PMGetPageFormatPaper(pageFormat_, &paper);
        PMOrientation orientation;
        PMGetOrientation(pageFormat_, &orientation);
        PMPaperMargins margins;
        PMPaperGetMargins(paper, &margins);
        if (orientation == kPMPortrait)
        {
            left = cast(int)(margins.left / scaleX_ + 0.5);
            top = cast(int)(margins.top / scaleY_ + 0.5);
            right = cast(int)(margins.right / scaleX_ + 0.5);
            bottom = cast(int)(margins.bottom / scaleY_ + 0.5);
        }
        else
        {
            left = cast(int)(margins.top / scaleX_ + 0.5);
            top = cast(int)(margins.left / scaleY_ + 0.5);
            right = cast(int)(margins.bottom / scaleX_ + 0.5);
            bottom = cast(int)(margins.right / scaleY_ + 0.5);
        }
    }

    /// Returns 0 if OK.
    override int printableRect(out int w, out int h) const
    {
        if (pageFormat_ is null) return 1;
        PMRect pmRect;
        OSStatus status = PMGetAdjustedPageRect(cast(PMPageFormat) pageFormat_, &pmRect);
        if (status != noErr) return 1;

        int x = cast(int) pmRect.left;
        int y = cast(int) pmRect.top;
        w = cast(int)(cast(int)(pmRect.right - x) / scaleX_ + 1);
        h = cast(int)(cast(int)(pmRect.bottom - y) / scaleY_ + 1);
        return 0;
    }

    override void origin(int x, int y)
    {
        xOffset_ = x;
        yOffset_ = y;
        CGContextRef gc = gc();
        if (!gc) return;
        CGContextRestoreGState(gc);
        CGContextRestoreGState(gc);
        CGContextSaveGState(gc);
        CGContextScaleCTM(gc, scaleX_, scaleY_);
        CGContextTranslateCTM(gc, x, y);
        CGContextRotateCTM(gc, angle_);
        CGContextSaveGState(gc);
    }

    override void scale(float scaleX, float scaleY = 0)
    {
        if (scaleY == 0) scaleY = scaleX;
        scaleX_ = scaleX;
        scaleY_ = scaleY;
        xOffset_ = yOffset_ = 0;
        CGContextRef gc = gc();
        if (!gc) return;
        CGContextRestoreGState(gc);
        CGContextRestoreGState(gc);
        CGContextSaveGState(gc);
        CGContextScaleCTM(gc, scaleX_, scaleY_);
        CGContextRotateCTM(gc, angle_);
        CGContextSaveGState(gc);
    }

    override void rotate(float rotAngle)
    {
        angle_ = -rotAngle * PI / 180.0;
        CGContextRef gc = gc();
        if (!gc) return;
        CGContextRestoreGState(gc);
        CGContextRestoreGState(gc);
        CGContextSaveGState(gc);
        CGContextScaleCTM(gc, scaleX_, scaleY_);
        CGContextTranslateCTM(gc, xOffset_, yOffset_);
        CGContextRotateCTM(gc, angle_);
        CGContextSaveGState(gc);
    }

    protected override void translate(int x, int y)
    {
        CGContextRef gc = gc();
        if (!gc) return;
        CGContextSaveGState(gc);
        CGContextTranslateCTM(gc, x, y);
        CGContextSaveGState(gc);
    }

    protected override void untranslate()
    {
        CGContextRef gc = gc();
        if (!gc) return;
        CGContextRestoreGState(gc);
        CGContextRestoreGState(gc);
    }

    /// Starts a page and makes this surface the current drawing surface,
    /// with the origin at the top left corner of the printable area, no
    /// scaling and no rotation. Returns 0 if OK.
    override int beginPage()
    {
        if (printSession_ is null) return 1;
        OSStatus status = PMSessionBeginPageNoDialog(printSession_, pageFormat_, null);
        CGContextRef gc;
        if (status == noErr) status = PMSessionGetCGGraphicsContext(printSession_, &gc); // 10.4
        if (status != noErr || gc is null) return 1;
        quartzDriver().gc(gc);
        SurfaceDevice.pushCurrent(this);
        PMRect pmRect;
        float winScaleX, winScaleY;

        PMPaper paper;
        PMGetPageFormatPaper(pageFormat_, &paper);
        PMPaperMargins margins;
        PMPaperGetMargins(paper, &margins);
        PMOrientation orientation;
        PMGetOrientation(pageFormat_, &orientation);

        status = PMGetAdjustedPageRect(pageFormat_, &pmRect);
        double h = pmRect.bottom - pmRect.top;
        xOffset_ = 0;
        yOffset_ = 0;
        angle_ = 0;
        scaleX_ = scaleY_ = 1;
        winScaleX = winScaleY = 1;
        if (orientation == kPMPortrait)
            CGContextTranslateCTM(gc, margins.left, margins.bottom + h);
        else
            CGContextTranslateCTM(gc, margins.top, margins.right + h);
        CGContextScaleCTM(gc, winScaleX, -winScaleY);
        quartzDriver().restoreLineStyle();
        CGContextSetShouldAntialias(gc, false);
        CGContextSaveGState(gc);
        CGContextSaveGState(gc);
        fldraw.lineStyle(lineSolid);
        fldraw.resetClipStack(); // fl_clip_region(0)
        return status != noErr;
    }

    /// Makes the page the drawing target, at one unit per point.
    protected override void doSetCurrent()
    {
        screenScale_ = fl.core.currentScale();
        fl.core.currentScale(1);
    }

    protected override void doEndCurrent()
    {
        fl.core.currentScale(screenScale_);
    }

    /// Ends the page and stops this surface from being the current
    /// drawing surface. Returns 0 if OK.
    override int endPage()
    {
        CGContextRef gc = gc();
        if (printSession_ is null || !gc) return 1;
        CGContextFlush(gc);
        CGContextRestoreGState(gc);
        CGContextRestoreGState(gc);
        OSStatus status = PMSessionEndPageNoDialog(printSession_);
        quartzDriver().gc(null);
        SurfaceDevice.popCurrent();
        return status != noErr;
    }

    /// Ends the document. Shows an alert if the printing system reported
    /// an error.
    override void endJob()
    {
        if (printSession_ is null) return;
        OSStatus status = PMSessionError(printSession_);
        if (status != noErr)
        {
            import fl.ask : alert;
            alert(format("PM Session error %d", status));
        }
        PMSessionEndDocumentNoDialog(printSession_);
        printSession_ = null;
        Window w = fl.core.firstWindow();
        if (w !is null) w.show();
    }
}

/**
 * Ported from `Fl_Printer` on macOS (`Fl_Cocoa_Printer_Driver`): prints
 * through the system's print panel. See `fl.printer_posix.Printer` for
 * the usage, the same on every platform.
 */
class Printer : QuartzPagedDevice
{
    /// The texts of FLTK's own print dialog (`fl.printer_posix`), kept so
    /// that programs setting them build on macOS, whose print panel is
    /// the system's.
    static string dialogTitle = "Print";
    static string dialogPrinter = "Printer:"; /// ditto
    static string dialogRange = "Print Range"; /// ditto
    static string dialogCopies = "Copies"; /// ditto
    static string dialogAll = "All"; /// ditto
    static string dialogPages = "Pages"; /// ditto
    static string dialogFrom = "From:"; /// ditto
    static string dialogTo = "To:"; /// ditto
    static string dialogProperties = "Properties..."; /// ditto
    static string dialogCopyNo = "# Copies:"; /// ditto
    static string dialogPrintButton = "Print"; /// ditto
    static string dialogCancelButton = "Cancel"; /// ditto
    static string dialogPrintToFile = "Print To File"; /// ditto
    static string propertyTitle = "Printer Properties"; /// ditto
    static string propertyPagesize = "Page Size:"; /// ditto
    static string propertyMode = "Output Mode:"; /// ditto
    static string propertyUse = "Use"; /// ditto
    static string propertySave = "Save"; /// ditto
    static string propertyCancel = "Cancel"; /// ditto

    this()
    {
        super(new QuartzPrinterGraphicsDriver);
    }

    /// `beginJob()` when the page range isn't wanted.
    int beginJob(int pageCount, out string errMessage)
    {
        int fromPage, toPage;
        return beginJob(pageCount, fromPage, toPage, errMessage);
    }

    /**
     * Shows the print panel, then starts printing. Printing uses a Quartz
     * graphics context.
     * Returns: 0 if OK, 1 if the user cancelled, 2 on error (with
     * `errMessage` set).
     */
    override int beginJob(int pageCount, out int fromPage, out int toPage, out string errMessage)
    {
        fl.platform_macos.openDisplay();
        fl.platform_macos.releaseContext();
        NSPrintInfo info = NSPrintInfo.sharedPrintInfo();
        NSPrintPanel panel = NSPrintPanel.printPanel();
        //from 10.5
        panel.setOptions(NSPrintPanelShowsCopies | NSPrintPanelShowsPageRange
            | NSPrintPanelShowsPageSetupAccessory | NSPrintPanelShowsOrientation | NSPrintPanelShowsPaperSize);
        NSInteger retval = -1;
        Window top = fl.core.firstWindow();
        NSWindow main = top !is null ? fl.platform_macos.xidOf(top.topWindow()) : null;
        if (main !is null)
        {
            NSObject delegate_ = fl.platform_macos.newPrintPanelDelegate();
            panel.beginSheetWithPrintInfo(info, main, delegate_,
                sel_registerName("printPanelDidEnd:returnCode:contextInfo:"), &retval);
            while (retval < 0) fl.core.wait(100);
            delegate_.release();
            main.makeKeyAndOrderFront(null);
        }
        else
            retval = panel.runModalWithPrintInfo(info); //from 10.5
        if (retval != NSModalResponseOK) return 1;
        printSession_ = cast(PMPrintSession) info.PMPrintSession();  //from 10.5
        pageFormat_ = cast(PMPageFormat) info.PMPageFormat();        //from 10.5
        printSettings_ = cast(PMPrintSettings) info.PMPrintSettings(); //from 10.5
        uint from32, to32;
        PMGetFirstPage(printSettings_, &from32);
        fromPage = cast(int) from32;
        PMGetLastPage(printSettings_, &to32);
        toPage = cast(int) to32;
        if (toPage > pageCount && pageCount > 0) toPage = pageCount;
        return beginSessionDocument(errMessage);
    }
}

/**
 * Ported from `fl_print_or_copy_window()`: prints `win` (`mode` 1),
 * scaled down to fit the page if needed and centered, or copies it to
 * the clipboard (another `mode`). `grabDecoration` includes the title
 * bar. Returns 1 if printing was cancelled or failed, 0 otherwise.
 */
package(fl) int printOrCopyWindow(Window win, bool grabDecoration, int mode)
{
    if (win is null) return 0;

    int ww = grabDecoration ? win.decoratedW() : win.w();
    int wh = grabDecoration ? win.decoratedH() : win.h();

    if (mode == 1) // print window
    {
        auto printer = new Printer();
        int w, h;
        string errMessage;
        if (printer.beginJob(1, errMessage)) // fail or cancel
            return 1;
        if (printer.beginPage()) // fail or cancel
            return 1;
        printer.printableRect(w, h);
        // scale the printer device so that the window fits on the page
        float scale = 1;
        if (ww > w || wh > h)
        {
            scale = cast(float) w / ww;
            if (cast(float) h / wh < scale)
                scale = cast(float) h / wh;
            printer.scale(scale, scale);
            printer.printableRect(w, h);
        }
        printer.origin(w / 2, h / 2);
        if (grabDecoration) printer.drawDecoratedWindow(win, -ww / 2, -wh / 2);
        else printer.draw(win, -ww / 2, -wh / 2);
        printer.endPage();
        printer.endJob();
    }
    else // copy window to clipboard
    {
        import fl.widget_surface : CopySurface;

        auto surf = new CopySurface(ww, wh);
        if (grabDecoration)
            surf.drawDecoratedWindow(win); // draw the window content
        else
            surf.draw(win); // draw the window content
        destroy(surf); // put the window on the clipboard
    }
    return 0;
}
