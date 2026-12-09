// Ported from `fluid/widgets/Code_Viewer.h`/`.cxx` -- the view behind
// the Code Editor window's Source and Project tabs
// (`fluid/panels/code_editor_panel.fl`, via a `class {CodeEditor}` override).
//
// It is an `fl.piece_editor.PieceEditor` showing the generated code as
// the pieces the code writer produced (`fluid.code_piece`): only the
// parts the programmer wrote are editable (`fluid.code_editing`), and
// any other change, from a key, a paste, a drag or an undo, is taken
// back at once, with a beep. Shown as one text without pieces (the
// Project tab), it is read-only. Enter keeps the indentation of the
// line, and Tab inserts spaces up to the next multiple of four.
//
// It also marks the places a compiler reports (`markErrors()`): the
// messages about a line are a piece of their own after it (an
// annotation, not part of the code), and the text a message points at
// is marked in the piece holding it. Both move with the code they are
// about, as it is edited and as it is generated again (`showPieces()`).
//
// The node highlight has to stand out against the syntax-colored text,
// in three shades, a User setting (`codeBackgroundColor`,
// `codeHighlightColor`, `codeEditableColor`): by default the code is
// drawn on a gray, the highlighted code on white, and the editable
// parts of the highlighted code on a pale yellow.
// Editable text is told apart by its style letters: the style table
// holds every style twice, the second copy for editable text
// (`highlightData()`, `restyle()`).
module fluid.code_editor;

import fl;
import fluid.code_block : BlockKind;
import fluid.code_piece : Piece;
import fluid.node : Node;
import fluid.app_prefs : appPrefs;

/// The defaults of the colors below: a fixed light gray (224, 224, 224),
/// white, and the pale yellow of the color cube (255, 255, 191). None of
/// them changes with the desktop's colors.
enum Color defaultCodeBackgroundColor = rgbColor(0xe0, 0xe0, 0xe0);
enum Color defaultCodeHighlightColor = white;  /// ditto
enum Color defaultCodeEditableColor = cast(Color) 215;  /// ditto

/// The Code Editor's backgrounds (Settings > Style): of the code, of the
/// code of the selected node, and of the editable parts of that code.
Color codeBackgroundColor = defaultCodeBackgroundColor;
Color codeHighlightColor = defaultCodeHighlightColor;  /// ditto
Color codeEditableColor = defaultCodeEditableColor;  /// ditto

private CodeEditor[] editors_;

/// Loads the colors above from `appPrefs`, group `"code_editor"`.
void loadCodeEditorPrefs()
{
    auto p = new Preferences(appPrefs, "code_editor");
    int c;
    p.get("background_color", c, defaultCodeBackgroundColor); codeBackgroundColor = cast(Color) c;
    p.get("highlight_color", c, defaultCodeHighlightColor); codeHighlightColor = cast(Color) c;
    p.get("editable_color", c, defaultCodeEditableColor); codeEditableColor = cast(Color) c;
}

/// Saves the colors above to `appPrefs`.
void saveCodeEditorPrefs()
{
    auto p = new Preferences(appPrefs, "code_editor");
    p.set("background_color", cast(int) codeBackgroundColor);
    p.set("highlight_color", cast(int) codeHighlightColor);
    p.set("editable_color", cast(int) codeEditableColor);
    p.flush();
}

/// Redraws every `CodeEditor`, after a change of the colors above.
void redrawCodeEditors()
{
    foreach (v; editors_) v.redraw();
}

/// A `PieceEditor` of generated code, drawn on `codeBackgroundColor`,
/// with highlighted text on `codeHighlightColor` and its editable parts
/// on `codeEditableColor`.
class CodeEditor : PieceEditor!Piece
{
    /// Called for an Up, Down, Left or Right key without modifiers, before
    /// the cursor moves; returns true when it moved the cursor itself.
    bool delegate(int key) onArrow;

    /// Called when the view loses the keyboard focus.
    void delegate() onUnfocus;

