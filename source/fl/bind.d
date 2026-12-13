/**
 * Binds a widget to a variable of the program, so the two always agree
 * without callback code:
 *
 * ---
 * import fl.bind;
 *
 * int volume = 50;             // in any module the GUI imports
 * slider.bind(&volume);        // the slider shows 50
 * volume = 80;                 // the slider moves to 80
 *                              // the user drags it to 30: volume is 30
 * ---
 *
 * The variable stays a plain variable: the program that owns it needs no
 * change.
 *
 * - **The user changes the widget:** the variable takes the widget's
 *   value just before the widget calls its callback, so the callback
 *   finds the new value there. The widget's `when()` decides when that
 *   is: a slider (`whenChanged`) sets the variable while it is dragged,
 *   a text field (`whenRelease`) when the user leaves it, or with
 *   `whenChanged` at every key. A widget whose `when()` is
 *   `whenNever` doesn't set its variable.
 * - **The program changes the variable:** the event loop looks at every
 *   bound variable once per pass, just before the screen is redrawn,
 *   comparing it with the value it last saw, and the widget shows the
 *   new value. Setting the variable never calls the widget's callback.
 *
 * Several widgets can share one variable (a slider and a value output,
 * say): a change through one reaches the others at the next pass.
 *
 * What can be bound, by the type of the widget's `value()`:
 *
 * - a number (valuators, `Spinner`, `Progress`, the index of `Choice`,
 *   `Browser`, `Menu_`): a variable of any number type. An integer
 *   variable takes the widget's value rounded to the nearest whole
 *   number; the widget is not moved back to it, so dragging stays smooth.
 * - `bool` (buttons): a `bool` or an integer variable, 0 or 1.
 * - `string` (`Input`, `Output` and the other text fields): a `string`,
 *   or a number variable, which takes the text when it reads as a number
 *   and keeps its value while it doesn't.
 * - `Tabs`: an `int`, the index of the visible tab.
 *
 * Binding a widget that has no such value, or a variable of another type,
 * is a compile error that names both types.
 *
 * The widget keeps a pointer to the variable, so the variable has to
 * outlive the binding: a module-level variable, a `static` one, or a
 * field of an object that stays alive. Call `unbind()` before a local
 * variable goes out of scope. The variable is read and written on the
 * thread that runs the event loop; module-level variables in D belong to
 * one thread, so a variable that worker threads change as well is
 * declared `__gshared`, and they change it between `fl.core.lock()` and
 * `fl.core.unlock()`, followed by `fl.core.awake()` so the loop wakes up
 * and shows it.
 *
 * A bound widget stays in the list, and is looked at every pass, until it
 * is destroyed or unbound: the list keeps it alive even when nothing else
 * refers to it, hidden or not. A dialog with bound widgets is best made
 * once and shown again; one made anew each time it opens leaves the old
 * one's widgets in the list, unless they are unbound or destroyed.
 *
 * A change the program makes appears at the next pass of the event loop:
 * right after a callback or timer, or at the next `fl.core.check()` in a
 * long computation. A change made in another thread appears at the next
 * event, timer or `fl.core.awake()`.
 */
module fl.bind;

import std.conv : to;
import std.traits : isFloatingPoint, isIntegral, isNumeric, isSomeString;

import fl.widget : Widget;
import fl.tabs : Tabs;
static import fl.core;

/**
 * Binds `w` to the variable `var` points at; `w` shows its value right
 * away. A widget has at most one variable: binding it again replaces
 * the previous one, and a null pointer unbinds it.
 */
void bind(W : Widget, T)(W w, T* var)
{
    unbind(w);
    if (var is null) return;

    static if (is(W : Tabs))
        alias V = int;
    else
    {
        static assert(__traits(compiles, w.value()),
            "fl.bind: " ~ W.stringof ~ " has no value() to bind to");
        alias V = typeof(w.value());
    }
    static if (!is(W : Tabs))
        static assert(__traits(compiles, w.value(V.init)),
            "fl.bind: " ~ W.stringof ~ " has no value(" ~ V.stringof
            ~ ") to set, so it cannot be bound");
    static assert(canBind!(V, T),
        "fl.bind: a " ~ W.stringof ~ " shows a " ~ V.stringof
        ~ " and cannot be bound to a " ~ T.stringof);

    auto b = new TypedBinding!(W, T, V)(w, var);
    bindings_ ~= b;
    w.bindingPull_ = () { b.pull(); };
    b.push();
    if (!fl.core.hasCheck(poller)) fl.core.addCheck(poller);
}

