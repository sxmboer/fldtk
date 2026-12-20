/*
 * Runtime twin of `factory.d` (`.fl` type-keyword -> `Node` subclass
 * constructor) and `code_writer.d`'s `className()`/property-emission (`.fl`
 * type-keyword -> D *source text* that builds the widget) -- this
 * module builds a REAL, live `fl.widget.Widget` tree from an already-
 * parsed `Node` tree instead, for the interactive editor's design
 * canvas (`fluid.canvas`) to render and let the user click on.
 *
 * Covers the same ~40 widget
 * types `factory.d` registers, and the property subset
 * `applyProperties()` applies -- growing alongside
 * `panels/properties.fl`'s own matching edit fields (xywh/label/box/color/
 * selection color/hide/deactivate/tooltip, labelfont/labelsize,
 * down_box/labeltype/align/when, resizableFlag, labelcolor/text font-size-color/label
 * margins/compact -- see `applyProperties()`'s own comments for the
 * full field list; declarative `MenuItem {}` children (a `Choice`/
 * `Menu_Button`/`Menu_Bar`/`Input_Choice` populated the real, literal-
 * child-node way) are real via `applyMenuItems()`,
 * its own separate small entry point since a menu-owning widget isn't
 * a `Group` and so never goes through the generic child-instantiation
 * path at all; `value`/`minimum`/`maximum`/`step`/
 * `shortcutRaw` are all real (`Valuator`/`Spinner`/`Button`/
 * `Input_`/`ValueInput`/`TextDisplay`, see `applyProperties()`'s own
 * comments on those two blocks). `shortcutRaw` needs no
 * D-expression interpreter at all: FLTK's own `Widget_Node::read_property()`/
 * `write_properties()` store `shortcut` as a **plain integer**
 * (`strtol(..., 0)` / `"shortcut 0x%x"`), never an arbitrary C++
 * expression, and this port's own `shortcutRaw` matches that
 * (`widget_node.d`'s own doc comment always called it "a raw int/hex
 * literal") -- the same best-effort literal parse `value`/`minimum`/
 * etc. use is all it needs.
 *
 * Callbacks/setup code are different: unlike `shortcutRaw`, both really are
 * arbitrary D source text with no simpler literal form hiding
 * underneath, and applying them live genuinely would require
 * evaluating arbitrary D at runtime. FLTK doesn't do this
 * either -- `Widget_Node`'s own
 * `callback`/`extra_code` handling only ever appears in `write_code1()`/
 * `write_code2()` (C++ *codegen*, emitted to the `.h`/`.cxx` output
 * files), never applied to the live `Fl_Widget* o` shown in FLTK's
 * own design canvas -- unsurprising, since doing so would need an
 * embedded C++ interpreter/compiler, which FLTK's Fluid has never had.
 * So this is faithful to FLTK's own real limitation, not
 * a gap that could be filled the same mechanical way `value`/
 * `shortcutRaw` were -- there's no live-execution mechanism to grow into
 * here, FLTK's own editor doesn't have one either. This is also
 * why a `MenuItemNode`'s own `callback` text specifically stays
 * unapplied even though its *appearance* is live: same reason, not a
 * separate one.
 */
module fluid.instantiate;

import fluid.subtypes : isDoubleWindow, subtypeClass, subtypeFor, subtypeMode;
import fl;
import std.path : buildPath;
import std.format : format;
import std.conv : to;
import std.meta : AliasSeq;

import fluid.node : Node;
import fluid.widget_node : WidgetNode;
import fluid.window_node : WindowNode;
import fluid.group_node : GroupNode;
import fluid.grid_node : GridNode, GridCellInfo;
import fluid.flex_node : FlexNode;
import fluid.conditional_node : ConditionalNode;
import fluid.menu_item_node : MenuItemNode, SubmenuNode;
import fluid.table_proxy : TableProxy;
import fluid.drawing_area_proxy : DrawingAreaProxy;
import fluid.scroll_proxy : ScrollProxy;
import fluid.grid_proxy : GridProxy;
import fluid.font_menu : fontMenuItems;
import fluid.color_menu : colorMenuItems;

/// The result of `instantiate()`: the live widget tree plus both
/// directions of the Node<->Widget association, needed by the canvas
/// (hit-testing a click back to a `Node`) and the property panel
/// (finding the live `Widget` a selected `Node` should edit). Kept as
/// a separate returned struct, not a field on `Node`/`Widget`
/// themselves, so `fluid.node`/`fluid.widget_node` stay free of any
/// `import fl` at all -- preserves the existing parse-layer/toolkit-
/// layer separation `project_reader.d`/`code_writer.d` already have.
struct LiveTree
{
    Widget[Node] widgetOf;
    Node[Widget] nodeOf;

    /// Set for a design canvas's tree (`instantiate()`), where a nested
    /// `WindowNode` becomes a subwindow built by `nestedWindowFactory`.
    /// Clear for a standalone copy (live mode), which skips nested windows.
    bool design;
}

/// Builds the live subwindow for a nested `WindowNode` in a design
/// canvas, inside the currently open parent group. Set by `fluid.canvas`,
/// which owns the canvas class (this module cannot construct it).
__gshared Widget function(WindowNode, string projectDir) nestedWindowFactory;

private alias WidgetCtor = Widget delegate(int x, int y, int w, int h, string label);

private WidgetCtor[string] registry;

/// The design canvas builds a `Scroll` as a `ScrollProxy`, which repaints
/// the whole canvas window when it scrolls; a standalone copy (Live Resize)
/// builds the plain widget.
private Widget construct(WidgetCtor ctor, string typeName, bool design,
    int x, int y, int w, int h, string label)
{
    if (design && (typeName == "Scroll" || typeName == "Fl_Scroll"))
        return new ScrollProxy(x, y, w, h, label);
    return ctor(x, y, w, h, label);
}

private void reg(string bareName, WidgetCtor ctor)
{
    registry["Fl_" ~ bareName] = ctor;
    registry[bareName] = ctor;
}

static this()
{
    reg("Group", (x, y, w, h, l) => new FlGroup(x, y, w, h, l));
    reg("Tabs", (x, y, w, h, l) => new Tabs(x, y, w, h, l));
    reg("Wizard", (x, y, w, h, l) => new Wizard(x, y, w, h, l));
    reg("Grid", (x, y, w, h, l) => new GridProxy(x, y, w, h, l));
    // Fl_Flex has no (x,y,w,h,label) constructor overload (see
    // source/fl/flex.d) -- label applied separately, matching how every
    // other Widget subtype without a label-taking ctor would need to.
    reg("Flex", (x, y, w, h, l) {
        auto f = new Flex(x, y, w, h);
        if (l !is null) f.label(l);
        return f;
    });
    reg("Pack", (x, y, w, h, l) => new Pack(x, y, w, h, l));
    reg("Scroll", (x, y, w, h, l) => new Scroll(x, y, w, h, l));
    reg("Tile", (x, y, w, h, l) => new Tile(x, y, w, h, l));

    reg("Slider", (x, y, w, h, l) => new Slider(x, y, w, h, l));
    reg("Box", (x, y, w, h, l) => new Box(x, y, w, h, l));
    reg("Button", (x, y, w, h, l) => new Button(x, y, w, h, l));
    reg("Return_Button", (x, y, w, h, l) => new ReturnButton(x, y, w, h, l));
    registry["ReturnButton"] = (x, y, w, h, l) => new ReturnButton(x, y, w, h, l);
    reg("Light_Button", (x, y, w, h, l) => new LightButton(x, y, w, h, l));
    registry["LightButton"] = (x, y, w, h, l) => new LightButton(x, y, w, h, l);
    reg("Check_Button", (x, y, w, h, l) => new CheckButton(x, y, w, h, l));
    registry["CheckButton"] = (x, y, w, h, l) => new CheckButton(x, y, w, h, l);
    reg("Round_Button", (x, y, w, h, l) => new RoundButton(x, y, w, h, l));
    registry["RoundButton"] = (x, y, w, h, l) => new RoundButton(x, y, w, h, l);
    reg("Shortcut_Button", (x, y, w, h, l) => new ShortcutButton(x, y, w, h, l));
    registry["ShortcutButton"] = (x, y, w, h, l) => new ShortcutButton(x, y, w, h, l);
    reg("Repeat_Button", (x, y, w, h, l) => new RepeatButton(x, y, w, h, l));
    registry["RepeatButton"] = (x, y, w, h, l) => new RepeatButton(x, y, w, h, l);
    // Placeholder content on a freshly-built live widget -- ported from
    // FLTK's own `..._Node::widget()` overrides (`nodes/factory.h`/
    // `.cxx`): in real FLTK,
    // all the widgets default to some sort of mock entry. None of
    // this is a round-tripped `.fl` property for these widget kinds --
    // `Widget_Node::read_property()`'s own `"value"` case only applies
    // to `Valuator_Node`/`Spinner_Node` (numeric sliders/counters/etc,
    // stored as raw D-expression text this port's own live canvas
    // doesn't evaluate either -- see `applyProperties()`'s own top
    // comment, "Still not applied: value/...") -- so seeding it here
    // unconditionally can never clobber a real saved value, and applies
    // equally whether the widget is freshly dropped from the palette,
    // rebuilt by Live Resize, or reconstructed on project load/undo.
    reg("Output", (x, y, w, h, l) {
        auto o = new Output(x, y, w, h, l);
        o.value("Text Output");
        return o;
    });
    reg("Input", (x, y, w, h, l) {
        auto o = new Input(x, y, w, h, l);
        o.value("Text Input");
        return o;
    });
    reg("Float_Input", (x, y, w, h, l) => new FloatInput(x, y, w, h, l));
    registry["FloatInput"] = (x, y, w, h, l) => new FloatInput(x, y, w, h, l);
    reg("Int_Input", (x, y, w, h, l) => new IntInput(x, y, w, h, l));
    registry["IntInput"] = (x, y, w, h, l) => new IntInput(x, y, w, h, l);
    reg("Value_Output", (x, y, w, h, l) => new ValueOutput(x, y, w, h, l));
    registry["ValueOutput"] = (x, y, w, h, l) => new ValueOutput(x, y, w, h, l);
    reg("Value_Slider", (x, y, w, h, l) => new ValueSlider(x, y, w, h, l));
    registry["ValueSlider"] = (x, y, w, h, l) => new ValueSlider(x, y, w, h, l);
    reg("Value_Input", (x, y, w, h, l) => new ValueInput(x, y, w, h, l));
    registry["ValueInput"] = (x, y, w, h, l) => new ValueInput(x, y, w, h, l);
    reg("Scrollbar", (x, y, w, h, l) => new Scrollbar(x, y, w, h, l));
    reg("Roller", (x, y, w, h, l) => new Roller(x, y, w, h, l));
    reg("Dial", (x, y, w, h, l) => new Dial(x, y, w, h, l));
    reg("Clock", (x, y, w, h, l) => new FlClock(x, y, w, h, l));
    reg("Clock_Output", (x, y, w, h, l) => new ClockOutput(x, y, w, h, l));
    registry["ClockOutput"] = (x, y, w, h, l) => new ClockOutput(x, y, w, h, l);
    registry["RoundClock"] = (x, y, w, h, l) => new RoundClock(x, y, w, h, l);
    reg("Adjuster", (x, y, w, h, l) => new Adjuster(x, y, w, h, l));
    reg("Counter", (x, y, w, h, l) => new Counter(x, y, w, h, l));
    reg("Spinner", (x, y, w, h, l) => new Spinner(x, y, w, h, l));
    // Terminal: still a bare `new Terminal(...)`, no mock content --
    // FLTK's own `Terminal_Node::widget()` builds a private,
    // editor-only `Fl_Terminal_Proxy` specifically to show sample text
    // via `print_sample_text()`, the same per-node-kind live-editing
    // proxy pattern this port deliberately doesn't replicate elsewhere
    // (`canvas.d`'s own "concrete, not polymorphic" stance) -- a real,
    // disclosed gap, not attempted here.
    reg("Terminal", (x, y, w, h, l) => new Terminal(x, y, w, h, l));
    reg("Browser", (x, y, w, h, l) {
        auto o = new Browser(x, y, w, h, l);
        foreach (i; 1 .. 21)
            o.add(format("Browser Line %d", i));
        return o;
    });
    reg("TextDisplay", (x, y, w, h, l) {
        auto o = new TextDisplay(x, y, w, h, l);
        auto b = new TextBuffer();
        b.text("Lorem ipsum dolor\nsit amet, consetetur\nsadipscing elitr");
        o.buffer(b);
        return o;
    });
    reg("Text_Editor", (x, y, w, h, l) {
        auto o = new TextEditor(x, y, w, h, l);
        auto b = new TextBuffer();
        b.text("Lorem ipsum dolor\nsit amet, consetetur\nsadipscing elitr");
        o.buffer(b);
        return o;
    });
    registry["TextEditor"] = registry["Fl_Text_Editor"];
    // FLTK's own factory.cxx unconditionally constructs a File_Input
    // with a placeholder "file:" label so a freshly-dropped one isn't
    // blank; matched here only when the node itself has no real label
    // yet (the common "just dropped from the palette" case -- an
    // explicit `.fl` label always wins, same as every other type here).
    // The mock *value* (a real path in FLTK's own source tree, kept
    // verbatim for faithful visual parity -- purely a placeholder
    // string, no functional meaning) is new, same reasoning as Input/
    // Output above.
    reg("File_Input", (x, y, w, h, l) {
        auto o = new FileInput(x, y, w, h, l !is null ? l : "file:");
        o.value("/home/user/notes.txt");
        return o;
    });
    registry["FileInput"] = registry["Fl_File_Input"];
    // Tree/Help_View: Fl_Group subclasses in C++ that FLUID itself
    // treats as leaf types (see factory.d's matching entries for the
    // full reasoning) -- their own fl.* constructors already call end()
    // internally, so no extra FlGroup.current() handling is needed here.
    // Table is a real container (`TableProxy` calls end() itself).
    reg("Tree", (x, y, w, h, l) {
        auto o = new Tree(x, y, w, h, l);
        o.add("/A1/B1/C1");
        o.add("/A1/B1/C2");
        o.add("/A1/B2/C1");
        o.add("/A1/B2/C2");
        o.add("/A2/B1/C1");
        o.add("/A2/B1/C2");
        o.add("/A2/B2/C1");
        o.add("/A2/B2/C2");
        return o;
    });
    reg("Help_View", (x, y, w, h, l) {
        auto o = new HtmlView(x, y, w, h, l);
        o.value("<HTML><BODY><H1>HtmlView Widget</H1>"
            ~ "<P>This is an HtmlView widget.</P></BODY></HTML>");
        return o;
    });
    registry["HtmlView"] = registry["Fl_Help_View"];
    registry["MarkdownView"] = (x, y, w, h, l) {
        auto o = new MarkdownView(x, y, w, h, l);
        o.value("# MarkdownView Widget\n\nThis is a **MarkdownView** widget.\n");
        return cast(Widget) o;
    };
    registry["MarkdownEditor"] = (x, y, w, h, l) {
        auto o = new MarkdownEditor(x, y, w, h, l);
        o.value("# MarkdownEditor\n\nThis is a **MarkdownEditor** widget.\n");
        return cast(Widget) o;
    };
    reg("Check_Browser", (x, y, w, h, l) {
        auto o = new CheckBrowser(x, y, w, h, l);
        foreach (i; 1 .. 21)
            o.add(format("Browser Line %d", i));
        return o;
    });
    registry["CheckBrowser"] = registry["Fl_Check_Browser"];
    reg("File_Browser", (x, y, w, h, l) {
        auto o = new FileBrowser(x, y, w, h, l);
        o.loadDirectory(".");
        return o;
    });
    registry["FileBrowser"] = registry["Fl_File_Browser"];
    reg("Table", (x, y, w, h, l) => new TableProxy(x, y, w, h, l));
    reg("Progress", (x, y, w, h, l) => new Progress(x, y, w, h, l));
    registry["ColorChooser"] = (x, y, w, h, l) => cast(Widget) new ColorChooser(x, y, w, h, l);
    registry["ThemeChoice"] = (x, y, w, h, l) => cast(Widget) new ThemeChoice(x, y, w, h, l);
    // Stand-ins (`fluid.drawing_area_proxy`): the canvas makes no GL or
    // Cairo subwindow.
    registry["GlWindow"] = (x, y, w, h, l) => cast(Widget) new DrawingAreaProxy(x, y, w, h, true);
    registry["CairoWindow"] = (x, y, w, h, l) => cast(Widget) new DrawingAreaProxy(x, y, w, h, false);
    // A few sample values, so the chart and its Subtype show on the
    // canvas; the program adds its own with add().
    registry["Chart"] = (x, y, w, h, l) {
        auto c = new Chart(x, y, w, h, l);
        foreach (i, v; [3.0, 5, 2, 6, 4])
            c.add(v, null, cast(Color)(1 + i));
        return cast(Widget) c;
    };
    registry["Positioner"] = (x, y, w, h, l) => cast(Widget) new Positioner(x, y, w, h, l);

    reg("Menu_Button", (x, y, w, h, l) => new MenuButton(x, y, w, h, l));
    registry["MenuButton"] = (x, y, w, h, l) => new MenuButton(x, y, w, h, l);
    // FLTK's `Choice_Node::widget()`/`Input_Choice_Node::widget()` give
    // a menu-less choice the one-item `dummymenu` ("CHOICE"), so it
    // doesn't draw as a blank box; `applyMenuItems()` replaces it once
    // the node has items.
    reg("Choice", (x, y, w, h, l) {
        auto c = new Choice(x, y, w, h, l);
        c.menu([MenuItem("CHOICE"), MenuItem(null)]);
        return c;
    });
    // See factory.d's own matching entries' doc comment: `Menu_Bar`/
    // `Input_Choice` are `Menu_Manager_Node` subclasses in FLTK, the
    // same role `Menu_Button`/`Choice` already fill here.
    reg("Menu_Bar", (x, y, w, h, l) => new MenuBar(x, y, w, h, l));
    registry["MenuBar"] = (x, y, w, h, l) => new MenuBar(x, y, w, h, l);
    reg("Input_Choice", (x, y, w, h, l) {
        auto ic = new InputChoice(x, y, w, h, l);
        ic.menubutton().menu([MenuItem("CHOICE"), MenuItem(null)]);
        ic.value("input");
        return ic;
    });
    registry["InputChoice"] = registry["Input_Choice"];

    // "Function"/"code"/"conditional"/"comment"/"MenuItem" (factory.d's
    // other non-widget entries) have no live-widget counterpart at all
    // -- callers only ever reach into this registry for a WidgetNode's
    // *children*, never for those node kinds.
}