    // The number of styles of the style table given to `highlightData()`:
    // the letter of a style plus this is the same style for editable
    // text. 0 without highlighting.
    private int editableOffset_;
    private bool drawingEditable_;  // the text `drawString()` draws is editable

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        editors_ ~= this;
    }

    override void draw()
    {
        const own = color();
        color(codeBackgroundColor);
        scope (exit) color(own);
        super.draw();
    }

    /// Installs `styleTable` followed by a copy of it for editable text.
    override void highlightData(TextBuffer styleBuffer, const(StyleTableEntry)[] styleTable,
        char unfinishedStyle, UnfinishedStyleCb unfinishedHighlightCB)
    {
        editableOffset_ = styleBuffer is null ? 0 : cast(int) styleTable.length;
        super.highlightData(styleBuffer, styleBuffer is null ? styleTable : styleTable ~ styleTable,
            unfinishedStyle, unfinishedHighlightCB);
    }

    /// The end of a highlighted line whose newline is editable takes the
    /// newline's style, so the editable color runs to the right edge.
    override int positionStyle(int lineStartPos, int lineLen, int lineIndex)
    {
        import std.algorithm : min;

        int style = super.positionStyle(lineStartPos, lineLen, lineIndex);
        if (!(style & styleFillMask) || !(style & styleHighlightMask) || lineStartPos == -1)
            return style;
        auto styles = styleBuffer();
        int pos = lineStartPos + min(lineIndex, lineLen);
        if (styles is null || pos >= styles.length()) return style;
        int letter = cast(ubyte) styles.byteAt(pos);
        if (isEditableLetter(letter))
            style = (style & ~(styleFillMask | styleLookupMask)) | letter;
        return style;
    }

    override void drawString(StyleFlags style, int X, int Y, int toX, const(char)[] str, int nChars)
    {
        drawingEditable_ = isEditableLetter(style & styleLookupMask);
        scope (exit) drawingEditable_ = false;
        super.drawString(style, X, Y, toX, str, nChars);
    }

    private bool isEditableLetter(int letter) const
    {
        return editableOffset_ > 0 && letter >= 'A' + editableOffset_
            && letter < 'A' + 2 * editableOffset_;
    }

    /// Highlighted text is drawn on `codeHighlightColor`, its editable
    /// parts on `codeEditableColor`, except text whose style has a
    /// background of its own (a compiler message line,
    /// `fl.d_syntax.styleMessage`), which keeps it.
    protected override Color highlightBackground(Color base, bool focused)
    {
        if (base != color()) return base;
        return drawingEditable_ ? codeEditableColor : codeHighlightColor;
    }

    // ---- The code ----

    /// Shows `text` as the code, one piece of no node, without any
    /// compiler messages or marks.
    void code(string text)
    {
        Piece p;
        p.text = text;
        pieces([p]);
    }

    /// The code shown, without the compiler messages shown among it.
    string code()
    {
        return document();
    }

    /// Shows `list`, the code a writer generated, changing only the part
    /// of the buffer that differs, so the view, the cursor and the
    /// highlight stay where they are around the change. The compiler
    /// messages and marks stay with the code they are about: a message
    /// after the same line of the same node's same code, a mark on the
    /// same text of it. One whose code is gone goes too.
    void showPieces(Piece[] list)
    {
        if (!hasErrors())
        {
            pieces(list);
            return;
        }
        auto old = pieces();
        Piece[] result = list.dup;
        foreach (ref p; result) p.marks = null;

        // Where each message and mark was: its code (`Key`), and for a
        // message the number of lines of that code's pieces before it,
        // for a mark its place in their text, and the marked text.
        int[Key] length, lines;
        struct Anchor { Key key; int at; string word; Piece annotation; }
        Anchor[] anchors;
        Key last;
        foreach (ref p; old)
        {
            if (p.annotation)
            {
                anchors ~= Anchor(last, lines.get(last, 0), null, cast(Piece) p);
                continue;
            }
            last = keyOf(p);
            int base = length.get(last, 0);
            foreach (m; p.marks)
                anchors ~= Anchor(last, base + m[0], p.text[m[0] .. m[1]]);
            length[last] = base + cast(int) p.text.length;
            lines[last] = lines.get(last, 0) + newlines(p.text);
        }

        // The same places in the new pieces, the last first, so the
        // splits don't move the places before them.
        foreach_reverse (a; anchors)
        {
            int count = 0, lineCount = 0;
            foreach (i, ref p; result)
            {
                if (p.annotation || keyOf(p) != a.key) continue;
                int len = cast(int) p.text.length, n = newlines(p.text);
                if (a.word is null && lineCount + n >= a.at && a.at > lineCount)
                {
                    // A message, after the code's line `a.at`.
                    int offset = 0;
                    for (int seen = lineCount; offset < len; offset++)
                        if (p.text[offset] == '\n' && ++seen == a.at) break;
                    size_t at = splitAt(result, i, offset + 1, true);
                    result.insertInPlace(at, a.annotation);
                    break;
                }
                if (a.word !is null && a.at >= count && a.at + a.word.length <= count + len)
                {
                    int s = a.at - count, e = s + cast(int) a.word.length;
                    if (p.text[s .. e] == a.word) result[i].marks ~= [s, e];
                    break;
                }
                count += len;
                lineCount += n;
            }
        }
        pieces(result);
    }

    /// The node whose code holds position `pos` of the view: the node
    /// that wrote the piece there (for a message, the piece before it);
    /// null in code no node wrote.
    Node nodeAt(int pos)
    {
        static import fluid.code_piece;
        return fluid.code_piece.nodeAt(pieces(), pos);
    }

    /// Where node `n`'s code is in the view: `which` 0 for all of it, from
    /// its opening code up to its closing code, 1 for its opening code, 2
    /// for its closing code (empty, after the opening code, for a node
    /// without any). False when the view shows no code of `n`.
    bool nodeStretch(Node n, int which, out int start, out int end)
    {
        import fluid.code_piece : positionsOf;

        auto at = n in positionsOf(pieces());
        if (at is null || at.opening.start < 0) return false;
        start = which == 2 ? at.closing.start : at.opening.start;
        end = which == 1 ? at.opening.end : at.closing.end;
        return true;
    }

    // ---- Compiler messages ----
    //
    // The messages about a line are an annotation piece after it, with
    // the messages (`Piece.messages`) and, while they are shown among the
    // code, their lines as its text; the indentation of the line they are
    // about is the piece's `indent`. The text a message points at is a
    // stretch of the piece holding it (`Piece.marks`). The line numbers
    // of the code and of the view, and each marked line's messages, are
    // worked out from the pieces after every change (`piecesChanged()`).

    private string[][int] errorLines_;   // the messages about each line of the code
    private int[2][] messageLines_;      // each annotation's first line in the view, and its number of lines
    private bool errorTooltips_ = true;
    private bool errorsInline_;

    /// Whether compiler messages are marked (`markErrors()`).
    bool hasErrors() const
    {
        foreach (ref p; pieces())
            if (p.annotation || p.marks.length) return true;
        return false;
    }

    /// The line in the view (counted from 1) of line `line` of the code.
    int viewLine(int line)
    {
        int v = line;
        foreach (m; messageLines_)
        {
            if (m[0] > v) break;
            v += m[1];
        }
        return v;
    }

    /// The line in the code (counted from 1) of line `line` of the view;
    /// 0 for a message line.
    int codeLine(int line)
    {
        int shift = 0;
        foreach (m; messageLines_)
        {
            if (line < m[0]) break;
            if (line < m[0] + m[1]) return 0;
            shift += m[1];
        }
        return line - shift;
    }

    /// Marks the places a compiler reports, one `ErrorMark` for each
    /// message, with positions and lines of the code (`code()`): the line
    /// gets a red line number, and the text from `start` to `end`, when
    /// given, is drawn red and underlined (`fl.d_syntax.styleError`).
    /// With `tooltips`, the mouse on a marked line, its line number or its
    /// text, shows the messages about that line in a tooltip. With
    /// `inline`, the messages are also shown among the code, each on a
    /// line of its own under the line it is about, dark red on light red
    /// (`fl.d_syntax.styleMessage`), without a line number of their own.
    /// Both show the messages as the compiler wrote them, each once.
    /// Replaces the marks of an earlier call; with no marks it removes
    /// them. Putting message lines in or taking them out keeps the top
    /// line, the node highlight and the cursor where they were in the
    /// code. The text marks and the colours of the message lines are in
    /// the style buffer of a highlighted view; a view without
    /// highlighting gets the line numbers, the message lines and the
    /// tooltips only.
    void markErrors(const(ErrorMark)[] marks, bool tooltips = true, bool inline = false)
    {
        import fluid.compiler_errors : lineOffset;
        import std.algorithm : canFind, sort;

        if (buffer() is null) return;
        errorTooltips_ = tooltips;
        errorsInline_ = inline;
        Piece[] list;
        foreach (ref p; pieces())
            if (!p.annotation)
            {
                list ~= cast(Piece) p;
                list[$ - 1].marks = null;
            }
        string src = code();

        // The marked text, in the piece holding its start.
        foreach (m; marks)
        {
            if (m.start < 0 || m.end <= m.start || m.end > src.length) continue;
            int pos = 0;
            foreach (ref p; list)
            {
                int end = pos + cast(int) p.text.length;
                if (m.start < end)
                {
                    int e = m.end < end ? m.end : end;
                    p.marks ~= [m.start - pos, e - pos];
                    break;
                }
                pos = end;
            }
        }

        // Each marked line's messages, each once.
        string[][int] lines;
        foreach (m; marks)
        {
            auto messages = m.line in lines;
            if (messages is null) lines[m.line] = m.message.length ? [m.message] : [];
            else if (m.message.length && !(*messages).canFind(m.message)) *messages ~= m.message;
        }
        auto marked = lines.keys;
        sort!"a > b"(marked); // the last first, so the splits don't move the lines before
        foreach (l; marked)
        {
            int start = lineOffset(src, l, 0);
            if (start < 0 || lines[l].length == 0) continue;
            int lineEnd = start;
            while (lineEnd < src.length && src[lineEnd] != '\n') lineEnd++;
            if (lineEnd == src.length) continue; // no line break to put them after
            int indentEnd = start;
            while (indentEnd < lineEnd && src[indentEnd] == ' ') indentEnd++;
            Piece note;
            note.annotation = true;
            note.messages = lines[l];
            note.indent = indentEnd - start;
            note.text = messageText(note);
            list.insertInPlace(codeSplit(list, lineEnd + 1), note);
        }
        pieces(list);
    }

    /// Shows the marks there are as `markErrors()` with `tooltips` and
    /// `inline` does.
    void errorDisplay(bool tooltips, bool inline)
    {
        errorTooltips_ = tooltips;
        errorsInline_ = inline;
        Piece[] list = (cast(Piece[]) pieces()).dup;
        foreach (ref p; list)
            if (p.annotation) p.text = messageText(p);
        pieces(list);
    }

    /// Takes all the marks away.
    void clearErrors()
    {
        markErrors(null, errorTooltips_, errorsInline_);
    }

    /// The text of annotation `note`: its messages, each on a line of its
    /// own, indented as the line they are about, while they are shown
    /// among the code; empty otherwise.
    private string messageText(const ref Piece note)
    {
        import std.array : appender, replicate;

        if (!errorsInline_) return "";
        auto text = appender!string();
        foreach (message; note.messages)
            text ~= " ".replicate(note.indent) ~ message ~ "\n";
        return text[];
    }

    /// Which code a piece belongs to, for finding a message's place again
    /// in newly generated code.
    private static struct Key
    {
        Node node;
        bool closing, editable, elsewhere;
        BlockKind block;

        bool opEquals(const Key k) const
        {
            return node is k.node && closing == k.closing && editable == k.editable
                && elsewhere == k.elsewhere && block == k.block;
        }

        size_t toHash() const nothrow @trusted
        {
            return (cast(size_t) cast(void*) node) ^ (closing * 2 + editable * 4 + elsewhere * 8 + block * 16);
        }
    }

    private static int newlines(string text)
    {
        int n = 0;
        foreach (c; text) if (c == '\n') n++;
        return n;
    }

    private static Key keyOf(const ref Piece p)
    {
        return Key(cast(Node) p.node, p.closing, p.editable, p.elsewhere, p.block);
    }

    /// Splits `list[i]` at `offset` when that is inside it; returns the
    /// index of the piece starting there. With `lineEnd`, the first part
    /// ends in a line break that stays.
    private static size_t splitAt(ref Piece[] list, size_t i, int offset, bool lineEnd)
    {
        if (offset <= 0) return i;
        if (offset >= list[i].text.length) return i + 1;
        Piece second = list[i];
        second.text = list[i].text[offset .. $];
        second.marks = null;
        int[2][] firstMarks;
        foreach (m; list[i].marks)
        {
            if (m[1] <= offset) firstMarks ~= m;
            else if (m[0] >= offset) second.marks ~= [m[0] - offset, m[1] - offset];
        }
        list[i].text = list[i].text[0 .. offset];
        list[i].marks = firstMarks;
        list[i].keepsNewline = lineEnd && list[i].editable;
        list.insertInPlace(i + 1, second);
        return i + 1;
    }

    /// Splits the piece of `list` (without annotations) holding position
    /// `pos` of the code there; returns the index of the piece starting
    /// there.
    private static size_t codeSplit(ref Piece[] list, int pos)
    {
        int start = 0;
        foreach (i, ref p; list)
        {
            int end = start + cast(int) p.text.length;
            if (pos < end) return splitAt(list, i, pos - start, true);
            start = end;
        }
        return list.length;
    }

    /// A change typed into piece `i` moves its marks along: a mark after
    /// it moves with its text, a mark it touches goes.
    protected override void pieceEdited(size_t i, int start, int end, int inserted)
    {
        auto p = &pieceRef(i);
        if (p.marks.length == 0) return;
        int[2][] kept;
        int delta = inserted - (end - start);
        foreach (m; p.marks)
        {
            if (m[1] <= start) kept ~= m;
            else if (m[0] >= end && (m[0] > start || start == end)) kept ~= [m[0] + delta, m[1] + delta];
        }
        p.marks = kept;
    }

    /// After every change: works out each marked line's messages and the
    /// message lines of the view, and colours the text.
    protected override void piecesChanged()
    {
        import std.algorithm : canFind;

        errorLines_ = null;
        messageLines_ = null;
        int codeLines = 0, viewLines = 0;
        foreach (ref p; pieces())
        {
            int newlines = 0;
            foreach (c; p.text) if (c == '\n') newlines++;
            if (p.annotation)
            {
                auto list = codeLines in errorLines_;
                if (list is null) errorLines_[codeLines] = p.messages.dup;
                else foreach (m; p.messages) if (!(*list).canFind(m)) *list ~= m;
                if (newlines) messageLines_ ~= [viewLines + 1, newlines];
            }
            else
                codeLines += newlines;
            viewLines += newlines;
        }
        restyle();
    }

    /// Colours the view's text: the code as D, with the marked stretches
    /// in the error style and the message lines in theirs, and the text
    /// of editable pieces in the copies of those styles for editable text.
    /// A view without highlighting has no style buffer and is left alone.
    private void restyle()
    {
        import fl.d_syntax : styleParse, styleError, styleMessage;

        auto styles = styleBuffer();
        if (styles is null) return;
        string src = code();
        auto codeStyle = new char[src.length];
        styleParse(src, codeStyle);
        int length = buffer().length();
        auto style = new char[length];
        size_t c = 0, v = 0;
        foreach (ref p; pieces())
        {
            size_t n = p.text.length;
            if (v + n > length) break;
            if (p.annotation)
                style[v .. v + n] = styleMessage;
            else
            {
                style[v .. v + n] = codeStyle[c .. c + n];
                foreach (m; p.marks)
                    if (m[0] < m[1] && m[1] <= n) style[v + m[0] .. v + m[1]] = styleError;
                if (p.editable && editableOffset_ > 0)
                    foreach (ref s; style[v .. v + n])
                        if (s >= 'A' && s < 'A' + editableOffset_) s = cast(char)(s + editableOffset_);
                c += n;
            }
            v += n;
        }
        styles.replace(0, styles.length(), cast(string) style);
        redisplayRange(0, length);
        redraw();
    }

    protected override Color linenumberColor(int line)
    {
        return codeLine(line) in errorLines_ ? rgbColor(0xe0, 0x00, 0x00) : super.linenumberColor(line);
    }

    protected override string linenumberText(int line)
    {
        int c = codeLine(line);
        return c == 0 ? "" : super.linenumberText(c);
    }

    override int handle(Event event)
    {
        if ((event == Event.move || event == Event.enter) && errorTooltips_ && errorLines_.length)
            errorTip();
        if (buffer() is null) return super.handle(event);

        if (event == Event.keyDown && onArrow !is null
            && (fl.core.eventState() & (stateShift | stateCtrl | stateAlt | stateMeta)) == 0)
        {
            int key = fl.core.eventKey();
            if ((key == up || key == down || key == left || key == right) && onArrow(key))
            {
                noteCursor();
                return 1;
            }
        }
        int r = super.handle(event);
        if (event == Event.unfocus && onUnfocus !is null) onUnfocus();
        return r;
    }

    /// Enter keeps the line's indentation; Tab inserts spaces up to the
    /// next multiple of four. Returns false for any other key.
    protected override bool editKey()
    {
        int key = fl.core.eventKey();
        if ((fl.core.eventState() & (stateShift | stateCtrl | stateAlt | stateMeta)) != 0) return false;
        if (key != enter && key != kpEnter && key != tab) return false;
        auto b = buffer();
        if (b.selected())
        {
            int s0, s1;
            b.selectionPosition(s0, s1);
            b.remove(s0, s1);
            insertPosition(s0);
        }
        int pos = insertPosition();
        int start = b.lineStart(pos);
        string text;
        if (key == tab)
        {
            text = "    "[0 .. 4 - (pos - start) % 4];
        }
        else
        {
            int e = start;
            while (e < pos && (b.byteAt(e) == ' ' || b.byteAt(e) == '\t')) e++;
            text = "\n" ~ b.textRange(start, e);
        }
        insert(text);
        showInsertPosition();
        return true;
    }

    /// The messages about the code line at `y` in the window (its text or
    /// its line number), one per line; null on any other line, a message
    /// line included. `lineY` and `lineH` give that line's place in the
    /// widget.
    string errorsAt(int y, out int lineY, out int lineH)
    {
        static import fl.draw;
        import std.array : join;

        if (buffer() is null || errorLines_.length == 0) return null;
        lineH = fl.draw.height(textfont(), textsize());
        int start = buffer().lineStart(xyToPosition(x(), y));
        int X, Y;
        if (!positionToXy(start, X, Y) || y < Y || y >= Y + lineH) return null;
        auto list = codeLine(buffer().countLines(0, start) + 1) in errorLines_;
        if (list is null) return null;
        lineY = Y - this.y();
        return (*list).join("\n");
    }

    /// Shows the messages about the line under the mouse in a tooltip;
    /// on other lines, the widget's own tooltip, if it has one.
    private void errorTip()
    {
        static import fl.tooltip;
        int lineY, lineH;
        string tip = errorsAt(fl.core.eventY(), lineY, lineH);
        if (tip.length)
            fl.tooltip.enterArea(this, 0, lineY, w(), lineH, tip);
        else
            fl.tooltip.enterArea(this, 0, 0, w(), h(), tooltip());
    }
}

