/**
 * MarkdownEditor: a Markdown editor in one widget. The Markdown text is
 * on the left, in a `TextEditor`, and the formatted page on the right, in
 * an editable `MarkdownView`; both can be typed in. They share one text
 * buffer, so a change in either shows in both at once, with one undo.
 * The border between them can be dragged, and a program can show only
 * one of them (`showText()`, `showPage()`), for example from a View menu
 * or two buttons.
 *
 * Keys, in both panes (Ctrl is Cmd on macOS):
 *
 *   Ctrl+B  bold (**text**)           Ctrl+1 .. Ctrl+6  heading 1 to 6
 *   Ctrl+I  italic (*text*)           Ctrl+0            normal text
 *   Ctrl+Shift+X  strikethrough       Ctrl+Shift+U      bullet list
 *   Ctrl+`  code (`text`)             Ctrl+Shift+O      numbered list
 *   Ctrl+K  link ([text](url))        Ctrl+Shift+Q      quote
 *   Ctrl+Shift+I  image               Ctrl+Shift+K      code block (D)
 *   Ctrl+T  table                     Tab               the other pane
 *                                     Shift+Tab         other pane on/off
 *
 * The same commands are methods (`bold()`, `heading()`, `addRule()`...),
 * for a menu or a toolbar; they act on the pane typed in last. The marks
 * for text (bold, italic, strikethrough, code) go around the selection;
 * pressed again on marked text they come off. With nothing selected they
 * insert the pair of marks with the cursor between them. In the middle of
 * a word the whole word gets the marks, or loses them; elsewhere in text
 * already marked so, the cursor goes after the closing mark instead, and
 * on an empty pair the pair goes again. The ones for lines (headings,
 * lists, quote, code block) change every line the selection is on, or the
 * cursor's line, and pressed again they take the markup off; in a code
 * block with nothing selected, the code block key goes on to a new
 * paragraph after the block. The link key makes the selection, or the
 * word the cursor is in the middle of, a link with no address yet,
 * `[text]()`, with the cursor in the address (from the page, in the text
 * pane, as Tab goes there). With no text, it makes `[]()` with the
 * cursor in it, so typing on the page goes on in the link; Tab then goes
 * into the address in the text pane, and Tab from a link's address goes
 * back to the page after the link. Pressed again in a link, the link key
 * puts the cursor after the link. The image key works the same way,
 * `![text]()`, except that with no text it makes `![figure]()` with
 * "figure" selected to type over; a table and a rule go
 * on lines of their own after the cursor's line. In a table, rows and
 * columns are added and deleted at the cursor's cell
 * (`insertRowAbove()`, `insertColumnLeft()`, `deleteRow()`...; `inTable()`
 * says whether the cursor is in one), also from the menu of a right
 * click on the table, in either pane. Each is one step to
 * undo. Tab goes to the other pane, its cursor at the same text; with
 * only one pane shown, the other is shown instead of it. Shift+Tab hides
 * the other pane, or shows it again beside the one typed in.
 *
 * `textsize()` sets the text size of both panes; Ctrl with the mouse
 * wheel changes it. The two panes scroll together: the line at the text pane's top is at
 * the page's top, and scrolling the page (or following a link to a
 * heading) scrolls the text pane to match. Text typed on the page puts
 * the text pane's cursor at the same place, scrolled into view.
 *
 * The widget calls its callback (`CallbackReason.changed`) when the
 * text is changed by typing or a command, not when `value()` sets it.
 * `textEditor()` and `page()` give the two panes, for their fonts,
 * colours and the page's `link()` function; the page's callback is the
 * editor's own (it scrolls the text pane).
 */
module fl.markdown_editor;

import fl.core;
import fl.enumerations : Event, CallbackReason, Fontsize, courier, whenChanged, tab,
    stateShift, stateCtrl, stateAlt, stateMeta, stateCommand, rightMouse;
import fl.group : FlGroup;
import fl.markdown_view : MarkdownView;
import fl.menu_item : MenuItem, MenuFlags, menuDivider;
import fl.menu_popup : popup;
import fl.text_buffer : TextBuffer;
import fl.text_display : WrapMode;
import fl.text_editor : TextEditor;
import fl.tile : Tile;
import fl.widget : Widget;
import std.algorithm : endsWith, startsWith;

/// ditto
class MarkdownEditor : Tile
{
    private SourcePane text_;
    private PagePane page_;
    private TextBuffer buf_;
    private Widget lastPane_;          // the pane typed in last
    private bool textShown_ = true, pageShown_ = true;
    private double split_ = 0.48;      // the text pane's share of the width
    private bool settingValue_;
    // The text pane's first visible position at the last scroll sync; -1
    // makes the next sync move the page, followedPage makes it take the
    // text pane's top as it is.
    private int lastTop_ = -1;
    private enum int followedPage = -2;
    private bool movingPage_;          // the text pane moves the page, which then doesn't move it back
    private bool syncPending_;
    private TimeoutHandler syncLater_;
    private bool pageEdited_;          // the page changed the text in the event it is handling
    private bool toAddress_;           // a link made on the page: Tab on into its address

