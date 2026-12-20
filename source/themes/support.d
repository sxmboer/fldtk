/**
 * fldtk-themes' working parts; the window is `designer.fl`.
 *
 * The theme being designed is `designed`. The controls of the whole
 * theme are bound to it, those of one part to `edit`, a copy of that
 * part's `BoxParams`; `themeChanged()` and `partEdited()` make it the
 * theme of the program, so the designer's own window shows it as it is
 * edited. With `linked` on, a change to a part's parameter goes to all
 * three parts. Themes are read and written with `fl.theme`'s `loadTheme()`
 * and `saveTheme()`, in the user's `theme.prefs`.
 */
module support;

import fl;
import presets : presets;
import std.algorithm : clamp, max, min;
import std.format : format;
import std.math : abs, round;
import std.uni : icmp;

// ---------------------------------------------------------------------
// The theme being designed
// ---------------------------------------------------------------------

/// The theme being designed.
Theme designed;

/// The part the part controls edit (`BoxPart`), and a copy of its
/// parameters for those controls to bind to.
int part;
BoxParams edit;

/// Whether a change to a part's parameter goes to all three parts.
bool linked;

static this()
{
    designed = builtinTheme("modern");
    edit = designed.parts[part];
}

/// Makes `designed` the look of the program, after a whole-theme control
/// changed it.
void themeChanged()
{
    if (fontChoice !is null) fontChoice.select(designed.fontName);
    theme(designed);
}

/// Copies `edit` into `designed` and shows it, after a part control
/// changed it. With `linked` on, the parameters that changed are set in
/// the other parts too; the others keep theirs.
void partEdited()
{
    const old = designed.parts[part];
    designed.parts[part] = edit;
    if (linked)
        foreach (i, ref p; designed.parts)
        {
            if (i == part) continue;
            static foreach (m; __traits(allMembers, BoxParams))
                if (__traits(getMember, edit, m) != __traits(getMember, old, m))
                    __traits(getMember, p, m) = __traits(getMember, edit, m);
        }
    themeChanged();
}

/// Makes `p` the part the part controls edit.
void selectPart(int p)
{
    part = clamp(p, 0, cast(int) BoxPart.max);
    edit = designed.parts[part];
    themeChanged();
}

/**
 * Fills choice `c` with the themes to start from, a submenu per group:
 * the built-in ones, the user's own (when there are any), then the
 * look-alikes of `presets.d`. Picking one starts from it
 * (`startFrom()`). `select` is the path of the item to show, such as
 * "Built-in/modern".
 */
void fillStart(Choice c, Input nameInput, string select)
{
    c.clear();
    void item(string group, string name, Theme t, bool own)
    {
        c.add(group ~ "/" ~ name, 0, (Widget) { startFrom(t, own ? name : "", nameInput); });
    }
    foreach (n; themeNames)
        item("Built-in", n, builtinTheme(n), false);
    foreach (n; userThemeNames())
    {
        Theme t;
        if (loadTheme(n, t)) item("Yours", n, t, true);
    }
    foreach (p; presets())
        item(p.group, p.name, p.theme, false);
    int i = c.findIndex(select);
    c.value(i >= 0 ? i : c.findIndex("Built-in/modern"));
}

/// Replaces `designed` with `t`. `name`, the name of a theme of the
/// user's, goes into `nameInput`, ready to be saved again under it.
void startFrom(Theme t, string name, Input nameInput)
{
    designed = t;
    edit = designed.parts[part];
    nameInput.value(name);
    themeChanged();
}

/// Saves `designed` under the name in `nameInput`, asking before it
/// replaces a theme, and lists it in `start`.
void saveDesigned(Input nameInput, Choice start)
{
    import std.string : strip;
    string n = nameInput.value().strip;
    if (!isUserThemeName(n))
    {
        alert(n.length ? format("\"%s\" can't name a theme. A name has letters, digits, spaces, "
                              ~ "'-' and '_', starts with a letter or digit, and is not "
                              ~ "classic, modern, dark, flat, none or custom.", n)
                       : "Type a name for the theme first.");
        return;
    }
    foreach (u; userThemeNames())
        if (icmp(u, n) == 0)
        {
            if (choice(format("Replace the theme %s?", u), "Cancel", "Replace", null) != 1) return;
            break;
        }
    if (!saveTheme(n, designed))
    {
        alert("The theme could not be saved: theme.prefs could not be written.");
        return;
    }
    fillStart(start, nameInput, "Yours/" ~ n);
}

// ---------------------------------------------------------------------
// The theme's font
// ---------------------------------------------------------------------

/// The font choice of the window, kept showing `designed.fontName`.
private FontChoice fontChoice;

