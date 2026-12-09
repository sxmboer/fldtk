/*
 * Markdown parser: turns Markdown text into a document tree that
 * `fl.markdown_view.MarkdownView` lays out and draws.
 *
 * It reads the Markdown that README files and documentation use:
 * CommonMark's blocks and inlines plus GitHub's tables, strikethrough
 * and bare `http(s)://` links.
 *
 * Blocks: ATX (`# Title`) and setext (underlined) headings,
 * paragraphs, fenced (``` and ~~~) and indented code blocks, block
 * quotes, bullet and ordered lists (nested, tight or loose, with lazy
 * continuation lines), pipe tables with column alignment, thematic
 * breaks (`---`), and link reference definitions (`[id]: url "title"`,
 * over one or more lines at a paragraph's start), which define links
 * and are not shown. HTML comments are skipped; other HTML lines are
 * read as paragraphs, with their tags dropped.
 *
 * Inlines: emphasis and strong emphasis with `*` and `_` (CommonMark's
 * delimiter rules), `~~strikethrough~~`, code spans, links and images
 * (inline, reference, collapsed and shortcut forms; CommonMark's
 * bracket stack, so links don't nest), autolinks (`<https://...>`,
 * `<name@host>`), bare `http(s)://` URLs, backslash escapes, hard line
 * breaks (two trailing spaces, a trailing backslash or `<br>`), and
 * character references (all of HTML5's names, `fl.html_entities`, and
 * numeric ones).
 *
 * Raw HTML (tags, comments, `<?...?>`, declarations, CDATA) is
 * recognised as CommonMark defines it, so it binds before links and
 * emphasis, but isn't shown: `<br>` is a hard break, `<img src alt>`
 * an image, and other tags are dropped, their text kept.
 *
 * Not read: footnotes, task-list check boxes, GitHub's `www.` and bare
 * e-mail links. Tabs in code blocks are expanded to spaces.
 *
 * Every inline knows where in the source it was written (`MdInline.at`,
 * `start` and `end`), so a view of the document can find the source
 * text of what it shows: an editor that lets you type into the
 * formatted page uses it. A code block's text has its places in
 * `MdBlock.textAt`.
 *
 * Each heading gets an `id` the way GitHub makes one (lower case,
 * punctuation removed, spaces as hyphens, `-1`, `-2` for repeats), so
 * links to `#a-heading` work.
 */
module fl.markdown;

import std.algorithm : canFind, startsWith, endsWith, min, max;
import std.array : appender, join, split, replace;
import std.ascii : isDigit, isAlpha, isAlphaNum, isPunctuation, isWhite;
import std.string : strip, stripLeft, stripRight, splitLines, toLower, indexOf;
import fl.html_entities : htmlEntity;

/// The kind of a `MdInline`.
enum MdInlineKind
{
    text,       /// `text`
    code,       /// `text`, a code span
    emphasis,   /// `children`, in italics
    strong,     /// `children`, in bold
    strike,     /// `children`, struck through
    link,       /// `children`, linking to `url`
    image,      /// the image at `url`, with `text` as its description
    softBreak,  /// a line break inside a paragraph, shown as a space
    hardBreak,  /// a line break that is kept
}

/// A piece of text inside a paragraph, heading or table cell.
struct MdInline
{
    MdInlineKind kind; ///
    string text;       /// The text of `text` and `code`; an image's description.
    string url;        /// The target of `link` and `image`.
    string title;      /// The title of `link` and `image`, if any.
    MdInline[] children; /// The contents of `emphasis`, `strong`, `strike` and `link`.
    /// For `text`, `code` and `image`: the place in the source (a byte
    /// offset into the text given to `parseMarkdown()` or `parseInlines()`)
    /// of each byte of `text`. A character written as an escape (`\*`)
    /// or a character reference (`&amp;`) has the place of the character
    /// after the backslash or of the `&`; an image given as HTML has the
    /// place of its tag for every byte.
    int[] at;
    /// The part of the source the inline was written in, markup included
    /// (`start` to `end`, byte offsets as `at`): `**bold**` from the first
    /// star to after the last. A `text` inline goes from the place of its
    /// first byte to after the place of its last.
    int start = -1;
    int end = -1; /// ditto
}

/// The kind of a `MdBlock`.
enum MdBlockKind
{
    document,   /// `children`: the whole document
    paragraph,  /// `inlines`
    heading,    /// `inlines`, at `level` 1 to 6, with `id`
    codeBlock,  /// `text`, with `info` (a fenced block's language)
    quote,      /// `children`
    list,       /// `children` (`listItem` blocks); `ordered`, `start`, `tight`
    listItem,   /// `children`
    table,      /// `rows` (the first is the header) and `aligns`
    rule,       /// a thematic break
}

/// The alignment of a table column.
enum MdAlign
{
    none,   /// no alignment given: left
    left,   ///
    center, ///
    right,  ///
}

/// A block of a Markdown document.
final class MdBlock
{
    MdBlockKind kind; ///
    MdBlock[] children;  /// The blocks inside a `document`, `quote`, `list` or `listItem`.
    MdInline[] inlines;  /// The text of a `paragraph` or `heading`.
    int level;           /// A heading's level, 1 to 6.
    string id;           /// A heading's anchor, for `#id` links.
    string text;         /// A code block's text, ending in a newline.
    /// The place in the source of each byte of a code block's `text`; a
    /// line break's is that of the source line's break (its end).
    int[] textAt;
    string info;         /// A fenced code block's info string (its language).
    bool ordered;        /// Whether a list is numbered.
    int start = 1;       /// The first number of an ordered list.
    bool tight;          /// Whether a list's items are tight: no blank lines between or inside them.
    MdInline[][][] rows; /// A table's rows of cells; `rows[0]` is the header row.
    MdAlign[] aligns;    /// A table's column alignments.
    /// For each cell of a table, as `rows`: the place in the source where
    /// text typed into it goes while it is empty (after its first space),
    /// or -1 for a cell its row doesn't have.
    int[][] cellPlaces;
    int line = -1;       /// The source line the block starts on, counting from 0 (-1 for the document).
    int lineCount;       /// The number of source lines the block takes.

    // The unparsed inline text of a paragraph, heading or table cell,
    // parsed once every link reference definition is known.
    private string raw_;
    private string[][] rawRows_;

    this(MdBlockKind kind) { this.kind = kind; }
}

/// A link reference definition: `[label]: url "title"`.
struct MdLinkRef
{
    string url;   ///
    string title; ///
}

/**
 * Parses the Markdown text `source` into a document tree: a
 * `MdBlockKind.document` block whose `children` are the top-level
 * blocks.
 */
MdBlock parseMarkdown(string source)
{
    auto saved = origins_;
    origins_ = new Origins(source);
    scope (exit) origins_ = saved;

    MdLinkRef[string] refs;
    // The lines, as slices of the source, so that their places are known.
    string[] lines;
    size_t b;
    for (size_t k = 0; k < source.length; k++)
    {
        if (source[k] == '\n' || source[k] == '\r')
        {
            lines ~= source[b .. k];
            if (source[k] == '\r' && k + 1 < source.length && source[k + 1] == '\n') k++;
            b = k + 1;
        }
    }
    lines ~= source[b .. $];
    if (lines.length && lines[$ - 1].length == 0) lines = lines[0 .. $ - 1]; // the final line ending
    foreach (ref l; lines) l = expandTabs(l);

    auto doc = new MdBlock(MdBlockKind.document);
    doc.lineCount = cast(int) lines.length;
    doc.children = parseBlocks(lines, refs, 0);

    int[string] usedIds;
    resolveInlines(doc, refs, usedIds);
    return doc;
}

/// The plain text of `inlines`, without formatting.
string plainText(const(MdInline)[] inlines)
{
    auto buf = appender!string();
    void walk(const(MdInline)[] list)
    {
        foreach (ref i; list)
        {
            final switch (i.kind)
            {
            case MdInlineKind.text, MdInlineKind.code:
                buf.put(i.text);
                break;
            case MdInlineKind.image:
                buf.put(i.text);
                break;
            case MdInlineKind.emphasis, MdInlineKind.strong, MdInlineKind.strike, MdInlineKind.link:
                walk(i.children);
                break;
            case MdInlineKind.softBreak, MdInlineKind.hardBreak:
                buf.put(' ');
                break;
            }
        }
    }
    walk(inlines);
    return buf.data;
}

/// The places in the source (`MdInline.at`) of the bytes of
/// `plainText(inlines)`; a line break has the place where it starts.
int[] plainAt(const(MdInline)[] inlines)
{
    int[] r;
    void walk(const(MdInline)[] list)
    {
        foreach (ref i; list)
        {
            final switch (i.kind)
            {
            case MdInlineKind.text, MdInlineKind.code, MdInlineKind.image:
                r ~= i.at;
                break;
            case MdInlineKind.emphasis, MdInlineKind.strong, MdInlineKind.strike, MdInlineKind.link:
                walk(i.children);
                break;
            case MdInlineKind.softBreak, MdInlineKind.hardBreak:
                r ~= i.start;
                break;
            }
        }
    }
    walk(inlines);
    return r;
}

/**
 * The anchor GitHub gives a heading with the text `text`: lower case,
 * with everything but letters, digits, spaces, hyphens and
 * underscores removed, and spaces turned into hyphens.
 */
string headingSlug(string text)
{
    import std.uni : uniToLower = toLower, uniIsAlpha = isAlpha, isNumber;

    auto buf = appender!string();
    foreach (dchar c; text.strip())
    {
        if (c == ' ') buf.put('-');
        else if (c == '-' || c == '_' || uniIsAlpha(c) || isNumber(c)) buf.put(uniToLower(c));
    }
    return buf.data;
}