    /// A Markdown editor at `x`, `y`, `w` by `h`, empty, both panes shown.
    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        int tw = cast(int)(w * split_);
        text_ = new SourcePane(this, x, y, tw, h);
        buf_ = text_.buffer();
        text_.textfont(courier);
        text_.wrapMode(WrapMode.wrapAtBounds, 0);
        page_ = new PagePane(this, x + tw, y, w - tw, h);
        page_.buffer(buf_);
        page_.editable(true);
        page_.callback((Widget) { followPage(); });
        text_.textsize(page_.textsize());
        end();
        lastPane_ = text_;
        when(whenChanged);
        syncLater_ = () {
            syncPending_ = false;
            syncScroll();
        };
        buf_.addModifyCallback((int pos, int nInserted, int nDeleted, int nRestyled, const(char)[] deleted) {
            if (!(nInserted || nDeleted) || settingValue_) return;
            if (fl.core.focus() is page_) pageEdited_ = true;
            doCallback(CallbackReason.changed);
        });
    }

    /**
     * Sets the Markdown text, with the cursor at its start and both panes
     * at the top. Images and links on the page are found from
     * `directory` (see `MarkdownView.value()`), or else from the current
     * folder. Doesn't call the callback.
     */
    void value(string text, string directory = null)
    {
        settingValue_ = true;
        scope (exit) settingValue_ = false;
        buf_.text(text);
        movingPage_ = true;
        page_.value(text, directory);
        movingPage_ = false;
        text_.insertPosition(0);
        text_.showInsertPosition();
        lastTop_ = -1;
        scheduleSync();
    }

    /// The Markdown text.
    string value() => buf_.text();

    /**
     * Sets the folder that images and links on the page are found from,
     * keeping the text and the scroll position.
     */
    void directory(string dir)
    {
        movingPage_ = true;
        scope (exit) movingPage_ = false;
        int top = page_.topline();
        page_.value(buf_.text(), dir);
        page_.topline(top);
        lastTop_ = -1;
        scheduleSync();
    }

    /// ditto
    string directory() const => page_.directory();

    /// The smallest and largest text size `textsize()` takes.
    enum Fontsize minTextSize = 8, maxTextSize = 32;

    /**
     * The size of the text in both panes, kept between `minTextSize` and
     * `maxTextSize`. Ctrl with the mouse wheel makes it larger (wheel up)
     * or smaller (wheel down) by 2.
     */
    Fontsize textsize() => page_.textsize();

    /// ditto
    void textsize(Fontsize s)
    {
        if (s < minTextSize) s = minTextSize;
        if (s > maxTextSize) s = maxTextSize;
        if (s == page_.textsize() && s == text_.textsize()) return;
        page_.textsize(s);
        text_.textsize(s);
        lastTop_ = -1;
        scheduleSync();
    }

    /// The text buffer both panes edit.
    TextBuffer buffer() => buf_;

    /// The text pane.
    TextEditor textEditor() => text_;

    /// The formatted page.
    MarkdownView page() => page_;

    /**
     * Shows (true) or hides the text pane. With one pane hidden, the
     * other fills the widget, and Tab swaps the two. Hiding the only
     * pane shown does nothing.
     */
    void showText(bool on) { arrange(on, pageShown_); }

    /// Whether the text pane is shown.
    bool textShown() const => textShown_;

    /// Shows (true) or hides the formatted page, as `showText()`.
    void showPage(bool on) { arrange(textShown_, on); }

    /// Whether the formatted page is shown.
    bool pageShown() const => pageShown_;

    /// Bold: `**text**`.
    void bold() { runFormat(() { toggleMark("**"); }); }
    /// Italic: `*text*`.
    void italic() { runFormat(() { toggleMark("*"); }); }
    /// Strikethrough: `~~text~~`.
    void strikethrough() { runFormat(() { toggleMark("~~"); }); }
    /// Code: `` `text` ``.
    void codeSpan() { runFormat(() { toggleMark("`"); }); }
    /// A link, `[text]()`, of the selection or the word the cursor is in
    /// the middle of, with the text pane's cursor in the address (it takes
    /// the focus); with no text, `[]()` with the cursor in it, to type the
    /// text. In a link, the cursor goes after it instead.
    void addLink() { runFormat(() { makeLink(false); }); }
    /// An image, `![text]()`, of the selection or the word the cursor is
    /// in the middle of, with the text pane's cursor in the address (it
    /// takes the focus); with no text, `![figure]()` with "figure"
    /// selected, to type over. In a link or image, the cursor goes after
    /// it instead.
    void addImage() { runFormat(() { makeLink(true); }); }
    /// A heading of `level` 1 to 6, or normal text for 0.
    void heading(int level) { runFormat(() { setHeading(level); }); }
    /// A bullet list.
    void bulletList() { runFormat(() { toggleList(false); }); }
    /// A numbered list.
    void numberedList() { runFormat(() { toggleList(true); }); }
    /// A quote.
    void quote() { runFormat(() { toggleQuote(); }); }
    /// A code block of D.
    void codeBlock() { runFormat(() { toggleCodeBlock(); }); }
    /// A table of two columns and two rows.
    void addTable() { runFormat(() { insertTable(); }); }
    /// A rule.
    void addRule() { runFormat(() { insertRule(); }); }

    /// An empty row above the cursor's row of a table, with the cursor
    /// in it. Above the header row, the new row is the header.
    void insertRowAbove() { tableCommand(TableOp.rowAbove); }
    /// An empty row below the cursor's row of a table, with the cursor in it.
    void insertRowBelow() { tableCommand(TableOp.rowBelow); }
    /// An empty column left of the cursor's column of a table, with the
    /// cursor in it.
    void insertColumnLeft() { tableCommand(TableOp.columnLeft); }
    /// An empty column right of the cursor's column of a table, with the
    /// cursor in it.
    void insertColumnRight() { tableCommand(TableOp.columnRight); }
    /// Deletes the cursor's row of a table. For the header row, the row
    /// under it becomes the header; a table of only a header goes.
    void deleteRow() { tableCommand(TableOp.deleteRow); }
    /// Deletes the cursor's column of a table; a table of one column goes.
    void deleteColumn() { tableCommand(TableOp.deleteColumn); }

    /// Whether the cursor of the pane typed in last is in a table: the
    /// row and column commands do nothing elsewhere (for a menu that
    /// greys them out).
    bool inTable()
    {
        int line, column, first, count, cols;
        cellOf(lastPane_ is page_ ? page_.insertPlace() : text_.insertPosition(), line, column);
        return tableAt(line, first, count, cols);
    }

    /// The items of the menu that a right click on a table opens, in
    /// either pane, after the pane's Cut, Copy and Paste: in the order
    /// of the commands above. For a translation.
    static string[6] tableMenuText = ["Insert Row Above", "Insert Row Below",
        "Insert Column Left", "Insert Column Right", "Delete Row", "Delete Column"];

    // ---- The panes ---------------------------------------------------------

    // Puts the panes that are shown in the tile: side by side at the
    // border they had, or one filling it.
    private void arrange(bool showText, bool showPage)
    {
        if (!showText && !showPage) return;
        if (showText == textShown_ && showPage == pageShown_) return;
        if (textShown_ && pageShown_ && w() > 0) split_ = cast(double) text_.w() / w();
        // The focus goes to a pane that stays.
        Widget f = fl.core.focus();
        bool hadFocus = f is text_ || f is page_;
        textShown_ = showText;
        pageShown_ = showPage;
        if (find(text_) < children) remove(text_);
        if (find(page_) < children) remove(page_);
        if (showText && showPage)
        {
            int tw = cast(int)(w() * split_);
            text_.resize(x(), y(), tw, h());
            page_.resize(x() + tw, y(), w() - tw, h());
            add(text_);
            add(page_);
        }
        else
        {
            Widget p = showText ? text_ : page_;
            p.resize(x(), y(), w(), h());
            add(p);
        }
        if (!showPage) lastPane_ = text_;
        if (!showText) lastPane_ = page_;
        if (hadFocus && (f is text_ ? !showText : !showPage)) lastPane_.takeFocus();
        lastTop_ = -1;
        scheduleSync();
        redraw();
    }

    // Shift+Tab: with both panes shown, hides the one other than `pane`;
    // with one shown, shows the other beside it. `pane` keeps the focus.
    private void toggleOtherPane(Widget pane)
    {
        if (textShown_ && pageShown_) arrange(pane is text_, pane is page_);
        else arrange(true, true);
        pane.takeFocus();
    }

    // Tab and the Format keys, in either pane; false for other keys.
    private bool paneKey(Widget pane)
    {
        import std.ascii : toLower;
        int k = fl.core.eventKey();
        int mods = fl.core.eventState() & (stateShift | stateCtrl | stateAlt | stateMeta);
        if (k == tab && mods == 0)
        {
            switchPane(pane);
            return true;
        }
        if (k == tab && mods == stateShift)
        {
            toggleOtherPane(pane);
            return true;
        }
        if ((mods & ~stateShift) != stateCommand || k >= 128) return false;
        bool shift = (mods & stateShift) != 0;
        lastPane_ = pane;
        char c = toLower(cast(char) k);
        if (!shift && c >= '0' && c <= '6')
        {
            heading(c - '0');
            return true;
        }
        switch (c)
        {
        case 'b': if (shift) return false; bold(); return true;
        case 'i': if (shift) addImage(); else italic(); return true;
        case 'x': if (!shift) return false; strikethrough(); return true;
        case '`': if (shift) return false; codeSpan(); return true;
        case 'k': if (shift) codeBlock(); else addLink(); return true;
        case 'u': if (!shift) return false; bulletList(); return true;
        case 'o': if (!shift) return false; numberedList(); return true;
        case 'q': if (!shift) return false; quote(); return true;
        case 't': if (shift) return false; addTable(); return true;
        default: return false;
        }
    }

    // Tab: from `pane` to the other pane, its cursor at the same text;
    // with one pane shown, the other is shown instead. From the end of a
    // link's text with no address yet, into the address; from a link's
    // address, to after the link.
    private void switchPane(Widget pane)
    {
        bool both = textShown_ && pageShown_;
        if (pane is text_)
        {
            int place = text_.insertPosition();
            int e = linkAddressEnd(place);
            if (e >= 0) place = e;
            if (!both) arrange(false, true);
            page_.insertPlace(place);
            if (both) page_.takeFocus();
        }
        else
        {
            int place = page_.insertPlace();
            if (buf_.textRange(place, place + 3) == "]()") place += 2;
            if (!both) arrange(true, false);
            text_.insertPosition(place);
            text_.showInsertPosition();
            if (both) text_.takeFocus();
        }
    }

    // Ctrl with the wheel: the text larger or smaller. False without Ctrl.
    private bool wheelZoom()
    {
        if ((fl.core.eventState() & (stateCtrl | stateAlt | stateMeta | stateShift)) != stateCtrl) return false;
        int dy = fl.core.eventDy();
        if (dy != 0) textsize(cast(Fontsize)(textsize() + (dy < 0 ? 2 : -2)));
        return true;
    }

    // ---- Scrolling together ---------------------------------------------

    // The text pane was drawn: when it scrolled, the page follows, after
    // the drawing.
    private void textDrawn()
    {
        if (syncPending_ || !pageShown_ || text_.topPosition() == lastTop_) return;
        syncPending_ = true;
        fl.core.addTimeout(0, syncLater_);
    }

    private void scheduleSync()
    {
        if (syncPending_) return;
        syncPending_ = true;
        fl.core.addTimeout(0, syncLater_);
    }

    // Scrolls the page so that the source line at the text pane's top is
    // at the page's top (MarkdownView.scrollToSourceLine()).
    private void syncScroll()
    {
        if (!textShown_ || !pageShown_) return;
        int top = text_.topPosition();
        if (top == lastTop_) return;
        bool followed = lastTop_ == followedPage;
        lastTop_ = top;
        if (followed) return; // the text pane just followed the page
        movingPage_ = true;
        scope (exit) movingPage_ = false;
        page_.scrollToSourceLine(buf_.countLines(0, top));
    }

    // The other way: when the page is scrolled (or a link to a heading is
    // followed), the text pane scrolls so that the source line at the
    // page's top is at its own top. Its cursor stays where it is.
    private void followPage()
    {
        if (movingPage_ || !textShown_) return;
        int pos = buf_.skipLines(0, page_.topSourceLine());
        // scroll() counts the lines on screen, from 1, wrapped ones included.
        text_.scroll(text_.countLines(0, pos, true) + 1, 0);
        // The text pane scrolls when it is next drawn, and near the end of
        // the text it can't put the line at its top: the next sync takes
        // its top as it is, instead of moving the page back.
        lastTop_ = followedPage;
    }

    // Text was typed on the page: the text pane's cursor goes to the same
    // place, and the text pane shows it. The page has already moved the
    // text pane to its own top (followPage()); this scrolls on from there
    // only as far as the cursor needs.
    private void followPageEdit()
    {
        pageEdited_ = false;
        if (!textShown_) return;
        text_.insertPosition(page_.insertPlace());
        text_.showInsertPosition();
    }

    // ---- Tables -----------------------------------------------------------

    private enum TableOp { rowAbove, rowBelow, columnLeft, columnRight, deleteRow, deleteColumn }

    // A table command on the cell at source line `line` and column
    // `column`, or with line -1 on the cursor's cell. One step to undo.
    private void tableCommand(TableOp op, int line = -1, int column = -1)
    {
        runFormat(() {
            if (line < 0) cellOf(text_.insertPosition(), line, column);
            editTable(op, line, column);
        });
    }

    // The table that source line `line` is in: its first line, its number
    // of lines and of columns. False outside a table.
    private bool tableAt(int line, out int first, out int count, out int cols)
    {
        import fl.markdown : parseMarkdown, MdBlock, MdBlockKind;
        bool found;
        int f, n, c;
        void walk(const MdBlock b)
        {
            if (b is null || found) return;
            if (b.kind == MdBlockKind.table && b.line >= 0 && line >= b.line && line < b.line + b.lineCount)
            {
                f = b.line;
                n = b.lineCount;
                c = cast(int) b.aligns.length;
                found = true;
                return;
            }
            foreach (k; b.children) walk(k);
        }
        walk(parseMarkdown(buf_.text()));
        first = f;
        count = n;
        cols = c;
        return found;
    }

    // The source line of position `pos` and the table column it is in
    // (the number of cell borders before it on its line).
    private void cellOf(int pos, out int line, out int column)
    {
        line = buf_.countLines(0, pos);
        auto row = TableRow.parse(buf_.textRange(buf_.lineStart(pos), pos), false);
        column = row.cells.length > 0 ? cast(int) row.cells.length - 1 : 0;
    }

    private void editTable(TableOp op, int line, int column)
    {
        import std.algorithm : max, min;
        int first, count, cols;
        if (!tableAt(line, first, count, cols)) return;
        int start = buf_.skipLines(0, first);
        int end = buf_.lineEnd(buf_.skipLines(start, count - 1));
        TableRow[] rows;
        for (int p = start; ; p = buf_.skipLines(p, 1))
        {
            rows ~= TableRow.parse(buf_.textRange(p, buf_.lineEnd(p)), true);
            if (rows.length == count) break;
        }
        int r = line - first;
        if (r == 1) r = 0; // the delimiter row (|---|) counts as the header's
        int c = min(max(column, 0), cols - 1);

        // A new row, laid out as the header row is.
        TableRow emptyRow()
        {
            TableRow e = rows[0];
            e.cells = null;
            foreach (k; 0 .. cols) e.cells ~= "  ";
            if (cols == 1) e.leadPipe = e.trailPipe = true;
            return e;
        }

        int targetRow = r, targetCol = c;
        final switch (op)
        {
        case TableOp.rowAbove:
            if (r == 0)
                rows = [emptyRow(), rows[1], rows[0]] ~ rows[2 .. $];
            else
                rows = rows[0 .. r] ~ emptyRow() ~ rows[r .. $];
            break;
        case TableOp.rowBelow:
            targetRow = r == 0 ? 2 : r + 1;
            rows = rows[0 .. targetRow] ~ emptyRow() ~ rows[targetRow .. $];
            break;
        case TableOp.deleteRow:
            if (rows.length == 2) return removeTable(start, end);
            if (r == 0)
                rows = [rows[2], rows[1]] ~ rows[3 .. $];
            else
            {
                rows = rows[0 .. r] ~ rows[r + 1 .. $];
                if (targetRow >= rows.length) targetRow = cast(int) rows.length - 1;
                if (targetRow == 1) targetRow = 0;
            }
            break;
        case TableOp.columnLeft, TableOp.columnRight:
            targetCol = op == TableOp.columnLeft ? c : c + 1;
            string dashes = rows[1].cells.length && rows[1].cells[0].startsWith(" ") ? " --- " : "---";
            foreach (k, ref row; rows)
            {
                while (row.cells.length < targetCol) row.cells ~= "  ";
                row.cells = row.cells[0 .. targetCol] ~ (k == 1 ? dashes : "  ") ~ row.cells[targetCol .. $];
            }
            break;
        case TableOp.deleteColumn:
            if (cols == 1) return removeTable(start, end);
            foreach (ref row; rows)
            {
                if (c < row.cells.length) row.cells = row.cells[0 .. c] ~ row.cells[c + 1 .. $];
                // One column: without both outer pipes a row is no table row.
                if (cols == 2) row.leadPipe = row.trailPipe = true;
            }
            if (targetCol > cols - 2) targetCol = cols - 2;
            break;
        }

        string text;
        int target = start;
        foreach (k, ref row; rows)
        {
            if (k > 0) text ~= "\n";
            int[] cellStarts;
            string t = row.text(cellStarts);
            if (k == targetRow)
                target = start + cast(int) text.length
                    + (targetCol < cellStarts.length ? cellStarts[targetCol] : cast(int) t.length);
            text ~= t;
        }
        buf_.replace(start, end, text);
        buf_.unselect();
        text_.insertPosition(target);
        text_.showInsertPosition();
    }

    // Takes the table from start to end away, with its line ending, and
    // with the blank line after it when there is one before it too.
    private void removeTable(int start, int end)
    {
        int e = end < buf_.length() ? end + 1 : end;
        bool blankBefore = start == 0 || (start >= 2 && buf_.byteAt(start - 2) == '\n');
        if (blankBefore && e < buf_.length() && buf_.byteAt(e) == '\n') e++;
        buf_.remove(start, e);
        buf_.unselect();
        text_.insertPosition(start);
        text_.showInsertPosition();
    }

    // The menu of a right click on a table: the pane's `editItems`, then
    // the table commands. Runs the table command picked on the cell at
    // `line`, `column`; returns the index of an edit item picked, or -1.
    private int tableMenu(MenuItem[] editItems, int line, int column)
    {
        MenuItem[] items = editItems.dup;
        items[$ - 1].flags |= menuDivider;
        foreach (k, t; tableMenuText)
            items ~= MenuItem(t, 0, null, k == 1 || k == 3 ? menuDivider : cast(MenuFlags) 0);
        items ~= MenuItem.init;
        int sx, sy;
        fl.core.getMouse(sx, sy);
        auto picked = popup(&items[0], sx, sy);
        if (picked is null) return -1;
        int k = cast(int)(picked - &items[0]);
        if (k < editItems.length) return k;
        tableCommand(cast(TableOp)(k - editItems.length), line, column);
        return -1;
    }

    // ---- Formatting -------------------------------------------------------

    // Inline marks: bold `**`, italic `*`, strikethrough `~~` and code `` ` ``.

    // Whether `text` is marked with `mark` at both ends. For bold that is two
    // or more asterisks, for italic an odd number, since `***text***` is both.
    private bool markedWith(string text, string mark)
    {
        char c = mark[0];
        size_t n, m;
        while (n < text.length && text[n] == c) n++;
        while (m < text.length - n && text[$ - 1 - m] == c) m++;
        if (n * 2 > text.length) return false;
        if (c == '*')
        {
            bool ok(size_t k) => mark == "**" ? k >= 2 : k % 2 == 1;
            return ok(n) && ok(m);
        }
        return n >= mark.length && m >= mark.length;
    }

    // The number of characters c just before or just after position p.
    private int runBefore(int p, char c)
    {
        int n;
        while (p - n > 0 && buf_.byteAt(p - n - 1) == c) n++;
        return n;
    }

    private int runAfter(int p, char c) /// ditto
    {
        int n;
        while (p + n < buf_.length() && buf_.byteAt(p + n) == c) n++;
        return n;
    }

    // Marks the selection with `mark`, or takes the mark off if it has it
    // (inside the selection or just around it); with nothing selected,
    // inserts the pair of marks with the cursor between them.
    private void toggleMark(string mark)
    {
        int m = cast(int) mark.length;
        int start, end;
        if (!buf_.selectionPosition(start, end))
        {
            int p = text_.insertPosition();
            // An empty pair around the cursor: taken away again.
            if (p >= m && buf_.textRange(p - m, p) == mark && buf_.textRange(p, p + m) == mark
                && runBefore(p, mark[0]) == m && runAfter(p, mark[0]) == m)
            {
                buf_.remove(p - m, p + m);
                text_.insertPosition(p - m);
                return;
            }
            // In the middle of a word: the whole word gets the mark, or
            // loses it.
            if (isWordByte(p - 1) && isWordByte(p))
            {
                markWord(p, mark);
                return;
            }
            // Elsewhere in text marked so: the cursor goes after the closing
            // mark, so that what is typed next is not.
            int spanStart, after;
            if (markedSpan(p, mark, spanStart, after))
            {
                text_.insertPosition(after);
                return;
            }
            buf_.insert(p, mark ~ mark);
            text_.insertPosition(p + m);
            return;
        }
        string sel = buf_.textRange(start, end);
        char c = mark[0];
        if (markedWith(sel, mark))
        {
            // **text** selected: take the marks off inside the selection.
            buf_.replace(start, end, sel[m .. $ - m]);
            selectText(start, end - 2 * m);
        }
        else if (markedWith(buf_.textRange(start - runBefore(start, c), end + runAfter(end, c)), mark))
        {
            // text selected inside **text**: take off the marks around it.
            buf_.replace(start - m, end + m, sel);
            selectText(start - m, end - m);
        }
        else
        {
            buf_.replace(start, end, mark ~ sel ~ mark);
            selectText(start + m, end + m);
        }
    }

    // Runs a Format command. When the page was the pane last typed in, the
    // command works on the page's selection or cursor: they are handed to the text pane
    // first, and what the command selects (or where it leaves the cursor)
    // comes back to the page. When the page doesn't show it, the text
    // pane takes the focus.
    private void runFormat(void delegate() command)
    {
        if (lastPane_ !is page_)
        {
            command();
            return;
        }
        int start, end;
        if (page_.selectionPlaces(start, end))
            selectText(start, end);
        else
        {
            buf_.unselect();
            text_.insertPosition(page_.insertPlace());
        }
        command();
        bool shown = true;
        if (buf_.selectionPosition(start, end))
            shown = page_.selectPlaces(start, end);
        else
            page_.insertPlace(text_.insertPosition());
        if (!shown)
        {
            text_.showInsertPosition();
            text_.takeFocus();
        }
        if (toAddress_)
        {
            toAddress_ = false;
            switchPane(page_);
        }
    }

    // Whether the byte at q is part of a word: a letter, a digit, '_', or a
    // character beyond ASCII.
    private bool isWordByte(int q)
    {
        import std.ascii : isAlphaNum;
        if (q < 0 || q >= buf_.length()) return false;
        char c = cast(char) buf_.byteAt(q);
        return isAlphaNum(c) || c == '_' || c >= 0x80;
    }

    // The word that position p is in the middle of gets `mark`; when it is
    // marked so already, the word loses the mark, and the rest of the
    // marked text around it keeps it. The cursor stays at its character.
    private void markWord(int p, string mark)
    {
        import std.string : stripLeft, stripRight;
        int ws = p, we = p;
        while (isWordByte(ws - 1)) ws--;
        while (isWordByte(we)) we++;
        int s, e;
        if (!markedSpan(p, mark, s, e))
        {
            buf_.replace(ws, we, mark ~ buf_.textRange(ws, we) ~ mark);
            text_.insertPosition(p + cast(int) mark.length);
            return;
        }
        // The marks as written ("__" for "**", "``" for "`"...).
        char c = cast(char) buf_.byteAt(s);
        int ml = mark == "**" ? 2 : mark == "*" ? 1 : runAfter(s, c);
        if (mark == "~~" && ml > 2) ml = 2;
        string open = buf_.textRange(s, s + ml), close = buf_.textRange(e - ml, e);
        int cs = s + ml, ce = e - ml;
        if (ws < cs) ws = cs;
        if (we > ce) we = ce;
        string before = buf_.textRange(cs, ws), word = buf_.textRange(ws, we),
            after = buf_.textRange(we, ce);
        // Spaces next to the word go outside the marks that stay.
        string beforeSpace = before[before.stripRight().length .. $];
        before = before.stripRight();
        string afterSpace = after[0 .. after.length - after.stripLeft().length];
        after = after.stripLeft();
        buf_.replace(s, e, (before.length ? open ~ before ~ close : "") ~ beforeSpace ~ word
            ~ afterSpace ~ (after.length ? open ~ after ~ close : ""));
        text_.insertPosition(s + (before.length ? 2 * ml + cast(int) before.length : 0)
            + cast(int) beforeSpace.length + (p - ws));
    }

    // The text marked with `mark` (bold for "**", italic for "*",
    // strikethrough for "~~", code for "`") that position p is in, the
    // innermost if more than one: from its opening mark (start) to after its
    // closing mark (end). False if p isn't in such text.
    private bool markedSpan(int p, string mark, out int start, out int end)
    {
        import fl.markdown : parseMarkdown, MdBlock, MdInline, MdInlineKind;
        MdInlineKind kind = mark == "**" ? MdInlineKind.strong : mark == "*" ? MdInlineKind.emphasis
            : mark == "~~" ? MdInlineKind.strike : MdInlineKind.code;
        bool found;
        int s, e;
        void walk(const(MdInline)[] list)
        {
            foreach (ref i; list)
            {
                if (i.kind == kind && i.start < p && p < i.end)
                {
                    s = i.start;
                    e = i.end;
                    found = true;
                }
                walk(i.children);
            }
        }
        void blocks(const MdBlock b)
        {
            walk(b.inlines);
            foreach (row; b.rows) foreach (cell; row) walk(cell);
            foreach (c; b.children) blocks(c);
        }
        blocks(parseMarkdown(buf_.text()));
        start = s;
        end = e;
        return found;
    }

    // Selects the text from start to end, with the cursor at its end.
    private void selectText(int start, int end)
    {
        buf_.select(start, end);
        text_.insertPosition(end);
    }

    // A link or an image: the selection, or the word the cursor is in the
    // middle of, becomes the link's text (an image's description), with
    // an empty address: `[text]()`, `![text]()`. The cursor goes in the
    // address, from the page by a Tab to the text pane (see runFormat()).
    // With no text, a link gets `[]()` with the cursor in it, to type the
    // text; an image gets `![figure]()` with "figure" selected, to type
    // over. Pressed again in a link or image, the cursor goes after it.
    private void makeLink(bool image)
    {
        int start, end;
        if (!buf_.selectionPosition(start, end))
            start = end = text_.insertPosition();
        int linkEnd = linkEndAround(start, end);
        if (linkEnd >= 0)
        {
            buf_.unselect();
            text_.insertPosition(linkEnd);
            return;
        }
        // In the middle of a word, the whole word is the text.
        if (start == end && isWordByte(start - 1) && isWordByte(start))
        {
            while (isWordByte(start - 1)) start--;
            while (isWordByte(end)) end++;
        }
        string text = buf_.textRange(start, end);
        string open = image ? "![" : "[";
        int at = start + cast(int) open.length;
        if (text.length == 0 && image)
        {
            buf_.replace(start, end, "![figure]()");
            selectText(at, at + 6);
            return;
        }
        buf_.replace(start, end, open ~ text ~ "]()");
        buf_.unselect();
        at += cast(int) text.length;
        text_.insertPosition(lastPane_ is page_ || text.length == 0 ? at : at + 2);
        toAddress_ = lastPane_ is page_ && text.length > 0;
    }

    // The end of the link (or image) that holds the text from `start` to
    // `end`, inside it from just after its `[` to just before its end;
    // -1 when there is none.
    private int linkEndAround(int start, int end)
    {
        int linkStart;
        return linkEndAround(start, end, linkStart);
    }

    // ditto, and where the link starts.
    private int linkEndAround(int start, int end, out int linkStart)
    {
        import fl.markdown : parseMarkdown, MdBlock, MdInline, MdInlineKind;
        int found = -1, from = -1;
        void walkInlines(const(MdInline)[] list)
        {
            foreach (ref i; list)
            {
                if ((i.kind == MdInlineKind.link || i.kind == MdInlineKind.image)
                    && start > i.start && end < i.end)
                {
                    found = i.end;
                    from = i.start;
                }
                walkInlines(i.children);
            }
        }
        void walk(const MdBlock b)
        {
            if (b is null) return;
            walkInlines(b.inlines);
            foreach (row; b.rows)
                foreach (cell; row) walkInlines(cell);
            foreach (c; b.children) walk(c);
        }
        walk(parseMarkdown(buf_.text()));
        linkStart = from;
        return found;
    }

    // The end of the link whose address position `p` is in (between its
    // `](` and its closing `)`); -1 when there is none.
    private int linkAddressEnd(int p)
    {
        import std.algorithm : canFind;
        int ls;
        int e = linkEndAround(p, p, ls);
        if (e < 0) return -1;
        return buf_.textRange(ls, p).canFind("](") && buf_.byteAt(e - 1) == ')' ? e : -1;
    }

    // Line elements: headings, lists, quotes and code blocks change every
    // line the selection is on, or the cursor's line.

    // The start and end of the lines the selection is on, or the cursor's
    // line. A selection that ends at the start of a line doesn't take that
    // line in.
    private void currentLines(out int start, out int end)
    {
        int s, e;
        if (!buf_.selectionPosition(s, e)) s = e = text_.insertPosition();
        else if (e > s && buf_.byteAt(e - 1) == '\n') e--;
        start = buf_.lineStart(s);
        end = buf_.lineEnd(e);
    }

    // Replaces the current lines with what `change` makes of them, as one
    // step to undo. Afterwards the changed lines are selected, or, when
    // nothing was selected, the cursor is at the end of the last one.
    private void changeLines(string[] delegate(string[] lines) change)
    {
        import std.array : join, split;
        bool hadSelection = buf_.selected();
        int start, end;
        currentLines(start, end);
        string text = buf_.textRange(start, end);
        string[] lines = text.length ? text.split("\n") : [""];
        string result = change(lines).join("\n");
        buf_.replace(start, end, result);
        int newEnd = start + cast(int) result.length;
        if (hadSelection) selectText(start, newEnd);
        else
        {
            buf_.unselect();
            text_.insertPosition(newEnd);
        }
    }

    // The length of a heading's marks ("## "), or 0 if the line is no heading.
    private size_t headingMarks(string line)
    {
        size_t n;
        while (n < line.length && n < 6 && line[n] == '#') n++;
        if (n == 0) return 0;
        if (n == line.length) return n;
        return line[n] == ' ' ? n + 1 : 0;
    }

    // The length of a line's list marker ("- ", "* ", "+ ", or "1. ", "1) "
    // for a numbered list), or 0.
    private size_t listMarker(string line, bool numbered)
    {
        import std.algorithm : canFind;
        import std.ascii : isDigit;
        if (!numbered)
            return line.length >= 2 && "-*+".canFind(line[0]) && line[1] == ' ' ? 2 : 0;
        size_t i;
        while (i < line.length && isDigit(line[i])) i++;
        return i > 0 && i + 1 < line.length && (line[i] == '.' || line[i] == ')') && line[i + 1] == ' '
            ? i + 2 : 0;
    }

    // A heading of `level` 1 to 6, or 0 for normal text. Pressed again on a
    // heading of that level, the heading becomes normal text.
    private void setHeading(int level)
    {
        import std.algorithm : all;
        import std.array : replicate;
        changeLines((lines) {
            string marks = "#".replicate(level) ~ " ";
            bool already = level > 0 && lines.all!(l => headingMarks(l) == marks.length && l.startsWith(marks[0 .. $ - 1]));
            foreach (ref l; lines)
            {
                l = l[headingMarks(l) .. $];
                if (level > 0 && !already) l = marks ~ l;
            }
            return lines;
        });
    }

    // A bullet or numbered list item on each line that has text (or on the
    // line itself, when it is a single empty line); pressed again on such a
    // list, the markers come off. A list of the other kind is changed over.
    private void toggleList(bool numbered)
    {
        import std.algorithm : all, any, max;
        import std.conv : to;
        changeLines((lines) {
            bool already = lines.any!(l => l.length > 0)
                && lines.all!(l => l.length == 0 || listMarker(l, numbered) > 0);
            int n = 1;
            foreach (ref l; lines)
            {
                if (l.length == 0 && lines.length > 1) continue;
                l = l[max(listMarker(l, false), listMarker(l, true)) .. $];
                if (!already) l = (numbered ? (n++).to!string ~ ". " : "- ") ~ l;
            }
            return lines;
        });
    }

    // A block quote: "> " before every line; pressed again on a quote, the
    // marks come off.
    private void toggleQuote()
    {
        import std.algorithm : all;
        changeLines((lines) {
            bool already = lines.all!(l => l.startsWith(">"));
            foreach (ref l; lines)
            {
                if (already) l = l.startsWith("> ") ? l[2 .. $] : l[1 .. $];
                else l = l.length || lines.length == 1 ? "> " ~ l : ">";
            }
            return lines;
        });
    }

    // A code block of D: fences on lines of their own around the lines, the
    // first one ```D, so the page colours the code as D; pressed again on a
    // fenced block, the fences come off. On an empty line it inserts an empty
    // block with the cursor inside.
    private void toggleCodeBlock()
    {
        int start, end;
        // In a code block, with nothing selected: out of it, to a new
        // paragraph after it.
        int after = buf_.selected() ? -1 : codeBlockEnd(text_.insertPosition());
        if (after >= 0)
        {
            string rest = buf_.textRange(after, buf_.length());
            // A blank line after the block, and one before the text that
            // follows.
            string ins = rest.length == 0 || rest.startsWith("\n\n") ? "\n\n" : "\n\n\n";
            buf_.insert(after, ins);
            text_.insertPosition(after + 2);
            return;
        }
        currentLines(start, end);
        if (!buf_.selected() && start == end)
        {
            buf_.insert(start, "```D\n\n```");
            text_.insertPosition(start + 5);
            return;
        }
        changeLines((lines) {
            if (lines.length >= 2 && lines[0].startsWith("```") && lines[$ - 1].startsWith("```"))
                return lines[1 .. $ - 1];
            return ["```D"] ~ lines ~ ["```"];
        });
    }

    // The end of the last line of the code block that position p is in
    // (its closing fence); -1 if p isn't in a code block.
    private int codeBlockEnd(int p)
    {
        import fl.markdown : parseMarkdown, MdBlock, MdBlockKind;
        int line = buf_.countLines(0, p);
        int found = -1;
        void walk(const MdBlock b)
        {
            if (b is null || found >= 0) return;
            if (b.kind == MdBlockKind.codeBlock && b.line >= 0 && line >= b.line && line < b.line + b.lineCount)
                found = buf_.lineEnd(buf_.skipLines(0, b.line + b.lineCount - 1));
            foreach (c; b.children) walk(c);
        }
        walk(parseMarkdown(buf_.text()));
        return found;
    }

    // Blocks of their own: a table or a rule goes after the cursor's line,
    // with a blank line before and after it (a rule right under a line of
    // text would make that line a heading). Returns where the block starts.
    private int insertBlock(string block)
    {
        int p = buf_.lineEnd(text_.insertPosition());
        bool emptyLine = buf_.lineStart(p) == p;
        string before = emptyLine ? "\n" : "\n\n";
        buf_.insert(p, before ~ block ~ "\n\n");
        buf_.unselect();
        text_.insertPosition(p + cast(int)(before.length + block.length) + 2);
        return p + cast(int) before.length;
    }

    private void insertRule()
    {
        insertBlock("---");
    }

    // A table of two columns and two rows, with the first heading selected
    // to type over.
    private void insertTable()
    {
        int t = insertBlock("| Column 1 | Column 2 |\n|---|---|\n|  |  |\n|  |  |");
        selectText(t + 2, t + 10);
    }

}

