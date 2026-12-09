/*
 * MarkdownView: a widget that shows a Markdown document, formatted.
 *
 * The text is parsed once into a document tree (`fl.markdown`), which
 * is laid out for the widget's width into positioned pieces: text runs
 * in their font and colour, filled rectangles (code backgrounds, table
 * cells, rules, the bar of a quote), and images. `draw()` paints the
 * pieces in view; the layout is redone when the width or the text size
 * changes.
 *
 * What it shows: headings (an anchor for each, see
 * `fl.markdown.headingSlug()`), paragraphs with bold, italic,
 * strikethrough and code (dark blue on a light grey), code blocks (not wrapped, scrolled
 * sideways; a block marked as D, ```` ```D ````, coloured as in Fluid's
 * code editors, see `fl.d_syntax`), block quotes, bullet and numbered lists, tables with
 * column alignment and wrapped cells, rules, links and images.
 *
 * Links: a click on a link to `#anchor` scrolls to that heading; a
 * link to another `.md` file loads it (with its `#anchor`, if any); a
 * link with a scheme (`https:`, `mailto:`, ...) or to another kind of
 * file goes to `fl.filename.openUri()`, which hands it to the program
 * the system uses for it. `link()` sets a function that sees each link
 * first. Hovering over a link shows its address in a tooltip.
 *
 * Images are read from files, relative to the document's folder.
 * MarkdownView does not download: for an image given by URL it looks
 * for the same file under the document's folder (the URL's path, or
 * its tail end, such as `docs/button.png` for
 * `https://host/user/project/branch/docs/button.png`), and shows the
 * image's description when there is none. An image wider than the
 * view is scaled down to fit. A PNG, JPEG, GIF or BMP image is read
 * from its file the first time it shows: laying the page out needs
 * only its size, from the start of the file, so a long page with many
 * pictures opens at once.
 *
 * Text can be selected with the mouse (a double click selects a word)
 * and copied with Ctrl+C or the right-click menu; `find()` searches it.
 * The keyboard scrolls with the arrow keys, Page Up/Down, Home and End.
 *
 * Callbacks: like `fl.html_view.HtmlView`, the widget calls its
 * callback (`CallbackReason.dragged`) whenever its scroll position is
 * set, with `changed()` true when a new document was loaded, so a
 * dialog can keep a history (`fl.markdown_dialog.MarkdownDialog`).
 * `headings()` lists the document's headings with their places, for a
 * table of contents that follows the scroll position.
 */
module fl.markdown_view;

import fl.group : FlGroup;
import fl.widget : Widget;
import fl.scrollbar : Scrollbar;
import fl.slider : horSlider;
static import fl.enumerations;
import fl.enumerations : Color, Font, Fontsize, Event, CallbackReason, Boxtype, Cursor,
    foregroundColor, background2Color, selectionColor, normalSize,
    helvetica, courier, courierBold, rightMouse, stateMeta, stateAlt, stateShift, stateCtrl,
    stateCommand;
import fl.draw;
import fl.core;
import fl.image : Image;
import fl.shared_image : SharedImage;
import fl.filename : openUri;
import fl.menu_item : MenuItem;
import fl.menu_popup;
import fl.markdown;
import fl.d_syntax : styleParse, styleTable, stylePlain;
import fl.text_display : StyleTableEntry;
import fl.text_buffer : TextBuffer;

/// A function that sees every link the user clicks in a `MarkdownView`
/// before the view follows it. Returns true when it handled the link
/// itself, false to let the view follow it.
alias MarkdownLinkFunc = bool delegate(MarkdownView view, string url);

/// A heading of the document, as `MarkdownView.headings()` lists it.
struct MarkdownHeading
{
    int level;       /// 1 for `#`, up to 6
    string text;     /// its text, without the Markdown
    string anchor;   /// what `MarkdownView.topline(string)` scrolls to
    int y;           /// the scroll position (`topline()`) that shows it at the top
}

class MarkdownView : FlGroup
{
    /// No widgets: the parts a MarkdownView is made of
    /// (its scrollbars) are not listed (see `FlGroup.widgets`).
    override Widget[] widgets() { return null; }

    // FlGroup.find(Widget) is hidden by find(string, int) below.
    alias find = FlGroup.find;

    /// The text of the right-click menu's one entry.
    static string copyMenuText = "Copy";

    private
    {
        // A piece of text on one line, in one font and colour. `pos` is
        // where its text starts in `plain_`.
        struct Run
        {
            int x, y;          // y is the baseline
            int w, asc, desc;
            Font font;
            Fontsize size;
            Color color;
            string text;
            size_t pos;
            int link = -1;
            bool strike;
            int place = -1;    // an empty code line's or table cell's: the cursor can be there
        }

        struct Fill
        {
            int x, y, w, h;
            Color color;
            bool frame;        // an outline instead of a filled rectangle
        }

        struct Pic
        {
            int x, y, w, h;    // w and h: the size it is shown at
            DocImage img;
            int link = -1;
            string text;       // its description
        }

        // An image of the document: its size, and the image itself, read
        // the first time it is drawn when its file says its size.
        static final class DocImage
        {
            string path;
            int w, h;
            SharedImage img;   // null until read
            bool failed;       // the file couldn't be read as an image
        }

        // A word, a space, a line break or an image, waiting to be put
        // on a line by layoutLines().
        struct Piece
        {
            enum Kind { word, space, lineBreak, image }
            Kind kind;
            string text;
            int[] at;          // the source place of each byte of `text`; one for a space or a break
            Style st;
            DocImage img;
            int w, h;
            double fw;         // the exact width of a word or space (`w` rounded up)
        }

        struct Style
        {
            bool bold, italic, code, strike;
            int link = -1;
            Fontsize size;
            Color color;
        }

        string value_;
        MdBlock doc_;
        string filename_, directory_, title_;

        Fontsize textsize_;            // normalSize, set by the constructor
        Font textfont_ = helvetica;
        Color textcolor_ = foregroundColor;
        Color linkcolor_ = 0;          // 0 until first used: see linkcolor()
        Color codecolor_ = 0;          // set by layout(): see codecolor()

        Scrollbar scrollbar_, hscrollbar_;
        int scrollbarSize_;
        int topline_, leftline_;
        int size_, hsize_;             // the laid-out document's height and width
        int layoutWidth_ = -1;

        Run[] runs_;
        Fill[] fills_;
        Pic[] pics_;
        string[] linkUrls_;
        int[string] anchors_;
        LineMark[] lineMarks_;         // where blocks start and end, by source line
        TableCell[] tableCells_;       // every table cell on the page (see tableCellAt())
        char[] plain_;                 // the document's text, as copy() gives it
        int[] plainAt_;                // the source place of each byte of `plain_`, -1 for none

        size_t selFirst_, selLast_, selAnchor_;
        bool selecting_;
        bool editable_;
        bool overwrite_;   // typing replaces the character after the cursor
        TextBuffer buffer_;            // the Markdown text, when editable (see buffer())
        bool replacing_;               // setDocument() is putting new text into buffer_
        int editPlace_ = -1;           // where an edit from the page puts the cursor
        bool undoing_;                 // the page is undoing or redoing a change
        size_t cursor_;                // the cursor, a position in `plain_`
        // The cursor's place in the Markdown text when the page doesn't
        // show it (spaces typed at a line's end, an empty paragraph or
        // list item); -1 when the cursor is at `cursor_`. `cursor_` is then
        // after the last character before it.
        int hiddenPlace_ = -1;
        static struct EmptyItem { int place, x, top, bottom; }
        EmptyItem[] emptyItems_;       // where an empty list item's text would go
        const(int)[][] codeAt_;        // the places of each code block's text (MdBlock.textAt)
        int goalX_ = -1;               // the column Up and Down keep, -1 for the cursor's own
        int pressLink_ = -1;
        MarkdownLinkFunc linkFunc_;

        DocImage[string] images_;      // by path, for the document's lifetime
        bool imageSizeChanged_;        // an image read showed another size than its file said
        // Scaled copies of the images, for the width of the page laid out
        // now and the width before it, so that going back to that width
        // (the contents bar opened and closed again) finds them ready.
        Image[string] scaled_, scaledBefore_;
        int scaledWidth_ = -1, scaledBeforeWidth_ = -1;

        // Text measurements, kept for the document's lifetime: a layout at
        // another width (opening the contents bar, resizing the window)
        // measures again only what it hasn't seen.
        double[MeasureKey] widths_;
        Metrics[MeasureKey] metrics_;
        float measureScale_ = 0;       // the drawing scale they were measured at

        // The top-level blocks as last laid out, and what they were laid
        // out with: after an edit, layout() lays out only the blocks whose
        // text changed and moves the others (see layoutTop()).
        Chunk[] chunks_;
        ChunkKey chunkKey_;
        bool reuseLayout_;             // set by bufferModified() for its layout
        int[] headingYs_;              // each heading's anchor place, in document order
        LineMark[] laidMarks_;         // lineMarks_ in the order they were laid out
        version (unittest) size_t copied_; // blocks copied, not laid out again

        // Layout state.
        Color curColor_;
        int availRight_;
        ptrdiff_t markerRun_ = -1;     // a list marker waiting for its item's first baseline
    }

    // One top-level block of the page as laid out: the block and its
    // source text then, and the stretch of each layout array it filled.
    private static struct Chunk
    {
        MdBlock block;
        string src;                // its source lines
        int start;                 // where they started in the source
        bool first;                // the page's first block
        int top, bottom;
        int right;                 // the widest it reached (int.min: nothing)
        size_t plain0, plain1, runs0, runs1, fills0, fills1, pics0, pics1;
        size_t links0, links1, marks0, marks1, cells0, cells1, empty0, empty1;
        size_t heads0, heads1;
    }

    // What the chunks were laid out with: when any of it changes, every
    // block is laid out again.
    private static struct ChunkKey
    {
        int width;
        Fontsize size;
        Font font;
        Color text, background;
        float scale;
        string directory;
        bool editable;
    }

    private static struct MeasureKey
    {
        Font font;
        Fontsize size;
        string text;
    }

    private static struct Metrics
    {
        int asc, desc;
    }

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        textsize_ = normalSize;
        box(Boxtype.downBox);
        color(background2Color, selectionColor);

        auto ss = fl.core.scrollbarSize();
        scrollbar_ = new Scrollbar(x + w - ss, y, ss, h - ss);
        scrollbar_.value(0, h, 0, 1);
        scrollbar_.step(8.0);
        scrollbar_.callback((wd) { topline(cast(int) scrollbar_.value()); });

        hscrollbar_ = new Scrollbar(x, y + h - ss, w - ss, ss);
        hscrollbar_.type(horSlider);
        hscrollbar_.value(0, w, 0, 1);
        hscrollbar_.step(8.0);
        hscrollbar_.callback((wd) { leftline(cast(int) hscrollbar_.value()); });

