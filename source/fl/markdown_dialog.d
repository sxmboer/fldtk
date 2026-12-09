/*
 * MarkdownDialog: a window for reading Markdown documents, such as a
 * program's README or its help pages.
 *
 * A toolbar (the contents button, Back and Forward, smaller and larger
 * text, Reload, a find field) over the contents bar and a
 * `fl.markdown_view.MarkdownView`. The contents bar lists the page's
 * headings, nested by level, down to `contentsLevel()`; clicking one
 * scrolls to it, and the heading of the part on show stays selected as
 * the page scrolls. The contents button opens and closes the bar, and
 * the border between the bar and the page can be dragged.
 * `contents(false)` leaves the bar and its button out. Clicking a link to another
 * `.md` file opens it in the same window; Back and Forward go through
 * the pages visited, each at the scroll position it was left at. The
 * window's title is the page's title (`MarkdownView.title()`).
 *
 * Besides the toolbar's buttons: Alt+Left and Alt+Right, or the mouse's
 * back and forward side buttons, go back and forward; F5 reads the page
 * again from its file, at the same scroll position, so edits to the
 * file and its images show; Ctrl with the mouse wheel makes the text
 * larger or smaller (`fl.browser_window`).
 *
 * ---
 * auto d = new MarkdownDialog();
 * d.load("README.md");
 * d.show();
 * ---
 */
module fl.markdown_dialog;

import fl.browser_window : BrowserWindow;
import fl.group : FlGroup;
import fl.button : Button;
import fl.input : Input;
import fl.box : Box;
import fl.markdown_view : MarkdownView, MarkdownHeading;
import fl.tile : Tile;
import fl.tree : Tree;
import fl.tree_item : TreeItem;
import fl.tree_prefs : TreePrefs, TreeConnector, TreeSelect;
import fl.enumerations;
import fl.core;
import fl.draw;

class MarkdownDialog
{
    private struct Page
    {
        string file;
        int line;
    }

    private Page[] history_;     // history_[index_] is the page on show
    private int index_ = -1;
    private int findPos_;

    private BrowserWindow window_;
    private Button contentsButton_, back_, forward_, smaller_, larger_, reload_;
    private Box spacer_;
    private Input find_;
    private Tile tile_;
    private ContentsTree tree_;
    private MarkdownView view_;

    // The contents bar.
    private bool contents_ = true;     // part of the dialog (contents())
    private bool contentsOpen_ = true; // opened with the contents button
    private int contentsW_ = 220;      // its width, kept while closed
    private int contentsLevel_ = 3;
    private ContentsItem[] entries_;   // the bar's items, in the page's order
    private string listed_;            // the text the bar lists
    private int listedLevel_;
    private ContentsItem clicked_;     // the item last clicked, while the page stays put
    private int clickedTop_;

    /// The smallest and largest text size the toolbar's buttons set.
    enum Fontsize minTextSize = 8, maxTextSize = 32;

    // The narrowest the contents bar and the page can be dragged.
    private enum minContentsW = 80, minPageW = 150;