/// Public, not `private`: reused by `properties.fl`'s own "Box"/
/// "Down Box" dropdowns (both need the same `.fl` boxtype-keyword ->
/// real `Boxtype` mapping -- one to *apply* it live, the other to
/// *offer* and apply it from the UI -- no reason for a second,
/// separately-maintained copy of the same table), and by
/// `panels/properties.fl`'s own generated code too -- that file
/// compiles as a bare top-level module (no `module fluid.xxx;`
/// statement, matching every other generated `panels/*.d` file, see
/// `code_writer.d`'s own module-header note), not a member of the
/// `fluid` package the way `properties.d`/`factory.d` are, so this
/// needs `package(fluid)` visibility, not just same-package access.
/// Covers all 68 real `Boxtype` values: every `fl.enumerations.Boxtype` member
/// except the 2 sentinels (`freeBoxtype`/`maxBoxtype`, neither a real
/// selectable boxtype) is mapped, matching FLTK's own full
/// `boxmenu[]` coverage (`nodes/Widget_Node.cxx`) -- FLTK splits
/// those into two `FL_SUBMENU`s ("boxes"/"frames"); this port keeps a
/// single flat, alphabetically-sorted list (`properties.fl`'s
/// own `boxtypeNames`) rather than porting that submenu structure too.
immutable Boxtype[string] boxtypeMap;

/// Same reasoning and same two-maps-not-one split as `boxtypeMap` just
/// above: `code_writer.d`'s own private `typeWordMap` maps a `.fl`
/// `type` keyword to a string of D *source text* (an identifier to
/// emit into generated code, e.g. `"HORIZONTAL"` -> `"flexHorizontal"`),
/// which is no use here -- this is the same keyword set resolved to
/// the actual runtime `ubyte` value instead, applied directly to the
/// live canvas widget via `Widget.type(ubyte)`. `WidgetNode.typeWord` is
/// parsed/round-tripped/D-codegen'd and live-applied too,
/// most visibly on a `Flex`, whose orientation (`flexHorizontal`/
/// `flexVertical`) changes its entire layout.
immutable ubyte[string] typeWordValueMap;

shared static this()
{
    boxtypeMap = [
        "NO_BOX": Boxtype.noBox,
        "FLAT_BOX": Boxtype.flatBox,
        "UP_BOX": Boxtype.upBox,
        "DOWN_BOX": Boxtype.downBox,
        "UP_FRAME": Boxtype.upFrame,
        "DOWN_FRAME": Boxtype.downFrame,
        "THIN_UP_BOX": Boxtype.thinUpBox,
        "THIN_DOWN_BOX": Boxtype.thinDownBox,
        "THIN_UP_FRAME": Boxtype.thinUpFrame,
        "THIN_DOWN_FRAME": Boxtype.thinDownFrame,
        "ENGRAVED_BOX": Boxtype.engravedBox,
        "EMBOSSED_BOX": Boxtype.embossedBox,
        "ENGRAVED_FRAME": Boxtype.engravedFrame,
        "EMBOSSED_FRAME": Boxtype.embossedFrame,
        "BORDER_BOX": Boxtype.borderBox,
        "SHADOW_BOX": Boxtype.shadowBox,
        "BORDER_FRAME": Boxtype.borderFrame,
        "SHADOW_FRAME": Boxtype.shadowFrame,
        "ROUNDED_BOX": Boxtype.roundedBox,
        "RSHADOW_BOX": Boxtype.rshadowBox,
        "ROUNDED_FRAME": Boxtype.roundedFrame,
        "RFLAT_BOX": Boxtype.rflatBox,
        "ROUND_UP_BOX": Boxtype.roundUpBox,
        "ROUND_DOWN_BOX": Boxtype.roundDownBox,
        "DIAMOND_UP_BOX": Boxtype.diamondUpBox,
        "DIAMOND_DOWN_BOX": Boxtype.diamondDownBox,
        "OVAL_BOX": Boxtype.ovalBox,
        "OSHADOW_BOX": Boxtype.oshadowBox,
        "OVAL_FRAME": Boxtype.ovalFrame,
        "OFLAT_BOX": Boxtype.oflatBox,
        "PLASTIC_UP_BOX": Boxtype.plasticUpBox,
        "PLASTIC_DOWN_BOX": Boxtype.plasticDownBox,
        "PLASTIC_UP_FRAME": Boxtype.plasticUpFrame,
        "PLASTIC_DOWN_FRAME": Boxtype.plasticDownFrame,
        "PLASTIC_THIN_UP_BOX": Boxtype.plasticThinUpBox,
        "PLASTIC_THIN_DOWN_BOX": Boxtype.plasticThinDownBox,
        "PLASTIC_ROUND_UP_BOX": Boxtype.plasticRoundUpBox,
        "PLASTIC_ROUND_DOWN_BOX": Boxtype.plasticRoundDownBox,
        "GTK_UP_BOX": Boxtype.gtkUpBox,
        "GTK_DOWN_BOX": Boxtype.gtkDownBox,
        "GTK_UP_FRAME": Boxtype.gtkUpFrame,
        "GTK_DOWN_FRAME": Boxtype.gtkDownFrame,
        "GTK_THIN_UP_BOX": Boxtype.gtkThinUpBox,
        "GTK_THIN_DOWN_BOX": Boxtype.gtkThinDownBox,
        "GTK_THIN_UP_FRAME": Boxtype.gtkThinUpFrame,
        "GTK_THIN_DOWN_FRAME": Boxtype.gtkThinDownFrame,
        "GTK_ROUND_UP_BOX": Boxtype.gtkRoundUpBox,
        "GTK_ROUND_DOWN_BOX": Boxtype.gtkRoundDownBox,
        "GLEAM_UP_BOX": Boxtype.gleamUpBox,
        "GLEAM_DOWN_BOX": Boxtype.gleamDownBox,
        "GLEAM_UP_FRAME": Boxtype.gleamUpFrame,
        "GLEAM_DOWN_FRAME": Boxtype.gleamDownFrame,
        "GLEAM_THIN_UP_BOX": Boxtype.gleamThinUpBox,
        "GLEAM_THIN_DOWN_BOX": Boxtype.gleamThinDownBox,
        "GLEAM_ROUND_UP_BOX": Boxtype.gleamRoundUpBox,
        "GLEAM_ROUND_DOWN_BOX": Boxtype.gleamRoundDownBox,
        "OXY_UP_BOX": Boxtype.oxyUpBox,
        "OXY_DOWN_BOX": Boxtype.oxyDownBox,
        "OXY_UP_FRAME": Boxtype.oxyUpFrame,
        "OXY_DOWN_FRAME": Boxtype.oxyDownFrame,
        "OXY_THIN_UP_BOX": Boxtype.oxyThinUpBox,
        "OXY_THIN_DOWN_BOX": Boxtype.oxyThinDownBox,
        "OXY_THIN_UP_FRAME": Boxtype.oxyThinUpFrame,
        "OXY_THIN_DOWN_FRAME": Boxtype.oxyThinDownFrame,
        "OXY_ROUND_UP_BOX": Boxtype.oxyRoundUpBox,
        "OXY_ROUND_DOWN_BOX": Boxtype.oxyRoundDownBox,
        "OXY_BUTTON_UP_BOX": Boxtype.oxyButtonUpBox,
        "OXY_BUTTON_DOWN_BOX": Boxtype.oxyButtonDownBox,
    ];

    // Keys match `code_writer.d`'s own `typeWordMap` exactly -- keep
    // both in sync if a new widget's `type` keyword is ever added.
    typeWordValueMap = [
        "Radio": radioButton,
        "Multiline": outputMultiline,
        "Horizontal": horizontalType,
        "Vert Fill": vertFillSlider,
        "Vert Knob": vertNiceSlider,
        "Horz Fill": horFillSlider,
        "Horz Knob": horNiceSlider,
        "Simple": simpleCounter,
        "Float": inputFloat,
        "Line": lineDial,
        "Fill": fillDial,
        "HORIZONTAL": flexHorizontal,
        "VERTICAL": flexVertical,
        "Hold": holdBrowser,
        "Multi": multiBrowser,
        "Toggle": toggleButton,
    ];
}

/**
 * Builds a live widget tree from `root` (a parsed project's top-level
 * window) directly into `into` -- `into` (the design canvas, itself an
 * `fl.overlay_window.OverlayWindow`) *is* the live embodiment of the
 * root window Node, so unlike every other node it is never constructed
 * via `registry`; its own properties are applied directly onto `into`
 * instead. A nested window (a `WindowNode` below `root`) becomes a
 * subwindow with a canvas of its own, built through `nestedWindowFactory`
 * inside its parent's group.
 */
LiveTree instantiate(WindowNode root, Window into, string projectDir = ".")
{
    LiveTree live;
    live.design = true;

    // Don't assume ambient state -- every Widget ctor auto-adds itself
    // to FlGroup.current(), so a stray leftover group (e.g. from the
    // shelf window/property panel construction) would silently steal
    // this project's own widgets otherwise.
    FlGroup.current(null);

    applyProperties(root, into, projectDir, false); // false: the canvas
                                         // is already sized/positioned
                                         // as a real top-level window;
                                         // don't reapply the root's own
                                         // recorded editor-session xywh
    // `modal`/`non_modal` and the design's Size Range are not applied:
    // the canvas is a design surface, not shown modally, and it can
    // always be resized, down to 10x10, as FLTK's `Window_Node` makes
    // its design windows (`w->size_range(10, 10)`). The Size Range goes
    // into the generated code, and Live Resize shows it.
    if (root.xclass.length) into.xclass(root.xclass);
    into.sizeRange(10, 10);
    live.widgetOf[root] = into;
    live.nodeOf[into] = root;

    into.begin();
    foreach (child; root.children)
        instantiateChild(child, live, projectDir);
    into.end();
    applyResizable(root, live);

    return live;
}

/// Gives the live group of `container` the resizable widget the design
/// gives it, as the generated code does: the child marked Resizable, else,
/// for a window marked Resizable, the window itself (everything scales),
/// else nothing for a window and the group itself for another group.
/// Also makes the group take its current layout as the starting point of
/// its next resize. A window inside `container` is not a candidate: its
/// own Resizable mark applies inside it.
void applyResizable(Node container, ref LiveTree live)
{
    auto g = cast(FlGroup) live.widgetOf.get(container, null);
    if (g is null) return;
    Widget pick;
    foreach (c; container.children)
    {
        auto cw = cast(WidgetNode) c;
        if (cw is null || !cw.resizableFlag || cast(WindowNode) c !is null) continue;
        if (auto w = live.widgetOf.get(c, null)) pick = w;
    }
    if (pick is null)
    {
        if (auto win = cast(WindowNode) container)
            pick = win.resizableFlag ? g : null;
        else
            pick = g;
    }
    g.resizable(pick);
    g.initSizes();
}

/// Turns `wn`'s Resizable mark on or off. A group has one resizable
/// widget, so turning it on clears the mark of `wn`'s siblings. A
/// window's own mark is a level of its own and stays: a resizable widget
/// in the window takes precedence over it, and when none is left, the
/// window's mark makes everything in it scale. The live group involved
/// follows at once (`applyResizable()`).
void markResizable(WidgetNode wn, bool on, ref LiveTree live)
{
    wn.resizableFlag = on;
    Node container = cast(WindowNode) wn !is null ? wn : wn.parent;
    if (container is null) return;
    if (on && container !is wn)
        foreach (c; container.children)
            if (auto cw = cast(WidgetNode) c)
                if (cw !is wn && cast(WindowNode) c is null)
                    cw.resizableFlag = false;
    applyResizable(container, live);
}