/// Ends `w`'s binding, if it has one. The variable keeps its last value.
void unbind(Widget w)
{
    foreach (i, b; bindings_)
    {
        if (b.widget !is w) continue;
        b.release();
        bindings_ = bindings_[0 .. i] ~ bindings_[i + 1 .. $];
        return;
    }
}

/// Whether `w` is bound to a variable.
bool isBound(Widget w)
{
    foreach (b; bindings_)
        if (b.widget is w) return true;
    return false;
}

private:

Binding[] bindings_;

// pollBindings() as the delegate fl.core.addCheck() takes, the same one
// every time so hasCheck() and removeCheck() recognise it.
fl.core.CheckHandler poller()
{
    import std.functional : toDelegate;
    static fl.core.CheckHandler d;
    if (d is null) d = toDelegate(&pollBindings);
    return d;
}

abstract class Binding
{
    // Set to null by fl.core when the widget is destroyed.
    Widget widget;

    this(Widget w)
    {
        widget = w;
        fl.core.watchWidgetPointer(widget);
    }

    void release()
    {
        if (widget !is null) widget.bindingPull_ = null;
        fl.core.releaseWidgetPointer(widget);
        widget = null;
    }

    /// Shows the variable's value in the widget, if the program changed
    /// it.
    abstract void update();
}

final class TypedBinding(W, T, V) : Binding
{
    W w;
    T* var;
    T seen;   // the variable's value at the last look
    V shown;  // the widget's value at the last look

    this(W w, T* var)
    {
        super(w);
        this.w = w;
        this.var = var;
        seen = *var;
    }

    V get()
    {
        static if (is(W : Tabs))
        {
            auto v = w.value();
            return v is null ? -1 : w.find(v);
        }
        else
            return w.value();
    }

    /// Shows the variable's value in the widget.
    void push()
    {
        seen = *var;
        w.value(toWidget!V(seen));
        shown = get();
    }

    /// Copies the widget's value into the variable, if the widget
    /// changed. Called just before the widget's callback.
    void pull()
    {
        if (widget is null) return;
        V now = get();
        if (same(now, shown)) return;
        shown = now;
        T t;
        if (!toVariable(now, t)) return;
        *var = t;
        seen = t;
    }

    override void update()
    {
        if (!same(*var, seen)) push();
    }
}

// Called by the event loop once per pass.
void pollBindings()
{
    bool dropped;
    foreach (b; bindings_)
    {
        if (b.widget is null) { dropped = true; continue; }
        b.update();
    }
    if (dropped)
    {
        Binding[] live;
        foreach (b; bindings_)
        {
            if (b.widget is null) b.release();
            else live ~= b;
        }
        bindings_ = live;
    }
    if (bindings_.length == 0) fl.core.removeCheck(poller);
}

enum canBind(V, T) =
    isSomeString!V ? (is(T == string) || isNumeric!T)
    : is(V == bool) ? (is(T == bool) || isIntegral!T)
    : isNumeric!V ? isNumeric!T
    : false;

bool same(A)(A a, A b)
{
    static if (isFloatingPoint!A) return a is b; // NaN counts as unchanged
    else return a == b;
}

V toWidget(V, T)(T x)
{
    static if (is(V == T)) return x;
    else static if (isSomeString!V) return to!string(x);
    else return cast(V) x;
}

bool toVariable(T, V)(V v, out T result)
{
    static if (is(T == V))
    {
        result = v;
        return true;
    }
    else static if (isSomeString!V)
    {
        import std.string : strip;
        try { result = to!T(v.strip); return true; }
        catch (Exception) return false;
    }
    else static if (isIntegral!T && isFloatingPoint!V)
    {
        import std.math : isNaN, lround;
        if (isNaN(v) || v < T.min || v > T.max) return false;
        result = cast(T) lround(v);
        return true;
    }
    else static if (isIntegral!T && isIntegral!V)
    {
        try { result = to!T(v); return true; }
        catch (Exception) return false;
    }
    else
    {
        result = cast(T) v;
        return true;
    }
}