private void insertInPlace(ref Piece[] list, size_t i, Piece p)
{
    static import std.array;
    std.array.insertInPlace(list, i, p);
}

/// One compiler message for `CodeEditor.markErrors()`: the line it is
/// about (counted from 1), the text it points at (`start` to `end`, or
/// -1 for none), and the message.
struct ErrorMark
{
    int line;
    int start = -1;
    int end = -1;
    string message;
}

unittest
{
    // Marked lines get a red number; a marked range the error style,
    // which the next call replaces by the text's own styles again.
    import fl.d_syntax : styleError;
    import fluid.code_highlight : enableHighlighting;

    FlGroup.current(null);
    auto v = new CodeEditor(0, 0, 200, 100);
    FlGroup.current(null);
    v.code("int a;\nfoo(b);\n");
    enableHighlighting(v);

    v.markErrors([ErrorMark(2, 7, 10, "Error: undefined identifier `foo`"),
        ErrorMark(2, 10, 11, "Error: none of the overloads"),
        ErrorMark(2, 7, 10, "Error: undefined identifier `foo`")]);
    assert(v.linenumberColor(2) == rgbColor(0xe0, 0x00, 0x00));
    assert(v.linenumberColor(1) == v.linenumberFgcolor());
    assert(v.styleBuffer().textRange(7, 11) == [styleError, styleError, styleError, styleError]);
    assert(v.styleBuffer().byteAt(11) != styleError);
    // A line's messages, each once, in the order the compiler gave them.
    assert(v.errorLines_[2] == ["Error: undefined identifier `foo`", "Error: none of the overloads"]);
    // Not shown among the code: the text is the code.
    assert(v.buffer().text() == "int a;\nfoo(b);\n");

    // A message without a column marks the line only.
    v.markErrors([ErrorMark(1, -1, -1, "Deprecation: d")]);
    assert(v.linenumberColor(1) == rgbColor(0xe0, 0x00, 0x00));
    assert(v.linenumberColor(2) == v.linenumberFgcolor());
    assert(v.styleBuffer().byteAt(7) != styleError);

    v.markErrors(null);
    assert(v.linenumberColor(1) == v.linenumberFgcolor());
    assert(v.errorLines_.length == 0 && !v.hasErrors());
    int lineY, lineH;
    assert(v.errorsAt(0, lineY, lineH) is null);
}

