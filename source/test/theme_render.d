// The theme, the box renderer and the mock widgets behind
// theme_designer.fl (see THEMING-ROADMAP.md).
//
// Everything that decides the look is in one struct, `Theme`: a light
// angle, a font, a few colours and one `BoxParams` block per part
// (button, field, frame). `renderBox()` draws the roadmap's box
// primitive from such a block: a rounded rectangle whose drop shadow,
// face gradient, highlight and shadow edges, border and focus ring are
// each computed per pixel from its signed distance (SDF), at device
// resolution, so it is antialiased and sharp at any scale. It needs
// nothing from fldtk beyond putting the finished pixels on screen.
//
// The mock widgets (MockButton, MockCheck, MockRadio, MockInput,
// MockSlider, MockChoice, MockFrame) are real fldtk widgets with their
// own draw(): they keep their behaviour (pressing, toggling, typing,
// dragging, the menu) and draw it with the theme. Each tracks the
// pointer itself, on Event.enter and Event.leave, which is how fldtk's
// widgets will get a hover state (THEMING-ROADMAP.md, "Hover").
//
// Each widget draws into a tile of its own size, filled first with
// what is behind it (the background and, inside a MockFrame, the
// frame), so a tile is opaque and is put on screen in one copy.
module theme_render;

import fl;
import std.algorithm : clamp, max, min, swap;
static import std.algorithm;
import std.array : appender;
import std.format : format;
import std.math : PI, abs, asin, atan2, cos, floor, isNaN, round, sin, sqrt;

// ---------------------------------------------------------------------
// Colours
// ---------------------------------------------------------------------

/// A colour with channels from 0 to 1.
struct Rgb { double r = 0, g = 0, b = 0; }

immutable Rgb white = Rgb(1, 1, 1);
immutable Rgb black = Rgb(0, 0, 0);

/// 0xRRGGBB to Rgb.
Rgb rgb(uint hex)
{
    return Rgb(((hex >> 16) & 0xff) / 255.0, ((hex >> 8) & 0xff) / 255.0, (hex & 0xff) / 255.0);
}

/// The colour `t` of the way from `a` to `b`.
Rgb mix(Rgb a, Rgb b, double t)
{
    return Rgb(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t);
}

ubyte toByte(double v) { return cast(ubyte) clamp(cast(int)(v * 255 + 0.5), 0, 255); }

/// An fldtk Color for drawing text and lines.
Color toColor(Rgb c) { return rgbColor(toByte(c.r), toByte(c.g), toByte(c.b)); }

// ---------------------------------------------------------------------
// The theme
// ---------------------------------------------------------------------

/// How one part draws its box. The names are THEMING-ROADMAP.md's
/// parameter table.
struct BoxParams
{
    uint face;              /// base colour; the gradient is derived from it
    double radius = 0;      /// corner radius in px
    double relief = 0;      /// 0..1: how far the gradient ends move toward white and black
    double bevel = 0;       /// width of the highlight and shadow edges in px
    double light = 0;       /// 0..1: opacity of the highlight edge
    double dark = 0;        /// 0..1: opacity of the shadow edge
    double press = 0;       /// 0..1: how much the face darkens when pressed
    double hover = 0;       /// -1..1: how much the face lifts toward white under the pointer (negative darkens)
    double drop = 0;        /// drop-shadow offset in px, away from the light
    double dropAlpha = 0;   /// 0..1: drop-shadow opacity
    uint border;            /// outline colour
    double borderWidth = 0; /// outline width in px
    uint hoverBorder;       /// outline colour under the pointer
    uint text;              /// label colour
}

/// The parts of a widget that have a parameter block of their own.
enum Part { button, field, frame }

/// What a box looks like at a given moment. A focus ring is drawn on
/// top of any of them.
enum State { normal, hover, pressed, disabled }

/// Everything that decides the look.
struct Theme
{
    double lightAngle = 0;   /// where the light comes from: 0 top, 90 right, -90 left, ±180 bottom
    double blur = 4;         /// drop-shadow softness in px
    double focusWidth = 2;   /// focus-ring width in px
    double focusSize = 2;    /// focus-ring size relative to the box, in px per side: positive larger, negative smaller
    Font font = helvetica;
    int fontSize = 14;
    uint background;         /// window background
    uint selection;          /// focus ring, check marks, slider fill
    BoxParams[Part.max + 1] parts;
}

/// The built-in themes. The first five are THEMING-ROADMAP.md's
/// prototype rows for the button, with field and frame blocks to match.
/// The next ones come close to familiar desktops with the same
/// parameters; the primitive draws one shape, so they are approximations
/// (Windows 95 has no double bevel, macOS no default-button blue). The
/// last, Random, makes a new theme every time it is chosen.
immutable string[] presetNames = ["Classic", "Modern", "Dark", "Accent", "Flat",
    "Windows 95", "Windows 11", "macOS", "GTK (Adwaita)", "Motif", "FLTK", "FLTK gtk+",
    "FLTK plastic", "FLTK gleam", "FLTK oxy", "Random"];

