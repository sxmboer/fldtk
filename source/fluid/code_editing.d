/**
 * Editing in the Code Editor's Source tab (`panels/code_editor_panel.fl`).
 *
 * The generated code stays a valid design, so only the code the
 * programmer wrote can be edited there: each Code node's text, each
 * callback, each widget's setup and finalize code, each node's comment
 * and each Comment node's text. The view (`fluid.code_editor.CodeEditor`)
 * shows the pieces the code writer produced (`fluid.code_piece`), and
 * only these parts are editable pieces; everything else, the code the
 * design generates and the braces around each part of it, is fixed. A
 * part is its node's editable pieces of that kind (`fluid.code_block.
 * BlockKind`): one piece, or several when compiler messages are shown
 * among its lines.
 *
 * A widget's position, size and label, its constructor's arguments in
 * its construction line, are edited the same way: each keystroke that
 * leaves a valid argument list goes into the widget, and the design
 * window shows it; when the cursor leaves an invalid list, it goes back
 * to the widget's values, with a beep. A Conditional node's header, in
 * its line before the opening brace, is edited the same way: an empty
 * header, or one broken over lines, goes back to the last valid one.
 * So do a named Function's return type and its signature, the name
 * and parameters; a signature without a valid name or with unbalanced
 * parentheses goes back too, and a new function name is renamed in
 * all the project's code when the cursor leaves it. A Class node's
 * name and base class are edited the same way; a new class name is
 * renamed wherever the project names the class.
 * A named widget's name, in its construction line, is edited the same
 * way too. When the cursor leaves it, the new name is renamed in all
 * the project's code (`renameInProject()`); a name that isn't a valid
 * identifier is taken back, with a beep.
 *
 * While the Code Editor's Follow light button is on, the tree selection
 * follows the cursor: putting the cursor in another node's code, with
 * a click or a key, selects that node, and entering a widget's part
 * shows its tab and page in the properties panel (`ceOnBlockEntered`).
 * The arrow keys skip the fixed code and the message lines: Up on the
 * first line of a part, or Left at its start, goes to the end of the
 * previous part, Down on its last line or Right at its end to the start
 * of the next one; from fixed code, Up and Down go to the nearest part
 * in that direction.
 *
 * Every keystroke in a part goes into its node at once
 * (`ceOnBlockEdited`), so the properties panel shows it too; the
 * keystrokes of one visit to a part are one undo step. The code
 * around the part stays as it is until the cursor leaves the part,
 * the Code Editor loses the keyboard focus, or anything reads the project
 * (`ceApplyEdit()`, from `gui_main.d`'s `flushTextWidgets()`): then the
 * code is generated again.
 */
module fluid.code_editing;

import fl;

import code_editor_panel : ceSource, ceCurrent_, ceFollow, ceOnReveal, ceFromView_, ceRoots_, codeEditorRefreshCurrent;
import fluid.code_block : BlockKind, blockText, blockToNodeText, functionName, isSignature, isWidgetName,
    renameClassInProject, renameInProject, setBlockText,
    setCtorArgs;
import fluid.widget_node : WidgetNode;
import fluid.code_editor : CodeEditor;
import fluid.node : Node;

/// Set once by `gui_main.d`: stores `text` as the node's text of kind
/// `kind` and updates what shows it, except the Code Editor. Called for
/// every keystroke; `session` is the same object for the keystrokes of
/// one visit to a block, which make one undo step.
void delegate(Node, BlockKind, string text, Object session) ceOnBlockEdited;

/// Called when the cursor enters another block, after its node is
/// selected: the properties panel shows the block's page.
void delegate(Node, BlockKind) ceOnBlockEntered;

/// One part of the programmer's code in the view: the editable pieces
/// of node `node`'s part `kind`, which a compiler message shown among
/// its lines can split in several, each `[start, last]` in the view, from
/// its first position to the last one the cursor can have in it (before
/// a newline that stays).
private struct Part
{
    Node node;
    BlockKind kind;
    int[2][] spans;

    int start() const { return spans[0][0]; }
    int last() const { return spans[$ - 1][1]; }

    /// The span holding view position `pos`; -1 for none.
    ptrdiff_t spanAt(int pos) const
    {
        foreach (i, sp; spans)
            if (pos >= sp[0] && pos <= sp[1]) return i;
        return -1;
    }
}