// A row of a table in the Markdown text, taken apart into the marks of a
// quote or list it is in, its outer pipes and its cells (with their
// spaces), and put together again.
private struct TableRow
{
    string prefix;        // indentation and quote marks
    bool leadPipe, trailPipe;
    string trail;         // the spaces after the last pipe
    string[] cells;

    // With `whole` false, `line` is the start of a line up to a position
    // in it: no trailing pipe is looked for, and the last cell is the one
    // the position is in.
    static TableRow parse(string line, bool whole)
    {
        import std.string : strip;
        TableRow row;
        size_t i;
        while (i < line.length && (line[i] == ' ' || line[i] == '\t' || line[i] == '>')) i++;
        row.prefix = line[0 .. i];
        string rest = line[i .. $];
        // Cell borders: pipes, except escaped ones and those in code.
        size_t from;
        bool inCode;
        for (size_t k = 0; k < rest.length; k++)
        {
            char c = rest[k];
            if (c == '\\' && k + 1 < rest.length) k++;
            else if (c == '`') inCode = !inCode;
            else if (c == '|' && !inCode)
            {
                row.cells ~= rest[from .. k];
                from = k + 1;
            }
        }
        row.cells ~= rest[from .. $];
        if (rest.length && rest[0] == '|')
        {
            row.leadPipe = true;
            row.cells = row.cells[1 .. $];
        }
        if (whole && row.cells.length >= 2 && row.cells[$ - 1].strip().length == 0)
        {
            row.trailPipe = true;
            row.trail = row.cells[$ - 1];
            row.cells = row.cells[0 .. $ - 1];
        }
        return row;
    }