/// Builds a standalone, freestanding live widget (plus every
/// descendant, if `n` is a container) for `n` alone -- unlike
/// `instantiate()` above (which builds directly into an already-
/// existing top-level `Window`, since the design canvas itself *is*
/// the live embodiment of a project's root window) or `instantiateChild()`
/// below (which only ever adds to an already-open ambient
/// `FlGroup.current()`), this constructs `n` itself as a brand-new,
/// unparented object: a real `fl.window.Window` if `n` is a
/// `WindowNode`, or the ordinary registry-constructed widget otherwise.
/// Registers everything it builds into `live`, the same as either of
/// those two.
///
/// Backs Live Resize (`properties.fl`'s `liveModeCb()`) -- ported
/// from FLTK's own `Node::enter_live_mode()`, but as one function
/// rather than a virtual method overridden per node kind
/// (`Group_Node`/`Grid_Node`/`Flex_Node`/`Tabs_Node`/`Scroll_Node`/
/// `Tile_Node`/... each supply their own override in FLTK, all but
/// three of them (see below) doing nothing but "construct the right
/// concrete class, then call the shared `propagate_live_mode()`" --
/// `instantiate.d` already unifies that per-kind construction dispatch
/// in one place, `instantiateChild()`'s own `WidgetNode`/`GridNode`/
/// `FlexNode` branches, covering every widget/group/grid/flex kind
/// this project's factory knows how to build, so there is no separate
/// `enter_live_mode()`-per-subclass pattern to reproduce here.
///
/// A container's own children are built using their real, already-
/// absolute stored `x`/`y` (the same coordinate convention `project_
/// reader.d`/FLTK both use: a widget's `x`/`y` is always relative
/// to its own top-level window, not its immediate parent group) -- so
/// `n` itself is also constructed at *its own* stored `x`/`y` first
/// (keeping every descendant's coordinates internally consistent
/// against it), and the caller is expected to reposition the whole
/// returned widget as one rigid block afterward (`Widget.position()`,
/// which `fl.group.FlGroup`'s own `resize()` already shifts every child
/// by the same delta) -- exactly FLTK's own trick in `live_mode_cb()`
/// (`live_widget->position(10, 10);`, run *after* `enter_live_mode()`
/// returns). A `WindowNode` is the one exception: its own `x`/`y` is
/// its *editor-session screen position*, not meaningful geometry for a
/// freshly built copy (matching `instantiate()`'s own root-window
/// handling just above), so the fresh `Window` is left at its
/// construction default instead.
///
/// Three of FLTK's own per-kind overrides do something genuinely
/// special beyond generic construction, none of it reproduced here:
/// `Tabs_Node` re-selects the clone's active tab to match the original
/// (`properties.fl`'s own `liveModeCb()` handles this instead, using
/// `liveTree_` to read the *original* live `Tabs`' current page --  a
/// property-panel-level concern, not this function's own construction
/// job); `Scroll_Node` calls `show()` on the fresh `Fl_Scroll` before
/// building its children (an FLTK-internal scrollbar-layout-timing
/// nuance with no confirmed fldtk equivalent need -- not replicated,
/// a possible source of a slightly-off initial scrollbar until the
/// first resize, not a structural gap); a `Table`
/// is built as a `TableProxy` and its children go through the generic
/// path here, like any other group's.
Widget instantiateStandalone(Node n, ref LiveTree live, string projectDir = ".")
{
    if (auto wn = cast(WindowNode) n)
    {
        FlGroup.current(null);
        immutable W = wn.hasXywh ? wn.w : 400, H = wn.hasXywh ? wn.h : 300;
        immutable L = wn.hasLabel ? wn.label : null;
        Window win = isDoubleWindow(wn.typeName, wn.typeWord) ? new DoubleWindow(W, H, L)
                                                              : new Window(W, H, L);
        applyProperties(wn, win, projectDir, false); // false: see instantiate()'s
                                                      // own identical root-window call
        if (wn.xclass.length) win.xclass(wn.xclass);
        live.widgetOf[n] = win;
        live.nodeOf[win] = n;
        win.begin();
        foreach (child; wn.children)
            instantiateChild(child, live, projectDir);
        win.end();
        return win;
    }

    auto leaf = cast(WidgetNode) n;
    if (leaf is null)
        return null; // Function, Code, Conditional, Comment, MenuItem: nothing to build

    auto ctor = constructorFor(leaf);
    if (ctor is null)
        return null;

    int x = leaf.hasXywh ? leaf.x : 0;
    int y = leaf.hasXywh ? leaf.y : 0;
    int w = leaf.hasXywh ? leaf.w : 20;
    int h = leaf.hasXywh ? leaf.h : 20;

    FlGroup.current(null);
    auto widget = (*ctor)(x, y, w, h, leaf.hasLabel ? leaf.label : null);
    applyProperties(leaf, widget, projectDir);
    applyMenuItems(leaf, widget, false, projectDir);
    live.widgetOf[n] = widget;
    live.nodeOf[widget] = n;

    if (leaf.canHaveChildren())
    {
        auto group = cast(FlGroup) widget;
        if (group !is null)
        {
            if (auto gn = cast(GridNode) leaf) applyGridOwnProperties(gn, cast(Grid) group);
            else if (auto fn = cast(FlexNode) leaf) applyFlexOwnProperties(fn, cast(Flex) group);

            group.begin();
            foreach (child; leaf.children)
                instantiateChild(child, live, projectDir);
            group.end();

            if (auto gn = cast(GridNode) leaf) applyGridChildPlacement(gn, cast(Grid) group, live);
            else if (auto fn = cast(FlexNode) leaf) applyFlexFixedSizes(fn, cast(Flex) group);
        }
    }

    return widget;
}

/// The scroll position a widget's live coordinates are shifted by: a
/// scrolled `Scroll` moves every child by `-xposition()`/`-yposition()`,
/// while a node's coordinates are the unscrolled ones (what the generated
/// program passes to the constructor). This sums the positions of every
/// `Scroll` above `w`, so `node = live + offset` and `live = node - offset`.
void scrollOffsetAbove(Widget w, out int offX, out int offY)
{
    offX = 0; offY = 0;
    for (auto p = w.parent(); p !is null; p = p.parent())
        if (auto sc = cast(Scroll) p)
        {
            offX += sc.xposition();
            offY += sc.yposition();
        }
}

/// `scrollOffsetAbove()` for a widget about to be added to `group`:
/// includes `group` itself if it is a `Scroll`.
void scrollOffsetWithin(FlGroup group, out int offX, out int offY)
{
    scrollOffsetAbove(group, offX, offY);
    if (auto sc = cast(Scroll) group)
    {
        offX += sc.xposition();
        offY += sc.yposition();
    }
}

/// Copies `w`'s live geometry onto `wn`, undoing any scroll offset.
void geometryFromLive(WidgetNode wn, Widget w)
{
    int offX, offY;
    scrollOffsetAbove(w, offX, offY);
    wn.x = w.x() + offX;
    wn.y = w.y() + offY;
    wn.w = w.w();
    wn.h = w.h();
    wn.hasXywh = true;
}

/// `geometryFromLive()` for every widget node below `n`. Moving or
/// resizing a container moves its children live, but only the container
/// itself is edited, so the children's nodes (and with them the property
/// panel and the saved file) would otherwise keep their old coordinates.
/// A nested window has its own canvas and coordinates and is left alone.
void syncDescendantsFromLive(Node n, ref LiveTree live)
{
    foreach (c; n.children)
    {
        auto wn = cast(WidgetNode) c;
        if (wn !is null && cast(WindowNode) c is null)
        {
            if (auto w = live.widgetOf.get(c, null))
                geometryFromLive(wn, w);
        }
        if (cast(WindowNode) c is null)
            syncDescendantsFromLive(c, live);
    }
}

/// `package(fluid)`, not `private` -- `gui_main.d`'s Paste/Duplicate
/// need to instantiate an arbitrary already-parsed subtree under an
/// already-live parent `FlGroup` (the exact same recursive walk
/// `instantiate()`'s own top-level loop already does for a freshly-
/// opened project, just entered mid-tree instead of at the root), so
/// this can't stay module-private the way it was when `instantiate()`
/// was its only caller.
package(fluid) void instantiateChild(Node n, ref LiveTree live, string projectDir)
{
    if (auto nested = cast(WindowNode) n)
    {
        // A standalone copy (live mode) has no nested canvases.
        if (!live.design || nestedWindowFactory is null) return;
        auto sub = nestedWindowFactory(nested, projectDir);
        live.widgetOf[n] = sub;
        live.nodeOf[sub] = n;
        return;
    }

    // A Conditional node has no live widget of its own, but its children
    // can be widgets, shown on the canvas like any other child: they are
    // instantiated under whichever `FlGroup` is open.
    if (auto cb = cast(ConditionalNode) n)
    {
        foreach (child; cb.children)
            instantiateChild(child, live, projectDir);
        return;
    }

    auto wn = cast(WidgetNode) n;
    if (wn is null)
        return; // Function, Code, Comment, MenuItem: no live widget

    auto ctor = constructorFor(wn);
    if (ctor is null)
        return; // not yet in this registry -- silently skip, matching
                // factory.d's own "grows one type at a time" convention
                // (unlike factory.d, this is not a hard error: a
                // partially-renderable project is still useful to edit)

    int x = wn.hasXywh ? wn.x : 0;
    int y = wn.hasXywh ? wn.y : 0;
    int w = wn.hasXywh ? wn.w : 20;
    int h = wn.hasXywh ? wn.h : 20;
    // Relies on the enclosing group.begin()/group.end() (or, at the
    // top level, instantiate()'s own FlGroup.current(null) + into.begin())
    // to auto-parent this widget via the ambient FlGroup.current() --
    // unlike instantiateOne() below, deliberately does NOT touch
    // FlGroup.current() itself, since doing so here would defeat that
    // auto-parenting for every sibling still to come in this same walk.
    auto widget = construct(*ctor, wn.typeName, live.design, x, y, w, h, wn.hasLabel ? wn.label : null);

    applyProperties(wn, widget, projectDir);
    applyMenuItems(wn, widget, false, projectDir);

    live.widgetOf[n] = widget;
    live.nodeOf[widget] = n;

    if (wn.canHaveChildren())
    {
        auto group = cast(FlGroup) widget;
        if (group !is null)
        {
            // Grid/Flex own properties (dimensions/margin/gap/...) have
            // to be applied *before* children are built, matching
            // FLTK's own ordering (a Grid needs its row/col count
            // before any child can be placed into a cell) -- unlike
            // the generic `applyProperties()` subset, neither is part
            // of it, since neither is a plain WidgetNode field.
            if (auto gn = cast(GridNode) wn) applyGridOwnProperties(gn, cast(Grid) group);
            else if (auto fn = cast(FlexNode) wn) applyFlexOwnProperties(fn, cast(Flex) group);

            group.begin();
            foreach (child; wn.children)
                instantiateChild(child, live, projectDir);
            group.end();

            // Placement/fixed-size need the children's own live widgets
            // to already exist, so these run after the loop above, not
            // interleaved with it.
            if (auto gn = cast(GridNode) wn) applyGridChildPlacement(gn, cast(Grid) group, live);
            else if (auto fn = cast(FlexNode) wn) applyFlexFixedSizes(fn, cast(Flex) group);
        }
    }
}

/// Grid's own dimensions/margin/gap/per-row-or-column arrays -- see
/// `grid_node.d`'s own doc comment for the property list this mirrors.
private void applyGridOwnProperties(GridNode gn, Grid g)
{
    if (gn.hasDimensions) g.layout(gn.rows, gn.cols);
    if (gn.hasMargin) g.margin(gn.marginLeft, gn.marginTop, gn.marginRight, gn.marginBottom);
    if (gn.hasGap) g.gap(gn.gapRow, gn.gapCol);
    foreach (i, v; gn.rowHeights) g.rowHeight(cast(int) i, v);
    foreach (i, v; gn.rowWeights) g.rowWeight(cast(int) i, v);
    foreach (i, v; gn.rowGaps) g.rowGap(cast(int) i, v);
    foreach (i, v; gn.colWidths) g.colWidth(cast(int) i, v);
    foreach (i, v; gn.colWeights) g.colWeight(cast(int) i, v);
    foreach (i, v; gn.colGaps) g.colGap(cast(int) i, v);
}

/// Re-applies a `Flex`'s margins, gap and per-child fixed sizes to the
/// live flex and lays it out, so editing the flex or one of its
/// children (for instance its "fixed" size) shows at once.
private void syncFlexToLive(FlexNode fn, ref LiveTree live)
{
    auto flex = cast(Flex) live.widgetOf.get(fn, null);
    if (flex is null) return;
    applyFlexOwnProperties(fn, flex);
    foreach (i; 0 .. flex.children())
        flex.fixed(flex.child(i), 0); // forget every fixed size, then restore those the node has
    applyFlexFixedSizes(fn, flex);
    flex.layout();
    flex.redraw();
}

/// Pushes container layout state from the node model to the live
/// container after a property-panel edit. For a `Flex` or a child of
/// one, see `syncFlexToLive()`. For a `Grid` node its dimensions, margins, gaps
/// and row/column arrays; for a child of a grid its cell (row, column,
/// spans, alignment, minimum size), moving the widget within the grid as
/// FLTK's `Grid_Child_Tab::grid_child_cb()` does (a taken target cell
/// makes the child a transient widget over it). The child's node is then
/// set to what the grid actually did, since it can refuse a change
/// (out of range, a span past the edge). Returns `true` if that
/// differs from what the node held, so the panel should show the
/// stored values again.
bool syncLayoutToLive(WidgetNode wn, ref LiveTree live)
{
    if (auto fn = cast(FlexNode) wn)
    {
        syncFlexToLive(fn, live);
        return false;
    }
    if (auto fn = cast(FlexNode) wn.parent)
    {
        syncFlexToLive(fn, live);
        return false;
    }

    if (auto gn = cast(GridNode) wn)
    {
        if (auto grid = cast(Grid) live.widgetOf.get(gn, null))
        {
            applyGridOwnProperties(gn, grid);
            grid.layout();
            grid.redraw();
        }
        return false;
    }

    auto gn = cast(GridNode) wn.parent;
    if (gn is null) return false;
    auto grid = cast(GridProxy) live.widgetOf.get(gn, null);
    auto child = live.widgetOf.get(wn, null);
    auto wanted = wn in gn.cellOf;
    if (grid is null || child is null || wanted is null) return false;

    GridCellInfo cur;
    if (!grid.cellInfo(child, cur) || cur.row != wanted.row || cur.col != wanted.col)
        grid.moveCell(child, wanted.row, wanted.col, 2);

    // Span, alignment and minimum size belong to a real cell only.
    if (auto cell = grid.cell(child))
    {
        if (wanted.rowspan > 0 && cell.row() + wanted.rowspan <= grid.rows())
            cell.rowspan(cast(short) wanted.rowspan);
        if (wanted.colspan > 0 && cell.col() + wanted.colspan <= grid.cols())
            cell.colspan(cast(short) wanted.colspan);
        cell.alignment(cast(GridAlign) wanted.alignRaw);
        if (wanted.minW >= 0 && wanted.minH >= 0)
            cell.minimumSize(wanted.minW, wanted.minH);
    }
    grid.needLayout(true);
    grid.layout();
    grid.redraw();

    GridCellInfo actual;
    if (!grid.cellInfo(child, actual)) return false;
    bool changed = actual != *wanted;
    *wanted = actual;
    return changed;
}