        end();
        resize(x, y, w, h);
    }

    /// The vertical and horizontal scrollbars.
    Scrollbar scrollbar() => scrollbar_;
    Scrollbar hscrollbar() => hscrollbar_; /// ditto

    // ---- The document ----

    /**
     * Shows the Markdown text `md`. Relative links and images are found
     * from the folder `directory`, or from the current directory when it
     * is null: an editor showing the text it edits passes the file's
     * folder. `load()` finds them from the file's own folder. `null`
     * clears the view.
     */
    void value(string md, string directory = null)
    {
        import std.path : absolutePath, buildNormalizedPath;
        filename_ = null;
        directory_ = directory.length ? buildNormalizedPath(absolutePath(directory)) : null;
        setDocument(md);
        topline(0);
    }

    /// The Markdown text on show.
    string value() const => value_;

    /**
     * Loads and shows the Markdown file `f`, scrolled to the heading
     * `#anchor` at the end of `f` if there is one (`README.md#status`).
     * A `file:` prefix is allowed. Returns 0, or -1 if the file can't
     * be read, in which case the view shows why.
     */
    int load(string f)
    {
        import std.file : readText;
        import std.path : absolutePath, buildNormalizedPath, dirName;
        import std.string : indexOf, startsWith;

        string name = f, anchor;
        auto hash = name.indexOf('#');
        if (hash >= 0)
        {
            anchor = name[hash + 1 .. $];
            name = name[0 .. hash];
        }
        if (name.startsWith("file://")) name = name[7 .. $];
        else if (name.startsWith("file:")) name = name[5 .. $];

        int ret = 0;
        string text;
        if (name.length)
        {
            name = buildNormalizedPath(absolutePath(name));
            try text = readText(name);
            catch (Exception e)
            {
                text = "# Can't show this page\n\n`" ~ name ~ "`: " ~ e.msg ~ "\n";
                ret = -1;
            }
            filename_ = name;
            directory_ = dirName(name);
            setDocument(text);
        }
        if (anchor.length) topline(anchor);
        else topline(0);
        return ret;
    }

    /// The file on show, as an absolute path, or null.
    string filename() const => filename_;

    /// The folder relative links and images are found from, or null for
    /// the current directory.
    string directory() const => directory_;

    /// The document's title: the text of its first heading, or else its
    /// file name.
    string title() const => title_;

    /**
     * The document's headings, in order, with where each one is on the
     * page as laid out now. The places change when the text is laid out
     * again (a new text size or width), as the callback reports.
     */
    MarkdownHeading[] headings()
    {
        MarkdownHeading[] r;
        void walk(MdBlock[] blocks)
        {
            foreach (b; blocks)
            {
                if (b.kind == MdBlockKind.heading && b.id.length)
                    if (auto y = b.id in anchors_)
                        r ~= MarkdownHeading(b.level, plainText(b.inlines), b.id, *y);
                walk(b.children);
            }
        }
        if (doc_ !is null) walk(doc_.children);
        return r;
    }

    /// Sets a function that sees each link the user clicks first (see
    /// `MarkdownLinkFunc`).
    void link(MarkdownLinkFunc fn) { linkFunc_ = fn; }

    // ---- Text attributes ----

    /// The size of body text; headings and code are sized from it.
    Fontsize textsize() const => textsize_;

    /// ditto
    void textsize(Fontsize s)
    {
        if (s < 4) s = 4;
        if (s == textsize_) return;
        textsize_ = s;
        relayout(true);
    }

    /// The font of body text, with its bold and italic forms used for
    /// emphasis. Code is shown in `courier`.
    Font textfont() const => textfont_;

    /// ditto
    void textfont(Font f)
    {
        textfont_ = f;
        relayout(true);
    }

    /// The colour of body text.
    Color textcolor() const => textcolor_;

    /// ditto
    void textcolor(Color c)
    {
        textcolor_ = c;
        relayout(true);
    }

    /// The scrollbars' width, or 0 for `fl.core.scrollbarSize()`.
    int scrollbarSize() const => scrollbarSize_;

    /// ditto
    void scrollbarSize(int s)
    {
        scrollbarSize_ = s;
        resize(x(), y(), w(), h());
    }

    // ---- Scrolling ----

    /// Scrolls to the heading whose anchor is `anchor` (`fl.markdown.
    /// headingSlug()`), or to the top if there is none.
    void topline(string anchor)
    {
        import std.uni : toLower;
        auto y = toLower(anchor) in anchors_;
        topline(y !is null ? *y : 0);
    }

    /**
     * Scrolls so that what source line `line` of the Markdown text (counting
     * from 0) shows is at the top of the view. An editor showing the text
     * it edits uses it to keep the page at the line at its own top. Within
     * a block that takes several lines (a paragraph, a table), the line's
     * place is estimated from its share of the block's lines.
     */
    void scrollToSourceLine(int line)
    {
        topline(sourceLineY(line));
    }

    /**
     * The source line of the Markdown text (counting from 0) whose part of
     * the page is at the top of the view: the other way round from
     * `scrollToSourceLine()`, for an editor that follows the page.
     */
    int topSourceLine()
    {
        // The last mark at or above the view's top (the later line when
        // two are at the same row) and the first one below it.
        auto lo = LineMark(0, 0, false);
        auto hi = LineMark(doc_ !is null ? doc_.lineCount : 0, size_, false);
        foreach (m; lineMarks_)
        {
            if (m.y <= topline_)
            {
                if (m.y > lo.y || (m.y == lo.y && m.line > lo.line)) lo = m;
            }
            else if (m.y < hi.y || (m.y == hi.y && m.line < hi.line))
                hi = m;
        }
        if (lo.y == topline_ || hi.y <= lo.y || hi.line <= lo.line) return lo.line;
        return lo.line + cast(int)(cast(long)(hi.line - lo.line) * (topline_ - lo.y) / (hi.y - lo.y));
    }

    /// The pixel row of the page where source line `line` shows; see
    /// `scrollToSourceLine()`.
    private int sourceLineY(int line)
    {
        // The last mark at or before the line (a block starting on it wins
        // over one ending there) and the first one after it.
        auto lo = LineMark(0, 0, false);
        auto hi = LineMark(doc_ !is null ? doc_.lineCount : 0, size_, false);
        foreach (m; lineMarks_)
        {
            if (m.line <= line)
            {
                if (m.line > lo.line || (m.line == lo.line && m.start && !lo.start)) lo = m;
            }
            else if (m.line < hi.line)
                hi = m;
        }
        if (lo.line == line || hi.line <= lo.line) return lo.y;
        return lo.y + cast(int)(cast(long)(hi.y - lo.y) * (line - lo.line) / (hi.line - lo.line));
    }

    /// Scrolls so that `top`, in pixels from the start of the document,
    /// is at the top of the view.
    void topline(int top)
    {
        int maxTop = size_ - innerH();
        if (top > maxTop) top = maxTop;
        if (top < 0) top = 0;
        topline_ = top;
        scrollbar_.value(topline_, innerH(), 0, size_);
        doCallback(CallbackReason.dragged);
        redraw();
    }

    /**
     * The table cell at point `x`, `y` of the window (such as the mouse's
     * place, `fl.core.eventX()` and `eventY()`): the source line of its
     * row in the Markdown text and its column, both counting from 0.
     * False when the point isn't in a table cell.
     */
    bool tableCellAt(int x, int y, out int line, out int column)
    {
        Boxtype b = box() ? box() : Boxtype.downBox;
        if (x < this.x() + boxDx(b) || y < this.y() + boxDy(b)
            || x >= this.x() + boxDx(b) + innerW() || y >= this.y() + boxDy(b) + innerH())
            return false;
        int dx = x - this.x() - boxDx(b) + leftline_;
        int dy = y - this.y() - boxDy(b) + topline_;
        foreach (ref c; tableCells_)
            if (dx >= c.x && dx < c.x + c.w && dy >= c.y && dy < c.y + c.h)
            {
                line = c.line;
                column = c.column;
                return true;
            }
        return false;
    }

    /// The scroll position: the document's pixel row at the top of the view.
    int topline() const => topline_;

    /// Scrolls sideways so that column `left` is at the left of the view.
    void leftline(int left)
    {
        int maxLeft = hsize_ - innerW();
        if (left > maxLeft) left = maxLeft;
        if (left < 0) left = 0;
        leftline_ = left;
        hscrollbar_.value(leftline_, innerW(), 0, hsize_);
        redraw();
    }

    /// The sideways scroll position.
    int leftline() const => leftline_;

    /// The laid-out document's height in pixels.
    int size() const => size_;

    // ---- Selection and search ----

    /// Whether text is selected.
    bool textSelected() const => selLast_ > selFirst_;

    /// Unselects the text.
    void clearSelection()
    {
        selFirst_ = selLast_ = 0;
        redraw();
    }

    /// Selects all text.
    void selectAll()
    {
        selFirst_ = 0;
        selLast_ = plain_.length;
        redraw();
    }

    /// The selected text, as `copy()` gives it.
    string selection() const => plain_[selFirst_ .. selLast_].idup;

    /**
     * The place in the Markdown text (a byte offset into `value()`) of
     * position `pos` of the page's text, the text `selection()` and
     * `find()` count in: where the character shown there was written.
     * -1 where the page shows text of its own: a list marker, a code
     * block, a table's cell separators, the line breaks between blocks.
     * A space where a line wraps has the place of the space it stands
     * for.
     */
    int sourcePlace(int pos) const
    {
        return pos >= 0 && pos < cast(int) plainAt_.length ? plainAt_[pos] : -1;
    }

    /**
     * The position in the page's text that shows the character written
     * at place `place` of the Markdown text: the other way round from
     * `sourcePlace()`. -1 when the page doesn't show it (markup, a link's
     * address).
     */
    int pagePosition(int place) const
    {
        if (place < 0) return -1;
        foreach (k, a; plainAt_)
            if (a == place) return cast(int) k;
        return -1;
    }

    /**
     * Whether the page can be edited, as in a word processor: typing
     * changes the Markdown text (`buffer()`) and the page follows. A
     * click places the cursor (Ctrl+click follows a link), and the arrow
     * keys, Home, End, Page Up and Page Down move it (Ctrl+Home and
     * Ctrl+End to the start and end of the document, Ctrl+Left and
     * Ctrl+Right by word), with Shift selecting. The cursor goes only
     * where the page shows text of the Markdown text: not into list
     * markers; into every table cell, empty ones too, except those a
     * row leaves out (fewer cells than the header).
     *
     * Typed text takes on the style of the character before the cursor
     * (after a bold word it is bold, at the end of a code span it goes
     * on in the code), except at the end of a link, where it goes after
     * it (but text typed at the end of a link's text, once in it, goes on
     * in the link); characters that would be
     * Markdown (`*`, `_`, a `#` at a line's start...) are written
     * escaped, so the page shows them as typed. Backspace and Delete
     * remove the character (Ctrl+Backspace to the word's start,
     * Ctrl+Delete to the next word's start), and markup that is left
     * empty; at the start
     * or end of a block they join it to the block before or after, which
     * takes off a heading's `#` or a list item's marker, but not across a
     * code block or an image, and never between the cells or rows of a
     * table (a deleted selection over cells takes only their text; a
     * `|` typed in a cell is written `\|`). Enter starts a new paragraph (in a quote, a
     * new paragraph of the quote), or a new list item in a list, closing
     * the bold or link around the cursor and opening it again after the
     * break; on an empty list item or quote line it ends the list or the
     * quote. Shift+Enter breaks the line within the paragraph. Neither
     * works in a table or a code span. Ctrl+Enter starts an empty paragraph
     * after the outermost block the cursor is in, the way out of a code
     * block, table, list or quote. In a code block, text is written
     * as typed, Enter starts a new line of code (after the same quote or
     * list markers), and Backspace at a line's start or Delete at its end
     * joins two lines of the block. Where the page shows nothing
     * (spaces typed at a line's end, an empty paragraph or list item) the
     * cursor is drawn where the next character will show.
     * Ctrl+Z and Ctrl+Shift+Z (or Ctrl+Y) undo
     * and redo, Ctrl+X cuts. Insert switches between inserting and
     * overwriting (`insertMode()`). Each edit is one step to undo. The
     * cursor blinks (`fl.core.cursorBlink()`). Off by default.
     */
    void editable(bool e)
    {
        if (editable_ == e) return;
        editable_ = e;
        relayout(true); // the room under the page's end comes or goes
        redraw();
    }

    /// ditto
    bool editable() const => editable_;

    /**
     * True (the default) inserts typed text; false overwrites: a typed
     * character replaces the one after the cursor, within its paragraph,
     * and the cursor is a box around that character. Insert switches it.
     */
    void insertMode(bool b)
    {
        overwrite_ = !b;
        redraw();
    }

    /// ditto
    bool insertMode() const => !overwrite_;

    /**
     * The text buffer that holds the Markdown text: a `TextEditor` on the
     * same buffer shows the text the page shows, and edits in either show
     * in both, with one undo. Setting it shows the buffer's text; the
     * view follows every change of it. `value()` and `load()` put their
     * text into it. An editable view without one makes its own at the
     * first edit. Null by default.
     */
    void buffer(TextBuffer b)
    {
        if (buffer_ is b) return;
        if (buffer_ !is null) buffer_.removeModifyCallback(&bufferModified);
        buffer_ = b;
        if (b is null) return;
        b.addModifyCallback(&bufferModified);
        string t = b.text();
        if (t != value_)
        {
            setDocument(t);
            topline(0);
        }
    }

    /// ditto
    TextBuffer buffer() => buffer_;

    /// The cursor's position in the page's text (see `sourcePlace()`).
    int insertPosition() const => cast(int) cursor_;

    /**
     * The cursor's place in the Markdown text: where text typed now
     * goes (see `editable()`). With a `TextEditor` on the same buffer,
     * `editor.insertPosition(view.insertPlace())` puts the editor's cursor
     * at the text the view's cursor is at.
     */
    int insertPlace() const => cursorPlace();

    /**
     * Puts the cursor where the page shows place `place` of the Markdown
     * text, and clears the selection: the other way round from
     * `insertPlace()`. A place the page doesn't show (markup, a link's
     * address) puts it after the last character shown before it.
     */
    void insertPlace(int place)
    {
        bool exact;
        size_t p = caretFor(place, exact);
        moveCursor(p, false);
        // Next to markup (after a bold word's closing **, at the end of a
        // link's text): typing goes exactly there, so it doesn't take on
        // the bold, or it goes on in the link. On an empty line between
        // blocks: there, a new paragraph. In a link of no text: there.
        bool emptyLine = place <= value_.length && lineStartAt(place) == place
            && (place == value_.length || value_[place] == '\n' || value_[place] == '\r');
        if (!exact && ((emptyLine && !inCodeBlock(place)) || inEmptyLink(place)))
        {
            hiddenPlace_ = place;
            redraw();
        }
        else if (caretPlace(p) != place && onlyMarks(place, caretPlace(p)))
        {
            hiddenPlace_ = place;
            redraw();
        }
    }

    /// Whether the Markdown text between places `a` and `b` (either way
    /// round) holds only markup: the marks of emphasis, strikethrough and
    /// code, a link's `[`, and a link's end with its address, `](url)`.
    private bool onlyMarks(int a, int b) const
    {
        if (a > b) { int t = a; a = b; b = t; }
        if (a < 0 || b > value_.length) return false;
        auto s = value_[a .. b];
        for (size_t k = 0; k < s.length; )
        {
            char c = s[k];
            if (c == '*' || c == '_' || c == '~' || c == '`' || c == '[')
            {
                k++;
                continue;
            }
            if (c != ']' || k + 1 >= s.length || s[k + 1] != '(') return false;
            size_t e = k + 2;
            int depth = 1;
            for (; e < s.length && depth > 0; e++)
            {
                if (s[e] == '\n' || s[e] == '\r') return false;
                if (s[e] == '(') depth++;
                else if (s[e] == ')') depth--;
            }
            if (depth != 0) return false;
            k = e;
        }
        return true;
    }

    /// Whether place `place` is between the brackets of a link with no
    /// text: `[](url)`.
    private bool inEmptyLink(int place) const
    {
        return place > 0 && place + 1 < value_.length && value_[place - 1] == '['
            && value_[place] == ']' && value_[place + 1] == '(';
    }

    /**
     * The part of the Markdown text the selection shows: from the start
     * of the first selected character's text to the end of the last's,
     * so that markup around it is outside. False when nothing (or only
     * text of the page's own, such as a list marker) is selected.
     */
    bool selectionPlaces(out int start, out int end) const
    {
        import std.utf : stride;
        bool found;
        for (size_t k = selFirst_; k < selLast_ && k < plainAt_.length; )
        {
            size_t n = k + stride(plain_, k);
            if (n > selLast_) n = selLast_;
            if (plainAt_[k] >= 0 && isTextByte(k))
            {
                auto cr = charRange(k, n);
                if (!found) start = cr[0];
                end = cr[1];
                found = true;
            }
            k = n;
        }
        return found;
    }

    /**
     * Selects what the page shows of `start` to `end` of the Markdown
     * text, with the cursor at its end: the other way round from
     * `selectionPlaces()`. When the page shows none of it (a link's
     * address), the cursor goes to `start` as `insertPlace()` puts it, and
     * the result is false.
     */
    bool selectPlaces(int start, int end)
    {
        import std.utf : stride;
        size_t f = size_t.max, e;
        for (size_t k = 0; k < plainAt_.length; )
        {
            size_t n = k + stride(plain_, k);
            if (n > plainAt_.length) n = plainAt_.length;
            if (plainAt_[k] >= 0 && isTextByte(k))
            {
                auto cr = charRange(k, n);
                if (cr[0] >= start && cr[1] <= end)
                {
                    if (f == size_t.max) f = k;
                    e = n;
                }
            }
            k = n;
        }
        if (f == size_t.max)
        {
            insertPlace(start);
            return false;
        }
        hiddenPlace_ = -1;
        selAnchor_ = selFirst_ = f;
        selLast_ = e;
        cursor_ = e;
        goalX_ = -1;
        showCursor();
        redraw();
        return true;
    }

    /// Puts the cursor at position `pos` of the page's text, or at the
    /// nearest place after it where it can go, and clears the selection.
    void insertPosition(int pos)
    {
        size_t p = pos < 0 ? 0 : pos;
        if (!isStop(p)) p = stepFrom(p, true, true);
        moveCursor(p, false);
    }

    /**
     * Puts the selected text on the clipboard (`clipboard` 1) or the
     * selection buffer (0). Returns 1, or 0 if nothing is selected.
     */
    int copy(int clipboard = 1)
    {
        if (!textSelected()) return 0;
        fl.core.copy(selection(), clipboard);
        return 1;
    }

    /**
     * Finds `s` in the document's text, ignoring the case of ASCII
     * letters, starting at text position `p`. Selects the match, scrolls
     * it into view and returns its position, or -1.
     */
    int find(string s, int p = 0)
    {
        if (s.length == 0 || plain_.length == 0) return -1;
        if (p < 0 || p >= cast(int) plain_.length) p = 0;
        foreach (i; cast(size_t) p .. plain_.length)
        {
            if (i + s.length > plain_.length) break;
            bool match = true;
            foreach (k, c; s)
                if (asciiLower(plain_[i + k]) != asciiLower(c)) { match = false; break; }
            if (!match) continue;
            selFirst_ = i;
            selLast_ = i + s.length;
            foreach (ref r; runs_)
                if (r.pos + r.text.length > i)
                {
                    int top = r.y - r.asc;
                    if (top < topline_ || r.y + r.desc > topline_ + innerH())
                        topline(top - innerH() / 3);
                    if (r.x < leftline_ || r.x > leftline_ + innerW())
                        leftline(r.x - textsize_);
                    break;
                }
            redraw();
            return cast(int) i;
        }
        return -1;
    }

    // ---- Widget ----

    override void resize(int x, int y, int w, int h)
    {
        super.resize(x, y, w, h);
        relayout(false);
    }

    override void draw()
    {
        // Drawn at another scale than the text was measured at (the
        // window moved to another screen, or its scale changed without
        // a resize reaching the view): measured again first.
        if (measureScale_ != 0 && fl.core.currentScale() != measureScale_) relayout(false);
        Boxtype b = box() ? box() : Boxtype.downBox;
        drawBox(b, x(), y(), w(), h(), color());

        int ss = sbSize();
        if (scrollbar_.visible()) drawChild(scrollbar_);
        if (hscrollbar_.visible()) drawChild(hscrollbar_);
        if (scrollbar_.visible() && hscrollbar_.visible())
            fl_rectf(scrollbar_.x(), hscrollbar_.y(), ss, ss, fl.enumerations.backgroundColor);

        int ix = x() + boxDx(b), iy = y() + boxDy(b);
        int iw = innerW(), ih = innerH();
        pushClip(ix, iy, iw, ih);
        scope (exit) popClip();

        int ox = ix - leftline_, oy = iy - topline_;
        bool visible(int fy, int fh) { return fy + fh >= topline_ && fy <= topline_ + ih; }

        foreach (ref f; fills_)
            if (!f.frame && visible(f.y, f.h))
                fl_rectf(ox + f.x, oy + f.y, f.w, f.h, f.color);
        foreach (ref f; fills_)
            if (f.frame && visible(f.y, f.h))
            {
                fl_color(f.color);
                fl_rect(ox + f.x, oy + f.y, f.w, f.h);
            }
        foreach (ref p; pics_)
            if (visible(p.y, p.h))
            {
                if (auto img = picImage(p))
                    img.draw(ox + p.x, oy + p.y);
                else
                {
                    // Not an image after all: a frame with the description.
                    fl_color(mix(textcolor_, 0.4f));
                    fl_rect(ox + p.x, oy + p.y, p.w, p.h);
                    fl_font(textfont_ + fl.enumerations.italic, textsize_);
                    fl_draw("[" ~ (p.text.length ? p.text : "image") ~ "]", ox + p.x + 4, oy + p.y + 2,
                        p.w - 8, p.h - 4, cast(fl.enumerations.Align)(fl.enumerations.alignTopLeft
                        | fl.enumerations.alignWrap | fl.enumerations.alignClip), null, 0, false);
                }
            }

        Color selBg = fl.core.focus() is this ? selectionColor() : colorAverage(selectionColor(), color(), 0.5f);
        Color selFg = contrast(textcolor_, selBg);
        foreach (ref r; runs_)
        {
            if (!visible(r.y - r.asc, r.asc + r.desc)) continue;
            fl_font(r.font, r.size);
            int rx = ox + r.x, ry = oy + r.y;
            fl_color(r.color);
            fl_draw(r.text, rx, ry);
            if (r.strike)
                fl_xyline(rx, ry - r.asc / 3, rx + r.w);

            // The selected part, drawn again over a selection background.
            size_t a = selFirst_ > r.pos ? selFirst_ - r.pos : 0;
            size_t e = selLast_ > r.pos ? selLast_ - r.pos : 0;
            if (e > r.text.length) e = r.text.length;
            if (a < e)
            {
                int sx = rx + cast(int) width(r.text[0 .. a]);
                int sw = cast(int) width(r.text[a .. e]);
                fl_rectf(sx, ry - r.asc, sw, r.asc + r.desc, selBg);
                pushClip(sx, ry - r.asc, sw, r.asc + r.desc);
                fl_color(selFg);
                fl_draw(r.text, rx, ry);
                popClip();
            }
        }

        // The cursor, while the view has the focus.
        if (editable_ && fl.core.focus() is this && active() && fl.core.cursorShown(this, &redrawCursor))
        {
            int cx, ctop, cbottom;
            if (caretAt(cursor_, cx, ctop, cbottom))
            {
                fl_color(textcolor_);
                int cw = overwrite_ ? overwrittenWidth() : 0;
                if (cw > 0)
                    fl_rect(ox + cx, oy + ctop, cw, cbottom - ctop);
                else
                {
                    fl_yxline(ox + cx, oy + ctop, oy + cbottom - 1);
                    fl_yxline(ox + cx + 1, oy + ctop, oy + cbottom - 1);
                }
            }
        }

        // An image read just now has another size than its file said:
        // the page is laid out again with the real one.
        if (imageSizeChanged_)
        {
            imageSizeChanged_ = false;
            relayout(true);
            redraw();
        }
    }

    override int handle(Event event)
    {
        import fl.enumerations : kHome = home, kEnd = end, kUp = up, kDown = down,
            kLeft = left, kRight = right, kPageUp = pageUp, kPageDown = pageDown;

        Boxtype b = box() ? box() : Boxtype.downBox;
        int dx = fl.core.eventX() - x() - boxDx(b) + leftline_;
        int dy = fl.core.eventY() - y() - boxDy(b) + topline_;
        bool inText = fl.core.eventX() < x() + boxDx(b) + innerW()
            && fl.core.eventY() < y() + boxDy(b) + innerH();

        switch (event)
        {
        case Event.focus, Event.unfocus:
            if (textSelected() || editable_) redraw();
            return 1;
        case Event.paste:
            if (!editable_) break;
            pasteText(fl.core.eventText());
            return 1;
        case Event.enter:
            super.handle(event);
            return 1;
        case Event.leave:
            if (window() !is null) window().cursor(Cursor.default_);
            break;
        case Event.move:
        {
            int l = inText ? linkAt(dx, dy) : -1;
            bool follows = l >= 0 && (!editable_ || (fl.core.eventState() & stateCtrl));
            if (window() !is null)
                window().cursor(follows ? Cursor.hand : inText && editable_ ? Cursor.insert : Cursor.default_);
            linkTip(l >= 0 ? linkUrls_[l] : null);
            return 1;
        }
        case Event.mouseWheel:
            if (fl.core.eventDy()) topline(topline_ + fl.core.eventDy() * 3 * lineStep());
            if (fl.core.eventDx()) leftline(leftline_ + fl.core.eventDx() * 3 * lineStep());
            return 1;
        case Event.push:
            if (!inText) break;
            takeFocus();
            if (fl.core.eventButton() == rightMouse)
            {
                MenuItem[2] items;
                items[0] = MenuItem(copyMenuText);
                if (!textSelected()) items[0].deactivate();
                int sx, sy;
                fl.core.getMouse(sx, sy);
                if (fl.menu_popup.popup(&items[0], sx, sy) !is null) copy();
                return 1;
            }
            pressLink_ = editable_ && !(fl.core.eventState() & stateCtrl) ? -1 : linkAt(dx, dy);
            if (pressLink_ >= 0) return 1;
            size_t p = posAt(dx, dy, editable_);
            if (fl.core.eventClicks() > 0)
            {
                selectWordAt(p);
                selecting_ = false;
                if (editable_) cursor_ = selLast_;
            }
            else if (editable_ && (fl.core.eventState() & stateShift))
            {
                moveCursor(p, true);
                selecting_ = true;
            }
            else
            {
                selAnchor_ = selFirst_ = selLast_ = p;
                cursor_ = p;
                hiddenPlace_ = -1;
                goalX_ = -1;
                selecting_ = true;
                if (window() !is null) window().cursor(Cursor.insert);
            }
            redraw();
            return 1;
        case Event.drag:
            if (pressLink_ >= 0)
            {
                if (fl.core.eventIsClick()) return 1;
                // Dragging off a link starts a selection.
                selAnchor_ = posAt(dx, dy, editable_);
                pressLink_ = -1;
                selecting_ = true;
            }
            if (selecting_)
            {
                // Scroll when dragging past the top or bottom.
                if (fl.core.eventY() < y()) topline(topline_ - lineStep());
                else if (fl.core.eventY() > y() + h()) topline(topline_ + lineStep());
                size_t p = posAt(dx, dy, editable_);
                selFirst_ = p < selAnchor_ ? p : selAnchor_;
                selLast_ = p < selAnchor_ ? selAnchor_ : p;
                cursor_ = p;
                hiddenPlace_ = -1;
                goalX_ = -1;
                redraw();
            }
            return 1;
        case Event.release:
            if (pressLink_ >= 0)
            {
                int l = pressLink_;
                pressLink_ = -1;
                if (fl.core.eventIsClick() && linkAt(dx, dy) == l)
                    followLink(linkUrls_[l]);
                return 1;
            }
            if (selecting_)
            {
                selecting_ = false;
                if (window() !is null) window().cursor(Cursor.default_);
                if (textSelected()) copy(0);
                return 1;
            }
            break;
        case Event.keyDown:
            // With Alt or Meta held, the arrow keys are left to shortcuts
            // (a browser's Alt+Left and Alt+Right for back and forward).
            if (fl.core.eventState() & (stateAlt | stateMeta))
                goto case Event.shortcut;
            if (editable_ && cursorKey(fl.core.eventKey())) return 1;
            if (editable_ && editKey()) return 1;
            switch (fl.core.eventKey())
            {
            case kUp: topline(topline_ - lineStep()); return 1;
            case kDown: topline(topline_ + lineStep()); return 1;
            case kLeft: leftline(leftline_ - lineStep()); return 1;
            case kRight: leftline(leftline_ + lineStep()); return 1;
            case kPageUp: topline(topline_ - innerH() + lineStep()); return 1;
            case kPageDown: topline(topline_ + innerH() - lineStep()); return 1;
            case kHome: topline(0); return 1;
            case kEnd: topline(size_); return 1;
            default: break;
            }
            goto case Event.shortcut;
        case Event.shortcut:
        {
            auto mods = fl.core.eventState() & (stateMeta | stateAlt | stateShift | stateCtrl);
            if (mods == stateCommand)
            {
                switch (fl.core.eventKey())
                {
                case 'a':
                    selectAll();
                    return 1;
                case 'c':
                    copy(1);
                    return 1;
                default:
                    break;
                }
            }
            break;
        }
        default:
            break;
        }
        return super.handle(event);
    }

    // ---- Following links ----

    private void followLink(string url)
    {
        import std.path : buildNormalizedPath, absolutePath, extension;
        import std.string : indexOf, startsWith, toLower;
        import std.uri : decodeComponent;

        if (linkFunc_ !is null && linkFunc_(this, url)) return;

        if (url.startsWith("#"))
        {
            topline(url[1 .. $]);
            return;
        }

        if (hasScheme(url) && !url.startsWith("file:"))
        {
            string msg;
            openUri(url, msg);
            return;
        }

        string path = url, anchor;
        auto hash = path.indexOf('#');
        if (hash >= 0)
        {
            anchor = path[hash + 1 .. $];
            path = path[0 .. hash];
        }
        if (path.startsWith("file://")) path = path[7 .. $];
        else if (path.startsWith("file:")) path = path[5 .. $];
        try path = decodeComponent(path);
        catch (Exception) {}
        path = resolve(path);

        auto ext = extension(path).toLower();
        if (ext == ".md" || ext == ".markdown")
        {
            clearSelection();
            setChanged();
            load(anchor.length ? path ~ "#" ~ anchor : path);
        }
        else
        {
            string msg;
            openUri("file://" ~ path, msg);
        }
    }

    // ---- Layout ----

    private int sbSize() const => scrollbarSize_ ? scrollbarSize_ : fl.core.scrollbarSize();

    private int innerW()
    {
        Boxtype b = box() ? box() : Boxtype.downBox;
        return w() - boxDw(b) - (scrollbar_ !is null && scrollbar_.visible() ? sbSize() : 0);
    }

    private int innerH()
    {
        Boxtype b = box() ? box() : Boxtype.downBox;
        return h() - boxDh(b) - (hscrollbar_ !is null && hscrollbar_.visible() ? sbSize() : 0);
    }

    private int lineStep() const => textsize_ + textsize_ / 2;

    // A block's first source line (`start`) or the line after its last,
    // and its pixel row on the page: the top or the bottom of the block.
    // A table cell's box on the page, and its row's source line and its
    // column.
    private struct TableCell
    {
        int x, y, w, h, line, column;
    }

    private struct LineMark
    {
        int line, y;
        bool start;
    }

    /// Whether a code block's info string (```` ```D ````) says it holds D:
    /// its first word is `d` or `dlang`, in any case.
    private static bool isDCode(string info)
    {
        import std.string : indexOf, strip, toLower;
        string lang = info.strip();
        auto sp = lang.indexOf(' ');
        if (sp >= 0) lang = lang[0 .. sp];
        lang = lang.toLower();
        return lang == "d" || lang == "dlang";
    }

    private void setDocument(string md)
    {
        freeImages();
        widths_ = null;
        metrics_ = null;
        if (buffer_ !is null && buffer_.text() != md)
        {
            replacing_ = true;
            scope (exit) replacing_ = false;
            buffer_.text(md);
        }
        value_ = md;
        doc_ = md is null ? null : parseMarkdown(md);
        findTitle();
        selFirst_ = selLast_ = 0;
        relayout(true);
        cursor_ = firstStop();
        goalX_ = -1;
        leftline(0);
    }

    /// The title: the first heading's text, or else the file's name.
    private void findTitle()
    {
        title_ = null;
        if (doc_ !is null)
            foreach (b; doc_.children)
                if (b.kind == MdBlockKind.heading)
                {
                    title_ = plainText(b.inlines);
                    break;
                }
        if (title_ is null && filename_.length)
        {
            import std.path : baseName;
            title_ = baseName(filename_);
        }
    }

    private void freeImages()
    {
        freeScaled();
        foreach (d; images_)
            if (d.img !is null) d.img.release();
        images_ = null;
    }

    // The scaled copies are shared images too, each holding on to its
    // original in the pool: released here, so that an image file changed
    // on disk is read again the next time the document is loaded.
    private void freeScaled()
    {
        foreach (img; scaled_) img.release();
        foreach (img; scaledBefore_) img.release();
        scaled_ = null;
        scaledBefore_ = null;
        scaledWidth_ = scaledBeforeWidth_ = -1;
    }

    /// Lays the document out again if the width or the drawing scale
    /// changed (or `force`), and sets up the scrollbars. The text is
    /// measured at the scale it is drawn at: fonts don't grow exactly in
    /// step with the scale, so widths measured at another scale put the
    /// pieces of a line (a code span and the text beside it) out of
    /// place.
    private void relayout(bool force)
    {
        if (scrollbar_ is null) return; // during construction
        Boxtype b = box() ? box() : Boxtype.downBox;
        int ss = sbSize();
        // The width is that of the view without the vertical scrollbar,
        // whether it shows or not, so showing it doesn't reflow the text.
        int width_ = w() - boxDw(b) - ss;
        if (force || width_ != layoutWidth_ || fl.core.currentScale() != measureScale_)
        {
            layoutWidth_ = width_;
            layout(width_);
        }

        // Scrollbars.
        int fullW = w() - boxDw(b), fullH = h() - boxDh(b);
        bool needV = size_ > fullH;
        bool needH = hsize_ > fullW - (needV ? ss : 0);
        if (needH && !needV) needV = size_ > fullH - ss;
        int vx = x() + w() - boxDw(b) + boxDx(b) - ss;
        int hy = y() + h() - boxDh(b) + boxDy(b) - ss;
        if (needV)
        {
            scrollbar_.resize(vx, y() + boxDy(b), ss, fullH - (needH ? ss : 0));
            scrollbar_.show();
        }
        else
            scrollbar_.hide();
        if (needH)
        {
            hscrollbar_.resize(x() + boxDx(b), hy, fullW - (needV ? ss : 0), ss);
            hscrollbar_.show();
        }
        else
            hscrollbar_.hide();
        initSizes();

        topline(topline_);
        leftline(leftline_);
    }

    private Color linkcolor()
    {
        // GitHub's link blue, or a lighter blue on a dark background.
        ubyte r, g, bl;
        fl.core.getColor(color(), r, g, bl);
        bool dark = r * 3 + g * 6 + bl < 128 * 10;
        return dark ? rgbColor(0x58, 0xa6, 0xff) : rgbColor(0x09, 0x69, 0xda);
    }

    private Color codecolor()
    {
        // Inline code in dark blue (light blue on a dark background), so
        // it shows on a table's shaded rows too.
        ubyte r, g, bl;
        fl.core.getColor(color(), r, g, bl);
        bool dark = r * 3 + g * 6 + bl < 128 * 10;
        return dark ? rgbColor(0xb4, 0xc8, 0xff) : rgbColor(0x1c, 0x3d, 0x7a);
    }

    private Color mix(Color fg, float weight) { return colorAverage(fg, color(), weight); }

    private void layout(int width)
    {
        import std.algorithm.mutation : swap;
        // The arrays laid out before, which an edit's layout takes the
        // unchanged blocks from.
        Laid old = Laid(runs_, fills_, pics_, linkUrls_, laidMarks_, tableCells_, plain_, plainAt_,
            emptyItems_, headingYs_);
        runs_ = null;
        fills_ = null;
        pics_ = null;
        linkUrls_ = null;
        anchors_ = null;
        lineMarks_ = null;
        tableCells_ = null;
        plain_ = null;
        plainAt_ = null;
        emptyItems_ = null;
        codeAt_ = null;
        headingYs_ = null;
        if (fl.core.currentScale() != measureScale_)
        {
            widths_ = null;
            metrics_ = null;
            measureScale_ = fl.core.currentScale();
        }
        if (width == scaledBeforeWidth_)
        {
            swap(scaled_, scaledBefore_);
            swap(scaledWidth_, scaledBeforeWidth_);
        }
        else if (width != scaledWidth_)
        {
            foreach (img; scaledBefore_) img.release();
            scaledBefore_ = scaled_;
            scaledBeforeWidth_ = scaledWidth_;
            scaled_ = null;
            scaledWidth_ = width;
        }
        linkcolor_ = linkcolor();
        codecolor_ = codecolor();
        curColor_ = textcolor_;

        int margin = textsize_;
        hsize_ = width;
        int bottom = margin;
        auto key = ChunkKey(width, textsize_, textfont_, textcolor_, color(), measureScale_,
            directory_, editable_);
        bool reuse = reuseLayout_ && key == chunkKey_;
        chunkKey_ = key;
        if (doc_ !is null)
        {
            availRight_ = width - margin;
            bottom = layoutTop(doc_.children, margin, width - margin, margin, reuse ? old : Laid.init,
                reuse);
        }
        else
            chunks_ = null;
        size_ = bottom + margin;
        findAnchors();
        // An editable page has room for a line under its end, so that the
        // cursor of a new paragraph there (see hiddenCaret()) can be
        // scrolled into view before anything is typed on it.
        if (editable_)
        {
            auto m = metricsOf(textfont_, textsize_);
            size_ += m.asc + m.desc + textsize_;
        }
        import std.algorithm : sort;
        laidMarks_ = lineMarks_;
        lineMarks_ = lineMarks_.dup;
        lineMarks_.sort!((a, b) => a.line != b.line ? a.line < b.line : a.y < b.y);
    }

    // The layout arrays of one layout.
    private static struct Laid
    {
        Run[] runs;
        Fill[] fills;
        Pic[] pics;
        string[] links;
        LineMark[] marks;
        TableCell[] cells;
        char[] plain;
        int[] plainAt;
        EmptyItem[] empty;
        int[] heads;
    }

    /// Lays out the top-level `blocks` as layoutBlocks() does, noting each
    /// one's part of the layout in `chunks_`. With `reuse`, a block whose
    /// source text, place on the page (first or not) and links are those
    /// of a block laid out before is not laid out again: its part of
    /// `old` is copied, moved to its new place. Typing changes one block,
    /// so the others are copied. Returns the bottom.
    private int layoutTop(MdBlock[] blocks, int x0, int x1, int y, Laid old, bool reuse)
    {
        // Where each source line starts, for the blocks' source text.
        int[] lineStart = [0];
        foreach (i, c; value_)
            if (c == '\n') lineStart ~= cast(int) i + 1;
        string srcOf(MdBlock b, out int start)
        {
            if (b.line < 0 || b.line >= lineStart.length) return null;
            start = lineStart[b.line];
            int e = b.line + b.lineCount < lineStart.length
                ? lineStart[b.line + b.lineCount] : cast(int) value_.length;
            return value_[start .. e];
        }

        // The blocks before (and after) the changed ones are those whose
        // text is the same as before, from the start (and from the end).
        Chunk[] before = reuse ? chunks_ : null;
        size_t n = blocks.length, m = before.length;
        bool same(ref const Chunk c, MdBlock b, bool first)
        {
            int start;
            return c.first == first && c.block.kind == b.kind && b.line >= 0
                && c.src == srcOf(b, start) && sameLinks(c.block, b);
        }
        size_t pre, post;
        while (pre < n && pre < m && same(before[pre], blocks[pre], pre == 0)) pre++;
        while (post < n - pre && post < m - pre
                && same(before[m - 1 - post], blocks[n - 1 - post], n - 1 - post == 0))
            post++;

        Chunk[] made;
        made.reserve(n);
        plain_.reserve(old.plain.length + 64);
        plainAt_.reserve(old.plainAt.length + 64);
        runs_.reserve(old.runs.length + 16);
        int prevGap = -1;
        foreach (i, b; blocks)
        {
            int above = y; // the bottom of the block before
            if (prevGap >= 0)
            {
                int g = gapBefore(b, false);
                y += g > prevGap ? g : prevGap;
                if (plain_.length) newline(2);
            }
            int room = y - above < textsize_ / 2 ? y - above : textsize_ / 2;
            if (b.line >= 0) lineMarks_ ~= LineMark(b.line, y - room, true);

            Chunk c;
            c.block = b;
            c.src = srcOf(b, c.start);
            c.first = i == 0;
            c.top = y;
            c.plain0 = plain_.length;
            c.runs0 = runs_.length;
            c.fills0 = fills_.length;
            c.pics0 = pics_.length;
            c.links0 = linkUrls_.length;
            c.marks0 = lineMarks_.length;
            c.cells0 = tableCells_.length;
            c.empty0 = emptyItems_.length;
            c.heads0 = headingYs_.length;
            if (i < pre || i >= n - post)
                y = copyChunk(before[i < pre ? i : m - (n - i)], c, old);
            else
            {
                int widest = hsize_;
                hsize_ = int.min;
                y = layoutBlock(b, x0, x1, y, false, 0);
                c.right = hsize_;
                hsize_ = widest > hsize_ ? widest : hsize_;
            }
            c.bottom = y;
            c.plain1 = plain_.length;
            c.runs1 = runs_.length;
            c.fills1 = fills_.length;
            c.pics1 = pics_.length;
            c.links1 = linkUrls_.length;
            c.marks1 = lineMarks_.length;
            c.cells1 = tableCells_.length;
            c.empty1 = emptyItems_.length;
            c.heads1 = headingYs_.length;
            made ~= c;

            if (b.line >= 0) lineMarks_ ~= LineMark(b.line + b.lineCount, y, false);
            prevGap = gapAfter(b, false);
        }
        chunks_ = made;
        return y;
    }

    /// Puts the layout of the block laid out before as `was`, from `old`,
    /// on the page as the block `c` starting at `c.top`. Returns its bottom.
    private int copyChunk(ref const Chunk was, ref Chunk c, ref Laid old)
    {
        immutable int dy = c.top - was.top;
        immutable int dplace = c.start - was.start;
        immutable int dline = c.block.line - was.block.line;
        immutable int dlink = cast(int)(linkUrls_.length - was.links0);
        immutable size_t plainAt0 = plain_.length;
        immutable ptrdiff_t dpos = cast(ptrdiff_t) plainAt0 - cast(ptrdiff_t) was.plain0;

        plain_ ~= old.plain[was.plain0 .. was.plain1];
        plainAt_ ~= old.plainAt[was.plain0 .. was.plain1];
        if (dplace)
            foreach (ref p; plainAt_[plainAt0 .. $])
                if (p >= 0) p += dplace;
        immutable size_t runs0 = runs_.length;
        runs_ ~= old.runs[was.runs0 .. was.runs1];
        foreach (ref r; runs_[runs0 .. $])
        {
            r.y += dy;
            r.pos = cast(size_t)(cast(ptrdiff_t) r.pos + dpos);
            if (r.link >= 0) r.link += dlink;
            if (r.place >= 0) r.place += dplace;
        }
        foreach (f; old.fills[was.fills0 .. was.fills1])
        {
            f.y += dy;
            fills_ ~= f;
        }
        foreach (p; old.pics[was.pics0 .. was.pics1])
        {
            p.y += dy;
            if (p.link >= 0) p.link += dlink;
            pics_ ~= p;
        }
        linkUrls_ ~= old.links[was.links0 .. was.links1];
        foreach (mk; old.marks[was.marks0 .. was.marks1])
            lineMarks_ ~= LineMark(mk.line + dline, mk.y + dy, mk.start);
        foreach (tc; old.cells[was.cells0 .. was.cells1])
        {
            tc.y += dy;
            tc.line += dline;
            tableCells_ ~= tc;
        }
        foreach (e; old.empty[was.empty0 .. was.empty1])
            emptyItems_ ~= EmptyItem(e.place + dplace, e.x, e.top + dy, e.bottom + dy);
        foreach (h; old.heads[was.heads0 .. was.heads1])
            headingYs_ ~= h + dy;
        c.right = was.right;
        if (was.right > hsize_) hsize_ = was.right;
        version (unittest) copied_++;
        return was.bottom + dy;
    }

    // Whether the links and images of two blocks go to the same places
    // (a link reference defined elsewhere may have changed).
    private static bool sameLinks(const MdBlock a, const MdBlock b)
    {
        string[] urls(const MdBlock blk)
        {
            string[] r;
            void walkInlines(const(MdInline)[] list)
            {
                foreach (ref i; list)
                {
                    if (i.kind == MdInlineKind.link || i.kind == MdInlineKind.image)
                        r ~= (i.kind == MdInlineKind.image ? "!" : "") ~ i.url;
                    walkInlines(i.children);
                }
            }
            void walk(const MdBlock x)
            {
                walkInlines(x.inlines);
                foreach (row; x.rows)
                    foreach (cell; row) walkInlines(cell);
                foreach (ch; x.children) walk(ch);
            }
            walk(blk);
            return r;
        }
        return urls(a) == urls(b);
    }

    /// Fills `anchors_` with each heading's anchor, from `headingYs_`
    /// (the first of two headings with one anchor has it), and `codeAt_`
    /// with the places of each code block's text.
    private void findAnchors()
    {
        size_t k;
        void walk(MdBlock[] blocks)
        {
            foreach (b; blocks)
            {
                if (b.kind == MdBlockKind.heading)
                {
                    if (k < headingYs_.length && b.id.length && b.id !in anchors_)
                        anchors_[b.id] = headingYs_[k];
                    k++;
                }
                if (b.kind == MdBlockKind.codeBlock && b.textAt.length
                        && b.textAt.length == b.text.length)
                    codeAt_ ~= b.textAt;
                walk(b.children);
            }
        }
        if (doc_ !is null) walk(doc_.children);
    }

    private int gapBefore(MdBlock b, bool tight)
    {
        final switch (b.kind)
        {
        case MdBlockKind.heading:
            return b.level <= 2 ? textsize_ * 3 / 2 : textsize_;
        case MdBlockKind.paragraph:
            return tight ? textsize_ / 4 : textsize_ * 3 / 4;
        case MdBlockKind.list:
            return tight ? textsize_ / 4 : textsize_ * 3 / 4;
        case MdBlockKind.codeBlock, MdBlockKind.quote, MdBlockKind.table, MdBlockKind.listItem:
            return textsize_ * 3 / 4;
        case MdBlockKind.rule:
            return textsize_;
        case MdBlockKind.document:
            return 0;
        }
    }

    private int gapAfter(MdBlock b, bool tight)
    {
        if (b.kind == MdBlockKind.heading) return textsize_ / 2;
        return gapBefore(b, tight);
    }

    /// Lays out `blocks` one under the other, from `y`, between `x0` and
    /// `x1`. Returns the bottom.
    private int layoutBlocks(MdBlock[] blocks, int x0, int x1, int y, bool tight, int listDepth)
    {
        int prevGap = -1;
        foreach (b; blocks)
        {
            int above = y; // the bottom of the block before
            if (prevGap >= 0)
            {
                int g = gapBefore(b, tight);
                y += g > prevGap ? g : prevGap;
                if (plain_.length && !tight) newline(2);
            }
            // A block's top, with some of the space above it, as a
            // heading's anchor has: scrolled there, it isn't flush with
            // the view's edge.
            int room = y - above < textsize_ / 2 ? y - above : textsize_ / 2;
            if (b.line >= 0) lineMarks_ ~= LineMark(b.line, y - room, true);
            y = layoutBlock(b, x0, x1, y, tight, listDepth);
            if (b.line >= 0) lineMarks_ ~= LineMark(b.line + b.lineCount, y, false);
            prevGap = gapAfter(b, tight);
        }
        return y;
    }

    /// Ends the copied text's line: makes sure it ends in `n` newlines.
    private void newline(int n)
    {
        int have;
        while (have < plain_.length && plain_[$ - 1 - have] == '\n') have++;
        foreach (i; have .. n) addPlain("\n");
    }

    /// Adds `text` to the copied text, written at the source places `at`
    /// (one for each byte), or at none.
    private void addPlain(const(char)[] text, const(int)[] at = null)
    {
        assert(at is null || at.length == text.length);
        plain_ ~= text;
        if (at is null)
        {
            immutable size_t n = plainAt_.length;
            plainAt_.length = n + text.length;
            plainAt_[n .. $] = -1;
        }
        else plainAt_ ~= at;
    }

    /// Takes the last byte off the copied text. Nothing else holds a
    /// slice of the two arrays while the page is laid out, so the next
    /// byte added may go where this one was: without that, D copies both
    /// whole arrays on the next append after shortening them, once a line.
    private void dropPlain()
    {
        plain_.length--;
        plain_.assumeSafeAppend();
        plainAt_.length--;
        plainAt_.assumeSafeAppend();
    }

    private int layoutBlock(MdBlock b, int x0, int x1, int y, bool tight, int listDepth)
    {
        import std.conv : to;

        Style st;
        st.size = textsize_;
        st.color = curColor_;

        final switch (b.kind)
        {
        case MdBlockKind.document:
            return layoutBlocks(b.children, x0, x1, y, false, listDepth);

        case MdBlockKind.paragraph:
            Piece[] pieces;
            flatten(b.inlines, st, pieces, x1 - x0);
            y = layoutLines(pieces, x0, x1, y, MdAlign.none);
            newline(1);
            return y;

        case MdBlockKind.heading:
            static immutable float[6] scale = [2.0f, 1.5f, 1.25f, 1.0f, 0.875f, 0.85f];
            st.size = cast(Fontsize)(textsize_ * scale[b.level - 1] + 0.5f);
            st.bold = true;
            if (b.level == 6) st.color = mix(curColor_, 0.65f);
            headingYs_ ~= y - textsize_ / 2; // its anchor's place (see findAnchors())
            Piece[] pieces;
            flatten(b.inlines, st, pieces, x1 - x0);
            y = layoutLines(pieces, x0, x1, y, MdAlign.none);
            newline(1);
            if (b.level <= 2)
            {
                y += textsize_ / 4;
                fills_ ~= Fill(x0, y, x1 - x0, 1, mix(curColor_, 0.2f));
                y += 1;
            }
            return y;

        case MdBlockKind.codeBlock:
            int pad = textsize_ * 2 / 3;
            Font f = courier;
            Fontsize fs = cast(Fontsize)(textsize_ * 0.9f + 0.5f);
            auto cm = metricsOf(f, fs);
            int lh = cm.asc + cm.desc, d = cm.desc;

            // D code is coloured as in Fluid's code editors (fl.d_syntax):
            // each line becomes one run per stretch of one style.
            string text = b.text.length && b.text[$ - 1] == '\n' ? b.text[0 .. $ - 1] : b.text;
            // The places of the text (none for a code block made without
            // them): its line breaks join lines when deleted.
            const(int)[] at = b.textAt.length == b.text.length ? b.textAt : null;
            char[] style;
            StyleTableEntry[] styles;
            if (isDCode(b.info))
            {
                style = new char[text.length];
                styleParse(text, style);
                styles = styleTable(fs);
            }

            int widest;
            int top = y;
            int ly = y + pad;
            size_t ls = 0;
            while (true)
            {
                size_t le = ls;
                while (le < text.length && text[le] != '\n') le++;
                double lx = x0 + pad;
                size_t s = ls;
                while (s < le)
                {
                    // One stretch of text in one style (the whole line when
                    // it isn't D).
                    size_t e = style.length ? s + 1 : le;
                    while (e < le && style[e] == style[s]) e++;
                    Font rf = f;
                    Color rc = curColor_;
                    if (style.length && style[s] != stylePlain)
                    {
                        rf = styles[style[s] - 'A'].font;
                        rc = styles[style[s] - 'A'].color;
                    }
                    double rw = exactWidth(rf, fs, text[s .. e]);
                    runs_ ~= Run(roundUp(lx), ly + lh - d, roundUp(lx + rw) - roundUp(lx), lh - d, d, rf, fs, rc,
                        text[s .. e], plain_.length);
                    addPlain(text[s .. e], at.length ? at[s .. e] : null);
                    lx += rw;
                    s = e;
                }
                // An empty line: a run of no text, where the cursor can be.
                if (ls == le && at.length)
                {
                    Run r = Run(roundUp(lx), ly + lh - d, 0, lh - d, d, f, fs, curColor_, null, plain_.length);
                    r.place = at[le];
                    runs_ ~= r;
                }
                if (roundUp(lx) - (x0 + pad) > widest) widest = roundUp(lx) - (x0 + pad);
                // The break between two lines has its place; the last
                // line's is the block's end.
                addPlain("\n", at.length && le < text.length ? at[le .. le + 1] : null);
                ly += lh;
                if (le >= text.length) break;
                ls = le + 1;
            }
            int boxW = widest + 2 * pad;
            if (boxW < x1 - x0) boxW = x1 - x0;
            fills_ ~= Fill(x0, top, boxW, ly + pad - top, mix(curColor_, 0.06f));
            noteRight(x0 + boxW);
            return ly + pad;

        case MdBlockKind.quote:
            int bar = textsize_ / 4 > 3 ? textsize_ / 4 : 3;
            Color saved = curColor_;
            curColor_ = mix(curColor_, 0.65f);
            int top = y;
            y = layoutBlocks(b.children, x0 + bar + textsize_, x1, y, false, listDepth);
            curColor_ = saved;
            fills_ ~= Fill(x0, top, bar, y - top, mix(saved, 0.25f));
            return y;

        case MdBlockKind.list:
            int indent = textsize_ * 2;
            foreach (n, item; b.children)
            {
                if (n > 0)
                {
                    y += b.tight ? textsize_ / 4 : textsize_ * 3 / 4;
                    newline(b.tight ? 1 : 2);
                }
                // The marker, right-aligned in the indent, on the item's
                // first baseline.
                string marker;
                if (b.ordered) marker = to!string(b.start + n) ~ ".";
                else
                {
                    static immutable string[3] bullets = ["\u2022", "\u25E6", "\u25AA"];
                    marker = bullets[listDepth % 3];
                }
                Font mf = textfont_;
                auto mm = metricsOf(mf, textsize_);
                int mw = textWidth(mf, textsize_, marker);
                runs_ ~= Run(x0 + indent - textsize_ / 2 - mw, y + firstAscent(item), mw, mm.asc,
                    mm.desc, mf, textsize_, curColor_, marker, plain_.length);
                addPlain(marker ~ " ");
                // An item that starts with text: its first line may be
                // taller than the text (an image on it), so layoutLines()
                // moves the marker down to that line's baseline.
                if (item.children.length && (item.children[0].kind == MdBlockKind.paragraph
                        || item.children[0].kind == MdBlockKind.heading))
                    markerRun_ = cast(ptrdiff_t) runs_.length - 1;
                // An empty item: where its text would go, at the end of
                // its line, for the cursor.
                if (item.children.length == 0 && item.line >= 0)
                {
                    int top = y + firstAscent(item) - mm.asc;
                    emptyItems_ ~= EmptyItem(sourceLineEnd(item.line), x0 + indent, top,
                        top + mm.asc + mm.desc);
                }
                y = layoutBlocks(item.children, x0 + indent, x1, y, b.tight, listDepth + 1);
                markerRun_ = -1;
            }
            newline(1);
            return y;

        case MdBlockKind.listItem:
            return layoutBlocks(b.children, x0, x1, y, tight, listDepth);

        case MdBlockKind.table:
            return layoutTable(b, x0, x1, y);

        case MdBlockKind.rule:
            int t = textsize_ / 6 > 2 ? textsize_ / 6 : 2;
            fills_ ~= Fill(x0, y, x1 - x0, t, mix(curColor_, 0.2f));
            return y + t;
        }
    }

    /// The ascent of the first line of a list item, where its marker goes
    /// (layoutLines() corrects it when that line holds a taller image).
    private int firstAscent(MdBlock item)
    {
        int asc = metricsOf(textfont_, textsize_).asc;
        if (item.children.length && item.children[0].kind == MdBlockKind.heading)
        {
            static immutable float[6] scale = [2.0f, 1.5f, 1.25f, 1.0f, 0.875f, 0.85f];
            asc = metricsOf(textfont_ + fl.enumerations.bold,
                cast(Fontsize)(textsize_ * scale[item.children[0].level - 1] + 0.5f)).asc;
        }
        return asc;
    }

    /// The width of `text` in font `f` at size `s`, rounded up to whole
    /// units.
    private int textWidth(Font f, Fontsize s, string text)
    {
        return roundUp(exactWidth(f, s, text));
    }

    /// The width of `text` in font `f` at size `s`, measured once. Above
    /// 100% a width is seldom a whole number of units; pieces placed one
    /// after the other add up their exact widths, so the cut-off fractions
    /// don't pile up over a line and push a run of another style (a code
    /// span, bold text) into the text before it.
    private double exactWidth(Font f, Fontsize s, string text)
    {
        auto key = MeasureKey(f, s, text);
        if (auto w = key in widths_) return *w;
        fl_font(f, s);
        double w = width(text);
        widths_[key] = w;
        return w;
    }

    /// `v` rounded up to a whole unit, ignoring the tiny error a
    /// floating-point sum of widths can carry.
    private static int roundUp(double v)
    {
        import std.math : ceil;
        return cast(int) ceil(v - 1e-6);
    }

    /// The ascent and descent of font `f` at size `s`, measured once.
    private Metrics metricsOf(Font f, Fontsize s)
    {
        auto key = MeasureKey(f, s, null);
        if (auto m = key in metrics_) return *m;
        fl_font(f, s);
        auto m = Metrics(fl.draw.height() - fl.draw.descent(), fl.draw.descent());
        metrics_[key] = m;
        return m;
    }

    private void noteRight(int right)
    {
        int r = right + textsize_;
        if (r > hsize_) hsize_ = r;
    }

    private Font fontOf(ref const Style st)
    {
        if (st.code) return st.bold ? courierBold : courier;
        return textfont_ + (st.bold ? fl.enumerations.bold : 0) + (st.italic ? fl.enumerations.italic : 0);
    }

    private Fontsize sizeOf(ref const Style st)
    {
        return st.code ? cast(Fontsize)(st.size * 0.9f + 0.5f) : st.size;
    }

    /// Turns inlines into words, spaces, breaks and images.
    private void flatten(const(MdInline)[] inlines, Style st, ref Piece[] pieces, int avail)
    {
        foreach (ref i; inlines)
        {
            final switch (i.kind)
            {
            case MdInlineKind.text:
                addWords(i.text, i.at, st, pieces);
                break;
            case MdInlineKind.code:
                Style c = st;
                c.code = true;
                if (c.link < 0) c.color = codecolor_; // code in a link keeps the link's colour
                addWords(i.text, i.at, c, pieces);
                break;
            case MdInlineKind.emphasis:
                Style c = st;
                c.italic = true;
                flatten(i.children, c, pieces, avail);
                break;
            case MdInlineKind.strong:
                Style c = st;
                c.bold = true;
                flatten(i.children, c, pieces, avail);
                break;
            case MdInlineKind.strike:
                Style c = st;
                c.strike = true;
                flatten(i.children, c, pieces, avail);
                break;
            case MdInlineKind.link:
                Style c = st;
                c.link = cast(int) linkUrls_.length;
                c.color = linkcolor_;
                linkUrls_ ~= i.url;
                flatten(i.children, c, pieces, avail);
                break;
            case MdInlineKind.image:
                int iw, ih;
                DocImage img = imageFor(i.url, avail, iw, ih);
                if (img is null)
                {
                    // No image: its description, in brackets.
                    Style c = st;
                    c.italic = true;
                    c.color = st.link >= 0 ? st.color : mix(curColor_, 0.6f);
                    // The opening bracket (and "image" when there is
                    // no description) has the place of the image's `[`,
                    // so that typing after it goes into the description;
                    // the closing one, that of the image's end.
                    immutable br = i.start + 1;
                    int[] at = [br] ~ (i.text.length ? i.at.dup : [br, br, br, br, br])
                        ~ [i.end - 1];
                    addWords("[" ~ (i.text.length ? i.text : "image") ~ "]", at, c, pieces);
                }
                else
                {
                    Piece p;
                    p.kind = Piece.Kind.image;
                    p.img = img;
                    p.w = iw;
                    p.h = ih;
                    p.st = st;
                    p.text = i.text;
                    pieces ~= p;
                }
                break;
            case MdInlineKind.softBreak:
                Piece p;
                p.kind = Piece.Kind.space;
                p.st = st;
                p.at = [i.start];
                pieces ~= p;
                break;
            case MdInlineKind.hardBreak:
                Piece p;
                p.kind = Piece.Kind.lineBreak;
                p.st = st;
                p.at = [i.start];
                pieces ~= p;
                break;
            }
        }
    }

    private void addWords(string text, const(int)[] at, Style st, ref Piece[] pieces)
    {
        assert(at.length == text.length);
        size_t i;
        while (i < text.length)
        {
            if (text[i] == ' ' || text[i] == '\n')
            {
                Piece p;
                p.kind = Piece.Kind.space;
                p.st = st;
                p.at = [at[i]];
                pieces ~= p;
                while (i < text.length && (text[i] == ' ' || text[i] == '\n')) i++;
            }
            else
            {
                size_t s = i;
                while (i < text.length && text[i] != ' ' && text[i] != '\n') i++;
                Piece p;
                p.kind = Piece.Kind.word;
                p.text = text[s .. i];
                p.at = at[s .. i].dup;
                p.st = st;
                pieces ~= p;
            }
        }
    }

    /**
     * Puts `pieces` on lines from `y`, wrapping at `x1`. Each line is
     * aligned between `x0` and `x1` as `al` says. Adds the runs and
     * images, and the text to `plain_` (a space where a line wraps).
     * Returns the bottom of the last line.
     */
    private int layoutLines(Piece[] pieces, int x0, int x1, int y, MdAlign al)
    {
        immutable plainBefore = plain_.length;
        // Measure.
        foreach (ref p; pieces)
        {
            if (p.kind == Piece.Kind.word)
                p.fw = exactWidth(fontOf(p.st), sizeOf(p.st), p.text);
            else if (p.kind == Piece.Kind.space)
                p.fw = exactWidth(fontOf(p.st), sizeOf(p.st), " ");
            else
                p.fw = p.w;
            if (p.kind != Piece.Kind.image) p.w = roundUp(p.fw);
        }

        size_t[] line;         // indices of the pieces on the current line
        double lx = 0;         // width of the current line
        ptrdiff_t pendingSpace = -1;

        // `wrapped`: the line wraps at a space, at place `brk`; otherwise
        // it ends, at a line break at place `brk` (-1 for the end).
        void emit(bool wrapped, int brk)
        {
            // Drop trailing spaces.
            while (line.length && pieces[line[$ - 1]].kind == Piece.Kind.space) line = line[0 .. $ - 1];
            double lw = 0;
            auto bm = metricsOf(textfont_, textsize_);
            int asc = bm.asc, desc = bm.desc;
            foreach (k; line)
            {
                auto p = &pieces[k];
                lw += p.fw;
                if (p.kind == Piece.Kind.image)
                {
                    if (p.h > asc) asc = p.h;
                }
                else
                {
                    auto m = metricsOf(fontOf(p.st), sizeOf(p.st));
                    if (m.asc > asc) asc = m.asc;
                    if (m.desc > desc) desc = m.desc;
                }
            }
            int baseline = y + asc;
            if (markerRun_ >= 0)
            {
                runs_[markerRun_].y = baseline;
                markerRun_ = -1;
            }
            // The exact place along the line; each run starts at it,
            // rounded up, so it never overlaps the run before it.
            double fx = x0;
            if (al == MdAlign.right) fx = x1 - lw;
            else if (al == MdAlign.center) fx = x0 + cast(int)((x1 - x0 - lw) / 2);
            int px = roundUp(fx);

            size_t k = 0;
            while (k < line.length)
            {
                auto p = &pieces[line[k]];
                if (p.kind == Piece.Kind.image)
                {
                    pics_ ~= Pic(px, baseline - p.h, p.w, p.h, p.img, p.st.link, p.text);
                    fx += p.fw;
                    px = roundUp(fx);
                    k++;
                    continue;
                }
                // Join pieces of the same style into one run.
                size_t e = k;
                string text;
                int[] textAt;
                double frw = 0;
                while (e < line.length)
                {
                    auto q = &pieces[line[e]];
                    if (q.kind == Piece.Kind.image || !sameStyle(q.st, p.st)) break;
                    text ~= q.kind == Piece.Kind.space ? " " : q.text;
                    textAt ~= q.at;
                    frw += q.fw;
                    e++;
                }
                int rw = roundUp(fx + frw) - px;
                auto m = metricsOf(fontOf(p.st), sizeOf(p.st));
                int a = m.asc, d = m.desc;
                if (p.st.code)
                {
                    // A code span's background, around its text (not
                    // around a space next to it).
                    size_t cs = 0, ce = text.length;
                    double lead = 0, trail = 0;
                    double sw = exactWidth(fontOf(p.st), sizeOf(p.st), " ");
                    while (cs < ce && text[cs] == ' ') { cs++; lead += sw; }
                    while (ce > cs && text[ce - 1] == ' ') { ce--; trail += sw; }
                    if (ce > cs)
                    {
                        int cl = roundUp(fx + lead), cr = roundUp(fx + frw - trail);
                        fills_ ~= Fill(cl - 2, baseline - a, cr - cl + 4, a + d, mix(textcolor_, 0.08f));
                    }
                }
                runs_ ~= Run(px, baseline, rw, a, d, fontOf(p.st), sizeOf(p.st), p.st.color,
                    text, plain_.length, p.st.link, p.st.strike);
                addPlain(text, textAt);
                fx += frw;
                px = roundUp(fx);
                k = e;
            }
            noteRight(px);
            addPlain(wrapped ? " " : "\n", [brk]);
            y = baseline + desc;
            line = null;
            lx = 0;
            pendingSpace = -1;
        }

        foreach (i, ref p; pieces)
        {
            final switch (p.kind)
            {
            case Piece.Kind.lineBreak:
                emit(false, p.at[0]);
                break;
            case Piece.Kind.space:
                if (line.length && pendingSpace < 0) pendingSpace = i;
                break;
            case Piece.Kind.word, Piece.Kind.image:
                double sw = pendingSpace >= 0 ? pieces[pendingSpace].fw : 0;
                if (line.length && roundUp(lx + sw + p.fw) > x1 - x0)
                    emit(true, pendingSpace >= 0 ? pieces[pendingSpace].at[0] : -1);
                else if (pendingSpace >= 0)
                {
                    line ~= pendingSpace;
                    lx += sw;
                }
                pendingSpace = -1;
                line ~= i;
                lx += p.fw;
                break;
            }
        }
        if (line.length) emit(false, -1);
        // emit() ends the text with a newline; the caller decides what
        // separates this text from the next.
        if (plain_.length > plainBefore && plain_[$ - 1] == '\n') dropPlain();
        return y;
    }

    private static bool sameStyle(ref const Style a, ref const Style b)
    {
        return a.bold == b.bold && a.italic == b.italic && a.code == b.code && a.strike == b.strike
            && a.link == b.link && a.size == b.size && a.color == b.color;
    }

    private int layoutTable(MdBlock b, int x0, int x1, int y)
    {
        size_t cols = b.aligns.length;
        int pad = textsize_ / 2, vpad = textsize_ / 3;
        if (cols == 0) return y;

        // Each cell's pieces, and each column's narrowest and natural width.
        Piece[][][] cells;
        int[] minW = new int[cols], maxW = new int[cols];
        foreach (r, row; b.rows)
        {
            Piece[][] rc;
            foreach (c, cell; row)
            {
                Style st;
                st.size = textsize_;
                st.color = curColor_;
                st.bold = r == 0;
                Piece[] pieces;
                flatten(cell, st, pieces, x1 - x0);
                int lineW, widest;
                bool space;
                foreach (ref p; pieces)
                {
                    if (p.kind == Piece.Kind.word) p.w = textWidth(fontOf(p.st), sizeOf(p.st), p.text);
                    else if (p.kind == Piece.Kind.space) p.w = textWidth(fontOf(p.st), sizeOf(p.st), " ");
                    if (p.kind == Piece.Kind.lineBreak) { lineW = 0; continue; }
                    lineW += p.w;
                    if (p.w > widest && p.kind != Piece.Kind.space) widest = p.w;
                    if (lineW > maxW[c]) maxW[c] = lineW;
                }
                if (widest > minW[c]) minW[c] = widest;
                rc ~= pieces;
            }
            cells ~= rc;
        }

        int avail = x1 - x0;
        int[] colW = new int[cols];
        int sumMin, sumMax;
        foreach (c; 0 .. cols)
        {
            sumMin += minW[c] + 2 * pad;
            sumMax += maxW[c] + 2 * pad;
        }
        foreach (c; 0 .. cols)
        {
            if (sumMax <= avail) colW[c] = maxW[c] + 2 * pad;
            else if (sumMin >= avail) colW[c] = minW[c] + 2 * pad;
            else
            {
                int extra = avail - sumMin;
                int spread = sumMax - sumMin;
                colW[c] = minW[c] + 2 * pad + cast(int)(cast(long) extra * (maxW[c] - minW[c]) / spread);
            }
        }

        Color border = mix(curColor_, 0.25f);
        foreach (r, rc; cells)
        {
            int top = y, bottom = y;
            int cx = x0;
            size_t firstRun = runs_.length;
            // Each row is a source line of its own; the header's is followed
            // by the delimiter row (|---|).
            if (r > 0 && b.line >= 0) lineMarks_ ~= LineMark(b.line + cast(int) r + 1, top, true);
            foreach (c, pieces; rc)
            {
                if (c > 0) addPlain("\t");
                int cb = layoutLines(pieces, cx + pad, cx + colW[c] - pad, top + vpad, b.aligns[c]);
                if (cb > bottom) bottom = cb;
                // An empty cell: a run of no text, where the cursor can be.
                int typed = r < b.cellPlaces.length && c < b.cellPlaces[r].length ? b.cellPlaces[r][c] : -1;
                if (pieces.length == 0 && typed >= 0)
                {
                    Font f = textfont_ + (r == 0 ? fl.enumerations.bold : 0);
                    auto m = metricsOf(f, textsize_);
                    int ex = b.aligns[c] == MdAlign.center ? cx + colW[c] / 2
                        : b.aligns[c] == MdAlign.right ? cx + colW[c] - pad : cx + pad;
                    Run e = Run(ex, top + vpad + m.asc, 0, m.asc, m.desc, f, textsize_, curColor_, null,
                        plain_.length);
                    e.place = typed;
                    runs_ ~= e;
                    if (top + vpad + m.asc + m.desc > bottom) bottom = top + vpad + m.asc + m.desc;
                }
                cx += colW[c];
            }
            addPlain("\n");
            int rowH = bottom + vpad - top;
            if (rowH < textsize_ + 2 * vpad) rowH = textsize_ + 2 * vpad;
            cx = x0;
            if (r == 0) fills_ ~= Fill(x0, top, sumOf(colW), rowH, mix(curColor_, 0.06f));
            else if (r % 2 == 0) fills_ ~= Fill(x0, top, sumOf(colW), rowH, mix(curColor_, 0.03f));
            foreach (c; 0 .. cols)
            {
                fills_ ~= Fill(cx, top, colW[c] + 1, rowH + 1, border, true);
                if (b.line >= 0)
                    tableCells_ ~= TableCell(cx, top, colW[c], rowH,
                        b.line + (r == 0 ? 0 : cast(int) r + 1), cast(int) c);
                cx += colW[c];
            }
            y = top + rowH;
        }
        noteRight(x0 + sumOf(colW));
        newline(1);
        return y + 1;
    }

    private static int sumOf(int[] a)
    {
        int s;
        foreach (v; a) s += v;
        return s;
    }

    // ---- Images ----

    /**
     * The image at `url`, or null if there is no such file (see the
     * module comment), and the size it is shown at: its own, or scaled
     * down to `avail` pixels wide if wider. A file whose start says its
     * size (`imageFileSize()`) isn't read yet: `picImage()` reads it when
     * it is drawn.
     */
    private DocImage imageFor(string url, int avail, out int w, out int h)
    {
        string path = imagePath(url);
        if (path is null) return null;
        DocImage d;
        if (auto held = path in images_) d = *held;
        else
        {
            d = new DocImage;
            d.path = path;
            if (!imageFileSize(path, d.w, d.h))
            {
                // No size from the file's start: read the image now.
                auto img = SharedImage.get(path);
                if (img is null || img.w() <= 0 || img.h() <= 0)
                {
                    if (img !is null) img.release();
                    return null;
                }
                d.img = img;
                d.w = img.w();
                d.h = img.h();
            }
            images_[path] = d;
        }
        w = d.w;
        h = d.h;
        if (w > avail && avail > 0)
        {
            h = cast(int)(cast(long) h * avail / w);
            if (h < 1) h = 1;
            w = avail;
        }
        return d;
    }

    /**
     * The image picture `p` shows, at the size it is shown at: read from
     * its file the first time, scaled copies kept per layout width (see
     * `layout()`). Null if the file isn't an image after all.
     */
    private Image picImage(ref Pic p)
    {
        import std.conv : to;
        auto d = p.img;
        if (d.img is null && !d.failed)
        {
            d.img = SharedImage.get(d.path);
            if (d.img is null || d.img.w() <= 0 || d.img.h() <= 0)
            {
                if (d.img !is null) d.img.release();
                d.img = null;
                d.failed = true;
            }
            else if (d.img.w() != d.w || d.img.h() != d.h)
            {
                d.w = d.img.w();
                d.h = d.img.h();
                imageSizeChanged_ = true;
            }
        }
        if (d.img is null) return null;
        if (d.img.w() == p.w && d.img.h() == p.h) return d.img;
        string key = d.path ~ "@" ~ to!string(p.w) ~ "x" ~ to!string(p.h);
        if (auto s = key in scaled_) return *s;
        auto small = d.img.copy(p.w, p.h);
        scaled_[key] = small;
        return small;
    }

    private string imagePath(string url)
    {
        import std.file : exists, isFile;
        import std.string : indexOf, startsWith;
        import std.array : split, join;
        import std.uri : decodeComponent;

        if (url.length == 0) return null;
        try url = decodeComponent(url);
        catch (Exception) {}
        if (url.startsWith("file://")) url = url[7 .. $];
        else if (url.startsWith("file:")) url = url[5 .. $];

        bool isFileAt(string p)
        {
            try return exists(p) && isFile(p);
            catch (Exception) return false;
        }

        if (hasScheme(url))
        {
            // A local copy: the URL's path, or its tail end, under the
            // document's folder.
            auto rest = url[url.indexOf("://") >= 0 ? url.indexOf("://") + 3 : url.indexOf(':') + 1 .. $];
            auto q = rest.indexOf('?');
            if (q >= 0) rest = rest[0 .. q];
            auto parts = rest.split("/");
            if (parts.length < 2) return null;
            parts = parts[1 .. $]; // drop the host
            foreach (k; 0 .. parts.length)
            {
                auto p = resolve(parts[k .. $].join("/"));
                if (isFileAt(p)) return p;
            }
            return null;
        }
        auto p = resolve(url);
        return isFileAt(p) ? p : null;
    }

    /// `path` made absolute against the document's folder.
    private string resolve(string path)
    {
        import std.path : absolutePath, buildNormalizedPath, isAbsolute;
        if (isAbsolute(path)) return buildNormalizedPath(path);
        return buildNormalizedPath(directory_.length ? absolutePath(path, directory_) : absolutePath(path));
    }

    private static bool hasScheme(string url)
    {
        import std.ascii : isAlpha, isAlphaNum;
        size_t i;
        while (i < url.length && (isAlphaNum(url[i]) || url[i] == '+' || url[i] == '-' || url[i] == '.')) i++;
        // A single letter before ':' is a Windows drive, not a scheme.
        return i >= 2 && i < url.length && url[i] == ':' && isAlpha(url[0]);
    }

    // ---- Hit testing ----

    /// Shows the address of the link under the mouse in a tooltip; away
    /// from links, the widget's own tooltip, if it has one.
    private void linkTip(string url)
    {
        static import fl.tooltip;
        if (url.length)
            fl.tooltip.enterArea(this, 0, fl.core.eventY() - y() - lineStep() / 2, w(), lineStep(), url);
        else
            fl.tooltip.enterArea(this, 0, 0, w(), h(), tooltip());
    }

    /// The link at document position (dx, dy), or -1.
    private int linkAt(int dx, int dy)
    {
        foreach (ref r; runs_)
            if (r.link >= 0 && dx >= r.x && dx < r.x + r.w && dy >= r.y - r.asc && dy < r.y + r.desc)
                return r.link;
        foreach (ref p; pics_)
            if (p.link >= 0 && dx >= p.x && dx < p.x + p.w && dy >= p.y && dy < p.y + p.h)
                return p.link;
        return -1;
    }

    /// The text position nearest document position (dx, dy).
    // ---- Editing ----

    private TextBuffer ensureBuffer()
    {
        if (buffer_ is null)
        {
            auto b = new TextBuffer();
            b.text(value_);
            buffer(b);
        }
        return buffer_;
    }

    /// The buffer changed, by an edit in the page or elsewhere: the page
    /// is made again, scrolled as it was, with the cursor at the same
    /// place in the text.
    private void bufferModified(int pos, int nInserted, int nDeleted, int, const(char)[])
    {
        if (replacing_ || (nInserted == 0 && nDeleted == 0)) return;
        int place;
        if (editPlace_ >= 0)
        {
            place = editPlace_;
            editPlace_ = -1;
        }
        else if (undoing_)
            place = pos + nInserted;
        else
        {
            place = cursorPlace(); // in the text before the change
            if (place >= pos + nDeleted) place += nInserted - nDeleted;
            else if (place > pos) place = pos;
        }
        int top = topline_, left = leftline_;
        value_ = buffer_.text();
        doc_ = parseMarkdown(value_);
        findTitle();
        // Only the blocks the change touched are laid out again.
        reuseLayout_ = true;
        relayout(true);
        reuseLayout_ = false;
        topline(top);
        leftline(left);
        bool exact;
        cursor_ = caretFor(place, exact);
        hiddenPlace_ = exact && !inEmptyLink(place) ? -1 : place;
        // Typing at the end of a link's text goes on in the link, not
        // after it (as typing there would at first, see caretPlace()).
        int after = caretPlace(cursor_);
        if (exact && after > place && onlyMarks(place, after))
        {
            import std.algorithm : canFind;
            if (value_[place .. after].canFind("]("))
                hiddenPlace_ = place;
        }
        selFirst_ = selLast_ = selAnchor_ = cursor_;
        goalX_ = -1;
        if (fl.core.focus() is this) showCursor();
        redraw();
    }

    /// Handles a key that edits; false for other keys.
    private bool editKey()
    {
        import fl.enumerations : kBackSpace = backSpace, kDelete = deleteKey;
        int key = fl.core.eventKey();
        auto mods = fl.core.eventState() & (stateCtrl | stateAlt | stateMeta | stateShift);
        if ((key == kBackSpace || key == kDelete) && !(mods & (stateAlt | stateMeta)))
        {
            if (mods & stateCtrl) deleteWord(key == kDelete);
            else deleteChar(key == kDelete);
            return true;
        }
        import fl.enumerations : kEnter = enter, kKpEnter = kpEnter;
        if ((key == kEnter || key == kKpEnter) && mods == stateCtrl)
        {
            leaveBlock();
            return true;
        }
        if ((mods & ~stateShift) == stateCommand)
        {
            switch (key)
            {
            case 'z':
                undoRedo(!(mods & stateShift));
                return true;
            case 'y':
                undoRedo(false);
                return true;
            case 'x':
                if (textSelected())
                {
                    copy(1);
                    deleteChar(false);
                }
                return true;
            case 'v':
                fl.core.paste(this, 1);
                return true;
            default:
                return false;
            }
        }
        import fl.enumerations : kInsert = insert;
        if (key == kInsert && mods == stateShift)
        {
            fl.core.paste(this, 1);
            return true;
        }
        if (key == kInsert && mods == 0)
        {
            insertMode(overwrite_);
            return true;
        }
        if ((key == kEnter || key == kKpEnter) && !(mods & (stateCtrl | stateAlt | stateMeta)))
        {
            newBlock((mods & stateShift) != 0);
            return true;
        }
        int del;
        if (!fl.core.compose(del) || fl.core.eventText().length == 0) return false;
        if (cast(ubyte) fl.core.eventText()[0] < 0x20) return false; // Tab and other control keys
        typeText(fl.core.eventText());
        return true;
    }

    /// Backspace or Delete with the cursor at a hidden place: next to
    /// markup, the character shown before or after the cursor; in a link
    /// or image of no text, the link or image; else a space typed before it, or the empty
    /// block it is in, joined to the block before or after.
    private void deleteAtHidden(bool forward)
    {
        import std.utf : stride;
        int place = hiddenPlace_;
        // In a link (or image) of no text, Backspace takes it away.
        if (!forward && inEmptyLink(place))
        {
            int e = place + 2, depth = 1;
            for (; e < value_.length && depth > 0; e++)
            {
                if (value_[e] == '(') depth++;
                else if (value_[e] == ')') depth--;
            }
            int s = place - 1;
            if (s > 0 && value_[s - 1] == '!') s--; // an image
            applyEdit([[s, e]], s, null);
            return;
        }
        // Next to markup: the character shown before or after the cursor.
        if (!inEmptyLink(place) && onlyMarks(place, caretPlace(cursor_)))
        {
            hiddenPlace_ = -1;
            deleteChar(forward);
            return;
        }
        if (!forward)
        {
            if (place > 0 && (value_[place - 1] == ' ' || value_[place - 1] == '\t')
                && contentStart(place) != place)
            {
                applyEdit([[place - 1, place]], place - 1, null);
                return;
            }
            // From the end of the line before (blank lines included).
            int from = lineStartAt(place);
            while (from > 0 && (value_[from - 1] == '\n' || value_[from - 1] == '\r')) from--;
            if (from < place && onlyBlockMarkup(value_[from .. place]))
                applyEdit([[from, place]], from, null);
            else
                fl.core.beep();
            return;
        }
        size_t next = stepFrom(cursor_, true, true);
        if (next >= plainAt_.length || plainAt_[next] < 0 || !isStop(next))
        {
            fl.core.beep();
            return;
        }
        int a = charRange(next, next + stride(plain_, next))[0];
        if (a <= place) { fl.core.beep(); return; }
        int to = contentStart(a);
        if (to > place && onlyBlockMarkup(value_[place .. to]))
            applyEdit([[place, to]], place, null);
        else
            fl.core.beep();
    }

    /// The start of the source line `place` is on.
    private int lineStartAt(int place) const
    {
        int ls = place;
        while (ls > 0 && value_[ls - 1] != '\n' && value_[ls - 1] != '\r') ls--;
        return ls;
    }

    // The block markers at the start of a line, one by one.
    private static struct Marker
    {
        enum Kind { indent, quote, list, heading }
        Kind kind;
        string text;   // as written, with the spaces after it
    }

    /// The block markers of `prefix` (the start of a line up to its text).
    private static Marker[] markersOf(string prefix)
    {
        Marker[] r;
        size_t i;
        bool heading;
        while (i < prefix.length)
        {
            size_t st = i;
            if (prefix[i] == ' ')
            {
                while (i < prefix.length && prefix[i] == ' ') i++;
                r ~= Marker(Marker.Kind.indent, prefix[st .. i]);
                continue;
            }
            if (prefix[i] == '>')
            {
                i++;
                if (i < prefix.length && prefix[i] == ' ') i++;
                r ~= Marker(Marker.Kind.quote, prefix[st .. i]);
                continue;
            }
            if (prefix[i] == '#' && !heading)
            {
                while (i < prefix.length && prefix[i] == '#') i++;
                while (i < prefix.length && prefix[i] == ' ') i++;
                r ~= Marker(Marker.Kind.heading, prefix[st .. i]);
                heading = true;
                continue;
            }
            // A list marker, with the spaces after it.
            while (i < prefix.length && prefix[i] != ' ') i++;
            while (i < prefix.length && prefix[i] == ' ') i++;
            r ~= Marker(Marker.Kind.list, prefix[st .. i]);
        }
        return r;
    }

    /// The markers `ms` as a following line of the same blocks writes
    /// them: quote markers kept, list markers as spaces of their width,
    /// no heading.
    private static string continuation(const(Marker)[] ms)
    {
        import std.array : replicate;
        string r;
        foreach (m; ms)
            final switch (m.kind)
            {
            case Marker.Kind.indent, Marker.Kind.quote: r ~= m.text; break;
            case Marker.Kind.list: r ~= " ".replicate(m.text.length); break;
            case Marker.Kind.heading: break;
            }
        return r;
    }

    /// The marker of the next item after list marker `m`: the same
    /// bullet, or the next number.
    private static string nextItem(string m)
    {
        import std.conv : to;
        import std.string : stripRight;
        auto t = m.stripRight();
        string spaces = m[t.length .. $];
        if (t.length && t[0] >= '0' && t[0] <= '9')
        {
            size_t d;
            while (d < t.length && t[d] >= '0' && t[d] <= '9') d++;
            return to!string(t[0 .. d].to!long + 1) ~ t[d .. $] ~ spaces;
        }
        return m;
    }

    /// For a list item whose marker starts at column `col` of the line at
    /// `ls`: the start of a new item of the list around it, from that
    /// list's item on an earlier line (the next number in a numbered
    /// list); null when the item isn't in another list.
    private string outerItem(int ls, size_t col) const
    {
        import std.string : strip;
        int p = ls;
        while (p > 0)
        {
            int le = p - 1;               // the line before, without its line break
            if (le > 0 && value_[le] == '\n' && value_[le - 1] == '\r') le--;
            int start = lineStartAt(le);
            p = start;
            auto line = value_[start .. le];
            if (line.strip().length == 0) continue;
            int pl = blockPrefixLength(line);
            auto ms = markersOf(line[0 .. pl]);
            ptrdiff_t item = -1;
            size_t c;
            foreach (k, m; ms)
            {
                if (m.kind == Marker.Kind.list && c < col) item = k;
                c += m.text.length;
            }
            if (item >= 0) return continuation(ms[0 .. item]) ~ nextItem(ms[item].text);
            // Text that starts left of the item: it is in no list.
            if (pl < col) return null;
        }
        return null;
    }

    /// Whether place `place` is in a table cell.
    private bool inTable(int place) const
    {
        bool found;
        void walk(const MdBlock b)
        {
            if (b is null) return;
            if (b.kind == MdBlockKind.table && b.line >= 0)
            {
                int first = lineStartOf(b.line), last = sourceLineEnd(b.line + b.lineCount - 1);
                if (place >= first && place <= last) found = true;
            }
            foreach (c; b.children) walk(c);
        }
        walk(doc_);
        return found;
    }

    /// The start of source line `line`.
    private int lineStartOf(int line) const
    {
        return lineStartAt(sourceLineEnd(line));
    }

    /// Enter (`lineBreak` false) or Shift+Enter: a new paragraph, list
    /// item or quote paragraph at the cursor, or a line break in the
    /// paragraph. The bold, italic or link around the cursor is closed
    /// before the break and opened again after it. In an empty list item
    /// Enter ends the list (or the item goes out to the list around it),
    /// on an empty quote line it ends the quote.
    private void newBlock(bool lineBreak)
    {
        import std.string : strip;
        ensureBuffer();
        bool sel = selFirst_ != selLast_;
        int place = sel ? caretPlace(selFirst_) : cursorPlace();
        int[2][] cuts = sel ? deletionRanges(selFirst_, selLast_) : null;
        if (inCodeBlock(place))
        {
            // A new line of code, after the same markers.
            applyEdit(cuts, place, "\n" ~ codeLinePrefix(place));
            return;
        }
        if (inTable(place) || inCodeSpan(place))
        {
            fl.core.beep();
            return;
        }
        int ls = lineStartAt(place);
        int cs = contentStart(place);
        auto ms = markersOf(value_[ls .. cs]);
        string cont = continuation(ms);
        ptrdiff_t lastContainer = -1;  // the innermost quote or list marker
        foreach_reverse (k, m; ms)
            if (m.kind == Marker.Kind.quote || m.kind == Marker.Kind.list)
            {
                lastContainer = k;
                break;
            }
        bool heading = ms.length && ms[$ - 1].kind == Marker.Kind.heading;
        int le = lineEndAt(place);
        bool emptyLine = value_[cs .. le].strip().length == 0 && !sel;

        if (lineBreak)
        {
            if (heading || emptyLine)
            {
                fl.core.beep();
                return;
            }
            applyEdit(cuts, place, "\\\n" ~ cont);
            return;
        }

        if (emptyLine)
        {
            if (lastContainer < 0)
                return; // an empty paragraph already
            auto outer = ms[0 .. lastContainer];
            string repl;
            if (ms[lastContainer].kind == Marker.Kind.list)
            {
                // Out to the list around it, or out of the list.
                ptrdiff_t outerList = -1;
                foreach_reverse (k, m; outer)
                    if (m.kind == Marker.Kind.list) { outerList = k; break; }
                if (outerList >= 0)
                    repl = continuation(outer[0 .. outerList]) ~ nextItem(outer[outerList].text);
                else
                {
                    // The list around it, from an item on an earlier line.
                    string item = outerItem(ls, continuation(outer).length);
                    repl = item !is null ? item : "\n" ~ continuation(outer);
                }
            }
            else
                repl = continuation(outer);
            editPlace_ = -1;
            applyEdit([[ls, le]], ls, repl);
            return;
        }

        // The text before the cursor on the line: nothing shown means the
        // cursor is at the block's start.
        bool atStart = true;
        foreach (c; value_[cs .. place])
            if (c != '*' && c != '_' && c != '~' && c != '[' && c != ' ') { atStart = false; break; }
        if (atStart && !sel)
        {
            fl.core.beep();
            return;
        }

        applyEdit(cuts, place, blockBreak(place, ms, lastContainer, heading, le));
    }

    /// Ctrl+Enter: a new, empty paragraph after the outermost block the
    /// cursor is in (a code block, table, list, quote, heading or
    /// paragraph), with the cursor in it. A beep between blocks.
    private void leaveBlock()
    {
        ensureBuffer();
        int place = selFirst_ != selLast_ ? caretPlace(selLast_) : cursorPlace();
        if (doc_ !is null)
            foreach (b; doc_.children)
            {
                if (b.line < 0) continue;
                int last = sourceLineEnd(b.line + b.lineCount - 1);
                if (place >= lineStartOf(b.line) && place <= last)
                {
                    editPlace_ = -1;
                    applyEdit(null, last, "\n\n");
                    return;
                }
            }
        fl.core.beep();
    }

    /// What Enter puts at `place` in a block that goes on after it (`ms`
    /// its line's block markers, `lastContainer` the innermost quote or
    /// list marker or -1, `heading` whether it is a heading, `le` its
    /// line's end): the markup around the place closed, the break to a
    /// new paragraph or list item, and the markup opened again.
    private string blockBreak(int place, const(Marker)[] ms, ptrdiff_t lastContainer, bool heading, int le)
    {
        import std.string : strip;
        string cont = continuation(ms);
        // Close and reopen the markup around the cursor.
        string closers, openers;
        void walk(const(MdInline)[] list)
        {
            foreach (ref i; list)
            {
                if ((i.kind == MdInlineKind.emphasis || i.kind == MdInlineKind.strong
                        || i.kind == MdInlineKind.strike || i.kind == MdInlineKind.link)
                    && i.children.length && place > i.children[0].start && place < i.children[$ - 1].end)
                {
                    openers ~= value_[i.start .. i.children[0].start];
                    closers = value_[i.children[$ - 1].end .. i.end] ~ closers;
                    walk(i.children);
                }
            }
        }
        eachInlines(doc_, &walk);

        string sep;
        if (lastContainer >= 0 && ms[lastContainer].kind == Marker.Kind.list)
            sep = "\n" ~ continuation(ms[0 .. lastContainer]) ~ nextItem(ms[lastContainer].text);
        else
        {
            import std.string : stripRight;
            sep = "\n" ~ cont.stripRight() ~ "\n" ~ cont;
            // A heading split in the middle: the second part is a heading too.
            if (heading && value_[place .. le].strip().length) sep ~= ms[$ - 1].text;
        }
        return closers ~ sep ~ openers;
    }

    /**
     * Pastes `t` at the cursor, in place of the selection, as text that
     * the page shows as it is: characters that are markup are escaped. Each
     * line break starts a new paragraph, or a new list item in a list
     * (empty lines are left out), as Enter does; in a code span or a
     * table cell the lines are joined with spaces. One undo step.
     */
    void pasteText(string t)
    {
        import std.array : replace, split;
        import std.string : strip, stripLeft, stripRight;
        ensureBuffer();
        // Control characters other than line breaks and tabs go.
        char[] clean;
        foreach (char c; t.replace("\r\n", "\n").replace("\r", "\n"))
            if (c >= 0x20 || c == '\n' || c == '\t') clean ~= c;
        string[] lines;
        foreach (l; (cast(string) clean).split('\n'))
            if (l.strip().length) lines ~= l;
        if (lines.length == 0)
        {
            fl.core.beep();
            return;
        }
        bool sel = selFirst_ != selLast_;
        int place = sel ? caretPlace(selFirst_) : cursorPlace();
        int[2][] cuts = sel ? deletionRanges(selFirst_, selLast_) : null;
        if (inCodeBlock(place))
        {
            // Code as it is, every line after the same markers.
            import std.array : replace;
            applyEdit(cuts, place, (cast(string) clean).replace("\n", "\n" ~ codeLinePrefix(place)));
            return;
        }
        if (inCodeSpan(place))
        {
            string code;
            foreach (k, l; lines) code ~= (k ? " " : "") ~ l.strip();
            import std.algorithm : canFind;
            if (code.canFind('`'))
            {
                fl.core.beep();
                return;
            }
            applyEdit(cuts, place, code);
            return;
        }
        bool joined = inTable(place);
        string sep;
        if (!joined && lines.length > 1)
        {
            int ls = lineStartAt(place);
            auto ms = markersOf(value_[ls .. contentStart(place)]);
            ptrdiff_t lastContainer = -1;
            foreach_reverse (k, m; ms)
                if (m.kind == Marker.Kind.quote || m.kind == Marker.Kind.list)
                {
                    lastContainer = k;
                    break;
                }
            bool heading = ms.length && ms[$ - 1].kind == Marker.Kind.heading;
            sep = blockBreak(place, ms, lastContainer, heading, lineEndAt(place));
        }
        string ins;
        foreach (k, l; lines)
        {
            bool lineStart = k ? !joined : atLineStart(place);
            if (k + 1 < lines.length || joined) l = l.stripRight();
            // Spaces at a line's start would make a code block.
            if (lineStart || joined) l = l.stripLeft();
            if (k) ins ~= joined ? " " : sep;
            ins ~= escapeTyped(l, lineStart);
        }
        applyEdit(cuts, place, ins);
    }

    private void undoRedo(bool undo)
    {
        ensureBuffer();
        undoing_ = true;
        scope (exit) undoing_ = false;
        int ret = undo ? buffer_.undo() : buffer_.redo();
        if (!ret) fl.core.beep();
    }

    /// Types `t` at the cursor, in place of the selection if there is one.
    void typeText(string t)
    {
        import std.algorithm : canFind;
        if (t.length == 0) return;
        ensureBuffer();
        bool sel = selFirst_ != selLast_;
        int place = sel ? caretPlace(selFirst_) : cursorPlace();
        int[2][] cuts = sel ? deletionRanges(selFirst_, selLast_) : null;
        size_t over;
        if (overwrite_ && overwritable(over))
            cuts = deletionRanges(cursor_, over);
        if (inCodeBlock(place))
        {
            applyEdit(cuts, place, t); // code as typed
            return;
        }
        bool code = inCodeSpan(place);
        if (code && t.canFind('`'))
        {
            fl.core.beep();
            return;
        }
        applyEdit(cuts, place, code ? t : escapeTyped(t, atLineStart(place)));
    }

    /// Backspace (`forward` false) or Delete: the selection, or the
    /// character before or after the cursor; at a block's edge, joins
    /// the block to the one before or after.
    private void deleteChar(bool forward)
    {
        import std.utf : stride;
        ensureBuffer();
        if (selFirst_ != selLast_)
        {
            applyEdit(deletionRanges(selFirst_, selLast_), caretPlace(selFirst_), null);
            return;
        }
        if (hiddenPlace_ >= 0)
        {
            deleteAtHidden(forward);
            return;
        }
        size_t f, e;
        if (!forward && cursor_ > 0 && cursor_ - 1 < plainAt_.length && plainAt_[cursor_ - 1] >= 0)
        {
            e = cursor_;
            f = charStart(e - 1);
        }
        else if (forward && cursor_ < plainAt_.length && plainAt_[cursor_] >= 0 && isTextByte(cursor_))
        {
            f = cursor_;
            e = f + stride(plain_, f);
        }
        else
        {
            joinBlocks(forward);
            return;
        }
        auto cuts = deletionRanges(f, e);
        applyEdit(cuts, cuts.length ? cuts[0][0] : caretPlace(cursor_), null);
    }

    /// Ctrl+Backspace (`forward` false) or Ctrl+Delete: deletes to the
    /// start of the word (or the one before), or to the start of the next
    /// word, as Ctrl+Left and Ctrl+Right move; the selection if there is
    /// one.
    private void deleteWord(bool forward)
    {
        if (selFirst_ != selLast_ || hiddenPlace_ >= 0)
        {
            deleteChar(forward);
            return;
        }
        size_t a = forward ? cursor_ : wordLeft(cursor_);
        size_t b = forward ? wordRight(cursor_) : cursor_;
        if (a >= b)
        {
            fl.core.beep();
            return;
        }
        ensureBuffer();
        auto cuts = deletionRanges(a, b);
        if (cuts.length == 0) return;
        applyEdit(cuts, cuts[0][0], null);
    }

    /// Whether the character at page byte `p` is part of a word: a
    /// letter, a digit, `_`, or a character beyond ASCII (as
    /// `TextBuffer.isWordSeparator()` sees it).
    private bool wordCharAt(size_t p) const
    {
        import std.ascii : isAlphaNum;
        import std.utf : decode;
        if (p >= plain_.length) return false;
        char c = plain_[p];
        if (c < 0x80) return isAlphaNum(c) || c == '_';
        size_t i = p;
        dchar d = decode(plain_, i);
        return !(d == 0xA0 || (d >= 0x3000 && d <= 0x301F));
    }

    /// Where Ctrl+Right goes from `p`: past the rest of the word and the
    /// spaces and punctuation after it, to the next word's start.
    private size_t wordRight(size_t p) const
    {
        size_t q = p;
        while (wordCharAt(q))
        {
            size_t n = stepFrom(q, true);
            if (n == q) return q;
            q = n;
        }
        while (!wordCharAt(q))
        {
            size_t n = stepFrom(q, true);
            if (n == q) return q;
            q = n;
        }
        return q;
    }

    /// Where Ctrl+Left goes from `p`: to the start of the word it is in,
    /// or of the word before.
    private size_t wordLeft(size_t p) const
    {
        bool wordBefore(size_t q) => q > 0 && wordCharAt(charStart(q - 1)) && isTextByte(q - 1);
        size_t q = p;
        while (!wordBefore(q))
        {
            size_t n = stepFrom(q, false);
            if (n == q) return q;
            q = n;
        }
        while (wordBefore(q))
        {
            size_t n = stepFrom(q, false);
            if (n == q) return q;
            q = n;
        }
        return q;
    }

    /// Whether page byte `k` is part of the text the cursor moves
    /// through: in a placed run, or a placed space or break between
    /// lines of one block.
    private bool isTextByte(size_t k) const
    {
        auto i = runBefore(k);
        if (i >= 0 && placed(runs_[i]) && k < runs_[i].pos + runs_[i].text.length) return true;
        return k < plain_.length && (plain_[k] == ' ' || plain_[k] == '\n') && plainAt_[k] >= 0;
    }

    /// The first byte of the character whose last byte is page byte `k`.
    private size_t charStart(size_t k) const
    {
        while (k > 0 && (plain_[k] & 0xC0) == 0x80) k--;
        return k;
    }

    /// Joins the cursor's block to the one before (`forward` false) or
    /// after it: removes the text between them (line breaks, a heading's
    /// `#`, list and quote markers), but not a code block or an image.
    private void joinBlocks(bool forward)
    {
        import std.utf : stride;
        size_t other = stepFrom(cursor_, forward);
        if (other == cursor_)
            return;
        // The last character of the first block and the first of the second.
        size_t endOfFirst = forward ? cursor_ : other;
        size_t startOfSecond = forward ? other : cursor_;
        if (endOfFirst == 0 || plainAt_[endOfFirst - 1] < 0 || startOfSecond >= plainAt_.length
            || plainAt_[startOfSecond] < 0)
        {
            fl.core.beep();
            return;
        }
        int b = charRange(charStart(endOfFirst - 1), endOfFirst)[1];
        int a = charRange(startOfSecond, startOfSecond + stride(plain_, startOfSecond))[0];
        int from = lineEndAt(b), to = contentStart(a);
        // A table's rows and cells stay apart.
        if (from >= to || !onlyBlockMarkup(value_[from .. to]) || inTable(a) || inTable(b))
        {
            fl.core.beep();
            return;
        }
        applyEdit([[from, to]], from, null);
    }

    /// Whether `s` holds nothing but line breaks, spaces and block markers
    /// (`#`, `>`, list markers, a setext underline): no text, no code
    /// fence, no image.
    private static bool onlyBlockMarkup(const(char)[] s)
    {
        foreach (c; s)
        {
            switch (c)
            {
            case '\n', '\r', ' ', '\t', '#', '>', '-', '*', '+', '.', ')', '=':
                break;
            default:
                if (c < '0' || c > '9') return false;
            }
        }
        return true;
    }

    /// The end of source line `line` (counting from 0): its line break.
    private int sourceLineEnd(int line) const
    {
        int i = 0, n = 0;
        while (n < line && i < value_.length)
        {
            if (value_[i] == '\r' && i + 1 < value_.length && value_[i + 1] == '\n') i++;
            if (value_[i] == '\n' || value_[i] == '\r') n++;
            i++;
        }
        return lineEndAt(i);
    }

    /// The end of the source line `place` is on (its line break).
    private int lineEndAt(int place) const
    {
        int i = place;
        while (i < value_.length && value_[i] != '\n' && value_[i] != '\r') i++;
        return i;
    }

    /// Where the text of the line `place` is on starts: after its block
    /// markers (indentation, `>`, a list marker, a heading's `#`s), but
    /// not after `place`.
    private int contentStart(int place) const
    {
        int ls = place;
        while (ls > 0 && value_[ls - 1] != '\n' && value_[ls - 1] != '\r') ls--;
        int i = ls + blockPrefixLength(value_[ls .. place]);
        return i < place ? i : place;
    }

    /// The length of the block markers at the start of `line`.
    private static int blockPrefixLength(const(char)[] line)
    {
        int i;
        bool heading;
        while (true)
        {
            int st = i;
            while (i < line.length && line[i] == ' ') i++;
            if (i < line.length && line[i] == '>')
            {
                i++;
                continue;
            }
            if (i + 1 < line.length && (line[i] == '-' || line[i] == '*' || line[i] == '+') && line[i + 1] == ' ')
            {
                i += 2;
                continue;
            }
            int d = i;
            while (d < line.length && line[d] >= '0' && line[d] <= '9') d++;
            if (d > i && d + 1 < line.length && (line[d] == '.' || line[d] == ')') && line[d + 1] == ' ')
            {
                i = d + 2;
                continue;
            }
            if (!heading && i < line.length && line[i] == '#')
            {
                int h = i;
                while (h < line.length && line[h] == '#') h++;
                if (h - i <= 6 && (h == line.length || line[h] == ' '))
                {
                    heading = true;
                    i = h;
                    continue;
                }
            }
            if (i == st) return i;
            if (i >= line.length) return i;
            // Only spaces this round: they are part of the prefix.
            return i;
        }
    }

    /// The place after continuation markers at `i` (indentation and
    /// quote markers at the start of a paragraph's next line).
    private int continuationEnd(int i) const
    {
        while (true)
        {
            while (i < value_.length && value_[i] == ' ') i++;
            if (i < value_.length && value_[i] == '>')
            {
                i++;
                continue;
            }
            return i;
        }
    }

    /// The part of the Markdown text written for the character at page
    /// bytes `f` to `e`: an escape with its backslash, a character
    /// reference to its `;`, a space with the spaces after it, a line
    /// break inside a paragraph with the next line's indentation and
    /// quote markers.
    private int[2] charRange(size_t f, size_t e) const
    {
        import std.string : indexOf;
        int a = plainAt_[f], b = plainAt_[e - 1] + 1;
        if (a < 0) return [-1, -1];
        string src = value_;
        char shown = plain_[f];
        if (inCodeBlock(a))
        {
            // Code is written as shown; a line break goes up to the next
            // line's text, with its markers (a quote's >).
            if (shown == '\n')
            {
                int n = codeLineStartAt(e);
                if (n > a) b = n;
            }
            return [a, b];
        }
        bool nextFollows = e < plainAt_.length && plainAt_[e] == a + 1;
        if (src[a] == '&' && (e - f > 1 || shown != '&' || !nextFollows))
        {
            auto semi = src[a .. (a + 34 < src.length ? a + 34 : src.length)].indexOf(';');
            if (semi > 0) b = a + cast(int) semi + 1;
        }
        else if (a > 0 && src[a - 1] == '\\' && src[a] == shown && shown < 0x80 && isPunct(shown))
            a--;
        else if (shown == ' ' && src[a] == ' ')
        {
            int j = a;
            while (j < src.length && src[j] == ' ') j++;
            b = j < src.length && src[j] == '\n' ? continuationEnd(j + 1) : j;
        }
        else if ((shown == ' ' || shown == '\n') && src[a] == '\n')
            b = continuationEnd(a + 1);
        else if (shown == '\n')
        {
            // A hard line break: spaces or a backslash before the line
            // break, or <br>.
            int j = a;
            if (src[j] == '<')
            {
                while (j < src.length && src[j] != '>') j++;
                b = j + 1;
            }
            else
            {
                while (j < src.length && src[j] != '\n') j++;
                b = continuationEnd(j + 1);
            }
        }
        if (b > src.length) b = cast(int) src.length;
        return [a, b];
    }

    /// Whether place `place` is in a code block's text (at the end of
    /// its last line included).
    private bool inCodeBlock(int place) const
    {
        foreach (at; codeAt_)
            if (place >= at[0] && place <= at[$ - 1]) return true;
        return false;
    }

    /// The place of the code line's text at page position `e`: of its
    /// first character, or of an empty line; -1 for none.
    private int codeLineStartAt(size_t e) const
    {
        if (e < plainAt_.length && plainAt_[e] >= 0) return plainAt_[e];
        auto k = runBefore(e);
        if (k >= 0 && runs_[k].pos == e && runs_[k].place >= 0) return runs_[k].place;
        return -1;
    }

    /// What a new line of a code block starts with at place `place`: the
    /// markers before the code on the line (a quote's >, a list item's
    /// indent).
    private string codeLinePrefix(int place) const
    {
        int ls = lineStartAt(place);
        foreach (at; codeAt_)
            if (place >= at[0] && place <= at[$ - 1])
            {
                foreach (a; at)
                    if (a >= ls) return value_[ls .. (a < place ? a : place)];
            }
        return value_[ls .. place];
    }

    private static bool isPunct(char c)
    {
        import std.ascii : isPunctuation;
        return isPunctuation(c);
    }

    /// Calls `f` with each run of inlines of block `b` and the blocks in it.
    private static void eachInlines(const MdBlock b, scope void delegate(const(MdInline)[]) f)
    {
        if (b is null) return;
        if (b.inlines.length) f(b.inlines);
        foreach (row; b.rows) foreach (cell; row) f(cell);
        foreach (c; b.children) eachInlines(c, f);
    }

    /// The place in the Markdown text where text typed with the cursor at
    /// page position `p` goes: after the character before the cursor, so
    /// that it takes on that character's style (in a code span, the text
    /// goes on in it), or after the link that character ends; with no
    /// character before it on its line, before the character after it
    /// (and before the link that character starts).
    private int caretPlace(size_t p) const
    {
        import std.utf : stride;
        // On an empty code line: its place.
        auto ek = runBefore(p);
        if (ek >= 0 && runs_[ek].pos == p && runs_[ek].place >= 0) return runs_[ek].place;
        if (p > 0 && p - 1 < plainAt_.length && plainAt_[p - 1] >= 0)
        {
            size_t f = charStart(p - 1);
            int e = charRange(f, p)[1];
            int last = plainAt_[p - 1];
            void walk(const(MdInline)[] list)
            {
                foreach (ref i; list)
                {
                    if (i.kind == MdInlineKind.link)
                    {
                        auto at = plainAt(i.children);
                        if (at.length && at[$ - 1] == last && i.end > e) e = i.end;
                    }
                    walk(i.children);
                }
            }
            eachInlines(doc_, &walk);
            return e;
        }
        if (p < plainAt_.length && plainAt_[p] >= 0)
        {
            int a = charRange(p, p + stride(plain_, p))[0];
            int first = plainAt_[p];
            // Before a link that the character starts: before its markup.
            void walkStart(const(MdInline)[] list)
            {
                foreach (ref i; list)
                {
                    if (i.kind == MdInlineKind.link)
                    {
                        auto at = plainAt(i.children);
                        if (at.length && at[0] == first && i.start < a) a = i.start;
                    }
                    walkStart(i.children);
                }
            }
            eachInlines(doc_, &walkStart);
            return a;
        }
        // Nothing to go by: the end of the text, or the place of the next
        // character with one.
        foreach (k; p .. plainAt_.length)
            if (plainAt_[k] >= 0) return charRange(k, k + stride(plain_, k))[0];
        return cast(int) value_.length;
    }

    /// The place in the Markdown text where typing at the cursor goes.
    private int cursorPlace() const
    {
        return hiddenPlace_ >= 0 ? hiddenPlace_ : caretPlace(cursor_);
    }

    /// The page position of the cursor for place `place` of the Markdown
    /// text: after the character that ends there, or else before the
    /// first character at or after it.
    /// `exact` tells whether the page shows the place: false when it is
    /// only after the last character before it (a hidden place, see
    /// `hiddenPlace_`).
    private size_t caretFor(int place, out bool exact) const
    {
        import std.utf : stride;
        foreach (ref r; runs_)
            if (r.place == place)
            {
                exact = true; // an empty code line or table cell
                version (unittest) checkCaretFor(place, r.pos, exact);
                return r.pos;
            }
        // A character's stretch of the source (charRange()) starts at
        // its first byte's place or one before (an escaping backslash),
        // and ends after its last byte's place, or later (an entity, the
        // markers of the next line). So only the characters written at
        // the place or the one after it can start there, and only those
        // before the place can end at or before it.
        size_t p = size_t.max, before = size_t.max, start = size_t.max;
        foreach (k, at; plainAt_)
        {
            if ((at == place || at == place + 1) && (k == 0 || (plain_[k] & 0xC0) != 0x80)
                && isTextByte(k))
            {
                size_t n = k + stride(plain_, k);
                if (n > plainAt_.length) n = plainAt_.length;
                if (charRange(k, n)[0] == place && isStop(k))
                {
                    start = k;
                    break;
                }
            }
        }
        // Ending at or before the place: the last such character on the
        // page. Going back from the page's end, characters written far
        // before the place, once one ending before it is found, can't
        // end at it.
        enum int reach = 1024; // more than any character's stretch of the source
        for (size_t e = plainAt_.length; e > 0; )
        {
            size_t k = charStart(e - 1);
            size_t n = e;
            e = k;
            int at = plainAt_[k];
            if (at < 0 || at >= place) continue;
            if (before != size_t.max && at < place - reach) break;
            if (!isTextByte(k)) continue;
            auto cr = charRange(k, n);
            if (cr[1] > place || !isStop(n)) continue;
            if (cr[1] == place && p == size_t.max) p = n;
            if (before == size_t.max) before = n;
        }
        if (p == size_t.max) p = start;
        exact = p != size_t.max;
        size_t r = exact ? p : before != size_t.max ? before : firstStop();
        version (unittest) checkCaretFor(place, r, exact);
        return r;
    }

    version (unittest)
    {
        // caretFor() finds what a look at every character of the page
        // finds.
        private void checkCaretFor(int place, size_t found, bool exact) const
        {
            bool e;
            size_t p = caretForEverywhere(place, e);
            assert(p == found && e == exact, "caretFor");
        }

        private size_t caretForEverywhere(int place, out bool exact) const
        {
            import std.utf : stride;
            foreach (ref r; runs_)
                if (r.place == place)
                {
                    exact = true; // an empty code line or table cell
                    return r.pos;
                }
            size_t p = size_t.max, before = size_t.max, start = size_t.max;
            for (size_t k = 0; k < plainAt_.length; )
            {
                size_t n = k + stride(plain_, k);
                if (n > plainAt_.length) n = plainAt_.length;
                if (plainAt_[k] >= 0 && isTextByte(k))
                {
                    auto cr = charRange(k, n);
                    if (cr[1] == place && isStop(n)) p = n;
                    if (cr[1] <= place && isStop(n)) before = n;
                    // Before the character written at the place (with only
                    // markup between it and the character before).
                    if (cr[0] == place && start == size_t.max && isStop(k))
                        start = k;
                }
                k = n;
            }
            if (p == size_t.max) p = start;
            exact = p != size_t.max;
            if (exact) return p;
            // A place the page doesn't show: before it, if at the start of the
            // document, before its first character.
            if (before != size_t.max) return before;
            return firstStop();
        }
    }

    /// Whether place `place` is inside a code span's text.
    private bool inCodeSpan(int place) const
    {
        bool found;
        void walk(const(MdInline)[] list)
        {
            foreach (ref i; list)
            {
                if (i.kind == MdInlineKind.code && place > i.start && place < i.end
                    && (i.at.length == 0 || (place >= i.at[0] && place <= i.at[$ - 1] + 1)))
                    found = true;
                walk(i.children);
            }
        }
        eachInlines(doc_, &walk);
        return found;
    }

    /// Whether place `place` is at the start of a line's text, after its
    /// block markers only.
    private bool atLineStart(int place) const
    {
        return contentStart(place) == place
            && (place == 0 || value_[place - 1] == '\n' || value_[place - 1] == ' ' || value_[place - 1] == '>');
    }

    /// `t` with the characters that would be Markdown escaped; at a
    /// line's start also those that would start a block.
    private static string escapeTyped(string t, bool lineStart)
    {
        import std.algorithm : canFind;
        // "1." or "1)" at a line's start would start a numbered list.
        size_t digits;
        while (lineStart && digits < t.length && t[digits] >= '0' && t[digits] <= '9') digits++;
        bool number = digits > 0 && digits < t.length && (t[digits] == '.' || t[digits] == ')');
        string r;
        foreach (k, char c; t)
        {
            if ("\\`*_[<~|".canFind(c) || (lineStart && k == 0 && "#>-+=".canFind(c))
                || (number && k == digits))
                r ~= '\\';
            r ~= c;
        }
        return r;
    }

    /// The parts of the Markdown text to remove for page bytes `f` to
    /// `e`: each character's own text (`charRange()`), markup left around
    /// nothing (a link whose text is all removed goes with its address),
    /// and between blocks the line breaks and block markers, so that the
    /// first block and the last join. Sorted, not overlapping.
    private int[2][] deletionRanges(size_t f, size_t e) const
    {
        import std.utf : stride;
        import std.algorithm : sort;
        int[2][] r;
        bool[int] gone;
        int prevEnd = -1;
        bool gap;
        size_t k = f;
        while (k < e)
        {
            if (plainAt_[k] < 0 || !isTextByte(k))
            {
                if (plainAt_[k] < 0) gap = true;
                k++;
                continue;
            }
            size_t n = k + stride(plain_, k);
            if (n > e) n = e;
            auto cr = charRange(k, n);
            if (gap && prevEnd >= 0 && !inTable(prevEnd) && !inTable(cr[0]))
            {
                // Between two blocks: from the first's line end to the
                // second's text.
                int from = lineEndAt(prevEnd), to = contentStart(cr[0]);
                if (from < to) r ~= [from, to];
            }
            gap = false;
            r ~= cr;
            foreach (j; k .. n) gone[plainAt_[j]] = true;
            prevEnd = cr[1];
            k = n;
        }
        // Markup whose text is all gone goes too.
        void walk(const(MdInline)[] list)
        {
            foreach (ref i; list)
            {
                final switch (i.kind)
                {
                case MdInlineKind.emphasis, MdInlineKind.strong, MdInlineKind.strike,
                        MdInlineKind.link, MdInlineKind.code:
                    auto at = i.kind == MdInlineKind.code ? i.at : plainAt(i.children);
                    bool all = at.length > 0;
                    foreach (a; at) if (a !in gone) { all = false; break; }
                    if (all) r ~= [i.start, i.end];
                    else walk(i.children);
                    break;
                case MdInlineKind.text, MdInlineKind.image, MdInlineKind.softBreak, MdInlineKind.hardBreak:
                    break;
                }
            }
        }
        eachInlines(doc_, &walk);
        // Sort and merge.
        r.sort!((x, y) => x[0] < y[0]);
        int[2][] merged;
        foreach (c; r)
        {
            if (c[0] < 0 || c[1] <= c[0]) continue;
            if (merged.length && c[0] <= merged[$ - 1][1])
            {
                if (c[1] > merged[$ - 1][1]) merged[$ - 1][1] = c[1];
            }
            else
                merged ~= c;
        }
        return merged;
    }

    /// Removes `cuts` from the Markdown text and inserts `ins` at place
    /// `place` (moved to the start of a cut it falls in), as one change
    /// of the buffer; the cursor goes after the inserted text.
    private void applyEdit(int[2][] cuts, int place, string ins)
    {
        foreach (c; cuts)
            if (place > c[0] && place < c[1]) place = c[0];
        int lo = place, hi = place;
        foreach (c; cuts)
        {
            if (c[0] < lo) lo = c[0];
            if (c[1] > hi) hi = c[1];
        }
        char[] seg;
        int newPlace = -1;
        size_t ci;
        for (int pos = lo; pos <= hi; )
        {
            if (pos == place && newPlace < 0)
            {
                seg ~= ins;
                newPlace = lo + cast(int) seg.length;
            }
            if (ci < cuts.length && pos == cuts[ci][0])
            {
                pos = cuts[ci][1];
                ci++;
                continue;
            }
            if (pos == hi) break;
            seg ~= value_[pos];
            pos++;
        }
        if (seg == value_[lo .. hi] && ins.length == 0) return;
        editPlace_ = newPlace;
        buffer_.replace(lo, hi, cast(string) seg);
    }

    // ---- The cursor ----

    /// Whether run `r` shows text of the Markdown text, so that the cursor
    /// can be in it.
    private bool placed(ref const Run r) const
    {
        if (r.place >= 0) return true;
        return r.text.length && r.pos < plainAt_.length && plainAt_[r.pos] >= 0;
    }

    /// The last run starting at page position `p` or before it; -1 for
    /// none. The runs are in the order of their text, so this is a binary
    /// search.
    private ptrdiff_t runBefore(size_t p) const
    {
        size_t lo = 0, hi = runs_.length;
        while (lo < hi)
        {
            size_t mid = (lo + hi) / 2;
            if (runs_[mid].pos <= p) lo = mid + 1;
            else hi = mid;
        }
        return cast(ptrdiff_t) lo - 1;
    }

    /// Whether the cursor can be at position `p`: at a character's start
    /// or end in a placed run.
    private bool isStop(size_t p) const
    {
        auto k = caretRun(p);
        if (k < 0) return false;
        auto r = &runs_[k];
        return p == r.pos + r.text.length || (r.text[p - r.pos] & 0xC0) != 0x80;
    }

    /// The first place the cursor can go; 0 if there is none.
    private size_t firstStop() const
    {
        foreach (ref r; runs_) if (placed(r)) return r.pos;
        return 0;
    }

    /// The last place the cursor can go; 0 if there is none.
    private size_t lastStop() const
    {
        foreach_reverse (ref r; runs_) if (placed(r)) return r.pos + r.text.length;
        return 0;
    }

    /// The nearest place for the cursor after `p` (`forward`) or before
    /// it; `p` itself counts with `orAt`. `p` when there is none.
    private size_t stepFrom(size_t p, bool forward, bool orAt = false) const
    {
        import std.utf : stride, strideBack;
        size_t best = size_t.max;
        bool found;
        foreach (ref r; runs_)
        {
            if (!placed(r)) continue;
            size_t a = r.pos, e = r.pos + r.text.length;
            size_t c;
            if (forward)
            {
                if (e < p || (e == p && !orAt)) continue;
                if (a > p || (a == p && orAt)) c = a;
                else
                {
                    // The first character boundary at p or after it in the
                    // run; without `orAt`, the one after p.
                    size_t i = 0;
                    while (a + i < p) i += stride(r.text, i);
                    if (a + i == p && !orAt) i += stride(r.text, i);
                    c = a + i;
                }
                if (!found || c < best) { best = c; found = true; }
            }
            else
            {
                if (a > p || (a == p && !orAt)) continue;
                if (e < p || (e == p && orAt)) c = e;
                else if (a == p) c = a;
                else
                {
                    size_t i = p - a;
                    i -= strideBack(r.text, i);
                    c = a + i;
                }
                if (!found || c > best) { best = c; found = true; }
            }
        }
        return found ? best : p;
    }

    /// The placed run the cursor at `p` is in: one it is inside of, or
    /// else one it is at the end of. -1 for none.
    private ptrdiff_t caretRun(size_t p) const
    {
        auto k = runBefore(p);
        // Inside run k, or at its end; or at the end of a run before it
        // that ends where k starts (an empty run between is skipped).
        for (; k >= 0; k--)
        {
            auto r = &runs_[k];
            if (p > r.pos + r.text.length) return -1;
            if (placed(*r) && (p < r.pos + r.text.length || k + 1 >= runs_.length
                    || runs_[k + 1].pos > p || !placed(runs_[k + 1])))
                return k;
            if (placed(*r) && p == r.pos + r.text.length) return k;
            if (r.pos < p) return -1;
        }
        return -1;
    }

    /// Where the cursor at `p` is drawn, in page coordinates: its x and
    /// the top and bottom of its line. False if `p` isn't in a placed run.
    // Redraws the page, to show or hide the cursor while it blinks.
    private void redrawCursor() { redraw(); }

    /// The width of the character that typing in overwrite mode replaces,
    /// for the box cursor: 0 when there is none (at a paragraph's end).
    private int overwrittenWidth()
    {
        size_t e;
        if (!overwritable(e)) return 0;
        auto k = caretRun(cursor_);
        if (k < 0) return 0;
        auto r = &runs_[k];
        if (e > r.pos + r.text.length) return 0;
        fl_font(r.font, r.size);
        return cast(int) width(r.text[cursor_ - r.pos .. e - r.pos]);
    }

    /// Whether a character after the cursor is replaced by typing in
    /// overwrite mode: a character of the text, in the same paragraph;
    /// `e` is its end.
    private bool overwritable(out size_t e) const
    {
        import std.utf : stride;
        if (selFirst_ != selLast_ || cursor_ >= plainAt_.length) return false;
        // A hidden place other than next to markup has nothing after it.
        if (hiddenPlace_ >= 0 && !onlyMarks(hiddenPlace_, caretPlace(cursor_))) return false;
        if (plainAt_[cursor_] < 0 || !isTextByte(cursor_) || plain_[cursor_] == '\n') return false;
        e = cursor_ + stride(plain_, cursor_);
        return true;
    }

    private bool caretAt(size_t p, out int cx, out int top, out int bottom)
    {
        if (hiddenPlace_ >= 0 && p == cursor_) return hiddenCaret(cx, top, bottom);
        return shownCaret(p, cx, top, bottom);
    }

    /// `caretAt()` for a position the page shows.
    private bool shownCaret(size_t p, out int cx, out int top, out int bottom)
    {
        auto k = caretRun(p);
        if (k < 0) return false;
        auto r = &runs_[k];
        fl_font(r.font, r.size);
        cx = r.x + cast(int) width(r.text[0 .. p - r.pos]);
        top = r.y - r.asc;
        bottom = r.y + r.desc;
        return true;
    }

    /// Where the cursor is drawn at a place the page doesn't show
    /// (`hiddenPlace_`): after spaces typed at the end of a line; in an
    /// empty list item, after its marker; for an empty paragraph, on a
    /// line of its own under the block before it.
    private bool hiddenCaret(out int cx, out int top, out int bottom)
    {
        int place = hiddenPlace_;
        // Next to markup: where the cursor is.
        if (onlyMarks(place, caretPlace(cursor_)) && shownCaret(cursor_, cx, top, bottom))
            return true;
        foreach (ref a; emptyItems_)
            if (a.place == place)
            {
                cx = a.x;
                top = a.top;
                bottom = a.bottom;
                return true;
            }
        auto m = metricsOf(textfont_, textsize_);
        // The last character written before the place: the cursor is after
        // it (see caretFor()).
        ptrdiff_t last = cursor_ > 0 && cursor_ - 1 < plainAt_.length && plainAt_[cursor_ - 1] >= 0
            && plainAt_[cursor_ - 1] < place ? cast(ptrdiff_t) cursor_ - 1 : -1;
        if (last >= 0)
        {
            size_t n = last + 1;
            int ce = charRange(charStart(last), n)[1];
            auto k = caretRun(n);
            if (k >= 0 && shownCaret(n, cx, top, bottom))
            {
                bool spaces = ce <= place;
                foreach (c; value_[ce < place ? ce : place .. place])
                    if (c != ' ' && c != '\t') spaces = false;
                if (spaces)
                {
                    fl_font(runs_[k].font, runs_[k].size);
                    cx += cast(int)(width(" ") * (place - ce));
                    return true;
                }
                // A new block under the character's block, at the left of
                // its line (the page's margin when the place is outside
                // any quote or list).
                size_t first, lastRun;
                lineRuns(k, first, lastRun);
                cx = contentStart(place) == lineStartAt(place) ? textsize_ : runs_[first].x;
                top = bottom + textsize_ * 3 / 4;
                bottom = top + m.asc + m.desc;
                return true;
            }
        }
        cx = textsize_;
        top = textsize_;
        bottom = top + m.asc + m.desc;
        return true;
    }

    /// The runs of the cursor's visual line around run `k`: the runs
    /// before and after it on the same baseline whose text follows on.
    private void lineRuns(size_t k, out size_t first, out size_t last) const
    {
        first = last = k;
        while (first > 0 && placed(runs_[first - 1]) && runs_[first - 1].y == runs_[k].y
            && runs_[first - 1].pos + runs_[first - 1].text.length == runs_[first].pos)
            first--;
        while (last + 1 < runs_.length && placed(runs_[last + 1]) && runs_[last + 1].y == runs_[k].y
            && runs_[last].pos + runs_[last].text.length == runs_[last + 1].pos)
            last++;
    }

    /// Moves the cursor to `p`; with `select`, the selection goes from
    /// where it started (its anchor, or the cursor before) to `p`.
    private void moveCursor(size_t p, bool select)
    {
        hiddenPlace_ = -1;
        if (select)
        {
            if (selFirst_ == selLast_) selAnchor_ = cursor_;
            selFirst_ = p < selAnchor_ ? p : selAnchor_;
            selLast_ = p < selAnchor_ ? selAnchor_ : p;
        }
        else
            selFirst_ = selLast_ = selAnchor_ = p;
        cursor_ = p;
        showCursor();
        redraw();
    }

    /// Scrolls so that the cursor is in view.
    private void showCursor()
    {
        int cx, top, bottom;
        if (!caretAt(cursor_, cx, top, bottom)) return;
        if (top < topline_) topline(top - textsize_ / 2);
        else if (bottom > topline_ + innerH()) topline(bottom - innerH() + textsize_ / 2);
        if (cx < leftline_) leftline(cx - textsize_);
        else if (cx > leftline_ + innerW() - 2) leftline(cx - innerW() + textsize_);
    }

    /// Handles a key that moves the cursor; false for other keys.
    private bool cursorKey(int key)
    {
        import fl.enumerations : kHome = home, kEnd = end, kUp = up, kDown = down,
            kLeft = left, kRight = right, kPageUp = pageUp, kPageDown = pageDown;

        bool shift = (fl.core.eventState() & stateShift) != 0;
        bool ctrl = (fl.core.eventState() & stateCtrl) != 0;
        int cx, top, bottom;
        bool here = caretAt(cursor_, cx, top, bottom);
        switch (key)
        {
        case kLeft, kRight:
            goalX_ = -1;
            if (ctrl)
            {
                size_t from = hiddenPlace_ >= 0 && key == kRight ? stepFrom(cursor_, true) : cursor_;
                moveCursor(key == kLeft ? wordLeft(from) : wordRight(from), shift);
                return true;
            }
            // Without Shift, a selection collapses to its start or end.
            if (!shift && selFirst_ != selLast_)
                moveCursor(key == kLeft ? selFirst_ : selLast_, false);
            else if (hiddenPlace_ >= 0 && key == kLeft)
                moveCursor(cursor_, shift);
            else
                moveCursor(stepFrom(cursor_, key == kRight), shift);
            return true;
        case kUp, kDown, kPageUp, kPageDown:
        {
            if (!here) return true;
            if (goalX_ < 0) goalX_ = cx;
            int ty;
            if (key == kUp || key == kDown)
            {
                // The baseline of the nearest line above or below.
                bool found;
                foreach (ref r; runs_)
                {
                    if (!placed(r)) continue;
                    if (key == kUp ? r.y < top && (!found || r.y > ty) : r.y > bottom && (!found || r.y < ty))
                    {
                        ty = r.y;
                        found = true;
                    }
                }
                if (!found)
                {
                    int g = goalX_;
                    moveCursor(key == kUp ? firstStop() : lastStop(), shift);
                    goalX_ = g;
                    return true;
                }
                ty -= 1;
            }
            else
            {
                int page = innerH() - lineStep();
                ty = (top + bottom) / 2 + (key == kPageUp ? -page : page);
                topline(topline_ + (key == kPageUp ? -page : page));
            }
            int g = goalX_;
            moveCursor(posAt(goalX_, ty, true), shift);
            goalX_ = g;
            return true;
        }
        case kHome, kEnd:
            goalX_ = -1;
            if (ctrl)
                moveCursor(key == kHome ? firstStop() : lastStop(), shift);
            else
            {
                auto k = caretRun(cursor_);
                if (k < 0) return true;
                size_t first, last;
                lineRuns(k, first, last);
                moveCursor(key == kHome ? runs_[first].pos : runs_[last].pos + runs_[last].text.length, shift);
            }
            return true;
        default:
            return false;
        }
    }

    /// The position in the page's text nearest to point `dx`, `dy` of the
    /// page; with `placedOnly`, in a run that shows text of the Markdown
    /// text (where the cursor can go).
    private size_t posAt(int dx, int dy, bool placedOnly = false)
    {
        if (runs_.length == 0) return 0;
        size_t best = size_t.max;
        long bestScore = long.max;
        foreach (k, ref r; runs_)
        {
            if (placedOnly && !placed(r)) continue;
            int top = r.y - r.asc, bottom = r.y + r.desc;
            long vd = dy < top ? top - dy : dy >= bottom ? dy - bottom + 1 : 0;
            long hd = dx < r.x ? r.x - dx : dx >= r.x + r.w ? dx - (r.x + r.w) + 1 : 0;
            long score = vd * 100_000 + hd;
            if (score < bestScore)
            {
                bestScore = score;
                best = k;
            }
        }
        if (best == size_t.max) return 0;
        auto r = &runs_[best];
        if (dx <= r.x) return r.pos;
        if (dx >= r.x + r.w) return r.pos + r.text.length;
        fl_font(r.font, r.size);
        import std.utf : stride;
        size_t i;
        while (i < r.text.length)
        {
            size_t n = i + stride(r.text, i);
            int left = cast(int) width(r.text[0 .. i]);
            int right = cast(int) width(r.text[0 .. n]);
            if (dx < r.x + (left + right) / 2) return r.pos + i;
            i = n;
        }
        return r.pos + r.text.length;
    }

    private void selectWordAt(size_t p)
    {
        bool wordChar(char c) { return c != ' ' && c != '\n' && c != '\t'; }
        size_t a = p, e = p;
        while (a > 0 && wordChar(plain_[a - 1])) a--;
        while (e < plain_.length && wordChar(plain_[e])) e++;
        selFirst_ = a;
        selLast_ = e;
        selAnchor_ = a;
    }

    private static char asciiLower(char c) { return c >= 'A' && c <= 'Z' ? cast(char)(c + 32) : c; }
}