    // The row as text; `cellStarts` are where each cell's text starts in
    // it (in an empty cell, after its first space).
    string text(out int[] cellStarts) const
    {
        string t = prefix ~ (leadPipe ? "|" : "");
        foreach (k, c; cells)
        {
            if (k > 0) t ~= "|";
            size_t sp;
            while (sp < c.length && c[sp] == ' ') sp++;
            if (sp == c.length && sp > 1) sp = 1;
            cellStarts ~= cast(int)(t.length + sp);
            t ~= c;
        }
        if (trailPipe) t ~= "|" ~ trail;
        return t;
    }
}

// The text pane: Tab and the Format keys go to the editor first; when it
// is drawn, the page follows its scrolling.
private class SourcePane : TextEditor
{
    private MarkdownEditor owner;

    this(MarkdownEditor owner, int x, int y, int w, int h)
    {
        super(x, y, w, h);
        this.owner = owner;
    }

    // The text position at the top of the view.
    int topPosition() => xyToPosition(x() + 5, y() + 5);

    override int handle(Event e)
    {
        if (e == Event.focus) owner.lastPane_ = this;
        if (e == Event.keyDown && owner.paneKey(this)) return 1;
        if (e == Event.mouseWheel && owner.wheelZoom()) return 1;
        if (e == Event.push && fl.core.eventButton() == rightMouse && tableClick()) return 1;
        return super.handle(e);
    }