private Node editedNode_;     // the part edited since the code was generated
private BlockKind editedKind_;
private Object session_;      // the undo session of the keystrokes in it
private Node enteredNode_;    // the part the cursor last entered
private BlockKind enteredKind_;
private string oldName_;      // a renamed widget's name before the visit
private bool invalid_;        // the edited arguments or header aren't valid

private CodeEditor view()
{
    return cast(CodeEditor) ceSource;
}

/// Makes `v` the editable Source view.
void ceAttachEditing(CodeEditor v)
{
    v.onPieceEdited = (size_t i) { edited(i); };
    v.onArrow = (int key) => arrow(key);
    v.onCursor = () { cursorMoved(); };
    v.onUnfocus = () { ceApplyEdit(); };
}

/// The parts of the programmer's code in the view, in its order.
private Part[] parts()
{
    Part[] list;
    auto v = view();
    int pos = 0;
    foreach (ref p; v.pieces())
    {
        int end = pos + cast(int) p.text.length;
        if (p.editable && !p.annotation)
        {
            int last = p.keepsNewline ? end - 1 : end;
            Node n = cast(Node) p.node;
            if (list.length && list[$ - 1].node is n && list[$ - 1].kind == p.block)
            {
                if (list[$ - 1].spans[$ - 1][1] == pos) list[$ - 1].spans[$ - 1][1] = last;
                else list[$ - 1].spans ~= [pos, last];
            }
            else
                list ~= Part(n, p.block, [[pos, last]]);
        }
        pos = end;
    }
    return list;
}

/// The part holding view position `pos` in `list`; -1 if none.
private ptrdiff_t partAt(const(Part)[] list, int pos)
{
    foreach (i, ref b; list)
        if (b.spanAt(pos) >= 0) return i;
    return -1;
}

/// The text of node `n`'s part `kind` in the view, and the indentation
/// the writer gave its lines; false when the view doesn't show it.
private bool partText(Node n, BlockKind kind, out string text, out int indent)
{
    bool found;
    foreach (ref p; view().pieces())
        if (p.editable && !p.annotation && p.node is n && p.block == kind)
        {
            if (!found) indent = p.indent;
            found = true;
            text ~= p.text;
        }
    return found;
}

/// Forgets the part being edited, when the Source tab gets code that
/// isn't the design's.
void ceClearBlocks()
{
    editedNode_ = null;
}

/// Ends the editing of a part: the code around it is generated again.
/// Returns whether a part had been edited.
bool ceApplyEdit()
{
    if (editedNode_ is null || view() is null) return false;
    Node node = editedNode_;
    BlockKind kind = editedKind_;
    editedNode_ = null;
    if (kind == BlockKind.name && session_ !is null)
    {
        string name = node.instanceName;
        if (!isWidgetName(name))
        {
            setBlockText(node, BlockKind.name, oldName_);
            fl.core.beep();
        }
        else if (name != oldName_)
            renameInProject(ceRoots_, oldName_, name);
        if (ceOnBlockEdited !is null)
            ceOnBlockEdited(node, BlockKind.name, node.instanceName, session_);
    }
    if (kind == BlockKind.signature && session_ !is null)
    {
        // A new function name: its calls follow.
        string from = functionName(oldName_), to = functionName(node.instanceName);
        if (from != to && isWidgetName(from) && isWidgetName(to))
        {
            renameInProject(ceRoots_, from, to);
            if (ceOnBlockEdited !is null)
                ceOnBlockEdited(node, BlockKind.signature, node.instanceName, session_);
        }
    }
    if (kind == BlockKind.className && session_ !is null && node.instanceName != oldName_)
    {
        // A new class name: everything that names the class follows.
        renameClassInProject(ceRoots_, oldName_, node.instanceName);
        if (ceOnBlockEdited !is null)
            ceOnBlockEdited(node, BlockKind.className, node.instanceName, session_);
    }
    if (invalid_) fl.core.beep();
    invalid_ = false;
    session_ = null;
    codeEditorRefreshCurrent();
    return true;
}