unittest
{
    import std.algorithm : canFind;
    import std.file : write, remove, tempDir, mkdirRecurse, rmdirRecurse, exists;
    import std.path : buildPath;

    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto v = new MarkdownView(0, 0, 400, 300);
    v.value("# Title\n\nSome **bold** text and a [link](#second).\n\n## Second\n\n- one\n- two\n");
    assert(v.title() == "Title");
    assert(v.size() > 0);
    assert(v.directory() is null && v.filename() is null);

    // Text with a folder of its own: relative paths resolve from there. A
    // relative folder is taken from the current directory.
    import std.path : buildNormalizedPath;
    import std.file : getcwd;
    v.value("# Doc\n", tempDir());
    assert(v.directory() == buildNormalizedPath(tempDir()) && v.filename() is null);
    assert(v.resolve("pic.png") == buildPath(buildNormalizedPath(tempDir()), "pic.png"));
    v.value("![pic](pic.png)\n", ".");
    assert(v.directory() == getcwd());
    assert(v.resolve("pic.png") == buildPath(getcwd(), "pic.png"));
    v.value("# Title\n\nSome **bold** text and a [link](#second).\n\n## Second\n\n- one\n- two\n");
    assert(v.directory() is null);

    // The copied text: blocks separated by blank lines, list markers kept.
    v.selectAll();
    auto t = v.selection();
    assert(t.canFind("Title\n\nSome bold text and a link."), t);
    assert(t.canFind("\u2022 one\n\u2022 two"), t);

    // find() selects the match.
    auto at = v.find("BOLD");
    assert(at >= 0 && v.selection() == "bold");
    assert(v.find("nowhere") == -1);

    // load(): relative .md links and images resolve from the file's folder.
    auto dir = buildPath(tempDir(), "fldtk_markdown_view_test");
    if (exists(dir)) rmdirRecurse(dir);
    mkdirRecurse(buildPath(dir, "docs"));
    scope (exit) rmdirRecurse(dir);
    write(buildPath(dir, "README.md"), "# Read me\n\nSee [docs](docs/a.md#part).\n");
    write(buildPath(dir, "docs", "a.md"), "# A\n\n## Part\n");
    assert(v.load(buildPath(dir, "README.md")) == 0);
    assert(v.title() == "Read me");
    assert(v.directory() == dir);
    assert(v.resolve("docs/a.md") == buildPath(dir, "docs", "a.md"));
    assert(v.load(buildPath(dir, "missing.md")) == -1);
    assert(v.title() == "Can't show this page");

    // A URL's image is found under the document's folder by its tail.
    write(buildPath(dir, "docs", "pic.png"), "not really a png");
    v.load(buildPath(dir, "README.md"));
    assert(v.imagePath("https://raw.githubusercontent.com/u/p/main/docs/pic.png")
        == buildPath(dir, "docs", "pic.png"));
    assert(v.imagePath("https://example.com/none.png") is null);
    assert(v.imagePath("docs/pic.png") == buildPath(dir, "docs", "pic.png"));

    assert(MarkdownView.hasScheme("https://x"));
    assert(MarkdownView.hasScheme("mailto:a@b"));
    assert(!MarkdownView.hasScheme("C:/dir/file.md"));
    assert(!MarkdownView.hasScheme("docs/a.md"));
}