/**
 * Picks the theme's font: "Default", the system's own, or a family
 * installed on this machine. Picking one sets `designed.fontName` and
 * shows the theme with it.
 */
class FontChoice : Choice
{
    private string[] families_; // [0] is "" for Default

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        families_ = [""] ~ fontFamilies();
        add("Default", 0, null);
        foreach (f; families_[1 .. $]) addItem(f);
        callback((Widget)
        {
            if (value() >= 0 && value() < families_.length)
            {
                designed.fontName = families_[value()];
                themeChanged();
            }
        });
        fontChoice = this;
        select(designed.fontName);
    }

    // Adds family `f` as an item, its `/`, `\` and `&` shown as they are.
    private void addItem(string f)
    {
        import std.array : replace;
        add(f.replace("\\", "\\\\").replace("/", "\\/").replace("&", "&&"), 0, null);
    }

    /// Selects family `name`; one not in the list is added to it, so a
    /// theme made on another machine shows its font.
    void select(string name)
    {
        foreach (i, f; families_)
            if (icmp(f, name) == 0)
            {
                if (value() != i) value(cast(int) i);
                return;
            }
        families_ ~= name;
        addItem(name);
        value(cast(int) families_.length - 1);
    }
}

/// Copies `designed` to the clipboard as D source, ready to paste into
/// a program that calls `theme(t)`.
void copyAsD()
{
    fl.core.copy(themeSource(designed), 1);
}

/// Theme colour `c` as D source: 0xRRGGBB, or rgba() for one that isn't
/// opaque.
private string colorSource(uint c)
{
    return alphaOf(c) < 1 ? format("rgba(0x%06x, %.3g)", c & 0xffffff, alphaOf(c))
                          : format("0x%06x", c);
}

/// `t` as D source: a `Theme` built in one struct initialiser, one
/// block per part, and the call that puts it in place.
string themeSource(const ref Theme t)
{
    string o = "Theme t =\n{\n";
    o ~= format("    lightAngle: %g, blur: %g, focusWidth: %g, focusSize: %g,\n",
                t.lightAngle, t.blur, t.focusWidth, t.focusSize);
    o ~= format("    background: 0x%06x, selection: 0x%06x, focusColor: %s,\n",
                t.background, t.selection, colorSource(t.focusColor));
    if (t.fontName.length) o ~= format("    fontName: %(%s%),\n", [t.fontName]);
    o ~= format("    text: 0x%06x,\n", t.text);
    o ~= "    parts:\n    [\n";
    foreach (i, name; ["button", "field", "frame"])
    {
        const p = t.parts[i];
        o ~= format("        { // %s\n", name);
        o ~= format("            face: %s, radius: %g, relief: %g,\n",
                    colorSource(p.face), p.radius, p.relief);
        o ~= format("            bevel: %g, light: %g, dark: %g,\n", p.bevel, p.light, p.dark);
        o ~= format("            press: %g, hover: %g, drop: %g, dropAlpha: %g,\n",
                    p.press, p.hover, p.drop, p.dropAlpha);
        o ~= format("            border: %s, borderWidth: %g, hoverBorder: %s,\n",
                    colorSource(p.border), p.borderWidth, colorSource(p.hoverBorder));
        o ~= "        },\n";
    }
    o ~= "    ],\n};\ntheme(t);\n";
    return o;
}

// ---------------------------------------------------------------------
// Random themes
// ---------------------------------------------------------------------

private ubyte toByte(double v) { return cast(ubyte) clamp(cast(int)(v * 255 + 0.5), 0, 255); }

private uint hexOf(Rgb v)
{
    return (cast(uint) toByte(v.r) << 16) | (cast(uint) toByte(v.g) << 8) | toByte(v.b);
}

/// A colour from hue (degrees), saturation and lightness (0..1), as 0xRRGGBB.
uint hsl(double h, double s, double l)
{
    h = ((h % 360) + 360) % 360;
    double c = (1 - abs(2 * l - 1)) * s;
    double x = c * (1 - abs((h / 60) % 2 - 1));
    double m = l - c / 2;
    double r = 0, g = 0, b = 0;
    if (h < 60)       { r = c; g = x; }
    else if (h < 120) { r = x; g = c; }
    else if (h < 180) { g = c; b = x; }
    else if (h < 240) { g = x; b = c; }
    else if (h < 300) { r = x; b = c; }
    else              { r = c; b = x; }
    return hexOf(Rgb(r + m, g + m, b + m));
}

/// `c` moved toward white (t > 0) or black (t < 0).
uint shade(uint c, double t)
{
    return hexOf(t >= 0 ? mix(rgb(c), Rgb(1, 1, 1), t) : mix(rgb(c), Rgb(0, 0, 0), -t));
}