/// A keystroke landed in piece `i`: its part, as it stands in the view,
/// goes into its node.
private void edited(size_t i)
{
    auto p = view().pieces()[i];
    Node n = cast(Node) p.node;
    if (n is null) return;
    editedNode_ = n;
    editedKind_ = p.block;
    string code;
    int indent;
    if (!partText(n, p.block, code, indent)) return;
    storePart(n, p.block, code, indent);
}

/// Stores `code`, the text of node `n`'s part `kind` in the view, in the
/// node.
private void storePart(Node n, BlockKind kind, string code, int indent)
{
    string text = blockToNodeText(n, kind, code, indent);
    if (kind == BlockKind.args)
    {
        auto wn = cast(WidgetNode) n;
        invalid_ = wn is null || !setCtorArgs(wn, text, false);
        if (invalid_) return;
    }
    if (kind == BlockKind.className)
    {
        invalid_ = !isWidgetName(text);
        if (invalid_) return;
    }
    if (kind == BlockKind.header || kind == BlockKind.returnType || kind == BlockKind.baseClass)
    {
        import std.string : indexOf, strip;
        invalid_ = (kind == BlockKind.header && text.strip.length == 0) || text.indexOf('\n') >= 0;
        if (invalid_) return;
    }
    if (kind == BlockKind.signature)
    {
        invalid_ = !isSignature(text);
        if (invalid_) return;
    }
    invalid_ = false;
    if (text == blockText(n, kind)) return;
    if (session_ is null)
    {
        session_ = new Object();
        oldName_ = n.instanceName;
    }
    if (ceOnBlockEdited !is null) ceOnBlockEdited(n, kind, text, session_);
}

/// The start of the line holding position `pos` of `text`.
private int lineStartOf(string text, int pos)
{
    while (pos > 0 && text[pos - 1] != '\n') pos--;
    return pos;
}

/// The end (the newline) of the line holding position `pos` of `text`.
private int lineEndOf(string text, int pos)
{
    while (pos < text.length && text[pos] != '\n') pos++;
    return pos;
}

/// Whether view position `pos` is on a line of compiler messages.
private bool onMessageLine(int pos)
{
    int start = 0;
    foreach (ref p; view().pieces())
    {
        int end = start + cast(int) p.text.length;
        if (pos < end) return p.annotation;
        start = end;
    }
    return false;
}

/// The start of the line of code before (`step` -1) or after (+1) the
/// one holding `pos`, skipping lines of compiler messages; -1 for none.
private int nextCodeLine(string text, int pos, int step)
{
    int line = lineStartOf(text, pos);
    do
    {
        if (step < 0)
        {
            if (line == 0) return -1;
            line = lineStartOf(text, line - 1);
        }
        else
        {
            int e = lineEndOf(text, line);
            if (e >= text.length) return -1;
            line = e + 1;
        }
    }
    while (onMessageLine(line));
    return line;
}

/// Where the cursor goes on the line starting at `line`, in `column`, if
/// part `b` has text on that line: within the part, and on a character.
private int onLine(string text, const ref Part b, int line, int column)
{
    import std.algorithm : max, min;

    int e = lineEndOf(text, line);
    foreach (sp; b.spans)
    {
        if (sp[0] > e || sp[1] < line) continue;
        int pos = min(max(line + column, sp[0]), e, sp[1]);
        while (pos > sp[0] && pos < text.length && (text[pos] & 0xC0) == 0x80) pos--;
        return pos;
    }
    return -1;
}