unittest
{
    // A code block marked as D is coloured by fl.d_syntax: one run per
    // stretch of one style. Another block is one run per line. Either way
    // the copied text is the code as written.
    import std.algorithm : canFind;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto v = new MarkdownView(0, 0, 400, 300);
    v.value("```D\nint x = 1; // one\n```\n");
    assert(v.runs_.length > 3, "D code should split into styled runs");
    assert(v.runs_.canFind!(r => r.text == "int" && r.font == courierBold));
    assert(v.runs_.canFind!(r => r.text == "// one"));
    v.selectAll();
    assert(v.selection() == "int x = 1; // one\n", v.selection());

    v.value("```\nint x = 1; // one\n```\n");
    assert(v.runs_.length == 1 && v.runs_[0].text == "int x = 1; // one");
    with (MarkdownView)
        assert(isDCode("dlang") && isDCode(" D title") && !isDCode("dart") && !isDCode(""));
}

unittest
{
    // scrollToSourceLine() puts what a source line shows at the top: a
    // heading's line scrolls to the heading, as its anchor does, and a
    // later line never scrolls to an earlier place.
    import std.array : appender;
    import std.conv : to;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto md = appender!string();
    foreach (k; 0 .. 40)
        md ~= "## Part " ~ k.to!string ~ "\n\nSome text for part " ~ k.to!string ~ ".\n\n";
    auto v = new MarkdownView(0, 0, 300, 200);
    v.value(md[]);

    // "## Part 20" is source line 80.
    v.topline("part-20");
    int byAnchor = v.topline();
    v.scrollToSourceLine(80);
    assert(v.topline() == byAnchor, v.topline().to!string ~ " vs " ~ byAnchor.to!string);

    int prev = -1;
    foreach (line; 0 .. 160)
    {
        v.scrollToSourceLine(line);
        assert(v.topline() >= prev);
        prev = v.topline();
    }
}