/// Places every already-instantiated child into its recorded grid cell
/// (`GridNode.cellOf`, populated by `readParentProperty()` while
/// parsing -- see `grid_node.d`'s own doc comment on the
/// `parent_properties` mechanism this comes from).
private void applyGridChildPlacement(GridNode gn, Grid g, ref LiveTree live)
{
    foreach (childNode, info; gn.cellOf)
    {
        auto w = childNode in live.widgetOf;
        if (w is null)
            continue; // child wasn't instantiated (unregistered type, etc.)
        auto cell = g.widget(*w, info.row, info.col, info.rowspan, info.colspan,
            cast(GridAlign) info.alignRaw);
        if (cell !is null && (info.minW != 20 || info.minH != 20))
            cell.minimumSize(info.minW, info.minH);
    }
}

private void applyFlexOwnProperties(FlexNode fn, Flex f)
{
    if (fn.hasMargin) f.margin(fn.marginLeft, fn.marginTop, fn.marginRight, fn.marginBottom);
    if (fn.hasGap) f.gap(fn.gap);
}

/// Applies `FlexNode.fixedSizeTuples` (`[idx0, size0, idx1, size1, ...]`)
/// against the now-fully-built child list -- see `flex_node.d`'s own
/// doc comment on why this needs no "postprocess" hook in the parser
/// itself (children are always fully known by the time this runs).
private void applyFlexFixedSizes(FlexNode fn, Flex f)
{
    for (size_t i = 0; i + 1 < fn.fixedSizeTuples.length; i += 2)
    {
        int idx = fn.fixedSizeTuples[i];
        int size = fn.fixedSizeTuples[i + 1];
        if (idx >= 0 && idx < f.children())
            f.fixed(f.child(idx), size);
    }
}

/// Constructs one live widget for `wn` alone (no children, no
/// `LiveTree` bookkeeping, no auto-parenting) -- what the widget
/// palette (`fluid.gui_main`'s "New" menu) needs to create a single
/// new widget outside of any tree walk, so it can `FlGroup.add()` the
/// result onto whatever target group the user actually has selected.
/// Returns `null` if `wn.typeName` isn't in `registry` (shouldn't
/// happen for anything the palette itself offers, since it only
/// offers types already registered here).
///
/// Unlike `instantiateChild()` above (which deliberately leaves
/// `FlGroup.current()` alone to let the ambient `begin()`/`end()`
/// bracket auto-parent each widget during a tree walk), this function
/// explicitly resets `FlGroup.current(null)` first: called standalone,
/// with no such bracket in scope, the ambient current group could be
/// anything left over from unrelated shelf/property-panel
/// construction -- resetting it avoids silently stealing this widget
/// into the wrong group instead of leaving it for the caller to
/// `FlGroup.add()` explicitly.
Widget instantiateOne(WidgetNode wn, string projectDir = ".")
{
    auto ctor = constructorFor(wn);
    if (ctor is null)
        return null;

    int x = wn.hasXywh ? wn.x : 0;
    int y = wn.hasXywh ? wn.y : 0;
    int w = wn.hasXywh ? wn.w : 20;
    int h = wn.hasXywh ? wn.h : 20;

    FlGroup.current(null);
    auto widget = construct(*ctor, wn.typeName, true, x, y, w, h, wn.hasLabel ? wn.label : null);
    applyProperties(wn, widget, projectDir);
    applyMenuItems(wn, widget, false, projectDir);
    // A grid needs its row/column count before any child can be placed.
    if (auto gn = cast(GridNode) wn)
        if (auto grid = cast(Grid) widget)
            applyGridOwnProperties(gn, grid);
    return widget;
}

/// The widget classes whose text font and size a node can set: the ones
/// FLTK's `Widget_Node::textstuff()` overrides cover (inputs, valuator
/// text, menus, browsers, text displays, counters, spinners, HTML and Markdown views,
/// Markdown editors, terminals). Each has its own unrelated `textsize()`,
/// and all but the Markdown editor a `textfont()` and `textcolor()`.
private alias TextStuffTypes = AliasSeq!(Input_, ValueOutput, ValueInput, ValueSlider,
    Menu_, Browser_, Counter, Spinner, TextDisplay, HtmlView, MarkdownView, MarkdownEditor,
    Terminal, InputChoice, Chart);

/// Reads `w`'s text font and size; `false` if `w` has none. A widget
/// with a text size but no text font of its own gets the default font.
bool getTextStuff(Widget w, out Font font, out int size)
{
    foreach (T; TextStuffTypes)
        if (auto t = cast(T) w)
        {
            static if (__traits(compiles, t.textfont()))
                font = t.textfont();
            size = t.textsize();
            return true;
        }
    return false;
}

/// Whether `w` has a text font of its own, not only a text size.
bool hasTextFont(Widget w)
{
    foreach (T; TextStuffTypes)
        if (auto t = cast(T) w)
            return __traits(compiles, t.textfont());
    return false;
}

/// Reads `w`'s text color; `false` if `w` has none.
bool getTextColor(Widget w, out Color color)
{
    foreach (T; TextStuffTypes)
        if (auto t = cast(T) w)
        {
            static if (__traits(compiles, t.textcolor()))
            {
                color = t.textcolor();
                return true;
            }
            else
                return false;
        }
    return false;
}

private void setTextColor(Widget w, Color color)
{
    foreach (T; TextStuffTypes)
        if (auto t = cast(T) w)
        {
            static if (__traits(compiles, t.textcolor(color)))
                t.textcolor(color);
            return;
        }
}

/// Reads the down box of `w`; `false` if `w` has none.
bool getDownBox(Widget w, out Boxtype box)
{
    if (auto btn = cast(Button) w) box = btn.downBox();
    else if (auto m = cast(Menu_) w) box = m.downBox();
    else if (auto fi = cast(FileInput) w) box = fi.downBox();
    else if (auto ic = cast(InputChoice) w) box = ic.downBox();
    else return false;
    return true;
}

/// The `.fl` keyword of boxtype `b`, or null.
string boxtypeKeyword(Boxtype b)
{
    foreach (k, v; boxtypeMap)
        if (v == b) return k;
    return null;
}

/// The `.fl` keyword of label type `t`, or null.
string labeltypeKeyword(Labeltype t)
{
    foreach (k, v; labeltypeMap)
        if (v == t) return k;
    return null;
}

private Widget[string] defaultWidgets_;

/**
 * A widget of `n`'s class and subtype with nothing else set, built once
 * per class and subtype and never shown: its properties are the values
 * an unset property of `n` has. Null for a node with no widget class
 * (a menu item, say).
 */
Widget defaultWidgetFor(WidgetNode n)
{
    string key = n.typeName ~ "\0" ~ n.typeWord;
    if (auto w = key in defaultWidgets_) return *w;

    auto saved = FlGroup.current();
    FlGroup.current(null);
    scope (exit) FlGroup.current(saved);
    Widget w;
    if (cast(WindowNode) n !is null)
        w = new Window(100, 100);
    else if (auto ctor = constructorFor(n))
        w = (*ctor)(0, 0, 100, 100, null);
    if (w is null) return null;
    if (auto g = cast(FlGroup) w) g.end();
    if (n.typeWord.length && cast(WindowNode) n is null)
    {
        if (auto st = subtypeFor(n.typeName, n.typeWord))
            w.type(st.value);
        else if (auto m = subtypeMode(n.typeName, n.typeWord))
        {
            if (auto cc = cast(ColorChooser) w) cc.mode(m.value);
        }
        else if (auto p = n.typeWord in typeWordValueMap)
            w.type(*p);
    }
    defaultWidgets_[key] = w;
    return w;
}

/**
 * The registry entry that makes `wn`'s widget: the class its subtype
 * picks (`RoundClock` for a Round Clock) when the registry has it, else
 * its own kind's. Null when neither is registered.
 */
private auto constructorFor(WidgetNode wn)
{
    if (auto c = subtypeClass(wn.typeName, wn.typeWord))
        if (auto p = c in registry)
            return p;
    return wn.typeName in registry;
}

/**
 * Whether `fl.bind` can bind `w`: a Tabs, or a widget with a `value()` it
 * can read and set, the same test `bind()` makes when the program is
 * compiled. The list holds the classes that have one: valuators,
 * spinners, progress bars, buttons, text fields, browsers, menus and
 * choices, input choices, clocks and the HTML and Markdown views.
 */
bool widgetCanBind(Widget w)
{
    if (w is null) return false;
    if (cast(Tabs) w) return true;
    foreach (T; AliasSeq!(Valuator, Spinner, Progress, Button, Input_, Browser,
        Menu_, InputChoice, ClockOutput, HtmlView, MarkdownView, MarkdownEditor))
        static if (__traits(compiles, (T t) { auto v = t.value(); t.value(v); }))
            if (cast(T) w) return true;
    return false;
}

/**
 * Unsets every property of `n` whose value is what its class has by
 * default, so it is neither saved nor generated: a property set back to
 * its default goes back to unset.
 */
void clearDefaultProperties(WidgetNode n)
{
    auto d = defaultWidgetFor(n);
    if (d is null) return;

    static bool parse(string raw, out double v)
    {
        try { v = to!double(raw); return true; }
        catch (Exception) { return false; }
    }

    if (n.hasBoxtype)
        if (auto p = n.boxtype in boxtypeMap)
            if (*p == d.box()) { n.boxtype = null; n.hasBoxtype = false; }
    Boxtype downBox;
    if (n.hasDownBoxtype && getDownBox(d, downBox))
        if (auto p = n.downBoxtype in boxtypeMap)
            if (*p == downBox) { n.downBoxtype = null; n.hasDownBoxtype = false; }
    if (n.color != -1 && n.color == cast(int) d.color()) n.color = -1;
    if (n.selectionColor != -1 && n.selectionColor == cast(int) d.selectionColor()) n.selectionColor = -1;
    if (n.labelcolorRaw != -1 && n.labelcolorRaw == cast(int) d.labelcolor()) n.labelcolorRaw = -1;
    if (n.labelfont >= 0 && n.labelfont == cast(int) d.labelfont()) n.labelfont = -1;
    if (n.labelsize >= 0 && n.labelsize == d.labelsize()) n.labelsize = -1;
    if (n.labeltype.length)
        if (auto p = n.labeltype in labeltypeMap)
            if (*p == d.labeltype()) n.labeltype = null;
    if (n.alignRaw >= 0 && n.alignRaw == cast(int) d.alignment()) n.alignRaw = -1;
    if (n.whenRaw >= 0 && n.whenRaw == cast(int) d.when()) n.whenRaw = -1;

    Font font;
    int size;
    if (getTextStuff(d, font, size))
    {
        if (n.textfont >= 0 && n.textfont == cast(int) font) n.textfont = -1;
        if (n.textsize >= 0 && n.textsize == size) n.textsize = -1;
    }
    Color textColor;
    if (n.textcolorRaw != -1 && getTextColor(d, textColor) && n.textcolorRaw == cast(int) textColor)
        n.textcolorRaw = -1;

    if (n.hLabelMargin >= 0 && n.hLabelMargin == d.horizontalLabelMargin()) n.hLabelMargin = -1;
    if (n.vLabelMargin >= 0 && n.vLabelMargin == d.verticalLabelMargin()) n.vLabelMargin = -1;
    if (n.imageSpacing >= 0 && n.imageSpacing == d.labelImageSpacing()) n.imageSpacing = -1;

    if (auto btn = cast(Button) d)
    {
        if (n.compactRaw.length && (n.compactRaw == "1") == btn.compact())
        {
            n.compactRaw = null;
            n.hasCompact = false;
        }
    }

    double v;
    if (auto slider = cast(Slider) d)
        if (n.hasSliderSize && parse(n.sliderSizeRaw, v) && cast(float) v == slider.sliderSize())
        {
            n.sliderSizeRaw = null;
            n.hasSliderSize = false;
        }
    double minimum, maximum, step, value;
    bool hasRange = true;
    if (auto val = cast(Valuator) d)
    {
        minimum = val.minimum(); maximum = val.maximum(); step = val.step(); value = val.value();
    }
    else if (auto sp = cast(Spinner) d)
    {
        minimum = sp.minimum(); maximum = sp.maximum(); step = sp.step(); value = sp.value();
    }
    else if (auto pr = cast(Progress) d)
    {
        minimum = pr.minimum(); maximum = pr.maximum(); step = double.nan; value = pr.value();
    }
    else if (auto po = cast(Positioner) d)
    {
        minimum = po.xminimum(); maximum = po.xmaximum(); step = po.xstep(); value = double.nan;
    }
    else
    {
        hasRange = false;
        if (auto btn = cast(Button) d) value = btn.value();
        else value = double.nan;
    }
    if (hasRange)
    {
        if (n.hasMinimum && parse(n.minimumRaw, v) && v == minimum) { n.minimumRaw = null; n.hasMinimum = false; }
        if (n.hasMaximum && parse(n.maximumRaw, v) && v == maximum) { n.maximumRaw = null; n.hasMaximum = false; }
        if (n.hasStep && parse(n.stepRaw, v) && v == step) { n.stepRaw = null; n.hasStep = false; }
    }
    if (n.hasValue && parse(n.valueRaw, v) && v == value) { n.valueRaw = null; n.hasValue = false; }
}

unittest
{
    // A property equal to the class default goes back to unset; one that
    // differs stays.
    auto n = new WidgetNode();
    n.typeName = "Button";
    auto d = defaultWidgetFor(n);
    assert(d !is null && defaultWidgetFor(n) is d);
    n.alignRaw = cast(int) d.alignment();
    n.boxtype = boxtypeKeyword(d.box());
    n.hasBoxtype = true;
    n.valueRaw = "0";
    n.hasValue = true;
    n.labelsize = d.labelsize() + 2;
    clearDefaultProperties(n);
    assert(n.alignRaw == -1 && !n.hasBoxtype && !n.hasValue);
    assert(n.labelsize == d.labelsize() + 2);

    auto s = new WidgetNode();
    s.typeName = "Slider";
    s.maximumRaw = "1";
    s.hasMaximum = true;
    s.minimumRaw = "-5";
    s.hasMinimum = true;
    clearDefaultProperties(s);
    assert(!s.hasMaximum && s.hasMinimum);
    FlGroup.current(null);
}

