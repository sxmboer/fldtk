// macOS backend check: printing and PDF output through Quartz (Printer,
// PdfFileSurface, CopySurface, the application menu's Print Front Window
// items). Prints PASS or FAIL for each step:
//   PdfFileSurface.beginDocument() writes a two-page A4 landscape PDF,
//   which is read back with CoreGraphics (page count, page size) and
//   rendered: a red rectangle, a line, text and an image are where they
//   were drawn, and page 2's rotate(90) turned a bar upwards; scale()
//   changes printableRect(); a Printer draws its pages into a printing
//   session saving to a PDF file (set up by a subclass, so that nothing
//   reaches a printer); Printer.beginJob() and PdfFileSurface.beginJob()
//   show their panels as sheets on the window, and return 1 when the
//   sheet is cancelled (ended through AppKit, not typed);
//   PdfFileSurface.beginJob() returns 1 with no window; a CopySurface
//   puts a PDF and a TIFF (at twice the size) on the clipboard; the
//   application menu has the Print Front Window items, the toggle renames
//   the print item, and the print item shows the print panel.
//
// It replaces the clipboard with an image, and writes and removes files
// in /tmp/fldtk_print_check. No permission needed.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/printing.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_printing && build/check_printing
import std.file : exists, mkdirRecurse, rmdirRecurse, read;
import std.format : format;
import std.stdio;
import std.string : fromStringz, toStringz;
import std.algorithm.searching : canFind;

import fl;
import fl.cocoa;
import fl.quartz;
import fl.printer_macos : QuartzPagedDevice;

enum dir = "/tmp/fldtk_print_check";

extern (C) nothrow @nogc
{
    struct CGPDFDocument;
    struct CGPDFPage;
    CGPDFDocument* CGPDFDocumentCreateWithURL(const(void)* url);
    size_t CGPDFDocumentGetNumberOfPages(CGPDFDocument* document);
    CGPDFPage* CGPDFDocumentGetPage(CGPDFDocument* document, size_t pageNumber);
    CGRect CGPDFPageGetBoxRect(CGPDFPage* page, int box);
    void CGContextDrawPDFPage(CGContextRef c, CGPDFPage* page);
    void CGPDFDocumentRelease(CGPDFDocument* document);
    OSStatus PMSessionSetDestination(PMPrintSession session, PMPrintSettings settings, ushort destType,
        CFStringRef destFormat, const(void)* destLocation);
    const(char)* object_getClassName(const(void)* obj);
}
enum kCGPDFMediaBox = 0;
enum ushort kPMDestinationFile = 2;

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

NSString ns(string s) { return NSString.stringWithUTF8String(s.toStringz); }

string str(NSString s)
{
    if (s is null) return null;
    auto p = s.UTF8String();
    return p is null ? null : fromStringz(p).idup;
}

/// A PDF document read back, and its pages rendered at one pixel per point.
struct Pdf
{
    CGPDFDocument* doc;
    size_t pages;

    this(string path)
    {
        doc = CGPDFDocumentCreateWithURL(cast(void*) NSURL.fileURLWithPath(ns(path)));
        pages = doc ? CGPDFDocumentGetNumberOfPages(doc) : 0;
    }

    CGRect mediaBox(size_t page) { return CGPDFPageGetBoxRect(CGPDFDocumentGetPage(doc, page), kCGPDFMediaBox); }

    /// Page `page` rendered on white; row 0 is the top of the page.
    Rendered render(size_t page)
    {
        CGRect box = mediaBox(page);
        Rendered r;
        r.w = cast(int) box.size.width;
        r.h = cast(int) box.size.height;
        r.pixels = new ubyte[r.w * r.h * 4];
        auto cs = CGColorSpaceCreateDeviceRGB();
        auto ctx = CGBitmapContextCreate(r.pixels.ptr, r.w, r.h, 8, r.w * 4, cs, kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(cs);
        CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
        CGContextFillRect(ctx, CGRectMake(0, 0, r.w, r.h));
        CGContextDrawPDFPage(ctx, CGPDFDocumentGetPage(doc, page));
        CGContextRelease(ctx);
        return r;
    }

    ~this() { if (doc) CGPDFDocumentRelease(doc); }
}

struct Rendered
{
    int w, h;
    ubyte[] pixels;

