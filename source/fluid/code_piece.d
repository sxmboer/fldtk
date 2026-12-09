/**
 * The generated code as a list of pieces (`fluid.code_writer.Writer.
 * generatePieces()`): the file is the pieces' text joined, in order.
 *
 * Each piece belongs to the node that wrote it, or to no node (the dub
 * header, the imports, the module-level declarations, the blank lines
 * between nodes). A node's pieces lie together: its opening code (its
 * comment, its declaration or construction line, its properties, its
 * opening brace), its children's pieces, then its closing code. Some of
 * a node's pieces are the parts the programmer edits (a callback, setup
 * or finalize code, a comment, a name, constructor arguments...): those
 * are `editable`, with the part in `block` and the indentation the
 * writer put before each of their lines in `indent`.
 *
 * Lengths are in bytes, as `std.string` and `fl.text_buffer.TextBuffer`
 * count them; a piece's place in the file is the sum of the lengths of
 * the pieces before it. Where a node's code is (`positionsOf()`), and
 * the node at a place (`nodeAt()`), are worked out from the pieces when
 * they are needed.
 */
module fluid.code_piece;

import fluid.code_block : BlockKind;
import fluid.node : Node, TextSpan;

/// One piece of the generated code.
struct Piece
{
    /// The node that wrote it; null for code no node wrote.
    Node node;
    /// Part of the node's closing code (after its children), not of its
    /// opening code.
    bool closing;
    /// A part the programmer edits, `block`; otherwise generated code.
    bool editable;
    /// For an editable piece: it lies in another node's code, not in its
    /// own node's opening or closing code (a menu item's comment, in its
    /// menu's array of items).
    bool elsewhere;
    /// Which part, for an editable piece.
    BlockKind block;
    /// The piece's text.
    string text;
    /// For an editable piece: the spaces the writer put before each of
    /// its lines.
    int indent;
    /// For an editable piece of lines of code: its last newline stays
    /// (`fl.piece_editor`), so its last line never runs into the code
    /// after it.
    bool keepsNewline;
    /// Compiler or runtime messages about the line before it, shown in
    /// the Code Editor (`fluid.code_editor.CodeEditor.markErrors()`), not
    /// part of the file: `messages`, with `text` the lines showing them,
    /// or empty while they aren't shown among the code.
    bool annotation;
    /// ditto
    string[] messages;
    /// The stretches of `text` a compiler message points at, drawn in
    /// the error style: from `[0]` up to `[1]`.
    int[2][] marks;
}

/// Whether part `kind` is a part of a line (a name, constructor
/// arguments), not lines of code.
bool inlinePart(BlockKind kind)
{
    return kind >= BlockKind.name && kind != BlockKind.comment;
}

/// The file the pieces make.
string joinPieces(const(Piece)[] pieces)
{
    import std.array : appender;

    auto text = appender!string();
    foreach (p; pieces)
        text ~= p.text;
    return text[];
}

/// Where a node's code is in the text a list of pieces makes: its
/// opening code, its closing code (empty, at the end of its opening code,
/// for a node without any), and each part the programmer edits, from its
/// first piece to its last, with the indentation of its lines.
struct NodePositions
{
    TextSpan opening, closing, name, args;
    TextSpan[BlockKind] parts;
    int[BlockKind] indents;
}

/// Where the code of each node that wrote one of `pieces` is in the text
/// they make, the annotations among them included. An editable part in
/// another node's code (`elsewhere`) gives its node that part's place
/// only.
NodePositions[Node] positionsOf(const(Piece)[] pieces)
{
    NodePositions[Node] at;
    static void extend(ref TextSpan sp, int start, int end)
    {
        if (sp.start < 0) sp.start = start;
        sp.end = end;
    }
    int pos = 0;
    foreach (ref p; pieces)
    {
        int end = pos + cast(int) p.text.length;
        Node n = cast(Node) p.node;
        if (n !is null && !p.annotation)
        {
            auto np = n in at;
            if (np is null)
            {
                at[n] = NodePositions.init;
                np = n in at;
            }
            if (!p.elsewhere)
                extend(p.closing ? np.closing : np.opening, pos, end);
            if (p.editable)
            {
                if (p.block == BlockKind.name) extend(np.name, pos, end);
                else if (p.block == BlockKind.args) extend(np.args, pos, end);
                else
                {
                    auto sp = p.block in np.parts;
                    if (sp is null) np.parts[p.block] = TextSpan(pos, end);
                    else sp.end = end;
                    np.indents[p.block] = p.indent;
                }
            }
        }
        pos = end;
    }
    foreach (ref np; at)
        if (np.opening.start >= 0 && np.closing.start < 0)
            np.closing = TextSpan(np.opening.end, np.opening.end);
    return at;
}

/// The node whose code holds place `pos` of the text `pieces` make: the
/// node that wrote the piece there (for an annotation, the piece before
/// it); null in code no node wrote (the imports, the module-level
/// variables of named widgets).
Node nodeAt(const(Piece)[] pieces, int pos)
{
    int start = 0;
    ptrdiff_t found = -1;
    foreach (i, ref p; pieces)
    {
        int end = start + cast(int) p.text.length;
        if (pos >= start && pos < end)
        {
            found = i;
            break;
        }
        start = end;
    }
    while (found >= 0 && pieces[found].annotation) found--;
    return found >= 0 ? cast(Node) pieces[found].node : null;
}

unittest
{
    // A node's code, its parts, and the node at a place, from the pieces
    // of a real design.
    import std.algorithm : canFind;
    import std.array : replicate;
    import fluid.code_writer : Writer;
    import fluid.project_reader : Reader;

    auto roots = new Reader("version 1.0000
Function {} {open
} {
"
        ~ "  Fl_Window w {open
    xywh {0 0 100 50}
  } {
    Fl_Button b {
"
        ~ "      callback {go();}
      xywh {5 5 40 20}
    }
  }
}
").readProject();
    auto win = roots[0].children[0], btn = win.children[0];
    auto pieces = new Writer().generatePieces(roots, ".");
    string text = joinPieces(pieces);
    auto at = positionsOf(pieces);
    auto w = at[win], b = at[btn];
    assert(text[w.opening.start .. w.opening.end].canFind("w = new Window(100, 50);"));
    assert(text[w.closing.start .. w.closing.end].canFind("w.end();"));
    assert(w.opening.end <= b.opening.start && b.closing.end <= w.closing.start);
    assert(text[b.name.start .. b.name.end] == "b");
    assert(text[b.args.start .. b.args.end] == "5, 5, 40, 20");
    auto cb = b.parts[BlockKind.widgetCallback];
    assert(text[cb.start .. cb.end] == " ".replicate(b.indents[BlockKind.widgetCallback]) ~ "go();\n");
    assert(nodeAt(pieces, cb.start) is btn && nodeAt(pieces, w.closing.start) is win);
    assert(nodeAt(pieces, 0) is null);
}