private bool arrow(int key)
{
    auto v = view();
    string text = v.buffer().text();
    int pos = v.insertPosition();
    auto list = parts();
    ptrdiff_t i = partAt(list, pos);
    int column = pos - lineStartOf(text, pos);
    ptrdiff_t target = -1;
    if (key == up || key == down)
    {
        int step = key == up ? -1 : 1;
        if (i >= 0)
        {
            int line = nextCodeLine(text, pos, step);
            int to = line < 0 ? -1 : onLine(text, list[i], line, column);
            if (to >= 0)
            {
                place(v, to);
                return true;
            }
            target = i + step;
        }
        else if (key == up)
            foreach_reverse (j, ref b; list) { if (b.last < pos) { target = j; break; } }
        else
            foreach (j, ref b; list) if (b.start > pos) { target = j; break; }
    }
    else
    {
        if (i < 0) return false;
        auto spans = list[i].spans;
        ptrdiff_t j = list[i].spanAt(pos);
        if (key == left)
        {
            if (pos > spans[j][0]) return false;
            if (j > 0) { place(v, spans[j - 1][1]); return true; }
            target = i - 1;
        }
        else
        {
            if (pos < spans[j][1]) return false;
            if (j + 1 < spans.length) { place(v, spans[j + 1][0]); return true; }
            target = i + 1;
        }
    }
    // No part that way: the cursor stays in its part.
    if (target < 0 || target >= list.length) return i >= 0;

    Node node = list[target].node;
    BlockKind kind = list[target].kind;
    ceApplyEdit(); // may generate the code again
    text = v.buffer().text();
    foreach (ref b; parts())
    {
        if (b.node !is node || b.kind != kind) continue;
        int newPos;
        if (key == left) newPos = b.last;
        else if (key == right) newPos = b.start;
        else
        {
            // The same column, on the part's last line (Up) or first
            // (Down).
            int at = key == up ? b.last : b.start;
            newPos = onLine(text, b, lineStartOf(text, at), column);
            if (newPos < 0) newPos = at;
        }
        place(v, newPos);
        break;
    }
    return true;
}

/// Puts the cursor at view position `pos`, in sight.
private void place(CodeEditor v, int pos)
{
    v.buffer().unselect();
    v.insertPosition(pos);
    v.showInsertPosition();
}

private void cursorMoved()
{
    auto v = view();
    int pos = v.insertPosition();
    auto list = parts();
    if (editedNode_ !is null)
    {
        bool inside;
        foreach (ref b; list)
            if (b.node is editedNode_ && b.kind == editedKind_ && b.spanAt(pos) >= 0) inside = true;
        if (!inside)
        {
            ceApplyEdit();
            pos = v.insertPosition();
            list = parts();
        }
    }
    // With Follow off, the tree selection stays where it is.
    if (!ceFollow.value()) return;
    ptrdiff_t i = partAt(list, pos);
    Node node = i >= 0 ? list[i].node : v.nodeAt(pos);
    if (node !is null && node !is ceCurrent_ && ceOnReveal !is null)
    {
        ceFromView_ = true;
        scope (exit) ceFromView_ = false;
        ceOnReveal(node, false);
    }
    // Entering another part shows its page in the properties panel;
    // moving within it leaves the page the programmer chose.
    if (i < 0)
        enteredNode_ = null;
    else if (list[i].node !is enteredNode_ || list[i].kind != enteredKind_)
    {
        enteredNode_ = list[i].node;
        enteredKind_ = list[i].kind;
        if (ceOnBlockEntered !is null) ceOnBlockEntered(enteredNode_, enteredKind_);
    }
    if (fl.core.focus() !is v) fl.core.focus(v);
}

version (unittest)
{
    /// The view's part of `n` of kind `kind`: its first position and the
    /// last one the cursor can have in it.
    private int[2] partOf(Node n, BlockKind kind)
    {
        foreach (ref b; parts())
            if (b.node is n && b.kind == kind) return [b.start, b.last];
        assert(false, "no such part");
    }

    /// Types `text` at view position `at`, as a key would.
    private void typeAt(int at, string text)
    {
        auto v = view();
        v.insertPosition(at);
        string before = v.buffer().text();
        v.buffer().insert(at, text);
        v.guardChange(before, at, false, 0, 0);
    }

    /// Removes view positions `from` up to `to`, as a key would.
    private void removeAt(int from, int to)
    {
        auto v = view();
        v.insertPosition(to);
        string before = v.buffer().text();
        v.buffer().remove(from, to);
        v.guardChange(before, to, false, 0, 0);
    }

    /// Saves what the tests change of the panel's state, and gives it back.
    private struct PanelState
    {
        typeof(ceOnReveal) reveal;
        typeof(ceOnBlockEdited) edited;
        Node current;
        Node[] roots;
        void delegate() load;

        static PanelState save()
        {
            import code_editor_panel : ceLoadProject;
            return PanelState(ceOnReveal, ceOnBlockEdited, ceCurrent_, ceRoots_, ceLoadProject);
        }

        void restore()
        {
            import code_editor_panel : ceLoadProject;
            ceOnReveal = reveal; ceOnBlockEdited = edited; ceCurrent_ = current;
            ceRoots_ = roots; ceLoadProject = load;
        }
    }
}

