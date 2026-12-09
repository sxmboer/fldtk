/**
 * The pieces of a design's generated code that the programmer writes:
 * a Code node's text, a widget's or menu item's callback, a widget's
 * `setup` and `finalize` code, and each node's comment. Each is an
 * editable piece of the generated code (`fluid.code_piece`), and the
 * Code Editor edits them in place there (`fluid.code_editing`): this
 * module turns such a block of generated code back into the node's own
 * text and stores it.
 *
 * In the generated code a block is indented to its place, ends with a
 * newline, and in `setup` and `finalize` code the widget is called by
 * its generated name where the node's text says `o`.
 *
 * A widget's name is edited the same way, in its construction line
 * (an editable piece of kind `BlockKind.name`); a new name is renamed in all the project's code
 * (`renameInProject()`). So are the constructor's arguments there
 * (`BlockKind.args`): the widget's position, size and label
 * (`setCtorArgs()`), a Conditional node's header, in its line before
 * the opening brace, and a named Function's signature and return type.
 * A new function name is renamed in all the project's code too. So are
 * a Class node's name and base class; a new class name is renamed
 * wherever the project names the class (`renameClassInProject()`).
 */
module fluid.code_block;

import std.format : format;
import std.string : indexOf;

import fluid.code_highlight : renameIdentifier;
import fluid.code_node : CodeNode;
import fluid.comment_node : CommentNode;
import fluid.conditional_node : ConditionalNode;
import fluid.function_node : FunctionNode;
import fluid.class_node : ClassNode;
import fluid.group_node : GroupNode;
import fluid.node : Node;
import fluid.widget_node : WidgetNode;
import fluid.window_node : WindowNode;

/// The kind of a block of the programmer's code.
enum BlockKind : ubyte
{
    /// A Code node's text.
    code,
    /// A menu item's callback.
    menuCallback,
    /// A widget's callback.
    widgetCallback,
    /// A widget's `setup` code.
    setup,
    /// A widget's `finalize` code.
    finalize,
    /// A widget's name, in its construction line.
    name,
    /// A widget's position, size and label: its constructor's arguments.
    args,
    /// A node's comment, or a Comment node's text: the lines of the
    /// generated comment.
    comment,
    /// A Conditional node's header (`if (x > 0)`, `version (Windows)`),
    /// in its line before the opening brace.
    header,
    /// A named Function's name and parameters (`calculate(int n)`).
    signature,
    /// A named Function's return type.
    returnType,
    /// A Class node's name.
    className,
    /// A Class node's base class, after `:`.
    baseClass,
}

/// Removes up to `indent` leading spaces or tabs from every line of
/// `block`.
string unindentBlock(string block, size_t indent)
{
    string result;
    size_t i = 0;
    while (i < block.length)
    {
        size_t skipped = 0;
        while (skipped < indent && i < block.length && (block[i] == ' ' || block[i] == '\t'))
        {
            i++;
            skipped++;
        }
        auto nl = block.indexOf('\n', i);
        size_t end = nl < 0 ? block.length : nl + 1;
        result ~= block[i .. end];
        i = end;
    }
    return result;
}

/// A node stores its code without a trailing newline; a block in the
/// generated code has one.
private string stripOneNewline(string s)
{
    if (s.length >= 2 && s[$ - 2 .. $] == "\r\n") return s[0 .. $ - 2];
    if (s.length >= 1 && s[$ - 1] == '\n') return s[0 .. $ - 1];
    return s;
}

/// What the code writer calls widget `n` in generated code: its own
/// name, else `w` for a window, `g<depth>` for an unnamed group (depth
/// counted in groups, `n` included), else `o`. See `selfRef()` in
/// `code_writer.d`.
private string generatedName(WidgetNode n)
{
    if (n.instanceName.length) return n.instanceName;
    if (cast(WindowNode) n) return "w";
    if (cast(GroupNode) n)
    {
        int depth = 0;
        for (Node p = n; p !is null; p = p.parent)
            if (cast(GroupNode) p) depth++;
        return format("g%d", depth);
    }
    return "o";
}

