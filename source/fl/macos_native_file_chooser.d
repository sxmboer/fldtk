/*
 * The macOS file chooser: `NSOpenPanel` and `NSSavePanel`, which
 * `fl.native_file_chooser.NativeFileChooser` uses on macOS. Ported from
 * FLTK 1.5.0's `src/Fl_Native_File_Chooser_MAC.mm`
 * (`Fl_Quartz_Native_File_Chooser_Driver`), keeping its names and order.
 *
 * As in FLTK, `NativeFileChooser` forwards everything to this module's
 * `QuartzNativeFileChooser` (FLTK's `platform_fnfc`), and the panel shows
 * as a sheet on the main window when there is one.
 *
 * Differences from FLTK:
 *  - The sheet's completion handler is an Objective-C block, which D can't
 *    write: `sheetDone_` is a block literal made by hand, following the
 *    block ABI (https://clang.llvm.org/docs/Block-ABI-Apple.html). It is a
 *    global block, so AppKit's copy of it is the block itself, and it has
 *    no captured variables: it stores the panel's answer in
 *    `sheetResponse_`.
 *  - `UTType` is sent its class method through its class object
 *    (`objc_getClass("UTType")`), so that programs needn't link the
 *    UniformTypeIdentifiers framework.
 *  - Filters, file names and errors are D strings and arrays instead of
 *    `char*` buffers, and the `MAXFILTERS` limit (80 filters) is gone.
 *  - The open panel delegate's patterns are kept by the
 *    `QuartzNativeFileChooser` while its panel is up: an Objective-C
 *    object's instance variables aren't seen by the garbage collector.
 *  - FLTK's `FLopenDelegate`, `FLsaveDelegate` and `FLHiddenFilesAction`
 *    are defined in `fl.platform_macos`, which holds all of fldtk's
 *    Objective-C classes (LDC 1.43 crashes compiling two modules that
 *    define some), and made with its `newOpenDelegate()`,
 *    `newSaveDelegate()` and `hiddenFilesTarget()`; their methods call
 *    this module's `openDelegateShows()`, `saveDelegateFilename()` and
 *    `saveDelegateChangedPopup()`, given to them as function pointers
 *    (`fl.platform_macos` can't import this module: that would make a
 *    cycle of modules with module constructors).
 */
module fl.macos_native_file_chooser;

version (OSX):

import std.algorithm.searching : canFind, startsWith;
import std.string : indexOf, toStringz;

import fl.cocoa;
import fl.platform_macos : openDisplay, macOSVersion, nsString, dString, newOpenDelegate, newSaveDelegate,
    hiddenFilesTarget;
import fl.native_file_chooser : BrowseType, noOptions, saveasConfirm, useFilterExt;
import fl.file_chooser : FileChooser;
import fl.filename : filenameMatch;
static import fl.core;

/// The prefix `FLsaveDelegate` gives the chosen name so that the panel
/// doesn't ask before replacing a file, removed afterwards.
private enum string unlikelyPrefix = "___fl_very_unlikely_prefix_";

/// Ported from `Fl_Quartz_Native_File_Chooser_Driver`.
final class QuartzNativeFileChooser
{
    private int btype_;             // kind-of browser to show()
    private int options_;           // general options
    private NSSavePanel panel_;
    private string[] pathnames_;    // the chosen pathnames
    private string directory_;      // default pathname to use
    private string title_;          // title for window
    private string presetFile_;     // the 'save as' filename
    /// User-side search filter, eg: "C Files\t*.[ch]\nText Files\t*.txt"
    private string filter_;
    /// Filter names, eg: ["C Files", "Text Files"]
    private string[] filtNames_;
    /// Filter patterns, eg: ["*.{cxx,h}", "*.txt"]
    private string[] filtPatt_;
    private int filtValue_;         // index of the selected filter
    private string errmsg_;         // error message
    /// What the panel's delegates and actions use, kept from being
    /// collected while the panel is up (see the module comment).
    private Object[] keepAlive_;

    this(int val)
    {
        btype_ = val;
        options_ = noOptions;
    }