// ---------------------------------------------------------------------
// Places in the source
// ---------------------------------------------------------------------

// The parser works on slices of the source where it can, and their
// places follow from their addresses. Text it puts together itself (a
// paragraph's lines joined, tabs expanded, a table cell) is registered
// here with the place of each of its bytes, and so are its slices.
private final class Origins
{
    string source;
    static struct Made { string text; int[] at; }
    Made[] made;
    this(string source) { this.source = source; }
}

private Origins origins_; // during parseMarkdown()

/// Registers `text`, made by the parser, with the places of its bytes.
private string made(string text, int[] at)
{
    assert(text.length == at.length);
    if (origins_ !is null && text.length) origins_.made ~= Origins.Made(text, at);
    return text;
}

/// The places in the source of the bytes of `x`: a slice of the source
/// or of registered text. -1 for bytes of other text (outside
/// `parseMarkdown()`).
private int[] placesOf(string x)
{
    auto r = new int[x.length];
    if (x.length == 0) return r;
    auto o = origins_;
    if (o !is null)
    {
        auto p = x.ptr, src = o.source.ptr;
        if (p >= src && p + x.length <= src + o.source.length)
        {
            int first = cast(int)(p - src);
            foreach (k, ref v; r) v = first + cast(int) k;
            return r;
        }
        foreach_reverse (ref m; o.made)
            if (p >= m.text.ptr && p + x.length <= m.text.ptr + m.text.length)
            {
                size_t first = p - m.text.ptr;
                r[] = m.at[first .. first + x.length];
                return r;
            }
    }
    r[] = -1;
    return r;
}

/// The place in the source of where `x` starts, also for an empty `x`
/// (a slice of the source or of registered text); -1 if unknown.
private int placeOfStart(string x)
{
    auto o = origins_;
    if (o is null) return -1;
    auto p = x.ptr, src = o.source.ptr;
    if (p >= src && p <= src + o.source.length) return cast(int)(p - src);
    foreach_reverse (ref m; o.made)
        if (p >= m.text.ptr && p < m.text.ptr + m.text.length) return m.at[p - m.text.ptr];
    return -1;
}

/// The places of the bytes of `line` followed by its line break: the
/// break has the place where the line ends.
private int[] linePlaces(string line)
{
    int[] at = placesOf(line);
    at ~= line.length ? (at[$ - 1] >= 0 ? at[$ - 1] + 1 : -1) : placeOfStart(line);
    return at;
}

/// `parts` joined with line breaks, registered; a line break has the
/// place after the line before it.
private string joinLines(string[] parts)
{
    auto buf = appender!string();
    int[] at;
    foreach (k, part; parts)
    {
        if (k)
        {
            buf.put('\n');
            at ~= at.length ? at[$ - 1] + 1 : -1;
        }
        buf.put(part);
        at ~= placesOf(part);
    }
    return made(buf.data, at);
}

// ---------------------------------------------------------------------
// Blocks
// ---------------------------------------------------------------------

private string expandTabs(string line)
{
    if (!line.canFind('\t')) return line;
    auto places = placesOf(line);
    auto buf = appender!string();
    int[] at;
    size_t col;
    foreach (size_t k, dchar c; line)
    {
        if (c == '\t')
        {
            do { buf.put(' '); at ~= places[k]; col++; } while (col % 4);
        }
        else
        {
            size_t before = buf.data.length;
            buf.put(c);
            foreach (j; 0 .. buf.data.length - before) at ~= places[k + j];
            col++;
        }
    }
    return made(buf.data, at);
}

private bool isBlank(string line) { return line.strip().length == 0; }

private size_t indentOf(string line)
{
    size_t n;
    while (n < line.length && line[n] == ' ') n++;
    return n;
}

/// The level of an ATX heading line (`## Title`), or 0.
private int atxLevel(string line, out string content)
{
    if (indentOf(line) > 3) return 0;
    auto s = line.stripLeft();
    int level;
    while (level < s.length && s[level] == '#') level++;
    if (level == 0 || level > 6) return 0;
    if (level < s.length && s[level] != ' ') return 0;
    auto rest = s[level .. $].strip();
    // A closing run of #s, preceded by a space (or making up all of it).
    size_t e = rest.length;
    while (e > 0 && rest[e - 1] == '#') e--;
    if (e == 0) rest = "";
    else if (e < rest.length && rest[e - 1] == ' ') rest = rest[0 .. e].stripRight();
    content = rest;
    return level;
}

private bool isRule(string line)
{
    if (indentOf(line) > 3) return false;
    auto s = line.strip();
    if (s.length < 3) return false;
    char c = s[0];
    if (c != '-' && c != '*' && c != '_') return false;
    int n;
    foreach (ch; s)
    {
        if (ch == c) n++;
        else if (ch != ' ') return false;
    }
    return n >= 3;
}

/// A setext heading underline: 1 for `===`, 2 for `---`, else 0.
private int setextLevel(string line)
{
    if (indentOf(line) > 3) return 0;
    auto s = line.strip();
    if (s.length == 0) return 0;
    char c = s[0];
    if (c != '=' && c != '-') return 0;
    foreach (ch; s)
        if (ch != c) return 0;
    return c == '=' ? 1 : 2;
}

/// The fence of a fenced code block's opening line, or null.
private string fenceOf(string line, out string info)
{
    if (indentOf(line) > 3) return null;
    auto s = line.stripLeft();
    if (s.length < 3 || (s[0] != '`' && s[0] != '~')) return null;
    size_t n;
    while (n < s.length && s[n] == s[0]) n++;
    if (n < 3) return null;
    info = s[n .. $].strip();
    if (s[0] == '`' && info.canFind('`')) return null;
    return s[0 .. n];
}

private struct ListMarker
{
    bool ok;
    bool ordered;
    char bullet;    // '-', '+', '*', or the delimiter '.' or ')' of an ordered marker
    int number;
    size_t width;   // columns from the start of the line to the item's content
    bool empty;     // nothing after the marker
}

private ListMarker listMarker(string line)
{
    ListMarker m;
    size_t ind = indentOf(line);
    if (ind > 3) return m;
    size_t i = ind;
    if (i < line.length && (line[i] == '-' || line[i] == '+' || line[i] == '*'))
    {
        m.bullet = line[i];
        i++;
    }
    else
    {
        size_t d = i;
        while (i < line.length && isDigit(line[i]) && i - d < 9) i++;
        if (i == d || i >= line.length || (line[i] != '.' && line[i] != ')')) return m;
        import std.conv : to;
        m.number = line[d .. i].to!int;
        m.ordered = true;
        m.bullet = line[i];
        i++;
    }
    if (i < line.length && line[i] != ' ') return m;
    size_t sp;
    while (i + sp < line.length && line[i + sp] == ' ') sp++;
    m.ok = true;
    m.empty = i + sp >= line.length;
    if (m.empty || sp > 4) sp = 1;
    m.width = i + sp;
    return m;
}

private bool isHtmlCommentStart(string line)
{
    return indentOf(line) <= 3 && line.stripLeft().startsWith("<!--");
}

/// Splits a table row into its cells' text.
private string[] tableCells(string line)
{
    int[] typed;
    return tableCells(line, typed);
}

/// ditto; `typed` are the places where text typed into each cell goes
/// while it is empty: after the first space after its left border.
private string[] tableCells(string line, out int[] typed)
{
    auto s = line.strip();
    if (s.startsWith("|")) s = s[1 .. $];
    if (s.endsWith("|") && !s.endsWith("\\|")) s = s[0 .. $ - 1];
    // The place in the source of s[i], also of s.length (just after s).
    int placeAt(size_t i)
    {
        if (i < s.length) return placeOfStart(s[i .. $]);
        if (s.length)
        {
            int p = placeOfStart(s[$ - 1 .. $]);
            if (p >= 0) return p + 1;
        }
        int[] w = placesOf(line);
        return w.length && w[$ - 1] >= 0 ? w[$ - 1] + 1 : -1;
    }
    string[] cells;
    // One cell, s[a .. e]: a slice of the line, or with an escaped pipe
    // in it, the text without the backslash.
    void cell(size_t a, size_t e)
    {
        auto seg = s[a .. e];
        if (!seg.canFind("\\|"))
            cells ~= seg.strip();
        else
        {
            auto places = placesOf(seg);
            auto cur = appender!string();
            int[] at;
            for (size_t i = 0; i < seg.length; i++)
            {
                if (seg[i] == '\\' && i + 1 < seg.length && seg[i + 1] == '|')
                {
                    cur.put('|');
                    at ~= places[i + 1];
                    i++;
                }
                else
                {
                    cur.put(seg[i]);
                    at ~= places[i];
                }
            }
            cells ~= made(cur.data, at).strip();
        }
        int p = placeAt(a);
        if (p >= 0 && e > a && s[a] == ' ') p++;
        typed ~= p;
    }
    size_t segStart;
    bool inCode;
    for (size_t i = 0; i < s.length; i++)
    {
        char c = s[i];
        if (c == '\\' && i + 1 < s.length && (s[i + 1] == '|' || s[i + 1] == '`'))
            i++; // an escaped pipe or backtick: no cell end, no code span
        else if (c == '`')
            inCode = !inCode;
        else if (c == '|' && !inCode)
        {
            cell(segStart, i);
            segStart = i + 1;
        }
    }
    cell(segStart, s.length);
    return cells;
}

