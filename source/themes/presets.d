/**
 * The themes fldtk-themes offers to start from, besides the built-in
 * ones and the user's own: look-alikes of desktops and toolkits through
 * the years, and colour palettes. Each is an approximation in the
 * parameters of one box primitive (`fl.theme`): a light angle, one
 * gradient, one band of edges per side, a border and a drop shadow, per
 * part. They live in the designer only: saved, one becomes a theme of
 * the user's under the name the user gives it.
 */
module presets;

import fl;

/// A theme to start from, listed under `group` as `name`.
struct Preset
{
    string group, name;
    Theme theme;
}

private alias P = BoxParams;

// A theme from its colours and the three parts. `light` is the light
// angle, `blur` the shadow's softness, `ringW` and `ringSize` the focus
// ring's width and size against the box (negative: inside it).
private Theme make(uint background, uint selection, uint text, P button, P field, P frame,
                   double light = 0, double blur = 4, double ringW = 2, double ringSize = -3)
{
    Theme t;
    t.lightAngle = light;
    t.blur = blur;
    t.focusWidth = ringW;
    t.focusSize = ringSize;
    t.background = background;
    t.text = text;
    t.selection = t.focusColor = selection;
    t.parts[BoxPart.button] = button;
    t.parts[BoxPart.field] = field;
    t.parts[BoxPart.frame] = frame;
    return t;
}

// The parameters of a part, in BoxParams' order:
// face, radius, relief, bevel, light, dark, press, hover, drop, dropAlpha,
// border, borderWidth, hoverBorder.

