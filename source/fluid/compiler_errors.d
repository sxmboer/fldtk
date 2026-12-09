/*
 * Compiler messages in the Run window: a double-click on a line such as
 * `source/hello.d(12,5): Error: ...` selects the node that wrote that
 * line of the generated code (`gui_main.d`'s `showCompilerMessage()`).
 *
 * - `parseCompilerMessage()` reads the file, line, column and text of a
 *   message line: dmd's and ldc's `file.d(line,col):` and gdc's
 *   `file.d:line:col:`; `parseCompilerMessages()` reads every message of
 *   a build's output, taking a missing column from dmd's `^` line.
 * - `lineOffset()` turns a line and column into a position in the
 *   generated text, where `fluid.code_piece.nodeAt()` finds the node
 *   whose code holds it.
 * - `parseStackTraceLine()` reads the file and line of a line of a stack
 *   trace, which a crashed program prints, so a double-click on it does
 *   the same, and Fluid can go to the first line of the generated code in
 *   a crash's trace by itself; `throwableMessage()` reads the crash's
 *   error message, which Fluid marks that line with.
 * - `RunTerminal` is the Run window's terminal: a `Terminal` that hands a
 *   double-clicked line to `onLineDoubleClick`.
 */
module fluid.compiler_errors;

import fl;
import fluid.node : Node, TextSpan;

/// Where a compiler message points: a file, a line (1-based) and a
/// column (1-based, 0 when the message gives none), whether it is an
/// error (not a warning, a deprecation or a follow-up line such as
/// `instantiated from here`), and the message as the compiler wrote it,
/// after the place (`Error: undefined identifier `x``).
struct CompilerMessage
{
    string file;
    int line;
    int column;
    bool error;
    string text;
}

/// Reads the place a compiler message line points at: dmd and ldc write
/// `file.d(12,5): Error: ...` (also `Warning:`, `Deprecation:` and the
/// indented follow-up lines, such as `instantiated from here`), gdc
/// writes `file.d:12:5: error: ...`, and so do dmd and ldc with
/// `-verror-style=gnu` (`file.d:12:5: Error: ...`). The column is there
/// with dmd's `-vcolumns`, which dub passes, and always with gdc. Only `.d` and `.di` files count, so
/// a linker or dub line isn't taken for one. Returns false for any other
/// line.
/// Whether the text after a message's position starts an error:
/// `Error:` (dmd, ldc) or `error:` (gdc).
private bool isError(string rest)
{
    import std.algorithm : startsWith;
    return rest.startsWith("Error:") || rest.startsWith("error:");
}

bool parseCompilerMessage(string text, out CompilerMessage m)
{
    import std.regex : matchFirst, ctRegex;
    import std.conv : to;
    import std.string : strip, stripLeft;

    string s = text.stripLeft;
    auto dmd = s.matchFirst(ctRegex!`^(.+?\.di?)\((\d+)(?:,(\d+))?\): `);
    if (!dmd.empty)
    {
        m = CompilerMessage(dmd[1], dmd[2].to!int, dmd[3].length ? dmd[3].to!int : 0,
            isError(dmd.post), dmd.post.strip);
        return true;
    }
    auto gdc = s.matchFirst(ctRegex!`^(.+?\.di?):(\d+):(?:(\d+):)? `);
    if (!gdc.empty)
    {
        m = CompilerMessage(gdc[1], gdc[2].to!int, gdc[3].length ? gdc[3].to!int : 0,
            isError(gdc.post), gdc.post.strip);
        return true;
    }
    return false;
}

unittest
{
    CompilerMessage m;
    assert(parseCompilerMessage("source/hello.d(12,5): Error: undefined identifier `x`", m));
    assert(m == CompilerMessage("source/hello.d", 12, 5, true, "Error: undefined identifier `x`"));
    assert(parseCompilerMessage("hello.d(7): Deprecation: something", m));
    assert(m == CompilerMessage("hello.d", 7, 0, false, "Deprecation: something"));
    assert(parseCompilerMessage("  C:\\proj\\source\\app.d(3,1):        instantiated from here", m));
    assert(m == CompilerMessage("C:\\proj\\source\\app.d", 3, 1, false, "instantiated from here"));
    assert(parseCompilerMessage("hello.d:12:5: error: undefined identifier 'x'", m));
    assert(m == CompilerMessage("hello.d", 12, 5, true, "error: undefined identifier 'x'"));
    assert(parseCompilerMessage("e.d:3:13: Error: undefined identifier `x`", m));
    assert(m == CompilerMessage("e.d", 3, 13, true, "Error: undefined identifier `x`"));
    assert(parseCompilerMessage("e.d:3: Error: undefined identifier `x`", m));
    assert(m == CompilerMessage("e.d", 3, 0, true, "Error: undefined identifier `x`"));
    assert(!parseCompilerMessage("    3 |     int x = undefinedThing;", m));
    assert(!parseCompilerMessage("      |             ^", m));
    assert(parseCompilerMessage("pkg/mod.di:4: warning: w", m));
    assert(m == CompilerMessage("pkg/mod.di", 4, 0, false, "warning: w"));
    assert(!parseCompilerMessage("Error /usr/bin/dmd failed with exit code 1.", m));
    assert(!parseCompilerMessage("    Building hello ~master: building configuration [application]", m));
    assert(!parseCompilerMessage("/usr/bin/ld: hello.o: undefined reference", m));
}