/// A widget's `setup` and `finalize` code as the node stores it, from
/// the generated code, which calls the widget by its generated name
/// (`translateOwnSlot()` in `code_writer.d`) where the node says `o`.
private string setupFromGenerated(WidgetNode n, string generated)
{
    string name = generatedName(n);
    return name == "o" ? generated : renameIdentifier(generated, name, "o");
}

/// The node's own text for block `text` of kind `kind`, as it stands in
/// the generated code, indented by `indent` characters.
string blockToNodeText(Node n, BlockKind kind, string text, int indent)
{
    if (kind >= BlockKind.name && kind != BlockKind.comment) return text;
    string s = stripOneNewline(unindentBlock(text, indent));
    if (kind == BlockKind.setup || kind == BlockKind.finalize)
        if (auto wn = cast(WidgetNode) n)
            s = setupFromGenerated(wn, s);
    return s;
}

/// The node's text of kind `kind`: what `setBlockText()` sets.
string blockText(Node n, BlockKind kind)
{
    final switch (kind)
    {
        case BlockKind.code:
            return n.instanceName;
        case BlockKind.menuCallback, BlockKind.widgetCallback:
            return n.callback;
        case BlockKind.setup:
            if (auto wn = cast(WidgetNode) n) return wn.setupCode;
            return null;
        case BlockKind.finalize:
            if (auto wn = cast(WidgetNode) n) return wn.finalizeCode;
            return null;
        case BlockKind.name:
            return n.instanceName;
        case BlockKind.args:
            if (auto wn = cast(WidgetNode) n) return ctorArgsText(wn);
            return null;
        case BlockKind.comment:
            return cast(CommentNode) n ? n.instanceName : n.comment;
        case BlockKind.header:
            return cast(ConditionalNode) n ? n.instanceName : null;
        case BlockKind.signature:
            return cast(FunctionNode) n ? n.instanceName : null;
        case BlockKind.returnType:
            if (auto fn = cast(FunctionNode) n) return fn.returnType;
            return null;
        case BlockKind.className:
            return cast(ClassNode) n ? n.instanceName : null;
        case BlockKind.baseClass:
            if (auto cn = cast(ClassNode) n) return cn.baseClass;
            return null;
    }
}

/// Stores `text` as the node's text of kind `kind`.
void setBlockText(Node n, BlockKind kind, string text)
{
    final switch (kind)
    {
        case BlockKind.code:
            if (cast(CodeNode) n) n.instanceName = text;
            break;
        case BlockKind.menuCallback, BlockKind.widgetCallback:
            n.callback = text;
            break;
        case BlockKind.setup:
            if (auto wn = cast(WidgetNode) n)
            {
                wn.setupCode = text;
                wn.hasSetupCode = text.length > 0;
            }
            break;
        case BlockKind.finalize:
            if (auto wn = cast(WidgetNode) n)
            {
                wn.finalizeCode = text;
                wn.hasFinalizeCode = text.length > 0;
            }
            break;
        case BlockKind.name:
            if (cast(WidgetNode) n) n.instanceName = text;
            break;
        case BlockKind.args:
            if (auto wn = cast(WidgetNode) n) setCtorArgs(wn, text);
            break;
        case BlockKind.comment:
            if (cast(CommentNode) n) n.instanceName = text;
            else n.comment = text;
            break;
        case BlockKind.header:
            if (cast(ConditionalNode) n) n.instanceName = text;
            break;
        case BlockKind.signature:
            if (cast(FunctionNode) n) n.instanceName = text;
            break;
        case BlockKind.returnType:
            if (auto fn = cast(FunctionNode) n) fn.returnType = text;
            break;
        case BlockKind.className:
            if (cast(ClassNode) n) n.instanceName = text;
            break;
        case BlockKind.baseClass:
            if (auto cn = cast(ClassNode) n) cn.baseClass = text;
            break;
    }
}

/// Whether `n` is a top-level window, whose constructor takes only its
/// size: `(w, h)` or `(w, h, label)`.
private bool sizeOnly(WidgetNode n)
{
    import fluid.window_node : isNestedWindow;
    return cast(WindowNode) n !is null && !isNestedWindow(n);
}