    this()
    {
        auto prevCurrent = FlGroup.current();
        FlGroup.current(null);

        window_ = new BrowserWindow(960, 600, "Markdown");
        window_.onHistory = (step) { go(step); };
        window_.onZoom = (step) { textsize(cast(Fontsize)(view_.textsize() + 2 * step)); };

        auto toolbar = new FlGroup(10, 10, 940, 25);

        contentsButton_ = new ContentsButton(10, 10, 25, 25);
        contentsButton_.tooltip("Show or hide the contents: the page's headings.");
        contentsButton_.labelcolor(cast(Color) 2);
        contentsButton_.callback((w) { openContents(!contentsOpen_); });

        back_ = new Button(45, 10, 25, 25, "@<-");
        back_.tooltip("Show the previous page (Alt+Left, or the mouse's back button).");
        back_.shortcut(stateAlt | left);
        back_.labelcolor(cast(Color) 2);
        back_.callback((w) { go(-1); });

        forward_ = new Button(80, 10, 25, 25, "@->");
        forward_.tooltip("Show the next page (Alt+Right, or the mouse's forward button).");
        forward_.shortcut(stateAlt | right);
        forward_.labelcolor(cast(Color) 2);
        forward_.callback((w) { go(1); });

        smaller_ = new Button(115, 10, 25, 25, "F");
        smaller_.tooltip("Make the text smaller (Ctrl+wheel down).");
        smaller_.labelfont(helveticaBold);
        smaller_.labelsize(10);
        smaller_.callback((w) { textsize(cast(Fontsize)(view_.textsize() - 2)); });

        larger_ = new Button(150, 10, 25, 25, "F");
        larger_.tooltip("Make the text larger (Ctrl+wheel up).");
        larger_.labelfont(helveticaBold);
        larger_.labelsize(16);
        larger_.callback((w) { textsize(cast(Fontsize)(view_.textsize() + 2)); });

        reload_ = new Button(185, 10, 25, 25, "@reload");
        reload_.tooltip("Read the page again from its file (F5).");
        reload_.shortcut(f + 5);
        reload_.labelcolor(cast(Color) 2);
        reload_.callback((w) { reload(); });

        auto findGroup = new FlGroup(779, 10, 171, 25);
        findGroup.box(Boxtype.downBox);
        findGroup.color(background2Color);
        find_ = new Input(804, 12, 143, 21, "@search");
        find_.tooltip("Find text in the page. Enter finds the next match.");
        find_.box(Boxtype.flatBox);
        find_.labelsize(13);
        find_.callback((w) { findNext(); });
        find_.when(whenEnterKeyAlways);
        findGroup.end();

        spacer_ = new Box(220, 10, 550, 25);
        toolbar.resizable(spacer_);
        toolbar.end();

        tile_ = new Tile(10, 45, 940, 545);
        tree_ = new ContentsTree(10, 45, contentsW_, 545);
        tree_.callback((w) { contentsClicked(); });
        view_ = new MarkdownView(10 + contentsW_, 45, 940 - contentsW_, 545);
        view_.callback((w) { viewChanged(); });
        tile_.end();
        tile_.resizable(view_);
        tile_.sizeRange(tree_, minContentsW, 50);
        tile_.sizeRange(view_, minPageW, 50);
        window_.resizable(tile_);

        window_.sizeRange(260, 150);
        window_.end();

        back_.deactivate();
        forward_.deactivate();

        FlGroup.current(prevCurrent);
    }

    /// Shows the Markdown file `f` (see `MarkdownView.load()`), as a new
    /// page in the history. Returns 0, or -1 if it can't be read.
    int load(string f)
    {
        view_.setChanged();
        int ret = view_.load(f);
        window_.label(view_.title());
        return ret;
    }

    /// Reads the page on show again from its file and shows it at the
    /// same scroll position, with its images read again too. The page
    /// keeps its place in the history. Does nothing when the text is not
    /// from a file.
    void reload()
    {
        string file = view_.filename();
        if (file is null) return;
        int line = view_.topline();
        view_.load(file);
        view_.topline(line);
        window_.label(view_.title());
    }

    /// Shows the Markdown text `md`. Text not from a file has no place
    /// in the history: Back and Forward are switched off.
    void value(string md)
    {
        view_.setChanged();
        view_.value(md);
        window_.label(view_.title());
    }

    /// The Markdown text on show.
    string value() const => view_.value();

    /// The text size (see `MarkdownView.textsize()`), kept between
    /// `minTextSize` and `maxTextSize`.
    Fontsize textsize() => view_.textsize();

    /// ditto
    void textsize(Fontsize s)
    {
        if (s < minTextSize) s = minTextSize;
        if (s > maxTextSize) s = maxTextSize;
        view_.textsize(s);
        if (s <= minTextSize) smaller_.deactivate(); else smaller_.activate();
        if (s >= maxTextSize) larger_.deactivate(); else larger_.activate();
    }

    /// The view, for settings this dialog doesn't forward.
    MarkdownView view() => view_;

    /**
     * Whether the dialog has the contents bar, with its button in the
     * toolbar (the default). `false` leaves both out, and the page takes
     * the whole width.
     */
    bool contents() const => contents_;

    /// ditto
    void contents(bool on)
    {
        if (on == contents_) return;
        contents_ = on;
        int shift = on ? 35 : -35;
        foreach (b; [back_, forward_, smaller_, larger_, reload_])
            b.position(b.x() + shift, b.y());
        spacer_.resize(spacer_.x() + shift, spacer_.y(), spacer_.w() - shift, spacer_.h());
        if (on) contentsButton_.show(); else contentsButton_.hide();
        window_.redraw();
        placeContents();
        updateContents();
    }