/// The column alignments of a table's delimiter row, or null if
/// `line` isn't one.
private MdAlign[] tableAligns(string line)
{
    if (!line.canFind('-')) return null;
    auto t = line.strip();
    if (!t.canFind('|') && !t.canFind(':') ) {
        // A one-column delimiter row needs a pipe; "---" is a rule.
        return null;
    }
    MdAlign[] aligns;
    foreach (cell; tableCells(line))
    {
        if (cell.length == 0) return null;
        bool left = cell[0] == ':';
        bool right = cell[$ - 1] == ':';
        auto dashes = cell[left ? 1 : 0 .. right && cell.length > 1 ? $ - 1 : $];
        if (dashes.length == 0) return null;
        foreach (c; dashes)
            if (c != '-') return null;
        aligns ~= left && right ? MdAlign.center : left ? MdAlign.left : right ? MdAlign.right : MdAlign.none;
    }
    return aligns;
}

/// Whether lines[i] and lines[i+1] start a table.
private bool isTableStart(string[] lines, size_t i)
{
    if (i + 1 >= lines.length || !lines[i].canFind('|')) return false;
    if (indentOf(lines[i]) > 3) return false;
    auto aligns = tableAligns(lines[i + 1]);
    return aligns !is null && aligns.length == tableCells(lines[i]).length;
}

// Skips spaces and tabs, and at most one line ending among them.
// Whether it skipped anything.
private bool skipSpaceNewline(string s, ref size_t i)
{
    size_t st = i;
    bool newline;
    while (i < s.length)
    {
        if (s[i] == ' ' || s[i] == '\t') i++;
        else if (s[i] == '\n' && !newline) { newline = true; i++; }
        else break;
    }
    return i > st;
}

/// A link label, `[...]`, at `s[i]`: no unescaped brackets, at most 999
/// characters, not blank. Sets `label` to its text and moves `i` past it.
private bool scanLabel(string s, ref size_t i, out string label)
{
    if (i >= s.length || s[i] != '[') return false;
    size_t j = i + 1;
    while (j < s.length && s[j] != ']')
    {
        if (s[j] == '[') return false;
        if (s[j] == '\\' && j + 1 < s.length && isAsciiPunct(s[j + 1])) j++;
        j++;
    }
    if (j >= s.length || j - i - 1 > 999 || s[i + 1 .. j].strip().length == 0) return false;
    label = s[i + 1 .. j];
    i = j + 1;
    return true;
}

/// A link destination at `s[i]`: `<...>` (on one line, no unescaped
/// `<` or `>`), or a run without spaces or control characters, with
/// balanced parentheses (possibly empty). Sets `dest`, unescaped, and
/// moves `i` past it.
private bool scanDest(string s, ref size_t i, out string dest)
{
    size_t j;
    if (i < s.length && s[i] == '<')
    {
        for (j = i + 1; j < s.length; j++)
        {
            char c = s[j];
            if (c == '\\' && j + 1 < s.length && isAsciiPunct(s[j + 1])) { j++; continue; }
            if (c == '\n' || c == '<') return false;
            if (c == '>')
            {
                dest = unescape(s[i + 1 .. j]);
                i = j + 1;
                return true;
            }
        }
        return false;
    }
    int depth;
    for (j = i; j < s.length; j++)
    {
        char c = s[j];
        if (c <= ' ' || c == 0x7f) break;
        if (c == '\\' && j + 1 < s.length && isAsciiPunct(s[j + 1])) { j++; continue; }
        if (c == '(') depth++;
        else if (c == ')')
        {
            if (depth == 0) break;
            depth--;
        }
    }
    if (depth) return false;
    dest = unescape(s[i .. j]);
    i = j;
    return true;
}

/// A link title at `s[i]`: `"..."`, `'...'` or `(...)`, with backslash
/// escapes. Sets `title`, unescaped, and moves `i` past it.
private bool scanTitle(string s, ref size_t i, out string title)
{
    if (i >= s.length) return false;
    char open = s[i];
    if (open != '"' && open != '\'' && open != '(') return false;
    char close = open == '(' ? ')' : open;
    for (size_t j = i + 1; j < s.length; j++)
    {
        char c = s[j];
        if (c == '\\' && j + 1 < s.length && isAsciiPunct(s[j + 1])) { j++; continue; }
        if (c == close)
        {
            title = unescape(s[i + 1 .. j]);
            i = j + 1;
            return true;
        }
        if (open == '(' && c == '(') return false;
    }
    return false;
}

/// A link reference definition at the start of `s` (a paragraph's
/// text): `[label]: destination "title"`, over one or more lines. Adds
/// it to `refs` (the first definition of a label counts) and returns
/// the length it takes up, up to and including its line ending; 0 if
/// `s` doesn't start with one.
private size_t parseLinkRefDef(string s, ref MdLinkRef[string] refs)
{
    size_t i;
    string label, dest, title;
    if (!scanLabel(s, i, label) || i >= s.length || s[i] != ':') return 0;
    i++;
    skipSpaceNewline(s, i);
    size_t destStart = i;
    if (!scanDest(s, i, dest) || i == destStart) return 0;
    size_t afterDest = i;

    // A title, preceded by white space, with nothing after it on its line.
    bool hasTitle;
    size_t j = i;
    if (skipSpaceNewline(s, j) && scanTitle(s, j, title))
    {
        while (j < s.length && (s[j] == ' ' || s[j] == '\t')) j++;
        if (j >= s.length || s[j] == '\n')
        {
            hasTitle = true;
            i = j;
        }
    }
    if (!hasTitle)
    {
        title = null;
        i = afterDest;
        while (i < s.length && (s[i] == ' ' || s[i] == '\t')) i++;
        if (i < s.length && s[i] != '\n') return 0;
    }
    if (i < s.length) i++;
    auto key = normalizeLabel(label);
    if (key !in refs) refs[key] = MdLinkRef(dest, title);
    return i;
}

// A label's lookup key: Unicode case folded (so `ẞ`, `ß` and `SS` are
// the same), with runs of white space as one space.
private string normalizeLabel(string label)
{
    import std.uni : uniToLower = toLower, uniToUpper = toUpper;
    auto buf = appender!string();
    bool space;
    foreach (dchar c; label.strip())
    {
        if (c == ' ' || c == '\n' || c == '\t') space = true;
        else
        {
            if (space) buf.put(' ');
            space = false;
            buf.put(c);
        }
    }
    return uniToLower(uniToUpper(uniToLower(buf.data)));
}

/// Whether `line` starts a block that ends a paragraph.
private bool interruptsParagraph(string[] lines, size_t i)
{
    auto line = lines[i];
    string dummy;
    if (atxLevel(line, dummy)) return true;
    if (fenceOf(line, dummy) !is null) return true;
    if (isRule(line)) return true;
    if (indentOf(line) <= 3 && line.stripLeft().startsWith(">")) return true;
    if (isHtmlCommentStart(line)) return true;
    auto m = listMarker(line);
    if (m.ok && !m.empty && (!m.ordered || m.number == 1)) return true;
    if (isTableStart(lines, i)) return true;
    return false;
}