unittest
{
    // Each table row is a mark of its own: a row's line scrolls to that row,
    // however much the rows above it wrap.
    import std.array : appender;
    import std.conv : to;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto md = appender!string();
    md ~= "| A | B |\n|---|---|\n";
    foreach (k; 0 .. 60)
        md ~= "| row " ~ k.to!string ~ " | " ~ (k % 3 == 0 ? "a long cell that wraps over several lines in a narrow view" : "short") ~ " |\n";
    auto v = new MarkdownView(0, 0, 300, 200);
    v.value(md[]);
    // Row 40 is source line 42; its text's run sits just below the mark.
    v.scrollToSourceLine(42);
    int top = v.topline();
    bool found;
    foreach (ref r; v.runs_)
        if (r.text == "40")
        {
            found = true;
            assert(r.y - r.asc >= top && r.y - r.asc < top + 3 * v.textsize(),
                (r.y - r.asc).to!string ~ " vs " ~ top.to!string);
        }
    assert(found);
}

unittest
{
    // topSourceLine() undoes scrollToSourceLine() at the start of every
    // block (here every heading and paragraph) and every table row.
    import std.array : appender;
    import std.conv : to;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto md = appender!string();
    foreach (k; 0 .. 30)
        md ~= "## Part " ~ k.to!string ~ "\n\nSome text for part " ~ k.to!string ~ ".\n\n";
    md ~= "| A | B |\n|---|---|\n";
    foreach (k; 0 .. 30)
        md ~= "| " ~ k.to!string ~ " | " ~ (k % 3 == 0 ? "a long cell that wraps over several lines" : "short") ~ " |\n";
    auto v = new MarkdownView(0, 0, 300, 200);
    v.value(md[]);
    int[] starts;
    foreach (k; 0 .. 30) starts ~= [4 * k, 4 * k + 2];
    foreach (k; 0 .. 30) starts ~= 122 + k;
    foreach (line; starts)
    {
        v.scrollToSourceLine(line);
        if (v.topline() >= v.size() - v.h() + 4) break; // the end: can't scroll further
        assert(v.topSourceLine() == line, line.to!string ~ " -> " ~ v.topSourceLine().to!string);
    }
}