    // SET THE TYPE OF BROWSER
    void type(int val) { btype_ = val; }
    // GET TYPE OF BROWSER
    int type() const { return btype_; }

    // SET OPTIONS
    void options(int val) { options_ = val; }
    // GET OPTIONS
    int options() const { return options_; }

    // SET ERROR MESSAGE
    private void errmsg(string msg) { errmsg_ = msg; }
    // RETURN ERROR MESSAGE
    string errmsg() const { return errmsg_.length ? errmsg_ : "No error"; }

    // GET FILENAME
    string filename() const { return pathnames_.length ? pathnames_[0] : ""; }
    // GET FILENAME FROM LIST OF FILENAMES
    string filename(int i) const { return i >= 0 && i < pathnames_.length ? pathnames_[i] : ""; }
    // GET TOTAL FILENAMES CHOSEN
    int count() const { return cast(int) pathnames_.length; }

    // PRESET PATHNAME (null for none)
    void directory(string val) { directory_ = val; }
    string directory() const { return directory_; }

    // SET TITLE (null if no title desired)
    void title(string val) { title_ = val; }
    string title() const { return title_; }

    // SET FILTER (null if no filter needed)
    void filter(string val)
    {
        filter_ = val;
        // Parse filter user specified
        //     IN: filter_ = "C Files\t*.{cxx,h}\nText Files\t*.txt"
        //    OUT: filtNames_ = ["C Files", "Text Files"]
        //         filtPatt_  = ["*.{cxx,h}", "*.txt"]
        parseFilter(filter_);
    }
    string filter() const { return filter_; }

    void filterValue(int val) { filtValue_ = val; }
    int filterValue() const { return filtValue_; }
    int filters() const { return cast(int) filtPatt_.length; }

    // SET PRESET FILE (null for none)
    void presetFile(string val) { presetFile_ = val; }
    string presetFile() const { return presetFile_; }

    // SHOW THE BROWSER WINDOW
    //     Returns:
    //         0 - user picked a file
    //         1 - user cancelled
    //        -1 - failed; errmsg() has reason
    int show()
    {
        // Make sure fltk interface updates before posting our dialog
        fl.core.flush();
        // POST BROWSER
        return post();
    }

    // CLEAR ALL FILTERS
    private void clearFilters()
    {
        filtNames_ = null;
        filtPatt_ = null;
    }

    /**
     * Ported from `parse_filter()`: breaks the user's filter into names and
     * patterns.
     *
     *     IN:                                   OUT: name          OUT: pattern
     *     ------------------------------------  ------------------ ---------------
     *     "*.{ma,mb}"                           "*.{ma,mb} Files"  "*.{ma,mb}"
     *     "*.[abc]"                             "*.[abc] Files"    "*.[abc]"
     *     "*.txt"                               "*.txt Files"      "*.txt"
     *     "C Files\t*.[ch]"                     "C Files"          "*.[ch]"
     *     "C Files\t*.[ch]\nText Files\t*.cxx"  "C Files"          "*.[ch]"
     *                                           "Text Files"       "*.cxx"
     */
    private void parseFilter(string input)
    {
        clearFilters();
        if (input is null) return;
        char mode = input.canFind('\t') ? 'n' : 'w'; // parse mode: n=title, w=wildcard
        string wildcard, name;
        for (size_t i = 0; ; i++)
        {
            char c = i < input.length ? input[i] : '\0';
            switch (c)
            {
                // FINISHED PARSING NAME?
                case '\t':
                    if (mode != 'n') goto default;
                    mode = 'w';
                    break;

                // ESCAPE NEXT CHAR
                case '\\':
                    if (i + 1 < input.length) c = input[++i];
                    goto default;

                // FINISHED PARSING ONE OF POSSIBLY SEVERAL FILTERS?
                case '\r':
                case '\n':
                case '\0':
                    // TITLE: if user didn't specify a name, make one
                    if (name.length == 0) name = wildcard ~ " Files";
                    // APPEND NEW FILTER TO LIST
                    if (wildcard.length)
                    {
                        filtNames_ ~= name;
                        filtPatt_ ~= wildcard;
                    }
                    // RESET
                    wildcard = name = null;
                    mode = i < input.length && input[i .. $].canFind('\t') ? 'n' : 'w';
                    // DONE?
                    if (c == '\0') return;
                    break;

                // Parse all other chars
                default:
                    if (mode == 'n') name ~= c;
                    else wildcard ~= c;
                    break;
            }
        }
    }