    // A right click on a table: Cut, Copy, Paste and the table commands.
    // False elsewhere.
    private bool tableClick()
    {
        import fl.text_display : cutMenuText, copyMenuText, pasteMenuText, PositionType;
        int pos = xyToPosition(fl.core.eventX(), fl.core.eventY(), PositionType.cursorPos);
        int line, column, first, count, cols;
        owner.cellOf(pos, line, column);
        if (!owner.tableAt(line, first, count, cols)) return false;
        if (fl.core.focus() !is this)
        {
            fl.core.focus(this);
            handle(Event.focus);
        }
        int a, b;
        if (!buffer().selectionPosition(a, b) || pos < a || pos > b)
        {
            buffer().unselect();
            insertPosition(pos);
        }
        auto edit = [MenuItem(cutMenuText), MenuItem(copyMenuText), MenuItem(pasteMenuText)];
        if (!buffer().selected())
        {
            edit[0].deactivate();
            edit[1].deactivate();
        }
        switch (owner.tableMenu(edit, line, column))
        {
        case 0: kfCut(0, this); break;
        case 1: kfCopy(0, this); break;
        case 2: kfPaste(0, this); break;
        default: break;
        }
        return true;
    }

    override void draw()
    {
        super.draw();
        owner.textDrawn();
    }
}