unittest
{
    // Inline messages: lines of the view under the code line, with their
    // own style and no line number; lines translate both ways, and taking
    // them out gives the code back.
    import fl.d_syntax : styleError, styleMessage;
    import fluid.code_highlight : enableHighlighting;

    FlGroup.current(null);
    auto v = new CodeEditor(0, 0, 200, 100);
    FlGroup.current(null);
    enableHighlighting(v);
    v.code("void f()\n{\n    foo();\n}\n");
    // "    foo();" is line 3, at 11; foo at 15 .. 18; line 4 starts at 22.
    v.markErrors([ErrorMark(3, 15, 18, "Error: undefined identifier `foo`")], true, true);
    enum msg = "    Error: undefined identifier `foo`\n";
    assert(v.buffer().text() == "void f()\n{\n    foo();\n" ~ msg ~ "}\n");
    assert(v.code() == "void f()\n{\n    foo();\n}\n");
    assert(v.styleBuffer().textRange(15, 18) == [styleError, styleError, styleError]);
    assert(v.styleBuffer().byteAt(22) == styleMessage);
    assert(v.styleBuffer().byteAt(22 + cast(int) msg.length - 1) == styleMessage);
    // The closing brace after the message, with its backticks, is code.
    assert(v.styleBuffer().byteAt(22 + cast(int) msg.length) != styleMessage);
    assert(v.styleBuffer().byteAt(22 + cast(int) msg.length)
        == v.styleBuffer().byteAt(9)); // as the opening brace

    assert(v.viewLine(3) == 3 && v.viewLine(4) == 5);
    assert(v.codeLine(4) == 0 && v.codeLine(5) == 4);
    import std.format : format;
    assert(v.linenumberText(4) == "");
    assert(v.linenumberText(5) == format(v.linenumberFormat(), 4));
    assert(v.linenumberColor(3) == rgbColor(0xe0, 0x00, 0x00));
    assert(v.linenumberColor(4) == v.linenumberFgcolor());
    assert(v.nodeAt(25) is null);

    // Without inline: the code alone, the marks stay.
    v.errorDisplay(true, false);
    assert(v.buffer().text() == "void f()\n{\n    foo();\n}\n");
    assert(v.styleBuffer().textRange(15, 18) == [styleError, styleError, styleError]);
    assert(v.viewLine(4) == 4 && v.codeLine(4) == 4 && v.linenumberColor(3) == rgbColor(0xe0, 0x00, 0x00));

    // New code clears the marks.
    v.markErrors([ErrorMark(3, 15, 18, "Error: x")], true, true);
    v.code("int a;\n");
    assert(v.buffer().text() == "int a;\n" && v.linenumberColor(1) == v.linenumberFgcolor());
}