/// Reads the place a line of a D stack trace points at, as a
/// `CompilerMessage` without a column whose text is the function. On
/// Linux a line is `file.d:18 void app.main() [0x...]`; on Windows it is
/// `0x... in void app.main() at C:\proj\source\app.d(18)`. Lines the
/// trace has no source for (`??:? ...`) are not read. Returns false for
/// any other line.
bool parseStackTraceLine(string text, out CompilerMessage m)
{
    import std.regex : matchFirst, ctRegex;
    import std.conv : to;
    import std.string : strip;

    string s = text.strip;
    auto posix = s.matchFirst(ctRegex!`^(.+?\.di?):(\d+) (.*?)(?: \[0x[0-9a-fA-F]+\])?$`);
    if (!posix.empty)
    {
        m = CompilerMessage(posix[1], posix[2].to!int, 0, false, posix[3].strip);
        return true;
    }
    auto win = s.matchFirst(ctRegex!`^0x[0-9a-fA-F]+ in (.*) at (.+?\.di?)\((\d+)\)$`);
    if (!win.empty)
    {
        m = CompilerMessage(win[2], win[3].to!int, 0, false, win[1].strip);
        return true;
    }
    return false;
}

unittest
{
    CompilerMessage m;
    assert(parseStackTraceLine("./testnullpointer.d:18 void testnullpointer.main(immutable(char)[][])"
        ~ ".__lambda_L16_C24(fl.widget.Widget) [0x58f8f47ab2d4]", m));
    assert(m.file == "./testnullpointer.d" && m.line == 18 && m.column == 0);
    assert(m.text == "void testnullpointer.main(immutable(char)[][]).__lambda_L16_C24(fl.widget.Widget)");
    assert(parseStackTraceLine("source/notepad.d:95 _Dmain [0x1234]", m));
    assert(m.file == "source/notepad.d" && m.line == 95 && m.text == "_Dmain");
    assert(parseStackTraceLine("0x00007FF6A1B2C3D4 in void app.main() at C:\\proj\\source\\app.d(18)", m));
    assert(m.file == "C:\\proj\\source\\app.d" && m.line == 18 && m.text == "void app.main()");
    assert(!parseStackTraceLine("??:? _d_assert_msg [0x71b22aa74544]", m));
    assert(!parseStackTraceLine("----------------", m));
    assert(!parseStackTraceLine("source/hello.d(12,5): Error: undefined identifier `x`", m));
}

/// The message of the error that ended a program, from the first line
/// in its `output` that D writes for an uncaught error or exception:
/// `Type@file(line): message`, such as
/// `core.exception.AssertError@memoryerror.d(415): segmentation fault: ...`
/// or, on Windows, `object.Error@(0): Access Violation`. Returns the part
/// after `): `, or null when the output has no such line.
string throwableMessage(string output)
{
    import std.regex : matchFirst, ctRegex;
    import std.string : lineSplitter, strip;

    foreach (line; output.lineSplitter)
    {
        auto c = line.strip.matchFirst(ctRegex!`^[\w.]+@.*?\(\d+\): (.+)$`);
        if (!c.empty) return c[1].strip;
    }
    return null;
}

unittest
{
    assert(throwableMessage("hello\ncore.exception.AssertError@/x/etc/linux/memoryerror.d(415): "
        ~ "segmentation fault: null pointer read/write operation\n----------------\n")
        == "segmentation fault: null pointer read/write operation");
    assert(throwableMessage("object.Error@(0): Access Violation\n") == "Access Violation");
    assert(throwableMessage("object.Exception@source/app.d(12): boom\n") == "boom");
    assert(throwableMessage("no error here\n") is null);
}

/// Every compiler message in `output`, a build's output, in order. A
/// message without a column (dmd without `-vcolumns`) takes it from the
/// `^` dmd prints under the source line that follows the message.
CompilerMessage[] parseCompilerMessages(string output)
{
    import std.array : array;
    import std.string : indexOf, lineSplitter, strip;

    string[] lines = output.lineSplitter.array;
    CompilerMessage[] result;
    foreach (i, line; lines)
    {
        CompilerMessage m, next;
        if (!parseCompilerMessage(line, m)) continue;
        if (m.column == 0 && i + 2 < lines.length && lines[i + 2].strip == "^"
            && !parseCompilerMessage(lines[i + 1], next))
            m.column = cast(int) lines[i + 2].indexOf('^') + 1;
        result ~= m;
    }
    return result;
}

