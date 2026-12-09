/**
 * A text editor whose text is a list of pieces: `PieceEditor`.
 *
 * The buffer shows the pieces' text joined, in order. Each piece says
 * whether the person may edit it (`editable`), and whether it is part of
 * the document at all or only shown among it (`annotation`, such as a
 * message about the line above it). Every change to the text, from a
 * key, a paste, a drag or an undo, has to lie inside one editable piece:
 * that piece's text changes, the program hears which piece it was
 * (`onPieceEdited`), and no other piece moves in the list. Any other
 * change is taken back at once, with a beep. A position in the buffer is
 * worked out from the lengths of the pieces before it whenever it is
 * needed (`pieceStart()`, `pieceAt()`), never kept.
 *
 * The program can replace one piece's text, insert or remove a piece,
 * split one in two, or show a new list, and the editor changes only the
 * part of the buffer that differs, so the view, the cursor and the
 * selection stay where they are around the change.
 *
 * `Piece` is the program's own struct; the editor reads and writes its
 * fields:
 *
 * - `string text`: what the buffer shows for it.
 * - `bool editable`: the person may change the text.
 * - `bool annotation`: shown, but not part of the document (`document()`).
 * - `bool keepsNewline`: for an editable piece that ends in a newline,
 *   that newline stays: nothing is typed after it and it can't be
 *   removed, so the piece's last line never runs into what follows.
 *
 * Lengths and positions are in bytes, as `TextBuffer` counts them.
 */
module fl.piece_editor;

import fl.text_editor : TextEditor;
import fl.enumerations : Event;
static import fl.core;

/// A `TextEditor` showing a list of pieces, of which only the editable
/// ones accept changes. See the module comment for what `Piece` holds.
class PieceEditor(Piece) : TextEditor
{
    private Piece[] pieces_;
    private int lastCursor_ = -1;

    /// Called after a change of the text landed in piece `i`; by then
    /// `pieces[i].text` holds the changed text.
    void delegate(size_t i) onPieceEdited;