unittest
{
    // A message stays after its line of its node's code while that code
    // is edited and generated again; a mark moves with its text, and goes
    // when its text is typed in.
    import fluid.code_highlight : enableHighlighting;
    import fluid.code_writer : Writer;
    import fluid.project_reader : Reader;
    import std.string : indexOf;
    import fl.d_syntax : styleError, styleTable;

    // The error style in editable text: its copy for editable text.
    const char e = cast(char)(styleError + styleTable(14).length);
    auto roots = new Reader("version 1.0000\nFunction {} {open\n} {\n"
        ~ "  Fl_Window w {open\n    xywh {0 0 100 50}\n  } {\n    Fl_Button b {\n"
        ~ "      callback {int x;\nfoo(x);}\n      xywh {5 5 40 20}\n    }\n  }\n}\n").readProject();
    auto btn = roots[0].children[0].children[0];

    FlGroup.current(null);
    auto v = new CodeEditor(0, 0, 200, 100);
    FlGroup.current(null);
    enableHighlighting(v);
    v.showPieces(new Writer().generatePieces(roots, "."));
    string src = v.code();
    int foo = cast(int) src.indexOf("foo(x)");
    int line = 1;
    foreach (c; src[0 .. foo]) if (c == '\n') line++;
    v.markErrors([ErrorMark(line, foo, foo + 3, "Error: foo"), ErrorMark(line - 1, -1, -1, "Note: x")], true, true);
    // The callback is three pieces now: its first line, then its message,
    // then its second line, then the second line's message.
    int[] callback;
    foreach (i, ref p; v.pieces)
        if (p.node is btn && p.block == BlockKind.widgetCallback && p.editable && !p.annotation) callback ~= cast(int) i;
    assert(callback.length == 2 && v.pieces[callback[0] + 1].annotation);
    assert(v.pieces[callback[0]].keepsNewline);

    // Typed before the marked word: the mark moves with it.
    int at = v.pieceStart(callback[1]) + cast(int) v.pieces[callback[1]].text.indexOf("foo");
    string before = v.buffer().text();
    v.buffer().insert(at, "bar(); ");
    v.guardChange(before, at, false, 0, 0);
    assert(v.styleBuffer().textRange(at + 7, at + 10) == [e, e, e]);

    // Generated again, with a line more above it: the messages stay
    // after their lines.
    btn.callback = "int x;\nbar(); foo(x);";
    roots[0].children[0].instanceName = "win";
    v.showPieces(new Writer().generatePieces(roots, "."));
    string text = v.buffer().text();
    assert(text.indexOf("    int x;\n                Note: x\n") > 0, text);
    assert(text.indexOf("bar(); foo(x);\n                Error: foo\n") > 0, text);
    at = cast(int) text.indexOf("foo(x)");
    assert(v.styleBuffer().textRange(at, at + 3) == [e, e, e]);

    // Typing in the marked word: the mark goes, the message stays.
    before = v.buffer().text();
    v.buffer().insert(at + 1, "d");
    v.guardChange(before, at + 1, false, 0, 0);
    assert(v.styleBuffer().byteAt(at) != e && v.hasErrors());

    // A change across a message is taken back.
    before = v.buffer().text();
    int note = cast(int) text.indexOf("Note");
    v.buffer().remove(note - 10, note + 3);
    v.guardChange(before, note - 10, false, 0, 0);
    assert(v.buffer().text() == before);
}