private void setTextFont(Widget w, Font font)
{
    foreach (T; TextStuffTypes)
        if (auto t = cast(T) w)
        {
            static if (__traits(compiles, t.textfont(font)))
                t.textfont(font);
            return;
        }
}

private void setTextSize(Widget w, int size)
{
    foreach (T; TextStuffTypes)
        if (auto t = cast(T) w)
        {
            t.textsize(size);
            return;
        }
}

/// Applies the Phase 1 property subset from `n` onto the already-
/// constructed `w`. Called both for the root window (against `into`
/// directly, with `applyXywh = false` -- see `instantiate()`'s own
/// comment) and for every other widget (against its freshly `new`'d
/// instance, with `applyXywh = true`, though for those `w` was already
/// constructed at `n.x/y/w/h` in `instantiateChild()` too -- reapplying
/// here is harmless and keeps this function the single place every
/// property, xywh included, gets applied). `projectDir` resolves
/// `imageFilename`/`deimageFilename` (the `Widget_Image` port) the same way `code_writer.d`'s own `projectDir_`
/// does; defaults to "." since most callers (a freshly palette-created
/// widget, every existing unittest) never have an image set anyway.
///
/// Public (not `private`) so `properties.d`'s `syncCurrentToLive()`
/// can call it too, as a live model->widget re-sync after every panel
/// edit -- the same single place every property gets applied,
/// reused for "re-apply after an edit" instead of only "apply once at
/// construction time".
void applyProperties(WidgetNode n, Widget w, string projectDir = ".", bool applyXywh = true)
{
    // A grid or flex child's rectangle belongs to its parent's layout (a
    // grid child's cell, or the cell it sits over as a transient widget),
    // not to the node, whose x/y/w/h is only what the widget was created
    // with: re-applying it would pull the child out of its place.
    bool gridOwnsXywh = false;
    if (auto grid = cast(Grid) w.parent())
    {
        GridCellInfo cellInfo;
        gridOwnsXywh = (cast(GridProxy) grid !is null)
            ? (cast(GridProxy) grid).cellInfo(w, cellInfo)
            : grid.cell(w) !is null;
    }
    else if (cast(Flex) w.parent() !is null)
        gridOwnsXywh = true;
    if (applyXywh && n.hasXywh && !gridOwnsXywh)
    {
        int offX, offY;
        scrollOffsetAbove(w, offX, offY);
        w.resize(n.x - offX, n.y - offY, n.w, n.h);
    }

    // Unconditional, unlike most other fields below -- `n.label` is
    // already "" whenever `!n.hasLabel` (every writer of these two
    // fields sets them together, e.g. `properties.fl`'s own
    // `wpGuiLabel` callback: `wn.hasLabel = v.length > 0`), so this
    // correctly clears the live widget's label too when the user
    // deletes it entirely. Gating this behind `if (n.hasLabel)` (the
    // same pattern most fields below use, where "unset" has a
    // meaningful non-blank default to fall back to) would be a real
    // bug: clearing the label would update the Node model
    // (and the project tree, which reads straight off it) but the
    // live canvas widget would keep showing its stale prior label forever,
    // since this line would simply never run again once `hasLabel` flipped
    // to `false`.
    w.label(n.label);

    if (n.hasBoxtype)
    {
        if (auto p = n.boxtype in boxtypeMap)
            w.box(*p);
    }

    // See `typeWordValueMap`'s own doc comment above -- not a
    // `WindowNode` case (a window's `typeWord` means "Double"/single,
    // handled separately, entirely at construction time via
    // `instantiateOne()`'s own class-selection switch, not via
    // `Widget.type()` here).
    if (n.typeWord.length && cast(WindowNode) n is null)
    {
        if (auto st = subtypeFor(n.typeName, n.typeWord))
            w.type(st.value);
        else if (auto m = subtypeMode(n.typeName, n.typeWord))
        {
            if (auto cc = cast(ColorChooser) w) cc.mode(m.value);
        }
        else if (auto p = n.typeWord in typeWordValueMap)
            w.type(*p);
    }

    if (n.color != -1) w.color(cast(Color) n.color);
    if (n.selectionColor != -1) w.selectionColor(cast(Color) n.selectionColor);

    // labelfont/labelsize: added alongside panels/properties.fl's own
    // matching edit fields so a
    // project loaded with either already set (e.g. radio.fl's own
    // `labelfont 1` rows) renders correctly on the canvas from the
    // start, not just after the user re-touches the field in the
    // property panel.
    if (n.labelfont >= 0) w.labelfont(cast(Font) n.labelfont);
    if (n.labelsize >= 0) w.labelsize(n.labelsize);

    // down_box/labeltype/align/when: added alongside panels/properties.fl's
    // own "Widget Style" section, same reasoning as labelfont/labelsize just above -- a
    // project loaded with any of these already set renders correctly
    // from the start.
    if (n.hasDownBoxtype)
        if (auto p = n.downBoxtype in boxtypeMap)
        {
            if (auto btn = cast(Button) w) btn.downBox(*p);
            else if (auto m = cast(Menu_) w) m.downBox(*p);
            else if (auto fi = cast(FileInput) w) fi.downBox(*p);
            else if (auto ic = cast(InputChoice) w) ic.downBox(*p);
        }
    if (n.labeltype.length)
        if (auto p = n.labeltype in labeltypeMap)
            w.labeltype(*p);
    if (n.alignRaw >= 0) w.alignment(cast(Align) n.alignRaw);
    if (n.whenRaw >= 0) w.when(cast(When) n.whenRaw);

    // labelcolor/text font-size-color/label margins/compact: the
    // Style tab's own callbacks (e.g. `applyLabelColor()`) correctly write
    // the model field in every case, and this function reads all of
    // them back. `labelcolor()`/
    // `horizontalLabelMargin()`/`verticalLabelMargin()`/
    // `labelImageSpacing()` are plain base-`Widget` methods (FLTK has no
    // such method on the base `Fl_Widget`); `compact()` is `Button`-only.
    //
    // `textfont()`/`textsize()`/`textcolor()` don't exist on the base
    // `Fl_Widget` either -- `Input_`/`ValueOutput`/`ValueInput`/
    // `ValueSlider`/`Menu_` each have their own independent, unrelated
    // version (confirmed real in each of those 5 classes' own D source),
    // all 5 covered here: e.g. `source/test/inactive.fl`'s
    // `ValueOutput` sets `textfont 5 textsize 24 textcolor 4` in real,
    // byte-identical-to-FLTK `.fl` text, and it applies on
    // the live canvas. A widget can only be one of these 5 unrelated
    // hierarchies at once, so a plain `if`/`else if` chain is exhaustive
    // and unambiguous.
    if (n.labelcolorRaw != -1) w.labelcolor(cast(Color) n.labelcolorRaw);
    if (n.textcolorRaw != -1) setTextColor(w, cast(Color) n.textcolorRaw);
    if (n.textfont >= 0) setTextFont(w, cast(Font) n.textfont);
    if (n.textsize >= 0) setTextSize(w, n.textsize);
    if (n.hLabelMargin >= 0) w.horizontalLabelMargin(n.hLabelMargin);
    if (n.vLabelMargin >= 0) w.verticalLabelMargin(n.vLabelMargin);
    if (n.imageSpacing >= 0) w.labelImageSpacing(n.imageSpacing);
    if (n.compactRaw.length)
        if (auto btn = cast(Button) w) btn.compact(n.compactRaw == "1");

    // value/minimum/maximum/step: for numerical
    // boxes, same as Label -- the live canvas must reflect the Value
    // defined in the Values group. `n.valueRaw`/`minimumRaw`/
    // `maximumRaw`/`stepRaw` are stored as raw D-expression text (a
    // hand-authored `.fl` file can genuinely put an arbitrary D
    // expression there, e.g. a named constant -- matching `shortcutRaw`'s
    // own documented "not a value this generator can evaluate" limit,
    // see this module's own top comment), so this can't unconditionally
    // apply them the way a real int/enum field can. But `properties.
    // fl`'s own "Values:" group (`valuesMinimum`/`valuesMaximum`/
    // `valuesStep`/`valuesValue`) is a plain numeric `ValueInput`
    // quartet that only ever writes `to!string(aDouble)` into these
    // fields in the first place -- so a best-effort `to!double` parse,
    // silently skipped when it doesn't parse (a hand-authored `.fl`
    // file's own non-numeric expression, the one case this genuinely
    // can't preview live), covers the common, UI-driven case for real.
    // `code_writer.d`'s own D-codegen still emits the raw text verbatim
    // either way, so nothing here can ever lose information -- only
    // fail to *preview* it live, exactly like `shortcutRaw` already
    // does. `minimum`/`maximum`/`step` apply to `Valuator` (slider/
    // counter/dial/roller/...) and `Spinner` (a `Group` subclass
    // in FLTK, not a `Valuator` -- duck-type-identical `minimum()`/
    // `maximum()`/`step()`/`value()` API, but no common base type to
    // dispatch through in this port either, matching FLTK's own
    // separate class hierarchy). `value` additionally applies to
    // `Button` -- its own checked/down state, sharing this
    // exact same `.fl` property and `properties.fl` field with
    // Valuator/Spinner (see the `else if (auto btn = cast(Button) w)`
    // branch just below for the full writeup), matching FLTK's own
    // `Widget_Node::read_property()`/`widget_panel.cxx` "Value:" field,
    // both of which handle all three kinds identically.
    {
        static bool tryParseDouble(string raw, out double v)
        {
            try { v = to!double(raw); return true; }
            catch (Exception) { return false; }
        }
        // `slider_size`: the slider knob's size (a fraction of the track).
        if (n.hasSliderSize)
        {
            double sliderSizeValue;
            if (auto slider = cast(Slider) w)
                if (tryParseDouble(n.sliderSizeRaw, sliderSizeValue))
                    slider.sliderSize(sliderSizeValue);
        }
        auto valuator = cast(Valuator) w;
        auto spinner = cast(Spinner) w;
        if (valuator !is null || spinner !is null)
        {
            double v;
            if (n.hasMinimum && tryParseDouble(n.minimumRaw, v))
            {
                if (valuator !is null) valuator.minimum(v);
                else spinner.minimum(v);
            }
            if (n.hasMaximum && tryParseDouble(n.maximumRaw, v))
            {
                if (valuator !is null) valuator.maximum(v);
                else spinner.maximum(v);
            }
            if (n.hasStep && tryParseDouble(n.stepRaw, v))
            {
                if (valuator !is null) valuator.step(v);
                else spinner.step(v);
            }
            if (n.hasValue && tryParseDouble(n.valueRaw, v))
            {
                if (valuator !is null) valuator.value(v);
                else spinner.value(v);
            }
        }
        else if (auto po = cast(Positioner) w)
        {
            // Minimum, Maximum and Step are both axes'.
            double v;
            if (n.hasMinimum && tryParseDouble(n.minimumRaw, v)) po.minimum(v);
            if (n.hasMaximum && tryParseDouble(n.maximumRaw, v)) po.maximum(v);
            if (n.hasStep && tryParseDouble(n.stepRaw, v)) po.step(v);
        }
        else if (auto pr = cast(Progress) w)
        {
            double v;
            if (n.hasMinimum && tryParseDouble(n.minimumRaw, v)) pr.minimum(cast(float) v);
            if (n.hasMaximum && tryParseDouble(n.maximumRaw, v)) pr.maximum(cast(float) v);
            if (n.hasValue && tryParseDouble(n.valueRaw, v)) pr.value(cast(float) v);
        }
        else if (auto btn = cast(Button) w)
        {
            // A `Button`'s own `value` (its checked/down state) shares
            // the exact same `.fl` "value N" property and the exact
            // same `properties.fl` "Values:" `valuesValue` field as
            // Valuator/Spinner above -- matches FLTK's own
            // `Widget_Node::read_property()` (`atoi(value)` for
            // `is_button()`, `strtod()` for a `Valuator`/`Spinner`) and
            // `widget_panel.cxx`'s own single shared "Value:" callback
            // (`is_button()` -> `((Fl_Button*)(q->o))->value(n != 0);`,
            // same `n` the Valuator/Spinner branches use). Same
            // best-effort `to!double` parse as above, since this port's
            // own `valuesValue` field writes the identical `to!string(
            // aDouble)` text regardless of which of the three kinds is
            // selected.
            double v;
            if (n.hasValue && tryParseDouble(n.valueRaw, v))
                btn.value(v != 0);
        }
    }

    // shortcutRaw needs no D-expression interpreter to live-apply.
    // FLTK's own `Widget_Node::read_property()`/`write_properties()`
    // (`Widget_Node.cxx`) store `shortcut` as a **plain integer**
    // (`strtol(f.read_word(), nullptr, 0)` / `f.write_string("shortcut
    // 0x%x", ...)`), never an arbitrary expression -- this port's own
    // `shortcutRaw` matches exactly (`widget_node.d`'s own doc comment:
    // "a raw int/hex literal"), and `properties.fl`'s own `wpGuiShortcut`
    // field (a real keystroke-capturing `ShortcutButton`, matching
    // FLTK's own `wp_gui_shortcut`) only ever writes `format("0x%x",
    // sc)` into it. So the same best-effort literal parse `value`/
    // `minimum`/`maximum`/`step` already get above applies here too --
    // just with an explicit hex radix, since `to!uint` doesn't auto-
    // detect a `"0x"` prefix the way a D/C integer literal would.
    // Dispatches on the same 4 widget kinds FLTK's own `is_button()`/
    // `Input_Node`/`Value_Input_Node`/`Text_Display_Node` branch does.
    if (n.hasShortcut)
    {
        bool tryParseShortcut(string raw, out uint v)
        {
            import std.string : startsWith;
            try
            {
                v = (raw.startsWith("0x") || raw.startsWith("0X"))
                    ? to!uint(raw[2 .. $], 16) : to!uint(raw);
                return true;
            }
            catch (Exception) { return false; }
        }
        uint sc;
        if (tryParseShortcut(n.shortcutRaw, sc))
        {
            if (auto btn = cast(Button) w) btn.shortcut(sc);
            else if (auto in_ = cast(Input_) w) in_.shortcut(sc);
            else if (auto vi = cast(ValueInput) w) vi.shortcut(sc);
            else if (auto td = cast(TextDisplay) w) td.shortcut(sc);
        }
    }

    // hidden/deactivated are applied bidirectionally for ordinary
    // child widgets (an explicit `else` branch too), not just the
    // "turn it on" half a one-shot fresh-construction call would need
    // -- this function also now doubles as the live model->widget
    // re-sync path the property panel calls after every edit (see
    // `properties.d`'s `syncCurrentToLive()`), where a field can
    // toggle back off just as easily as it toggled on (e.g.
    // unchecking "Visible" after it was already hidden once).
    // Gated on `applyXywh` -- the same flag that already means "this
    // is the root canvas window, not an ordinary child" -- because
    // `w.show()`/`w.activate()` dispatch virtually, and for the root
    // canvas `w` is actually a `Window`: an unconditional `w.show()`
    // there would call `Window.show()`, mapping a real X11 window as
    // a side effect of a completely unrelated property sync, instead
    // of the base `Widget.show()`'s plain visibility-flag toggle an
    // ordinary child gets. The root window's own visibility isn't a
    // panel-editable property anyway (nothing calls this with
    // `applyXywh == false` from a "Visible" checkbox).
    if (n.hidden) w.hide();
    else if (applyXywh) w.show();
    if (n.deactivated) w.deactivate();
    else if (applyXywh) w.activate();
    w.tooltip(n.tooltip);

    // image/deimage (the `Widget_Image` port): unlike `code_writer.d`'s own `writeWidgetImage()` (which embeds
    // the file's bytes into generated D), the live canvas just loads
    // the file directly off disk via the already-real codec's own
    // `this(string filename)` constructor -- simpler here since there's
    // no "generate self-contained source" constraint for a live preview.
    // A missing/invalid file doesn't throw (every codec here mirrors
    // FLTK's own `Fl_Image::ld(ERR_FILE_ACCESS)` pattern -- see
    // e.g. `fl.png_image.PngImage`'s own constructor), so no try/catch
    // is needed at this call site either.
    // `scaleImageW`/`.scaleImageH` (`WidgetNode`'s own doc comment) are
    // real both for the generated-D codegen path (`code_writer.d`'s own
    // trailing `.scale(...)` call, ported from `Widget_Image::write_
    // code()`) and applied here: a `.fl` file with a real
    // `scale_image {w h}` (e.g. `settings.fl`'s own tab icons,
    // `pixmaps/*_64.svg` scaled down to `{36 24}`) generates correctly-
    // sized code and shows the image at that size on the
    // live canvas too. Same "0 falls back to the image's own
    // natural size" rule as `code_writer.d`'s version.
    if (n.hasImage && n.imageFilename.length)
        if (auto img = loadImageFile(buildPath(projectDir, n.imageFilename)))
        {
            if (n.scaleImageW || n.scaleImageH)
                img.scale(n.scaleImageW > 0 ? n.scaleImageW : img.dataW(),
                    n.scaleImageH > 0 ? n.scaleImageH : img.dataH(), false, true);
            w.image(img);
        }
    if (n.hasDeimage && n.deimageFilename.length)
        if (auto img = loadImageFile(buildPath(projectDir, n.deimageFilename)))
        {
            if (n.scaleDeimageW || n.scaleDeimageH)
                img.scale(n.scaleDeimageW > 0 ? n.scaleDeimageW : img.dataW(),
                    n.scaleDeimageH > 0 ? n.scaleDeimageH : img.dataH(), false, true);
            w.deimage(img);
        }
    // `Widget.image()` doesn't redraw by itself; a changed image or scale
    // (the Image Options dialog) shows at once, as FLTK's scale callbacks
    // redraw the widget and its parent.
    if (n.hasImage || n.hasDeimage)
    {
        w.redraw();
        if (w.parent() !is null) w.parent().redraw();
    }

    // resizableFlag: added alongside panels/properties.fl's own
    // "Attributes:" section. `w.parent()` is already the ambient live group by this
    // point -- every widget ctor auto-adds itself to `FlGroup.current()`
    // before `applyProperties()` ever runs (see `fl.widget.Widget`'s
    // own constructor) -- except for the root window itself (`w is
    // into` in `instantiate()`, no live parent group to designate),
    // matching `code_writer.d`'s own D-codegen for that case (`Window.
    // resizable(itself)`, a self-reference `FlGroup.resizable()` has no
    // equivalent of here since the canvas *is* the window, not a child
    // of one).
    if (n.resizableFlag)
        if (auto parentGroup = cast(FlGroup) w.parent())
            parentGroup.resizable(w);
}