    /// Ported from `get_saveas_basename()`: the chosen file, without the
    /// prefix `FLsaveDelegate` added to it.
    private void getSaveasBasename()
    {
        string q = dString(panel_.URL().path());
        if (!(options_ & saveasConfirm))
        {
            string d = dString(panel_.URL().path().stringByDeletingLastPathComponent());
            size_t l = d == "/" ? 1 : d.length + 1;
            // Remove unlikelyPrefix between directory and filename parts
            if (l <= q.length && q[l .. $].startsWith(unlikelyPrefix))
                q = q[0 .. l] ~ q[l + unlikelyPrefix.length .. $];
        }
        pathnames_ = [q];
    }

    /// Ported from `runmodal()`: presets the panel's folder and name, and
    /// runs it, as a sheet on the main window if there is one. Returns 1
    /// for OK.
    private int runModal()
    {
        NSString dir, fname;
        if (presetFile_ !is null)
        {
            NSString preset = nsString(presetFile_);
            if (presetFile_.canFind('/')) dir = preset.stringByDeletingLastPathComponent();
            fname = preset.lastPathComponent();
        }
        if (directory_ !is null && dir is null) dir = nsString(directory_);
        bool usepath = false;
        NSString path;
        if (dir !is null && fname !is null && isOpenPanel_)
        {
            // STR #3406: If both dir + fname specified, combine and pass to setDirectoryURL
            path = nsString(dString(dir) ~ "/" ~ dString(fname)); // dir+fname -> path
            // See if full path to file exists
            //    If dir exists but fname doesn't, avoid using setDirectoryURL,
            //    otherwise NSSavePanel falls back to showing user's Documents dir.
            if (NSFileManager.defaultManager().fileExistsAtPath(path)) usepath = true;
        }
        if (usepath)
        { // Set only if full path exists
            panel_.setDirectoryURL(NSURL.fileURLWithPath(path));
        }
        else
        { // didn't setDirectoryURL to full path? Set dir + fname separately..
            if (dir !is null) panel_.setDirectoryURL(NSURL.fileURLWithPath(dir));
            if (fname !is null) panel_.setNameFieldStringValue(fname);
        }
        NSInteger retval;
        NSWindow main = NSApplication.sharedApplication().mainWindow();
        if (main !is null)
        {
            sheetResponse_ = -1;
            // returns immediately and begins the file dialog as a sheet
            panel_.beginSheetModalForWindow(main, &sheetDone_);
            while (sheetResponse_ == -1) fl.core.wait(100); // loop until end of file dialog
            retval = sheetResponse_;
        }
        else
            retval = panel_.runModal();
        return retval == NSModalResponseOK ? 1 : 0;
    }

    private bool isOpenPanel_;