unittest
{
    // Typing at the end of a line of code before a message goes into the
    // code; the message line itself, and the line break before it, are
    // fixed.
    import fluid.code_highlight : enableHighlighting;

    FlGroup.current(null);
    auto v = new CodeEditor(0, 0, 200, 100);
    FlGroup.current(null);
    enableHighlighting(v);
    Piece open, block, close;
    open.text = "{\n";
    block.text = "    foo();\n";
    block.editable = true;
    block.keepsNewline = true;
    close.text = "}\n";
    v.pieces([open, block, close]);
    v.markErrors([ErrorMark(2, 6, 9, "Error: foo")], true, true);
    enum withMessage = "{\n    foo();\n    Error: foo\n}\n";
    assert(v.buffer().text() == withMessage);
    string before = v.buffer().text();
    v.buffer().insert(16, "x"); // in the message line
    v.guardChange(before, 16, false, 0, 0);
    assert(v.buffer().text() == withMessage);
    // The message keeps its colours, and the error mark its own.
    {
        import fl.d_syntax : styleError, styleMessage, styleTable;
        const char m = styleMessage, e = cast(char)(styleError + styleTable(14).length);
        assert(v.styleBuffer().textRange(13, 24) == [m, m, m, m, m, m, m, m, m, m, m]);
        assert(v.styleBuffer().textRange(6, 9) == [e, e, e]);
    }
    v.buffer().remove(12, 13); // the newline before it
    v.guardChange(before, 12, false, 0, 0);
    assert(v.buffer().text() == withMessage);
    v.buffer().insert(13, "x"); // after that newline, before the message
    v.guardChange(before, 13, false, 0, 0);
    assert(v.buffer().text() == withMessage);

    v.buffer().insert(12, " bar();");
    v.guardChange(before, 12, false, 0, 0);
    assert(v.buffer().text() == "{\n    foo(); bar();\n    Error: foo\n}\n");
    assert(v.code() == "{\n    foo(); bar();\n}\n");

    // markErrors() without marks takes them away.
    v.markErrors(null, true, true);
    assert(!v.hasErrors() && v.buffer().text() == v.code());
}

