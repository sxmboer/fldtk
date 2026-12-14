// macOS backend check: the native file chooser (NativeFileChooser on
// NSOpenPanel and NSSavePanel). Each step shows a chooser as a sheet on the
// check's window; a timeout, which runs while show() waits, finds the panel
// (the window's attachedSheet), checks how it was set up, sets what a user
// would pick, and presses Return (OK) or Escape (Cancel) through System
// Events: the panel runs in another process, so `ok:` and `cancel:` can't
// be sent to it. Prints PASS or FAIL for each step:
//   an open panel with a title, a preset file, a filter popup and its
//   filtering delegate, the "Show hidden files" button, OK and Cancel;
//   multiple selection; choosing a directory; a save panel with a preset
//   name, a filter, useFilterExt changing the extension, and the save
//   delegate's answer for an existing file with and without saveasConfirm
//   (called directly: on macOS 26 the panel asks before replacing a file
//   whatever the delegate answers, see docs/MACOS_PORT.md); several files
//   chosen with Down then Shift+Down (Cmd+A doesn't select the files in
//   the panel's list here); browseSaveDirectory; the subwindows of the window
//   under the sheet dimmed while it is up; and, with no main window, the
//   panel run modally (runModal), the keys then typed from another thread,
//   since fldtk's timeouts don't run in a modal loop.
//
// It creates /tmp/fldtk_fnfc_check and files in it, and removes them at the
// end. Needs the Accessibility permission for the terminal running it, to
// type Return and Escape; it types them only while it is the active
// program. Don't touch the keyboard while it runs.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/file_chooser.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_file_chooser && build/check_file_chooser
import core.attribute : selector;
import std.file : exists, mkdirRecurse, rmdirRecurse, write;
import std.format : format;
import std.process : spawnProcess, Pid;
import std.stdio;
import std.string : fromStringz, toStringz;

import fl;
import fl.cocoa;

enum dir = "/tmp/fldtk_fnfc_check";

/// `path` with its links resolved (/tmp is a link to /private/tmp, and
/// a panel answers with resolved paths, as in FLTK).
string resolved(string path)
{
    import std.path : buildNormalizedPath;
    import core.sys.posix.stdlib : realpath;
    import core.stdc.stdlib : free;

    auto p = realpath(path.toStringz, null);
    if (p is null) return buildNormalizedPath(path);
    scope (exit) free(p);
    return fromStringz(p).idup;
}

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

string str(NSString s)
{
    if (s is null) return null;
    auto p = s.UTF8String();
    return p is null ? null : fromStringz(p).idup;
}

NSString ns(string s) { return NSString.stringWithUTF8String(s.toStringz); }

/// `[view alphaValue]`: a CGFloat result, which `performSelector:` can't return.
double performSelectorDouble(NSView view, string selector)
{
    import core.attribute : selector;

    static extern (Objective-C) extern class AlphaView : NSObject
    {
        double alphaValue() @selector("alphaValue");
    }
    return (cast(AlphaView) cast(void*) view).alphaValue();
}

/// The methods of the panels' delegates, called as the panel calls them.
extern (Objective-C) extern class PanelDelegate : NSObject
{
    BOOL shouldEnableURL(NSObject sender, NSURL url) @selector("panel:shouldEnableURL:");
    NSString userEnteredFilename(NSObject sender, NSString filename, BOOL okFlag)
        @selector("panel:userEnteredFilename:confirmed:");
}

PanelDelegate delegateOf(NSSavePanel panel)
{
    return cast(PanelDelegate) cast(void*) panel.performSelector(sel_registerName("delegate"));
}

/// The views of the panel's accessory view, by class.
T findView(T)(NSView view)
{
    if (view is null) return null;
    NSArray views = view.subviews();
    foreach (i; 0 .. views.count())
    {
        auto v = cast(NSView) cast(void*) views.objectAtIndex(i);
        static if (is(T == NSPopUpButton)) enum cls = "NSPopUpButton";
        else static if (is(T == NSButton)) enum cls = "NSButton";
        if (v.isKindOfClass(objc_getClass(cls))) return cast(T) cast(void*) v;
    }
    return null;
}

Window win;
Pid[] keyPresses; // osascript processes, reaped at the end

/// Presses the key of `keyCode` (Return 36, Escape 53) in the panel, as a
/// user would. If this program isn't the active one, ends the sheet with
/// Cancel instead, and reports it.
void pressKey(NSSavePanel panel, int keyCode)
{
    if (!NSApplication.sharedApplication().isActive())
    {
        check("this program is the active one, to type into the panel", false);
        NSApplication.sharedApplication().mainWindow().endSheet(panel, NSModalResponseCancel);
        return;
    }
    // not waited for here: the panel needs the event loop to finish
    keyPresses ~= spawnProcess(["osascript", "-e",
        format(`tell application "System Events" to key code %s`, keyCode)]);
}