unittest
{
    // An image changed on disk shows when the document is loaded again,
    // also when the view shows it scaled down.
    import fl.shared_image : SharedImage;
    import std.file : write, remove, tempDir;
    import std.path : buildPath;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto pic = buildPath(tempDir(), "fldtk-markdown-view-reload.ppm");
    auto page = buildPath(tempDir(), "fldtk-markdown-view-reload.md");
    void writePic(int w) { write(pic, "P3\n" ~ (w == 600 ? "600" : "500") ~ " 1\n255\n" ~ repeatPixel(w)); }
    writePic(600);
    write(page, "# Page\n\n![a picture](fldtk-markdown-view-reload.ppm)\n");
    scope (exit) { remove(pic); remove(page); }

    int originalWidth()
    {
        foreach (im; SharedImage.images())
            if (im.name() == pic && im.original()) return im.dataW();
        return 0;
    }

    auto v = new MarkdownView(0, 0, 300, 200);  // narrower: drawn scaled down
    v.load(page);
    assert(originalWidth() == 600);
    writePic(500);
    v.load(page);
    assert(originalWidth() == 500);
    v.value("# No pictures\n");
    assert(originalWidth() == 0);               // nothing left in the pool
}

version (unittest) private string repeatPixel(int w)
{
    import std.array : replicate;
    return replicate("0 0 0 ", w) ~ "\n";
}