    ubyte[3] at(int x, int y) const
    {
        if (x < 0 || y < 0 || x >= w || y >= h) return [0, 0, 0];
        size_t i = (cast(size_t) y * w + x) * 4;
        return [pixels[i], pixels[i + 1], pixels[i + 2]];
    }

    bool red(int x, int y) const { auto p = at(x, y); return p[0] > 200 && p[1] < 60 && p[2] < 60; }
    bool blue(int x, int y) const { auto p = at(x, y); return p[2] > 200 && p[0] < 60 && p[1] < 60; }

    /// How many pixels darker than `level` are in (x, y, w, h).
    int dark(int x0, int y0, int ww, int hh, int level = 100) const
    {
        int n;
        foreach (y; y0 .. y0 + hh)
            foreach (x; x0 .. x0 + ww)
            {
                auto p = at(x, y);
                if (p[0] < level && p[1] < level && p[2] < level) n++;
            }
        return n;
    }
}

/// Draws the test page: the content checked by `checkPage1()`.
void drawPage1()
{
    fl_color(red);
    fl_rectf(10, 10, 100, 50);
    fl_color(black);
    fl_line(10, 100, 210, 100);
    fl_font(helvetica, 24);
    fl_draw("Hello PDF", 10, 150);
    static ubyte[20 * 20 * 3] bluePixels;
    foreach (i; 0 .. 20 * 20) bluePixels[i * 3 .. i * 3 + 3] = [0, 0, 255];
    auto img = new RGBImage(bluePixels[], 20, 20, 3);
    img.draw(300, 10);
}

/// Checks page 1 of `pdf`, drawn by `drawPage1()` with the origin `left`,
/// `top` points from the page's top left corner.
void checkPage1(string who, ref Pdf pdf, int left, int top)
{
    auto r = pdf.render(1);
    check(who ~ ": the red rectangle is where it was drawn", r.red(left + 60, top + 35) && !r.red(left + 120, top + 35),
        format("margins %s,%s, pixel %s", left, top, r.at(left + 60, top + 35)));
    // a line one point wide on a point boundary: two rows of half-covered pixels
    int lineDark = r.dark(left + 20, top + 98, 180, 5, 200);
    check(who ~ ": the line is drawn", lineDark >= 180, format("%s dark pixels", lineDark));
    int textDark = r.dark(left + 10, top + 128, 130, 25);
    check(who ~ ": the text is drawn", textDark > 100, format("%s dark pixels", textDark));
    check(who ~ ": the image is drawn", r.blue(left + 310, top + 20), format("pixel %s", r.at(left + 310, top + 20)));
}

/// A Printer whose session saves to a PDF file, without the print panel.
class FilePrinter : Printer
{
    int beginFile(string path, out string err)
    {
        NSPrintInfo info = NSPrintInfo.sharedPrintInfo();
        auto session = cast(PMPrintSession) info.PMPrintSession();
        auto settings = cast(PMPrintSettings) info.PMPrintSettings();
        auto pdfFormat = CFStringCreateWithCString(null, "application/pdf", kCFStringEncodingUTF8);
        OSStatus status = PMSessionSetDestination(session, settings, kPMDestinationFile, pdfFormat,
            cast(void*) NSURL.fileURLWithPath(ns(path)));
        CFRelease(pdfFormat);
        if (status != noErr)
        {
            err = format("PMSessionSetDestination: %s", status);
            return 2;
        }
        return beginSession(info, err);
    }
}

/// Runs `show`, which shows a sheet on `win`; once the sheet is up, records
/// its class and ends it with Cancel. Returns `show`'s result.
int cancelSheet(Window win, string what, int delegate() show)
{
    // osId() is the window number
    NSWindow main = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) win.osId());
    if (main is null)
    {
        check(what ~ ": the window is found, to show the sheet on", false);
        return -1;
    }
    string sheetClass;
    bool stuck;
    int tries;
    bool done;
    void poll()
    {
        if (done) return;
        NSWindow sheet = main.attachedSheet();
        if (sheet is null)
        {
            fl.core.addTimeout(0.2, &poll);
            return;
        }
        sheetClass = fromStringz(object_getClassName(cast(void*) sheet)).idup;
        // ends the sheet with Cancel, again every half second while it is up
        // (a panel still loading its remote view may ignore the first try);
        // after 8 seconds, types Escape
        void end()
        {
            if (main.attachedSheet() is null || cast(void*) main.attachedSheet() !is cast(void*) sheet) return;
            tries++;
            if (tries > 16)
            {
                stuck = true;
                import std.process : execute;
                execute(["osascript", "-e", `tell application "System Events" to key code 53`]);
                return;
            }
            main.endSheet(sheet, NSModalResponseCancel);
            fl.core.addTimeout(0.5, &end);
        }
        fl.core.addTimeout(0.5, &end);
    }
    fl.core.addTimeout(1.0, &poll);
    int r = show();
    done = true;
    check(what ~ " shows as a sheet on the window", sheetClass.length > 0,
        format("%s, ended after %s tries", sheetClass, tries));
    if (stuck) check(what ~ ": ending the sheet ended the panel (it needed Escape)", false);
    settle(0.5);
    return r;
}