// `base` is the source line of `lines[0]`: the lines of a quote or a list
// item are consecutive lines of the source, without their markers.
private MdBlock[] parseBlocks(string[] lines, ref MdLinkRef[string] refs, size_t base = 0)
{
    MdBlock[] blocks;
    size_t i;
    while (i < lines.length)
    {
        auto line = lines[i];
        // The blocks this pass adds start at line `start` and take the
        // lines up to `i`.
        size_t start = i, added = blocks.length;
        scope (exit)
            foreach (b; blocks[added .. $])
            {
                b.line = cast(int)(base + start);
                b.lineCount = cast(int)(i - start);
            }

        if (isBlank(line))
        {
            i++;
            continue;
        }

        // Fenced code block.
        string info;
        auto fence = fenceOf(line, info);
        if (fence !is null)
        {
            size_t ind = indentOf(line);
            auto b = new MdBlock(MdBlockKind.codeBlock);
            b.info = info;
            auto buf = appender!string();
            int[] at;
            i++;
            while (i < lines.length)
            {
                auto l = lines[i];
                auto ls = l.stripLeft();
                if (indentOf(l) <= 3 && ls.startsWith(fence) && ls.strip().length >= fence.length)
                {
                    bool allFence = true;
                    foreach (c; ls.strip())
                        if (c != fence[0]) { allFence = false; break; }
                    if (allFence) { i++; break; }
                }
                size_t strip = min(ind, indentOf(l));
                buf.put(l[strip .. $]);
                buf.put('\n');
                at ~= linePlaces(l[strip .. $]);
                i++;
            }
            b.text = buf.data;
            b.textAt = at;
            blocks ~= b;
            continue;
        }

        // Indented code block.
        if (indentOf(line) >= 4)
        {
            auto b = new MdBlock(MdBlockKind.codeBlock);
            string[] code;
            while (i < lines.length && (indentOf(lines[i]) >= 4 || isBlank(lines[i])))
            {
                // A blank line as the empty end of the line, for its place.
                code ~= isBlank(lines[i]) ? lines[i][$ .. $] : lines[i][4 .. $];
                i++;
            }
            while (code.length && code[$ - 1].length == 0) code = code[0 .. $ - 1];
            b.text = code.join("\n") ~ "\n";
            foreach (l; code) b.textAt ~= linePlaces(l);
            blocks ~= b;
            continue;
        }

        // ATX heading.
        string content;
        if (auto level = atxLevel(line, content))
        {
            auto b = new MdBlock(MdBlockKind.heading);
            b.level = level;
            b.raw_ = content;
            blocks ~= b;
            i++;
            continue;
        }

        if (isRule(line))
        {
            blocks ~= new MdBlock(MdBlockKind.rule);
            i++;
            continue;
        }

        // HTML comment: skipped up to its end.
        if (isHtmlCommentStart(line))
        {
            while (i < lines.length && !lines[i].canFind("-->")) i++;
            i++;
            continue;
        }

        // Block quote.
        if (indentOf(line) <= 3 && line.stripLeft().startsWith(">"))
        {
            string[] inner;
            while (i < lines.length)
            {
                auto l = lines[i];
                auto ls = l.stripLeft();
                if (indentOf(l) <= 3 && ls.startsWith(">"))
                {
                    auto rest = ls[1 .. $];
                    if (rest.startsWith(" ")) rest = rest[1 .. $];
                    inner ~= rest;
                    i++;
                }
                else if (!isBlank(l) && !interruptsParagraph(lines, i) && endsInParagraph(inner))
                {
                    inner ~= lazyLine(l); // lazy continuation of the quote's paragraph
                    i++;
                }
                else
                    break;
            }
            auto b = new MdBlock(MdBlockKind.quote);
            b.children = parseBlocks(inner, refs, base + start);
            blocks ~= b;
            continue;
        }

        // List.
        auto marker = listMarker(line);
        if (marker.ok)
        {
            auto list = new MdBlock(MdBlockKind.list);
            list.ordered = marker.ordered;
            list.start = marker.ordered ? marker.number : 1;
            list.tight = true;
            bool blankBetween;

            while (i < lines.length)
            {
                auto m = listMarker(lines[i]);
                if (!m.ok || m.ordered != marker.ordered || m.bullet != marker.bullet
                    || isRule(lines[i]))
                    break;
                if (blankBetween) list.tight = false;

                string[] itemLines = [lines[i].length > m.width ? lines[i][m.width .. $] : ""];
                size_t itemStart = i;
                i++;
                bool blankInside;
                // An item can start with at most one blank line: one that
                // starts empty and is followed by a blank line is empty.
                bool emptyItem = m.empty && i < lines.length && isBlank(lines[i]);
                while (i < lines.length && !emptyItem)
                {
                    auto l = lines[i];
                    if (isBlank(l))
                    {
                        // Part of the item only if the item continues after it.
                        size_t j = i;
                        while (j < lines.length && isBlank(lines[j])) j++;
                        if (j < lines.length && indentOf(lines[j]) >= m.width)
                        {
                            foreach (k; i .. j) itemLines ~= "";
                            i = j;
                            blankInside = true;
                            continue;
                        }
                        break;
                    }
                    if (indentOf(l) >= m.width)
                    {
                        itemLines ~= l[m.width .. $];
                        i++;
                        continue;
                    }
                    if (!interruptsParagraph(lines, i) && !listMarker(l).ok && endsInParagraph(itemLines))
                    {
                        itemLines ~= lazyLine(l); // lazy continuation line
                        i++;
                        continue;
                    }
                    break;
                }

                auto item = new MdBlock(MdBlockKind.listItem);
                item.line = cast(int)(base + itemStart);
                item.lineCount = cast(int)(i - itemStart);
                item.children = parseBlocks(itemLines, refs, base + itemStart);
                // A blank line between two blocks of the item makes the list loose.
                if (blankInside && item.children.length > 1)
                {
                    bool nestedListOnly = item.children.length == 2
                        && item.children[1].kind == MdBlockKind.list;
                    if (!nestedListOnly || hasBlankBefore(itemLines))
                        list.tight = false;
                }
                list.children ~= item;

                // Blank lines before the next item.
                size_t j = i;
                while (j < lines.length && isBlank(lines[j])) j++;
                blankBetween = j > i;
                if (j < lines.length)
                {
                    auto next = listMarker(lines[j]);
                    if (next.ok && next.ordered == marker.ordered && next.bullet == marker.bullet
                        && !isRule(lines[j]))
                    {
                        i = j;
                        continue;
                    }
                }
                break;
            }
            blocks ~= list;
            continue;
        }

        // Table.
        if (isTableStart(lines, i))
        {
            auto b = new MdBlock(MdBlockKind.table);
            b.aligns = tableAligns(lines[i + 1]);
            size_t cols = b.aligns.length;
            void addRow(string line)
            {
                int[] typed;
                string[] cells = tableCells(line, typed);
                if (cells.length > cols)
                {
                    cells = cells[0 .. cols];
                    typed = typed[0 .. cols];
                }
                while (cells.length < cols)
                {
                    cells ~= "";
                    typed ~= -1;
                }
                b.rawRows_ ~= cells;
                b.cellPlaces ~= typed;
            }
            addRow(lines[i]);
            i += 2;
            while (i < lines.length && !isBlank(lines[i]) && lines[i].canFind('|')
                && !(indentOf(lines[i]) <= 3 && lines[i].stripLeft().startsWith(">")))
            {
                addRow(lines[i]);
                i++;
            }
            blocks ~= b;
            continue;
        }

        // Paragraph, or a setext heading.
        string[] para = [line.stripLeft()];
        i++;
        int setext;
        while (i < lines.length && !isBlank(lines[i]))
        {
            if ((setext = setextLevel(lines[i])) != 0)
            {
                i++;
                break;
            }
            if (interruptsParagraph(lines, i)) break;
            para ~= lines[i].stripLeft();
            i++;
        }
        // Link reference definitions at the paragraph's start define
        // links and aren't shown.
        string text = joinLines(para);
        size_t used;
        while (text.length && (used = parseLinkRefDef(text, refs)) != 0)
            text = text[used .. $];
        if (text.strip().length == 0)
        {
            // Only definitions: a setext underline after them is a line
            // of its own.
            if (setext) i--;
            continue;
        }
        para = text.split("\n");
        if (setext)
        {
            auto b = new MdBlock(MdBlockKind.heading);
            b.level = setext;
            b.raw_ = joinLines(para).strip();
            blocks ~= b;
        }
        else
        {
            auto b = new MdBlock(MdBlockKind.paragraph);
            b.raw_ = joinLines(para).stripRight();
            blocks ~= b;
        }
    }
    return blocks;
}

// Whether `lines` (a quote's or list item's lines so far) end in an
// open paragraph, which a lazy continuation line can continue.
private bool endsInParagraph(string[] lines)
{
    if (lines.length == 0 || isBlank(lines[$ - 1])) return false;
    MdLinkRef[string] scratch;
    auto blocks = parseBlocks(lines, scratch);
    while (blocks.length)
    {
        auto b = blocks[$ - 1];
        if (b.kind == MdBlockKind.paragraph) return true;
        if (b.kind != MdBlockKind.quote && b.kind != MdBlockKind.list && b.kind != MdBlockKind.listItem)
            return false;
        blocks = b.children;
    }
    return false;
}

// A lazy continuation line, as the paragraph text it is: escaped if,
// without its indentation, it would start a block of its own.
private string lazyLine(string line)
{
    auto s = line.stripLeft();
    if (!interruptsParagraph([s], 0) && !setextLevel(s) && !listMarker(s).ok) return s;
    size_t k;
    while (k < s.length && isDigit(s[k])) k++;
    auto places = placesOf(s);
    return made(s[0 .. k] ~ "\\" ~ s[k .. $], places[0 .. k] ~ (k < s.length ? places[k] : -1) ~ places[k .. $]);
}

private bool hasBlankBefore(string[] itemLines)
{
    // Whether a blank line comes before the item's nested list, rather
    // than only inside it.
    foreach (l; itemLines[1 .. $])
    {
        if (isBlank(l)) return true;
        if (listMarker(l).ok) return false;
    }
    return false;
}

private void resolveInlines(MdBlock b, ref MdLinkRef[string] refs, ref int[string] usedIds)
{
    final switch (b.kind)
    {
    case MdBlockKind.paragraph:
        b.inlines = InlineParser(b.raw_, refs, placesOf(b.raw_)).run();
        break;
    case MdBlockKind.heading:
        b.inlines = InlineParser(b.raw_, refs, placesOf(b.raw_)).run();
        string slug = headingSlug(plainText(b.inlines));
        if (auto n = slug in usedIds)
        {
            b.id = slug ~ "-" ~ to_s(*n);
            (*n)++;
        }
        else
        {
            b.id = slug;
            usedIds[slug] = 1;
        }
        break;
    case MdBlockKind.table:
        foreach (row; b.rawRows_)
        {
            MdInline[][] cells;
            foreach (c; row) cells ~= InlineParser(c, refs, placesOf(c)).run();
            b.rows ~= cells;
        }
        break;
    case MdBlockKind.document, MdBlockKind.quote, MdBlockKind.list, MdBlockKind.listItem:
        foreach (c; b.children) resolveInlines(c, refs, usedIds);
        break;
    case MdBlockKind.codeBlock, MdBlockKind.rule:
        break;
    }
}

private string to_s(int n)
{
    import std.conv : to;
    return n.to!string;
}

// ---------------------------------------------------------------------
// Inlines
// ---------------------------------------------------------------------

private bool isAsciiPunct(char c) { return c < 0x80 && isPunctuation(c); }

private string unescape(string s)
{
    if (!s.canFind('\\') && !s.canFind('&')) return s;
    auto buf = appender!string();
    for (size_t i = 0; i < s.length; i++)
    {
        if (s[i] == '\\' && i + 1 < s.length && isAsciiPunct(s[i + 1]))
        {
            buf.put(s[i + 1]);
            i++;
        }
        else if (s[i] == '&')
        {
            size_t len;
            auto e = entity(s[i .. $], len);
            if (len) { buf.put(e); i += len - 1; }
            else buf.put('&');
        }
        else
            buf.put(s[i]);
    }
    return buf.data;
}