/// Builds a real `MenuItem[]` array from `n`'s own `MenuItemNode`
/// children and applies it via `.menu(items)` -- the live-canvas
/// counterpart of `code_writer.d`'s `writeMenuOwnerNode()`/
/// `writeMenuItemLiteral()` (same field set, same `MenuFlags`
/// combination via `menuItemFlags()` just below). Previously entirely
/// missing here: a `Choice`/`Menu_Button`/`Menu_Bar`/`Input_Choice`
/// populated the real, declarative Fluid way (literal `MenuItem {}`
/// children in the `.fl` tree, as opposed to a `setup{}` code snippet
/// -- the two cases are genuinely different problems) rendered as an
/// empty menu on the canvas even though the very same project already
/// generates a correctly populated D `MenuItem[]` array. No-op for
/// anything that isn't a `Menu_` (every ordinary leaf/group widget), so
/// safe to call unconditionally right after `applyProperties()`.
///
/// `rebuild` distinguishes the two FLTK call sites: at construction a
/// node with no items keeps the widget's own starting menu (a `Choice`'s
/// "CHOICE" placeholder), while a rebuild after the node's items changed
/// (FLTK's `Menu_Base_Node::build_menu()`, run on every add, move,
/// delete, or item property edit) clears the menu when no items are left.
///
/// A `MenuItemNode`'s own `callback` text can't be applied here (raw D
/// source, the same standing "no D-expression interpreter" limitation
/// setup code has -- see this module's own top comment) -- every live
/// menu item's callback is `null`. Its shortcut is applied
/// (`menuItemShortcut()`).
void applyMenuItems(WidgetNode n, Widget w, bool rebuild = false, string projectDir = ".")
{
    // `InputChoice` is a `Group` FLTK too (embeds a real `Input` +
    // `MenuButton` rather than being a `Menu_` itself), so its own menu
    // lives on `menubutton()`, not `w` directly -- without this,
    // an `InputChoice`'s live-canvas
    // dropdown would always be empty regardless of its `MenuItemNode`
    // children, unlike `Choice`/`MenuButton`/`MenuBar`.
    Menu_ m;
    if (auto ic = cast(InputChoice) w)
        m = ic.menubutton();
    else
        m = cast(Menu_) w;
    if (m is null) return;

    // `uses_font_menu` (`fluid.font_menu`'s own doc comment): a shared
    // font list instead of literal `MenuItem {}` children, so there are
    // none to walk here -- populate the live canvas from the same
    // shared array `code_writer.d`'s own codegen path uses, matching
    // FLTK's real menu text/order exactly, instead of showing an
    // empty dropdown while editing.
    if (n.usesFontMenu)
    {
        m.menu(fontMenuItems());
        return;
    }
    // `uses_color_menu` (`fluid.color_menu`'s own doc comment): same
    // mechanism, for the 14-entry quick-pick color list instead.
    if (n.usesColorMenu)
    {
        m.menu(colorMenuItems());
        return;
    }

    MenuItem[] items;
    Node[] itemNodes;
    appendMenuItems(n, items, itemNodes, projectDir);
    // FLTK's `Menu_Base_Node::build_menu()` clears the menu when the last
    // item is gone, so a deleted item doesn't linger on the canvas.
    if (items.length == 0)
    {
        if (!rebuild) return;
        m.menu(null);
        w.redraw();
        return;
    }

    // `fl.menu_item`'s own item-array walk relies on a trailing
    // null-text sentinel to know where the array ends, same as
    // `code_writer.d`'s own generated `MenuItem(null),` -- see that
    // function's own comment for why this isn't optional.
    items ~= MenuItem(null);
    m.menu(items);
    w.redraw();
}

/// Same walk `applyMenuItems()` uses to populate a live `Menu_`'s items,
/// returning just the `MenuItemNode`/`SubmenuNode` side (a `null` entry
/// marks a submenu-closing sentinel, matching `appendMenuItems()`'s own
/// `MenuItem(null)`) -- lets a caller that already has a picked item's
/// index (via `Menu_.findIndex()` on the live `const(MenuItem)*` `Menu_.
/// mvalue()` returns) map it back to the source node. Used by `canvas.d`'s
/// menu click-test (ported from `Menu_Base_Node::click_test()`/
/// `Input_Choice_Node::click_test()`, `nodes/Menu_Node.cxx`) -- recomputing
/// this fresh on every click rather than caching it alongside the applied
/// `MenuItem[]` is safe and simpler: the walk is a pure function of `n`'s
/// own children, unchanged between the paint that last called
/// `applyMenuItems()` and the click that reads it back.
package(fluid) Node[] menuItemNodeMap(WidgetNode n)
{
    MenuItem[] items;
    Node[] itemNodes;
    appendMenuItems(n, items, itemNodes, null);
    return itemNodes;
}

/// Appends `n`'s own `MenuItemNode` children into `items`, recursing
/// into a `SubmenuNode` child's own children and closing that nesting
/// level with a `MenuItem(null)` sentinel before continuing -- the
/// live-canvas counterpart of `code_writer.d`'s own recursive
/// `writeMenuOwnerNode()`/`writeMenuItemLiteral()` walk. Matches
/// `fl.menu_item`'s own flat, sentinel-delimited embedded-submenu
/// format (see `validateMenuArray()`'s doc comment in `fl.menu_item`):
/// a `menuSubmenu`-flagged item's nested items follow it inline in the
/// same array, closed by a matching null-text entry, even when that
/// submenu has zero children -- an *unconditional* close, not "only if
/// there's something to close", since a missing sentinel here is
/// exactly the "consumes the rest of the array" hazard that function's
/// own doc comment describes.
///
/// An item with an image shows it, with its label beside it when it has one
/// (`Menu_Base_Node::build_menu()`'s image/`Fl_Multi_Label` branch), scaled
/// as the node says. A null `projectDir` loads no images (the node map
/// needs only the nodes).
private void appendMenuItems(WidgetNode n, ref MenuItem[] items, ref Node[] itemNodes, string projectDir)
{
    foreach (c; n.children)
    {
        auto mi = cast(MenuItemNode) c;
        if (mi is null) continue;
        Labeltype labeltype = Labeltype.normalLabel;
        if (mi.labeltype.length)
            if (auto p = mi.labeltype in labeltypeMap)
                labeltype = *p;
        // A null label marks the end of a menu level, so an unlabeled
        // item shows FLTK's own "(nolabel)" placeholder instead
        // (`Menu_Base_Node::build_menu()`).
        Image img;
        if (projectDir !is null && mi.hasImage && mi.imageFilename.length)
        {
            img = loadImageFile(buildPath(projectDir, mi.imageFilename));
            if (img !is null && (mi.scaleImageW || mi.scaleImageH))
                img.scale(mi.scaleImageW > 0 ? mi.scaleImageW : img.dataW(),
                    mi.scaleImageH > 0 ? mi.scaleImageH : img.dataH(), false, true);
        }
        bool hasLabel = mi.hasLabel && mi.label.length;
        items ~= MenuItem(hasLabel ? mi.label : (img !is null ? "" : "(nolabel)"), menuItemShortcut(mi), null, menuItemFlags(mi),
            labeltype,
            mi.labelfont >= 0 ? cast(Font) mi.labelfont : 0,
            mi.labelsize >= 0 ? mi.labelsize : 0,
            mi.labelcolorRaw != -1 ? cast(Color) mi.labelcolorRaw : 0);
        if (img !is null) items[$ - 1].image(img);
        itemNodes ~= mi;
        if (mi.canHaveChildren())
        {
            appendMenuItems(mi, items, itemNodes, projectDir);
            items ~= MenuItem(null);
            itemNodes ~= null;
        }
    }
}

/// The item's shortcut as the integer `MenuItem` takes, from the `.fl`
/// file's decimal or `0x` hex form; 0 for none or for a submenu, whose
/// shortcut field FLTK disables (`Submenu_Node::is_button() == 0`). Shown
/// in the canvas menu as in FLTK's `build_menu()`; the canvas window
/// keeps the key itself from reaching the menu (`ProjectCanvas.
/// onShortcut`).
private int menuItemShortcut(MenuItemNode mi)
{
    import std.conv : to, ConvException;
    import std.string : strip, startsWith;

    if (!mi.hasShortcut || mi.canHaveChildren()) return 0;
    auto raw = mi.shortcutRaw.strip();
    try
        return (raw.startsWith("0x") || raw.startsWith("0X"))
            ? cast(int) to!uint(raw[2 .. $], 16) : cast(int) to!uint(raw);
    catch (ConvException)
        return 0;
}

/// FLTK: `Menu_Item_Node::flags()` (`Menu_Node.cxx`) -- the live
/// `MenuFlags` word for one item, built from the same node properties as
/// `code_writer.d`'s identically-named `menuItemFlags()`.
private MenuFlags menuItemFlags(MenuItemNode mi)
{
    import std.string : strip;

    MenuFlags flags;
    if (mi.hasValue && mi.valueRaw.strip() != "0") flags |= menuValue;
    if (mi.deactivated) flags |= menuInactive;
    if (mi.hidden) flags |= menuInvisible;
    if (mi.hotspotFlag) flags |= menuDivider;
    if (mi.headline_) flags |= menuHeadline;
    if (mi.canHaveChildren()) flags |= menuSubmenu;
    if (mi.typeName == "CheckMenuItem") flags |= menuToggle;
    if (mi.typeName == "RadioMenuItem") flags |= menuRadio;
    return flags;
}

private immutable Labeltype[string] labeltypeMap;

shared static this()
{
    labeltypeMap = [
        "NORMAL_LABEL": Labeltype.normalLabel,
        "NO_LABEL": Labeltype.noLabel,
        "SHADOW_LABEL": Labeltype.shadowLabel,
        "ENGRAVED_LABEL": Labeltype.engravedLabel,
        "EMBOSSED_LABEL": Labeltype.embossedLabel,
    ];
}

/// Which of this port's own already-real image codecs to construct for
/// a live-canvas preview, chosen by file extension -- the live-load
/// counterpart of `code_writer.d`'s own `imageClassFor()` (same extension
/// table, kept as a separate copy rather than shared since one picks a
/// D *class name string* for codegen and this one directly constructs
/// an `Image`; sharing would need its own small abstraction for little
/// benefit at this size, matching `fontNames`/`labeltypeMap`'s own
/// "not worth a shared table" precedent elsewhere in this port). `null`
/// for an unrecognized extension -- the caller just skips setting the
/// image rather than erroring the whole canvas render. `package(fluid)`,
/// not `private`: `panels/properties.fl`'s own "Image:"/"Inactive:" fields
/// reuse this directly to live-apply an edit, matching `boxtypeMap`'s
/// own visibility widening for the same "one copy, two consumers"
/// reason.
///
/// A file that can't be opened, or isn't a readable image, is reported
/// through `onImageLoadError` with FLTK's own messages
/// (`Image_Asset_Map::find_or_create()`, `proj/Image_Asset_Map.cxx`).
package(fluid) Image loadImageFile(string path)
{
    import std.file : exists, isFile;
    import std.format : format;
    import std.path : extension;
    import std.string : toLower;

    if (!exists(path) || !isFile(path))
    {
        if (onImageLoadError !is null)
            onImageLoadError(format("Can't open image file:\n%s\n%s", path, "No such file or directory"));
        return null;
    }

    Image img;
    switch (path.extension.toLower)
    {
    case ".png": img = new PngImage(path); break;
    case ".jpg": case ".jpeg": img = new JpegImage(path); break;
    case ".gif": img = new GifImage(path); break;
    case ".bmp": img = new BMPImage(path); break;
    case ".xpm": img = new XPMImage(path); break;
    case ".xbm": img = new XBMImage(path); break;
    case ".ico": img = new ICOImage(path); break;
    case ".svg": case ".svgz": img = new SvgImage(path); break;
    case ".pnm": case ".pbm": case ".pgm": case ".ppm": img = new PNMImage(path); break;
    default: break;
    }
    if (img is null || img.w() == 0 || img.h() == 0)
    {
        if (onImageLoadError !is null)
            onImageLoadError(format("Can't read image file:\n%s\nunrecognized image format", path));
        return null;
    }
    return img;
}