/// A widget's constructor arguments as the code writer writes them:
/// `x, y, w, h` (`w, h` for a top-level window), then `, "label"` when
/// it has one.
string ctorArgsText(WidgetNode n)
{
    import std.array : appender;

    string s = sizeOnly(n) ? format("%d, %d", n.w, n.h) : format("%d, %d, %d, %d", n.x, n.y, n.w, n.h);
    if (!n.hasLabel) return s;
    auto a = appender!string();
    foreach (c; n.label)
    {
        if (c == '"') a.put(`\"`);
        else if (c == '\\') a.put(`\\`);
        else if (c == '\n') a.put(`\n`);
        else if (c == '\r') a.put(`\r`);
        else if (c == '\t') a.put(`\t`);
        else a.put(c);
    }
    return s ~ `, "` ~ a.data ~ `"`;
}

/// Reads constructor arguments `text`, as `ctorArgsText()` writes them,
/// into `n`'s position, size and label. Returns false, changing nothing,
/// when `text` isn't such a list: whole numbers (a size of at least 1),
/// then optionally a double-quoted string with D's escapes. With `apply`
/// false it only checks.
bool setCtorArgs(WidgetNode n, string text, bool apply = true)
{
    import std.conv : to, ConvException;
    import std.string : strip;

    // Split at the commas outside the string.
    string[] parts;
    size_t start = 0;
    bool inString = false;
    for (size_t i = 0; i < text.length; i++)
    {
        char c = text[i];
        if (inString)
        {
            if (c == '\\') i++;
            else if (c == '"') inString = false;
        }
        else if (c == '"') inString = true;
        else if (c == ',')
        {
            parts ~= text[start .. i].strip;
            start = i + 1;
        }
    }
    if (inString) return false;
    parts ~= text[start .. $].strip;

    size_t count = sizeOnly(n) ? 2 : 4;
    if (parts.length != count && parts.length != count + 1) return false;
    int[] nums;
    try
        foreach (p; parts[0 .. count]) nums ~= p.to!int;
    catch (ConvException)
        return false;
    if (nums[$ - 2] < 1 || nums[$ - 1] < 1) return false;

    string label;
    bool hasLabel = parts.length > count;
    if (hasLabel)
    {
        string q = parts[count];
        if (q.length < 2 || q[0] != '"' || q[$ - 1] != '"') return false;
        q = q[1 .. $ - 1];
        for (size_t i = 0; i < q.length; i++)
        {
            if (q[i] != '\\') { label ~= q[i]; continue; }
            if (++i >= q.length) return false;
            switch (q[i])
            {
                case 'n': label ~= '\n'; break;
                case 'r': label ~= '\r'; break;
                case 't': label ~= '\t'; break;
                case '"', '\\', '\'': label ~= q[i]; break;
                default: return false;
            }
        }
    }

    if (!apply) return true;
    if (count == 4)
    {
        n.x = nums[0];
        n.y = nums[1];
    }
    n.w = nums[$ - 2];
    n.h = nums[$ - 1];
    n.hasXywh = true;
    n.hasLabel = hasLabel;
    n.label = label;
    return true;
}

/// Whether `s` can name a widget: a D identifier that isn't a keyword.
bool isWidgetName(string s)
{
    import std.algorithm : canFind;
    import std.ascii : isAlpha, isAlphaNum;

    if (s.length == 0 || !(isAlpha(s[0]) || s[0] == '_')) return false;
    foreach (c; s)
        if (!(isAlphaNum(c) || c == '_')) return false;
    static immutable keywords = ["abstract", "alias", "align", "asm", "assert", "auto",
        "body", "bool", "break", "byte", "case", "cast", "catch", "cdouble", "cent", "cfloat",
        "char", "class", "const", "continue", "creal", "dchar", "debug", "default", "delegate",
        "delete", "deprecated", "do", "double", "else", "enum", "export", "extern", "false",
        "final", "finally", "float", "for", "foreach", "foreach_reverse", "function", "goto",
        "idouble", "if", "ifloat", "immutable", "import", "in", "inout", "int", "interface",
        "invariant", "ireal", "is", "lazy", "long", "macro", "mixin", "module", "new", "nothrow",
        "null", "out", "override", "package", "pragma", "private", "protected", "public", "pure",
        "real", "ref", "return", "scope", "shared", "short", "static", "struct", "super",
        "switch", "synchronized", "template", "this", "throw", "true", "try", "typeid",
        "typeof", "ubyte", "ucent", "uint", "ulong", "union", "unittest", "ushort", "version",
        "void", "wchar", "while", "with"];
    return !keywords.canFind(s);
}