// The formatted page, with Tab and the Format keys as in the text pane.
private class PagePane : MarkdownView
{
    private MarkdownEditor owner;

    this(MarkdownEditor owner, int x, int y, int w, int h)
    {
        super(x, y, w, h);
        this.owner = owner;
    }

    override int handle(Event e)
    {
        if (e == Event.focus) owner.lastPane_ = this;
        if (e == Event.keyDown && owner.paneKey(this)) return 1;
        if (e == Event.mouseWheel && owner.wheelZoom()) return 1;
        int line, column;
        if (e == Event.push && fl.core.eventButton() == rightMouse && editable()
            && tableCellAt(fl.core.eventX(), fl.core.eventY(), line, column))
        {
            // A right click on a table: Copy and the table commands.
            takeFocus();
            auto edit = [MenuItem(copyMenuText)];
            if (!textSelected()) edit[0].deactivate();
            if (owner.tableMenu(edit, line, column) == 0) copy();
            return 1;
        }
        owner.pageEdited_ = false;
        int r = super.handle(e);
        if (owner.pageEdited_) owner.followPageEdit();
        return r;
    }
}

unittest
{
    // The Format commands' editing rules, in the text pane.
    FlGroup.current(null);
    auto me = new MarkdownEditor(0, 0, 800, 300);
    scope (exit) FlGroup.current(null);

    void set(string text, int start, int end)
    {
        me.buf_.text(text);
        if (end > start) me.selectText(start, end);
        else { me.buf_.unselect(); me.text_.insertPosition(start); }
    }

    // With nothing selected: a pair with the cursor between; in marked
    // text the cursor goes after the closing mark; an empty pair goes.
    set("a word", 2, 2);
    me.toggleMark("**");
    assert(me.buf_.text() == "a ****word" && me.text_.insertPosition() == 4);
    me.toggleMark("**");
    assert(me.buf_.text() == "a word" && me.text_.insertPosition() == 2);
    set("a **bold** b", 8, 8);
    me.toggleMark("**");
    assert(me.text_.insertPosition() == 10 && me.buf_.text() == "a **bold** b");
    set("a *it* b `co` c", 5, 5);
    me.toggleMark("*");
    assert(me.text_.insertPosition() == 6);

    // In the middle of a word, as in Word: the whole word gets the mark
    // or loses it; the cursor stays at its character.
    set("a word b", 4, 4);
    me.toggleMark("**");
    assert(me.buf_.text() == "a **word** b" && me.text_.insertPosition() == 6);
    me.toggleMark("**");
    assert(me.buf_.text() == "a word b" && me.text_.insertPosition() == 4);
    set("**two words**", 8, 8);
    me.toggleMark("**");
    assert(me.buf_.text() == "**two** words" && me.text_.insertPosition() == 10, me.buf_.text());
    set("**two words**", 3, 3);
    me.toggleMark("**");
    assert(me.buf_.text() == "two **words**" && me.text_.insertPosition() == 1, me.buf_.text());
    set("__one two three__", 8, 8);
    me.toggleMark("**");
    assert(me.buf_.text() == "__one__ two __three__" && me.text_.insertPosition() == 10, me.buf_.text());
    set("a `foo` b", 4, 4);
    me.toggleMark("`");
    assert(me.buf_.text() == "a foo b" && me.text_.insertPosition() == 3, me.buf_.text());
    set("a *it* b `co` c", 10, 10);
    me.toggleMark("`");
    assert(me.text_.insertPosition() == 13);

    // Marks go on, come off from inside or around, and combine.
    set("a word here", 2, 6);
    me.toggleMark("**");
    assert(me.buf_.text() == "a **word** here");
    me.toggleMark("**");
    assert(me.buf_.text() == "a word here");
    set("a **word** here", 2, 10);
    me.toggleMark("**");
    assert(me.buf_.text() == "a word here");
    set("a **word** here", 4, 8);
    me.toggleMark("*");
    assert(me.buf_.text() == "a ***word*** here");
    me.toggleMark("*");
    assert(me.buf_.text() == "a **word** here");
    set("x", 0, 1);
    me.toggleMark("~~");
    assert(me.buf_.text() == "~~x~~");
    set("", 0, 0);
    me.toggleMark("`");
    assert(me.buf_.text() == "``" && me.text_.insertPosition() == 1);

    // A link of the selection or of the word around the cursor, with
    // the cursor in its empty address; with no text, in its text. An
    // image the same, but with no text "figure" is selected.
    set("see this", 4, 8);
    me.makeLink(false);
    assert(me.buf_.text() == "see [this]()" && me.text_.insertPosition() == 11);
    set("see this", 6, 6);
    me.makeLink(false);
    assert(me.buf_.text() == "see [this]()" && me.text_.insertPosition() == 11);
    set("see ", 4, 4);
    me.makeLink(false);
    assert(me.buf_.text() == "see []()" && me.text_.insertPosition() == 5);
    set("", 0, 0);
    me.makeLink(true);
    assert(me.buf_.text() == "![figure]()" && me.buf_.selectionText() == "figure");
    set("a cat", 3, 3);
    me.makeLink(true);
    assert(me.buf_.text() == "a ![cat]()" && me.text_.insertPosition() == 9);
    me.makeLink(true);
    assert(me.buf_.text() == "a ![cat]()" && me.text_.insertPosition() == 10);

    // Headings: set, changed, taken off.
    set("Title\nbody", 2, 2);
    me.setHeading(2);
    assert(me.buf_.text() == "## Title\nbody");
    me.setHeading(1);
    assert(me.buf_.text() == "# Title\nbody");
    me.setHeading(1);
    assert(me.buf_.text() == "Title\nbody");
    set("", 0, 0);
    me.setHeading(3);
    assert(me.buf_.text() == "### " && me.text_.insertPosition() == 4);

    // Lists: on the lines with text, changed over, taken off.
    set("one\n\ntwo\nnext", 0, 9);
    me.toggleList(false);
    assert(me.buf_.text() == "- one\n\n- two\nnext", me.buf_.text());
    me.toggleList(true);
    assert(me.buf_.text() == "1. one\n\n2. two\nnext", me.buf_.text());
    me.toggleList(true);
    assert(me.buf_.text() == "one\n\ntwo\nnext", me.buf_.text());

    // Quotes keep empty lines inside the quote.
    set("a\n\nb", 0, 4);
    me.toggleQuote();
    assert(me.buf_.text() == "> a\n>\n> b");
    me.toggleQuote();
    assert(me.buf_.text() == "a\n\nb");

    // Code blocks: fenced, unfenced, or an empty one to type into.
    set("x = 1;\ny = 2;", 0, 13);
    me.toggleCodeBlock();
    assert(me.buf_.text() == "```D\nx = 1;\ny = 2;\n```");
    me.toggleCodeBlock();
    assert(me.buf_.text() == "x = 1;\ny = 2;");
    set("", 0, 0);
    me.toggleCodeBlock();
    assert(me.buf_.text() == "```D\n\n```" && me.text_.insertPosition() == 5);

    // Blocks go after the line, with blank lines around them.
    set("text", 1, 1);
    me.insertRule();
    assert(me.buf_.text() == "text\n\n---\n\n");
    set("text", 0, 0);
    me.insertTable();
    assert(me.buf_.selectionText() == "Column 1");
}