    /// The deepest heading level the contents bar lists: 3 (the default)
    /// lists the headings of levels 1, 2 and 3. Kept between 1 and 6.
    int contentsLevel() const => contentsLevel_;

    /// ditto
    void contentsLevel(int level)
    {
        contentsLevel_ = level < 1 ? 1 : level > 6 ? 6 : level;
        updateContents();
    }

    void show() => window_.show();       /// The window's own.
    void hide() => window_.hide();       /// ditto
    bool shown() => window_.shown();     /// ditto
    bool visible() => window_.visible(); /// ditto
    void resize(int x, int y, int w, int h) => window_.resize(x, y, w, h); /// ditto
    void position(int x, int y) => window_.position(x, y); /// ditto
    int x() => window_.x(); /// ditto
    int y() => window_.y(); /// ditto
    int w() => window_.w(); /// ditto
    int h() => window_.h(); /// ditto

    // Back (-1) or Forward (1) through the history.
    private void go(int step)
    {
        int i = index_ + step;
        if (i < 0 || i >= cast(int) history_.length) return;
        index_ = i;
        auto p = history_[index_];
        if (view_.filename() != p.file) view_.load(p.file);
        view_.topline(p.line);
        window_.label(view_.title());
        updateButtons();
    }

    private void updateButtons()
    {
        if (index_ > 0) back_.activate(); else back_.deactivate();
        if (index_ >= 0 && index_ < cast(int) history_.length - 1) forward_.activate();
        else forward_.deactivate();
    }

    // Opens or closes the contents bar.
    private void openContents(bool open)
    {
        contentsOpen_ = open;
        placeContents();
    }

    // Puts the contents bar in the tile, or takes it out, as contents()
    // and the contents button say.
    private void placeContents()
    {
        bool show = contents_ && contentsOpen_;
        bool shown = tile_.find(tree_) < tile_.children();
        if (show == shown) return;
        int X = tile_.x(), Y = tile_.y(), W = tile_.w(), H = tile_.h();
        if (show)
        {
            int cw = contentsW_;
            if (cw > W - minPageW) cw = W - minPageW;
            if (cw < minContentsW) cw = minContentsW;
            tile_.insert(tree_, 0);
            tile_.sizeRange(tree_, minContentsW, 50);
            tree_.resize(X, Y, cw, H);
            view_.resize(X + cw, Y, W - cw, H);
        }
        else
        {
            contentsW_ = tree_.w();
            tile_.remove(tree_);
            view_.resize(X, Y, W, H);
        }
        tile_.initSizes();
        tile_.redraw();
    }

    // The bar lists the page's headings, and selects the one of the part
    // on show: the last one at or above the top of the view (the one
    // last clicked, while the page stays where that put it).
    private void updateContents()
    {
        auto hs = view_.headings();
        if (view_.value() !is listed_ || contentsLevel_ != listedLevel_)
            listContents(hs);

        ContentsItem current;
        if (clicked_ !is null && (clickedTop_ == int.min || view_.topline() == clickedTop_))
            current = clicked_;
        else
        {
            clicked_ = null;
            int top = view_.topline() + view_.textsize();
            size_t k;
            foreach (h; hs)
            {
                if (h.level > contentsLevel_) continue;
                if (k >= entries_.length) break;
                if (h.y <= top) current = entries_[k];
                k++;
            }
        }
        if (current is null) tree_.deselectAll(null, false);
        else if (!current.isSelected() || tree_.selectedItems().length != 1)
        {
            tree_.selectOnly(current, false);
            if (current.visibleR()) tree_.showItem(current);
        }
    }

    // Fills the bar with headings `hs`, nested by level.
    private void listContents(MarkdownHeading[] hs)
    {
        listed_ = view_.value();
        listedLevel_ = contentsLevel_;
        clicked_ = null;
        entries_ = null;
        tree_.clearChildren(tree_.root());
        TreeItem[7] parents;           // the last item of each level
        foreach (h; hs)
        {
            if (h.level > contentsLevel_) continue;
            TreeItem parent = tree_.root();
            foreach_reverse (l; 1 .. h.level)
                if (parents[l] !is null)
                {
                    parent = parents[l];
                    break;
                }
            auto item = new ContentsItem(tree_, h.anchor);
            item.label(h.text);
            parent.add(tree_.prefs(), h.text, item);
            parents[h.level] = item;
            parents[h.level + 1 .. $] = null;
            entries_ ~= item;
        }
        tree_.vposition(0);
        tree_.calcTree();
        tree_.redraw();
    }