/// Types the key of `keyCode`, with Shift if `shift`, without waiting.
void typeKey(int keyCode, bool shift = false)
{
    keyPresses ~= spawnProcess(["osascript", "-e",
        format(`tell application "System Events" to key code %s%s`, keyCode, shift ? " using shift down" : "")]);
}

void ok(NSSavePanel panel) { pressKey(panel, 36); }
void cancel(NSSavePanel panel) { pressKey(panel, 53); }

/// Shows `chooser`, running `drive` on its panel once the sheet is up;
/// returns show()'s result.
int showDriven(NativeFileChooser chooser, void delegate(NSSavePanel panel) drive)
{
    bool driven, stuck;
    void poll()
    {
        NSWindow main = NSApplication.sharedApplication().mainWindow();
        NSWindow sheet = main !is null ? main.attachedSheet() : null;
        if (sheet is null)
        {
            fl.core.addTimeout(0.2, &poll);
            return;
        }
        driven = true;
        auto panel = cast(NSSavePanel) cast(void*) sheet;
        drive(panel);
        // a watchdog: a panel still up 12 seconds later is ended, so that the
        // check doesn't hang with a panel open
        fl.core.addTimeout(12.0, () {
            if (main.attachedSheet() is null || cast(void*) main.attachedSheet() !is cast(void*) panel) return;
            stuck = true;
            main.endSheet(panel, NSModalResponseCancel);
        });
    }
    fl.core.addTimeout(1.0, &poll);
    int r = chooser.show();
    if (!driven) check("the panel showed as a sheet on the main window", false);
    if (stuck) check("the panel closed by itself (it was still up 12 seconds later: ended with Cancel)", false);
    settle(0.5); // the sheet's closing animation
    return r;
}