    /// Called when a key or the mouse moved the cursor.
    void delegate() onCursor;

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
    }

    /// The pieces, in the order of the text.
    const(Piece)[] pieces() const
    {
        return pieces_;
    }

    /// Piece `i`, for a subclass that changes a field of it other than
    /// its text.
    protected ref Piece pieceRef(size_t i)
    {
        return pieces_[i];
    }

    /// Shows `list` as the pieces, changing only the part of the buffer
    /// that differs: the cursor keeps its place in the text around the
    /// change.
    void pieces(Piece[] list)
    {
        pieces_ = list.dup;
        showText(joined(pieces_));
        piecesChanged();
    }

    /// The document: the text of the pieces that aren't annotations.
    string document() const
    {
        import std.array : appender;

        auto text = appender!string();
        foreach (ref p; pieces_)
            if (!p.annotation) text ~= p.text;
        return text[];
    }

    /// The position in the buffer where piece `i` starts; the buffer's
    /// length for `i == pieces.length`.
    int pieceStart(size_t i) const
    {
        int pos = 0;
        foreach (ref p; pieces_[0 .. i])
            pos += cast(int) p.text.length;
        return pos;
    }

    /// The piece holding buffer position `pos`, and in `offset` the place
    /// in it. A position where one piece ends and the next starts is in
    /// the editable one of the two, if one of them is, else in the next
    /// one. -1 when there are no pieces.
    ptrdiff_t pieceAt(int pos, out int offset) const
    {
        int start = 0;
        foreach (i, ref p; pieces_)
        {
            int end = start + cast(int) p.text.length;
            if (pos < end || i + 1 == pieces_.length)
            {
                if (pos == start && i > 0 && pieces_[i - 1].editable && !p.editable)
                {
                    offset = cast(int) pieces_[i - 1].text.length;
                    return i - 1;
                }
                offset = pos - start;
                return i;
            }
            if (pos == end && p.editable && !pieces_[i + 1].editable)
            {
                offset = pos - start;
                return i;
            }
            start = end;
        }
        offset = 0;
        return -1;
    }

    /// Replaces the text of piece `i` by `text`.
    void replacePiece(size_t i, string text)
    {
        int start = pieceStart(i);
        int end = start + cast(int) pieces_[i].text.length;
        pieces_[i].text = text;
        replaceRange(start, end, text);
        piecesChanged();
    }

    /// Puts `p` in the list before piece `i`.
    void insertPiece(size_t i, Piece p)
    {
        import std.array : insertInPlace;

        int start = pieceStart(i);
        pieces_.insertInPlace(i, p);
        replaceRange(start, start, p.text);
        piecesChanged();
    }

    /// Takes piece `i` out of the list, and its text out of the buffer.
    void removePiece(size_t i)
    {
        import std.algorithm : remove;

        int start = pieceStart(i);
        int end = start + cast(int) pieces_[i].text.length;
        pieces_ = pieces_.remove(i);
        replaceRange(start, end, "");
        piecesChanged();
    }

    /// Splits piece `i` at `offset` into two pieces with the same fields
    /// but the text; the text doesn't change. The first one keeps its
    /// last newline when it ends in one and the piece did.
    void splitPiece(size_t i, int offset)
    {
        import std.array : insertInPlace;

        Piece second = pieces_[i];
        second.text = pieces_[i].text[offset .. $];
        pieces_[i].text = pieces_[i].text[0 .. offset];
        if (!(offset > 0 && pieces_[i].text[$ - 1] == '\n'))
            pieces_[i].keepsNewline = false;
        pieces_.insertInPlace(i + 1, second);
    }

    /// Called after the pieces or their text changed, from an edit or
    /// from the program; does nothing here.
    protected void piecesChanged()
    {
    }

    /// Called when a change of the text landed in piece `i`, before
    /// `piecesChanged()` and `onPieceEdited`: its text from `start` up to
    /// `end` (places in the piece's text before the change) was replaced
    /// by `inserted` bytes. Does nothing here.
    protected void pieceEdited(size_t i, int start, int end, int inserted)
    {
    }

    /// Called for a key press inside the editor's guard, before the
    /// `TextEditor` handles it; returns true when it handled the key
    /// itself (changing the text through `insert()` and the like, so the
    /// change is checked as any other). Handles nothing here.
    protected bool editKey()
    {
        return false;
    }

    override int handle(Event event)
    {
        if (buffer() is null) return super.handle(event);
        bool mayChange = event == Event.keyDown || event == Event.paste || event == Event.push
            || event == Event.dndRelease || event == Event.shortcut;
        if (!mayChange)
        {
            int r = super.handle(event);
            if (event == Event.release || event == Event.drag) noteCursor();
            return r;
        }

        string before = buffer().text();
        int cursor = insertPosition();
        int s0, s1;
        bool selected = buffer().selectionPosition(s0, s1);
        int r = event == Event.keyDown && editKey() ? 1 : super.handle(event);
        guardChange(before, cursor, selected, s0, s1);
        noteCursor();
        return r;
    }

    /// Calls `onCursor` when the cursor moved since the last call.
    protected void noteCursor()
    {
        if (insertPosition() == lastCursor_) return;
        lastCursor_ = insertPosition();
        if (onCursor !is null) onCursor();
    }

    /// Checks a change made to the text since it was `before`: kept when
    /// it lies inside one editable piece, taken back otherwise, with the
    /// cursor at `cursor` and the selection `s0` .. `s1` (when `selected`)
    /// as they were. Called after every event that may change the text.
    void guardChange(string before, int cursor, bool selected, int s0, int s1)
    {
        string after = buffer().text();
        if (after == before) return;

        // A change can often be placed in more than one way ("a" typed
        // after "a"); it fits if one of its leftmost and rightmost
        // placements does.
        int start, end, newEnd;
        differing(before, after, start, end, newEnd);
        ptrdiff_t i = pieceTaking(start, end, cursor);
        if (i < 0)
        {
            differing(before, after, start, end, newEnd, true);
            i = pieceTaking(start, end, cursor);
        }
        if (i < 0)
        {
            // Back to `before`, replacing only the part that differs.
            int p, afterEnd, beforeEnd;
            differing(after, before, p, afterEnd, beforeEnd);
            buffer().replace(p, afterEnd, before[p .. beforeEnd]);
            insertPosition(cursor);
            if (selected) buffer().select(s0, s1);
            else buffer().unselect();
            fl.core.beep();
            // The text is as before, but a highlighter restyles what was
            // put back as new text: let the subclass colour it again.
            piecesChanged();
            return;
        }
        int pieceStart = this.pieceStart(i);
        string text = pieces_[i].text;
        pieces_[i].text = text[0 .. start - pieceStart] ~ after[start .. newEnd] ~ text[end - pieceStart .. $];
        pieceEdited(i, start - pieceStart, end - pieceStart, newEnd - start);
        piecesChanged();
        if (onPieceEdited !is null) onPieceEdited(i);
    }

    /// The editable piece that can take the change removing `start` ..
    /// `end` of the text (and inserting anything there); the one holding
    /// `cursor` when there are two. -1 for none.
    private ptrdiff_t pieceTaking(int start, int end, int cursor) const
    {
        ptrdiff_t found = -1;
        int pos = 0;
        foreach (i, ref p; pieces_)
        {
            int pieceEnd = pos + cast(int) p.text.length;
            int last = p.keepsNewline && p.text.length && p.text[$ - 1] == '\n' ? pieceEnd - 1 : pieceEnd;
            if (p.editable && start >= pos && end <= last)
            {
                if (found < 0 || (cursor >= pos && cursor <= last)) found = i;
            }
            if (pos > end) break;
            pos = pieceEnd;
        }
        return found;
    }

    /// Replaces `start` .. `end` of the buffer by `text`, keeping the
    /// cursor and the selection in their places around it.
    private void replaceRange(int start, int end, string text)
    {
        int cursor = insertPosition();
        buffer().replace(start, end, text);
        int delta = cast(int) text.length - (end - start);
        if (cursor > start) cursor = cursor < end ? start : cursor + delta;
        insertPosition(cursor);
    }

    /// Shows `text` in the buffer, changing only the part that differs.
    private void showText(string text)
    {
        string old = buffer().text();
        if (old == text) return;
        int p, oldEnd, newEnd;
        differing(old, text, p, oldEnd, newEnd);
        replaceRange(p, oldEnd, text[p .. newEnd]);
    }

    private static string joined(const(Piece)[] list)
    {
        import std.array : appender;

        auto text = appender!string();
        foreach (ref p; list)
            text ~= p.text;
        return text[];
    }

    /// Where `a` and `b` differ: `a[start .. aEnd]` became
    /// `b[start .. bEnd]`. The common start is taken first, the longest
    /// it can be; with `rightmost`, the common end is.
    static void differing(string a, string b, out int start, out int aEnd, out int bEnd,
        bool rightmost = false)
    {
        import std.algorithm : min;

        size_t n = min(a.length, b.length);
        size_t p = 0, q = 0;
        if (rightmost)
        {
            while (q < n && a[$ - 1 - q] == b[$ - 1 - q]) q++;
            while (p < n - q && a[p] == b[p]) p++;
        }
        else
        {
            while (p < n && a[p] == b[p]) p++;
            while (q < n - p && a[$ - 1 - q] == b[$ - 1 - q]) q++;
        }
        start = cast(int) p;
        aEnd = cast(int)(a.length - q);
        bEnd = cast(int)(b.length - q);
    }
}