    /**
     * Ported from `post()`: makes the panel for the browser type, with its
     * filter popup and "Show hidden files" button, runs it, and keeps the
     * chosen files. Returns 0 if the user picked a file, 1 if cancelled.
     */
    private int post()
    {
        // INITIALIZE BROWSER
        if (filtPatt_.length == 0) // Make sure they match
            filtValue_ = 0;
        openDisplay();
        auto localPool = NSAutoreleasePool.alloc().init();
        scope (exit) localPool.drain();
        scope (exit) keepAlive_ = null;
        switch (btype_)
        {
            case BrowseType.browseSaveDirectory:
            case BrowseType.browseSaveFile:
                panel_ = NSSavePanel.savePanel();
                isOpenPanel_ = false;
                break;
            default: // browseFile, browseMultiFile, browseDirectory, browseMultiDirectory
                panel_ = NSOpenPanel.openPanel();
                isOpenPanel_ = true;
                break;
        }
        scope (exit) panel_ = null;
        auto openPanel = isOpenPanel_ ? cast(NSOpenPanel) cast(void*) panel_ : null;
        if (title_ !is null)
        {
            if (isOpenPanel_ && macOSVersion() >= 101200) panel_.setMessage(nsString(title_));
            else panel_.setTitle(nsString(title_));
        }
        switch (btype_)
        {
            case BrowseType.browseMultiFile:
                openPanel.setAllowsMultipleSelection(true);
                break;
            case BrowseType.browseMultiDirectory:
                openPanel.setAllowsMultipleSelection(true);
                goto case;
            case BrowseType.browseDirectory:
                openPanel.setCanChooseDirectories(true);
                break;
            case BrowseType.browseSaveDirectory:
                panel_.setCanCreateDirectories(true);
                break;
            default:
                break;
        }

        // SHOW THE DIALOG
        NSWindow key = NSApplication.sharedApplication().keyWindow();
        NSPopUpButton popup;
        if (isOpenPanel_)
        {
            if (filtPatt_.length)
            {
                string t = prepareMacFilter(filter_, filtPatt_);
                popup = createPopupAccessory(panel_, t, FileChooser.showLabel, 0);
                popup.menu().addItem(NSMenuItem.separatorItem());
                popup.addItemWithTitle(nsString(FileChooser.allFilesLabel));
                popup.setAction(sel_registerName("validateVisibleColumns"));
                popup.setTarget(panel_);
                auto patterns = new Patterns(filtPatt_);
                keepAlive_ ~= patterns;
                panel_.setDelegate(newOpenDelegate(popup, patterns, &openDelegateShows));
            }
            else
                createPopupAccessory(panel_, null, FileChooser.showLabel, 0);
        }
        else
        {
            NSObject saveDelegate = newSaveDelegate(panel_, (options_ & saveasConfirm) != 0,
                &saveDelegateFilename, &saveDelegateChangedPopup);
            panel_.setAllowsOtherFileTypes(true);
            panel_.setDelegate(saveDelegate);
            if (filtPatt_.length)
            {
                if (filtValue_ >= filtPatt_.length) filtValue_ = cast(int) filtPatt_.length - 1;
                string t = prepareMacFilter(filter_, filtPatt_);
                popup = createPopupAccessory(panel_, t, dString(panel_.nameFieldLabel()), filtValue_);
                if (options_ & useFilterExt)
                {
                    popup.setAction(sel_registerName("changedPopup:"));
                    popup.setTarget(saveDelegate);
                    if (macOSVersion() >= 100900)
                        controlAllowedTypes(panel_, firstExtension(filtPatt_[filtValue_]));
                }
                panel_.setCanSelectHiddenExtension(true);
                panel_.setExtensionHidden(false);
            }
            else
                createPopupAccessory(panel_, null, FileChooser.showLabel, 0);
        }
        NSMutableArray dimmed = dimSubwins(key);
        int retval = runModal();
        undimSubwins(dimmed);
        if (filtPatt_.length)
            filtValue_ = cast(int) popup.indexOfSelectedItem();
        if (retval == 1)
        {
            if (isOpenPanel_)
            {
                pathnames_ = null;
                NSArray array = openPanel.URLs();
                foreach (i; 0 .. array.count())
                    pathnames_ ~= dString((cast(NSURL) cast(void*) array.objectAtIndex(i)).path());
            }
            else
                getSaveasBasename();
        }
        if (key !is null) key.makeKeyWindow();
        return retval == 1 ? 0 : 1;
    }
}

/// The extension of a filter pattern's first name, as `post()` finds it
/// for `useFilterExt`: "txt" for "*.txt", "cxx" for "*.{cxx,h}".
private string firstExtension(string pattern)
{
    ptrdiff_t dot = pattern.indexOf('.');
    size_t q = dot >= 0 ? dot + 1 : 0;
    while (q < pattern.length && (pattern[q] == ' ' || pattern[q] == '{')) q++;
    string p = pattern[q .. $];
    ptrdiff_t comma = p.indexOf(',');
    return comma >= 0 ? p[0 .. comma] : p;
}