/// Receives `loadImageFile()`'s error messages; `gui_main.d` shows them.
/// Unset (headless use, unit tests), errors are silent.
package(fluid) void delegate(string) onImageLoadError;

unittest
{
    // A Conditional node sitting among a window's own widget-tree children
    // has no live widget of its own, but its own children still need to
    // be instantiated -- otherwise the interactive canvas would silently
    // fail to render (or hit-test) anything nested inside one, even
    // though `code_writer.d`'s own codegen already walks into it for
    // real.
    import fluid.window_node : WindowNode;
    import fluid.widget_node : WidgetNode;

    FlGroup.current(null);

    auto rootNode = new WindowNode();
    rootNode.typeName = "Fl_Window";
    rootNode.x = 0; rootNode.y = 0; rootNode.w = 100; rootNode.h = 100;
    rootNode.hasXywh = true;

    auto cb = new ConditionalNode();
    cb.typeName = "conditional";
    cb.instanceName = "if (test())";
    rootNode.addChild(cb);

    auto boxNode = new WidgetNode();
    boxNode.typeName = "Fl_Box";
    boxNode.instanceName = "b";
    boxNode.x = 0; boxNode.y = 0; boxNode.w = 20; boxNode.h = 20;
    boxNode.hasXywh = true;
    cb.addChild(boxNode);

    auto into = new Window(100, 100);
    auto live = instantiate(rootNode, into);

    assert(cb !in live.widgetOf); // the Conditional node itself has no live widget
    auto boxWidget = boxNode in live.widgetOf;
    assert(boxWidget !is null); // but its child widget was still instantiated
    assert((*boxWidget).parent() is into); // ...directly under the window, matching FLTK

    FlGroup.current(null);
}

unittest
{
    // The Image Options scale fields: a node's scale reaches the live image.
    import fluid.widget_node : WidgetNode;
    import std.file : getcwd;
    import std.path : buildPath;

    FlGroup.current(null);

    auto n = new WidgetNode();
    n.typeName = "Fl_Box";
    n.x = 0; n.y = 0; n.w = 100; n.h = 100;
    n.hasXywh = true;
    n.hasImage = true;
    n.imageFilename = buildPath(getcwd(), "source/test/desktop/checkers-32.png");

    auto win = new Window(200, 200);
    win.begin();
    auto box = new Box(0, 0, 100, 100);
    win.end();

    applyProperties(n, box, ".");
    assert(box.image() !is null);
    assert(box.image().w() == 32 && box.image().h() == 32);

    n.scaleImageW = 64;
    n.scaleImageH = 48;
    applyProperties(n, box, ".");
    assert(box.image().w() == 64 && box.image().h() == 48);

    n.scaleImageW = 0;
    n.scaleImageH = 0;
    applyProperties(n, box, ".");
    assert(box.image().w() == 32 && box.image().h() == 32);

    FlGroup.current(null);
}

/// Per-type default geometry for a freshly-created widget -- this
/// port's counterpart to FLTK's `Widget_Node::ideal_size()` and its
/// ~12 per-type overrides (`nodes/Widget_Node.cxx`, `nodes/Button_Node.
/// cxx`, `nodes/Group_Node.cxx`, `nodes/factory.cxx`'s own per-
/// prototype-class overrides), called from `add_new_widget_from_user()`
/// for *every* newly created widget, drag-dropped or palette-clicked
/// alike.
///
/// Backed by the real `fluid.
/// layout_suite.LayoutList`: every formula below reads `layout.
/// labelsize`/`layout.textsizeNotNull()` from the *actual current*
/// Layout Suite preset, matching FLTK's own `Fluid.proj.
/// layout->labelsize`/`textsize_not_null()` exactly (see `layout_suite.d`'s
/// own top comment for what's ported of that subsystem and what's
/// still deliberately narrower). `Snap_Action::better_size()`'s own
/// grid-snapping pass (FLTK runs it after computing the raw ideal
/// size) is real too -- see `fluid.snap_action.betterSize()`,
/// applied at the very end of this function.
///
/// Containers (`Group`/`Tabs`/`Wizard`/`Pack`/`Scroll`/`Tile`/`Flex`/
/// `Grid`) take half the size of the parent they go into
/// (`parentW`/`parentH`, `Group_Node::ideal_size()`), or 140x140 when
/// there is no parent size to go on.
///
/// Everything not explicitly listed here (`Terminal` and any type
/// without a node of its own in FLTK) falls back to `120x100`,
/// FLTK's `Widget_Node::ideal_size()` default.
package(fluid) void idealSizeFor(string typeName, out int w, out int h,
    int parentW = 0, int parentH = 0, bool vertical = false)
{
    import fluid.layout_suite : layoutList;
    import fluid.snap_action : betterSize;
    import fluid.code_writer : stripFlPrefix;

    auto layout = layoutList.current();

    // The `switch` below has bare, no-prefix,
    // no-underscore case labels ("ReturnButton", "FileBrowser", ...),
    // matching what `gui_main.d`'s `addWidget()`/`insertWidget()` sets
    // `Node.typeName` to when a widget is created via the "&New" menu
    // or widget palette. But `project_reader.d`'s real `.fl`-file
    // parser (`parseNode()`) sets `typeName` to the literal token read
    // from the file -- FLTK's actual `.fl` syntax, always
    // "Fl_"-prefixed *and* underscored ("Fl_Return_Button",
    // "Fl_Button", even "Fl_Box"), which wouldn't match any
    // `case` here directly (not even the single-word ones, since "Fl_Button" !=
    // "Button"), so without normalizing, *every* widget loaded from a saved `.fl` file would fall
    // through to the generic `120x100` default regardless of its real
    // type -- silently wrong ideal sizes, which would starve
    // `fluid.snap_action.SnapWidgetIdealWidth`/`Height`'s resize-hint
    // guides of a real target to snap to for any widget in a loaded
    // project. Normalizing through `code_writer.d`'s own established
    // `stripFlPrefix()` (already used there for the exact same
    // `Fl_Round_Button` -> `RoundButton` translation, generating D
    // class names) fixes both code paths at once, and also covers a
    // narrower case that would otherwise exist even for freshly-added widgets:
    // `ReturnButton`/`LightButton`/`CheckButton`/`RoundButton`/
    // `CheckBrowser`/`FileBrowser`/`FileInput`/`ValueOutput` already
    // matched correctly when added via the GUI, but would have quietly
    // gone back to wrong (120x100) sizing the moment that same project
    // was saved and reloaded.
    typeName = stripFlPrefix(typeName);

    switch (typeName)
    {
    case "Group": case "Tabs": case "Wizard": case "Pack": case "Scroll":
    case "Tile": case "Flex": case "Grid":
        // `Group_Node::ideal_size()`: half the parent, else 140x140.
        if (parentW > 0 && parentH > 0)
        {
            w = parentW / 2;
            h = parentH / 2;
        }
        else
        {
            w = 140; h = 140;
        }
        break;

    case "Button": case "RepeatButton": case "ShortcutButton":
        h = layout.labelsize + 8;
        w = layout.labelsize * 4 + 8;
        break;
    case "ReturnButton":
        h = layout.labelsize + 8;
        w = layout.labelsize * 4 + 8 + h; // room for the return-arrow symbol
        break;
    case "LightButton": case "CheckButton": case "RoundButton":
        h = layout.labelsize + 8;
        w = layout.labelsize * 4 + 8 + layout.labelsize; // room for the light/check/dot
        break;

    case "Browser": case "CheckBrowser": case "FileBrowser": case "Tree":
        w = 120; h = 160;
        break;
    case "HtmlView": case "MarkdownView": case "Table":
        w = 160; h = 120;
        break;
    case "MarkdownEditor": // two panes side by side
        w = 320; h = 160;
        break;

    case "Slider": case "ValueSlider": case "Scrollbar": case "Roller":
        // Lying down, the way the widget bin draws them and Fluid creates
        // them (see `startsHorizontal()`); standing up when `vertical`.
        h = layout.labelsize + 8;
        w = 4 * h;
        if (vertical)
        {
            import std.algorithm.mutation : swap;
            swap(w, h);
        }
        break;
    case "Input": case "Output": case "FloatInput": case "IntInput":
    case "MenuBar": case "MenuButton": case "Choice": case "InputChoice":
    case "ThemeChoice":
        h = layout.textsizeNotNull() + 8;
        w = layout.textsizeNotNull() * 6 + 8;
        break;
    case "ValueInput": case "Spinner":
        h = layout.textsizeNotNull() + 8;
        w = layout.textsizeNotNull() * 4 + 8;
        break;
    case "TextDisplay": case "TextEditor":
        h = layout.textsizeNotNull() * 4 + 8;
        w = layout.textsizeNotNull() * 10 + 8;
        break;

    case "Counter":
        h = layout.textsizeNotNull() + 8;
        w = layout.textsizeNotNull() * 4 + 4 * h; // room for the increment/decrement arrows
        break;
    case "Adjuster":
        h = layout.labelsize + 8;
        w = 3 * h;
        break;
    case "Dial":
        w = 60; h = 60;
        break;
    case "ValueOutput":
        h = layout.textsizeNotNull() + 8;
        w = layout.textsizeNotNull() * 4 + 8;
        break;
    case "FileInput":
        h = layout.textsizeNotNull() + 8 + 10; // the directory bar adds 10px
        w = layout.textsizeNotNull() * 10 + 8;
        break;

    case "Box":
        w = 100; h = 100;
        break;
    case "Clock":
    case "ClockOutput":
        w = 80; h = 80;
        break;
    case "Progress":
        h = layout.labelsize + 8;
        w = layout.labelsize * 12;
        break;
    case "ColorChooser":
        w = 215; h = 115; // its natural size
        break;
    case "Positioner":
        w = 100; h = 100;
        break;

    default:
        w = 120; h = 100; // Widget_Node's own generic default
        break;
    }

    betterSize(w, h);
}

/// The label a newly-created widget of `typeName` starts with: the
/// literal label each FLTK `..._Node::widget()` factory passes to its
/// widget's constructor (`Fl_Button(x,y,w,h,"Button")` and so on, in
/// `fluid/nodes/factory.cxx`, `factory.h`, `Button_Node.cxx` and
/// `Menu_Node.h`). `Float_Input`/`Int_Input` are `Fl_Input` subtypes in
/// FLTK, created by `Input_Node::widget()`, so they share "input:". Types
/// whose factory passes no label get none.
package(fluid) string defaultLabelFor(string typeName)
{
    import fluid.code_writer : stripFlPrefix;

    typeName = stripFlPrefix(typeName);
    switch (typeName)
    {
    case "Button": case "ReturnButton": case "RepeatButton":
    case "LightButton": case "CheckButton": case "RoundButton":
        return "Button";
    case "Slider": case "ValueSlider":
        return "slider:";
    case "ValueInput": case "ValueOutput":
        return "value:";
    case "Counter":
        return "counter:";
    case "Spinner":
        return "spinner:";
    case "Input": case "FloatInput": case "IntInput":
        return "input:";
    case "Output":
        return "output:";
    case "FileInput":
        return "file:";
    case "Box": case "Progress":
        return "label";
    case "MenuButton":
        return "menu";
    case "Choice":
        return "choice:";
    case "ThemeChoice":
        return "theme:";
    case "InputChoice":
        return "input choice:";
    default:
        return "";
    }
}

/// The name a newly-created code node of `typeName` (the `.fl` keyword)
/// starts with: an example of what goes there. Empty for every other
/// type. A Function placed at the top of a project that has no `main()`
/// yet loses this name and becomes `main()` (`gui_main.d`'s
/// `nameNewFunction()`).
package(fluid) string defaultNameFor(string typeName)
{
    switch (typeName)
    {
    case "Function": return "makeWindow()";
    case "code": return `writeln("Hello, World!");`;
    case "conditional": return "version (all)";
    case "comment": return "my comment";
    case "class": return "UserInterface";
    default: return "";
    }
}

unittest
{
    int w, h;
    idealSizeFor("Box", w, h);
    assert(w == 100 && h == 100);

    idealSizeFor("Dial", w, h);
    assert(w == 60 && h == 60);

    // Unknown/generic-default types (every type FLTK itself never
    // overrides ideal_size() for either).
    idealSizeFor("Terminal", w, h);
    assert(w == 120 && h == 100);
    idealSizeFor("SomeTypeThatDoesNotExist", w, h);
    assert(w == 120 && h == 100);

    // Menu bars and inputs are one text line high; sliders are 4x as
    // wide as tall, or as tall as wide standing up; containers halve
    // their parent.
    idealSizeFor("MenuBar", w, h);
    assert(h < 40);
    idealSizeFor("Slider", w, h);
    assert(w > h);
    idealSizeFor("Roller", w, h, 0, 0, true);
    assert(h > w);
    idealSizeFor("Group", w, h, 400, 300);
    assert(w >= 200 && h >= 150 && w < 240 && h < 190);
}

/// Whether a new widget of `typeName` is created lying down: the
/// valuators whose class defaults to standing up but whose widget-bin
/// icon lies down get the Horizontal subtype when Fluid creates them.
package(fluid) bool startsHorizontal(string typeName)
{
    import fluid.code_writer : stripFlPrefix;
    switch (stripFlPrefix(typeName))
    {
    case "Slider": case "ValueSlider": case "Scrollbar": case "Roller":
        return true;
    default:
        return false;
    }
}

/// Whether a widget of `typeName` with the `type` keyword `typeWord`
/// stands up: one of the `startsHorizontal()` kinds without a horizontal
/// subtype (no keyword at all is the class's own vertical default).
package(fluid) bool standsUp(string typeName, string typeWord)
{
    return startsHorizontal(typeName)
        && (typeWord.length == 0 || typeWord == "Vertical" || typeWord == "Vert Fill"
            || typeWord == "Vert Knob");
}