version (unittest)
{
    private struct TestPiece
    {
        string text;
        bool editable;
        bool annotation;
        bool keepsNewline;
        int id;
    }
}

unittest
{
    // A change inside an editable piece goes into it; any other change is
    // taken back. "aaa\n" fixed, "  bb\n" editable keeping its newline,
    // "ccc\n" fixed.
    import fl.group : FlGroup;

    FlGroup.current(null);
    auto e = new PieceEditor!TestPiece(0, 0, 200, 100);
    FlGroup.current(null);
    size_t reported = size_t.max;
    e.onPieceEdited = (size_t i) { reported = i; };
    TestPiece[] list = [TestPiece("aaa\n"), TestPiece("  bb\n", true, false, true), TestPiece("ccc\n")];

    void tryChange(void delegate() change)
    {
        e.pieces(list);
        reported = size_t.max;
        string before = e.buffer().text();
        change();
        e.guardChange(before, 0, false, 0, 0);
    }

    tryChange({ e.buffer().insert(6, "x"); });
    assert(e.buffer().text() == "aaa\n  xbb\nccc\n" && reported == 1 && e.pieces[1].text == "  xbb\n");
    // At the piece's end, before its newline.
    tryChange({ e.buffer().insert(8, "\n  c"); });
    assert(e.pieces[1].text == "  bb\n  c\n" && reported == 1);
    // "b" typed after "bb" can be placed after either "b": it fits.
    tryChange({ e.buffer().insert(8, "b"); });
    assert(e.pieces[1].text == "  bbb\n" && reported == 1);
    tryChange({ e.buffer().remove(4, 8); });
    assert(e.pieces[1].text == "\n" && e.buffer().text() == "aaa\n\nccc\n");
    // Outside the piece, or its newline: taken back.
    tryChange({ e.buffer().insert(1, "x"); });
    assert(e.buffer().text() == "aaa\n  bb\nccc\n" && reported == size_t.max);
    tryChange({ e.buffer().remove(8, 9); });
    assert(e.buffer().text() == "aaa\n  bb\nccc\n" && reported == size_t.max);
    tryChange({ e.buffer().insert(9, "x"); });
    assert(e.buffer().text() == "aaa\n  bb\nccc\n" && reported == size_t.max);
    tryChange({ e.buffer().remove(2, 6); });
    assert(e.buffer().text() == "aaa\n  bb\nccc\n" && e.pieces[1].text == "  bb\n");

    // The document leaves annotations out; a piece's place is worked
    // out from the pieces before it.
    e.pieces([TestPiece("a\n"), TestPiece("note\n", false, true), TestPiece("b", true)]);
    assert(e.document() == "a\nb" && e.buffer().text() == "a\nnote\nb");
    assert(e.pieceStart(2) == 7 && e.pieceStart(3) == 8);
    int offset;
    assert(e.pieceAt(3, offset) == 1 && offset == 1);
    assert(e.pieceAt(7, offset) == 2 && offset == 0);
    assert(e.pieceAt(8, offset) == 2 && offset == 1);
}