    // A click (or the keyboard) chose an item in the bar: the page
    // scrolls to its heading.
    private void contentsClicked()
    {
        auto reason = tree_.callbackReason();
        if (reason != CallbackReason.selected && reason != CallbackReason.reselected) return;
        auto item = cast(ContentsItem) tree_.callbackItem();
        if (item is null) return;
        clicked_ = item;
        clickedTop_ = int.min;         // not known until the view has scrolled
        view_.topline(item.anchor);
        clickedTop_ = view_.topline();
        updateContents();
    }

    private void findNext()
    {
        int at = view_.find(find_.value(), findPos_);
        findPos_ = at >= 0 ? at + 1 : 0;
    }

    // The view calls back whenever its scroll position is set, with
    // changed() set when a new page was loaded: a new page starts a new
    // history entry (dropping the pages ahead of it); a scroll updates
    // the entry's position.
    private void viewChanged()
    {
        updateContents();
        if (view_.filename() is null)
        {
            history_ = null;
            index_ = -1;
            updateButtons();
            return;
        }
        if (view_.changed() || index_ < 0)
        {
            findPos_ = 0;
            index_++;
            if (index_ < cast(int) history_.length) history_ = history_[0 .. index_];
            history_ ~= Page(view_.filename(), view_.topline());
            window_.label(view_.title());
            updateButtons();
        }
        else
            history_[index_] = Page(view_.filename(), view_.topline());
    }
}

// The contents bar: a tree whose items wrap their text to its width.
private final class ContentsTree : Tree
{
    this(int X, int Y, int W, int H)
    {
        super(X, Y, W, H);
        showroot(false);
        connectorstyle(TreeConnector.connectorNone);
        selectbox(Boxtype.flatBox);
        selectmode(TreeSelect.selectSingle);
        itemLabelsize(13);
        linespacing(2);
        when(whenChanged);
    }

    override void resize(int X, int Y, int W, int H)
    {
        bool newWidth = W != w();
        super.resize(X, Y, W, H);
        if (newWidth) recalcTree(); // the items wrap anew
    }

    // The right edge items wrap their text at: room is kept for the
    // scrollbar whether it shows or not, so showing it doesn't rewrap.
    int textRight()
    {
        int ss = scrollbarSize() ? scrollbarSize() : fl.core.scrollbarSize();
        return x() + w() - boxDw(box()) + boxDx(box()) - ss - 2;
    }
}

// An item of the contents bar: a heading, wrapped to the bar's width.
private final class ContentsItem : TreeItem
{
    string anchor;
    private int x_;   // where the tree last placed the item

    this(ContentsTree tree, string anchor)
    {
        super(tree);
        this.anchor = anchor;
    }

    override void draw(int X, ref int Y, int W, TreeItem itemfocus, ref int treeItemXmax,
        bool lastchild = true, bool render = true)
    {
        x_ = X;
        super.draw(X, Y, W, itemfocus, treeItemXmax, lastchild, render);
    }

    // Where the text starts for an item placed at X, as TreeItem.draw()
    // and drawItemContent() place it (no user icon).
    private int textLeft(int X)
    {
        auto p = tree().prefs();
        int iconW = p.openiconW(), cw = p.connectorwidth();
        int connW = iconW + cw / 2 > cw ? iconW + cw / 2 : cw;
        return X + iconW / 2 - 1 + connW + 2 * p.labelmarginleft();
    }

    private int textWidth(int left)
    {
        int w = (cast(ContentsTree) tree()).textRight() - left;
        return w > 10 ? w : 10;
    }

    protected override int calcItemHeight(TreePrefs prefs)
    {
        if (!isVisible()) return 0;
        fl_font(labelfont(), labelsize());
        int w = textWidth(textLeft(x_)), h;
        fl_measure(label(), w, h, false);
        int H = h + 2;
        if (hasChildren() && H < prefs.openiconH()) H = prefs.openiconH();
        return H;
    }

    protected override int drawItemContent(bool render)
    {
        auto prefs = tree().prefs();
        int lx = labelX() + prefs.labelmarginleft();
        if (render)
        {
            if (isSelected())
                drawBoxAt(prefs.selectbox(), labelX(), labelY(), labelW(), labelH(), drawbgcolor());
            fl_color(drawfgcolor());
            fl_font(labelfont(), labelsize());
            fl_draw(label(), lx, labelY() + 1, textWidth(lx), labelH() - 1,
                cast(Align)(alignLeft | alignTop | alignWrap), null, 0, false);
        }
        return lx; // never wider than the bar: no sideways scrollbar
    }
}

