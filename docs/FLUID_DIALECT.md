# The fldtk `.fl` dialect: how to write one

A reference for authoring or editing a `.fl` project file for this
project's own Fluid port — `fluid/panels/*.fl`, `fluid/templates/*.fl`,
and any `source/test/*.fl` or `source/examples/*.fl`. It holds durable rules for the text itself;
per-module implementation status lives in `PORTING.md`'s `## Fluid`
section.

For current implementation status (what's built, what's a known gap,
file by file) see `PORTING.md`'s `## Fluid` section. For build/run
commands (`fluid -c`, `dub build :fluid`, etc.) see `CONVENTIONS.md`.

## The dialect pivot: `.fl` files contain literal D, not C++

FLTK's own `.fl` files store `Fl_`-prefixed C++ type names and
`code`/`code0`-`code3`/`callback` bodies full of real C++ (`o->foo()`,
`Fl::bar()`, `FL_SOME_CONST`, C-style casts, `sprintf`/`printf`). This
project's own `.fl` files use fldtk's own D class names directly
(`Window`, `Button`, `RoundButton`, ... — no `Fl_` prefix), and every
`code`/`code0`-`code3`/`callback` body contains real, already-correct D,
written by hand by whoever authors the file. There is no C++-to-D
transpiler in `code_writer.d` — `fl.` mostly means "tree-assembly and
name-wiring, emit code close to verbatim," not "translate."

### The `o` convention

Every callback/`setup`/`finalize` body refers to "the widget this code
concerns" as a bare `o`, matching FLTK's own documented `Fl_Callback`
parameter-naming convention. Two different physical contexts both use
it:

- Inside `setup`/`finalize` (construction-time code, attached to a
  widget's own property list): `o` means "this widget's own variable"
  (which already has a real, distinct name) — the writer substitutes it.
- Inside a `callback { ... }` property: `o` means "the freshly cast closure local" the writer
  itself introduces (`auto o = cast(X) raw;`) — write it as-is, no
  substitution needed. The closure's own outer, `Widget`-typed parameter
  is named `raw` specifically so it doesn't collide with that inner `o`
  (D forbids a nested declaration shadowing its own enclosing lambda
  parameter).

## Brace style inside `code`/`callback` bodies: GNU, not K&R

Unrelated to the `.fl` grammar's own multi-brace-group-per-line
convention (`Type {name} {`, a bare `} {` between properties and
children — that's the real `.fl` file format and stays as-is). This is
about how to format actual multi-line D code once it's written *inside*
a `code`/`code0`-`code3`/`callback` property's own value: use GNU style
(Allman, with the opening brace given one extra level of indent beyond
the statement it belongs to):

```
if (o.value())
  {
    writeln("Shave.");
  }
else
  {
    writeln("Don't shave.");
  }
```

not K&R (`if (o.value()) {`). Fluid writes each line with its own
indentation, after the indent of the place it goes, so the generated
`.d` file shows the code laid out exactly like this. Apply to every
`.fl` file's embedded code.

## The `.fl` file's own structure: same style, written by Fluid

`ProjectWriter` (Save / `fluid -c`-adjacent normalization) lays out the
file's own brace groups the same way, so a saved `.fl` looks like this
rather than FLTK's `Type name {` K&R form:

```
Group {}
  {
    xywh {15 15 80 128}
  }
  {
    Button {}
      {
        label {b&1}
        xywh {15 15 80 32}
      }
  }
```

The property group and the children group each open with a `{` on its
own line, one level deeper than the node header; contents go one level
deeper still; the closing `}` aligns with its `{`. One-line `name {value}`
properties stay inline. A multi-line `callback`, `setup` or `finalize` is
a block of its own, its code lines at the left margin, exactly as they
are in the code:

```
Button {}
  {
    label {Button &4}
    callback
      {
writeln("Button 4 pushed, the last one");
writeln();
      }
  }
```

The reader drops the newline after such a block's `{` and the line of
spaces before its `}`; a value written inline, the older form, reads as
before. Braces in a value are written as they are when they balance, and
escaped (`\{`, `\}`) only when they don't. The file-level option blocks (`shell_commands`,
`snap`, with their nested `command`/`suite`/`preset` groups) use the same
layout; a `preset`'s version tag `1` is the first line inside its braces.
(`i18n_*` has no blocks, just flat `key value` lines.) Hand-authored `.fl` files may keep the compact
K&R form for the file structure (the reader ignores whitespace) — it is
normalized the next time Fluid saves them.

## Don't split a trailing flags group onto its own line

A property like `code {BODY} {FLAGS}` has a second, trailing brace group
for Fluid's own per-node editor state (`open`, and `selected`, which
Fluid reads but leaves out when it saves; often empty). When `BODY` is multi-line, don't let the trailing group's own
closing `}` land alone on its own line for no reason:

```
code {...
...
writeln(msg);} {selected}
```

not

```
code {...
...
writeln(msg);} {selected
  }
```

A trailing flags group only gets its own line(s) if its own content
genuinely needs them, never just because the *value before it* happened
to be multi-line. (Real FLTK's Fluid's own `Code_Writer` does produce
the second, worse shape — it's an inherited C++ habit with no reason to
carry over here, since nothing depends on byte-for-byte matching
FLTK's own save format.)

## Named Functions and callbacks

A named top-level `Function` node becomes an ordinary top-level D
function, signature and body emitted verbatim.

A `callback` property always holds code. To share one callback between
several widgets, write it as a named Function and call it, passing the
widget along:

```
Function {buttonCB(Button b)}
  {
    return_type void
  }
  {
    code {writeln(b.label());}
      {
      }
  }
...
Button {}
  {
    label {OK}
    callback {buttonCB(o);}
  }
```

`o` has the widget's own class, so the parameter can be `Widget` or the
widget's class. A delegate variable (`code {void delegate(Widget)
okCb;}`) is called the same way, `okCb(o);`: the button calls whatever
the variable holds when it is pressed, which is how the panels'
`liveModeCb`/`overlayCb`/`okCb` work. In code text, pass a function on
as a delegate literal: `button.callback((w) { buttonCB(w); });` (inside
a callback body, name the parameter something other than `o`, which is
already taken).

A `.fl` file whose callback field holds just a name (`callback
buttonCB`) is read as `buttonCB(o);`; saving the file writes it that
way.

## The five code nodes

Besides widgets, a project has five kinds of node:

- **`Function {signature} {properties} {children}`**: `main()` when the
  signature is empty, else an ordinary function, or a method inside a
  Class. Its children are its body: Code nodes, Conditional nodes and
  widget trees.
- **`class Name {properties} {children}`**: a Class, a plain D class.
  `: {Base}` in the properties gives its base (`: {Window}`,
  `: {Terminal}`), and a word before the name an attribute (`class final
  Name`). Fluid writes `class Name : Base { ... }` with the children in
  tree order: a Code child is a field, a Function child a method (a
  Function `this(...)` is a constructor, `~this()` the destructor), a
  Conditional child holds fields or methods under a condition, and a
  Class child is a nested class. A method can build a Window with
  widgets; every named widget in it becomes a field of the class, so
  each instance of the class has its own. A Class holds no widgets
  directly: a class that is a widget of your own (`class MyButton :
  Button`) is written with its methods, and used by placing that widget
  in a window and typing the class's name in its `class` property. A
  group of your own builds its widgets in its constructor: `this(int x,
  int y, int w, int h, string label = null)` calls `super(...)`, the
  widgets follow as children of the Function, and a final Code node calls
  `end();` (see `source/fluid/panels/properties.fl`). A base
  of `Group` or `Clock` is written as fl's `FlGroup`/`FlClock`, as for a
  widget.
- **`code {text} {properties}`**: raw D, written where the node stands;
  top-level nodes are written in tree order. At the top of the file it holds
  imports, module variables and helper types; directly in a Class, fields;
  in a Function or among a window's widgets, statements, run in their
  place. The text keeps its indentation, and a `comment` property is
  written before it.
- **`conditional {header} {properties} {children}`**: its children inside
  `{ ... }` after the header, which is the condition: `if (...)`, `else`,
  `static if (...)`, `debug`, `version (...)`. It works at every scope;
  in a Class it holds fields and methods. An `else` is a node of its
  own, after the `if`. Fluid
  writes the header as given, and the compiler reports one that doesn't
  fit its scope (`if` and `else` only work inside a function).
- **`comment {text} {properties}`**: a comment in the generated code where
  the node stands; `not_in_source` keeps it in the `.fl` file only.

A class that has nothing to do with widgets works as a Class, but
belongs in a `.d` module of the program's own.

A widget's `image {file}` and `deimage {file}` (the inactive image) name
an image file by its path from the `.fl` file's folder (an absolute path
works too). The generated code reads the file when the program is
compiled, with D's string import:
`o.image(new PngImage("logo.png", cast(immutable(ubyte)[]) import("pictures/logo.png")));`.
A file in the `.fl` file's folder or below it is named by its path from
there; a file elsewhere by its name, and its folder is given to the
compiler as well (dmd's `-J`; the dub header and Set Up dub Project
write it). A file elsewhere whose name a folder searched before its own
also has is embedded instead, as the compiler would take the other file.
`embed_image 1` (`embed_deimage 1`) copies the file's bytes into the
generated code instead, and `compress_image 0` (`compress_deimage 0`)
copies its decoded pixels. In Fluid this is the Storage choice of the
image options (the "..." button next to the Image field).

To embed a file, a Code node uses D's string import:
`immutable ubyte[] logo = cast(immutable ubyte[]) import("logo.png");`,
or `enum help = import("help.md");` for text. The compiler finds the file
through the string import paths (dmd's `-J`), which name the `.fl`
file's folder: Fluid writes them in the dub single-file-package header
and in the `dub.sdl` of Set Up dub Project. A file in a subfolder is
named with its path, `import("pictures/logo.png")`, and a path can't
leave that folder (`..`).

**The properties block is required even when empty**: write `conditional
{version (all)} {} { ... }`, never `conditional {version (all)} { ... }`:
without the empty `{}`, the reader takes the children block for the
properties. The same applies to any container node with no real children:
write `Group {} { ... } {}`, not `Group {} { ... }`.

Older files' `decl`, `declblock`, `codeblock`, `data` and `widget_class`
nodes are converted as Fluid reads them (see `PORTING.md`'s `fluid/nodes/`
section), and saving writes the new form.

## Class fields

- A named widget anywhere in a Class's methods becomes a field of the
  class, not a module-level variable.
- A Window inside a method never gets an automatic `.show(args)` call the
  way the main Function's window does: `args` isn't in scope there.
  `.show()` is the calling code's job.

## A window's own "resizable" isn't always self-referential

A window with no child marked resizable emits `w.resizable(w);` — a
genuine self-reference. But a window that's marked resizable *and* has a
direct child *also* marked resizable emits only
`FlGroup.current().resizable(child);` for the child, no self-reference
for the window at all — the child's own resizable-designation call
already runs (while still inside its own block) and sets the window's
`resizable_` field; a later unconditional self-reference would silently
overwrite that. A window only self-designates when no *direct* child is
also marked resizable.

## Widget naming: verbatim when named, conventional when anonymous

A named widget's `.fl` instance name (`Output cbInfo { ... }`) *is* the
generated D variable name, byte for byte — no camelCasing, no `_`
suffix. Write exactly the D identifier you want.

Anonymous widgets follow a fixed convention instead (chosen so that
nested-and-still-live names never collide, while sequential sibling
blocks safely reuse one — confirmed D allows reusing a name across
sequential, non-overlapping sibling blocks, but never a nested block
shadowing a still-open outer one of the same name):

- **The top-level window**: always `w` — it needs to persist past its
  own children for `.show(args)`, called after `.end()`.
- **Anonymous `Group`s with children**: named by nesting *depth*
  (`g1`, `g2`, ...) — a group's own children need `o` for themselves, so
  the group can't also claim it. Sibling groups at the same depth safely
  share a name; only genuine nesting needs a distinct one.
- **Everything else** (anonymous leaf widgets, and any node whose
  children become an array literal rather than nested blocks — e.g. a
  menu owner): plain `o`, wrapped in its own `{ }` block.
- **If an anonymous leaf widget (named `o`) also has its own `callback`
  property**: the callback closure does *not* introduce a second `auto o
  = cast(X) raw;` — it would try to redeclare `o` while the widget's own
  still-open `o` is live, a hard D error. The closure just captures the
  outer `o` directly instead (already correctly typed). Only a
  genuinely different outer name (a named widget, or `w`/`g1`-style
  container names) needs the closure to introduce its own fresh cast
  variable.

## A same-named module/class needs a selective import

`class Foo` (naming a hand-written subclass instead of the plain type's
own default, e.g. `Box cube { ... class CubeView }`) means the generated
file needs to import the externally-defined class. A plain `import
CubeView;` is genuinely ambiguous when the module and the class it
exports share the exact same name — the bare identifier resolves to the
*module*, not the class inside it. Always a selective import instead:
`import CubeView : CubeView;`. This assumes the common
single-class-per-module convention this project's own hand-written
classes follow (module name == class name).

The same mechanism covers a `class` override that names a real,
already-available fldtk built-in rather than a hand-written companion
(e.g. `Group {} { ... class Window }`, meaning "instantiate a real
`Window` here") — `code_writer.d`'s `builtinClassNames` list (every
class `source/fl/*.d` exports) is checked first, and skips generating an
import for those, since `import fl;` already covers them.

## Per-widget code: `setup` and `finalize`

A widget has two code slots besides its callback:

- `setup { ... }` performs additional tasks to set up the widget. It
  runs right after the widget is constructed and its attributes are
  set, before any of its children are constructed.
- `finalize { ... }` runs after all of a container's children are
  constructed, before its `end()`. Only groups and windows have widget
  children, so for any other widget (a menu widget's items included,
  which are built before its `setup` code) the two slots would end up
  next to each other, and the widget panel offers the `finalize` page
  only for groups and windows. FLTK's Fluid calls this slot "final";
  the name here avoids the D keyword.

Both refer to the widget as `o` (see "The `o` convention" above). Each
widget's code is generated as its own `{ ... }` block, nested inside its
parent's block, so whatever a `setup` slot declares is visible to the
widget's children and everything they contain, callbacks included.

FLTK's Fluid also has `#include` and declare slots. Both only choose what
goes into the C++ header file, so this dialect has no counterpart for
them. Where an import goes instead:

- **Local scope:** an `import` line in the `setup` code of a widget
  higher up in the tree, so it is visible to every widget below it. A
  widget's own `setup` is too late for that widget's own `class`
  override and its own callback: both are generated before its `setup`
  code, and a local import is only visible after the line it is on.
- **Module scope:** a `code {import ...;}` node at the top, for anything outside
  the widget-building function (other Functions, class members, the
  outermost widget's own `class` override).

A generated file starts with a `module` line naming it after the file,
after the header comments: `module flight;` for `flight.d`. A character
D doesn't allow in a name becomes `_` (`my-design.d` is `module
my_design;`), a leading digit gets a `_` before it, and a D keyword one
after it. A Code node doesn't declare the module itself.

## Binding a widget to a variable: `bind`

`bind {expr}` binds the widget to a variable of the program (the D
tab's "Bind to" field): the generated code calls `w.bind(&expr);`
(`fl.bind`) after the widget's `setup` code, so its range, menu and
other settings are in place when it first shows the variable's value.
`expr` is the variable, written without `&` (a leading `&` is
accepted too): `volume`, `settings.volume`. The widget keeps a pointer
to it, so it has to outlive the window: a module-level variable,
declared in a `code` node at module scope or imported there from
another module of the program, not a variable local to the Function
that builds the window. Which variable types fit which widget is
listed at the top of `fl.bind`; a pair that doesn't fit is a compile
error.

## A timer: `timer`

`timer name {properties}` is an `fl.timer.Timer`, the widget bin's Timer
(in the Other group). It goes where statements or widgets go: in a
Function or method, or among a window's widgets, and has no place on the
canvas. Like a named widget, a named timer is a module-level variable,
or a field of the class its method is in; an unnamed one (`timer {}`)
is a local `o`. `interval {seconds}` is written as the constructor's
argument, so more than 0 starts the timer where it is made and 0 leaves
it stopped; `callback {code}` runs at every tick, with `o` the timer:

```d
{
    ticker = new Timer(0.1);
    ticker.callback((o)
    {
        seconds += o.interval;
    });
}
```

## Two more literal-text gotchas

- **A literal `"` inside a `callback`/`code` body needs the
  double-backslash convention**: write `\\"`, not a bare `\"` — the
  *reader's* own escape handling reduces a bare `\"` to a literal `"`
  byte before the D compiler ever sees it, breaking the string literal
  it was meant to escape. Same rule already applies to `\\n`/`\\\\`.
- **A raw numeric-looking property value** (`shortcut 0xff50`, `step
  0.5`, `minimum 0`) is passed straight through to the matching D setter
  call as already-valid D syntax — no translation table, no runtime
  string-to-number parse. Write it exactly as it should appear in the
  generated D call.