Theme preset(size_t i)
{
    Theme t;
    switch (i)
    {
    case 0: // Classic
        t.background = 0xc0c0c0; t.selection = 0x000080; t.blur = 1;
        t.parts[Part.button] = BoxParams(0xc0c0c0, 0, 0.10, 2, 0.85, 0.50, 0.06, 0.06, 0, 0,
                                         0x404040, 1, 0x404040, 0x000000);
        t.parts[Part.field]  = BoxParams(0xffffff, 0, 0, 2, 0.85, 0.50, 0, 0, 0, 0,
                                         0x404040, 1, 0x404040, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xc0c0c0, 0, 0, 1, 0.85, 0.50, 0, 0, 0, 0,
                                         0x808080, 1, 0x808080, 0x000000);
        break;
    case 1: // Modern
        t.background = 0xf3f4f6; t.selection = 0x3b82f6; t.blur = 4;
        t.parts[Part.button] = BoxParams(0xe8eaed, 6, 0.08, 1, 0.80, 0.18, 0.08, 0.04, 1, 0.12,
                                         0xa0a4a8, 1, 0x3b82f6, 0x1f2328);
        t.parts[Part.field]  = BoxParams(0xffffff, 4, 0, 1, 0, 0.08, 0, 0, 0, 0,
                                         0xa0a4a8, 1, 0x3b82f6, 0x1f2328);
        t.parts[Part.frame]  = BoxParams(0xfafbfc, 8, 0, 0, 0, 0, 0, 0, 1, 0.06,
                                         0xd0d4d8, 1, 0xd0d4d8, 0x1f2328);
        break;
    case 2: // Dark
        t.background = 0x2b2f35; t.selection = 0x5b9cf6; t.blur = 5;
        t.parts[Part.button] = BoxParams(0x3a3f47, 6, 0.12, 1, 0.22, 0.45, 0.15, 0.08, 2, 0.40,
                                         0x1c1f24, 1, 0x5b9cf6, 0xe6e6e6);
        t.parts[Part.field]  = BoxParams(0x25292f, 4, 0, 1, 0.10, 0.40, 0, 0, 0, 0,
                                         0x1c1f24, 1, 0x5b9cf6, 0xe6e6e6);
        t.parts[Part.frame]  = BoxParams(0x31353c, 8, 0, 0, 0, 0, 0, 0, 2, 0.25,
                                         0x1c1f24, 1, 0x1c1f24, 0xe6e6e6);
        break;
    case 3: // Accent
        t.background = 0xf5f8fd; t.selection = 0x3b82f6; t.blur = 6;
        t.parts[Part.button] = BoxParams(0x3b82f6, 16, 0.12, 1, 0.45, 0.30, 0.15, 0.12, 2, 0.20,
                                         0x2563c9, 1, 0x1d4ed8, 0xffffff);
        t.parts[Part.field]  = BoxParams(0xffffff, 16, 0, 1, 0, 0.10, 0, 0, 0, 0,
                                         0x9db8e8, 1, 0x3b82f6, 0x1f2328);
        t.parts[Part.frame]  = BoxParams(0xeef3fb, 16, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0xc5d6f2, 1, 0xc5d6f2, 0x1f2328);
        break;
    case 4: // Flat
        t.background = 0xffffff; t.selection = 0x3b82f6; t.blur = 4;
        t.parts[Part.button] = BoxParams(0xffffff, 4, 0, 0, 0, 0, 0.10, -0.04, 0, 0,
                                         0xc0c4c8, 1, 0x808890, 0x202020);
        t.parts[Part.field]  = BoxParams(0xffffff, 4, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0xc0c4c8, 1, 0x808890, 0x202020);
        t.parts[Part.frame]  = BoxParams(0xffffff, 4, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0xe0e2e4, 1, 0xe0e2e4, 0x202020);
        break;
    case 5: // Windows 95: light from the top left, a white and a dark edge, no outline, no hover
        t.lightAngle = -45; t.fontSize = 12; t.focusWidth = 1; t.focusSize = -4; t.blur = 1;
        t.background = 0xc0c0c0; t.selection = 0x000080;
        t.parts[Part.button] = BoxParams(0xc0c0c0, 0, 0, 2, 0.95, 0.60, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        t.parts[Part.field]  = BoxParams(0xffffff, 0, 0, 2, 0.95, 0.60, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xc0c0c0, 0, 0, 1, 0.95, 0.45, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        break;
    case 6: // Windows 11: near-white, small radius, a hairline, a darker bottom edge
        t.background = 0xf3f3f3; t.selection = 0x0067c0; t.blur = 2;
        t.parts[Part.button] = BoxParams(0xfbfbfb, 4, 0, 1, 0, 0.08, 0.03, -0.02, 0, 0,
                                         0xe5e5e5, 1, 0xd5d5d5, 0x1a1a1a);
        t.parts[Part.field]  = BoxParams(0xffffff, 4, 0, 1, 0, 0.12, 0, 0, 0, 0,
                                         0xe5e5e5, 1, 0xc8c8c8, 0x1a1a1a);
        t.parts[Part.frame]  = BoxParams(0xfbfbfb, 8, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0xe5e5e5, 1, 0xe5e5e5, 0x1a1a1a);
        break;
    case 7: // macOS: white buttons with a soft shadow, a wide blue focus ring, no hover
        t.fontSize = 13; t.focusWidth = 3; t.blur = 1.5;
        t.background = 0xececec; t.selection = 0x007aff;
        t.parts[Part.button] = BoxParams(0xffffff, 6, 0.02, 0, 0, 0, 0.08, 0, 0.5, 0.25,
                                         0xc8c8c8, 0.5, 0xc8c8c8, 0x262626);
        t.parts[Part.field]  = BoxParams(0xffffff, 3, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0xbfbfbf, 1, 0xbfbfbf, 0x262626);
        t.parts[Part.frame]  = BoxParams(0xe3e3e3, 8, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0xd6d6d6, 1, 0xd6d6d6, 0x262626);
        break;
    case 8: // GTK 4 Adwaita: flat grey buttons without outline, white cards
        t.background = 0xfafafa; t.selection = 0x3584e4; t.blur = 4;
        t.parts[Part.button] = BoxParams(0xebebeb, 6, 0, 0, 0, 0, 0.10, -0.04, 0, 0,
                                         0xebebeb, 0, 0xebebeb, 0x2e3436);
        t.parts[Part.field]  = BoxParams(0xebebeb, 6, 0, 0, 0, 0, 0, -0.02, 0, 0,
                                         0xebebeb, 0, 0xebebeb, 0x2e3436);
        t.parts[Part.frame]  = BoxParams(0xffffff, 12, 0, 0, 0, 0, 0, 0, 1, 0.08,
                                         0xe6e6e6, 1, 0xe6e6e6, 0x2e3436);
        break;
    case 9: // Motif: blue-grey, broad bevels everywhere
        t.lightAngle = -45; t.fontSize = 12; t.focusWidth = 2; t.blur = 1;
        t.background = 0xaeb2c3; t.selection = 0x000000;
        t.parts[Part.button] = BoxParams(0xaeb2c3, 0, 0, 2, 0.60, 0.55, 0.05, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        t.parts[Part.field]  = BoxParams(0xaeb2c3, 0, 0, 2, 0.60, 0.55, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xaeb2c3, 0, 0, 2, 0.60, 0.55, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        break;
    case 10: // FLTK's default scheme. fl_up_frame() (FLTK's src/fl_boxtype.cxx) draws two
             // 1-px rings from the grey ramp, "AAWWMMTT": black and 0x8a at the bottom
             // right, 0xf4 and 0xd5 at the top left, no outline. One 2-px band of each
             // averages them; fl_down_frame()'s "WWMMPPAA" gives the field's.
        t.lightAngle = -45; t.focusWidth = 1; t.focusSize = -4; t.blur = 1;
        t.background = 0xc0c0c0; t.selection = 0x000080;
        t.parts[Part.button] = BoxParams(0xc0c0c0, 0, 0, 2, 0.58, 0.64, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        t.parts[Part.field]  = BoxParams(0xffffff, 0, 0, 2, 0, 0.73, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xc0c0c0, 0, 0, 1, 0.85, 0.40, 0, 0, 0, 0,
                                         0x000000, 0, 0x000000, 0x000000);
        break;
    case 11: // FLTK's gtk+ scheme: slightly rounded, a gradient, a grey outline
        t.focusWidth = 1; t.focusSize = -4; t.blur = 1;
        t.background = 0xc0c0c0; t.selection = 0x000080;
        t.parts[Part.button] = BoxParams(0xcacaca, 2, 0.14, 1, 0.55, 0.08, 0.10, 0, 0, 0,
                                         0x7c7c7c, 1, 0x7c7c7c, 0x000000);
        t.parts[Part.field]  = BoxParams(0xffffff, 2, 0, 1, 0, 0.12, 0, 0, 0, 0,
                                         0x7c7c7c, 1, 0x7c7c7c, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xc0c0c0, 2, 0, 1, 0.50, 0.10, 0, 0, 0, 0,
                                         0x9a9a9a, 1, 0x9a9a9a, 0x000000);
        break;
    case 12: // FLTK's plastic scheme (src/fl_plastic.cxx): its face is darkest near the
             // top and brightest near the bottom ("RVQNOPQRSTUVWVQ"), which in this model
             // is light from below. The pinstriped background tile averages to 0xcfcfcf.
        t.lightAngle = 180; t.focusWidth = 1; t.focusSize = -4; t.blur = 1;
        t.background = 0xcfcfcf; t.selection = 0x000080;
        t.parts[Part.button] = BoxParams(0xc8c8c8, 3, 0.20, 0, 0, 0, 0.10, 0, 0, 0,
                                         0x707070, 1, 0x707070, 0x000000);
        t.parts[Part.field]  = BoxParams(0xebebeb, 3, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0x808080, 1, 0x808080, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xcfcfcf, 3, 0, 0, 0, 0, 0, 0, 0, 0,
                                         0x8a8a8a, 1, 0x8a8a8a, 0x000000);
        break;
    case 13: // FLTK's gleam scheme (src/fl_gleam.cxx): a near-black outline with cut
             // corners, a light inner line, a face that fades from almost white at the
             // top; fields get a dark shade at the top and a dark inner line.
        t.focusWidth = 1; t.focusSize = -4; t.blur = 1;
        t.background = 0xc0c0c0; t.selection = 0x000080;
        t.parts[Part.button] = BoxParams(0xc4c4c4, 1.5, 0.22, 1, 0.85, 0, 0.15, 0, 0, 0,
                                         0x1a1a1a, 1, 0x1a1a1a, 0x000000);
        t.parts[Part.field]  = BoxParams(0xffffff, 1.5, 0.25, 1, 0, 0.90, 0, 0, 0, 0,
                                         0x1a1a1a, 1, 0x1a1a1a, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xc0c0c0, 1.5, 0, 1, 0.80, 0, 0, 0, 0, 0,
                                         0x464646, 1, 0x464646, 0x000000);
        break;
    case 14: // FLTK's oxy scheme (src/fl_oxy.cxx): a face fading from 55% white at the
             // top to the colour at the bottom, a soft grey outline (85% of the colour),
             // a light inner line at the top and a darker one at the bottom.
        t.focusWidth = 1; t.focusSize = -4; t.blur = 1;
        t.background = 0xc0c0c0; t.selection = 0x000080;
        t.parts[Part.button] = BoxParams(0xd2d2d2, 2, 0.15, 1, 0.65, 0.20, 0.05, 0, 0, 0,
                                         0xa3a3a3, 1, 0xa3a3a3, 0x000000);
        t.parts[Part.field]  = BoxParams(0xffffff, 2, 0, 1, 0, 0.10, 0, 0, 0, 0,
                                         0xd9d9d9, 1, 0xd9d9d9, 0x000000);
        t.parts[Part.frame]  = BoxParams(0xc0c0c0, 2, 0, 1, 0.60, 0.20, 0, 0, 0, 0,
                                         0xa3a3a3, 1, 0xa3a3a3, 0x000000);
        break;
    default:
        t = randomTheme();
        break;
    }
    return t;
}

// ---------------------------------------------------------------------
// Random themes
// ---------------------------------------------------------------------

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
    return (cast(uint) toByte(r + m) << 16) | (cast(uint) toByte(g + m) << 8) | toByte(b + m);
}

/// `c` moved toward white (t > 0) or black (t < 0).
uint shade(uint c, double t)
{
    Rgb v = t >= 0 ? mix(rgb(c), white, t) : mix(rgb(c), black, -t);
    return (cast(uint) toByte(v.r) << 16) | (cast(uint) toByte(v.g) << 8) | toByte(v.b);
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
 * the light comes from within 30° of the top, and every text colour is
 * picked to read on its face. A quarter of the themes get buttons in
 * the selection colour.
 */
Theme randomTheme()
{
    import std.random : choice, uniform, uniform01;

    Theme t;
    immutable dark = uniform01() < 0.35;
    immutable hue = uniform(0.0, 360.0);
    immutable tint = uniform(0.0, 0.2);
    immutable accent = hue + [0.0, 30, 150, 180, 210].choice;

    t.lightAngle = round(uniform(-30.0, 30.0));
    t.blur = round(uniform(1.0, 8.0) * 2) / 2;
    t.focusWidth = [1.0, 1.5, 2, 2, 3].choice;
    t.focusSize = [2.0, 2, 1, -3].choice;
    t.font = [helvetica, helvetica, helvetica, times, courier].choice;
    t.fontSize = uniform(12, 17);
    t.background = hsl(hue, tint, dark ? uniform(0.12, 0.20) : uniform(0.90, 0.97));
    t.selection = hsl(accent, uniform(0.55, 0.85), dark ? 0.62 : 0.50);

    immutable double radius = [0.0, 2, 3, 4, 6, 8, 12, 16].choice;
    immutable double relief = uniform01() < 0.4 ? 0 : uniform(0.03, 0.16);
    immutable double bevel = [0.0, 0, 1, 1, 2].choice;
    immutable double drop = uniform01() < 0.5 ? 0 : uniform(1.0, 3.0);
    immutable double dropAlpha = drop == 0 ? 0 : uniform(0.08, dark ? 0.45 : 0.22);
    immutable double borderWidth = [0.0, 1, 1, 1, 1.5].choice;

    BoxParams b;
    immutable accentButtons = uniform01() < 0.25;
    b.face = accentButtons ? t.selection : hsl(hue, tint, dark ? uniform(0.24, 0.32) : uniform(0.86, 1.0));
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
    b.text = textFor(b.face);

    BoxParams f;
    f.face = dark ? shade(t.background, -0.25) : hsl(hue, tint / 2, uniform(0.97, 1.0));
    f.radius = min(radius, 8.0);
    f.bevel = bevel > 0 ? 1 : 0;
    f.dark = bevel > 0 ? uniform(0.08, 0.35) : 0;
    f.border = shade(f.face, dark ? -0.5 : -0.3);
    f.borderWidth = max(borderWidth, bevel > 0 ? 0.0 : 1.0);
    f.hoverBorder = t.selection;
    f.text = textFor(f.face);

    BoxParams r;
    r.face = shade(t.background, dark ? 0.05 : (uniform01() < 0.5 ? 0.4 : -0.03));
    r.radius = radius + [2.0, 4, 6].choice;
    r.drop = drop;
    r.dropAlpha = dropAlpha / 2;
    r.border = shade(r.face, dark ? -0.35 : -0.12);
    r.borderWidth = 1;
    r.hoverBorder = r.border;
    r.text = textFor(r.face);

    t.parts[Part.button] = b;
    t.parts[Part.field] = f;
    t.parts[Part.frame] = r;
    return t;
}

/// The theme the gallery draws with.
Theme theme;

/// The part the controls edit, and a copy of its parameter block for
/// the controls to bind to. `partEdited()` copies it back into `theme`.
int part;
BoxParams edit;

/// The preset the Preset choice shows.
int presetIndex = 1;

/// The widget that holds the gallery; redrawn when the theme changes.
Widget gallery;

static this()
{
    theme = preset(presetIndex);
    edit = theme.parts[part];
    updateSun();
}

/// Redraws everything the theme reaches.
void themeChanged()
{
    if (gallery is null) return;
    if (auto win = gallery.window()) win.redraw();
    else gallery.redraw();
}

/// Copies the edited block back into the theme and redraws.
void partEdited()
{
    theme.parts[part] = edit;
    themeChanged();
}

/// Makes `part` the one the controls edit.
void selectPart(int p)
{
    part = p;
    edit = theme.parts[part];
    themeChanged();
}

/// Replaces the whole theme with preset `i`.
void applyPreset(int i)
{
    presetIndex = i;
    theme = preset(i);
    edit = theme.parts[part];
    updateSun();
}

/// Makes a new random theme.
void randomize() { applyPreset(cast(int) presetNames.length - 1); }

// ---------------------------------------------------------------------
// Light and sky that follow the sun
// ---------------------------------------------------------------------

/// Whether the light angle and the sky follow the sun.
bool followSun;

/// Where the user is, in degrees (north and east positive), as a phone
/// shows it. The default is Greenwich.
double latitude = 51.48;
double longitude = 0.0;

/// The compass direction the user faces when looking at the screen,
/// an index into `facingNames`; facing * 45 is its bearing.
int facing = 4;
immutable string[] facingNames = ["North", "Northeast", "East", "Southeast",
                                  "South", "Southwest", "West", "Northwest"];

/// Hours added to the clock, to see the rest of the day now.
double hoursAhead = 0;

/// How much of the sky colour mixes into the window background, 0..1.
double skyTint = 0.3;

/// The time and the sun's position, for the controls to show.
string sunText;

/// The sky's colours at the top and the bottom of the gallery.
Rgb skyTop, skyBottom;

/**
 * The sun's position at `unixSeconds` (UTC) seen from `lat`, `lon`:
 * azimuth in degrees clockwise from north, elevation in degrees above
 * the horizon. The low-precision solar formulas of the Astronomical
 * Almanac, good to about a degree, which is plenty for lighting.
 */
void sunPosition(double unixSeconds, double lat, double lon, out double azimuth, out double elevation)
{
    enum rad = PI / 180;
    double d = unixSeconds / 86_400.0 + 2_440_587.5 - 2_451_545.0; // days since J2000
    double g = (357.529 + 0.98560028 * d) * rad;                   // mean anomaly
    double q = 280.459 + 0.98564736 * d;                           // mean longitude
    double ecl = (q + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad;  // ecliptic longitude
    double tilt = (23.439 - 0.00000036 * d) * rad;
    double ra = atan2(cos(tilt) * sin(ecl), cos(ecl));
    double dec = asin(sin(tilt) * sin(ecl));
    double gmst = 18.697374558 + 24.06570982441908 * d;            // sidereal time, hours
    double h = (gmst * 15 + lon) * rad - ra;                       // hour angle
    double phi = lat * rad;
    elevation = asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(h)) / rad;
    azimuth = atan2(-sin(h) * cos(dec), sin(dec) * cos(phi) - cos(dec) * sin(phi) * cos(h)) / rad;
    if (azimuth < 0) azimuth += 360;
}

/**
 * The light angle for the sun at `azimuth`, for a user facing
 * `facing`: the sun's bearing relative to where the user looks becomes
 * left and right on the screen, at most 45° from the top. Facing the
 * noon sun (south in the northern hemisphere, north in the southern),
 * morning light comes from the left, noon light from the top and
 * afternoon light from the right; facing away from it, the other way
 * round.
 */
double sunAngle(double azimuth, int facing)
{
    return round(45 * sin((azimuth - facing * 45) * PI / 180));
}

/// Sky colours by the sun's elevation: zenith and horizon.
private immutable double[] skyElevation = [-90, -18, -8, -2, 3, 12, 30, 90];
private immutable uint[] skyZenith  = [0x05070f, 0x0b1026, 0x1b2550, 0x2c3e75, 0x4a74b8, 0x4d8fdc, 0x3f87e0, 0x2f7ae0];
private immutable uint[] skyHorizon = [0x0b1026, 0x1a2140, 0x4a3b6b, 0xe0784a, 0xffa860, 0xffd9a0, 0xa9d2f5, 0x9fd0f8];

/// The sky at the top (zenith) and the bottom (horizon) when the sun
/// stands at `elevation`: deep blue at night, violet and orange around
/// dawn and dusk, light blue in the day.
void skyColors(double elevation, out Rgb top, out Rgb bottom)
{
    size_t i = 0;
    while (i + 2 < skyElevation.length && elevation > skyElevation[i + 1]) i++;
    double f = clamp((elevation - skyElevation[i]) / (skyElevation[i + 1] - skyElevation[i]), 0.0, 1.0);
    top = mix(rgb(skyZenith[i]), rgb(skyZenith[i + 1]), f);
    bottom = mix(rgb(skyHorizon[i]), rgb(skyHorizon[i + 1]), f);
}

/// Whether the sky colours the background.
bool skyActive() { return followSun && skyTint > 0; }

/// The window background at height `y` (window units): the theme's
/// colour, with the sky mixed in when it is active.
Rgb backgroundAt(double y)
{
    Rgb base = rgb(theme.background);
    if (!skyActive() || gallery is null) return base;
    double f = clamp((y - gallery.y()) / max(1, gallery.h()), 0.0, 1.0);
    return mix(base, mix(skyTop, skyBottom, f), skyTint);
}

/// The light angle and the sky for now plus `hoursAhead`, when
/// followSun is on; called by the controls and by a timer every minute.
void updateSun()
{
    import std.datetime.systime : Clock, SysTime;
    import core.time : dur;

    SysTime when = Clock.currTime() + dur!"seconds"(cast(long)(hoursAhead * 3600));
    double az, el;
    sunPosition(when.toUnixTime!long, latitude, longitude, az, el);
    sunText = format("%02d:%02d  az %.0f°  el %.0f°", when.hour, when.minute, az, el);
    if (!followSun)
    {
        themeChanged();
        return;
    }
    theme.lightAngle = sunAngle(az, facing);
    skyColors(el, skyTop, skyBottom);
    themeChanged();
}

unittest
{
    import std.datetime : DateTime, SysTime, UTC;

    double az, el;
    // Greenwich at solar noon on the March equinox of 2024: due south,
    // 90 - 51.48 degrees up.
    sunPosition(SysTime(DateTime(2024, 3, 20, 12, 7, 0), UTC()).toUnixTime!long, 51.48, 0, az, el);
    assert(abs(az - 180) < 2 && abs(el - 38.5) < 1);
    // Sydney at its solar noon the same day: due north.
    sunPosition(SysTime(DateTime(2024, 3, 20, 2, 2, 0), UTC()).toUnixTime!long, -33.87, 151.21, az, el);
    assert((az < 2 || az > 358) && abs(el - 56.1) < 1);

    assert(sunAngle(180, 4) == 0);    // noon sun, facing south: from the top
    assert(sunAngle(90, 4) == -45);   // morning sun in the east, facing south: from the left
    assert(sunAngle(270, 4) == 45);   // evening sun in the west, facing south: from the right
    assert(sunAngle(90, 0) == 45);    // morning sun, facing north: from the right
    assert(sunAngle(90, 2) == 0);     // facing into the morning sun

    Rgb top, bottom;
    skyColors(-2, top, bottom);
    assert(bottom.r > bottom.b);      // dusk: an orange horizon
    skyColors(60, top, bottom);
    assert(bottom.b > bottom.r);      // day: a blue horizon
}

/// The theme as D source, for pasting into a program or a preset.
string themeSource(const ref Theme t)
{
    auto o = appender!string;
    o ~= "Theme t;\n";
    o ~= format("t.lightAngle = %g; t.blur = %g; t.focusWidth = %g; t.focusSize = %g;\n",
                t.lightAngle, t.blur, t.focusWidth, t.focusSize);
    o ~= format("t.font = %s; t.fontSize = %s;\n", t.font, t.fontSize);
    o ~= format("t.background = 0x%06x; t.selection = 0x%06x;\n", t.background, t.selection);
    foreach (i, name; ["button", "field", "frame"])
    {
        const p = t.parts[i];
        o ~= format("t.parts[Part.%s] = BoxParams(0x%06x, %g, %g, %g, %g, %g, %g, %g, %g, %g,\n"
                  ~ "    0x%06x, %g, 0x%06x, 0x%06x);\n",
                    name, p.face, p.radius, p.relief, p.bevel, p.light, p.dark, p.press, p.hover,
                    p.drop, p.dropAlpha, p.border, p.borderWidth, p.hoverBorder, p.text);
    }
    return o[];
}

// ---------------------------------------------------------------------
// Tiles: pixels in device resolution
// ---------------------------------------------------------------------

/// A rectangle of pixels at device resolution: a widget's area at
/// `scale` device pixels per unit. Shapes are given in the window's
/// units (the coordinates widgets use) and land in the tile at their
/// place.
struct Tile
{
    int ox, oy, w, h;  // the area, in window units
    double s;          // device pixels per unit
    int pw, ph;        // size in device pixels
    float[] px;        // pw * ph RGB triples

    this(int x, int y, int w, int h, double scale)
    {
        ox = x; oy = y; this.w = w; this.h = h; s = scale;
        pw = max(1, cast(int) round(w * scale));
        ph = max(1, cast(int) round(h * scale));
        px = new float[pw * ph * 3];
    }

    /// Fills the tile with the window background as it is at each row
    /// (see `backgroundAt()`).
    void fillBackground()
    {
        foreach (j; 0 .. ph)
        {
            Rgb c = backgroundAt(oy + (j + 0.5) / s);
            foreach (i; 0 .. pw)
            {
                size_t k = (cast(size_t) j * pw + i) * 3;
                px[k] = c.r; px[k + 1] = c.g; px[k + 2] = c.b;
            }
        }
    }

    void fill(Rgb c)
    {
        for (size_t k = 0; k < px.length; k += 3)
        {
            px[k] = c.r; px[k + 1] = c.g; px[k + 2] = c.b;
        }
    }

    /// Paints colour `c` with opacity `a` over pixel `k` (a pixel index).
    void blend(size_t k, Rgb c, double a)
    {
        if (a <= 0) return;
        if (a > 1) a = 1;
        k *= 3;
        px[k]     += (c.r - px[k])     * a;
        px[k + 1] += (c.g - px[k + 1]) * a;
        px[k + 2] += (c.b - px[k + 2]) * a;
    }

    /// Puts the tile on screen at its place, one device pixel per
    /// pixel.
    void blit()
    {
        auto bytes = new ubyte[pw * ph * 3];
        foreach (k, v; px) bytes[k] = toByte(v);
        auto img = new RGBImage(bytes, pw, ph, 3);
        img.scale(w, h, false, true);
        img.draw(ox, oy);
    }
}

// ---------------------------------------------------------------------
// Signed distances
// ---------------------------------------------------------------------

/// Distance from (px, py) to a rounded rectangle centred at the origin
/// with half-size (hx, hy) and corner radius r: negative inside.
double sdRoundRect(double px, double py, double hx, double hy, double r)
{
    double qx = abs(px) - hx + r;
    double qy = abs(py) - hy + r;
    double outside = sqrt(max(qx, 0.0) ^^ 2 + max(qy, 0.0) ^^ 2);
    double inside = min(max(qx, qy), 0.0);
    return outside + inside - r;
}

/// Distance from (px, py) to the segment (ax, ay)-(bx, by).
double sdSegment(double px, double py, double ax, double ay, double bx, double by)
{
    double dx = bx - ax, dy = by - ay;
    double len2 = dx * dx + dy * dy;
    double t = len2 > 0 ? clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0.0, 1.0) : 0;
    double ex = px - ax - dx * t, ey = py - ay - dy * t;
    return sqrt(ex * ex + ey * ey);
}

/// How much of a pixel at distance d lies inside: one pixel of
/// antialiasing.
double coverage(double d) { return clamp(0.5 - d, 0.0, 1.0); }

double smooth(double t) { return t * t * (3 - 2 * t); }

/// The unit vector pointing toward the light.
void lightVector(out double lx, out double ly)
{
    double a = theme.lightAngle * PI / 180;
    lx = sin(a);
    ly = -cos(a);
}

// ---------------------------------------------------------------------
// The box primitive
// ---------------------------------------------------------------------

/**
 * Draws the box primitive into `t` at (x, y, w, h) in window units:
 * drop shadow, face gradient, highlight edge, shadow edge, border and,
 * with `focus`, a focus ring sized relative to it by the theme. `sunken` draws it concave, as
 * fields are; a pressed box is concave too. `radius` overrides the
 * block's own (pass h / 2 for a circle).
 */
void renderBox(ref Tile t, double x, double y, double w, double h, const ref BoxParams p,
               State st, bool focus = false, bool sunken = false, double radius = double.nan)
{
    immutable s = t.s;
    immutable hx = w * s / 2, hy = h * s / 2;
    immutable cx = (x - t.ox) * s + hx, cy = (y - t.oy) * s + hy;
    immutable r = clamp((isNaN(radius) ? p.radius : radius) * s, 0.0, min(hx, hy));
    double lx, ly;
    lightVector(lx, ly);
    immutable concave = sunken || st == State.pressed;

    Rgb bg = rgb(theme.background);
    Rgb face = rgb(p.face);
    Rgb border = rgb(p.border);
    double relief = p.relief, light = p.light, dark = p.dark;
    final switch (st)
    {
    case State.normal:
        break;
    case State.hover:
        face = p.hover >= 0 ? mix(face, white, p.hover) : mix(face, black, -p.hover);
        border = rgb(p.hoverBorder);
        break;
    case State.pressed:
        face = mix(face, black, p.press);
        break;
    case State.disabled:
        face = mix(face, bg, 0.5);
        border = mix(border, bg, 0.5);
        relief = 0;
        light *= 0.4;
        dark *= 0.4;
        break;
    }

    // Face gradient along the light direction, ends on the corners.
    Rgb lit = mix(face, white, relief), unlit = mix(face, black, relief);
    if (concave) swap(lit, unlit);
    double half = (abs(w * s * lx) + abs(h * s * ly)) / 2;
    if (half < 1e-6) half = 1;

    // Edges: the shape shifted away from where its band should be.
    immutable bevel = p.bevel * s;
    immutable hlx = (concave ? lx : -lx) * bevel, hly = (concave ? ly : -ly) * bevel;
    immutable edges = bevel > 0;

    immutable drop = p.drop * s, blur = max(theme.blur * s, 1.0);
    immutable shadow = !concave && st != State.disabled && p.dropAlpha > 0;
    immutable sdx = -lx * drop, sdy = -ly * drop;

    immutable bw = p.borderWidth * s;
    immutable fw = theme.focusWidth * s, fs = theme.focusSize * s;
    immutable sel = rgb(theme.selection);

    // Only the pixels the box can reach.
    double reach = 1 + max(shadow ? abs(drop) + blur : 0, focus ? max(fs + fw, 0.0) : 0);
    int i0 = max(0, cast(int) floor(cx - hx - reach)), i1 = min(t.pw, cast(int)(cx + hx + reach) + 1);
    int j0 = max(0, cast(int) floor(cy - hy - reach)), j1 = min(t.ph, cast(int)(cy + hy + reach) + 1);

    foreach (j; j0 .. j1)
        foreach (i; i0 .. i1)
        {
            immutable size_t k = cast(size_t) j * t.pw + i;
            immutable px = i + 0.5 - cx, py = j + 0.5 - cy;
            immutable d = sdRoundRect(px, py, hx, hy, r);

            if (shadow)
            {
                double ds = sdRoundRect(px - sdx, py - sdy, hx, hy, r);
                t.blend(k, black, smooth(clamp(0.5 - ds / blur, 0.0, 1.0)) * p.dropAlpha);
            }

            immutable cov = coverage(d);
            if (cov > 0)
            {
                double g = clamp(0.5 - (px * lx + py * ly) / (2 * half), 0.0, 1.0);
                t.blend(k, mix(lit, unlit, g), cov);
                if (edges && light > 0)
                    t.blend(k, white, cov * (1 - coverage(sdRoundRect(px - hlx, py - hly, hx, hy, r))) * light);
                if (edges && dark > 0)
                    t.blend(k, black, cov * (1 - coverage(sdRoundRect(px + hlx, py + hly, hx, hy, r))) * dark);
                if (bw > 0)
                    t.blend(k, border, clamp(bw / 2 + 0.5 - abs(d + bw / 2), 0.0, 1.0));
            }

            if (focus && fw > 0)
                t.blend(k, sel, clamp(fw / 2 + 0.5 - abs(d - fs - fw / 2), 0.0, 1.0));
        }
}

/// Draws a round-capped line of width `lw` from (x0, y0) to (x1, y1),
/// in window units.
void renderLine(ref Tile t, double x0, double y0, double x1, double y1, double lw, Rgb c)
{
    immutable s = t.s;
    double ax = (x0 - t.ox) * s, ay = (y0 - t.oy) * s, bx = (x1 - t.ox) * s, by = (y1 - t.oy) * s;
    double hw = lw * s / 2;
    int i0 = max(0, cast(int) floor(min(ax, bx) - hw - 1)), i1 = min(t.pw, cast(int)(max(ax, bx) + hw + 2));
    int j0 = max(0, cast(int) floor(min(ay, by) - hw - 1)), j1 = min(t.ph, cast(int)(max(ay, by) + hw + 2));
    foreach (j; j0 .. j1)
        foreach (i; i0 .. i1)
            t.blend(cast(size_t) j * t.pw + i, c, coverage(sdSegment(i + 0.5, j + 0.5, ax, ay, bx, by) - hw));
}

/// Fills a circle of radius `rad` at (x, y), in window units.
void renderDot(ref Tile t, double x, double y, double rad, Rgb c)
{
    renderLine(t, x, y, x, y, rad * 2, c);
}

// ---------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------

/// The text colour of block `p` in state `st`.
Rgb textColor(const ref BoxParams p, State st)
{
    Rgb c = rgb(p.text);
    return st == State.disabled ? mix(c, rgb(theme.background), 0.55) : c;
}

/// Draws `s` in the theme's font, aligned in (x, y, w, h).
void drawText(string s, int x, int y, int w, int h, Align a, Rgb c)
{
    fl_font(theme.font, theme.fontSize);
    fl_color(toColor(c));
    fl_draw(s, x, y, w, h, a);
}

/// The 1-unit shift of a pressed label, away from the light.
void pressShift(out int dx, out int dy)
{
    double lx, ly;
    lightVector(lx, ly);
    dx = cast(int) round(-lx);
    dy = cast(int) round(-ly);
}

// ---------------------------------------------------------------------
// Hover and state, shared by the mock widgets
// ---------------------------------------------------------------------

/// Space around a mock widget's box for its shadow and focus ring.
enum margin = 5;

/// What every mock widget adds: the pointer tracking and the state
/// precedence disabled > pressed > hover > normal. `force()` fixes the
/// state, for the gallery's row that shows each state side by side; a
/// forced widget ignores events.
mixin template Themed()
{
    bool hovered;
    bool isForced;
    State forcedState;
    bool forcedFocus;

    void force(State s, bool focus = false)
    {
        isForced = true;
        forcedState = s;
        forcedFocus = focus;
    }

    State state(bool pressed)
    {
        if (isForced) return forcedState;
        if (!activeR()) return State.disabled;
        if (pressed) return State.pressed;
        // While another widget holds the mouse (a slider being dragged
        // past this one), this one doesn't light up.
        auto p = fl.core.pushed();
        if (hovered && (p is null || p is this)) return State.hover;
        return State.normal;
    }

    bool focused() { return isForced ? forcedFocus : fl.core.focus() is this; }

    /// Hover bookkeeping around the base class's own handling `r`.
    /// Returning 1 for Event.enter makes this widget belowmouse(), which
    /// is what brings it the matching Event.leave.
    int trackHover(Event e, int r)
    {
        switch (e)
        {
        case Event.enter:
            hovered = true;
            redraw();
            return 1;
        case Event.leave:
            hovered = false;
            redraw();
            return 1;
        case Event.hide:
        case Event.deactivate:
            hovered = false;
            break;
        case Event.push:
        case Event.release:
        case Event.focus:
        case Event.unfocus:
            redraw();
            break;
        default:
            break;
        }
        return r;
    }

    /// Starts a tile over this widget, filled with what is behind it.
    Tile backdrop()
    {
        auto t = Tile(x(), y(), w(), h(), fl.core.currentScale());
        t.fillBackground();
        if (auto f = cast(MockFrame) parent())
            f.paintFrame(t);
        return t;
    }
}

/// Draws the labels of `g`'s children that sit outside them (to their
/// left), in the theme's font: the gallery groups' replacement for the
/// standard outside labels.
void drawSideLabels(FlGroup g)
{
    foreach (i; 0 .. g.children())
    {
        auto c = g.child(i);
        if (!c.visible() || c.label().length == 0 || !(c.alignment() & alignLeft)
            || (c.alignment() & alignInside))
            continue;
        drawText(c.label(), c.x() - 200, c.y(), 196, c.h(), alignRight,
                 textColor(theme.parts[Part.frame], c.activeR() ? State.normal : State.disabled));
    }
}

// ---------------------------------------------------------------------
// The mock widgets
// ---------------------------------------------------------------------

/// The gallery's group: the theme's background, the children, their
/// side labels.
class Gallery : FlGroup
{
    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        gallery = this;
    }

    override void draw()
    {
        if (damage() & ~damageChild)
        {
            if (skyActive())
            {
                auto t = Tile(x(), y(), w(), h(), fl.core.currentScale());
                t.fillBackground();
                t.blit();
            }
            else
                fl_rectf(x(), y(), w(), h(), toColor(rgb(theme.background)));
            foreach (i; 0 .. children()) drawChild(child(i));
            drawSideLabels(this);
        }
        else
            foreach (i; 0 .. children()) updateChild(child(i));
    }
}

/// A heading in the gallery, in the frame's text colour.
class MockLabel : Box
{
    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    override void draw()
    {
        auto t = Tile(x(), y(), w(), h(), fl.core.currentScale());
        t.fillBackground();
        if (auto f = cast(MockFrame) parent()) f.paintFrame(t);
        t.blit();
        drawText(label(), x(), y(), w(), h(), alignLeft, textColor(theme.parts[Part.frame], State.normal));
    }
}

/// A frame around other widgets, its label as a title at the top left.
class MockFrame : FlGroup
{
    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    /// Paints the frame box into `t`, for this frame and for the
    /// children's backdrops.
    void paintFrame(ref Tile t)
    {
        renderBox(t, x() + margin, y() + margin, w() - 2 * margin, h() - 2 * margin,
                  theme.parts[Part.frame], activeR() ? State.normal : State.disabled);
    }

    override void draw()
    {
        if (damage() & ~damageChild)
        {
            auto t = Tile(x(), y(), w(), h(), fl.core.currentScale());
            t.fillBackground();
            paintFrame(t);
            t.blit();
            drawText(label(), x() + margin + 10, y() + margin + 4, w() - 2 * margin - 20,
                     theme.fontSize + 4, alignLeft, textColor(theme.parts[Part.frame], State.normal));
            foreach (i; 0 .. children()) drawChild(child(i));
            drawSideLabels(this);
        }
        else
            foreach (i; 0 .. children()) updateChild(child(i));
    }
}

/// A push button: the button part, the label centred.
class MockButton : Button
{
    mixin Themed;

    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    override int handle(Event e)
    {
        if (isForced) return 0;
        return trackHover(e, super.handle(e));
    }

    override void draw()
    {
        auto st = state(value() != 0);
        auto t = backdrop();
        renderBox(t, x() + margin, y() + margin, w() - 2 * margin, h() - 2 * margin,
                  theme.parts[Part.button], st, focused());
        t.blit();
        int dx, dy;
        if (st == State.pressed) pressShift(dx, dy);
        drawText(label(), x() + dx, y() + dy, w(), h(), alignCenter, textColor(theme.parts[Part.button], st));
    }
}

/// The indicator box of a check or radio button: the field part.
private void drawIndicator(W)(W o, bool round)
{
    enum size = 18;
    auto st = o.state(fl.core.pushed() is o);
    auto t = o.backdrop();
    double bx = o.x() + margin, by = o.y() + (o.h() - size) / 2.0;
    const p = theme.parts[Part.field];
    renderBox(t, bx, by, size, size, p, st, o.focused(), true,
              round ? size / 2.0 : min(p.radius, size / 4.0));
    Rgb mark = rgb(theme.selection);
    if (st == State.disabled) mark = mix(mark, rgb(theme.background), 0.5);
    if (o.value())
    {
        if (round)
            renderDot(t, bx + size / 2.0, by + size / 2.0, size / 4.5, mark);
        else
        {
            renderLine(t, bx + 4.5, by + 9.5, bx + 7.5, by + 12.5, 2.2, mark);
            renderLine(t, bx + 7.5, by + 12.5, bx + 13.5, by + 5.5, 2.2, mark);
        }
    }
    t.blit();
    drawText(o.label(), o.x() + margin + size + 8, o.y(), o.w() - margin - size - 8, o.h(),
             alignLeft, textColor(theme.parts[Part.frame], st == State.disabled ? st : State.normal));
}

/// A check button: a field-part square with a check mark.
class MockCheck : CheckButton
{
    mixin Themed;

    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    override int handle(Event e)
    {
        if (isForced) return 0;
        return trackHover(e, super.handle(e));
    }

    override void draw() { drawIndicator(this, false); }
}

/// A radio button: a field-part circle with a dot.
class MockRadio : RoundButton
{
    mixin Themed;

    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    override int handle(Event e)
    {
        if (isForced) return 0;
        return trackHover(e, super.handle(e));
    }

    override void draw() { drawIndicator(this, true); }
}

/// A text field: the field part, sunken, with the text and, when it
/// has the focus, a caret. Typing works; the caret is drawn at the
/// insert position.
class MockInput : Input
{
    mixin Themed;

    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    override int handle(Event e)
    {
        if (isForced) return 0;
        int r = trackHover(e, super.handle(e));
        if (e == Event.keyDown || e == Event.paste) redraw();
        return r;
    }

    override void draw()
    {
        auto st = state(false);
        textfont(theme.font); // so a click lands on the character drawn there
        textsize(theme.fontSize);
        auto t = backdrop();
        renderBox(t, x() + margin, y() + margin, w() - 2 * margin, h() - 2 * margin,
                  theme.parts[Part.field], st, focused(), true);
        t.blit();
        Rgb c = textColor(theme.parts[Part.field], st);
        int tx = x() + margin + 8, tw = w() - 2 * margin - 16;
        pushClip(tx, y(), tw, h());
        drawText(value(), tx, y(), tw, h(), alignLeft, c);
        if (focused())
        {
            fl_font(theme.font, theme.fontSize);
            int cx = tx + cast(int) round(fl.draw.width(value()[0 .. min(insertPosition(), value().length)]));
            fl_color(toColor(c));
            fl_line(cx, y() + h() / 2 - theme.fontSize / 2, cx, y() + h() / 2 + theme.fontSize / 2);
        }
        popClip();
    }
}

/// A horizontal slider: a thin field-part track, the part up to the
/// knob in the selection colour, a round button-part knob. Only the
/// knob lights up under the pointer.
class MockSlider : HorSlider
{
    mixin Themed;
    bool overKnob;

    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    private double knobR() { return (h() - 2 * margin) / 2.0; }
    private double trackX0() { return x() + margin + knobR(); }
    private double trackX1() { return x() + w() - margin - knobR(); }
    private double fraction()
    {
        double span = maximum() - minimum();
        return span == 0 ? 0 : std.algorithm.clamp((value() - minimum()) / span, 0.0, 1.0);
    }
    private double knobX() { return trackX0() + fraction() * (trackX1() - trackX0()); }

    private void updateOverKnob()
    {
        double dx = fl.core.eventX() - knobX(), dy = fl.core.eventY() - (y() + h() / 2.0);
        bool now = sqrt(dx * dx + dy * dy) <= knobR() + 1;
        if (now != overKnob)
        {
            overKnob = now;
            redraw();
        }
    }

    private void dragTo(int ex)
    {
        double f = std.algorithm.clamp((ex - trackX0()) / max(1.0, trackX1() - trackX0()), 0.0, 1.0);
        if (value(round(minimum() + f * (maximum() - minimum()))))
            doCallback();
        redraw();
    }

    override int handle(Event e)
    {
        if (isForced) return 0;
        switch (e)
        {
        case Event.enter:
        case Event.move:
            hovered = true;
            updateOverKnob();
            return 1;
        case Event.leave:
            hovered = overKnob = false;
            redraw();
            return 1;
        case Event.push:
            if (fl.core.visibleFocus()) fl.core.focus(this);
            goto case Event.drag;
        case Event.drag:
            dragTo(fl.core.eventX());
            return 1;
        case Event.release:
            updateOverKnob();
            redraw();
            return 1;
        default:
            return trackHover(e, super.handle(e));
        }
    }

    override void draw()
    {
        auto st = state(fl.core.pushed() is this);
        if (st == State.hover && !overKnob) st = State.normal;
        auto t = backdrop();
        double cy = y() + h() / 2.0, kr = knobR();
        renderBox(t, trackX0() - 3, cy - 3, trackX1() - trackX0() + 6, 6, theme.parts[Part.field],
                  st == State.disabled ? st : State.normal, false, true, 3);
        BoxParams fill;
        fill.face = theme.selection;
        if (st == State.disabled) fill.face = 0x808080;
        renderBox(t, trackX0() - 3, cy - 3, knobX() - trackX0() + 3, 6, fill, State.normal, false, false, 3);
        renderBox(t, knobX() - kr, cy - kr, 2 * kr, 2 * kr, theme.parts[Part.button], st, focused(), false, kr);
        t.blit();
    }
}

/// A choice: the button part, the chosen item on the left, a chevron
/// on the right. The menu that opens is fldtk's own.
class MockChoice : Choice
{
    mixin Themed;
    bool open;

    this(int x, int y, int w, int h, string label = null) { super(x, y, w, h, label); }

    override int handle(Event e)
    {
        if (isForced) return 0;
        if (e == Event.push)
        {
            open = true;
            redraw();
            int r = super.handle(e);
            open = false;
            hovered = fl.core.eventInside(this);
            redraw();
            return r;
        }
        return trackHover(e, super.handle(e));
    }

    override void draw()
    {
        auto st = state(open);
        textfont(theme.font); // the menu that opens uses the theme's font
        textsize(theme.fontSize);
        auto t = backdrop();
        const p = theme.parts[Part.button];
        renderBox(t, x() + margin, y() + margin, w() - 2 * margin, h() - 2 * margin, p, st, focused());
        double ax = x() + w() - margin - 16, ay = y() + h() / 2.0;
        Rgb c = textColor(p, st);
        renderLine(t, ax - 4, ay - 2, ax, ay + 2, 1.6, c);
        renderLine(t, ax, ay + 2, ax + 4, ay - 2, 1.6, c);
        t.blit();
        int dx, dy;
        if (st == State.pressed) pressShift(dx, dy);
        drawText(text(), x() + margin + 10 + dx, y() + dy, w() - 2 * margin - 36, h(), alignLeft, c);
    }
}

// ---------------------------------------------------------------------
// The controls
// ---------------------------------------------------------------------

/// A colour well for a `uint` 0xRRGGBB in the theme; click it to pick a
/// colour. Its label sits on its left.
class Swatch : Button
{
    uint* target;

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        alignment(alignLeft);
    }

    override void draw()
    {
        drawBox(Boxtype.downBox, color());
        Rgb c = target ? rgb(*target) : white;
        fl_rectf(x() + 3, y() + 3, w() - 6, h() - 6, toColor(c));
        if (fl.core.focus() is this) drawFocus();
    }
}

/// Opens the colour chooser for `s`; returns true when a colour was
/// picked.
bool pickColor(Swatch s)
{
    if (s.target is null) return false;
    uint v = *s.target;
    ubyte r = (v >> 16) & 0xff, g = (v >> 8) & 0xff, b = v & 0xff;
    if (!colorChooser(s.label(), r, g, b, 2)) return false;
    *s.target = (r << 16) | (g << 8) | b;
    s.redraw();
    return true;
}