unittest
{
    // Between two editable pieces, the one holding the cursor takes what
    // is typed at their meeting point; an empty editable piece takes it
    // from its fixed neighbours. Replacing, inserting and removing pieces
    // changes only their text in the buffer.
    import fl.group : FlGroup;

    FlGroup.current(null);
    auto e = new PieceEditor!TestPiece(0, 0, 200, 100);
    FlGroup.current(null);
    e.pieces([TestPiece("ab", true, false, false, 1), TestPiece("cd", true, false, false, 2),
        TestPiece("("), TestPiece("", true, false, false, 3), TestPiece(")")]);
    string before = e.buffer().text();
    e.buffer().insert(2, "x");
    e.guardChange(before, 3, false, 0, 0);
    assert(e.pieces[1].text == "xcd" && e.pieces[0].text == "ab");
    before = e.buffer().text();
    e.buffer().insert(2, "y");
    e.guardChange(before, 1, false, 0, 0);
    assert(e.pieces[0].text == "aby");
    before = e.buffer().text();
    e.buffer().insert(7, "z");
    e.guardChange(before, 7, false, 0, 0);
    assert(e.pieces[3].text == "z" && e.buffer().text() == "abyxcd(z)");

    e.insertPosition(8); // before ")"
    e.replacePiece(0, "A");
    assert(e.buffer().text() == "Axcd(z)" && e.insertPosition() == 6);
    e.insertPiece(2, TestPiece("!"));
    assert(e.buffer().text() == "Axcd!(z)" && e.pieces[2].text == "!");
    e.removePiece(2);
    assert(e.buffer().text() == "Axcd(z)" && e.pieces.length == 5);
    e.splitPiece(1, 1);
    assert(e.pieces.length == 6 && e.pieces[1].text == "x" && e.pieces[2].text == "cd"
        && e.pieces[2].id == 2 && e.buffer().text() == "Axcd(z)");
}
