// macOS backend check: enableIm() and disableIm(). Asks the text input
// system (Carbon's TSM functions, as fldtk does) about the active text
// input document, and prints PASS or FAIL for each step:
//   before either call, the document's enabled input sources aren't set;
//   disableIm() limits them to keyboard layouts (no input methods), also for
//   the document of a window focused afterwards; typing still works;
//   enableIm() removes the limit.
//
// Needs the Accessibility permission for the terminal running it, to type
// a few letters through System Events (only while it is the active
// program). Don't touch the keyboard while it runs.
//
// Build and run from the fldtk folder, after `dub build`:
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/input_methods.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_input_methods && build/check_input_methods
import std.format : format;
import std.process : execute;
import std.stdio;

import fl;
import fl.cocoa;
import fl.quartz : CFArrayRef, CFArrayGetCount, CFArrayGetValueAtIndex, CFTypeRef;

extern (C) nothrow @nogc
{
    void* dlopen(const(char)* path, int mode);
    void* dlsym(void* handle, const(char)* symbol);
    ubyte CFEqual(CFTypeRef a, CFTypeRef b);
}

alias TSMGetActiveDocumentType = extern (C) void* function() nothrow @nogc;
alias TSMGetDocumentPropertyType = extern (C) int function(void* doc, uint tag, uint size, uint* actualSize,
    void* value) nothrow @nogc;
alias TISGetInputSourcePropertyType = extern (C) const(void)* function(const(void)* source,
    const(void)* key) nothrow @nogc;

enum uint enabledInputSourcesTag = 0x656e6973; // 'enis'

__gshared TSMGetActiveDocumentType tsmGetActiveDocument;
__gshared TSMGetDocumentPropertyType tsmGetDocumentProperty;
__gshared TISGetInputSourcePropertyType tisGetInputSourceProperty;
__gshared const(void*)* kTISPropertyInputSourceType, kTISTypeKeyboardLayout;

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

/// The active document's enabled input sources: null if not set, else
/// [count, keyboard layouts among them].
long[] enabledInputSources()
{
    void* doc = tsmGetActiveDocument();
    if (doc is null) return [-1, -1];
    CFArrayRef sources;
    uint size;
    if (tsmGetDocumentProperty(doc, enabledInputSourcesTag, cast(uint) sources.sizeof, &size, &sources) != 0)
        return null;
    long count = CFArrayGetCount(sources), layouts;
    foreach (i; 0 .. count)
    {
        auto type = tisGetInputSourceProperty(CFArrayGetValueAtIndex(sources, i), *kTISPropertyInputSourceType);
        if (type !is null && CFEqual(cast(CFTypeRef) type, cast(CFTypeRef) *kTISTypeKeyboardLayout)) layouts++;
    }
    return [count, layouts];
}

void main()
{
    void* carbon = dlopen("/System/Library/Frameworks/Carbon.framework/Carbon", 1 /* RTLD_LAZY */);
    tsmGetActiveDocument = cast(TSMGetActiveDocumentType) dlsym(carbon, "TSMGetActiveDocument");
    tsmGetDocumentProperty = cast(TSMGetDocumentPropertyType) dlsym(carbon, "TSMGetDocumentProperty");
    tisGetInputSourceProperty = cast(TISGetInputSourcePropertyType) dlsym(carbon, "TISGetInputSourceProperty");
    kTISPropertyInputSourceType = cast(const(void*)*) dlsym(carbon, "kTISPropertyInputSourceType");
    kTISTypeKeyboardLayout = cast(const(void*)*) dlsym(carbon, "kTISTypeKeyboardLayout");
    check("the Carbon text input functions are found", tsmGetActiveDocument && tsmGetDocumentProperty
        && tisGetInputSourceProperty && kTISPropertyInputSourceType && kTISTypeKeyboardLayout);
    if (failures) return;

    auto win = new Window(200, 200, 360, 120, "input methods check");
    auto input = new Input(80, 40, 250, 30, "Text:");
    win.end();
    auto other = new Window(600, 200, 360, 120, "input methods check, second window");
    auto otherInput = new Input(80, 40, 250, 30, "Text:");
    other.end();
    win.show();
    NSApplication.sharedApplication().activateIgnoringOtherApps(true);
    input.takeFocus();
    settle(1);

    check("there is an active text input document", tsmGetActiveDocument() !is null);
    check("before enableIm()/disableIm(): the input sources aren't limited", enabledInputSources() is null,
        format("%s", enabledInputSources()));

    disableIm();
    settle(0.5);
    auto sources = enabledInputSources();
    check("disableIm(): only keyboard layouts are enabled",
        sources !is null && sources[0] > 0 && sources[1] == sources[0],
        sources is null ? "not limited" : format("%s sources, %s layouts", sources[0], sources[1]));

    other.show();
    otherInput.takeFocus();
    settle(1);
    sources = enabledInputSources();
    check("disableIm(): a window focused afterwards is limited too",
        sources !is null && sources[0] > 0 && sources[1] == sources[0],
        sources is null ? "not limited" : format("%s sources, %s layouts", sources[0], sources[1]));

    if (!NSApplication.sharedApplication().isActive())
        check("this program is the active one, to type", false);
    else
    {
        otherInput.value("");
        auto r = execute(["osascript", "-e", `tell application "System Events" to keystroke "abc"`]);
        settle(1.5);
        check("disableIm(): typing still works", r.status == 0 && otherInput.value() == "abc",
            format("'%s'", otherInput.value()));
    }

    enableIm();
    settle(0.5);
    check("enableIm(): the limit is removed", enabledInputSources() is null,
        format("%s", enabledInputSources()));

    other.hide();
    win.hide();
    writeln(failures ? format("%s failure(s)", failures) : "all passed");
}