/// The character entity at the start of `s` (which starts with '&'),
/// and its length in `len`; `len` is 0 if there is none.
private string entity(string s, out size_t len)
{
    import std.utf : encode;
    import std.conv : to, ConvException;

    auto semi = s.indexOf(';');
    if (semi < 2 || semi > 33) return null;
    auto name = s[1 .. semi];
    string r;
    if (name[0] == '#')
    {
        bool hex = name.length > 1 && (name[1] == 'x' || name[1] == 'X');
        auto digits = name[hex ? 2 : 1 .. $];
        if (digits.length == 0 || digits.length > (hex ? 6 : 7)) return null;
        dchar c;
        try
            c = cast(dchar) digits.to!uint(hex ? 16 : 10);
        catch (ConvException) return null;
        if (c == 0 || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) c = '\uFFFD';
        char[4] tmp;
        r = tmp[0 .. encode(tmp, c)].idup;
    }
    else
    {
        r = htmlEntity(name);
        if (r is null) return null;
    }
    len = semi + 1;
    return r;
}

// One item of the inline parser's working list: text, a run of
// emphasis delimiters, or a finished inline.
private struct Tok
{
    enum Kind { text, delim, node }
    Kind kind;
    string text;
    int[] at;      // the places of the bytes of `text`
    MdInline node;
    char ch;
    int count, origCount;
    bool canOpen, canClose;
}

/**
 * Parses the inline Markdown `s` (a paragraph's, heading's or table
 * cell's text) into inlines, with `refs` for reference links. The
 * inlines' places (`MdInline.at`, `start`, `end`) are byte offsets
 * into `s`.
 */
MdInline[] parseInlines(string s, MdLinkRef[string] refs = null)
{
    auto at = new int[s.length];
    foreach (k, ref v; at) v = cast(int) k;
    return InlineParser(s, refs, at).run();
}

private struct InlineParser
{
    string s;
    MdLinkRef[string] refs;
    int[] at;        // the place in the source of each byte of `s`
    size_t pos;
    Tok[] toks;
    char[] text;
    int[] textAt;    // the places of the bytes of `text`

    // An open `[` or `![`, at toks[tok]; `start` is where its text begins.
    struct Bracket
    {
        size_t tok, start;
        bool image, active = true;
    }
    Bracket[] brackets;

    this(string s, MdLinkRef[string] refs, int[] at)
    {
        assert(at.length == s.length);
        this.s = s;
        this.refs = refs;
        this.at = at;
    }

    /// The place of `s[p]`; for the end of `s`, the place after its last byte.
    int place(size_t p) const
    {
        if (p < at.length) return at[p];
        return at.length ? at[$ - 1] + 1 : -1;
    }

    /// Adds the bytes `t`, written at place `where`, to the text.
    void addText(const(char)[] t, int where)
    {
        text ~= t;
        foreach (k; 0 .. t.length) textAt ~= where;
    }

    /// Adds `s[p]` to the text.
    void addChar(size_t p)
    {
        text ~= s[p];
        textAt ~= at[p];
    }

    void flushText()
    {
        if (text.length)
        {
            Tok t;
            t.kind = Tok.Kind.text;
            t.text = text.idup;
            t.at = textAt.dup;
            toks ~= t;
            text.length = 0;
            textAt.length = 0;
        }
    }

    /// An inline written from `s[from]` up to `s[to]`.
    MdInline node(MdInlineKind kind, size_t from, size_t to)
    {
        MdInline n = MdInline(kind);
        n.start = place(from);
        n.end = to > from ? place(to - 1) + 1 : place(from);
        return n;
    }

    void addNode(MdInline n)
    {
        flushText();
        Tok t;
        t.kind = Tok.Kind.node;
        t.node = n;
        toks ~= t;
    }

    MdInline[] run()
    {
        while (pos < s.length)
        {
            char c = s[pos];
            switch (c)
            {
            case '\\':
                if (pos + 1 < s.length && s[pos + 1] == '\n')
                {
                    addNode(node(MdInlineKind.hardBreak, pos, pos + 2));
                    pos += 2;
                    skipLeadingSpaces();
                }
                else if (pos + 1 < s.length && isAsciiPunct(s[pos + 1]))
                {
                    addChar(pos + 1);
                    pos += 2;
                }
                else
                {
                    addChar(pos);
                    pos++;
                }
                break;
            case '`':
                codeSpan();
                break;
            case '*', '_', '~':
                delimRun();
                break;
            case '!':
                if (pos + 1 < s.length && s[pos + 1] == '[')
                {
                    openBracket(true);
                    break;
                }
                addChar(pos);
                pos++;
                break;
            case '[':
                openBracket(false);
                break;
            case ']':
                closeBracket();
                break;
            case '<':
                if (angle()) break;
                addChar(pos);
                pos++;
                break;
            case '&':
                size_t len;
                auto e = entity(s[pos .. $], len);
                if (len)
                {
                    addText(e, at[pos]);
                    pos += len;
                }
                else
                {
                    addChar(pos);
                    pos++;
                }
                break;
            case '\n':
                // Two or more trailing spaces make a hard break.
                size_t sp;
                while (text.length > sp && text[$ - 1 - sp] == ' ') sp++;
                text.length -= sp;
                textAt.length -= sp;
                auto br = node(sp >= 2 ? MdInlineKind.hardBreak : MdInlineKind.softBreak, pos, pos + 1);
                if (sp) br.start = place(pos) - cast(int) sp;
                addNode(br);
                pos++;
                skipLeadingSpaces();
                break;
            case 'h':
                if (bareUrl()) break;
                addChar(pos);
                pos++;
                break;
            default:
                addChar(pos);
                pos++;
                break;
            }
        }
        flushText();
        processEmphasis(0);
        return toInlines(toks);
    }

    void skipLeadingSpaces()
    {
        while (pos < s.length && s[pos] == ' ') pos++;
    }

    void codeSpan()
    {
        size_t n;
        while (pos + n < s.length && s[pos + n] == '`') n++;
        // Find a closing run of exactly n backticks.
        size_t i = pos + n;
        while (i < s.length)
        {
            if (s[i] == '`')
            {
                size_t m;
                while (i + m < s.length && s[i + m] == '`') m++;
                if (m == n)
                {
                    auto code = s[pos + n .. i].replace("\n", " ");
                    auto codeAt = at[pos + n .. i];
                    if (code.length >= 2 && code[0] == ' ' && code[$ - 1] == ' ' && code.strip().length)
                    {
                        code = code[1 .. $ - 1];
                        codeAt = codeAt[1 .. $ - 1];
                    }
                    auto c = node(MdInlineKind.code, pos, i + m);
                    c.text = code;
                    c.at = codeAt.dup;
                    addNode(c);
                    pos = i + m;
                    return;
                }
                i += m;
            }
            else
                i++;
        }
        foreach (k; pos .. pos + n) addChar(k);
        pos += n;
    }

    void delimRun()
    {
        import std.uni : uniIsWhite = isWhite, uniIsPunct = isPunctuation, isSymbol;
        import std.utf : decode, strideBack;

        char c = s[pos];
        size_t n;
        while (pos + n < s.length && s[pos + n] == c) n++;

        dchar before = ' ', after = ' ';
        if (pos > 0)
        {
            size_t k = pos - strideBack(s, pos);
            before = decode(s, k);
        }
        if (pos + n < s.length)
        {
            size_t k = pos + n;
            after = decode(s, k);
        }
        bool punct(dchar d) { return uniIsPunct(d) || isSymbol(d); }
        bool afterWhite = uniIsWhite(after), beforeWhite = uniIsWhite(before);
        bool leftFlanking = !afterWhite && (!punct(after) || beforeWhite || punct(before));
        bool rightFlanking = !beforeWhite && (!punct(before) || afterWhite || punct(after));

        Tok t;
        t.kind = Tok.Kind.delim;
        t.ch = c;
        t.count = t.origCount = cast(int) n;
        t.text = s[pos .. pos + n];
        t.at = at[pos .. pos + n];
        if (c == '_')
        {
            t.canOpen = leftFlanking && (!rightFlanking || punct(before));
            t.canClose = rightFlanking && (!leftFlanking || punct(after));
        }
        else
        {
            t.canOpen = leftFlanking;
            t.canClose = rightFlanking;
        }
        if (c == '~' && n > 2)
            t.canOpen = t.canClose = false;
        flushText();
        toks ~= t;
        pos += n;
    }

    void openBracket(bool image)
    {
        flushText();
        Tok t;
        t.kind = Tok.Kind.text;
        t.text = image ? "![" : "[";
        t.at = at[pos .. pos + t.text.length];
        brackets ~= Bracket(toks.length, pos + t.text.length, image);
        toks ~= t;
        pos += t.text.length;
    }