/**
 * Ported from `prepareMacFilter()`: the filter popup's items, one per
 * line, each with its pattern.
 *
 *     filter   = "C files\t*.{c,h}\nText files\t*.txt\n"
 *     patterns = ["*.{c,h}", "*.txt"]
 *     returns    "C files (*.{c,h})\nText files (*.txt)\n"
 */
private string prepareMacFilter(string filter, const(string)[] patterns)
{
    string q;
    size_t p = 0;
    size_t rank = 0;
    do
    { // copy what is in filter removing what is between \t and \n, if any
        ptrdiff_t r = filter[p .. $].indexOf('\n');
        size_t end = r >= 0 ? p + r : filter.length;
        ptrdiff_t s = filter[p .. end].indexOf('\t');
        if (s >= 0)
        {
            q ~= filter[p .. p + s];
            if (rank < patterns.length) q ~= " (" ~ patterns[rank] ~ ")";
        }
        else
            q ~= filter[p .. end];
        rank++;
        q ~= '\n';
        p = end < filter.length ? end + 1 : end;
    }
    while (p < filter.length);
    return q;
}

/// The patterns `FLopenDelegate` matches file names with.
private final class Patterns
{
    string[] patterns;
    this(string[] p) { patterns = p; }
}

// FLopenDelegate, FLsaveDelegate and FLHiddenFilesAction are defined in
// fl.platform_macos, with all of fldtk's Objective-C classes (see the LDC
// note there); the functions below are their methods' bodies.

/// Ported from `-[FLopenDelegate panel:shouldShowFilename:]`: whether the
/// panel shows `filename`: a folder, a file matching the pattern chosen in
/// `popup`, or any file for the popup's last item ("All Files").
package(fl) bool openDelegateShows(NSPopUpButton popup, Object patterns, NSString filename)
{
    if (popup.indexOfSelectedItem() == popup.numberOfItems() - 1) return true;
    BOOL isdir = false;
    NSFileManager.defaultManager().fileExistsAtPath(filename, &isdir);
    if (isdir) return true;
    auto index = popup.indexOfSelectedItem();
    auto list = (cast(Patterns) patterns).patterns;
    if (index < 0 || index >= list.length) return true;
    return filenameMatch(dString(filename), list[index]);
}

/// Ported from `-[FLsaveDelegate panel:userEnteredFilename:confirmed:]`.
package(fl) NSString saveDelegateFilename(bool saveasConfirm, NSString filename, bool okFlag)
{
    if (!okFlag || saveasConfirm) return filename;
    // User has clicked save, and no overwrite confirmation should occur.
    // To get the latter, we need to change the name we return (hence the prefix):
    return nsString(unlikelyPrefix).stringByAppendingString(filename);
}

/// Ported from `-[FLsaveDelegate control_allowed_types:]`: the save
/// panel only allows files with extension `p`.
private void controlAllowedTypes(NSSavePanel dialog, string p)
{
    NSString ext = nsString(p);
    if (macOSVersion() >= 110000)
    {
        auto utType = cast(UTTypeClassObject) objc_getClass("UTType");
        NSObject type = utType !is null ? utType.typeWithFilenameExtension(ext) : null;
        if (type !is null) dialog.setAllowedContentTypes(NSArray.arrayWithObject(type));
    }
    else if (macOSVersion() >= 100900)
        dialog.setAllowedFileTypes(NSArray.arrayWithObject(ext));
}

/// Ported from `-[FLsaveDelegate changedPopup:]`: runs when the save
/// panel popup menu changes output file type; correspondingly changes
/// the extension of the output file name.
package(fl) void saveDelegateChangedPopup(NSSavePanel dialog, NSPopUpButton sender)
{
    string s = dString(sender.titleOfSelectedItem());
    ptrdiff_t open = s.indexOf('(');
    size_t start = open >= 0 ? open : 0;
    ptrdiff_t dot = s[start .. $].indexOf('.');
    if (dot < 0) return;
    size_t p = start + dot + 1;
    while (p < s.length && s[p] == ' ') p++;
    if (p >= s.length || s[p] == '{') return;
    size_t q = p + 1;
    while (q < s.length && s[q] != ' ' && s[q] != ')') q++;
    string ext = s[p .. q];
    string name = dString(dialog.nameFieldStringValue().stringByDeletingPathExtension()) ~ "." ~ ext;
    controlAllowedTypes(dialog, ext);
    dialog.setNameFieldStringValue(nsString(name));
}