/// Perceived brightness of 0xRRGGBB, 0..1.
double luminance(uint c)
{
    Rgb v = rgb(c);
    return 0.2126 * v.r + 0.7152 * v.g + 0.0722 * v.b;
}

/// A text colour that reads on `face`.
uint textFor(uint face) { return luminance(face) > 0.55 ? 0x1c1c1c : 0xf0f0f0; }

/**
 * A new theme to start from. Not every number is random: the choices
 * hang together, so the result looks designed. One hue tints the
 * background and the faces, the selection colour is that hue or one
 * that goes with it, one corner radius and one bevel serve all parts,
 * the light comes from within 30° of the top, and the text colour is
 * picked to read on the background, with faces as light (or as dark)
 * as the background so it reads on them too. A quarter of the themes
 * get buttons in a pale (or deep) shade of the selection colour.
 */
Theme randomTheme()
{
    import std.random : choice, uniform, uniform01;

    Theme t = builtinTheme("modern");
    immutable dark = uniform01() < 0.35;
    immutable hue = uniform(0.0, 360.0);
    immutable tint = uniform(0.0, 0.2);
    immutable accent = hue + [0.0, 30, 150, 180, 210].choice;

    t.lightAngle = round(uniform(-30.0, 30.0));
    t.blur = round(uniform(1.0, 8.0) * 2) / 2;
    t.focusWidth = [1.0, 1.5, 2, 2, 3].choice;
    t.focusSize = [-3.0, -3, -4, -2].choice;
    t.background = hsl(hue, tint, dark ? uniform(0.12, 0.20) : uniform(0.90, 0.97));
    t.selection = hsl(accent, uniform(0.55, 0.85), dark ? 0.62 : 0.50);
    t.focusColor = t.selection;
    t.text = textFor(t.background);

    immutable double radius = [0.0, 2, 3, 4, 6, 8, 12, 16].choice;
    immutable double relief = uniform01() < 0.4 ? 0 : uniform(0.03, 0.16);
    immutable double bevel = [0.0, 0, 1, 1, 2].choice;
    immutable double drop = uniform01() < 0.5 ? 0 : uniform(1.0, 3.0);
    immutable double dropAlpha = drop == 0 ? 0 : uniform(0.08, dark ? 0.45 : 0.22);
    immutable double borderWidth = [0.0, 1, 1, 1, 1.5].choice;

    BoxParams b;
    immutable accentButtons = uniform01() < 0.25;
    b.face = accentButtons ? hsl(accent, uniform(0.4, 0.7), dark ? 0.30 : 0.88)
                           : hsl(hue, tint, dark ? uniform(0.24, 0.32) : uniform(0.86, 1.0));
    b.radius = radius;
    b.relief = relief;
    b.bevel = bevel;
    b.light = bevel > 0 ? (dark ? uniform(0.1, 0.3) : uniform(0.4, 0.9)) : 0;
    b.dark = bevel > 0 ? uniform(0.1, 0.5) : 0;
    b.press = uniform(0.05, 0.18);
    b.hover = !dark && luminance(b.face) > 0.9 ? -uniform(0.02, 0.05) : uniform(0.04, 0.10);
    b.drop = drop;
    b.dropAlpha = dropAlpha;
    b.border = shade(b.face, dark ? -0.45 : -uniform(0.25, 0.40));
    b.borderWidth = borderWidth;
    b.hoverBorder = uniform01() < 0.5 ? t.selection : b.border;

    BoxParams f;
    f.face = dark ? shade(t.background, -0.25) : hsl(hue, tint / 2, uniform(0.97, 1.0));
    f.radius = min(radius, 8.0);
    f.bevel = bevel > 0 ? 1 : 0;
    f.dark = bevel > 0 ? uniform(0.08, 0.35) : 0;
    f.border = shade(f.face, dark ? -0.5 : -0.3);
    f.borderWidth = max(borderWidth, bevel > 0 ? 0.0 : 1.0);
    f.hoverBorder = t.selection;

    BoxParams r;
    r.face = shade(t.background, dark ? 0.05 : (uniform01() < 0.5 ? 0.4 : -0.03));
    r.radius = radius + [2.0, 4, 6].choice;
    r.drop = drop;
    r.dropAlpha = dropAlpha / 2;
    r.border = shade(r.face, dark ? -0.35 : -0.12);
    r.borderWidth = 1;
    r.hoverBorder = r.border;

    t.parts[BoxPart.button] = b;
    t.parts[BoxPart.field] = f;
    t.parts[BoxPart.frame] = r;
    return t;
}

/// Replaces `designed` with a new random theme.
void randomize(Input nameInput)
{
    designed = randomTheme();
    edit = designed.parts[part];
    nameInput.value("");
    themeChanged();
}