unittest
{
    // A node's code in the view: all of it, its opening code, its closing
    // code; the node at a position.
    import fluid.code_writer : Writer;
    import fluid.project_reader : Reader;

    auto roots = new Reader("version 1.0000\nFunction {} {open\n} {\n"
        ~ "  Fl_Window w {open\n    xywh {0 0 100 50}\n  } {\n    Fl_Button b {\n"
        ~ "      xywh {5 5 40 20}\n    }\n  }\n}\n").readProject();
    auto win = roots[0].children[0], btn = win.children[0];
    FlGroup.current(null);
    auto v = new CodeEditor(0, 0, 200, 100);
    FlGroup.current(null);
    v.showPieces(new Writer().generatePieces(roots, "."));
    int s, e, s1, e1, s2, e2;
    assert(v.nodeStretch(win, 0, s, e) && v.nodeStretch(win, 1, s1, e1) && v.nodeStretch(win, 2, s2, e2));
    string text = v.buffer().text();
    import std.algorithm : canFind, startsWith;
    assert(s == s1 && e == e2 && e1 <= s2);
    assert(text[s1 .. e1].canFind("w = new Window(100, 50);") && !text[s1 .. e1].canFind("Button"));
    assert(text[s2 .. e2].canFind("w.end();") && text[e1 .. s2].canFind("b = new Button"));
    int b0, b1;
    assert(v.nodeStretch(btn, 0, b0, b1) && v.nodeAt(b0) is btn && v.nodeAt(s) is win);
}