    // `]`: CommonMark's "look for link or image". The nearest open
    // bracket, if active, makes a link or image with what follows it,
    // when a target comes next: `(url "title")`, `[label]`, `[]`, or the
    // bracket's own text as a reference label.
    void closeBracket()
    {
        size_t close = pos;
        pos++;
        if (brackets.length == 0 || !brackets[$ - 1].active)
        {
            if (brackets.length) brackets.length--;
            addChar(close);
            return;
        }
        auto br = brackets[$ - 1];
        brackets.length--;

        string url, title;
        size_t end;
        if ((end = inlineTarget(pos, url, title)) == 0)
        {
            string key = s[br.start .. close], label;
            size_t i = pos;
            if (scanLabel(s, i, label))
            {
                key = label;
                end = i;
            }
            else if (s[pos .. $].startsWith("[]"))
                end = pos + 2;
            else
                end = pos;
            auto r = key.length <= 999 ? normalizeLabel(key) in refs : null;
            if (r is null)
            {
                addChar(close);
                return;
            }
            url = r.url;
            title = r.title;
        }

        flushText();
        processEmphasis(br.tok + 1);
        MdInline n = node(MdInlineKind.link, br.start - (br.image ? 2 : 1), end);
        n.url = url;
        n.title = title;
        auto inner = toInlines(toks[br.tok + 1 .. $]);
        toks.length = br.tok;
        if (br.image)
        {
            n.kind = MdInlineKind.image;
            n.text = plainText(inner);
            n.at = plainAt(inner);
        }
        else
        {
            n.kind = MdInlineKind.link;
            n.children = inner;
            // No links inside links.
            foreach (ref b; brackets)
                if (!b.image) b.active = false;
        }
        addNode(n);
        pos = end;
    }

