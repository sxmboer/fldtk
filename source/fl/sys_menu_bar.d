/*
 * Ported from FL/Fl_Sys_Menu_Bar.H + src/Fl_Sys_Menu_Bar.cxx (FLTK
 * 1.5.0): a menu bar that, on macOS, integrates with the native system
 * application menu bar instead of drawing its own row inside the FLTK
 * window.
 *
 * Every instance method FLTK defines follows the same shape:
 * `if (driver()) driver()->X(...); else Fl_Menu_Bar::X(...);`. The
 * driver exists only on macOS (`src/drivers/Cocoa/
 * Fl_MacOS_Sys_Menu_Bar_Driver.H`). Without it every one of those
 * methods would forward straight to its `MenuBar`/`Menu_` base-class
 * version, so on other platforms this port doesn't override any of
 * them: `about()` is a no-op, `isGlobal()` is false, and
 * `windowMenuStyle()` reads `noWindowMenu`, as in FLTK without a driver.
 *
 * Under `version (OSX)` the overrides below keep the native menu bar
 * (`fl.macos_sys_menu_bar`) up to date after every change to the menu
 * array. As in FLTK, a `SysMenuBar` is removed from its parent group
 * and replaces the previous global bar.
 */
module fl.sys_menu_bar;

import fl.menu_bar : MenuBar;
import fl.widget : Callback;

version (OSX)
{
    import core.memory : GC;
    import fl.group : FlGroup;
    import fl.menu_item : MenuItem, MenuFlags;
    import fl.macos_sys_menu_bar;
    import fl.platform_macos : openDisplay;
    public import fl.macos_sys_menu_bar : MacAppMenu;

    /// The global system menu bar: the last `SysMenuBar` created.
    package(fl) SysMenuBar sysMenuBar_;
    /// The style of the Window menu (see `SysMenuBar.windowMenuStyle`).
    package(fl) SysMenuBar.WindowMenuStyle windowMenuStyle_ = SysMenuBar.WindowMenuStyle.tabbingModeAutomatic;

    /// The global system menu bar, or null if the program has none.
    SysMenuBar sysMenuBar() { return sysMenuBar_; }
}

class SysMenuBar : MenuBar
{
    version (OSX)
    {
        /// Set while `picked()` runs, during which a callback may change
        /// the menu: the native menu is rebuilt only after `picked()`.
        private bool inPicked_;
    }

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
        version (OSX)
        {
            if (sysMenuBar_ !is null && sysMenuBar_ !is this)
            {
                auto old = sysMenuBar_;
                sysMenuBar_ = null;
                old.clear();
            }
            sysMenuBar_ = this;
            if (auto group = cast(FlGroup) parent()) group.remove(this);
            initSysMenuBar();
        }
    }

    version (OSX)
    {
        ~this()
        {
            if (GC.inFinalizer()) return;
            if (sysMenuBar_ is this)
            {
                sysMenuBar_ = null;
                updateSysMenu(null);
            }
        }

        /// Shows the menu array as the native menu bar.
        override void update()
        {
            if (sysMenuBar_ is this) updateSysMenu(menu());
        }

        alias menu = MenuBar.menu;
        override void menu(MenuItem[] items)
        {
            openDisplay();
            super.menu(items);
            update();
        }

        override int insert(int index, string label, int shortcut, Callback cb, MenuFlags flags = 0)
        {
            int r = super.insert(index, label, shortcut, cb, flags);
            update();
            return r;
        }

        /// `insert()` without updating the native menu bar.
        package(fl) int baseInsert(int index, string label, int shortcut, Callback cb, MenuFlags flags)
        {
            return super.insert(index, label, shortcut, cb, flags);
        }

        override void replace(int i, string label)
        {
            super.replace(i, label);
            update();
        }

        override void remove(int i)
        {
            super.remove(i);
            update();
        }

        override void clear()
        {
            super.clear();
            update();
        }

        override int clearSubmenu(int index)
        {
            int r = super.clearSubmenu(index);
            update();
            return r;
        }

        alias mode = MenuBar.mode;
        override void mode(int i, MenuFlags f)
        {
            super.mode(i, f);
            update();
        }

        alias shortcut = MenuBar.shortcut;
        override void shortcut(int i, int s)
        {
            super.shortcut(i, s);
            update();
        }

        override void setonly(MenuItem* item)
        {
            super.setonly(item);
            if (!inPicked_) update();
        }

        override const(MenuItem)* picked(const(MenuItem)* v)
        {
            bool was = inPicked_;
            inPicked_ = true;
            scope (exit) inPicked_ = was;
            return super.picked(v);
        }

        /// The bar is shown in the system menu, never in a window.
        override void draw() { deactivate(); }

        /// Opens the native menu of the top-level `item`.
        override void playMenu(const(MenuItem)* item) { playSysMenu(item); }

        /// Whether this is the bar at the top of the desktop.
        bool isGlobal() const { return sysMenuBar_ is this; }

        /// Sets the callback of the "About xxx" item of the application menu.
        static void about(Callback cb) { aboutSysMenu(cb); }
    }
    else
    {
        /// Ported from `Fl_Sys_Menu_Bar::about(Fl_Callback*, void*)` --
        /// "effective only under the MacOS platform"; a no-op here.
        static void about(Callback cb) { }

        /// Ported from `Fl_Sys_Menu_Bar::is_global()`: always `false`
        /// without a native menu bar.
        bool isGlobal() const { return false; }
    }

    /// Ported from `Fl_Sys_Menu_Bar::window_menu_style_enum`.
    enum WindowMenuStyle
    {
        noWindowMenu = 0,      /// no Window menu in the system menu bar
        tabbingModeNone,       /// a Window menu, windows are never tabbed
        tabbingModeAutomatic,  /// windows can be tabbed later
        tabbingModePreferred,  /// windows are tabbed when created
    }

    version (OSX)
    {
        /// The style of the native Window menu. Ported from
        /// `Fl_Sys_Menu_Bar::window_menu_style()`.
        static WindowMenuStyle windowMenuStyle() { return windowMenuStyle_; }
        /// Sets the style of the Window menu; call it before the first
        /// window is shown.
        static void windowMenuStyle(WindowMenuStyle style) { windowMenuStyle_ = style; }
        /// Adds the native Window menu. Ported from
        /// `Fl_Sys_Menu_Bar::create_window_menu()`.
        static void createWindowMenu() { fl.macos_sys_menu_bar.createWindowMenu(); }
    }
    else
    {
        /// The style of the native Window menu; always `noWindowMenu`
        /// without the macOS driver, as in FLTK.
        static WindowMenuStyle windowMenuStyle() { return WindowMenuStyle.noWindowMenu; }
        /// ditto -- does nothing without the macOS driver.
        static void windowMenuStyle(WindowMenuStyle style) { }
        /// Does nothing without the macOS driver, as in FLTK.
        static void createWindowMenu() { }
    }
}
