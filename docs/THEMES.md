# Themes

A theme gives every window of an fldtk program a new look: rounded
corners, soft shadows, gradients, bevel edges, a focus ring, hover
highlights and colours of your choice, drawn sharp and antialiased at any
screen scale, on Linux and Windows alike, with no extra library. A theme
is not code but a handful of numbers and colours, so you can design one
in a window, see it on real widgets while you design it, and save it
under a name for every fldtk program to use.

## The familiar look

A theme is a choice, never a must. Without one, fldtk draws the way
FLTK does, with the boxes of the scheme in use: the plain grey look that
FLTK programs have always had. Here is the theme designer, fldtk's
program to design themes in, with no theme. Its "Every state" rows are
empty, as there is no theme to show:

![The theme designer without a theme](themes/designer-none.png)

## The built-in themes

fldtk comes with four built-in themes. Here each is shown in the theme
designer (see below), whose window takes the theme it shows, with an example of
everything: buttons, fields, sliders, a dial, choices, check and radio
buttons, a list, tabs and a menu bar.

**Classic**: grey and square, with bevelled edges.

![Classic](themes/designer-classic.png)

**Modern**: light, with rounded corners and soft shadows.

![Modern](themes/designer-modern.png)

**Dark**: the same shapes on a dark background.

![Dark](themes/designer-dark.png)

**Flat**: white, with outlines only.

![Flat](themes/designer-flat.png)

## Choosing a theme

A theme can be chosen in six places. The user's choice applies to
every fldtk program that doesn't choose a look of its own.

- **fldtk-options**, the settings program that comes with fldtk
  (`dub build :options`): pick a theme under Theme, for yourself or
  for every user of the computer. Every fldtk program started after
  that uses it.
- **Fluid's Settings** (General tab, Theme): Fluid's own windows change
  at once.
- **The environment**, for one session: `FLDTK_THEME=dark` (on Windows,
  `set FLDTK_THEME=dark`).
- **The command line**, for one run: `myprogram -theme dark`.
- **Coded in the program itself**, which then keeps that look whatever
  the user has chosen:

``` D
import fl;

void main(string[] args)
{
    theme("modern");
    auto win = new Window(300, 180, "Themed");
    new Button(90, 70, 120, 40, "Hello");
    win.end();
    win.show(args);
    fl.run();
}
```

  `theme("none")` takes the theme away again.

- **A theme widget in the program**, for its users to change the theme
  while it runs. A `ThemeChoice` is a ready-made choice that lists
  "none", the built-in themes and the user's own; picking one restyles
  every window of the program at once, with no code of your own. It is
  a widget like any other, created in code or placed in Fluid:

``` D
new ThemeChoice(20, 20, 160, 25, "Theme:");
```

## The theme designer

`fldtk-themes` is the program to design a theme in. Build it with
`dub build :themes`, or start it with the Theme Designer button of the
demo program. Its own window takes the theme while you edit it, so what
you see is what every fldtk program will draw.

On the left are the parameters, on the right the preview, as in the
pictures above.

**Start from** a built-in theme, one of yours, a random one (Random),
or a look-alike of a desktop through the years: Windows from 3.1 to 11,
the Mac from System 7 to today, Motif, GNOME, KDE, NeXTSTEP, BeOS, the
Amiga, Atari GEM, OS/2, and colour palettes such as Solarized, Nord,
Dracula and Gold. Starting from one is only a starting point: change
anything, and save the result under a name of your own.

**Whole theme** holds what the whole theme shares:

- **Light**: the direction the light comes from. Highlights face it,
  shadows fall away from it, and a pressed button turns hollow under
  the same light.
- **Shadow blur**: how soft the drop shadows are.
- **Background** and **Selection** colours: the window, and selected
  text, check marks and slider fills.
- **Font** and **Text**: the font family of all labels and text, and
  their colour. Sizes stay each widget's own. The text colour has to
  read on the background and on every face.
- **Focus ring**: its width, its size against the box (inside it or
  around it), and its colour and opacity.

**Parts**: a theme draws three kinds of boxes, each with its own
parameters. **Button** is the raised boxes you click: buttons, choices,
slider and scrollbar knobs. **Field** is the sunken boxes you type in or
tick: inputs, number fields, the squares of check boxes. **Frame** is the
boxes of widgets that hold others: groups and panels, tabs, lists. Pick
the part in the Part choice; with **Link** on, a change goes to all
three. For each part:

- **Face**, **Border** and **Hover border** colours, each with an
  opacity, so a face can let what is behind it show through.
- **Radius**: the corners, from square to round.
- **Relief**: how strongly the face runs from light to dark along the
  light.
- **Bevel**, **Light** and **Dark**: the width of the edges and how bright
  the lit edge and how dark the far edge are.
- **Press** and **Hover**: how much the face darkens when pressed and
  lights up under the pointer.
- **Drop** and its opacity: how far the shadow falls.
- **Border width**.

The preview shows each part in every state side by side: normal, under
the pointer, pressed, with the focus, and inactive (the "Every state"
rows at the top of the preview).

Below it are real widgets to try: buttons of every kind, a file input,
a spinner, check and radio buttons, a list, tabs, frames, a clock and a
menu bar. The parameters' own sliders, dial and choices take the theme
too.

**Save** writes the theme under the name in Name. From then on it is
listed under Yours in the designer, and in fldtk-options, Fluid's
Settings and every `ThemeChoice`, and `-theme` and `FLDTK_THEME` take
its name. **Copy as D** puts the theme on the clipboard as D source, for
a program that brings its own theme:

``` D
Theme t =
{
    lightAngle: -35, blur: 8.5, focusWidth: 2, focusSize: -3,
    background: 0xf3f4f6, selection: 0x3b82f6, focusColor: 0x3b82f6,
    fontName: "URW Bookman",
    text: 0x1f2328,
    parts:
    [
        { // button
            face: 0xfcf0da, radius: 7, relief: 0.18,
            bevel: 0, light: 0.8, dark: 1,
            press: 0.21, hover: 0.3, drop: 4, dropAlpha: 0.86,
            border: 0xdab77e, borderWidth: 0.5, hoverBorder: 0x3b82f6,
        },
        // ... field and frame
    ],
};
theme(t);
```

### Turning the light: Gold