// The contents button: a window with a bar down its left side.
private final class ContentsButton : Button
{
    this(int X, int Y, int W, int H)
    {
        super(X, Y, W, H);
    }

    override void draw()
    {
        super.draw();
        Color c = activeR() ? labelcolor() : inactive(labelcolor());
        int gw = 15, gh = 13;
        int gx = x() + (w() - gw) / 2, gy = y() + (h() - gh) / 2;
        fl_color(c);
        fl_rect(gx, gy, gw, gh);
        fl_rectf(gx, gy, 5, gh);
    }
}

unittest
{
    import std.file : write, remove, tempDir;
    import std.path : buildPath;

    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    auto a = buildPath(tempDir(), "fldtk-markdown-dialog-a.md");
    auto b = buildPath(tempDir(), "fldtk-markdown-dialog-b.md");
    write(a, "# Page A\n\nGo to [B](fldtk-markdown-dialog-b.md).\n");
    write(b, "# Page B\n");
    scope (exit) { remove(a); remove(b); }

    auto d = new MarkdownDialog();
    assert(d.load(a) == 0);
    assert(d.view().title() == "Page A");
    assert(!d.back_.active());
    assert(d.load(b) == 0);
    assert(d.back_.active() && !d.forward_.active());
    d.go(-1);
    assert(d.view().title() == "Page A");
    assert(!d.back_.active() && d.forward_.active());
    d.go(1);
    assert(d.view().title() == "Page B");

    write(b, "# Page B, edited\n");
    d.reload();
    assert(d.view().title() == "Page B, edited");
    assert(d.back_.active() && !d.forward_.active()); // still one page ahead of A

    d.textsize(100);
    assert(d.textsize() == MarkdownDialog.maxTextSize && !d.larger_.active());
}

unittest
{
    // The contents bar lists the headings down to contentsLevel(),
    // nested by level, and selects the heading of the part on show;
    // contents(false) leaves it out.
    FlGroup.current(null);
    scope (exit) FlGroup.current(null);

    import std.array : replicate;
    string filler = replicate("Some text.\n\n", 30);
    auto d = new MarkdownDialog();
    d.value("# Title\n\n" ~ filler ~ "## One\n\n" ~ filler ~ "### One a\n\n" ~ filler
        ~ "#### Deep\n\n" ~ filler ~ "## Two\n\n" ~ filler);
    assert(d.entries_.length == 4);
    assert(d.entries_[0].label() == "Title" && d.entries_[0].children() == 2);
    assert(d.entries_[2].label() == "One a" && d.entries_[2].parent() is d.entries_[1]);
    assert(d.entries_[0].isSelected());

    auto hs = d.view().headings();
    d.view().topline(hs[2].y + 5);                   // inside "One a"
    assert(d.entries_[2].isSelected() && !d.entries_[0].isSelected());
    d.view().topline(hs[3].y + 5);                   // inside "Deep", not listed
    assert(d.entries_[2].isSelected());

    d.contentsLevel(4);
    assert(d.entries_.length == 5 && d.entries_[3].label() == "Deep");
    assert(d.entries_[3].isSelected());

    // Clicking an item scrolls the page to its heading.
    d.tree_.select(d.entries_[1]);
    assert(d.view().topline() == hs[1].y && d.entries_[1].isSelected());
    // The last heading: near the end, where the page can't scroll it
    // to the top, it still stays selected.
    d.value("# Title\n\n" ~ filler ~ "## Last\n\nShort.\n");
    assert(d.view().headings()[1].y > d.view().size() - d.view().h());
    d.tree_.select(d.entries_[1]);
    assert(d.view().topline() < d.view().headings()[1].y);
    assert(d.entries_[1].isSelected() && !d.entries_[0].isSelected());

    d.contentsLevel(3);
    int pageW = d.view().w();
    d.openContents(false);
    assert(d.view().w() == d.tile_.w() && d.tile_.children() == 1);
    d.openContents(true);
    assert(d.view().w() == pageW && d.tile_.children() == 2);

    d.contents(false);
    assert(!d.contentsButton_.visible() && d.view().w() == d.tile_.w());
    assert(d.back_.x() == 10);
    d.contents(true);
    assert(d.back_.x() == 45 && d.view().w() == pageW);
}