// ---------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------

/// Every state of every part side by side, drawn with `drawThemedBox()`
/// in the theme in use: a row per part, a column per state. A part
/// shows only the states it has: a field is never pressed, and a frame
/// neither lights up, is pressed nor takes the focus.
class StateStrip : Widget
{
    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        box(Boxtype.noBox);
    }

    override void draw()
    {
        immutable string[] states = ["Normal", "Hover", "Pressed", "Focus", "Disabled"];
        immutable string[] parts = ["Button", "Field", "Frame"];
        immutable headW = 60, headH = 18, gap = 6;
        immutable cw = (w() - headW) / cast(int) states.length;
        immutable ch = (h() - headH) / cast(int) parts.length;
        const th = currentTheme();
        immutable themed = themeActive();

        fl_rectf(x(), y(), w(), h(), color());
        fl_font(labelfont(), labelsize());
        fl_color(labelcolor());
        foreach (i, s; states)
            fl_draw(s, x() + headW + cast(int) i * cw, y(), cw, headH, alignCenter);
        foreach (r, pn; parts)
        {
            immutable ry = y() + headH + cast(int) r * ch;
            fl_color(labelcolor());
            fl_draw(pn, x(), ry, headW - gap, ch, alignLeft | alignInside);
            if (!themed) continue;
            immutable bp = cast(BoxPart) r;
            foreach (c; 0 .. states.length)
            {
                if (bp == BoxPart.field && c == 2) continue;
                if (bp == BoxPart.frame && c >= 1 && c <= 3) continue;
                immutable st = [BoxState.normal, BoxState.hover, BoxState.pressed,
                                BoxState.normal, BoxState.disabled][c];
                immutable bx = x() + headW + cast(int) c * cw + gap / 2;
                immutable by = ry + gap / 2;
                drawThemedBox(bx, by, cw - gap, ch - gap, th, th.parts[bp], st, c == 3,
                              bp == BoxPart.field);
                if (bp == BoxPart.frame) continue;
                fl_color(toColor(th.textColor(st)));
                // A field's text starts where a text field puts it.
                immutable dx = bp == BoxPart.field ? fl.core.boxDx(Boxtype.downBox) + 1 : 0;
                fl_draw(bp == BoxPart.button ? "OK" : "Text", bx + dx, by, cw - gap - dx, ch - gap,
                        bp == BoxPart.button ? alignCenter : alignLeft | alignInside);
            }
        }
    }
}

/// A colour well for a colour of the theme; click it to pick a colour.
/// With `alpha`, the colour's opacity is picked too, and a colour that
/// isn't opaque shows over a checkerboard.
class Swatch : Button
{
    uint* target;
    bool alpha;

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        box(Boxtype.downBox);
        alignment(alignTopLeft);
    }

    override void draw()
    {
        drawBox();
        immutable uint v = target ? *target : 0xffffff;
        immutable X = x() + 4, Y = y() + 4, W = w() - 8, H = h() - 8;
        immutable a = alpha ? alphaOf(v) : 1.0;
        if (a >= 1)
        {
            fl_rectf(X, Y, W, H, toColor(rgb(v)));
            return;
        }
        enum sq = 5;
        pushClip(X, Y, W, H);
        for (int j = 0; j * sq < H; j++)
            for (int i = 0; i * sq < W; i++)
            {
                immutable back = (i + j) % 2 ? Rgb(0.6, 0.6, 0.6) : Rgb(0.8, 0.8, 0.8);
                fl_rectf(X + i * sq, Y + j * sq, sq, sq, toColor(mix(back, rgb(v), a)));
            }
        popClip();
    }
}

/// Opens the colour chooser for `s`. Every colour tried is put in the
/// swatch's target at once and `update` called, so the theme shows it
/// while it is being picked; on Cancel the colour goes back. Returns
/// true when a colour was picked.
bool pickColor(Swatch s, void delegate() update)
{
    if (s.target is null) return false;
    uint v = *s.target;
    ubyte r = (v >> 16) & 0xff, g = (v >> 8) & 0xff, b = v & 0xff;
    void set(uint c)
    {
        *s.target = c;
        s.redraw();
        update();
    }
    if (s.alpha)
    {
        ubyte a = toByte(alphaOf(v));
        return colorChooser(s.label(), r, g, b, a, 2, (ubyte r, ubyte g, ubyte b, ubyte a)
            { set(rgba((r << 16) | (g << 8) | b, a / 255.0)); }) != 0;
    }
    return colorChooser(s.label(), r, g, b, 2, (ubyte r, ubyte g, ubyte b)
        { set((r << 16) | (g << 8) | b); }) != 0;
}