void main()
{
    if (exists(dir)) rmdirRecurse(dir);
    mkdirRecurse(dir);
    scope (exit) rmdirRecurse(dir);

    // -- PdfFileSurface.beginDocument() ----------------------------------------
    {
        string path = dir ~ "/doc.pdf";
        auto pdf = new PdfFileSurface();
        string err;
        int r = pdf.beginDocument(path, a4, landscape, err);
        check("PdfFileSurface.beginDocument() starts a document", r == 0, err);
        check("pdfFilename() is the path", pdf.pdfFilename() == path, pdf.pdfFilename());
        int w, h, w2, h2;
        pdf.printableRect(w, h);
        pdf.scale(0.5);
        pdf.printableRect(w2, h2);
        check("scale(0.5) doubles printableRect()", w2 >= 2 * w - 2 && w2 <= 2 * w + 2 && h2 >= 2 * h - 2 && h2 <= 2 * h + 2,
            format("%sx%s, then %sx%s", w, h, w2, h2));
        pdf.scale(1);
        int left, top, right, bottom;

        check("beginPage() starts page 1", pdf.beginPage() == 0);
        pdf.margins(left, top, right, bottom);
        check("the page's scale is 1 (currentScale())", fl.core.currentScale() == 1, format("%s", fl.core.currentScale()));
        drawPage1();
        check("endPage() ends page 1", pdf.endPage() == 0);

        check("beginPage() starts page 2", pdf.beginPage() == 0);
        pdf.printableRect(w, h);
        pdf.origin(w / 2, h / 2);
        pdf.rotate(90);
        fl_color(red);
        fl_rectf(20, -5, 100, 10); // pointing right before rotation
        check("endPage() ends page 2", pdf.endPage() == 0);
        pdf.endJob();

        check("the document is written", exists(path) && (cast(const(char)[]) read(path))[0 .. 5] == "%PDF-");
        auto doc = Pdf(path);
        check("the document has two pages", doc.pages == 2, format("%s", doc.pages));
        if (doc.pages >= 1)
        {
            auto box = doc.mediaBox(1);
            check("the page is A4 landscape (842 x 595 points)",
                cast(int) box.size.width == 842 && cast(int) box.size.height == 595,
                format("%s x %s", box.size.width, box.size.height));
            checkPage1("PdfFileSurface", doc, left, top);
        }
        if (doc.pages >= 2)
        {
            auto p2 = doc.render(2);
            int cx = left + w / 2, cy = top + h / 2;
            check("rotate(90) turns drawing counter-clockwise", p2.red(cx, cy - 70) && !p2.red(cx + 70, cy),
                format("above %s, right %s", p2.at(cx, cy - 70), p2.at(cx + 70, cy)));
        }
        check("beginPage() fails once the document is closed", pdf.beginPage() == 1);
    }

    // -- a Printer's pages ------------------------------------------------------
    {
        string path = dir ~ "/printer.pdf";
        auto printer = new FilePrinter();
        string err;
        int r = printer.beginFile(path, err);
        check("a Printer starts a session saving to a file", r == 0, err);
        if (r == 0)
        {
            check("Printer.beginPage() starts a page", printer.beginPage() == 0);
            int left, top, right, bottom;
            printer.margins(left, top, right, bottom);
            drawPage1();
            check("Printer.endPage() ends the page", printer.endPage() == 0);
            printer.endJob();
            auto doc = Pdf(path);
            check("the printed document has one page", doc.pages == 1, format("%s", doc.pages));
            if (doc.pages == 1) checkPage1("Printer", doc, left, top);
        }
    }

    // -- the panels -----------------------------------------------------------
    auto win = new Window(200, 200, 300, 200, "printing check");
    auto box = new Box(0, 0, 100, 100);
    box.box(Boxtype.flatBox);
    box.color(red);
    win.end();
    win.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(1);

    {
        auto printer = new Printer();
        int from, to;
        string err;
        int r = cancelSheet(win, "Printer.beginJob()'s print panel", () => printer.beginJob(3, from, to, err));
        check("Printer.beginJob() returns 1 when cancelled", r == 1, format("%s %s", r, err));
    }
    {
        auto pdf = new PdfFileSurface();
        int r = cancelSheet(win, "PdfFileSurface.beginJob()'s PDF panel", () => pdf.beginJob("doc.pdf"));
        check("PdfFileSurface.beginJob() returns 1 when cancelled", r == 1, format("%s", r));
    }

    // -- the application menu ----------------------------------------------------
    {
        NSMenu appMenu = NSApplication.sharedApplication().mainMenu().itemAtIndex(0).submenu();
        NSInteger printIndex = -1, toggleIndex = -1;
        foreach (i; 0 .. appMenu.numberOfItems())
        {
            string t = str(appMenu.itemAtIndex(i).title());
            if (t == MacAppMenu.print) printIndex = i;
            if (t == MacAppMenu.toggleTitlebarPrint) toggleIndex = i;
        }
        check("the application menu has the Print Front Window items", printIndex >= 0 && toggleIndex == printIndex + 1,
            format("%s, %s", printIndex, toggleIndex));
        if (printIndex >= 0 && toggleIndex >= 0)
        {
            NSMenuItem toggle = appMenu.itemAtIndex(toggleIndex);
            check("the toggle starts on", toggle.state() == NSControlStateValueOn);
            appMenu.performActionForItemAtIndex(toggleIndex);
            string t = str(appMenu.itemAtIndex(printIndex).title());
            check("the toggle renames the print item and turns off", t == MacAppMenu.printNoTitlebar
                && toggle.state() == NSControlStateValueOff, t);
            appMenu.performActionForItemAtIndex(toggleIndex);
            t = str(appMenu.itemAtIndex(printIndex).title());
            check("toggling again renames it back", t == MacAppMenu.print && toggle.state() == NSControlStateValueOn, t);
            cancelSheet(win, "the Print Front Window item's print panel", () {
                appMenu.performActionForItemAtIndex(printIndex);
                return 0;
            });
        }
    }

    // -- CopySurface -------------------------------------------------------------
    {
        auto surf = new CopySurface(win.w(), win.h());
        surf.draw(win);
        destroy(surf);
        NSPasteboard pb = NSPasteboard.generalPasteboard();
        NSData pdfData = pb.dataForType(NSPasteboardTypePDF);
        NSData tiff = pb.dataForType(NSPasteboardTypeTIFF);
        check("CopySurface puts a PDF on the clipboard", pdfData !is null && pdfData.length() > 5
            && (cast(const(char)*) pdfData.bytes())[0 .. 5] == "%PDF-");
        check("CopySurface puts a TIFF on the clipboard", tiff !is null);
        if (tiff !is null)
        {
            auto rep = NSBitmapImageRep.alloc().initWithData(tiff);
            check("the TIFF is twice the window's size", rep.pixelsWide() == 2 * win.w() && rep.pixelsHigh() == 2 * win.h(),
                format("%s x %s", rep.pixelsWide(), rep.pixelsHigh()));
            ubyte* p = rep.bitmapData();
            NSInteger bpr = rep.bytesPerRow(), spp = rep.samplesPerPixel();
            ubyte[] at(int x, int y) { auto q = p + y * bpr + x * spp; return q[0 .. 3]; }
            auto inBox = at(100, 100), outside = at(400, 300);
            check("the TIFF shows the red box", inBox[0] > 200 && inBox[1] < 60 && inBox[2] < 60
                && !(outside[0] > 200 && outside[1] < 60), format("%s, outside %s", inBox, outside));
            rep.release();
        }
    }

    // -- PdfFileSurface.beginJob() without a window ---------------------------------
    win.hide();
    settle(0.3);
    {
        auto pdf = new PdfFileSurface();
        check("PdfFileSurface.beginJob() returns 1 with no window", pdf.beginJob("doc.pdf") == 1);
    }

    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