unittest
{
    assert(startsHorizontal("Fl_Value_Slider") && startsHorizontal("Roller"));
    assert(!startsHorizontal("Dial"));
    assert(standsUp("Slider", "") && standsUp("Fl_Slider", "Vert Knob"));
    assert(!standsUp("Slider", "Horizontal") && !standsUp("Slider", "Horz Fill"));
    assert(!standsUp("Dial", ""));
}

unittest
{
    assert(defaultLabelFor("Button") == "Button");
    assert(defaultLabelFor("Fl_Return_Button") == "Button"); // .fl-file dialect, "Fl_"-prefixed+underscored
    assert(defaultLabelFor("RoundButton") == "Button");
    assert(defaultLabelFor("Counter") == "counter:");
    assert(defaultLabelFor("ValueSlider") == "slider:");
    assert(defaultLabelFor("Box") == "label");
    assert(defaultLabelFor("Group") == "");
    assert(defaultLabelFor("Input") == "input:");
    assert(defaultLabelFor("Output") == "output:");
    assert(defaultLabelFor("FileInput") == "file:");
    assert(defaultLabelFor("Slider") == "slider:");
    assert(defaultLabelFor("ValueInput") == "value:");
    assert(defaultLabelFor("ValueOutput") == "value:");
    assert(defaultLabelFor("Spinner") == "spinner:");
    assert(defaultLabelFor("Progress") == "label");
}

unittest
{
    // Regression coverage: `applyProperties()` must apply labelcolor/text font-size-color/
    // label margins/compact to the live widget, matching the Style
    // tab's own callbacks (e.g. `applyLabelColor()`), which write the
    // model field.
    FlGroup.current(null);

    auto wn = new WidgetNode();
    wn.typeName = "Fl_Input";
    wn.labelcolorRaw = cast(int) red;
    wn.textfont = cast(int) courier;
    wn.textsize = 18;
    wn.textcolorRaw = cast(int) blue;
    wn.hLabelMargin = 5;
    wn.vLabelMargin = 7;
    wn.imageSpacing = 3;

    auto w = instantiateOne(wn);
    assert(w.labelcolor() == red);
    auto in_ = cast(Input_) w;
    assert(in_ !is null);
    assert(in_.textfont() == courier);
    assert(in_.textsize() == 18);
    assert(in_.textcolor() == blue);
    assert(w.horizontalLabelMargin() == 5);
    assert(w.verticalLabelMargin() == 7);
    assert(w.labelImageSpacing() == 3);

    auto bn = new WidgetNode();
    bn.typeName = "Fl_Button";
    bn.compactRaw = "1";
    auto b = instantiateOne(bn);
    assert((cast(Button) b).compact());

    FlGroup.current(null);
}

unittest
{
    // Regression coverage for the `ValueOutput`/`ValueInput`/
    // `ValueSlider`/`Menu_` textfont/textsize/textcolor dispatch
    // (e.g. `source/test/inactive.fl`'s `ValueOutput` sets `textfont 5
    // textsize 24 textcolor 4` in real, byte-identical-to-FLTK `.fl`
    // text, all of which must apply on the live canvas).
    FlGroup.current(null);

    auto von = new WidgetNode();
    von.typeName = "Fl_Value_Output";
    von.textfont = cast(int) courier;
    von.textsize = 24;
    von.textcolorRaw = cast(int) blue;
    auto vo = cast(ValueOutput) instantiateOne(von);
    assert(vo !is null);
    assert(vo.textfont() == courier);
    assert(vo.textsize() == 24);
    assert(vo.textcolor() == blue);

    auto vin_n = new WidgetNode();
    vin_n.typeName = "Fl_Value_Input";
    vin_n.textfont = cast(int) courier;
    vin_n.textsize = 18;
    vin_n.textcolorRaw = cast(int) red;
    auto vi = cast(ValueInput) instantiateOne(vin_n);
    assert(vi !is null);
    assert(vi.textfont() == courier);
    assert(vi.textsize() == 18);
    assert(vi.textcolor() == red);

    auto vsn = new WidgetNode();
    vsn.typeName = "Fl_Value_Slider";
    vsn.textfont = cast(int) courier;
    vsn.textsize = 12;
    vsn.textcolorRaw = cast(int) blue;
    auto vs = cast(ValueSlider) instantiateOne(vsn);
    assert(vs !is null);
    assert(vs.textfont() == courier);
    assert(vs.textsize() == 12);
    assert(vs.textcolor() == blue);

    auto mn = new WidgetNode();
    mn.typeName = "Fl_Choice";
    mn.textfont = cast(int) courier;
    mn.textsize = 16;
    mn.textcolorRaw = cast(int) red;
    auto m = cast(Menu_) instantiateOne(mn);
    assert(m !is null);
    assert(m.textfont() == courier);
    assert(m.textsize() == 16);
    assert(m.textcolor() == red);

    FlGroup.current(null);
}

unittest
{
    // Regression coverage: menu items must apply to
    // the live canvas.
    // A Choice populated the real, declarative way (literal MenuItem
    // {} children) must render its real menu on the canvas,
    // matching the same project's own generated D, which correctly builds
    // and applies the array via code_writer.d's writeMenuOwnerNode().
    FlGroup.current(null);

    auto cn = new WidgetNode();
    cn.typeName = "Choice";

    auto item1 = new MenuItemNode();
    item1.label = "First";
    item1.hasLabel = true;
    cn.addChild(item1);

    auto item2 = new MenuItemNode();
    item2.label = "Second";
    item2.hasLabel = true;
    item2.hotspotFlag = true; // reused as "divider" for a menu item
    cn.addChild(item2);

    auto item3 = new MenuItemNode();
    item3.label = "Third";
    item3.hasLabel = true;
    item3.headline_ = true;
    cn.addChild(item3);

    auto w = instantiateOne(cn);
    applyMenuItems(cn, w);
    auto choice = cast(Choice) w;
    assert(choice !is null);
    assert(choice.size() == 4); // 3 items + trailing sentinel
    assert(choice.text(0) == "First");
    assert(choice.text(1) == "Second");
    assert((choice.menu()[1].flags & menuDivider) != 0);
    assert(choice.text(2) == "Third");
    assert((choice.menu()[2].flags & menuHeadline) != 0);

    // A non-menu-owning widget (or one with no MenuItemNode children)
    // is a safe no-op, not a crash -- confirms applyMenuItems() doesn't
    // assume its caller already checked either precondition.
    auto bn2 = new WidgetNode();
    bn2.typeName = "Fl_Button";
    auto b2 = instantiateOne(bn2);
    applyMenuItems(bn2, b2); // no-op: not a Menu_

    auto emptyChoiceNode = new WidgetNode();
    emptyChoiceNode.typeName = "Choice";
    auto emptyChoice = instantiateOne(emptyChoiceNode);
    applyMenuItems(emptyChoiceNode, emptyChoice); // keeps the "CHOICE" placeholder
    assert((cast(Choice) emptyChoice).size() == 2);
    assert((cast(Choice) emptyChoice).text(0) == "CHOICE");
    // A rebuild after the last item is gone clears the menu instead.
    applyMenuItems(emptyChoiceNode, emptyChoice, true);
    assert((cast(Choice) emptyChoice).size() == 0);

    // An unlabeled item shows "(nolabel)" rather than ending the menu,
    // and the items after it still appear.
    import fluid.menu_owner_node : MenuOwnerNode;
    auto ncNode = new MenuOwnerNode();
    ncNode.typeName = "Choice";
    auto unlabeled = new MenuItemNode();
    unlabeled.typeName = "MenuItem";
    ncNode.addChild(unlabeled);
    auto labeled = new MenuItemNode();
    labeled.typeName = "MenuItem";
    labeled.label = "After";
    labeled.hasLabel = true;
    labeled.deactivated = true;
    ncNode.addChild(labeled);
    auto nc = cast(Choice) instantiateOne(ncNode);
    assert(nc.size() == 3);
    assert(nc.text(0) == "(nolabel)");
    assert(nc.text(1) == "After");
    assert((nc.menu()[1].flags & menuInactive) != 0);

    FlGroup.current(null);
}

unittest
{
    // Regression coverage: a nested Submenu -- including a genuinely empty one
    // -- and the two toggle-kind items all need to produce a real,
    // `validateMenuArray()`-clean `MenuItem[]`, not just parse without
    // throwing.
    FlGroup.current(null);

    auto cn = new WidgetNode();
    cn.typeName = "Choice";

    auto plain = new MenuItemNode();
    plain.label = "Plain";
    plain.hasLabel = true;
    cn.addChild(plain);

    auto sub = new SubmenuNode();
    sub.label = "Sub";
    sub.hasLabel = true;
    cn.addChild(sub);

    auto nested = new MenuItemNode();
    nested.label = "Nested";
    nested.hasLabel = true;
    sub.addChild(nested);

    // A second, genuinely empty Submenu -- must still close with its
    // own sentinel, not silently swallow the rest of the array.
    auto emptySub = new SubmenuNode();
    emptySub.label = "Empty";
    emptySub.hasLabel = true;
    cn.addChild(emptySub);

    auto check = new MenuItemNode();
    check.label = "Check";
    check.hasLabel = true;
    check.typeName = "CheckMenuItem";
    cn.addChild(check);

    auto radio = new MenuItemNode();
    radio.label = "Radio";
    radio.hasLabel = true;
    radio.typeName = "RadioMenuItem";
    cn.addChild(radio);

    auto w = instantiateOne(cn);
    applyMenuItems(cn, w);
    auto choice = cast(Choice) w;
    assert(choice !is null);

    // fl.menu_item's own array-length validation already ran inside
    // Menu_.menu() -- reaching this line at all confirms every submenu
    // level (including the empty one) got its closing sentinel.
    auto items = choice.menu(); // const(MenuItem)*, indexable but no .length
    assert(items[0].text == "Plain");
    assert(items[1].text == "Sub");
    assert((items[1].flags & menuSubmenu) != 0);
    assert(items[2].text == "Nested");
    assert(items[3].text is null); // closes "Sub"
    assert(items[4].text == "Empty");
    assert((items[4].flags & menuSubmenu) != 0);
    assert(items[5].text is null); // closes "Empty", even though it has no children
    assert(items[6].text == "Check");
    assert((items[6].flags & menuToggle) != 0);
    assert(items[7].text == "Radio");
    assert((items[7].flags & menuRadio) != 0);
    assert(items[8].text is null); // top-level sentinel

    FlGroup.current(null);
}

unittest
{
    // Regression coverage for the missing-sentinel case in
    // `fontMenuItems()`/`colorMenuItems()` -- exercises the
    // exact live-canvas call `properties.d`'s own construction makes
    // (`instantiateOne()` -> `applyMenuItems()` -> `m.menu(fontMenuItems())`),
    // attaching the result to a live `Menu_` rather than only checking
    // generated *text*, which `code_writer.d`'s own tests for
    // `usesFontMenu`/`usesColorMenu` do.
    FlGroup.current(null);

    auto fn = new WidgetNode();
    fn.typeName = "Choice";
    fn.usesFontMenu = true;
    auto fw = cast(Choice) instantiateOne(fn);
    assert(fw !is null);
    assert(fw.size() == 17); // 16 fonts + sentinel

    auto cn2 = new WidgetNode();
    cn2.typeName = "Menu_Button";
    cn2.usesColorMenu = true;
    auto cw = cast(MenuButton) instantiateOne(cn2);
    assert(cw !is null);
    assert(cw.size() == 15); // 14 colors + sentinel

    FlGroup.current(null);
}

unittest
{
    // A group has one resizable widget: marking another one clears the
    // first, the live group follows at once, and a window marked
    // Resizable itself (nothing inside marked) scales as a whole.
    import fl.window : Window;
    FlGroup.current(null);

    auto win = new WindowNode();
    win.typeName = "Window";
    win.w = 200; win.h = 100; win.hasXywh = true;
    WidgetNode mk(int x)
    {
        auto n = new WidgetNode();
        n.typeName = "Input";
        n.x = x; n.y = 10; n.w = 50; n.h = 20; n.hasXywh = true;
        win.addChild(n);
        return n;
    }
    auto a = mk(10), b = mk(100);
    a.resizableFlag = true;

    auto into = new Window(200, 100);
    auto live = instantiate(win, into);
    assert(into.resizable() is live.widgetOf[a]);

    markResizable(b, true, live);
    assert(!a.resizableFlag && b.resizableFlag);
    assert(into.resizable() is live.widgetOf[b]);

    // The window's own mark stays beside a resizable widget, which
    // takes precedence; with that widget's mark off, the window scales.
    markResizable(win, true, live);
    assert(b.resizableFlag && win.resizableFlag);
    assert(into.resizable() is live.widgetOf[b]);
    markResizable(b, false, live);
    assert(into.resizable() is into);

    markResizable(a, true, live);
    assert(win.resizableFlag);
    assert(into.resizable() is live.widgetOf[a]);

    markResizable(win, false, live);
    markResizable(a, false, live);
    assert(into.resizable() is null);
    FlGroup.current(null);
}

unittest
{
    // Editing a Grid's margin or gap in the properties panel shows in
    // the design window: the live grid lays its children out again.
    import fluid.project_reader : Reader;
    import fluid.function_node : FunctionNode;
    import fl.window : Window;
    import fluid.layout_edit : syncLayoutFromLive;
    FlGroup.current(null);
    string source = "version 1.0000\n"
        ~ "Function {} {open\n} {\n"
        ~ "  Window w {xywh {0 0 400 160} size_range {400 160 0 160}} {\n"
        ~ "    Grid form {xywh {0 0 400 160} resizable dimensions {4 3}\n"
        ~ "      margin {96 12 16 16} gap {12 12} rowheights {24 24 24 24}\n"
        ~ "      rowweights {0 0 0 0} colwidths {96 36 132} colweights {0 0 100}} {\n"
        ~ "      Input a {xywh {96 12 288 24} parent_properties {location {0 0} colspan 3}}\n"
        ~ "      Input b {xywh {96 48 288 24} parent_properties {location {1 0} colspan 3}}\n"
        ~ "    }\n"
        ~ "  }\n"
        ~ "}\n";
    auto roots = new Reader(source).readProject();
    auto win = cast(WindowNode) (cast(FunctionNode) roots[0]).children[0];
    auto gn = cast(GridNode) win.children[0];
    auto a = cast(WidgetNode) gn.children[0];
    auto into = new Window(400, 160);
    auto live = instantiate(win, into);
    auto la = live.widgetOf[a];
    assert(la.x() == 96 && la.y() == 12, "start");

    gn.marginLeft = 60;
    gn.marginTop = 30;
    syncLayoutToLive(gn, live);
    syncLayoutFromLive(gn, live);
    import std.conv : text;
    assert(la.x() == 60 && la.y() == 30, text("margin: ", la.x(), " ", la.y(), " ", la.w()));

    gn.gapRow = 0;
    syncLayoutToLive(gn, live);
    syncLayoutFromLive(gn, live);
    auto lb = live.widgetOf[cast(WidgetNode) gn.children[1]];
    assert(lb.y() == 30 + 24, text("gap: ", lb.y()));
    FlGroup.current(null);
}