/// The name in function signature `sig`: what comes before `(`.
string functionName(string sig)
{
    import std.string : strip;

    auto paren = sig.indexOf('(');
    return (paren < 0 ? sig : sig[0 .. paren]).strip();
}

/// Whether `sig` is a usable function signature: a name (or `this`,
/// `~this`), then parameters in balanced parentheses, on one line.
bool isSignature(string sig)
{
    string name = functionName(sig);
    if (!(isWidgetName(name) || name == "this" || name == "~this")) return false;
    if (sig.indexOf('\n') >= 0 || sig.indexOf('(') < 0) return false;
    int depth;
    foreach (c; sig)
    {
        if (c == '(') depth++;
        else if (c == ')' && --depth < 0) return false;
    }
    return depth == 0;
}

unittest
{
    assert(isSignature("calc(int n)") && isSignature("this()") && isSignature("~this()"));
    assert(isSignature("f(int[] a, void delegate(int) d) const"));
    assert(!isSignature("calc") && !isSignature("calc(int n") && !isSignature("int(x)"));
    assert(!isSignature("") && !isSignature("a()\nb()") && !isSignature("2x()"));
    assert(functionName(" calc (int n)") == "calc");
}

/// Renames identifier `from` to `to` in every piece of D code in
/// `roots` and below: Code node text, callbacks, setup and finalize code,
/// user data, and the headers of Conditional nodes. Text in strings and
/// comments, and member accesses (`x.from`), stay as they are
/// (`renameIdentifier()`).
void renameInProject(Node[] roots, string from, string to)
{
    import fluid.conditional_node : ConditionalNode;

    foreach (n; roots)
    {
        if (cast(CodeNode) n || cast(ConditionalNode) n)
            n.instanceName = renameIdentifier(n.instanceName, from, to);
        n.callback = renameIdentifier(n.callback, from, to);
        if (auto wn = cast(WidgetNode) n)
        {
            wn.setupCode = renameIdentifier(wn.setupCode, from, to);
            wn.finalizeCode = renameIdentifier(wn.finalizeCode, from, to);
            wn.userData = renameIdentifier(wn.userData, from, to);
        }
        renameInProject(n.children, from, to);
    }
}

/// Renames class `from` to `to` everywhere the project names it: in its
/// code (`renameInProject()`), in the Class of every widget set to it, in
/// the base class of other classes, and in Function signatures and
/// return types.
void renameClassInProject(Node[] roots, string from, string to)
{
    renameInProject(roots, from, to);
    void walk(Node[] nodes)
    {
        foreach (n; nodes)
        {
            if (auto wn = cast(WidgetNode) n)
                if (wn.classOverride == from) wn.classOverride = to;
            if (auto cn = cast(ClassNode) n)
                if (cn.baseClass == from) cn.baseClass = to;
            if (auto fn = cast(FunctionNode) n)
            {
                fn.instanceName = renameIdentifier(fn.instanceName, from, to);
                fn.returnType = renameIdentifier(fn.returnType, from, to);
            }
            walk(n.children);
        }
    }
    walk(roots);
}

unittest
{
    import fluid.project_reader : Reader;

    auto roots = new Reader("version 1.0000\nclass Panel {} {}\nclass Big {: {Panel}} {}\n"
        ~ "Function {make(Panel p)} {return_type Panel} {\n  code {auto q = new Panel();} {}\n"
        ~ "  Fl_Box b {xywh {0 0 10 10} class Panel}\n}\n").readProject();
    renameClassInProject(roots, "Panel", "View");
    auto fn = cast(FunctionNode) roots[2];
    assert((cast(ClassNode) roots[1]).baseClass == "View");
    assert(fn.instanceName == "make(View p)" && fn.returnType == "View");
    assert(fn.children[0].instanceName == "auto q = new View();");
    assert((cast(WidgetNode) fn.children[1]).classOverride == "View");
}