unittest
{
    // A part edited in the Source view goes into its node at once, and
    // the code around it is generated again when the cursor leaves it;
    // Up from a part's first line goes to the end of the part before it,
    // and the tree selection follows the cursor.
    import code_editor_panel : makeCodeEditorPanel, codeEditorPanel, ceRoots_, ceLoadProject;
    import fluid.code_block : setBlockText;
    import fluid.code_writer : Writer;
    import fluid.project_reader : Reader;

    auto roots = new Reader("version 1.0000\nFunction {} {open\n} {\n  code {int a;} {}\n"
        ~ "  Fl_Window w {open\n    xywh {0 0 100 50}\n  } {\n    Fl_Button b {\n"
        ~ "      callback {a++;}\n      xywh {5 5 40 20}\n    }\n  }\n}\n").readProject();
    Node code = roots[0].children[0];
    Node btn = roots[0].children[1].children[0];

    if (codeEditorPanel is null) makeCodeEditorPanel();
    auto saved = PanelState.save();
    scope (exit) saved.restore();
    ceRoots_ = roots;
    ceLoadProject = null;
    auto v = view();
    codeEditorRefreshCurrent();
    // The Code node's text, the window's and the button's names and
    // arguments, the callback.
    Node win = roots[0].children[1];
    auto list = parts();
    assert(list.length == 6 && list[0].node is code);
    assert(list[1].node is win && list[1].kind == BlockKind.name);
    assert(list[2].node is win && list[2].kind == BlockKind.args);
    assert(list[3].node is btn && list[3].kind == BlockKind.name);
    assert(list[4].node is btn && list[4].kind == BlockKind.args);
    assert(list[5].node is btn && list[5].kind == BlockKind.widgetCallback);

    Node selected;
    ceOnReveal = (n, open) { selected = n; ceCurrent_ = n; };
    Node editedNode;
    ceOnBlockEdited = (n, kind, text, session) { editedNode = n; setBlockText(n, kind, text); };
    ceCurrent_ = btn;

    // Type at the end of the callback's line: "a++;" becomes "a++; a++;".
    auto cb = partOf(btn, BlockKind.widgetCallback);
    typeAt(cb[1], " a++;");
    // The keystroke is in the node at once.
    assert(editedNode_ is btn && editedNode is btn && btn.callback == "a++; a++;");

    // Typing in the generated code is taken back.
    string before = v.buffer().text();
    typeAt(0, "x");
    assert(v.buffer().text() == before);

    // Up, from the callback's only line, to the end of the button's
    // arguments, its name, the window's arguments and name, then the
    // Code node's text.
    v.insertPosition(partOf(btn, BlockKind.widgetCallback)[1]);
    assert(v.onArrow(up));
    auto as = partOf(btn, BlockKind.args);
    assert(v.insertPosition() >= as[0] && v.insertPosition() <= as[1]);
    assert(v.onArrow(up));
    auto ns = partOf(btn, BlockKind.name);
    assert(v.insertPosition() >= ns[0] && v.insertPosition() <= ns[1]);
    foreach (k; 0 .. 3) assert(v.onArrow(up));
    auto cs = partOf(code, BlockKind.code);
    assert(v.insertPosition() >= cs[0] && v.insertPosition() <= cs[1]);
    v.onCursor();
    assert(selected is code);

    // Down from there goes to the window's name and arguments, then the
    // button's name.
    foreach (k; 0 .. 3) assert(v.onArrow(down));
    v.onCursor();
    assert(selected is btn);
    ns = partOf(btn, BlockKind.name);
    assert(v.insertPosition() >= ns[0] && v.insertPosition() <= ns[1]);

    // Renaming b to go there renames its uses when the cursor leaves it.
    code.instanceName = "int a; b.show();";
    codeEditorRefreshCurrent();
    ns = partOf(btn, BlockKind.name);
    typeAt(ns[1], "o");
    assert(btn.instanceName == "bo");
    assert(v.onArrow(up)); // leaves the name
    assert(code.instanceName == "int a; bo.show();");

    // An invalid name is taken back.
    ns = partOf(btn, BlockKind.name);
    typeAt(ns[0], "1");
    assert(btn.instanceName == "1bo");
    ceApplyEdit();
    assert(btn.instanceName == "bo" && code.instanceName == "int a; bo.show();");

    // The button's arguments: "5, 5, 40, 20" becomes "5, 5, 40, 30, "Go"",
    // keystroke by keystroke; an unfinished list changes nothing.
    auto bw = cast(WidgetNode) btn;
    as = partOf(btn, BlockKind.args);
    assert(v.buffer().text()[as[0] .. as[1]] == "5, 5, 40, 20");
    typeAt(as[1] - 2, "3");          // 5, 5, 40, 320
    assert(bw.h == 320);
    removeAt(as[1], as[1] + 1);       // 5, 5, 40, 32
    assert(bw.h == 32);
    typeAt(as[1], `, "G`);            // unfinished string
    assert(bw.h == 32 && !bw.hasLabel);
    typeAt(as[1] + 4, `o"`);
    assert(bw.hasLabel && bw.label == "Go");
    ceApplyEdit();
    as = partOf(btn, BlockKind.args);
    assert(v.buffer().text()[as[0] .. as[1]] == `5, 5, 40, 32, "Go"`);
}