void main()
{
    if (exists(dir)) rmdirRecurse(dir);
    mkdirRecurse(dir ~ "/sub");
    write(dir ~ "/a.txt", "a");
    write(dir ~ "/b.c", "b");
    write(dir ~ "/c.txt", "c");
    write(dir ~ "/existing.md", "old");
    scope (exit) rmdirRecurse(dir);

    win = new Window(200, 200, 400, 200, "file chooser check");
    win.end();
    win.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    settle(1);

    // -- an open panel: title, preset file, filter, delegate, OK ----------
    auto chooser = new NativeFileChooser(BrowseType.browseFile);
    chooser.title("Pick a text file");
    chooser.filter("Text\t*.txt\nC files\t*.{c,h}");
    chooser.presetFile(dir ~ "/a.txt");
    int r = showDriven(chooser, (NSSavePanel panel) {
        check("an open panel", panel.isKindOfClass(objc_getClass("NSOpenPanel")));
        check("the title is the panel's message", str(panel.message()) == "Pick a text file",
            str(panel.message()));
        auto popup = findView!NSPopUpButton(panel.accessoryView());
        check("the accessory view has the filter popup", popup !is null);
        if (popup !is null)
        {
            string[] titles;
            foreach (i; 0 .. popup.numberOfItems()) titles ~= str(popup.itemTitleAtIndex(i));
            check("the popup lists the filters, then All Files",
                titles == ["Text (*.txt)", "C files (*.{c,h})", "", "All Files (*)"], format("%s", titles));
            auto delegate_ = cast(PanelDelegate) cast(void*) panel.performSelector(sel_registerName("delegate"));
            bool txt = delegate_.shouldEnableURL(panel, NSURL.fileURLWithPath(ns(dir ~ "/c.txt")));
            bool c = delegate_.shouldEnableURL(panel, NSURL.fileURLWithPath(ns(dir ~ "/b.c")));
            bool sub = delegate_.shouldEnableURL(panel, NSURL.fileURLWithPath(ns(dir ~ "/sub")));
            check("with the Text filter: c.txt and a folder shown, b.c not", txt && !c && sub,
                format("c.txt %s, b.c %s, sub %s", txt, c, sub));
            popup.selectItemAtIndex(1);
            c = delegate_.shouldEnableURL(panel, NSURL.fileURLWithPath(ns(dir ~ "/b.c")));
            txt = delegate_.shouldEnableURL(panel, NSURL.fileURLWithPath(ns(dir ~ "/c.txt")));
            check("with the C filter: b.c shown, c.txt not", c && !txt, format("b.c %s, c.txt %s", c, txt));
            popup.selectItemAtIndex(popup.numberOfItems() - 1);
            txt = delegate_.shouldEnableURL(panel, NSURL.fileURLWithPath(ns(dir ~ "/b.c")));
            check("with All Files: every file shown", txt);
            popup.selectItemAtIndex(0);
        }
        auto hidden = findView!NSButton(panel.accessoryView());
        check("the accessory view has the Show hidden files button",
            hidden !is null && str(hidden.title()) == FileChooser.hiddenLabel,
            hidden is null ? "none" : str(hidden.title()));
        if (hidden !is null)
        {
            hidden.performClick(null);
            check("checking it shows hidden files", panel.showsHiddenFiles());
            hidden.performClick(null);
        }
        ok(panel);
    });
    check("OK: show() returns 0", r == 0, format("%s", r));
    check("OK: the preset file is chosen", chooser.count() == 1 && resolved(chooser.filename()) == resolved(dir ~ "/a.txt"),
        format("%s file(s), '%s'", chooser.count(), chooser.filename()));
    check("the chosen filter is kept", chooser.filterValue() == 0, format("%s", chooser.filterValue()));

    // -- Cancel ---------------------------------------------------------
    r = showDriven(chooser, (NSSavePanel panel) { cancel(panel); });
    check("Cancel: show() returns 1", r == 1, format("%s", r));

    // -- multiple files ---------------------------------------------------
    auto multi = new NativeFileChooser(BrowseType.browseMultiFile);
    r = showDriven(multi, (NSSavePanel panel) {
        auto open = cast(NSOpenPanel) cast(void*) panel;
        check("browseMultiFile allows multiple selection", open.allowsMultipleSelection());
        check("browseMultiFile: no filter popup", findView!NSPopUpButton(panel.accessoryView()) is null);
        cancel(panel);
    });

    // -- a directory ----------------------------------------------------
    auto folder = new NativeFileChooser(BrowseType.browseDirectory);
    folder.directory(dir ~ "/sub");
    r = showDriven(folder, (NSSavePanel panel) {
        auto open = cast(NSOpenPanel) cast(void*) panel;
        check("browseDirectory can choose directories", open.canChooseDirectories());
        check("directory() presets the panel's folder", str(panel.directoryURL().path()) == dir ~ "/sub",
            str(panel.directoryURL().path()));
        ok(panel);
    });
    check("OK in a folder: the folder is chosen", r == 0 && resolved(folder.filename()) == resolved(dir ~ "/sub"),
        format("%s, '%s'", r, folder.filename()));

    // -- a save panel: preset name, filter, useFilterExt -------------------
    auto save = new NativeFileChooser(BrowseType.browseSaveFile);
    save.filter("Text\t*.txt\nMarkdown\t*.md");
    save.filterValue(1);
    save.options(useFilterExt);
    save.presetFile(dir ~ "/notes.md");
    r = showDriven(save, (NSSavePanel panel) {
        check("a save panel", !panel.isKindOfClass(objc_getClass("NSOpenPanel")));
        check("presetFile() presets the name and folder", str(panel.nameFieldStringValue()) == "notes.md"
            && str(panel.directoryURL().path()) == dir,
            format("'%s' in '%s'", str(panel.nameFieldStringValue()), str(panel.directoryURL().path())));
        auto popup = findView!NSPopUpButton(panel.accessoryView());
        check("the filter popup shows filterValue()", popup !is null && popup.indexOfSelectedItem() == 1);
        if (popup !is null)
        {
            // choose the Text item, as a click does: the popup sends its action
            popup.selectItemAtIndex(0);
            popup.sendAction(popup.action(), popup.target());
            check("useFilterExt: choosing Text changes the name's extension",
                str(panel.nameFieldStringValue()) == "notes.txt", str(panel.nameFieldStringValue()));
        }
        ok(panel);
    });
    check("Save: show() returns 0", r == 0, format("%s", r));
    import std.path : baseName, dirName;
    check("Save: the file is the preset name, with the chosen type's extension",
        resolved(dirName(save.filename())) == resolved(dir) && baseName(save.filename()) == "notes.txt",
        save.filename());
    check("Save: the chosen filter is kept", save.filterValue() == 0, format("%s", save.filterValue()));

    // -- the save delegate's answer for an existing file --------------------
    foreach (confirm; [false, true])
    {
        auto over = new NativeFileChooser(BrowseType.browseSaveFile);
        over.options(confirm ? saveasConfirm : noOptions);
        over.presetFile(dir ~ "/existing.md");
        r = showDriven(over, (NSSavePanel panel) {
            auto d = delegateOf(panel);
            string confirmed = str(d.userEnteredFilename(panel, ns("existing.md"), true));
            string notYet = str(d.userEnteredFilename(panel, ns("existing.md"), false));
            if (confirm)
                check("with saveasConfirm, the delegate leaves the name alone",
                    confirmed == "existing.md" && notYet == "existing.md", confirmed);
            else
                check("without saveasConfirm, the delegate prefixes a confirmed name (FLTK's way to skip the question)",
                    confirmed == "___fl_very_unlikely_prefix_existing.md" && notYet == "existing.md", confirmed);
            cancel(panel);
        });
    }

    // -- several files ----------------------------------------------------------
    auto several = new NativeFileChooser(BrowseType.browseMultiFile);
    several.directory(dir ~ "/sub");
    foreach (n; ["one.txt", "two.txt", "three.txt"]) write(dir ~ "/sub/" ~ n, n);
    r = showDriven(several, (NSSavePanel panel) {
        typeKey(125); // Down: the first file
        fl.core.addTimeout(0.5, () { typeKey(125, true); }); // Shift+Down: and the next
        fl.core.addTimeout(1.0, () { typeKey(125, true); });
        fl.core.addTimeout(1.6, () { ok(panel); });
    });
    {
        import std.algorithm.sorting : sort;
        import std.path : baseName;

        string[] names;
        foreach (i; 0 .. several.count()) names ~= baseName(several.filename(i));
        names.sort();
        check("browseMultiFile: Down, Shift+Down twice, Return choose the three files", r == 0
            && names == ["one.txt", "three.txt", "two.txt"], format("%s, %s", r, names));
    }

    // -- browseSaveDirectory ---------------------------------------------------
    auto saveDir = new NativeFileChooser(BrowseType.browseSaveDirectory);
    saveDir.presetFile(dir ~ "/new folder");
    r = showDriven(saveDir, (NSSavePanel panel) {
        check("browseSaveDirectory: a save panel that can create folders",
            !panel.isKindOfClass(objc_getClass("NSOpenPanel")) && panel.canCreateDirectories());
        ok(panel);
    });
    {
        import std.path : baseName, dirName;

        check("browseSaveDirectory: the chosen name", r == 0 && baseName(saveDir.filename()) == "new folder"
            && resolved(dirName(saveDir.filename())) == resolved(dir), format("%s, '%s'", r, saveDir.filename()));
    }

    // -- the subwindows of the window under the sheet are dimmed -------------
    auto subwin = new Window(250, 40, 120, 80);
    subwin.end();
    win.add(subwin);
    subwin.show();
    settle(0.5);
    auto subview = NSApplication.sharedApplication().windowWithWindowNumber(cast(NSInteger) subwin.osId()).contentView();
    double alphaDuring = -1;
    size_t viewsDuring;
    auto dimmed = new NativeFileChooser(BrowseType.browseFile);
    r = showDriven(dimmed, (NSSavePanel panel) {
        alphaDuring = subview.performSelectorDouble("alphaValue");
        viewsDuring = subview.subviews().count();
        cancel(panel);
    });
    check("while the panel is up, a subwindow is dimmed (alpha 0.5, a dimming view)",
        alphaDuring == 0.5 && viewsDuring >= 1, format("alpha %s, %s subviews", alphaDuring, viewsDuring));
    check("after, it is back (alpha 1, no dimming view)", subview.performSelectorDouble("alphaValue") == 1
        && subview.subviews().count() == viewsDuring - 1,
        format("alpha %s, %s subviews", subview.performSelectorDouble("alphaValue"), subview.subviews().count()));
    subwin.hide();

    // -- no main window: the panel runs modally ---------------------------------
    win.hide();
    settle(0.5);
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    check("there is no main window", NSApplication.sharedApplication().mainWindow() is null);
    foreach (keyCode, expected; [36: 0, 53: 1])
    {
        auto modal = new NativeFileChooser(BrowseType.browseFile);
        modal.presetFile(dir ~ "/a.txt");
        // fldtk's timeouts don't run in the panel's modal loop: type from a thread
        import core.thread : Thread;
        import core.time : msecs;
        auto typist = new Thread({
            Thread.sleep(2000.msecs);
            import std.process : execute;
            execute(["osascript", "-e", format(`tell application "System Events" to key code %s`, keyCode)]);
        });
        typist.start();
        r = modal.show();
        typist.join();
        if (keyCode == 36)
            check("runModal: Return chooses the preset file", r == 0
                && resolved(modal.filename()) == resolved(dir ~ "/a.txt"), format("%s, '%s'", r, modal.filename()));
        else
            check("runModal: Escape cancels", r == 1, format("%s", r));
    }

    foreach (pid; keyPresses)
    {
        import std.process : wait;
        wait(pid);
    }
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