unittest
{
    // Three shades: the editable text of the highlighted code on the
    // display's own color, the rest of it on a lighter gray than the
    // text outside it.
    import fluid.code_highlight : enableHighlighting;
    import fluid.code_writer : Writer;
    import fluid.project_reader : Reader;
    import std.string : indexOf;

    auto roots = new Reader("version 1.0000\nFunction {} {open\n} {\n"
        ~ "  Fl_Window w {open\n    xywh {0 0 100 50}\n  } {\n    Fl_Button b {\n"
        ~ "      callback {int x;\nfoo(x);}\n      xywh {5 5 40 20}\n    }\n  }\n}\n").readProject();

    FlGroup.current(null);
    auto v = new CodeEditor(0, 0, 200, 100);
    FlGroup.current(null);
    enableHighlighting(v);
    v.showPieces(new Writer().generatePieces(roots, "."));
    string src = v.code();
    int code = cast(int) src.indexOf("foo(x)");
    int fixed = cast(int) src.indexOf("callback");
    assert(code > 0 && fixed > 0);
    v.buffer().highlight(0, cast(int) src.length);

    int styleAt(int pos)
    {
        int start = v.buffer().lineStart(pos);
        return v.positionStyle(start, v.buffer().lineEnd(pos) - start, pos - start);
    }
    v.drawingEditable_ = v.isEditableLetter(styleAt(code) & styleLookupMask);
    assert(v.highlightBackground(v.color(), true) == codeEditableColor);
    v.drawingEditable_ = v.isEditableLetter(styleAt(fixed) & styleLookupMask);
    assert(v.highlightBackground(v.color(), true) == codeHighlightColor);

    // The end of the callback's last line, whose newline is editable,
    // takes the editable style; the end of a fixed line does not.
    int eol = v.buffer().lineEnd(code), start = v.buffer().lineStart(code);
    assert(v.isEditableLetter(v.positionStyle(start, eol - start, eol - start + 3) & styleLookupMask));
    eol = v.buffer().lineEnd(fixed); start = v.buffer().lineStart(fixed);
    assert(v.positionStyle(start, eol - start, eol - start + 3) & styleFillMask);
}