unittest
{
    // A list item whose first line holds an image taller than the text:
    // the marker sits on that line's baseline, next to the text.
    import std.algorithm : find;
    import std.file : write, remove, tempDir;
    import std.path : buildPath;
    import std.array : replicate;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto pic = buildPath(tempDir(), "fldtk-markdown-view-marker.ppm");
    auto page = buildPath(tempDir(), "fldtk-markdown-view-marker.md");
    write(pic, "P3\n4 40\n255\n" ~ replicate("0 0 0 ", 4 * 40) ~ "\n");
    write(page, "1. Click ![icon](fldtk-markdown-view-marker.ppm) here.\n");
    scope (exit) { remove(pic); remove(page); }

    auto v = new MarkdownView(0, 0, 300, 200);
    v.load(page);
    auto marker = v.runs_.find!(r => r.text == "1.");
    auto text = v.runs_.find!(r => r.text == "Click ");
    assert(marker.length && text.length);
    assert(marker[0].y == text[0].y);
    assert(v.pics_.length == 1 && v.pics_[0].y + v.pics_[0].h == text[0].y);
}

unittest
{
    // headings(): every heading, nested ones too, with the place
    // topline(anchor) scrolls to.
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);
    auto v = new MarkdownView(0, 0, 300, 100);
    v.value("# Title\n\ntext\n\n## One *two*\n\n- ### In a list\n\n## One two\n");
    auto hs = v.headings();
    assert(hs.length == 4);
    assert(hs[0] == MarkdownHeading(1, "Title", "title", hs[0].y));
    assert(hs[1].level == 2 && hs[1].text == "One two" && hs[1].anchor == "one-two");
    assert(hs[2].level == 3 && hs[2].text == "In a list");
    assert(hs[3].anchor == "one-two-1");
    assert(hs[0].y < hs[1].y && hs[1].y < hs[2].y && hs[2].y < hs[3].y);
    v.topline(hs[1].anchor);
    assert(v.topline() > 0 && v.topline() <= hs[1].y); // at the end the page can't scroll further
}

/**
 * The size of the image in file `path`, from the start of the file,
 * without reading the image: for a PNG, GIF, BMP or JPEG file. False
 * for any other file, or one that can't be read.
 */
private bool imageFileSize(string path, out int w, out int h)
{
    import std.stdio : File;
    try
    {
        auto f = File(path, "rb");
        ubyte[26] head;
        auto got = f.rawRead(head[]);
        uint be16(const(ubyte)[] b) { return (b[0] << 8) | b[1]; }
        uint be32(const(ubyte)[] b) { return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]; }
        uint le16(const(ubyte)[] b) { return b[0] | (b[1] << 8); }
        int le32(const(ubyte)[] b) { return cast(int)(b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24)); }

        if (got.length >= 24 && got[0 .. 8] == [0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n']
            && got[12 .. 16] == "IHDR")
        {
            w = cast(int) be32(got[16 .. 20]);
            h = cast(int) be32(got[20 .. 24]);
        }
        else if (got.length >= 10 && (got[0 .. 6] == "GIF87a" || got[0 .. 6] == "GIF89a"))
        {
            w = le16(got[6 .. 8]);
            h = le16(got[8 .. 10]);
        }
        else if (got.length >= 26 && got[0 .. 2] == "BM")
        {
            if (le32(got[14 .. 18]) == 12)        // the old OS/2 header
            {
                w = le16(got[18 .. 20]);
                h = le16(got[20 .. 22]);
            }
            else
            {
                w = le32(got[18 .. 22]);
                h = le32(got[22 .. 26]);
                if (h < 0) h = -h;                // stored top-down
            }
        }
        else if (got.length >= 4 && got[0] == 0xFF && got[1] == 0xD8)
        {
            // JPEG: the segments up to the frame header (SOF0 to SOF15,
            // but not DHT C4, JPG C8 and DAC CC), which holds the size.
            ulong pos = 2;
            while (true)
            {
                ubyte[9] seg;
                f.seek(pos);
                auto m = f.rawRead(seg[0 .. 4]);
                if (m.length < 4 || m[0] != 0xFF) return false;
                ubyte marker = m[1];
                if (marker == 0xFF) { pos++; continue; }  // fill byte
                uint len = be16(m[2 .. 4]);
                if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC)
                {
                    auto sof = f.rawRead(seg[4 .. 9]);
                    if (sof.length < 5) return false;
                    h = cast(int) be16(sof[1 .. 3]);
                    w = cast(int) be16(sof[3 .. 5]);
                    break;
                }
                if (marker == 0xD9 || marker == 0xDA || len < 2) return false; // no frame header
                pos += 2 + len;
            }
        }
        else
            return false;
    }
    catch (Exception)
        return false;
    return w > 0 && h > 0;
}

unittest
{
    // imageFileSize() reads the size from the start of each kind of file.
    import std.file : write, remove, tempDir;
    import std.path : buildPath;
    auto file = buildPath(tempDir(), "fldtk-markdown-view-size.bin");
    scope (exit) { import std.file : exists; if (exists(file)) remove(file); }
    int w, h;

    write(file, cast(ubyte[]) [0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R',
        0, 0, 0x01, 0x9D, 0, 0, 0, 0xC1, 8, 2]);
    assert(imageFileSize(file, w, h) && w == 413 && h == 193);

    write(file, cast(ubyte[]) ['G', 'I', 'F', '8', '9', 'a', 0x2C, 0x01, 0x64, 0x00, 0, 0]);
    assert(imageFileSize(file, w, h) && w == 300 && h == 100);

    ubyte[30] bmp;
    bmp[0 .. 2] = cast(ubyte[]) "BM";
    bmp[14] = 40;
    bmp[18 .. 22] = [0x20, 0x03, 0, 0];               // 800
    bmp[22 .. 26] = [0x38, 0xFF, 0xFF, 0xFF];         // -200: top-down
    write(file, bmp[]);
    assert(imageFileSize(file, w, h) && w == 800 && h == 200);

    // A JPEG with an APP0 segment before its frame header.
    write(file, cast(ubyte[]) [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00,
        0xFF, 0xC2, 0x00, 0x11, 0x08, 0x02, 0x58, 0x03, 0x20, 0x03]);
    assert(imageFileSize(file, w, h) && w == 800 && h == 600);

    write(file, "P3\n1 1\n255\n0 0 0\n");             // PPM: no size this way
    assert(!imageFileSize(file, w, h));
    assert(!imageFileSize(file ~ ".none", w, h));
}

unittest
{
    // A PNG image is read when it is first drawn, not when the page is
    // laid out: the layout has its size from the file's start.
    import fl.png_image : writePng;
    import std.algorithm : canFind;
    import std.file : write, remove, tempDir;
    import std.path : buildPath;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto pic = buildPath(tempDir(), "fldtk-markdown-view-lazy.png");
    auto page = buildPath(tempDir(), "fldtk-markdown-view-lazy.md");
    assert(writePng(pic, new ubyte[](40 * 30 * 3), 40, 30) == 0);
    write(page, "Before ![a picture](fldtk-markdown-view-lazy.png) after, and\n"
        ~ "![missing](fldtk-markdown-view-lazy-none.png) not there.\n");
    scope (exit) { remove(pic); remove(page); }

    auto v = new MarkdownView(0, 0, 300, 200);
    v.load(page);
    assert(v.pics_.length == 1 && v.pics_[0].w == 40 && v.pics_[0].h == 30);
    assert(v.pics_[0].img.img is null);                // not read yet
    auto img = v.picImage(v.pics_[0]);
    assert(img !is null && img.w() == 40 && img.h() == 30);
    assert(!v.imageSizeChanged_);
    assert(v.runs_.canFind!(r => r.text == "[missing]")); // no file: the description

    // A file that only looks like a PNG: nothing to draw, so the frame
    // with the description shows.
    write(pic, cast(ubyte[]) [0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R',
        0, 0, 0, 40, 0, 0, 0, 30]);
    v.load(page);
    assert(v.pics_.length == 1 && v.picImage(v.pics_[0]) is null && v.pics_[0].img.failed);
}

unittest
{
    // The page's text knows where each of its characters was written.
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto v = new MarkdownView(0, 0, 400, 300);
    string src = "# Ti*t*le\n\nSome **bold** &amp; `co de`\nnext\n\n- one\n- [two](u.md)\n\n"
        ~ "| a | b |\n|---|---|\n| c | *d* |\n\n```\ncode\n```\n";
    v.value(src);
    v.selectAll();
    string page = v.selection();
    foreach (k, c; page)
    {
        int place = v.sourcePlace(cast(int) k);
        if (place < 0) continue;
        // Each character is the one written there; a space may stand for
        // a line break, & for &amp;.
        assert(src[place] == c || (c == ' ' && src[place] == '\n') || src[place] == '&',
            page[0 .. k + 1]);
        assert(v.pagePosition(place) == k || src[place] == '&');
    }
    import std.string : indexOf;
    auto b = page.indexOf("bold");
    assert(v.sourcePlace(cast(int) b) == src.indexOf("bold"));
    assert(v.pagePosition(cast(int) src.indexOf("two")) == page.indexOf("two"));
    // No places: the bullet, the markup. A code block's text has its own.
    assert(v.sourcePlace(cast(int) page.indexOf("\u2022")) == -1);
    auto cp = v.sourcePlace(cast(int) page.indexOf("code"));
    assert(cp >= 0 && src[cp .. cp + 4] == "code");
    assert(v.pagePosition(cast(int) src.indexOf("**")) == -1);
    assert(v.pagePosition(cast(int) src.indexOf("u.md")) == -1);
    // The soft break inside the paragraph shows as a space with its place.
    auto sp = page.indexOf(" next");
    assert(src[v.sourcePlace(cast(int) sp)] == '\n');
    assert(v.sourcePlace(-1) == -1 && v.sourcePlace(100000) == -1);

    // Wrapped: the space at the end of a line has the place of the space
    // it stands for.
    v.resize(0, 0, 90, 300);
    src = "alpha beta gamma delta epsilon zeta eta theta\n";
    v.value(src);
    v.selectAll();
    page = v.selection();
    assert(v.runs_.length > 1, "the paragraph should wrap");
    foreach (k, c; page)
    {
        int place = v.sourcePlace(cast(int) k);
        if (k == page.length - 1 && c == '\n') assert(place == -1); // the block's end
        else assert(place >= 0 && src[place] == c, page[0 .. k + 1]);
    }
}

unittest
{
    // The cursor of an editable view: it goes only into text of the
    // Markdown text, and the keys move it by character, line and page.
    import fl.enumerations : kHome = home, kEnd = end, kUp = up, kDown = down,
        kLeft = left, kRight = right;
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.eState_ = 0;
    }

    auto v = new MarkdownView(0, 0, 400, 300);
    string src = "# Head\n\nSome **bold** text\n\n- one\n- twö\n\n```\ncode\n```\n\nlast\n";
    v.value(src);
    v.editable(true);
    v.selectAll();
    string page = v.selection();
    v.clearSelection();

    bool press(int key, int state = 0)
    {
        fl.core.eventKeysym(key);
        fl.core.eState_ = state;
        return v.cursorKey(key);
    }
    char at() { return v.sourcePlace(v.insertPosition()) >= 0 ? src[v.sourcePlace(v.insertPosition())] : 0; }

    // It starts at the first text, and Left there stays.
    assert(v.insertPosition() == 0 && at() == 'H');
    assert(press(kLeft) && v.insertPosition() == 0);
    // Right goes through "Head" to its end, then to the next line's start.
    foreach (i; 0 .. 4) press(kRight);
    assert(v.insertPosition() == 4);
    press(kRight);
    assert(at() == 'S');
    // End and Home: the visual line, across the bold.
    press(kEnd);
    assert(v.insertPosition() == page.indexOf("text") + 4);
    press(kHome);
    assert(at() == 'S');
    // Down keeps the column; it skips the list marker: the cursor is in
    // the item's text.
    foreach (i; 0 .. 2) press(kRight);
    press(kDown);
    assert(v.insertPosition() >= page.indexOf("one") && v.insertPosition() <= page.indexOf("one") + 3);
    press(kHome);
    assert(at() == 'o');
    press(kLeft);  // back to the end of the paragraph above
    assert(v.insertPosition() == page.indexOf("text") + 4);
    // A two-byte character is one step.
    v.insertPosition(cast(int) page.indexOf("tw"));
    press(kRight);
    press(kRight);
    assert(v.insertPosition() == page.indexOf("ö"));
    press(kRight);
    assert(v.insertPosition() == page.indexOf("ö") + 2);
    // Into the code block, and on out of it to "last".
    press(kRight);
    assert(at() == 'c' && v.insertPosition() == page.indexOf("code"));
    v.insertPosition(cast(int) page.indexOf("code") + 4);
    press(kRight);
    assert(at() == 'l' && v.insertPosition() == page.indexOf("last"));
    // Ctrl+End, Ctrl+Home; Down on the last line goes to the end.
    press(kHome, stateCtrl);
    assert(v.insertPosition() == 0);
    press(kEnd, stateCtrl);
    assert(v.insertPosition() == page.indexOf("last") + 4);
    press(kUp);  // the code line, then the list
    assert(v.insertPosition() >= page.indexOf("code") && v.insertPosition() <= page.indexOf("code") + 4);
    press(kUp);
    assert(v.insertPosition() >= page.indexOf("tw") && v.insertPosition() <= page.indexOf("tw") + 4);
    // Shift selects; Left without it goes to the selection's start.
    v.insertPosition(cast(int) page.indexOf("bold"));
    foreach (i; 0 .. 4) press(kRight, stateShift);
    assert(v.selection() == "bold");
    press(kLeft);
    assert(!v.textSelected() && v.insertPosition() == page.indexOf("bold"));
    press(kEnd, stateShift);
    assert(v.selection() == "bold text");
    // insertPosition() moves off a place the cursor can't be.
    v.insertPosition(cast(int) page.indexOf("•"));
    assert(at() == 'o');
    // Not editable: the keys aren't the cursor's.
    v.editable(false);
    assert(v.editable() == false);
}

unittest
{
    // Typing in an editable view changes the Markdown text.
    import fl.enumerations : kLeft = left, kRight = right, kEnd = end, kHome = home,
        kBackSpace = backSpace, kDelete = deleteKey;
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.eState_ = 0;
    }

    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    buf.text("Some **bold** text\n");
    v.buffer(buf);
    v.editable(true);
    string page() { v.selectAll(); auto t = v.selection(); v.selFirst_ = v.selLast_ = v.cursor_; return t; }
    void key(int k, int state = 0)
    {
        fl.core.eventKeysym(k);
        fl.core.eState_ = state;
        if (!v.cursorKey(k)) v.editKey();
    }
    void put(int pos) { v.insertPosition(pos); }

    // Plain typing, at the start, the middle, after a bold word (bold).
    put(0);
    v.typeText("A ");
    assert(buf.text() == "A Some **bold** text\n", buf.text());
    put(cast(int) page().indexOf("bold") + 4);
    v.typeText("er");
    assert(buf.text() == "A Some **bolder** text\n", buf.text());
    assert(v.insertPosition() == page().indexOf("bolder") + 6);
    // Markdown characters are escaped, so they show as typed.
    v.typeText("*");
    assert(buf.text() == "A Some **bolder\\*** text\n", buf.text());
    assert(page().indexOf("bolder*") > 0);
    // Backspace takes the escape with the star; Delete the next character.
    key(kBackSpace);
    assert(buf.text() == "A Some **bolder** text\n", buf.text());
    put(cast(int) page().indexOf(" text"));
    key(kDelete);
    assert(buf.text() == "A Some **bolder**text\n", buf.text());
    // Typed after the bold word, a space is bold too.
    v.typeText(" ");
    assert(buf.text() == "A Some **bolder **text\n", buf.text());
    // Markup left around nothing goes.
    buf.text("A Some **bolder** text\n");
    int b = cast(int) page().indexOf("bolder");
    v.insertPosition(b);
    foreach (i; 0 .. 6) key(kRight, stateShift);
    assert(v.selection() == "bolder");
    key(kBackSpace);
    assert(buf.text() == "A Some  text\n", buf.text());
    // Undo and redo, each edit one step.
    key('z', stateCtrl);
    assert(buf.text() == "A Some **bolder** text\n", buf.text());
    assert(v.insertPosition() == page().indexOf("bolder") + 6);
    key('z', stateCtrl | stateShift);
    assert(buf.text() == "A Some  text\n", buf.text());

    // After a link the text goes outside it; at a line's start '#' is escaped.
    buf.text("[link](u.md)\n");
    put(4);
    v.typeText("s");
    assert(buf.text() == "[link](u.md)s\n", buf.text());
    put(0);
    v.typeText("#");
    assert(buf.text() == "\\#[link](u.md)s\n", buf.text());
    // In a code span nothing is escaped.
    buf.text("a `co de` b\n");
    put(cast(int) page().indexOf("de"));
    v.typeText("*");
    assert(buf.text() == "a `co *de` b\n", buf.text());

    // Backspace at a block's start joins it to the one before: a heading
    // with the paragraph after it, a list item with the item before.
    buf.text("# Head\n\nnext\n\n- one\n- two\n");
    put(cast(int) page().indexOf("next"));
    key(kBackSpace);
    assert(buf.text() == "# Headnext\n\n- one\n- two\n", buf.text());
    put(cast(int) page().indexOf("two"));
    key(kBackSpace);
    assert(buf.text() == "# Headnext\n\n- onetwo\n", buf.text());
    // Delete at a block's end joins the next one to it.
    put(cast(int) page().indexOf("Headnext") + 8);
    key(kDelete);
    assert(buf.text() == "# Headnextonetwo\n", buf.text());
    // Not across a code block.
    buf.text("a\n\n```\ncode\n```\n\nb\n");
    put(cast(int) page().indexOf("b"));
    key(kBackSpace);
    assert(buf.text() == "a\n\n```\ncode\n```\n\nb\n", buf.text());

    // A soft line break inside a paragraph is one character (a space).
    buf.text("one\ntwo\n");
    put(cast(int) page().indexOf("two"));
    key(kBackSpace);
    assert(buf.text() == "onetwo\n", buf.text());

    // An edit elsewhere in the buffer keeps the cursor at its text.
    buf.text("abc def\n");
    put(cast(int) page().indexOf("def"));
    buf.insert(0, "xx");
    assert(v.insertPosition() == page().indexOf("def"));

    // Without a buffer of its own the view makes one at the first edit.
    auto w = new MarkdownView(0, 0, 400, 300);
    w.value("hello\n");
    w.editable(true);
    w.insertPosition(5);
    w.typeText("!");
    assert(w.buffer() !is null && w.value() == "hello!\n", w.value());
}