Gold, under Palettes, is the most outrageous of the looks: warm faces,
deep shadows and a serif font (URW Bookman, which nearly every Linux
has as one of Ghostscript's fonts; elsewhere the standard font). It is
a good test of how far a theme can go, and every widget still works the
same in it.

The three pictures below differ in one setting only, the Light dial.
Every highlight, gradient and shadow follows the light. From the upper
left, Gold's own light, the shadows fall to the lower right:

![The theme designer in Gold, light from the upper left](themes/designer-gold1.png)

From straight above, they fall straight down:

![The theme designer in Gold, light from above](themes/designer-gold2.png)

From the right, they fall to the left:

![The theme designer in Gold, light from the right](themes/designer-gold3.png)

## Where your themes are kept

Saved themes are in `theme.prefs`, next to fldtk's other settings:
`~/.config/fldtk/theme.prefs` on Linux, `%APPDATA%\fldtk\theme.prefs`
on Windows. It is a plain text file, one group per theme and one per
part, with colours written `#rrggbb` (or `#rrggbbaa` for a see-through
one). A setting left out takes the Modern theme's value, so a theme
can be as short as this:

```
[./ocean]
background:#eef3f7
selection:#1f7ae0
fontName:Noto Sans

[./ocean/button]
face:#e3ebf2
radius:10
```

A program reads and writes these themes with `loadTheme()` and
`saveTheme()`.

## Themes and schemes

FLTK has five schemes, each a hard-coded, fixed way to draw the
widgets. A user cannot add a scheme of their own without changing
FLTK's source code and shipping that library with their software, or
overriding the drawing of every widget class to give their users a
consistent look. fldtk, on the other hand, uses a parametric drawing
model: one piece of drawing code and a small number of parameters offer
an almost infinite number of looks, and they are easy to set.

Without a theme selected, fldtk draws with the default scheme, "base":
the familiar FLTK look at the top of this page, and how fldtk looked
before version 1.3.0. That is the one scheme fldtk keeps, at least for
the foreseeable future. The other schemes (gtk+, gleam, oxy and
plastic) are deprecated and will be removed from the fldtk source in a
coming release. They still work for now: a program can ask for one
with `scheme()`, and `-scheme`, `FLDTK_SCHEME` and fldtk-options still
choose one. A scheme is only drawn while the theme is "none", so as
soon as a theme is set, the scheme makes no difference.

For each of the original FLTK schemes, the theme designer has a theme
that looks somewhat like it, under "Like FLTK's schemes" in the "Start
from" menu. A program that wants one of these looks can use the theme
in place of the scheme. Note that these themes are not built into
fldtk; they are built into the theme designer as starting points for
your own themes. To use one of them, save it to your user profile and
set it as the default for all fldtk programs.

## How a theme draws

Every box a theme draws is the same shape, a rectangle with rounded
corners, painted in up to five layers: the drop shadow, the face with
its gradient, the lit edge, the shadowed edge and the border. Each layer
is worked out for every screen pixel from its distance to the shape's
edge, which is what keeps edges and shadows smooth at 100%, 150% or
200% alike. A drawn box is kept, so drawing the same box again costs a
single copy. Widgets lie on the window as one surface: a shadow falls on
the frame a widget sits on but never on the widget next to it, and a
focus ring stays on top.

`fl.theme` offers the same drawing to widgets of your own:
`drawThemedBox()` draws a box from a theme and a part's parameters, in
any state.

## A real program: ZynAddSubFX

[ZynAddSubFX](https://zynaddsubfx.sourceforge.io/), for Linux,
Windows, macOS and BSD, is one of the earliest complex, real-time
synthesizers with a graphical interface, combining additive,
subtractive and PAD synthesis. Nasca Octavian Paul wrote it and
released version 1.0 in September 2002, with an FLTK interface designed
in Fluid: dense windows full of knobs, sliders and small buttons, one
for nearly every parameter of its three synthesis engines. Mark
McCurry took over its development later and rebuilt its core around
messages between the sound engine and the interface. Since version 3.0
in 2016 there has also been a new interface, Zyn-Fusion, made with a
toolkit of its own called "zest", but the FLTK interface is still in
the source and still builds: 18 Fluid designs in `src/UI`, about 12,800
lines.

Here are its main design, `src/UI/MasterUI.fl`, and its windows open in
FLTK's Fluid:

![ZynAddSubFX's design in FLTK's Fluid](themes/zynaddsubfx-FLTK-default.png)

and the same file in fldtk's Fluid with no theme. It is opened as it
comes from ZynAddSubFX's source, without a single change: a design made
for FLTK opens in fldtk's Fluid, and looks the same there. The hatched
areas are Fluid's guides, which show where widgets overlap:

![ZynAddSubFX's design in fldtk's Fluid, no theme](themes/zynaddsubfx-fldtk-none.png)

The windows and widgets carry over; the code does not. A Fluid design
for FLTK holds C++ in its callbacks and code nodes, and the program
around it is C++ as well. fldtk is a D toolkit and builds no C++, so
that code has to be ported to D before the program runs with fldtk.
[`TRANSLITERATION_GUIDE.md`](TRANSLITERATION_GUIDE.md) explains how.

An FLTK program can use one of FLTK's schemes as its look. This is
FLTK's Fluid in its plastic scheme:

![ZynAddSubFX's design in FLTK's Fluid, plastic scheme](themes/zynaddsubfx-FLTK-plastic.png)

In fldtk, a theme applies to every program, Fluid included, and the
designs opened in Fluid take the look of that theme. Fluid changes the
theme at once with the Theme choice in its Settings window. Here is the
same design in Modern:

![ZynAddSubFX's design in Modern](themes/zynaddsubfx-fldtk-modern.png)

Here it is in Ocean, a theme with teal faces:

![ZynAddSubFX's design in Ocean](themes/zynaddsubfx-fldtk-ocean.png)

and in Gold2, the variant of Gold with an italic serif font:

![ZynAddSubFX's design in Gold2](themes/zynaddsubfx-fldtk-gold.png)

fldtk makes it very easy for developers to release their software with
a signature look of their own.

## Coming soon: themed window decorations

A spin-off of the fldtk project is an X11 window manager written with
fldtk. A prototype already works; the screenshot below shows it in the
Gold theme. The window manager uses the same configurable theme drawing
and gives the whole desktop a consistent look, much as GNOME and Plasma
do for theirs. Its working name is fldtkwm. The plan is to make it as
configurable as fvwm, but configured through an fldtk GUI. Stay
tuned...

fldtkwm in the Gold theme, with an xterm, Fluid and the theme designer:

![The window manager in Gold](themes/fldtkwm.png)