unittest
{
    string dmd = "e.d(3): Error: undefined identifier `undefinedThing`\n"
        ~ "    int x = undefinedThing;\n"
        ~ "            ^\n"
        ~ "e.d(4): Error: undefined identifier `undefinedThing`\n"
        ~ "    undefinedThing++;\n"
        ~ "    ^\n"
        ~ "e.d(9): Deprecation: no context lines\n"
        ~ "e.d(10,2): Error: has a column\n"
        ~ "    x;\n"
        ~ "        ^\n";
    auto ms = parseCompilerMessages(dmd);
    assert(ms.length == 4);
    assert(ms[0] == CompilerMessage("e.d", 3, 13, true, "Error: undefined identifier `undefinedThing`"));
    assert(ms[1] == CompilerMessage("e.d", 4, 5, true, "Error: undefined identifier `undefinedThing`"));
    assert(ms[2] == CompilerMessage("e.d", 9, 0, false, "Deprecation: no context lines"));
    assert(ms[3] == CompilerMessage("e.d", 10, 2, true, "Error: has a column")); // its own column wins

    // gdc: always a column; its context lines are no messages.
    ms = parseCompilerMessages("e.d:3:13: error: x\n    3 |     int x = y;\n      |             ^\n");
    assert(ms == [CompilerMessage("e.d", 3, 13, true, "error: x")]);
}

/// The position in `text` of line `line` (1-based), column `column`
/// (1-based; 0 is the line's start), kept within that line; -1 when the
/// text has fewer lines.
int lineOffset(string text, int line, int column)
{
    if (line < 1) return -1;
    size_t start = 0;
    foreach (_; 1 .. line)
    {
        import std.string : indexOf;
        auto nl = text.indexOf('\n', start);
        if (nl < 0) return -1;
        start = nl + 1;
    }
    if (start > text.length) return -1;
    size_t end = start;
    while (end < text.length && text[end] != '\n') end++;
    size_t pos = start + (column > 1 ? column - 1 : 0);
    return cast(int) (pos < end ? pos : end);
}

unittest
{
    string t = "ab\ncdef\n\ngh";
    assert(lineOffset(t, 1, 0) == 0);
    assert(lineOffset(t, 2, 3) == 5);
    assert(lineOffset(t, 2, 99) == 7);
    assert(lineOffset(t, 3, 1) == 8);
    assert(lineOffset(t, 4, 2) == 10);
    assert(lineOffset(t, 5, 1) == -1);
    assert(lineOffset(t, 0, 1) == -1);
}

/// The Run window's terminal: a `Terminal` that also hands the line the
/// user double-clicks to `onLineDoubleClick`. The double-click still
/// selects the word under the mouse, as in any terminal.
class RunTerminal : Terminal
{
    /// Called with the text of a double-clicked line.
    void delegate(string line) onLineDoubleClick;

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
    }

    override int handle(Event e)
    {
        int ret = super.handle(e);
        // `eventClicks()` counts the clicks after the first: 1 is a
        // double-click.
        if (e == Event.push && fl.core.eventButton() == leftMouse && fl.core.eventClicks() == 1
            && onLineDoubleClick !is null)
        {
            string line = lineAt(fl.core.eventY());
            if (line.length)
                onLineDoubleClick(line);
            return 1;
        }
        return ret;
    }
}

unittest
{
    // A message about a line of a callback leads to its widget, through
    // the pieces of a real generatePieces().
    import std.algorithm : countUntil;
    import std.format : format;
    import std.string : lineSplitter;
    import fluid.code_writer : Writer;
    import fluid.function_node : FunctionNode;
    import fluid.widget_node : WidgetNode;
    import fluid.window_node : WindowNode;

    auto fn = new FunctionNode();
    fn.typeName = "Function";
    auto win = new WindowNode();
    win.typeName = "Window";
    win.instanceName = "win";
    win.w = 100; win.h = 100; win.hasXywh = true;
    auto btn = new WidgetNode();
    btn.typeName = "Button";
    btn.instanceName = "btn";
    btn.w = 50; btn.h = 20; btn.hasXywh = true;
    btn.callback = "undefinedThing++;";
    fn.addChild(win);
    win.addChild(btn);

    import fluid.code_piece : joinPieces, nodeAt;
    auto pieces = new Writer().generatePieces([cast(Node) fn]);
    string text = joinPieces(pieces);
    int lineOf(string what)
    {
        int i = 1;
        foreach (l; text.lineSplitter)
        {
            if (l.countUntil(what) >= 0) return i;
            i++;
        }
        assert(0, what);
    }

    CompilerMessage m;
    assert(parseCompilerMessage(format("bad.d(%d,17): Error: undefined identifier `undefinedThing`",
        lineOf("undefinedThing++")), m));
    assert(nodeAt(pieces, lineOffset(text, m.line, m.column)) is btn);
    assert(parseCompilerMessage(format("bad.d(%d,25): Error: none of the overloads", lineOf("btn.callback(")), m));
    assert(nodeAt(pieces, lineOffset(text, m.line, m.column)) is btn);
    assert(parseCompilerMessage(format("bad.d(%d,9): Error: x", lineOf("win.end()")), m));
    assert(nodeAt(pieces, lineOffset(text, m.line, m.column)) is win);
}