/**
 * Ported from `createPopupAccessory()`: the panel's accessory view, with
 * a "Show hidden files" button and, given a `filter` (popup items, one per
 * line), the filter popup titled `title`, `rank` selected. Returns the
 * popup, or null.
 */
private NSPopUpButton createPopupAccessory(NSSavePanel panel, string filter, string title, int rank)
{
    NSPopUpButton popup;
    NSRect rectview = NSMakeRect(5, 5, 350, filter !is null ? 60 : 30);
    NSView view = NSView.alloc().initWithFrame(rectview);
    view.autorelease();
    NSRect rectbox = NSMakeRect(0, 3, 140, 20);
    // the "Show hidden files" button
    NSRect hiddenFilesRect = NSMakeRect(150, 0, 80, 30);
    if (filter !is null) hiddenFilesRect.origin.y = 35;
    NSButton hiddenFiles = NSButton.alloc().initWithFrame(hiddenFilesRect);
    hiddenFiles.autorelease();
    hiddenFiles.setButtonType(NSButtonTypeSwitch);
    hiddenFiles.setTitle(nsString(FileChooser.hiddenLabel));
    hiddenFiles.sizeToFit();
    hiddenFiles.setIntValue(0);
    view.addSubview(hiddenFiles);
    hiddenFiles.setAction(sel_registerName("action"));
    hiddenFiles.setTarget(hiddenFilesTarget(panel, hiddenFiles));
    if (filter !is null)
    {
        NSBox box = NSBox.alloc().initWithFrame(rectbox);
        box.autorelease();
        NSRect rectpop = NSMakeRect(105, 0, 246, 30);
        popup = NSPopUpButton.alloc().initWithFrame(rectpop, false);
        popup.autorelease();
        view.addSubview(box);
        view.addSubview(popup);
        box.setTitle(nsString(title));
        box.setTitlePosition(NSBelowTop);
        box.setTitleFont(NSFont.systemFontOfSize(NSFont.systemFontSize()));
        box.sizeToFit();
        // horizontally move box to fit the locale-dependent width of its title
        NSRect r = box.frame();
        r.origin.x = rectpop.origin.x - r.size.width;
        r.origin.y = rectpop.origin.y + (rectpop.size.height - r.size.height) / 2;
        box.setFrame(r);
        NSMutableArray array = NSMutableArray.arrayWithCapacity(4);
        size_t start = 0;
        foreach (i; 0 .. filter.length + 1)
            if (i == filter.length || filter[i] == '\n')
            {
                array.addObject(nsString(filter[start .. i]));
                start = i + 1;
            }
        popup.addItemsWithTitles(array);
        if (popup.itemWithTitle(nsString("")) !is null) popup.removeItemWithTitle(nsString(""));
        popup.selectItemAtIndex(rank);
    }
    panel.setAccessoryView(view);
    return popup;
}

/// Ported from `dim_subwins()`: dims the subwindows of `key` while the
/// panel is up (they are child windows, which would stay bright over the
/// sheet). Returns the dimming views.
private NSMutableArray dimSubwins(NSWindow key)
{
    NSMutableArray dimArray = NSMutableArray.arrayWithCapacity(2);
    dimArray.retain();
    if (key is null) return dimArray;
    NSArray array = key.childWindows();
    bool dark = false;
    if (macOSVersion() >= 101400)
    {
        NSString[2] names = [NSAppearanceNameAqua, NSAppearanceNameDarkAqua];
        NSString name = NSApplication.sharedApplication().effectiveAppearance()
            .bestMatchFromAppearancesWithNames(NSArray.arrayWithObjects(cast(const(NSObject)*) names.ptr, 2));
        dark = name !is null && name.isEqualToString(NSAppearanceNameDarkAqua);
    }
    foreach (i; 0 .. array !is null ? array.count() : 0)
    {
        auto child = cast(NSWindow) cast(void*) array.objectAtIndex(i);
        NSView dimview = NSView.alloc().initWithFrame(child.contentView().frame());
        dimArray.addObject(dimview);
        dimview.setAutoresizingMask(NSViewWidthSizable | NSViewHeightSizable);
        dimview.setWantsLayer(true);
        NSColor black = NSColor.blackColor().colorWithAlphaComponent(dark ? 0.5 : 0.2);
        dimview.layer().setBackgroundColor(black.CGColor());
        child.contentView().setAlphaValue(0.5);
        child.contentView().addSubview(dimview);
    }
    return dimArray;
}