unittest
{
    // The Format commands with the page typed in last work at the page's
    // cursor. (Opens a window for the focus.)
    import fl.window : Window;
    FlGroup.current(null);
    auto win = new Window(800, 300);
    auto me = new MarkdownEditor(0, 0, 800, 300);
    win.end();
    scope (exit) FlGroup.current(null);
    win.show();
    me.page().takeFocus();
    foreach (mark; ["**", "`"])
    {
        void press() { if (mark == "**") me.bold(); else me.codeSpan(); }
        me.buf_.text("word\n");
        me.page_.insertPosition(4);
        press();
        assert(me.buf_.text() == "word" ~ mark ~ mark ~ "\n" && fl.core.focus() is me.page_);
        me.page_.typeText("x");
        me.page_.typeText("y");
        assert(me.buf_.text() == "word" ~ mark ~ "xy" ~ mark ~ "\n", me.buf_.text());
        // Pressed again, the cursor goes after the closing mark.
        press();
        me.page_.typeText("z");
        assert(me.buf_.text() == "word" ~ mark ~ "xy" ~ mark ~ "z\n", me.buf_.text());
    }

    // A code block made from the page: the page's cursor goes into it.
    me.buf_.text("");
    me.page_.insertPlace(0);
    me.codeBlock();
    assert(me.buf_.text() == "```D\n\n```" && fl.core.focus() is me.page_);
    me.page_.typeText("x;");
    assert(me.buf_.text() == "```D\nx;\n```", me.buf_.text());
    // Pressed again in the block: on to a new paragraph after it.
    me.codeBlock();
    me.page_.typeText("y");
    assert(me.buf_.text() == "```D\nx;\n```\n\ny", me.buf_.text());
    // With text after the block, a blank line before that text too.
    me.buf_.text("```\nx\n```\nnext\n");
    me.page_.insertPlace(4);
    me.codeBlock();
    me.page_.typeText("y");
    assert(me.buf_.text() == "```\nx\n```\n\ny\n\nnext\n", me.buf_.text());
    // In the text pane the same.
    me.buf_.text("```\nx\n```");
    me.text_.insertPosition(5);
    me.text_.takeFocus();
    me.codeBlock();
    assert(me.buf_.text() == "```\nx\n```\n\n" && me.text_.insertPosition() == 11, me.buf_.text());
    me.page().takeFocus();

    // Showing one pane: it fills the widget; the last can't be hidden.
    me.showText(false);
    assert(!me.textShown() && me.page_.w() == 800 && me.children == 1);
    me.showPage(false);
    assert(me.pageShown());
    me.showText(true);
    assert(me.children == 2 && me.text_.x() == 0 && me.page_.x() == me.text_.w()
        && me.text_.w() + me.page_.w() == 800);
    me.showPage(false);
    assert(me.text_.w() == 800 && me.lastPane_ is me.text_);
    me.showPage(true);

    // The callback: for changes by typing, not by value().
    int calls;
    me.callback((Widget) { calls++; });
    me.value("# Title\n");
    assert(calls == 0 && me.value() == "# Title\n" && me.page_.value() == "# Title\n");
    me.page_.insertPlace(7);
    me.page_.typeText("s");
    assert(calls == 1 && me.value() == "# Titles\n");
    win.hide();
}