unittest
{
    // Enter, Shift+Enter, and the cursor at places the page doesn't show.
    import fl.enumerations : kEnter = enter, kBackSpace = backSpace, kRight = right;
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.eState_ = 0;
    }

    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);
    string page() { v.selectAll(); auto t = v.selection(); v.selFirst_ = v.selLast_ = v.cursor_; return t; }
    void key(int k, int state = 0)
    {
        fl.core.eventKeysym(k);
        fl.core.eState_ = state;
        if (!v.cursorKey(k)) v.editKey();
    }
    void endOf(string word) { v.insertPosition(cast(int) (page().indexOf(word) + word.length)); }
    int cx0, top0, bottom0;

    // A space typed at a paragraph's end isn't shown, but the cursor is
    // after it, and the next character goes after the space.
    buf.text("Some text\n");
    endOf("text");
    v.typeText(" ");
    assert(v.caretAt(v.cursor_, cx0, top0, bottom0));
    assert(buf.text() == "Some text \n" && v.hiddenPlace_ == 10, buf.text());
    v.typeText("x");
    assert(buf.text() == "Some text x\n" && v.hiddenPlace_ == -1, buf.text());
    import std.string : lastIndexOf;
    assert(v.insertPosition() == page().lastIndexOf("x") + 1);

    // The same at the end of a line that wraps, and at a soft line break.
    buf.text("aaa bbb\nccc\n");
    endOf("aaa");
    v.typeText(" ");
    assert(buf.text() == "aaa  bbb\nccc\n" && v.hiddenPlace_ == 4, buf.text());
    v.typeText("x");
    assert(buf.text() == "aaa x bbb\nccc\n", buf.text());
    endOf("bbb");
    v.typeText(" ");
    assert(buf.text() == "aaa x bbb \nccc\n" && v.hiddenPlace_ == 10, buf.text());
    v.typeText("y");
    assert(buf.text() == "aaa x bbb y\nccc\n", buf.text());

    // Enter at the end: a new paragraph; typing fills it.
    buf.text("Some text x\n");
    endOf("text x");
    key(kEnter);
    assert(buf.text() == "Some text x\n\n\n", buf.text());
    assert(v.hiddenPlace_ == 13);
    int cx, top, bottom;
    assert(v.caretAt(v.cursor_, cx, top, bottom) && cx == v.textsize_);
    v.typeText("new");
    assert(buf.text() == "Some text x\n\nnew\n", buf.text());
    // Backspace at an empty paragraph's start joins it back.
    key(kEnter);
    key(kBackSpace);
    assert(buf.text() == "Some text x\n\nnew\n", buf.text());
    assert(v.hiddenPlace_ == -1 && v.insertPosition() == page().indexOf("new") + 3);

    // Enter in the middle splits the paragraph, and the bold around it.
    buf.text("one **bold word** two\n");
    endOf("bold");
    key(kEnter);
    assert(buf.text() == "one **bold**\n\n** word** two\n", buf.text());
    assert(v.insertPosition() == page().indexOf(" word"));

    // In a list: a new item; on an empty item, out of the list.
    buf.text("- one\n- two\n");
    endOf("one");
    key(kEnter);
    assert(buf.text() == "- one\n- \n- two\n", buf.text());
    v.typeText("half");
    assert(buf.text() == "- one\n- half\n- two\n", buf.text());
    buf.text("1. one\n");
    endOf("one");
    key(kEnter);
    assert(buf.text() == "1. one\n2. \n", buf.text());
    assert(v.hiddenPlace_ == 10);
    assert(v.caretAt(v.cursor_, cx, top, bottom) && cx == v.textsize_ + 2 * v.textsize_);
    key(kEnter);
    assert(buf.text() == "1. one\n\n\n", buf.text());
    v.typeText("after");
    assert(buf.text() == "1. one\n\nafter\n", buf.text());

    // In a quote: a new paragraph in the quote; on an empty one, out.
    buf.text("> quoted\n");
    endOf("quoted");
    key(kEnter);
    assert(buf.text() == "> quoted\n>\n> \n", buf.text());
    key(kEnter);
    assert(buf.text() == "> quoted\n>\n\n", buf.text());

    // A heading: Enter at its end starts a paragraph.
    buf.text("# Head\n");
    endOf("Head");
    key(kEnter);
    v.typeText("p");
    assert(buf.text() == "# Head\n\np\n", buf.text());

    // Shift+Enter: a line break in the paragraph.
    buf.text("> a b\n");
    endOf("a");
    key(kEnter, stateShift);
    assert(buf.text() == "> a\\\n>  b\n", buf.text());

    // Not in a table.
    buf.text("| a | b |\n|---|---|\n| c | d |\n");
    endOf("c");
    key(kEnter);
    assert(buf.text() == "| a | b |\n|---|---|\n| c | d |\n");

    // Ctrl+Enter: out of a code block, a table, or a nested list.
    buf.text("```\ncode\n```\n\nend\n");
    endOf("code");
    key(kEnter, stateCtrl);
    v.typeText("p");
    assert(buf.text() == "```\ncode\n```\n\np\n\nend\n", buf.text());
    buf.text("| a | b |\n|---|---|\n| c | d |\n");
    endOf("c");
    key(kEnter, stateCtrl);
    v.typeText("p");
    assert(buf.text() == "| a | b |\n|---|---|\n| c | d |\n\np\n", buf.text());
    buf.text("- a\n  - b\n");
    endOf("b");
    key(kEnter, stateCtrl);
    v.typeText("p");
    assert(buf.text() == "- a\n  - b\n\np\n", buf.text());

    // Right from a hidden place goes on to the next text.
    buf.text("a\n\nb\n");
    endOf("a");
    v.typeText(" ");
    key(kRight);
    assert(v.hiddenPlace_ == -1);
}

unittest
{
    // insertPlace(): the cursor's place in the Markdown text, both ways.
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto v = new MarkdownView(0, 0, 400, 300);
    string src = "Some **bold** [link](u.md) text\n\n```\ncode\n```\n\nend\n";
    v.value(src);
    v.editable(true);
    v.selectAll();
    string page = v.selection();
    v.clearSelection();

    v.insertPlace(cast(int) src.indexOf("old"));
    assert(v.insertPosition() == page.indexOf("old"));
    assert(v.insertPlace() == src.indexOf("old"));
    // On markup or an address: after the last character shown before it.
    v.insertPlace(cast(int) src.indexOf("u.md"));
    assert(v.insertPosition() == page.indexOf("link") + 4);
    v.insertPlace(cast(int) src.indexOf("** ["));
    assert(v.insertPosition() == page.indexOf("bold") + 4);
    // In a code block: at the same code.
    v.insertPlace(cast(int) src.indexOf("code"));
    assert(v.insertPosition() == page.indexOf("code"));
    v.insertPlace(cast(int) src.indexOf("end"));
    assert(v.insertPosition() == page.indexOf("end"));
}

unittest
{
    // Ctrl+Left, Ctrl+Right, Ctrl+Backspace, Ctrl+Delete; the selection's
    // places.
    import fl.enumerations : kLeft = left, kRight = right, kBackSpace = backSpace, kDelete = deleteKey;
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.eState_ = 0;
    }

    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);
    string page() { v.selectAll(); auto t = v.selection(); v.selFirst_ = v.selLast_ = v.cursor_; return t; }
    void key(int k, int state = 0)
    {
        fl.core.eventKeysym(k);
        fl.core.eState_ = state;
        if (!v.cursorKey(k)) v.editKey();
    }

    buf.text("one **two**, three\n\nfour\n");
    v.insertPosition(0);
    key(kRight, stateCtrl);
    assert(v.insertPosition() == page().indexOf("two"));
    key(kRight, stateCtrl);
    assert(v.insertPosition() == page().indexOf("three"));
    key(kRight, stateCtrl);    // across the block's end
    assert(v.insertPosition() == page().indexOf("four"));
    key(kLeft, stateCtrl);
    assert(v.insertPosition() == page().indexOf("three"));
    v.insertPosition(cast(int) page().indexOf("hree"));
    key(kLeft, stateCtrl);     // the start of the word it is in
    assert(v.insertPosition() == page().indexOf("three"));
    key(kRight, stateCtrl | stateShift); // up to the next word, in the next paragraph
    assert(v.selection() == "three\n\n", v.selection());

    // The selection's places: inside the markup.
    v.insertPosition(cast(int) page().indexOf("two"));
    key(kRight, stateCtrl | stateShift);
    assert(v.selection() == "two, ");
    int a, b;
    assert(v.selectionPlaces(a, b) && buf.text()[a .. b] == "two**, ");
    assert(v.selectPlaces(cast(int) buf.text().indexOf("two"), cast(int) buf.text().indexOf("**,")));
    assert(v.selection() == "two");
    v.clearSelection();

    // Ctrl+Backspace deletes to the word's start; markup left empty goes.
    v.insertPosition(cast(int) page().indexOf("two") + 3);
    key(kBackSpace, stateCtrl);
    assert(buf.text() == "one , three\n\nfour\n", buf.text());
    // Ctrl+Delete deletes to the next word's start.
    v.insertPosition(0);
    key(kDelete, stateCtrl);
    assert(buf.text() == "three\n\nfour\n", buf.text());
}

unittest
{
    // insertPlace() next to markup: typing goes exactly there, after the
    // closing marks of a bold word, not into the bold.
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    buf.text("a **bold** b\n");
    v.buffer(buf);
    v.editable(true);
    v.insertPlace(cast(int) buf.text().indexOf(" b"));
    assert(v.hiddenPlace_ >= 0);
    int cx, top, bottom, cx2, top2, bottom2;
    assert(v.caretAt(v.cursor_, cx, top, bottom) && v.shownCaret(v.cursor_, cx2, top2, bottom2) && cx == cx2);
    v.typeText("x");
    assert(buf.text() == "a **bold**x b\n", buf.text());
    // Inside the bold, nothing changes.
    v.insertPlace(cast(int) buf.text().indexOf("old"));
    assert(v.hiddenPlace_ < 0);
}

unittest
{
    // pasteText(): text shown as it is; line breaks as Enter makes them.
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);

    buf.text("ab\n");
    v.insertPosition(1);
    v.pasteText("x*y*z");
    assert(buf.text() == "ax\\*y\\*zb\n", buf.text());
    // Lines become paragraphs; empty lines and indentation go.
    buf.text("ab\n");
    v.insertPosition(1);
    v.pasteText("one\r\n\r\n    two\nthree");
    assert(buf.text() == "aone\n\ntwo\n\nthreeb\n", buf.text());
    // One undo step.
    buf.undo();
    assert(buf.text() == "ab\n", buf.text());
    // In a list, list items; markup at a line's start is escaped.
    buf.text("- **ab**\n");
    v.insertPlace(5);
    v.pasteText("x\n# y\n1. z");
    assert(buf.text() == "- **ax**\n- **\\# y**\n- **1\\. zb**\n", buf.text());
    // In place of the selection.
    buf.text("one two\n");
    v.selectPlaces(4, 7);
    v.pasteText("2");
    assert(buf.text() == "one 2\n", buf.text());
    // In a code span the lines are joined.
    buf.text("a `cd` e\n");
    v.insertPlace(cast(int) buf.text().indexOf("d"));
    v.pasteText("x\ny");
    assert(buf.text() == "a `cx yd` e\n", buf.text());
}

unittest
{
    // Overwrite mode: a typed character replaces the one after the
    // cursor, not past the paragraph's end; Insert switches it.
    import fl.enumerations : kInsert = insert;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.eState_ = 0;
    }
    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);
    buf.text("abc **de**\n\nnext\n");
    assert(v.insertMode());
    fl.core.eventKeysym(kInsert);
    fl.core.eState_ = 0;
    assert(v.editKey() && !v.insertMode());
    v.insertPosition(1);
    v.typeText("X");
    assert(buf.text() == "aXc **de**\n\nnext\n", buf.text());
    v.insertPlace(6);                 // before "d", in the bold
    v.typeText("Y");
    assert(buf.text() == "aXc **Ye**\n\nnext\n", buf.text());
    v.typeText("Z");                  // the last character of the paragraph
    assert(buf.text() == "aXc **YZ**\n\nnext\n", buf.text());
    v.typeText("!");                  // at its end: inserted
    assert(buf.text() == "aXc **YZ!**\n\nnext\n", buf.text());
    v.insertMode(true);
    v.insertPosition(0);
    v.typeText("_");
    assert(buf.text() == "\\_aXc **YZ!**\n\nnext\n", buf.text());
}

unittest
{
    // Inline code has a colour of its own; inside a link, the link's.
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);
    auto v = new MarkdownView(0, 0, 400, 300);
    v.value("a `code` b [`linked`](x)\n");
    Color codeColor = 0, linkedColor = 0, textColor = 0;
    foreach (ref r; v.runs_)
    {
        if (r.text == "code") codeColor = r.color;
        if (r.text == "linked") linkedColor = r.color;
        if (r.text == "a") textColor = r.color;
    }
    assert(codeColor == v.codecolor_ && codeColor != textColor);
    assert(linkedColor == v.linkcolor_);
}

unittest
{
    // Enter on an empty item of a nested list: an item of the list
    // around it.
    import std.string : indexOf;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);
    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);

    buf.text("- a\n  - b\n");
    v.insertPlace(cast(int) buf.text().indexOf("b") + 1);
    v.newBlock(false);
    assert(buf.text() == "- a\n  - b\n  - \n", buf.text());
    v.newBlock(false);
    assert(buf.text() == "- a\n  - b\n- \n", buf.text());
    v.typeText("c");
    assert(buf.text() == "- a\n  - b\n- c\n", buf.text());

    // Numbered, with text of the outer item between: the next number.
    buf.text("1. a\n   more\n   - b\n");
    v.insertPlace(cast(int) buf.text().indexOf("b") + 1);
    v.newBlock(false);
    v.newBlock(false);
    assert(buf.text() == "1. a\n   more\n   - b\n2. \n", buf.text());
    // Out of the outer list too: a paragraph.
    v.newBlock(false);
    assert(buf.text() == "1. a\n   more\n   - b\n\n\n", buf.text());
}

unittest
{
    // Typing in a code block: as typed, Enter a new line after the same
    // markers, Backspace and Delete join lines; an empty line can have
    // the cursor.
    import std.string : indexOf;
    import fl.enumerations : kLeft = left, kRight = right, kDown = down;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.eState_ = 0;
    }
    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);

    // The empty block Ctrl+Shift+K inserts: the cursor goes on its line.
    buf.text("text\n\n```D\n\n```\n");
    v.insertPlace(11);
    assert(v.hiddenPlace_ < 0 && v.insertPlace() == 11);
    v.typeText("x*_");
    assert(buf.text() == "text\n\n```D\nx*_\n```\n", buf.text());
    v.newBlock(false);
    v.typeText("y");
    assert(buf.text() == "text\n\n```D\nx*_\ny\n```\n", buf.text());
    v.newBlock(false);                // an empty last line
    assert(buf.text() == "text\n\n```D\nx*_\ny\n\n```\n", buf.text());
    v.deleteChar(false);              // joined again
    assert(buf.text() == "text\n\n```D\nx*_\ny\n```\n", buf.text());
    v.insertPlace(cast(int) buf.text().indexOf("y"));
    v.deleteChar(false);              // at a line's start: joins it to the one before
    assert(buf.text() == "text\n\n```D\nx*_y\n```\n", buf.text());
    v.deleteChar(false);              // one character, no escape taken along
    assert(buf.text() == "text\n\n```D\nx*y\n```\n", buf.text());
    // Not into the block before: at the first line's start, nothing.
    v.insertPlace(cast(int) buf.text().indexOf("x*"));
    v.deleteChar(false);
    assert(buf.text() == "text\n\n```D\nx*y\n```\n", buf.text());

    // In a quote: a new line keeps the quote's marker; joining takes it
    // away.
    buf.text("> ```\n> ab\n> ```\n");
    v.insertPlace(cast(int) buf.text().indexOf("b"));
    v.newBlock(false);
    assert(buf.text() == "> ```\n> a\n> b\n> ```\n", buf.text());
    v.deleteChar(false);
    assert(buf.text() == "> ```\n> ab\n> ```\n", buf.text());

    // The arrow keys reach an empty line.
    buf.text("```\na\n\nb\n```\n");
    v.insertPlace(cast(int) buf.text().indexOf("a") + 1);
    fl.core.eState_ = 0;
    v.cursorKey(kRight);
    assert(v.insertPlace() == buf.text().indexOf("\n\nb") + 1, "right");
    v.typeText("z");
    assert(buf.text() == "```\na\nz\nb\n```\n", buf.text());

    // Paste in code: as it is.
    buf.text("```\n\n```\n");
    v.insertPlace(4);
    v.pasteText("  if (a)\n    b();");
    assert(buf.text() == "```\n  if (a)\n    b();\n```\n", buf.text());
}

unittest
{
    // Table cells on the page: the cursor goes into empty ones too, by
    // the arrow keys and the mouse, and typing fills them; deleting
    // never joins rows or cells.
    import fl.enumerations : kBackSpace = backSpace, kDelete = deleteKey, kRight = right,
        kLeft = left, kDown = down;
    import std.algorithm : count, startsWith;
    FlGroup.current(null);
    scope (exit)
    {
        FlGroup.current(null);
        fl.core.eState_ = 0;
    }

    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);
    void key(int k, int state = 0)
    {
        fl.core.eventKeysym(k);
        fl.core.eState_ = state;
        if (!v.cursorKey(k)) v.editKey();
    }

    enum table = "| A |  |\n|---|---|\n|  | d |\n";
    buf.text(table);
    // From the end of "A", Right goes into the empty header cell.
    v.insertPlace(3);
    key(kRight);
    assert(v.insertPlace() == 6);
    v.typeText("B");
    assert(buf.text() == "| A | B |\n|---|---|\n|  | d |\n", buf.text());
    // Left from before "d": into the empty first cell of its row.
    buf.text(table);
    v.insertPlace(24);   // before "d"
    key(kLeft);
    assert(v.insertPlace() == 21);
    v.typeText("c|");
    assert(buf.text() == "| A |  |\n|---|---|\n| c\\| | d |\n", buf.text());

    // Backspace at a cell's start, Delete at a row's end: nothing.
    buf.text(table);
    v.insertPlace(24);
    key(kBackSpace);
    key(kLeft);
    key(kBackSpace);
    assert(buf.text() == table, buf.text());
    v.insertPlace(25);   // after "d"
    key(kDelete);
    assert(buf.text() == table, buf.text());

    // A selection over two rows takes their text, not the rows apart.
    buf.text("| A | B |\n|---|---|\n| c | d |\n");
    v.insertPlace(7);    // before "B"
    key(kDown, fl.enumerations.stateShift);
    v.deleteChar(false);
    assert(buf.text().startsWith("| A |"), buf.text());
    assert(buf.text().count('\n') == 3, buf.text());

    // The mouse: the empty cell's run is where a click puts the cursor.
    buf.text(table);
    int line, column;
    bool clicked;
    foreach (ref r; v.runs_)
        if (r.text.length == 0 && r.place == 6)
        {
            clicked = true;
            Boxtype bt = v.box() ? v.box() : Boxtype.downBox;
            int mx = v.x() + boxDx(bt) + r.x + 2, my = v.y() + boxDy(bt) + r.y - 2;
            assert(v.tableCellAt(mx, my, line, column) && line == 0 && column == 1);
            assert(v.caretPlace(v.posAt(r.x + 2, r.y - 2, true)) == 6);
        }
    assert(clicked);
}

unittest
{
    // In a link's text, at its end: typing goes on in the link, and
    // Backspace takes its characters; in a link of no text, Backspace
    // takes the link.
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);
    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);

    buf.text("Go to [](url)here\n");
    v.insertPlace(7);
    assert(v.hiddenPlace_ == 7);
    v.typeText("ab");
    assert(buf.text() == "Go to [ab](url)here\n", buf.text());
    v.deleteChar(false);
    assert(buf.text() == "Go to [a](url)here\n", buf.text());
    v.typeText("x");
    assert(buf.text() == "Go to [ax](url)here\n", buf.text());
    v.deleteChar(false);
    v.deleteChar(false);
    assert(buf.text() == "Go to here\n", buf.text());

    buf.text("One\n\n[](url)\n\nTwo\n");
    v.insertPlace(6);
    v.deleteChar(false);
    assert(buf.text() == "One\n\n\n\nTwo\n", buf.text());

    // An image's description, selected on the page, typed over; emptied
    // by Backspace, and then the image by one more.
    buf.text("A ![figure]() b\n");
    assert(v.selectPlaces(4, 10));
    v.typeText("p");
    assert(buf.text() == "A ![p]() b\n", buf.text());
    v.typeText("q");
    assert(buf.text() == "A ![pq]() b\n", buf.text());
    v.deleteChar(false);
    v.deleteChar(false);
    assert(buf.text() == "A ![]() b\n", buf.text());
    v.typeText("x");
    assert(buf.text() == "A ![x]() b\n", buf.text());
    v.deleteChar(false);
    v.deleteChar(false);
    assert(buf.text() == "A  b\n", buf.text());

    // Clicked at a link's end, typing goes after it, as before.
    buf.text("[link](u.md)\n");
    v.moveCursor(4, false);
    v.typeText("s");
    v.typeText("t");
    assert(buf.text() == "[link](u.md)st\n", buf.text());
}

unittest
{
    // After an edit, laying out only the changed blocks gives the page
    // a whole layout gives: edits of every kind, all over a document
    // with each kind of block, checked one by one.
    import std.conv : to;
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);
    auto v = new MarkdownView(0, 0, 400, 300);
    auto buf = new TextBuffer();
    v.buffer(buf);
    v.editable(true);

    string part = "# Title\n\nSome *text* with a [link](a.md) and [ref][r] and `code`.\n\n"
        ~ "- one\n- two\n  - nested\n\n1. first\n2. second\n\n> quoted\n> text\n\n"
        ~ "```D\nint x = 1;\n\nvoid f() {}\n```\n\n| A | B |\n|---|---|\n| 1 |  |\n| x | y |\n\n"
        ~ "---\n\n## Title\n\n![pic](none.png)\n\n- \n\n";
    string text;
    foreach (k; 0 .. 4) text ~= part;
    text ~= "[r]: r.md\n";
    buf.text(text);

    // The same text laid out whole, by another view.
    auto w = new MarkdownView(0, 0, 400, 300);
    auto wbuf = new TextBuffer();
    w.buffer(wbuf);
    w.editable(true);
    void check(string what)
    {
        wbuf.text(buf.text());
        w.relayout(true);
        assert(v.plain_ == w.plain_, what ~ ": text");
        assert(v.plainAt_ == w.plainAt_, what ~ ": places");
        assert(v.runs_ == w.runs_, what ~ ": runs");
        assert(v.fills_ == w.fills_, what ~ ": fills");
        assert(v.pics_.length == w.pics_.length, what ~ ": pictures");
        foreach (k, p; v.pics_)
        {
            auto q = w.pics_[k];
            assert(p.x == q.x && p.y == q.y && p.w == q.w && p.h == q.h && p.link == q.link
                && p.text == q.text && p.img.path == q.img.path, what ~ ": picture");
        }
        assert(v.linkUrls_ == w.linkUrls_, what ~ ": links");
        assert(v.lineMarks_ == w.lineMarks_, what ~ ": line marks");
        assert(v.tableCells_ == w.tableCells_, what ~ ": table cells");
        assert(v.emptyItems_ == w.emptyItems_, what ~ ": empty items");
        assert(v.anchors_ == w.anchors_, what ~ ": anchors");
        assert(v.codeAt_ == w.codeAt_, what ~ ": code");
        assert(v.size_ == w.size_ && v.hsize_ == w.hsize_, what ~ ": size");
    }

    static immutable string[] inserts = ["x", "\n", "\n\n", "# ", "- ", "| ", "`", "```\n", "[r]: s.md\n",
        "> ", "a very long line of words that wraps around the page more than once, surely ",
        "1. ", "**", "---\n"];
    uint seed = 12345;
    uint next(uint n) { seed = seed * 1103515245 + 12345; return (seed >> 8) % n; }
    foreach (step; 0 .. 120)
    {
        int len = buf.length();
        int pos = len ? next(len) : 0;
        string what;
        if (next(3) == 0 && len > 2)
        {
            int n = 1 + next(len - pos < 8 ? len - pos : 8);
            buf.remove(pos, pos + n);
            what = "delete " ~ to!string(n) ~ " at " ~ to!string(pos);
        }
        else
        {
            string ins = inserts[next(cast(uint) inserts.length)];
            buf.insert(pos, ins);
            what = "insert " ~ to!string(ins.length) ~ " at " ~ to!string(pos);
        }
        check("step " ~ to!string(step) ~ ", " ~ what);
    }
    assert(v.copied_ > 120 * 20, "blocks copied: " ~ to!string(v.copied_));
}

unittest
{
    // Text measured at another scale than the view is drawn at is
    // measured again, even when the width stays the same.
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);
    auto v = new MarkdownView(0, 0, 400, 300);
    v.value("Some `code` in text.\n");
    assert(v.measureScale_ == fl.core.currentScale());
    v.measureScale_ = fl.core.currentScale() * 1.5f; // as if laid out at 150%
    v.runs_ = null;
    v.relayout(false);
    assert(v.measureScale_ == fl.core.currentScale() && v.runs_.length);
}