    /// Parses `(url "title")` at `p`; returns the position after it, or 0.
    size_t inlineTarget(size_t p, out string url, out string title)
    {
        if (p >= s.length || s[p] != '(') return 0;
        size_t i = p + 1;
        while (i < s.length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n')) i++;
        if (i < s.length && s[i] != ')')
        {
            if (!scanDest(s, i, url)) return 0;
            size_t j = i;
            bool space;
            while (j < s.length && (s[j] == ' ' || s[j] == '\t' || s[j] == '\n')) { j++; space = true; }
            if (space && j < s.length && s[j] != ')')
            {
                if (!scanTitle(s, j, title)) return 0;
                while (j < s.length && (s[j] == ' ' || s[j] == '\t' || s[j] == '\n')) j++;
            }
            i = j;
        }
        if (i >= s.length || s[i] != ')') return 0;
        return i + 1;
    }

    /// `<...>`: an autolink, or raw HTML: a tag, comment, processing
    /// instruction, declaration or CDATA section. `<br>` is a hard break
    /// and `<img src="..." alt="...">` an image; other HTML is dropped.
    /// False if it is none of these, and the `<` is text.
    bool angle()
    {
        size_t end;
        if ((end = scanAutolink(s, pos)) != 0)
        {
            auto inner = s[pos + 1 .. end - 1];
            MdInline n = node(MdInlineKind.link, pos, end);
            n.url = inner.canFind(':') ? inner : "mailto:" ~ inner;
            auto t = node(MdInlineKind.text, pos + 1, end - 1);
            t.text = inner;
            t.at = at[pos + 1 .. end - 1];
            n.children = [t];
            addNode(n);
            pos = end;
            return true;
        }
        string name;
        string[string] attrs;
        if ((end = scanHtml(s, pos, name, attrs)) == 0) return false;
        if (name == "br")
            addNode(node(MdInlineKind.hardBreak, pos, end));
        else if (name == "img" && "src" in attrs)
        {
            MdInline n = node(MdInlineKind.image, pos, end);
            n.url = attrs["src"];
            n.text = attrs.get("alt", "");
            n.at = new int[n.text.length];
            n.at[] = place(pos);
            n.title = attrs.get("title", "");
            addNode(n);
        }
        pos = end;
        return true;
    }

    /// A bare `http://` or `https://` URL, at the start of a word.
    bool bareUrl()
    {
        auto rest = s[pos .. $];
        if (!rest.startsWith("http://") && !rest.startsWith("https://")) return false;
        if (pos > 0 && (isAlphaNum(s[pos - 1]) || s[pos - 1] == '/' || s[pos - 1] == '('
                && pos > 1 && s[pos - 2] == ']'))
            return false;
        size_t i;
        while (i < rest.length && !isWhite(rest[i]) && rest[i] != '<') i++;
        // Trailing punctuation is not part of the URL.
        while (i > 0 && ".,:;!?\"'*_~".canFind(rest[i - 1])) i--;
        if (i > 0 && rest[i - 1] == ')' && rest[0 .. i].count('(') < rest[0 .. i].count(')')) i--;
        auto url = rest[0 .. i];
        if (url.length <= "https://".length) return false;
        MdInline n = node(MdInlineKind.link, pos, pos + i);
        n.url = url;
        auto t = node(MdInlineKind.text, pos, pos + i);
        t.text = url;
        t.at = at[pos .. pos + i];
        n.children = [t];
        addNode(n);
        pos += i;
        return true;
    }

    /// CommonMark's "process emphasis": matches closing delimiter runs
    /// with opening ones after index `bottom`, turning each matched pair
    /// and what lies between into one emphasis, strong or strike node.
    void processEmphasis(size_t bottom)
    {
        size_t c = bottom;
        while (c < toks.length)
        {
            auto closer = &toks[c];
            if (closer.kind != Tok.Kind.delim || !closer.canClose || closer.count == 0)
            {
                c++;
                continue;
            }
            // Look back for an opener.
            ptrdiff_t o = cast(ptrdiff_t) c - 1;
            bool found;
            for (; o >= cast(ptrdiff_t) bottom; o--)
            {
                auto op = &toks[o];
                if (op.kind != Tok.Kind.delim || op.ch != closer.ch || !op.canOpen || op.count == 0)
                    continue;
                if (closer.ch == '~')
                {
                    if (op.count != closer.count) continue;
                }
                else if ((op.canClose || closer.canOpen) && (op.origCount + closer.origCount) % 3 == 0
                    && !(op.origCount % 3 == 0 && closer.origCount % 3 == 0))
                    continue;
                found = true;
                break;
            }
            if (!found)
            {
                c++;
                continue;
            }

            auto opener = &toks[o];
            int use = closer.ch == '~' ? closer.count
                : (opener.count >= 2 && closer.count >= 2 ? 2 : 1);
            MdInline n;
            n.kind = closer.ch == '~' ? MdInlineKind.strike
                : use == 2 ? MdInlineKind.strong : MdInlineKind.emphasis;
            n.children = toInlines(toks[o + 1 .. c]);
            // The opener's last marks and the closer's first ones are used.
            n.start = opener.at[$ - use];
            n.end = closer.at[use - 1] + 1;
            opener.count -= use;
            closer.count -= use;
            opener.text = opener.text[0 .. opener.count];
            opener.at = opener.at[0 .. opener.count];
            closer.text = closer.text[0 .. closer.count];
            closer.at = closer.at[use .. $];

            Tok node;
            node.kind = Tok.Kind.node;
            node.node = n;

            // Replace toks[o+1 .. c] with the node, and drop the opener
            // and closer once used up.
            Tok[] before = toks[0 .. o + 1];
            Tok[] after = toks[c .. $];
            bool dropOpener = opener.count == 0;
            bool dropCloser = after[0].count == 0;
            Tok[] merged = (dropOpener ? before[0 .. $ - 1] : before) ~ node
                ~ (dropCloser ? after[1 .. $] : after);
            size_t nodeIndex = dropOpener ? o : o + 1;
            toks = merged;
            c = dropCloser ? nodeIndex + 1 : nodeIndex + 1;
        }
    }
}

/// An autolink at `s[p]`: `<scheme:...>` (a scheme of 2 to 32
/// letters, digits, `+`, `.` or `-`, starting with a letter; no spaces,
/// control characters, `<` or `>` after it) or `<name@host>`. The
/// position just past it, or 0.
private size_t scanAutolink(string s, size_t p)
{
    size_t i = p + 1;
    if (i < s.length && isAlpha(s[i]))
    {
        size_t j = i + 1;
        while (j < s.length && (isAlphaNum(s[j]) || s[j] == '+' || s[j] == '.' || s[j] == '-')) j++;
        if (j < s.length && s[j] == ':' && j - i >= 2 && j - i <= 32)
        {
            for (j++; j < s.length; j++)
            {
                char c = s[j];
                if (c == '>') return j + 1;
                if (c <= ' ' || c == 0x7f || c == '<') break;
            }
        }
    }
    // An e-mail address.
    size_t j = i;
    while (j < s.length && (isAlphaNum(s[j]) || ".!#$%&'*+/=?^_`{|}~-".canFind(s[j]))) j++;
    if (j == i || j >= s.length || s[j] != '@') return 0;
    j++;
    while (true)
    {
        size_t st = j;
        while (j < s.length && (isAlphaNum(s[j]) || s[j] == '-')) j++;
        if (j == st || j - st > 63 || s[st] == '-' || s[j - 1] == '-') return 0;
        if (j < s.length && s[j] == '.') { j++; continue; }
        break;
    }
    return j < s.length && s[j] == '>' ? j + 1 : 0;
}

/// Raw HTML at `s[p]`: an open or closing tag, `<!-- comment -->`,
/// `<?...?>`, `<!DECLARATION ...>` or `<![CDATA[...]]>`. The position
/// just past it, or 0. For a tag, `name` is its lower-case name (with a
/// leading `/` for a closing tag) and `attrs` its attributes.
private size_t scanHtml(string s, size_t p, out string name, out string[string] attrs)
{
    auto rest = s[p .. $];
    size_t until(string start, string stop)
    {
        auto e = rest[start.length .. $].indexOf(stop);
        return e < 0 ? 0 : p + start.length + e + stop.length;
    }
    if (rest.startsWith("<!-->")) return p + 5;
    if (rest.startsWith("<!--->")) return p + 6;
    if (rest.startsWith("<!--")) return until("<!--", "-->");
    if (rest.startsWith("<?")) return until("<?", "?>");
    if (rest.startsWith("<![CDATA[")) return until("<![CDATA[", "]]>");
    if (rest.length > 2 && rest[1] == '!' && isAlpha(rest[2])) return until("<!", ">");

    size_t i = p + 1;
    bool closing = i < s.length && s[i] == '/';
    if (closing) i++;
    size_t st = i;
    if (i >= s.length || !isAlpha(s[i])) return 0;
    while (i < s.length && (isAlphaNum(s[i]) || s[i] == '-')) i++;
    name = (closing ? "/" : "") ~ s[st .. i].toLower();

    bool space()
    {
        size_t b = i;
        while (i < s.length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n')) i++;
        return i > b;
    }
    if (closing)
    {
        space();
        return i < s.length && s[i] == '>' ? i + 1 : 0;
    }
    while (true)
    {
        bool sp = space();
        if (i < s.length && s[i] == '>') return i + 1;
        if (s[i .. $].startsWith("/>")) return i + 2;
        if (!sp || i >= s.length) return 0;
        // An attribute: a name, and maybe = and a value.
        size_t ns = i;
        if (!(isAlpha(s[i]) || s[i] == '_' || s[i] == ':')) return 0;
        while (i < s.length && (isAlphaNum(s[i]) || "_.:-".canFind(s[i]))) i++;
        string attr = s[ns .. i].toLower(), value;
        size_t save = i;
        space();
        if (i < s.length && s[i] == '=')
        {
            i++;
            space();
            if (i >= s.length) return 0;
            if (s[i] == '"' || s[i] == '\'')
            {
                auto e = s[i + 1 .. $].indexOf(s[i]);
                if (e < 0) return 0;
                value = s[i + 1 .. i + 1 + e];
                i += e + 2;
            }
            else
            {
                size_t vs = i;
                while (i < s.length && !(s[i] <= ' ' || "\"'=<>`".canFind(s[i]))) i++;
                if (i == vs) return 0;
                value = s[vs .. i];
            }
        }
        else
            i = save;
        attrs[attr] = unescape(value);
    }
}

private MdInline[] toInlines(Tok[] toks)
{
    MdInline[] r;
    void addText(string t, const(int)[] at)
    {
        if (t.length == 0) return;
        if (r.length && r[$ - 1].kind == MdInlineKind.text)
        {
            r[$ - 1].text ~= t;
            r[$ - 1].at ~= at;
        }
        else
        {
            auto n = MdInline(MdInlineKind.text, t);
            n.at = at.dup;
            n.start = at[0];
            r ~= n;
        }
        r[$ - 1].end = at[$ - 1] + 1;
    }
    foreach (ref t; toks)
    {
        final switch (t.kind)
        {
        case Tok.Kind.text:
            addText(t.text, t.at);
            break;
        case Tok.Kind.delim:
            addText(t.text, t.at);
            break;
        case Tok.Kind.node:
            r ~= t.node;
            break;
        }
    }
    return r;
}

private size_t count(string s, char c)
{
    size_t n;
    foreach (ch; s) if (ch == c) n++;
    return n;
}

// ---------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------

version (unittest)
{
    // A compact rendering of inlines for the tests: *em*, **strong**,
    // ~~strike~~, `code`, [text](url), ![alt](url), / for a hard break.
    private string show(const(MdInline)[] list)
    {
        auto b = appender!string();
        foreach (ref i; list)
        {
            final switch (i.kind)
            {
            case MdInlineKind.text: b.put(i.text); break;
            case MdInlineKind.code: b.put("`" ~ i.text ~ "`"); break;
            case MdInlineKind.emphasis: b.put("*" ~ show(i.children) ~ "*"); break;
            case MdInlineKind.strong: b.put("**" ~ show(i.children) ~ "**"); break;
            case MdInlineKind.strike: b.put("~~" ~ show(i.children) ~ "~~"); break;
            case MdInlineKind.link: b.put("[" ~ show(i.children) ~ "](" ~ i.url ~ ")"); break;
            case MdInlineKind.image: b.put("![" ~ i.text ~ "](" ~ i.url ~ ")"); break;
            case MdInlineKind.softBreak: b.put(" "); break;
            case MdInlineKind.hardBreak: b.put("/"); break;
            }
        }
        return b.data;
    }

    private string inl(string s) { return show(parseInlines(s)); }
}

unittest
{
    // Emphasis, strong, strikethrough, code.
    assert(inl("a *b* c") == "a *b* c");
    assert(inl("a **b** c") == "a **b** c");
    assert(inl("a _b_ c") == "a *b* c");
    assert(inl("***both***") == "***both***" || inl("***both***") == "*" ~ "**both**" ~ "*");
    assert(inl("**a *b* c**") == "**a *b* c**");
    assert(inl("snake_case_name") == "snake_case_name");
    assert(inl("2 * 3 * 4") == "2 * 3 * 4");
    assert(inl("~~gone~~") == "~~gone~~");
    assert(inl("`a *b*`") == "`a *b*`");
    assert(inl("`` a`b ``") == "`a`b`");
    assert(inl("\\*not\\*") == "*not*");
    assert(inl("*unclosed") == "*unclosed");
}

unittest
{
    // Links, images, autolinks, bare URLs, references.
    assert(inl("[fltk](https://www.fltk.org/)") == "[fltk](https://www.fltk.org/)");
    assert(inl("[a *b*](x.md \"t\")") == "[a *b*](x.md)");
    assert(inl("![pic](img/a.png)") == "![pic](img/a.png)");
    assert(inl("<https://dlang.org>") == "[https://dlang.org](https://dlang.org)");
    assert(inl("see https://dlang.org.") == "see [https://dlang.org](https://dlang.org).");
    assert(inl("a<br>b") == "a/b");
    assert(inl("a <!-- hidden --> b") == "a  b");
    auto refs = ["ref": MdLinkRef("target.md", "")];
    assert(show(parseInlines("[text][ref] and [ref]", refs)) == "[text](target.md) and [ref](target.md)");
    assert(inl("[no ref]") == "[no ref]");
    assert(inl("&copy; &amp; &#65;") == "© & A");
}

unittest
{
    // Line breaks.
    assert(inl("a  \nb") == "a/b");
    assert(inl("a\\\nb") == "a/b");
    assert(inl("a\nb") == "a b");
}

unittest
{
    // Headings, paragraphs, rules, code blocks.
    auto d = parseMarkdown("# Title #\n\nSome *text*\nmore.\n\nSub\n---\n\n***\n\n```d\nvoid main() {}\n```\n\n    indented\n");
    assert(d.children.length == 6);
    assert(d.children[0].kind == MdBlockKind.heading && d.children[0].level == 1);
    assert(show(d.children[0].inlines) == "Title");
    assert(d.children[0].id == "title");
    assert(d.children[1].kind == MdBlockKind.paragraph);
    assert(show(d.children[1].inlines) == "Some *text* more.");
    assert(d.children[2].kind == MdBlockKind.heading && d.children[2].level == 2);
    assert(d.children[3].kind == MdBlockKind.rule);
    assert(d.children[4].kind == MdBlockKind.codeBlock && d.children[4].info == "d");
    assert(d.children[4].text == "void main() {}\n");
    assert(d.children[5].kind == MdBlockKind.codeBlock && d.children[5].text == "indented\n");
}

unittest
{
    // Lists: tight, loose, nested, ordered.
    auto d = parseMarkdown("- a\n- b\n  - c\n- d\n\n1. one\n2. two\n\n3) x\n\n4) y\n");
    assert(d.children.length == 3);
    auto l = d.children[0];
    assert(l.kind == MdBlockKind.list && !l.ordered && l.tight);
    assert(l.children.length == 3);
    assert(l.children[1].children.length == 2);
    assert(l.children[1].children[1].kind == MdBlockKind.list);
    auto o = d.children[1];
    assert(o.ordered && o.start == 1 && o.tight && o.children.length == 2);
    auto loose = d.children[2];
    assert(loose.ordered && loose.start == 3 && !loose.tight && loose.children.length == 2);

    // A lazy continuation line stays in its item.
    auto lazy_ = parseMarkdown("- first line\ncontinued\n- second\n");
    assert(lazy_.children.length == 1 && lazy_.children[0].children.length == 2);
    assert(show(lazy_.children[0].children[0].children[0].inlines) == "first line continued");
}

unittest
{
    // Block quotes and tables.
    auto d = parseMarkdown("> quoted\nlazy\n\n| A | B |\n|:--|--:|\n| 1 | `x\\|y` |\n| 2 |\n");
    assert(d.children.length == 2);
    assert(d.children[0].kind == MdBlockKind.quote);
    assert(show(d.children[0].children[0].inlines) == "quoted lazy");
    auto t = d.children[1];
    assert(t.kind == MdBlockKind.table);
    assert(t.aligns == [MdAlign.left, MdAlign.right]);
    assert(t.rows.length == 3);
    assert(show(t.rows[1][1]) == "`x|y`");
    auto esc = parseMarkdown("| a | b |\n|---|---|\n| Ctrl+\\` | c |\n").children[0];
    assert(esc.rows[1].length == 2 && show(esc.rows[1][0]) == "Ctrl+`" && show(esc.rows[1][1]) == "c");
    assert(t.rows[2].length == 2 && t.rows[2][1].length == 0);
}

unittest
{
    // Reference definitions are hidden, also the [//]: # comment idiom;
    // HTML comments are skipped.
    auto d = parseMarkdown("# T\n\n[//]: # (a note)\n\n<!-- x\ny -->\n\nSee [the docs][d].\n\n[d]: docs/README.md\n");
    assert(d.children.length == 2);
    assert(show(d.children[1].inlines) == "See [the docs](docs/README.md).");
}

unittest
{
    // Heading ids, as GitHub makes them.
    assert(headingSlug("Where fldtk is") == "where-fldtk-is");
    assert(headingSlug("1. Opening a terminal") == "1-opening-a-terminal");
    assert(headingSlug("C++ & D: `code`") == "c--d-code");
    auto d = parseMarkdown("## Notes\n\n## Notes\n");
    assert(d.children[0].id == "notes" && d.children[1].id == "notes-1");
}

unittest
{
    // Links don't nest; raw HTML and autolinks bind before brackets.
    assert(inl("[foo [bar](/uri)](/uri)") == "[foo [bar](/uri)](/uri)");
    assert(inl("![[[foo](uri1)](uri2)](uri3)") == "![[foo](uri2)](uri3)");
    assert(inl("[foo <bar attr=\"](baz)\">") == "[foo ");
    assert(inl("[a](<b)c") == "[a](<b)c");
    assert(inl("[link](/url \"title \\\"&quot;\")") == "[link](/url)");
    assert(inl("<img src=\"a.png\" alt=\"A\">") == "![A](a.png)");
    assert(inl("<m:abc> <foo.bar> <a@b.c>") == "<m:abc> <foo.bar> [a@b.c](mailto:a@b.c)");
    assert(inl("&HilbertSpace; &ngE; &nosuch;") == "ℋ ≧̸ &nosuch;");
}

unittest
{
    // Definitions over several lines; labels fold case fully.
    auto d = parseMarkdown("[foo]:\n/url\n  'the title'\n[ẞ]: /ss\n\n[foo] [SS]\n");
    assert(d.children.length == 1);
    assert(show(d.children[0].inlines) == "[foo](/url) [SS](/ss)");
    assert(d.children[0].inlines[0].title == "the title");
    assert(parseMarkdown("[foo]: <bar>(baz)\n").children[0].kind == MdBlockKind.paragraph);
}

unittest
{
    // A rule ends a list; lazy lines are only paragraph text; an item
    // starts with at most one blank line.
    auto d = parseMarkdown("* a\n* * *\n* b\n");
    assert(d.children.length == 3 && d.children[1].kind == MdBlockKind.rule);
    d = parseMarkdown("> foo\nbar\n===\n");
    assert(d.children.length == 1 && show(d.children[0].children[0].inlines) == "foo bar ===");
    d = parseMarkdown(">     code\n    more\n");
    assert(d.children.length == 2 && d.children[1].kind == MdBlockKind.codeBlock);
    d = parseMarkdown("   - d\n    - e\n");
    assert(show(d.children[0].children[0].children[0].inlines) == "d - e");
    d = parseMarkdown("-\n\n  foo\n");
    assert(d.children.length == 2 && d.children[0].children[0].children.length == 0);
}

unittest
{
    // Every block knows the source lines it came from, nested ones too.
    auto d = parseMarkdown("# Title\n\nOne\ntwo\n\n> quoted\n> more\n\n- a\n- b\n\n  b's paragraph\n\n"
        ~ "```D\ncode\n```\n| x | y |\n|---|---|\n| 1 | 2 |\n");
    auto c = d.children;
    assert(c.length == 6);
    assert(c[0].kind == MdBlockKind.heading && c[0].line == 0 && c[0].lineCount == 1);
    assert(c[1].kind == MdBlockKind.paragraph && c[1].line == 2 && c[1].lineCount == 2);
    assert(c[2].kind == MdBlockKind.quote && c[2].line == 5 && c[2].lineCount == 2);
    assert(c[2].children[0].line == 5);
    auto list = c[3];
    assert(list.kind == MdBlockKind.list && list.line == 8);
    assert(list.children[0].line == 8 && list.children[1].line == 9);
    assert(list.children[1].children[1].kind == MdBlockKind.paragraph);
    assert(list.children[1].children[1].line == 11);
    assert(c[4].kind == MdBlockKind.codeBlock && c[4].line == 13 && c[4].lineCount == 3);
    assert(c[5].kind == MdBlockKind.table && c[5].line == 16 && c[5].lineCount == 3);
}

version (unittest)
{
    // Checks the places of every inline of `d` against `source`: each
    // byte of a text or code inline is the byte at its place (or, for a
    // character reference, its place starts with '&'; a space can be a
    // tab expanded or a code span's line break), the places
    // increase, and an inline's markup lies within its start and end.
    private void checkPlaces(string source, const(MdInline)[] list, int lo = 0, int hi = int.max)
    {
        import std.format : format;
        foreach (ref i; list)
        {
            assert(i.start >= lo && i.end <= hi && i.start <= i.end,
                format("%s %s..%s outside %s..%s", i.kind, i.start, i.end, lo, hi));
            final switch (i.kind)
            {
            case MdInlineKind.text, MdInlineKind.code:
                assert(i.at.length == i.text.length);
                foreach (k, a; i.at)
                {
                    assert(a >= i.start && a < i.end, format("%s: place %s of %s", i.text, a, k));
                    assert(source[a] == i.text[k] || source[a] == '&'
                        || (i.text[k] == ' ' && source[a] == '\t')
                        || (i.kind == MdInlineKind.code && i.text[k] == ' ' && source[a] == '\n'),
                        format("%s: byte %s is '%s' at %s", i.text, k, source[a], a));
                    if (k) assert(a >= i.at[k - 1]);
                }
                break;
            case MdInlineKind.image:
                assert(i.at.length == i.text.length);
                break;
            case MdInlineKind.emphasis, MdInlineKind.strong, MdInlineKind.strike, MdInlineKind.link:
                checkPlaces(source, i.children, i.start, i.end);
                break;
            case MdInlineKind.softBreak, MdInlineKind.hardBreak:
                break;
            }
        }
    }

    private void checkBlockPlaces(string source, const MdBlock b)
    {
        if (b.kind == MdBlockKind.codeBlock)
        {
            import std.format : format;
            assert(b.textAt.length == b.text.length);
            foreach (k, a; b.textAt)
                assert(b.text[k] == '\n' ? (source[a] == '\n' || source[a] == '\r')
                    : source[a] == b.text[k] || (b.text[k] == ' ' && source[a] == '\t'),
                    format("code byte %s is '%s' at %s", k, source[a], a));
        }
        checkPlaces(source, b.inlines);
        foreach (row; b.rows) foreach (cell; row) checkPlaces(source, cell);
        foreach (c; b.children) checkBlockPlaces(source, c);
    }
}

unittest
{
    // Every inline knows where it was written.
    string src = "# A *head*\n\nSome **bold** and _it_ text,\nan escaped \\* star, &amp; `a  code`\n"
        ~ "with ~~gone~~, a [link *x*](u.md), ![pic](p.png), <https://d.org> and https://e.org.\n\n"
        ~ "> quoted **q**\nlazy *l*\n\n- item **one**\n  more\n- two\n\n  1. nested `n`\n\n"
        ~ "| H **1** | `x\\|y` |\n|---|---|\n| c\\|d | *e* |\n\n"
        ~ "Setext *s*\n===\n\nA\ttab *t*\r\nCR LF **c**  \r\nbreak\\\nnext\n\n"
        ~ "```D\nint x;\n\n  y();\n```\n\n    indented\n\n    code\n\n> ```\n> q\n>\n> ```\n";
    auto d = parseMarkdown(src);
    checkBlockPlaces(src, d);

    // Some places exactly.
    auto p = d.children[1].inlines;
    assert(p[1].kind == MdInlineKind.strong && src[p[1].start .. p[1].end] == "**bold**");
    assert(p[3].kind == MdInlineKind.emphasis && src[p[3].start .. p[3].end] == "_it_");
    auto bold = p[1].children[0];
    assert(src[bold.at[0] .. bold.at[$ - 1] + 1] == "bold");
    MdInline find(const(MdInline)[] list, MdInlineKind kind)
    {
        foreach (ref i; list) if (i.kind == kind) return cast(MdInline) i;
        assert(0);
    }
    assert(src[find(p, MdInlineKind.link).start .. find(p, MdInlineKind.link).end] == "[link *x*](u.md)");
    assert(src[find(p, MdInlineKind.image).start .. find(p, MdInlineKind.image).end] == "![pic](p.png)");
    auto code = find(p, MdInlineKind.code);
    assert(src[code.start .. code.end] == "`a  code`" && code.text == "a  code");

    // An escaped star has the place of the star; &amp; that of the '&'.
    MdInline text;
    foreach (ref i; p) if (i.kind == MdInlineKind.text && i.text.canFind("escaped")) text = cast(MdInline) i;
    auto star = text.text.indexOf('*');
    assert(src[text.at[star] - 1 .. text.at[star] + 1] == "\\*");
    auto amp = text.text.indexOf('&');
    assert(src[text.at[amp] .. text.at[amp] + 5] == "&amp;");

    // A tab, expanded to spaces, keeps the tab's place for each of them.
    foreach (b; d.children)
        if (b.kind == MdBlockKind.paragraph && plainText(b.inlines).startsWith("A"))
        {
            auto t = b.inlines[0];
            assert(t.text.startsWith("A   tab ") && src[t.at[1]] == '\t' && t.at[1] == t.at[3]);
        }

    // A standalone parseInlines() counts from the start of its text.
    auto s = parseInlines("ab **c**");
    assert(s[1].start == 3 && s[1].end == 8 && s[1].children[0].at == [5]);
    assert(plainAt(s) == [0, 1, 2, 5]);
}