unittest
{
    // The text size: both panes, kept in range; Ctrl with the wheel.
    import fl.enumerations : stateCtrl;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.resetForTest();
    }
    auto me = new MarkdownEditor(0, 0, 800, 300);
    assert(me.text_.textsize() == me.page_.textsize());
    me.textsize(20);
    assert(me.textsize() == 20 && me.text_.textsize() == 20);
    me.textsize(100);
    assert(me.textsize() == MarkdownEditor.maxTextSize && me.text_.textsize() == MarkdownEditor.maxTextSize);
    me.textsize(1);
    assert(me.textsize() == MarkdownEditor.minTextSize);
    fl.core.eState_ = stateCtrl;
    fl.core.eDy_ = -1;                // wheel up: larger
    assert(me.page_.handle(Event.mouseWheel) == 1);
    assert(me.textsize() == MarkdownEditor.minTextSize + 2);
    fl.core.eDy_ = 1;
    assert(me.text_.handle(Event.mouseWheel) == 1);
    assert(me.textsize() == MarkdownEditor.minTextSize);
    fl.core.eState_ = 0;              // without Ctrl the wheel scrolls
    me.text_.handle(Event.mouseWheel);
    assert(me.textsize() == MarkdownEditor.minTextSize);
}

unittest
{
    // The table commands, on the cursor's cell in the text pane.
    FlGroup.current(null);
    auto me = new MarkdownEditor(0, 0, 800, 300);
    scope (exit) FlGroup.current(null);
    enum table = "Text\n\n| A | B |\n|---|:-:|\n| 1 | 2 |\n| 3 | 4 |\n\nMore\n";

    // Puts the cursor just after `at` in the text.
    void set(string text, string at)
    {
        import std.string : indexOf;
        me.buf_.text(text);
        me.buf_.unselect();
        me.text_.insertPosition(cast(int)(text.indexOf(at) + at.length));
    }
    string after(string text) => me.buf_.text()[me.text_.insertPosition() .. $];

    set(table, "| 1");
    assert(me.inTable());
    me.insertRowAbove();
    assert(me.buf_.text() == "Text\n\n| A | B |\n|---|:-:|\n|  |  |\n| 1 | 2 |\n| 3 | 4 |\n\nMore\n");
    assert(after("").startsWith(" |  |\n| 1"));
    me.buf_.undo();
    assert(me.buf_.text() == table);

    set(table, "| 1");
    me.insertRowBelow();
    assert(me.buf_.text() == "Text\n\n| A | B |\n|---|:-:|\n| 1 | 2 |\n|  |  |\n| 3 | 4 |\n\nMore\n");

    // Above the header: a new header; below it: the first row.
    set(table, "| A");
    me.insertRowAbove();
    assert(me.buf_.text() == "Text\n\n|  |  |\n|---|:-:|\n| A | B |\n| 1 | 2 |\n| 3 | 4 |\n\nMore\n");
    set(table, "|---");
    me.insertRowBelow();
    assert(me.buf_.text() == "Text\n\n| A | B |\n|---|:-:|\n|  |  |\n| 1 | 2 |\n| 3 | 4 |\n\nMore\n");

    set(table, "| 2");
    me.insertColumnLeft();
    assert(me.buf_.text() == "Text\n\n| A |  | B |\n|---|---|:-:|\n| 1 |  | 2 |\n| 3 |  | 4 |\n\nMore\n");
    assert(after("").startsWith(" | 2 |"));
    set(table, "| 2");
    me.insertColumnRight();
    assert(me.buf_.text() == "Text\n\n| A | B |  |\n|---|:-:|---|\n| 1 | 2 |  |\n| 3 | 4 |  |\n\nMore\n");

    set(table, "| 3");
    me.deleteRow();
    assert(me.buf_.text() == "Text\n\n| A | B |\n|---|:-:|\n| 1 | 2 |\n\nMore\n");
    assert(after("").startsWith("1 | 2"));
    set(table, "| A");
    me.deleteRow();
    assert(me.buf_.text() == "Text\n\n| 1 | 2 |\n|---|:-:|\n| 3 | 4 |\n\nMore\n");
    set(table, "| 1");
    me.deleteColumn();
    assert(me.buf_.text() == "Text\n\n| B |\n|:-:|\n| 2 |\n| 4 |\n\nMore\n");

    // A table of only a header, or of one column, goes with its blank line.
    set("Text\n\n| A | B |\n|---|---|\n\nMore\n", "| A");
    me.deleteRow();
    assert(me.buf_.text() == "Text\n\nMore\n");
    set("Text\n\n| A |\n|---|\n| 1 |\n\nMore\n", "| 1");
    me.deleteColumn();
    assert(me.buf_.text() == "Text\n\nMore\n");

    // Without outer pipes, in a quote, with escaped pipes and code.
    set("a | b\n--|--\n1 | 2\n", "1");
    me.insertColumnRight();
    assert(me.buf_.text() == "a |  | b\n--|---|--\n1 |  | 2\n");
    set("> | A | B |\n> |---|---|\n> | x \\| y | `p|q` |\n", "x");
    me.deleteColumn();
    assert(me.buf_.text() == "> | B |\n> |---|\n> | `p|q` |\n");
    set("a | b\n--|--\n1 | 2\n", "b");
    me.deleteColumn();
    assert(me.buf_.text() == "|a |\n|--|\n|1 |\n");

    // Outside a table, nothing.
    set(table, "Mor");
    assert(!me.inTable());
    me.insertRowBelow();
    assert(me.buf_.text() == table);
}

unittest
{
    // A link made on the page: the cursor stays in its text.
    FlGroup.current(null);
    auto me = new MarkdownEditor(0, 0, 800, 300);
    scope (exit) FlGroup.current(null);
    me.value("Go to here\n");
    me.lastPane_ = me.page_;
    me.page_.insertPlace(6);            // after "Go to "
    me.addLink();
    assert(me.buf_.text() == "Go to []()here\n", me.buf_.text());
    me.page_.typeText("a");
    me.page_.typeText("bc");
    assert(me.buf_.text() == "Go to [abc]()here\n", me.buf_.text());
    // Pressed again, the link key puts the cursor after the link.
    me.addLink();
    me.page_.typeText(" x");
    assert(me.buf_.text() == "Go to [abc]() xhere\n", me.buf_.text());
    // In the text pane too, from the address.
    me.lastPane_ = me.text_;
    me.buf_.unselect();
    me.text_.insertPosition(12);        // in "()"
    me.addLink();
    assert(me.text_.insertPosition() == 13 && me.buf_.text() == "Go to [abc]() xhere\n");
    // In the middle of a word on the page: the word.
    me.value("Go to here\n");
    me.lastPane_ = me.page_;
    me.page_.insertPlace(8);            // "he|re"
    me.addLink();
    assert(me.buf_.text() == "Go to [here]()\n" && me.text_.insertPosition() == 13, me.buf_.text());

    // Typing the text on the page, Tab into the address, Tab back.
    me.value("A b\n");
    me.lastPane_ = me.page_;
    me.page_.insertPlace(2);
    me.addLink();
    me.page_.typeText("link");
    me.switchPane(me.page_);
    assert(me.text_.insertPosition() == 9);
    me.buf_.insert(9, "x.org");
    me.text_.insertPosition(14);
    me.switchPane(me.text_);
    me.page_.typeText("!");
    assert(me.buf_.text() == "A [link](x.org)!b\n", me.buf_.text());
    // Only the address counts, not the link's text; and only its own
    // link's "](", not one before it on the line.
    assert(me.linkAddressEnd(4) == -1 && me.linkAddressEnd(10) == 15);
    me.value("[a](x) and [bc](y)\n");
    assert(me.linkAddressEnd(13) == -1 && me.linkAddressEnd(16) == 18);

    // The selection becomes the text, and typing goes on in the link.
    me.value("Go to here\n");
    me.lastPane_ = me.page_;
    me.page_.selectPlaces(6, 10);       // "here"
    me.addLink();
    assert(me.buf_.text() == "Go to [here]()\n", me.buf_.text());
    // ... and the text pane's cursor goes into the address.
    assert(me.text_.insertPosition() == 13);
    // Tab from the address: the page's cursor after the link.
    me.switchPane(me.text_);
    me.page_.typeText(" on");
    assert(me.buf_.text() == "Go to [here]() on\n", me.buf_.text());

    // At a line's start, in a paragraph of its own.
    me.value("One\n\n\n\nTwo\n");
    me.lastPane_ = me.page_;
    me.page_.insertPlace(5);
    me.addLink();
    assert(me.buf_.text() == "One\n\n[]()\n\nTwo\n", me.buf_.text());
    me.page_.typeText("L");
    assert(me.buf_.text() == "One\n\n[L]()\n\nTwo\n", me.buf_.text());
}