/// Ported from `undim_subwins()`.
private void undimSubwins(NSMutableArray dimArray)
{
    foreach (i; 0 .. dimArray.count())
    {
        auto dimView = cast(NSView) cast(void*) dimArray.objectAtIndex(i);
        dimView.superview().setAlphaValue(1);
        dimView.removeFromSuperview();
        dimView.release();
    }
    dimArray.removeAllObjects();
    dimArray.release();
}

// ---------------------------------------------------------------------
// The sheet's completion handler: a block made by hand
// ---------------------------------------------------------------------

/// The answer of the panel shown as a sheet, -1 while it is up.
private __gshared NSInteger sheetResponse_ = -1;

private extern (C) extern __gshared void* _NSConcreteGlobalBlock;

private struct BlockDescriptor
{
    size_t reserved;
    size_t size;
}

/// The layout of a block literal (Block-ABI-Apple), without captures.
private struct BlockLiteral
{
    void* isa;
    int flags;
    int reserved;
    extern (C) void function(BlockLiteral*, NSInteger) invoke;
    const(BlockDescriptor)* descriptor;
}

private enum int blockIsGlobal = 1 << 28;

private extern (C) void sheetDoneInvoke(BlockLiteral*, NSInteger returnCode)
{
    // runs after OK or Cancel was triggered in file dialog
    sheetResponse_ = returnCode;
}

private __gshared immutable BlockDescriptor sheetDoneDescriptor_ = BlockDescriptor(0, BlockLiteral.sizeof);

/// The block `^(NSInteger returnCode) { sheetResponse_ = returnCode; }`.
private __gshared BlockLiteral sheetDone_ =
    BlockLiteral(&_NSConcreteGlobalBlock, blockIsGlobal, 0, &sheetDoneInvoke, &sheetDoneDescriptor_);

/// The completion handler of a sheet whose answer `sheetAnswer()` then
/// gives, -1 until the sheet ends. `fl.printer_macos`'s PDF panel uses
/// it too.
package(fl) void* sheetCompletionHandler()
{
    sheetResponse_ = -1;
    return &sheetDone_;
}

/// ditto
package(fl) NSInteger sheetAnswer() { return sheetResponse_; }

unittest
{
    auto c = new QuartzNativeFileChooser(BrowseType.browseFile);
    c.filter("*.cxx");
    assert(c.filtNames_ == ["*.cxx Files"] && c.filtPatt_ == ["*.cxx"]);
    c.filter("C Files\t*.{cxx,h}\nText Files\t*.txt");
    assert(c.filtNames_ == ["C Files", "Text Files"]);
    assert(c.filtPatt_ == ["*.{cxx,h}", "*.txt"]);
    assert(c.filters() == 2);
    c.filter("Escaped\\\tTab\t*.a\n");
    assert(c.filtNames_ == ["Escaped\tTab"] && c.filtPatt_ == ["*.a"]);
    c.filter(null);
    assert(c.filters() == 0);

    assert(prepareMacFilter("C files\t*.{c,h}\nText files\t*.txt\n", ["*.{c,h}", "*.txt"])
        == "C files (*.{c,h})\nText files (*.txt)\n");
    assert(prepareMacFilter("*.txt", ["*.txt"]) == "*.txt\n");

    assert(firstExtension("*.txt") == "txt");
    assert(firstExtension("*.{cxx,h}") == "cxx");
}