/// Every preset, in the order they are listed.
Preset[] presets()
{
    Preset[] l;
    void add(string group, string name, Theme t) { l ~= Preset(group, name, t); }

    // ----- Windows
    add("Windows", "Windows 3.1", make(0xffffff, 0x000080, 0x000000,
        P(0xc0c0c0, 1, 0, 2, 1.00, 0.50, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        -45, 1, 1, -4));
    add("Windows", "Windows 95", make(0xc0c0c0, 0x000080, 0x000000,
        P(0xc0c0c0, 0, 0, 2, 0.95, 0.60, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xffffff, 0, 0, 2, 0.95, 0.60, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xc0c0c0, 0, 0, 1, 0.95, 0.45, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 1, -4));
    add("Windows", "Windows 2000", make(0xd4d0c8, 0x0a246a, 0x000000,
        P(0xd4d0c8, 0, 0, 2, 0.95, 0.60, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xffffff, 0, 0, 2, 0.95, 0.60, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xd4d0c8, 0, 0, 1, 0.95, 0.45, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 1, -4));
    add("Windows", "Windows XP", make(0xece9d8, 0x316ac5, 0x000000,
        P(0xf4f3ee, 3, 0.12, 1, 0.60, 0.15, 0.08, 0.03, 0, 0, 0x003c74, 1, 0xf8b330),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x7f9db9, 1, 0x7f9db9),
        P(0xece9d8, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0xd0d0bf, 1, 0xd0d0bf),
        0, 2, 1, -4));
    add("Windows", "Windows 7", make(0xf0f0f0, 0x3399ff, 0x000000,
        P(0xe5e5e5, 3, 0.25, 1, 0.70, 0, 0.10, 0.06, 0, 0, 0x707070, 1, 0x3c7fb1),
        P(0xffffff, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0xabadb3, 1, 0x7eb4ea),
        P(0xf0f0f0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0xd5dfe5, 1, 0xd5dfe5),
        0, 2, 1, -4));
    add("Windows", "Windows 8", make(0xf0f0f0, 0x3399ff, 0x000000,
        P(0xdddddd, 0, 0, 0, 0, 0, 0.10, 0, 0, 0, 0xacacac, 1, 0x7eb4ea),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xabadb3, 1, 0x569de5),
        P(0xf0f0f0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xdcdcdc, 1, 0xdcdcdc),
        0, 1, 1, -4));
    add("Windows", "Windows 10", make(0xf0f0f0, 0x0078d7, 0x000000,
        P(0xcccccc, 0, 0, 0, 0, 0, 0.15, -0.03, 0, 0, 0xcccccc, 2, 0x7a7a7a),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x999999, 2, 0x666666),
        P(0xf0f0f0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xd9d9d9, 1, 0xd9d9d9),
        0, 1, 2, -3));
    add("Windows", "Windows 11", make(0xf3f3f3, 0x0067c0, 0x1a1a1a,
        P(0xfbfbfb, 4, 0, 1, 0, 0.08, 0.03, -0.02, 0, 0, 0xe5e5e5, 1, 0xd5d5d5),
        P(0xffffff, 4, 0, 1, 0, 0.12, 0, 0, 0, 0, 0xe5e5e5, 1, 0xc8c8c8),
        P(0xfbfbfb, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0xe5e5e5, 1, 0xe5e5e5),
        0, 2));
    add("Windows", "Windows 11 dark", make(0x202020, 0x4cc2ff, 0xffffff,
        P(0x2d2d2d, 4, 0, 1, 0.08, 0, 0.08, 0.03, 0, 0, 0x303030, 1, 0x3a3a3a),
        P(0x292929, 4, 0, 1, 0, 0.30, 0, 0, 0, 0, 0x3a3a3a, 1, 0x454545),
        P(0x2b2b2b, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0x1d1d1d, 1, 0x1d1d1d),
        0, 2));

    // ----- Mac
    add("Mac", "System 7", make(0xffffff, 0x000000, 0x000000,
        P(0xffffff, 6, 0, 0, 0, 0, 0.60, 0, 0, 0, 0x000000, 1, 0x000000),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        0, 1, 3, 2));
    add("Mac", "Mac OS 9", make(0xdddddd, 0x6666cc, 0x000000,
        P(0xdddddd, 3, 0.10, 1, 0.90, 0.40, 0.15, 0, 0, 0, 0x262626, 1, 0x262626),
        P(0xffffff, 0, 0, 1, 0, 0.50, 0, 0, 0, 0, 0x555555, 1, 0x555555),
        P(0xdddddd, 0, 0, 1, 0.90, 0.30, 0, 0, 0, 0, 0x999999, 0, 0x999999),
        -45, 1, 2, 2));
    add("Mac", "Mac OS X Aqua", make(0xececec, 0x3875d7, 0x000000,
        P(0xf6f6f6, 11, 0.30, 1, 0.90, 0.05, 0.12, 0.02, 1, 0.25, 0x8c8c8c, 1, 0x6e8cc4),
        P(0xffffff, 0, 0, 1, 0, 0.25, 0, 0, 0, 0, 0x8c8c8c, 1, 0x8c8c8c),
        P(0xe8e8e8, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0xbababa, 1, 0xbababa),
        0, 2, 3, 2));
    add("Mac", "OS X Yosemite", make(0xececec, 0x3e8eff, 0x000000,
        P(0xffffff, 4, 0.02, 0, 0, 0, 0.12, 0, 0.5, 0.20, 0xc5c5c5, 1, 0xc5c5c5),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xbebebe, 1, 0xbebebe),
        P(0xe5e5e5, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0xd0d0d0, 1, 0xd0d0d0),
        0, 1.5, 3, 2));
    add("Mac", "macOS", make(0xececec, 0x007aff, 0x262626,
        P(0xffffff, 6, 0.02, 0, 0, 0, 0.08, 0, 0.5, 0.25, 0xc8c8c8, 0.5, 0xc8c8c8),
        P(0xffffff, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0xbfbfbf, 1, 0xbfbfbf),
        P(0xe3e3e3, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0xd6d6d6, 1, 0xd6d6d6),
        0, 1.5, 3, 2));
    add("Mac", "macOS dark", make(0x323232, 0x0a84ff, 0xdfdfdf,
        P(0x656565, 6, 0.02, 0, 0, 0, 0.10, 0, 0.5, 0.30, 0x4a4a4a, 0.5, 0x4a4a4a),
        P(0x404040, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x5a5a5a, 1, 0x5a5a5a),
        P(0x2a2a2a, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0x3d3d3d, 1, 0x3d3d3d),
        0, 1.5, 3, 2));

    // ----- Linux and Unix desktops
    add("Linux and Unix", "Motif", make(0xaeb2c3, 0x000000, 0x000000,
        P(0xaeb2c3, 0, 0, 2, 0.60, 0.55, 0.05, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xaeb2c3, 0, 0, 2, 0.60, 0.55, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xaeb2c3, 0, 0, 2, 0.60, 0.55, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 2, -3));
    add("Linux and Unix", "GNOME 2 Clearlooks", make(0xedeceb, 0x86abd9, 0x000000,
        P(0xe8e7e6, 3, 0.15, 1, 0.70, 0.10, 0.10, 0.05, 0, 0, 0x8c8c8c, 1, 0x8c8c8c),
        P(0xffffff, 2, 0, 1, 0, 0.15, 0, 0, 0, 0, 0x9e9e9e, 1, 0x86abd9),
        P(0xedeceb, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0xbebebe, 1, 0xbebebe),
        0, 2));
    add("Linux and Unix", "GTK Adwaita", make(0xfafafa, 0x3584e4, 0x2e3436,
        P(0xebebeb, 6, 0, 0, 0, 0, 0.10, -0.04, 0, 0, 0xebebeb, 0, 0xebebeb),
        P(0xebebeb, 6, 0, 0, 0, 0, 0, -0.02, 0, 0, 0xebebeb, 0, 0xebebeb),
        P(0xffffff, 12, 0, 0, 0, 0, 0, 0, 1, 0.08, 0xe6e6e6, 1, 0xe6e6e6)));
    add("Linux and Unix", "GTK Adwaita dark", make(0x242424, 0x3584e4, 0xffffff,
        P(0x3a3a3a, 6, 0, 0, 0, 0, 0.10, 0.04, 0, 0, 0x3a3a3a, 0, 0x3a3a3a),
        P(0x3a3a3a, 6, 0, 0, 0, 0, 0, 0.02, 0, 0, 0x3a3a3a, 0, 0x3a3a3a),
        P(0x303030, 12, 0, 0, 0, 0, 0, 0, 1, 0.30, 0x1f1f1f, 1, 0x1f1f1f)));
    add("Linux and Unix", "KDE Oxygen", make(0xd6d2d0, 0x3aa7f2, 0x221f1e,
        P(0xe0dfde, 5, 0.20, 1, 0.80, 0.10, 0.08, 0.05, 1.5, 0.25, 0xbdb9b5, 1, 0x6ec2f5),
        P(0xffffff, 4, 0, 1, 0, 0.25, 0, 0, 0, 0, 0xbab6b2, 1, 0x6ec2f5),
        P(0xd6d2d0, 6, 0, 1, 0.60, 0.15, 0, 0, 0, 0, 0xd6d2d0, 0, 0xd6d2d0),
        0, 4));
    add("Linux and Unix", "KDE Breeze", make(0xeff0f1, 0x3daee9, 0x232627,
        P(0xfcfcfc, 3, 0.03, 0, 0, 0, 0.08, 0, 1, 0.10, 0xb6b8ba, 1, 0x3daee9),
        P(0xfcfcfc, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0xbcbebf, 1, 0x3daee9),
        P(0xeff0f1, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0xd1d2d3, 1, 0xd1d2d3),
        0, 2));
    add("Linux and Unix", "KDE Breeze dark", make(0x31363b, 0x3daee9, 0xeff0f1,
        P(0x3b4045, 3, 0.03, 0, 0, 0, 0.10, 0.03, 1, 0.30, 0x616569, 1, 0x3daee9),
        P(0x232629, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x4d5156, 1, 0x3daee9),
        P(0x31363b, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x45494d, 1, 0x45494d),
        0, 2));

    // ----- Other systems
    add("Other systems", "NeXTSTEP", make(0xaaaaaa, 0xffffff, 0x000000,
        P(0xaaaaaa, 0, 0, 2, 1.00, 0.70, 0.15, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xffffff, 0, 0, 1, 1.00, 0.60, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xaaaaaa, 0, 0, 1, 1.00, 0.60, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 1, -4));
    add("Other systems", "BeOS", make(0xd8d8d8, 0x3366cc, 0x000000,
        P(0xe8e8e8, 3, 0.05, 1, 0.90, 0.35, 0.15, 0, 0, 0, 0x606060, 1, 0x606060),
        P(0xffffff, 0, 0, 1, 0, 0.40, 0, 0, 0, 0, 0x989898, 1, 0x989898),
        P(0xd8d8d8, 0, 0, 1, 0.90, 0.30, 0, 0, 0, 0, 0xd8d8d8, 0, 0xd8d8d8),
        -45, 1, 1, -4));
    add("Other systems", "Amiga Workbench 1.3", make(0x0055aa, 0xff8800, 0xffffff,
        P(0x0055aa, 0, 0, 1, 1.00, 1.00, 0.30, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0x0055aa, 0, 0, 1, 1.00, 1.00, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0x0055aa, 0, 0, 1, 1.00, 1.00, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 1, -4));
    add("Other systems", "Amiga Workbench 3", make(0xaaaaaa, 0x6688bb, 0x000000,
        P(0xaaaaaa, 0, 0, 1, 1.00, 1.00, 0.20, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xaaaaaa, 0, 0, 1, 1.00, 1.00, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xaaaaaa, 0, 0, 1, 1.00, 1.00, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 1, -4));
    add("Other systems", "Atari GEM", make(0xffffff, 0x000000, 0x000000,
        P(0xffffff, 0, 0, 0, 0, 0, 0.60, 0, 0, 0, 0x000000, 2, 0x000000),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        P(0xffffff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        0, 1, 1, -4));
    add("Other systems", "OS-2 Warp 4", make(0xcccccc, 0x2f4f8f, 0x000000,
        P(0xcccccc, 0, 0, 2, 1.00, 0.60, 0, 0, 0, 0, 0x000000, 1, 0x000000),
        P(0xffffff, 0, 0, 1, 0, 0.60, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xcccccc, 0, 0, 1, 1.00, 0.50, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 1, -4));
    add("Other systems", "Material", make(0xfafafa, 0x6200ee, 0x000000,
        P(0xeee5ff, 4, 0, 0, 0, 0, 0.12, 0.08, 2, 0.30, 0x6200ee, 1, 0x6200ee),
        P(0xf5f5f5, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0x949494, 1, 0x6200ee),
        P(0xffffff, 4, 0, 0, 0, 0, 0, 0, 1, 0.20, 0xe0e0e0, 0, 0xe0e0e0)));

    // ----- Colour palettes
    add("Palettes", "Accent", make(0xf5f8fd, 0x3b82f6, 0x1f2328,
        P(0xdbe8fe, 16, 0.12, 1, 0.45, 0.30, 0.15, 0.12, 2, 0.20, 0x3b82f6, 1, 0x1d4ed8),
        P(0xffffff, 16, 0, 1, 0, 0.10, 0, 0, 0, 0, 0x9db8e8, 1, 0x3b82f6),
        P(0xeef3fb, 16, 0, 0, 0, 0, 0, 0, 0, 0, 0xc5d6f2, 1, 0xc5d6f2),
        0, 6));
    add("Palettes", "Solarized light", make(0xfdf6e3, 0x268bd2, 0x586e75,
        P(0xeee8d5, 4, 0.04, 0, 0, 0, 0.08, -0.03, 0, 0, 0x93a1a1, 1, 0x268bd2),
        P(0xfffbee, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x93a1a1, 1, 0x268bd2),
        P(0xeee8d5, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0xd8d0b8, 1, 0xd8d0b8)));
    add("Palettes", "Solarized dark", make(0x002b36, 0x268bd2, 0x93a1a1,
        P(0x073642, 4, 0.04, 0, 0, 0, 0.10, 0.05, 0, 0, 0x586e75, 1, 0x268bd2),
        P(0x002b36, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x586e75, 1, 0x268bd2),
        P(0x073642, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0x0a4a5a, 1, 0x0a4a5a)));
    add("Palettes", "Nord", make(0x2e3440, 0x88c0d0, 0xeceff4,
        P(0x3b4252, 4, 0.03, 0, 0, 0, 0.10, 0.06, 0, 0, 0x4c566a, 1, 0x88c0d0),
        P(0x3b4252, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0x4c566a, 1, 0x88c0d0),
        P(0x343a46, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0x434c5e, 1, 0x434c5e)));
    add("Palettes", "Dracula", make(0x282a36, 0xbd93f9, 0xf8f8f2,
        P(0x44475a, 6, 0.04, 0, 0, 0, 0.10, 0.06, 1, 0.30, 0x6272a4, 1, 0xbd93f9),
        P(0x21222c, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0x44475a, 1, 0xbd93f9),
        P(0x2f3240, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0x44475a, 1, 0x44475a)));
    add("Palettes", "Gruvbox", make(0x282828, 0xfabd2f, 0xebdbb2,
        P(0x3c3836, 3, 0.04, 0, 0, 0, 0.10, 0.06, 0, 0, 0x504945, 1, 0xfabd2f),
        P(0x1d2021, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x504945, 1, 0xfabd2f),
        P(0x32302f, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0x504945, 1, 0x504945)));
    // Gold: warm, heavy shadows and a serif font (URW Bookman, one of the
    // URW base35 fonts nearly every Linux has); a stress test of the
    // primitive more than a look to keep.
    Theme gold = make(0xf3f4f6, 0x3b82f6, 0x1f2328,
        P(0xfcf0da, 7, 0.18, 0, 0.80, 1.00, 0.21, 0.30, 4, 0.86, 0xdab77e, 0.5, 0x3b82f6),
        P(0xfcf0da, 7, 0.18, 0, 0, 0.08, 0, 0.30, 4, 0, 0xa89483, 1, 0x3b82f6),
        P(0xfcf0da, 7, 0.18, 0, 0, 0, 0, 0.30, 4, 0.32, 0xd8c1b6, 2.5, 0xd8a587),
        -35, 8.5, 2, -3);
    gold.fontName = "URW Bookman";
    add("Palettes", "Gold", gold);
    add("Palettes", "High contrast", make(0x000000, 0x1aebff, 0xffffff,
        P(0x000000, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xffffff, 2, 0x1aebff),
        P(0x000000, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xffffff, 2, 0x1aebff),
        P(0x000000, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xffffff, 1, 0xffffff),
        0, 1, 2, -3));

    // ----- FLTK's schemes, as themes
    // base: fl_up_frame() (FLTK's src/fl_boxtype.cxx) draws two 1-px rings
    // from the grey ramp, "AAWWMMTT": black and 0x8a at the bottom right,
    // 0xf4 and 0xd5 at the top left, no outline. One 2-px band of each
    // averages them; fl_down_frame()'s "WWMMPPAA" gives the field's.
    add("Like FLTK's schemes", "base", make(0xc0c0c0, 0x000080, 0x000000,
        P(0xc0c0c0, 0, 0, 2, 0.58, 0.64, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xffffff, 0, 0, 2, 0, 0.73, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        P(0xc0c0c0, 0, 0, 1, 0.85, 0.40, 0, 0, 0, 0, 0x000000, 0, 0x000000),
        -45, 1, 1, -4));
    // gtk+: slightly rounded, a gradient, a grey outline.
    add("Like FLTK's schemes", "gtk+", make(0xc0c0c0, 0x000080, 0x000000,
        P(0xcacaca, 2, 0.14, 1, 0.55, 0.08, 0.10, 0, 0, 0, 0x7c7c7c, 1, 0x7c7c7c),
        P(0xffffff, 2, 0, 1, 0, 0.12, 0, 0, 0, 0, 0x7c7c7c, 1, 0x7c7c7c),
        P(0xc0c0c0, 2, 0, 1, 0.50, 0.10, 0, 0, 0, 0, 0x9a9a9a, 1, 0x9a9a9a),
        0, 1, 1, -4));
    // plastic (src/fl_plastic.cxx): the face is darkest near the top and
    // brightest near the bottom, which here is light from below; the
    // pinstriped background tile averages to 0xcfcfcf.
    add("Like FLTK's schemes", "plastic", make(0xcfcfcf, 0x000080, 0x000000,
        P(0xc8c8c8, 3, 0.20, 0, 0, 0, 0.10, 0, 0, 0, 0x707070, 1, 0x707070),
        P(0xebebeb, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x808080, 1, 0x808080),
        P(0xcfcfcf, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0x8a8a8a, 1, 0x8a8a8a),
        180, 1, 1, -4));
    // gleam (src/fl_gleam.cxx): a near-black outline, a light inner line,
    // a face that fades from almost white at the top; fields get a dark
    // shade at the top and a dark inner line.
    add("Like FLTK's schemes", "gleam", make(0xc0c0c0, 0x000080, 0x000000,
        P(0xc4c4c4, 1.5, 0.22, 1, 0.85, 0, 0.15, 0, 0, 0, 0x1a1a1a, 1, 0x1a1a1a),
        P(0xffffff, 1.5, 0.25, 1, 0, 0.90, 0, 0, 0, 0, 0x1a1a1a, 1, 0x1a1a1a),
        P(0xc0c0c0, 1.5, 0, 1, 0.80, 0, 0, 0, 0, 0, 0x464646, 1, 0x464646),
        0, 1, 1, -4));
    // oxy (src/fl_oxy.cxx): a face fading from 55% white at the top, a
    // soft grey outline, a light inner line at the top and a darker one
    // at the bottom.
    add("Like FLTK's schemes", "oxy", make(0xc0c0c0, 0x000080, 0x000000,
        P(0xd2d2d2, 2, 0.15, 1, 0.65, 0.20, 0.05, 0, 0, 0, 0xa3a3a3, 1, 0xa3a3a3),
        P(0xffffff, 2, 0, 1, 0, 0.10, 0, 0, 0, 0, 0xd9d9d9, 1, 0xd9d9d9),
        P(0xc0c0c0, 2, 0, 1, 0.60, 0.20, 0, 0, 0, 0, 0xa3a3a3, 1, 0xa3a3a3),
        0, 1, 1, -4));
    return l;
}