version (unittest)
{
    import fl.group : FlGroup;
    import fl.hor_slider : HorSlider;
    import fl.value_output : ValueOutput;
    import fl.button : Button;
    import fl.input : Input;

    void resetBindings()
    {
        foreach (b; bindings_) b.release();
        bindings_ = null;
        fl.core.removeCheck(poller);
    }
}

unittest
{
    // The program changes the variable: the widget follows at the next
    // pass. The user moves the widget: the variable follows, rounded for
    // an int, and the widget is not snapped back.
    FlGroup.current(null);
    static int volume = 50;
    auto s = new HorSlider(0, 0, 100, 20);
    s.bounds(0, 100);
    s.bind(&volume);
    assert(s.value() == 50);
    assert(isBound(s));

    volume = 80;
    pollBindings();
    assert(s.value() == 80);

    s.value(30.6);           // as a drag would, before the callback
    pollBindings();
    assert(volume == 80);    // not yet: the callback hasn't run
    s.doCallback();
    assert(volume == 31);
    pollBindings();
    assert(s.value() == 30.6);

    s.value(30.8);           // rounds to the same int
    s.doCallback();
    pollBindings();
    assert(volume == 31);
    assert(s.value() == 30.8);

    unbind(s);
    assert(!isBound(s));
    volume = 5;
    pollBindings();
    assert(s.value() == 30.8);

    resetBindings();
    fl.core.resetForTest();
    FlGroup.current(null);
}

unittest
{
    // Two widgets on one variable: a change through one reaches the
    // other at the next pass, whichever order they were bound in.
    FlGroup.current(null);
    static double level = 1;
    auto shown = new ValueOutput(0, 0, 100, 20);
    auto s = new HorSlider(0, 0, 100, 20);
    shown.bind(&level);
    s.bind(&level);
    s.value(7);
    s.doCallback();
    assert(level == 7);
    pollBindings();
    assert(shown.value() == 7);

    resetBindings();
    fl.core.resetForTest();
    FlGroup.current(null);
}

unittest
{
    // The callback already sees the widget's value in the variable, and
    // setting the variable does not call the callback.
    FlGroup.current(null);
    static bool on;
    int calls;
    bool seenInCallback;
    auto b = new Button(0, 0, 80, 20);
    b.callback((w) { ++calls; seenInCallback = on; });
    b.bind(&on);

    on = true;
    pollBindings();
    assert(b.value());
    assert(calls == 0);

    b.value(false);
    b.doCallback();
    assert(calls == 1);
    assert(!seenInCallback && !on);

    resetBindings();
    fl.core.resetForTest();
    FlGroup.current(null);
}

unittest
{
    // A text field bound to a number: text that reads as a number is
    // taken when the callback would run, other text leaves the variable
    // alone.
    FlGroup.current(null);
    static int count = 3;
    static string name = "Ann";
    auto n = new Input(0, 0, 100, 20);
    auto t = new Input(0, 0, 100, 20);
    n.bind(&count);
    t.bind(&name);
    assert(n.value() == "3");
    assert(t.value() == "Ann");

    n.value("1");            // typing, before the callback
    pollBindings();
    assert(count == 3);
    n.value(" 12 ");
    n.doCallback();
    assert(count == 12);
    n.value("12x");
    n.doCallback();
    assert(count == 12);

    t.value("Bob");
    t.doCallback();
    assert(name == "Bob");
    name = "Cy";
    pollBindings();
    assert(t.value() == "Cy");

    resetBindings();
    fl.core.resetForTest();
    FlGroup.current(null);
}

unittest
{
    // A destroyed widget drops out of the bindings; the poll check goes
    // away with the last one.
    FlGroup.current(null);
    static int v;
    auto s = new HorSlider(0, 0, 100, 20);
    s.bind(&v);
    assert(fl.core.hasCheck(poller));
    destroy(s);
    pollBindings();
    assert(bindings_.length == 0);
    assert(!fl.core.hasCheck(poller));

    resetBindings();
    FlGroup.current(null);
}

unittest
{
    // Pairs that cannot be bound do not compile.
    FlGroup.current(null);
    static string s;
    static bool flag;
    auto sl = new HorSlider(0, 0, 100, 20);
    auto b = new Button(0, 0, 80, 20);
    static assert(!__traits(compiles, sl.bind(&s)));
    static assert(!__traits(compiles, b.bind(&s)));
    static assert(__traits(compiles, b.bind(&flag)));
    FlGroup.current(null);
}
