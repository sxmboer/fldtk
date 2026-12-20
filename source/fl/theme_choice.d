/*
 * A Choice listing "none", the built-in themes (`fl.theme.themeNames`) and
 * the user's own (`fl.theme.userThemeNames()`, from `theme.prefs`). Picking
 * one makes it the look of every window (`fl.theme.theme()`); "none" takes
 * the theme away, back to the scheme's look. It shows the theme in use,
 * and nothing for a program's own `Theme` ("custom"), which has no name
 * to pick. A callback the program sets runs after the theme has changed.
 */
module fl.theme_choice;

import fl.choice : Choice;
import fl.widget : Widget;
import fl.enumerations : CallbackReason, Event;
static import fl.theme;

class ThemeChoice : Choice
{
    private string[] names_;   // the items, in order

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        callback((w) {});   // doCallback() does the work
        initValue();
    }

    /// Makes the picked theme the look of every window, then calls the
    /// callback, if the program set one.
    override void doCallback(Widget widget, CallbackReason reason = CallbackReason.unknown)
    {
        applyPicked_();
        super.doCallback(widget, reason);
    }
    alias doCallback = Choice.doCallback;

    /// Brings the list and value() up to date before the widget is shown,
    /// clicked or entered: the theme may have changed since, or a theme
    /// been saved to `theme.prefs`.
    override int handle(Event event)
    {
        int ret = 0;
        switch (event)
        {
        case Event.show:
        case Event.push:
        case Event.enter:
            initValue();
            ret = 1;
            break;
        default:
            break;
        }
        ret |= super.handle(event);
        return ret;
    }

    /**
     * Fills the list with the themes there are and sets value() to the
     * theme in use (`fl.theme.themeName()`). handle() calls it; a program
     * that changes the theme itself, or saves one, can call it to show
     * that at once.
     */
    void initValue()
    {
        import std.uni : sicmp;

        auto names = ["none"] ~ fl.theme.themeNames.dup ~ fl.theme.userThemeNames();
        if (names != names_)
        {
            names_ = names;
            clear();
            foreach (n; names_)
                add(n, 0, null);
        }

        string current = fl.theme.themeName();
        if (current is null)
        {
            value(0);
            return;
        }
        foreach (i, n; names_)
            if (sicmp(n, current) == 0)
            {
                value(cast(int) i);
                return;
            }
        value(-1);
    }

    private void applyPicked_()
    {
        immutable i = value();
        if (i < 0 || i >= names_.length) return;
        immutable chosen = i == 0 ? null : names_[i];
        import std.uni : sicmp;
        immutable current = fl.theme.themeName();
        if (chosen is null ? current is null : current !is null && sicmp(chosen, current) == 0)
            return;
        fl.theme.theme(chosen is null ? "none" : chosen);
    }
}

unittest
{
    // The list holds "none" and the built-in themes; with no theme in use
    // "none" is shown.
    import fl.group : FlGroup;
    import fl.core : resetForTest;
    resetForTest();
    FlGroup.current(null);
    auto c = new ThemeChoice(0, 0, 100, 25);
    assert(c.text(0) == "none");
    foreach (i, n; fl.theme.themeNames)
        assert(c.text(cast(int) i + 1) == n);
    assert(c.value() == 0);
    resetForTest();
}

unittest
{
    // Picking an item changes the theme before the program's own
    // callback runs.
    import fl.group : FlGroup;
    import fl.core : resetForTest;
    resetForTest();
    FlGroup.current(null);
    auto c = new ThemeChoice(0, 0, 100, 25);
    string seen;
    c.callback((w) { seen = fl.theme.themeName(); });
    c.value(2);                       // the second built-in theme
    c.doCallback();
    assert(seen == fl.theme.themeNames[1]);
    c.value(0);                       // "none"
    c.doCallback();
    assert(seen is null && !fl.theme.themeActive());
    resetForTest();
}