unittest
{
    assert(unindentBlock("    a\n      b\n\n    c\n", 4) == "a\n  b\n\nc\n");
    assert(unindentBlock("  a\n    b\n", 4) == "a\nb\n");
    assert(unindentBlock("\ta\n", 1) == "a\n");
}

unittest
{
    // A block of generated code back into the node's text: unindented,
    // without its last newline, and in setup code with `o` again.
    auto code = new CodeNode();
    assert(blockToNodeText(code, BlockKind.code, "        int a;\n        a++;\n", 8) == "int a;\na++;");
    assert(blockToNodeText(code, BlockKind.code, "\n", 8) == "");
    setBlockText(code, BlockKind.code, "x();");
    assert(code.instanceName == "x();" && blockText(code, BlockKind.code) == "x();");

    auto btn = new WidgetNode();
    btn.instanceName = "ok";
    assert(blockToNodeText(btn, BlockKind.setup, "    ok.tooltip = \"hi\";\n", 4) == "o.tooltip = \"hi\";");
    setBlockText(btn, BlockKind.setup, "o.hide();");
    assert(btn.hasSetupCode && btn.setupCode == "o.hide();");
    setBlockText(btn, BlockKind.setup, "");
    assert(!btn.hasSetupCode);
    setBlockText(btn, BlockKind.widgetCallback, "close();");
    assert(btn.callback == "close();" && blockText(btn, BlockKind.widgetCallback) == "close();");
}

unittest
{
    // A new name, renamed in the project's code but not in strings or
    // member accesses.
    assert(isWidgetName("okButton") && isWidgetName("_x1"));
    assert(!isWidgetName("") && !isWidgetName("1x") && !isWidgetName("a b") && !isWidgetName("int"));

    auto btn = new WidgetNode();
    btn.instanceName = "people";
    auto code = new CodeNode();
    code.instanceName = "people.value(2); // people\nwriteln(\"people\", x.people);";
    auto other = new WidgetNode();
    other.callback = "total / people.value";
    btn.addChild(code);
    btn.addChild(other);
    renameInProject([cast(Node) btn], "people", "guests");
    assert(code.instanceName == "guests.value(2); // people\nwriteln(\"people\", x.people);");
    assert(other.callback == "total / guests.value");
    assert(btn.instanceName == "people"); // the name itself is set by the caller
}

unittest
{
    // Constructor arguments back into the widget: position, size, label.
    auto btn = new WidgetNode();
    assert(setCtorArgs(btn, ` 5, 6,40 , 20, "Say \"hi\"\n"`));
    assert(btn.x == 5 && btn.y == 6 && btn.w == 40 && btn.h == 20 && btn.hasXywh);
    assert(btn.hasLabel && btn.label == "Say \"hi\"\n");
    assert(ctorArgsText(btn) == `5, 6, 40, 20, "Say \"hi\"\n"`);
    assert(setCtorArgs(btn, "1, 2, 3, 4") && !btn.hasLabel && btn.w == 3);
    // Not such a list: nothing changes.
    foreach (bad; ["1, 2, 3", "1, 2, 3, 0", "1, 2, x, 4", `1, 2, 3, 4, "open`, `1, 2, 3, 4, "a", 5`, `1, 2, 3, 4, "\q"`])
        assert(!setCtorArgs(btn, bad));
    assert(btn.x == 1 && btn.w == 3 && !btn.hasLabel);

    // A top-level window has a size only.
    auto win = new WindowNode();
    assert(setCtorArgs(win, `300, 200, "Main"`) && win.w == 300 && win.h == 200 && win.label == "Main");
    assert(ctorArgsText(win) == `300, 200, "Main"`);
    assert(!setCtorArgs(win, "1, 2, 3, 4"));
}