unittest
{
    // Typing in a callback while a compiler or runtime message is shown
    // among its lines goes into the callback as typed, also when another
    // writer (Run's, Save's) writes the code in between; the message
    // stays after its line when the code is generated again, and the
    // arrows skip it.
    import code_editor_panel : makeCodeEditorPanel, codeEditorPanel, ceRoots_, ceLoadProject;
    import fluid.code_block : setBlockText;
    import fluid.code_editor : ErrorMark;
    import fluid.code_writer : Writer;
    import fluid.project_reader : Reader;
    import std.string : indexOf;

    auto roots = new Reader("version 1.0000\nFunction {} {open\n} {\n"
        ~ "  Fl_Window w {open\n    xywh {0 0 100 50}\n  } {\n    Fl_Button {} {\n"
        ~ "      callback {Box b;\nb.label(\"x\");}\n      xywh {5 5 40 20}\n    }\n  }\n}\n").readProject();
    Node btn = roots[0].children[0].children[0];

    if (codeEditorPanel is null) makeCodeEditorPanel();
    auto saved = PanelState.save();
    scope (exit) saved.restore();
    ceRoots_ = roots;
    ceLoadProject = null;
    ceOnReveal = (n, open) { ceCurrent_ = n; };
    ceOnBlockEdited = (n, kind, text, session) { setBlockText(n, kind, text); };
    ceCurrent_ = btn;
    auto v = view();
    codeEditorRefreshCurrent();

    string code = v.code();
    int labelLine = 1;
    foreach (c; code[0 .. code.indexOf(`b.label`)]) if (c == '\n') labelLine++;
    enum message = "segmentation fault: null pointer read/write operation";
    v.markErrors([ErrorMark(labelLine, -1, -1, message), ErrorMark(labelLine - 1, -1, -1, "Note: b")], true, true);

    int at = cast(int) v.buffer().text().indexOf("Box b;") + 6;
    foreach (ch; " // c")
    {
        typeAt(at++, [ch]);
        // Run writes the code with a writer of its own.
        new Writer().generate(roots, ".");
    }
    assert(btn.callback == "Box b; // c\nb.label(\"x\");", btn.callback);
    assert(v.nodeAt(at) is btn);

    // Down from the first line skips the message to the second line.
    v.insertPosition(at);
    assert(v.onArrow(down));
    string text = v.buffer().text();
    assert(v.insertPosition() > text.indexOf("Note: b") && v.insertPosition() < text.indexOf(message));
    // Left from the start of the second line goes back to the end of the
    // first.
    v.insertPosition(cast(int) text.indexOf("b.label"));
    while (v.insertPosition() > 0 && text[v.insertPosition() - 1] == ' ') v.insertPosition(v.insertPosition() - 1);
    assert(v.onArrow(left) && v.insertPosition() == at);

    ceApplyEdit();
    assert(btn.callback == "Box b; // c\nb.label(\"x\");", btn.callback);
    text = v.buffer().text();
    assert(text.indexOf("b.label(\"x\");\n                " ~ message ~ "\n") > 0, text);
    assert(text.indexOf("Box b; // c\n                Note: b\n                b.label") > 0, text);
}
