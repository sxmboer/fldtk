/*
 * The macOS system menu bar: the part of `fl.sys_menu_bar.SysMenuBar`
 * that talks to AppKit, the macOS application menu's customization
 * (`MacAppMenu`), and the Window menu. Ported from FLTK 1.5.0's
 * `src/Fl_MacOS_Sys_Menu_Bar.mm` and `src/drivers/Cocoa/
 * Fl_MacOS_Sys_Menu_Bar_Driver.H`, keeping their names and order.
 *
 * FLTK reaches this code through `Fl_Sys_Menu_Bar_Driver`, a class
 * hierarchy chosen at run time; fldtk's `SysMenuBar` calls these
 * functions directly under `version (OSX)`, as `fl.window` calls
 * `fl.platform_macos` (see that module's comment): the "driver" is this
 * module's state and functions, not an object.
 *
 * How a native item finds its `MenuItem`: each `FLMenuItem` (an
 * `NSMenuItem`, defined in `fl.platform_macos` with this module's
 * functions as its methods' bodies) carries a tag. A tag of 0 or more is the item's index in
 * the system menu bar's own array (`sysMenuBar.menu()`), as in FLTK. FLTK
 * keeps the address of any other `Fl_Menu_Item` (those of a submenu
 * pointer, of the application menu, of the Window menu) in the item's
 * `representedObject`, bytes the garbage collector doesn't see; here a
 * negative tag is an index into `externalItems_`, a list the collector
 * does see, or, from `windowTagBase` down, into the Window menu's array.
 * The Window menu's items are found by index, not address, because its
 * array grows and moves as windows open.
 *
 * Differences from FLTK:
 *  - The Window menu's entries are `MenuItem`s of a D array
 *    (`windowItems_`), a window's own `show()` being the callback of its
 *    entry (FLTK keeps the window in the item's `user_data`).
 *  - `FLMenuItem` has no `setKeyEquivalentModifierMask:(int)` taking FLTK
 *    flags: `setShortcut()` converts them. FLTK's test for an uppercase
 *    letter there looks at the modifier bits, never at the key, so it
 *    never adds Shift; AppKit adds it for an uppercase key equivalent.
 *  - The Print Front Window items of the application menu aren't there
 *    (printing isn't ported).
 *  - `NSLocalizedString()` is `localized()`; `%@` in a `MacAppMenu` text
 *    is replaced by the application's name.
 */
module fl.macos_sys_menu_bar;

version (OSX):

import core.attribute : selector;
import core.sys.posix.unistd : getpid;
import std.array : appender, replace;
import std.string : toStringz;

import fl.cocoa;
import fl.quartz;
import fl.menu_bar : MenuBar;
import fl.menu_item : MenuItem, menuToggle, menuRadio, menuValue, menuDivider, menuInactive,
    menuInvisible, menuSubmenu, menuSubmenuPointer;
import fl.group : FlGroup;
import fl.widget : Widget;
import fl.window : FlWindow = Window;
import fl.enumerations : Event, CallbackReason, stateShift, stateCtrl, stateAlt, stateMeta, stateCommand, keyMask,
    f, fLast, escape, tab, enter, backSpace, deleteKey, up, down, left, right, pageUp, pageDown,
    kpEnter, home, end, bold;
import fl.sys_menu_bar : SysMenuBar, sysMenuBar_, windowMenuStyle_;
import fl.platform_macos : newFLMenuItem, openDisplay, macOSVersion, nsString, dString, xidOf, firstWindowWidget;
static import fl.core;

private alias WindowMenuStyle = SysMenuBar.WindowMenuStyle;

// ---------------------------------------------------------------------
// MacAppMenu (Fl_Mac_App_Menu)
// ---------------------------------------------------------------------

/**
 * Customizes and localizes the application menu, the one named after the
 * program, after the Apple menu. Ported from `Fl_Mac_App_Menu`
 * (`FL/mac.H`).
 *
 * The texts below build the application menu; set them before the first
 * window is shown to localize it. `%@` stands for the program's name.
 * Each text also goes through the bundle's localization table, as
 * `NSLocalizedString()` does.
 */
abstract final class MacAppMenu
{
    /// The "About xxx" item.
    static string about = "About %@";
    /// The "Print Front Window" item, and the item toggling whether it
    /// prints the title bar. An empty `print` removes both.
    static string print = "Print Front Window & Titlebar";
    /// ditto
    static string printNoTitlebar = "Print Front Window";
    /// ditto
    static string toggleTitlebarPrint = "Toggle printing of titlebar";
    /// The "Services" item.
    static string services = "Services";
    /// The "Hide xxx" item.
    static string hide = "Hide %@";
    /// The "Hide Others" item.
    static string hideOthers = "Hide Others";
    /// The "Show All" item.
    static string show = "Show All";
    /// The "Quit xxx" item.
    static string quit = "Quit %@";

    /**
     * Adds `items` to the application menu, after the "About" item (and
     * after the printing items, if there are any). The items stay in use:
     * the array must not be changed afterwards.
     * Ported from `Fl_Mac_App_Menu::custom_application_menu_items()`.
     */
    static void customApplicationMenuItems(MenuItem[] items)
    {
        openDisplay(); // create the system menu, if needed
        auto pool = NSAutoreleasePool.alloc().init();
        scope (exit) pool.drain();
        customItems_ = items;
        // a menu bar holding the items for their callbacks, outside any group
        FlGroup current = FlGroup.current();
        FlGroup.current(null);
        scope (exit) FlGroup.current(current);
        customMenu_ = new MenuBar(0, 0, 0, 0);
        customMenu_.menu(items);
        NSMenu menu = applicationMenu();
        NSInteger toIndex;
        if (menu.itemAtIndex(2).action() != sel_registerName("printPanel"))
        { // there is no 'Print' item
            menu.insertItem(NSMenuItem.separatorItem(), 1);
            toIndex = 2;
        }
        else
            toIndex = 5; // after the "Print Front Window/Toggle" items and the separator
        NSInteger count = menu.numberOfItems();
        const(MenuItem)* mm = customMenu_.menu();
        createSubMenu(menu, mm, null, sel_registerName("customCallback")); // add new items at end of application menu
        NSInteger count2 = menu.numberOfItems();
        for (NSInteger i = count; i < count2; i++)
        { // move new items to their desired position in application menu
            NSMenuItem item = menu.itemAtIndex(i);
            item.retain();
            menu.removeItemAtIndex(i);
            menu.insertItem(item, toIndex++);
            item.release();
        }
    }
}

/// The items of `customApplicationMenuItems()`, and the menu bar that
/// runs their callbacks.
private MenuItem[] customItems_;
private MenuBar customMenu_;

/// The application menu, the first submenu of the menu bar.
private NSMenu applicationMenu()
{
    return NSApplication.sharedApplication().mainMenu().itemAtIndex(0).submenu();
}

/// A text with `%@` replaced by `appName`, localized
/// (`[NSString stringWithFormat:NSLocalizedString(text, nil), appName]`).
package(fl) NSString localizedWithName(string text, string appName)
{
    return nsString(dString(localized(text)).replace("%@", appName));
}

// ---------------------------------------------------------------------
// Items
// ---------------------------------------------------------------------

/// `NSLocalizedString(text, nil)`.
private NSString localized(string text)
{
    return NSBundle.mainBundle().localizedStringForKey(nsString(text), nsString(""), null);
}

/// `s` without the `&` marking the shortcut letter of an FLTK label
/// (`&&` is a literal `&`).
private string removeAmpersand(string s)
{
    auto r = appender!string();
    for (size_t i = 0; i < s.length; i++)
    {
        if (s[i] != '&') r.put(s[i]);
        else if (i + 1 < s.length && s[i + 1] == '&')
        {
            r.put('&');
            i++;
        }
    }
    return r.data;
}

/// Items outside the system menu bar's own array and the Window menu:
/// those of submenu pointers, of the application menu and of "About".
/// A native item refers to one by its negative tag, `-1 - index`.
private const(MenuItem)*[] externalItems_;

/// The tags of the Window menu's items, `windowTagBase - index` in
/// `windowItems_`.
private enum NSInteger windowTagBase = -0x4000_0000;

/// The tag by which a native item finds `item` (see this module's comment).
private NSInteger tagOf(const(MenuItem)* item)
{
    if (windowItems_.length && item >= &windowItems_[0] && item < &windowItems_[0] + windowItems_.length)
        return windowTagBase - (item - &windowItems_[0]);
    int index = sysMenuBar_ !is null ? sysMenuBar_.findIndex(item) : -1;
    if (index >= 0) return index;
    foreach (i, p; externalItems_)
        if (p is item) return -cast(NSInteger) i - 1;
    externalItems_ ~= item;
    return -cast(NSInteger) externalItems_.length;
}

/// The `MenuItem` of a native item made by `addNewItem()`
/// (`-[FLMenuItem getFlItem]`).
private const(MenuItem)* flItemOf(NSMenuItem item)
{
    NSInteger tag = item.tag();
    if (tag >= 0) return sysMenuBar_.menu() + tag;
    if (tag <= windowTagBase) return &windowItems_[windowTagBase - tag];
    return externalItems_[-tag - 1];
}

/// The action of the items of the system menu bar (`FLMenuItem.doCallback`).
package(fl) void menuItemDoCallback(NSMenuItem self)
{
    itemCallback(self, sysMenuBar_);
}

/// The action of the items added by `MacAppMenu.customApplicationMenuItems()`
/// (`FLMenuItem.customCallback`).
package(fl) void menuItemCustomCallback(NSMenuItem self)
{
    itemCallback(self, customMenu_);
}

/// The action of the "About" item that `SysMenuBar.about()` sets
/// (`FLMenuItem.directCallback`).
package(fl) void menuItemDirectCallback(NSMenuItem self)
{
    auto item = flItemOf(self);
    if (item !is null && item.callback() !is null)
        item.doCallback(null, CallbackReason.selected);
}

/// Ported from `-[FLMenuItem validateMenuItem:]`: the items of the
/// Window menu that need tabbed windows are enabled only for them.
package(fl) bool validateMenuItem(NSMenuItem item)
{
    // return YES for all but items of the Window menu
    if (macOSVersion() < 101200 || windowMenuStyle_ <= WindowMenuStyle.tabbingModeNone || item.hasSubmenu())
        return true;
    NSMenuItem parent = item.parentItem();
    if (parent is null || localizedWindow_ is null || !parent.title().isEqualToString(localizedWindow_))
        return true;
    NSInteger tag = item.tag();
    if (tag > windowTagBase) return true;
    int index = cast(int)(windowTagBase - tag);
    if (index >= firstWindowMenuItem_ || index < WindowMenuRole.previousTab) return true;
    if (index == WindowMenuRole.mergeAll)
    { // is there any untabbed, tabbable window?
        int total = 0, untabbed = 0;
        foreach (win; windowOf_)
        {
            total++;
            NSWindow nsw = xidOf(win);
            if (nsw !is null && nsw.tabbedWindows() is null && nsw.tabbingMode() != NSWindowTabbingModeDisallowed)
                untabbed++;
        }
        return untabbed > 0 && total >= 2;
    }
    // is the current window tabbed?
    FlWindow win = firstWindowWidget();
    NSWindow main = win !is null ? xidOf(win) : null;
    return main !is null && main.tabbedWindows() !is null;
}

/// Ported from `-[FLMenuItem itemCallback:]`: runs the `MenuItem` of
/// `self` through `menu`, then brings the check marks of toggle and radio
/// items up to date.
private void itemCallback(NSMenuItem self, MenuBar menu)
{
    // the callback may rebuild the menu, which would free the item
    self.retain();
    scope (exit) self.release();
    const(MenuItem)* item = flItemOf(self);
    menu.picked(item);
    fl.core.flush();
    if (item.flags & menuToggle)
    { // update the menu toggle symbol
        self.setState(item.value() ? NSControlStateValueOn : NSControlStateValueOff);
    }
    else if (item.flags & menuRadio)
    { // update the menu radio symbols
        NSMenu thisMenu = self.menu();
        if (thisMenu is null) return;
        NSInteger flRank = thisMenu.indexOfItem(self);
        NSInteger last = thisMenu.numberOfItems() - 1;
        int from = cast(int) flRank;
        while (from > 0)
        {
            NSMenuItem previous = thisMenu.itemAtIndex(from - 1);
            if (previous.isSeparatorItem()) break;
            item = flItemOf(previous);
            if (!(item.flags & menuRadio)) break;
            from--;
        }
        int to = cast(int) flRank;
        while (to < last)
        {
            NSMenuItem next = thisMenu.itemAtIndex(to + 1);
            if (next.isSeparatorItem()) break;
            item = flItemOf(next);
            if (!(item.flags & menuRadio)) break;
            to++;
        }
        foreach (i; from .. to + 1)
        {
            NSMenuItem nsitem = thisMenu.itemAtIndex(i);
            nsitem.setState(nsitem !is self ? NSControlStateValueOff : NSControlStateValueOn);
        }
    }
}

/// Ported from `-[FLMenuItem setFltkShortcut:]`: gives `item` the key
/// equivalent of an FLTK shortcut, a key and modifiers.
private void setShortcut(NSMenuItem item, int shortcut)
{
    int mod = shortcut & ~keyMask; // modifier(s)
    int key = shortcut & keyMask;  // key
    ushort macKey = cast(ushort) key;
    if (key >= f + 1 && key <= fLast) // function keys
        macKey = cast(ushort)(NSF1FunctionKey + (key - f) - 1);
    else if (key == escape) macKey = 27;
    else if (key == tab) macKey = NSTabCharacter;
    else if (key == enter) macKey = 0x0d;
    else if (key == backSpace) macKey = NSBackspaceCharacter;
    else if (key == deleteKey) macKey = NSDeleteCharacter;
    else if (key == up) macKey = NSUpArrowFunctionKey;
    else if (key == down) macKey = NSDownArrowFunctionKey;
    else if (key == left) macKey = NSLeftArrowFunctionKey;
    else if (key == right) macKey = NSRightArrowFunctionKey;
    else if (key == pageUp) macKey = NSPageUpFunctionKey;
    else if (key == pageDown) macKey = NSPageDownFunctionKey;
    else if (key == kpEnter) macKey = 0x2324; // "⌤" U+2324
    else if (key == home) macKey = NSHomeFunctionKey;
    else if (key == end) macKey = NSEndFunctionKey;
    item.setKeyEquivalent(NSString.stringWithCharacters(&macKey, 1));
    NSUInteger macMod = 0;
    if (mod & stateMeta) macMod |= NSEventModifierFlagCommand;
    if (mod & stateShift) macMod |= NSEventModifierFlagShift;
    if (mod & stateAlt) macMod |= NSEventModifierFlagOption;
    if (mod & stateCtrl) macMod |= NSEventModifierFlagControl;
    item.setKeyEquivalentModifierMask(macMod);
}

/// `title` in the bold system font.
private NSAttributedString boldTitle(NSString title)
{
    NSFont boldFont = NSFont.boldSystemFontOfSize(NSFont.systemFontSize());
    auto attributed = NSAttributedString.alloc().initWithString(title,
        NSDictionary.dictionaryWithObject(boldFont, NSFontAttributeName));
    attributed.autorelease();
    return attributed;
}

/// Ported from `+[FLMenuItem addNewItem:menu:action:]`: adds to `menu` an
/// item for `mitem`, calling `selector` of itself when chosen; returns its
/// index in `menu`.
private int addNewItem(const(MenuItem)* mitem, NSMenu menu, SEL selector)
{
    NSString title = localized(removeAmpersand(mitem.label()));
    NSMenuItem item = newFLMenuItem(title, selector);
    if (mitem.labelfont() & bold) item.setAttributedTitle(boldTitle(title));
    item.setTag(tagOf(mitem));
    menu.addItem(item);
    item.setTarget(item);
    int retval = cast(int) menu.indexOfItem(item);
    item.release();
    return retval;
}

/// Ported from `setMenuShortcut()`: sets the shortcut of the item at
/// `miCnt` of `mh` from `m`.
private void setMenuShortcut(NSMenu mh, int miCnt, const(MenuItem)* m)
{
    if (!m.shortcut_) return;
    if (m.flags & (menuSubmenu | menuSubmenuPointer)) return;
    setShortcut(mh.itemAtIndex(miCnt), m.shortcut_);
}

/// Ported from `setMenuFlags()`: the check mark of toggle and radio items.
private void setMenuFlags(NSMenu mh, int miCnt, const(MenuItem)* m)
{
    if (m.flags & (menuToggle | menuRadio))
        mh.itemAtIndex(miCnt).setState((m.flags & menuValue) ? NSControlStateValueOn : NSControlStateValueOff);
}

/**
 * Ported from `createSubMenu()`: adds to the native menu `mh` the items
 * from `mm` to the end of its (sub)menu array, each calling `selector`;
 * those of a submenu become native submenus, with `mitem` as their title
 * item (null for the top level). `mm` is left on the array's end.
 */
private void createSubMenu(NSMenu mh, ref const(MenuItem)* mm, const(MenuItem)* mitem, SEL selector)
{
    NSMenu submenu;
    if (mitem !is null)
    {
        NSString title = localized(removeAmpersand(mitem.text));
        submenu = NSMenu.alloc().initWithTitle(title);
        submenu.setAutoenablesItems(false);
        NSMenuItem menuItem = mh.itemAtIndex(mh.numberOfItems() - 1);
        if (mitem.labelfont() & bold) menuItem.setAttributedTitle(boldTitle(title));
        menuItem.setSubmenu(submenu);
        submenu.release();
    }
    else
        submenu = mh;

    while (mm.text !is null)
    {
        if (!mm.visible())
        { // skip invisible items and submenus
            mm = mm.next(0);
            continue;
        }
        bool noAction = (mm.flags & (menuSubmenu | menuSubmenuPointer)) && mm.callback() is null;
        int miCnt = addNewItem(mm, submenu, noAction ? null : selector);
        setMenuFlags(submenu, miCnt, mm);
        setMenuShortcut(submenu, miCnt, mm);
        if (mitem !is null && ((mm.flags & menuInactive) || (mitem.flags & menuInactive)))
            submenu.itemAtIndex(miCnt).setEnabled(false);
        int flags = mm.flags;
        if (mm.flags & menuSubmenu)
        {
            mm++;
            createSubMenu(submenu, mm, mm - 1, selector);
        }
        else if (mm.flags & menuSubmenuPointer)
        {
            const(MenuItem)* smm = mm.submenuItems_;
            createSubMenu(submenu, smm, mm, selector);
        }
        if (flags & menuDivider)
            submenu.addItem(NSMenuItem.separatorItem());
        mm++;
    }
}

/// The native Window menu, or null.
private NSMenu getWindowMenu()
{
    if (localizedWindow_ is null) return null;
    NSMenuItem item = NSApplication.sharedApplication().mainMenu().itemWithTitle(localizedWindow_);
    return item !is null ? item.submenu() : null;
}

/// Rebuilds the open-window entries of the native Window menu, from
/// `windowMenuNativeOffset_` on, leaving the fixed items (Minimize, the
/// tab controls) as they are. Ported from `rebuildWindowMenuList()`.
private void rebuildWindowMenuList(NSMenu submenu)
{
    while (submenu.numberOfItems() > windowMenuNativeOffset_)
        submenu.removeItemAtIndex(submenu.numberOfItems() - 1);
    for (size_t i = firstWindowMenuItem_; windowItems_[i].label() !is null; i++)
    {
        int miCnt = addNewItem(&windowItems_[i], submenu, sel_registerName("doCallback"));
        setMenuFlags(submenu, miCnt, &windowItems_[i]);
    }
}

/**
 * Ported from `convertToMenuBar()`: makes the native menu bar from `mm`,
 * a complete menu array. All previous native menus except the
 * application menu are replaced.
 */
private void convertToMenuBar(const(MenuItem)* mm)
{
    NSMenu systemMenu = NSApplication.sharedApplication().mainMenu();
    if (systemMenu is null) return;
    for (NSInteger i = systemMenu.numberOfItems() - 1; i > 0; i--) // first, delete all existing system menus
        systemMenu.removeItem(systemMenu.itemAtIndex(i));
    if (mm !is null)
        createSubMenu(systemMenu, mm, null, sel_registerName("doCallback"));
    if (localizedWindow_ !is null)
    {
        NSMenuItem item = systemMenu.itemWithTitle(localizedWindow_);
        if (item !is null) item.submenu().setAutoenablesItems(true);
    }
}

/// Ported from `Fl_MacOS_Sys_Menu_Bar_Driver::update()`: shows `menu` as
/// the native menu bar.
package(fl) void updateSysMenu(const(MenuItem)* menu)
{
    openDisplay();
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    convertToMenuBar(menu);
}

// ---------------------------------------------------------------------
// Shortcuts
// ---------------------------------------------------------------------

/// Ported from `process_sys_menu_shortcuts()`: the handler of the
/// shortcuts no widget took. A shortcut of the system menu bar's items
/// has the native menu process it (so the menu title flashes); one of an
/// invisible item runs it; any other goes to the application menu, which
/// is how Cmd+Q, Cmd+H and Cmd+Option+H work.
private int processSysMenuShortcuts(Event event)
{
    if (event != Event.shortcut || fl.core.modal() !is null) return 0;
    NSEvent current = NSApplication.sharedApplication().currentEvent();
    if (current is null) return 0;
    // is the last event the shortcut of an item of the system menu bar's menu?
    const(MenuItem)* item = (sysMenuBar_ !is null && sysMenuBar_.menu() !is null)
        ? sysMenuBar_.menu().testShortcut() : null;
    if (item is null)
    { // not a shortcut of the user part of the menu bar. Is it of the application menu?
        return applicationMenu().performKeyEquivalent(current) ? 1 : 0;
    }
    if (item.visible()) // have the system menu process the shortcut, highlighting the corresponding menu
        NSApplication.sharedApplication().mainMenu().performKeyEquivalent(current);
    else // have FLTK process the shortcut associated to an invisible MenuItem
        sysMenuBar_.picked(item);
    return 1;
}

private fl.core.EventHandler shortcutHandler_ = (Event e) => processSysMenuShortcuts(e);

/// Installs the shortcut handler, once (the constructor of FLTK's
/// `Fl_MacOS_Sys_Menu_Bar_Driver`).
package(fl) void initSysMenuBar()
{
    static bool done;
    if (done) return;
    done = true;
    fl.core.addHandler(shortcutHandler_);
}

// ---------------------------------------------------------------------
// "About"
// ---------------------------------------------------------------------

/// The item that holds the callback of "About xxx".
private MenuItem aboutItem_;

/// Ported from `Fl_MacOS_Sys_Menu_Bar_Driver::about()`: makes `cb` the
/// callback of the "About xxx" item of the application menu.
package(fl) void aboutSysMenu(fl.core.Callback cb)
{
    openDisplay(); // create the system menu, if needed
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    aboutItem_ = MenuItem.init;
    aboutItem_.callback(cb);
    NSMenu appleMenu = applicationMenu();
    NSString title = nsString(dString(appleMenu.itemAtIndex(0).title()));
    appleMenu.removeItemAtIndex(0);
    NSMenuItem item = newFLMenuItem(title, sel_registerName("directCallback"));
    item.setTag(tagOf(&aboutItem_));
    appleMenu.insertItem(item, 0);
    item.setTarget(item);
    item.release();
}

// ---------------------------------------------------------------------
// The Window menu
// ---------------------------------------------------------------------

/// The fixed items of the Window menu, by index in `windowItems_`.
private enum WindowMenuRole { minimize, previousTab, nextTab, moveTab, mergeAll }

/// The Window menu's items, ending with the null item every FLTK menu
/// array ends with; the bar's "Window" item points at this array.
private MenuItem[] windowItems_;
/// `windowOf_[i]` is the window of `windowItems_[firstWindowMenuItem_ + i]`.
private FlWindow[] windowOf_;
/// The index in `windowItems_` of the first open-window entry.
private int firstWindowMenuItem_;
private NSString localizedWindow_;
private bool windowMenuInstalled_;
/// The index in the native Window menu of the first open-window entry.
private int windowMenuNativeOffset_ = -1;
private bool windowMenuDirty_;

/// Points the bar's "Window" item at `windowItems_`, which a new window
/// may have moved.
private void attachWindowItems()
{
    if (sysMenuBar_ is null) return;
    int index = sysMenuBar_.findIndex("Window");
    if (index < 0) return;
    auto item = cast(MenuItem*) &sysMenuBar_.menu()[index];
    if (item.flags & menuSubmenuPointer) item.submenuItems_ = &windowItems_[0];
}

/// Ported from `sync_window_menu_check()`, an `Fl::add_check()` callback:
/// rebuilds the native Window menu if windows came, went or were renamed
/// since the last time. A burst of such changes, as when Fluid opens or
/// closes all its panels, makes a single rebuild, instead of one native
/// menu change per window, which raced with AppKit's menu tracking.
private void syncWindowMenuCheck()
{
    if (!windowMenuDirty_) return;
    windowMenuDirty_ = false;
    if (windowMenuNativeOffset_ < 0) return;
    NSMenu submenu = getWindowMenu();
    if (submenu is null) return;
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    rebuildWindowMenuList(submenu);
}

private fl.core.CheckHandler syncWindowMenu_ = () { syncWindowMenuCheck(); };

private void markWindowMenuDirty()
{
    windowMenuDirty_ = true;
    if (!fl.core.hasCheck(syncWindowMenu_)) fl.core.addCheck(syncWindowMenu_);
}

/// The index in `windowOf_` of `win`'s entry, or -1.
private int windowEntryOf(const(FlWindow) win)
{
    foreach (i, w; windowOf_)
        if (w is win) return cast(int) i;
    return -1;
}

/**
 * Ported from `Fl_MacOS_Sys_Menu_Bar_Driver::create_window_menu()`: adds
 * the Window menu to the system menu bar, last or before "Help", creating
 * the bar if the program has none. Does nothing if the style is
 * `noWindowMenu`, or after the first call.
 */
package(fl) void createWindowMenu()
{
    if (windowMenuStyle_ == WindowMenuStyle.noWindowMenu) return;
    if (windowMenuInstalled_) return;
    windowMenuInstalled_ = true;
    openDisplay();
    int rank = 0;
    if (sysMenuBar_ !is null && sysMenuBar_.menu() !is null)
    {
        if (sysMenuBar_.findIndex("Window") >= 0)
        { // there's already a "Window" menu: don't create another
            windowMenuStyle_ = WindowMenuStyle.noWindowMenu;
            return;
        }
        // put the Window menu last in the menu bar or before Help if it's present
        const(MenuItem)* item = sysMenuBar_.menu();
        while (item.label() !is null && item.label() != "Help")
            item = item.next();
        rank = sysMenuBar_.findIndex(item);
    }
    else if (sysMenuBar_ is null)
    {
        FlGroup current = FlGroup.current();
        FlGroup.current(null);
        scope (exit) FlGroup.current(current);
        new SysMenuBar(0, 0, 0, 0);
    }
    windowItems_ = [MenuItem("Minimize", stateCommand | 'm', (Widget w) { minimizeWindow(); }, menuDivider)];
    firstWindowMenuItem_ = 1;
    if (macOSVersion() >= 101200 && windowMenuStyle_ != WindowMenuStyle.tabbingModeNone)
    {
        windowItems_ ~= MenuItem("Show Previous Tab", stateShift | stateCtrl | tab,
            (Widget w) { selectedWindow().selectPreviousTab(null); });
        windowItems_ ~= MenuItem("Show Next Tab", stateCtrl | tab,
            (Widget w) { selectedWindow().selectNextTab(null); });
        windowItems_ ~= MenuItem("Move Tab To New Window", 0,
            (Widget w) { selectedWindow().moveTabToNewWindow(null); });
        windowItems_ ~= MenuItem("Merge All Windows", 0, (Widget w) { mergeAllWindows(); }, menuDivider);
        firstWindowMenuItem_ = 5;
    }
    windowItems_ ~= MenuItem(null);
    // the menu's own item, which points at the array
    rank = sysMenuBar_.baseInsert(rank, "Window", 0, null, menuSubmenuPointer);
    attachWindowItems();
    localizedWindow_ = localized("Window");
    localizedWindow_.retain();
    sysMenuBar_.update();
    // remember where open-window entries begin in the native Window
    // submenu, so newWindow()/removeWindow()/renameWindow() can update it
    // in place later
    NSMenu submenu = getWindowMenu();
    windowMenuNativeOffset_ = submenu !is null ? cast(int) submenu.numberOfItems() : 0;
}

/// The main window, for the Window menu's items.
private NSWindow selectedWindow()
{
    return NSApplication.sharedApplication().mainWindow();
}

/// The callback of "Minimize".
private void minimizeWindow()
{
    NSWindow main = selectedWindow();
    if (main !is null) main.miniaturize(null);
}

/// The callback of "Merge All Windows": the first normal top-level
/// window merges all the others into its tab group.
private void mergeAllWindows()
{
    FlWindow first = firstWindowWidget();
    while (first !is null && (first.parent() !is null || !first.border()))
        first = fl.core.nextWindow(first);
    if (first !is null && xidOf(first) !is null) xidOf(first).mergeAllWindows(null);
}

/// Ported from `Fl_MacOS_Sys_Menu_Bar_Driver::new_window()`: adds an entry
/// for `win`, selected, to the Window menu.
package(fl) void newWindow(FlWindow win)
{
    if (windowMenuStyle_ == WindowMenuStyle.noWindowMenu || win.label() is null || windowItems_.length == 0)
        return;
    string label = win.iconlabel() !is null ? win.iconlabel() : win.label();
    size_t index = windowItems_.length - 1; // the null item
    windowItems_[index] = MenuItem(label, 0, (Widget w) { win.show(); }, menuRadio);
    windowItems_ ~= MenuItem(null);
    windowOf_ ~= win;
    windowItems_[index].setonly();
    attachWindowItems();
    markWindowMenuDirty();
}

/// Ported from `Fl_MacOS_Sys_Menu_Bar_Driver::remove_window()`: removes
/// the entry of `win`; if it was the selected one, the first window's
/// entry is selected and its window shown.
package(fl) void removeWindow(FlWindow win)
{
    if (windowMenuStyle_ == WindowMenuStyle.noWindowMenu || firstWindowMenuItem_ < 1) return;
    int k = windowEntryOf(win);
    if (k < 0) return;
    size_t index = firstWindowMenuItem_ + k;
    bool wasSelected = windowItems_[index].value() != 0;
    windowItems_ = windowItems_[0 .. index] ~ windowItems_[index + 1 .. $];
    windowOf_ = windowOf_[0 .. k] ~ windowOf_[k + 1 .. $];
    attachWindowItems();
    if (wasSelected)
    { // select the first window in the Window menu
        FlWindow first = firstWindowMenuItem_ >= 0 ? firstWindowWidget() : null;
        int j = first !is null ? windowEntryOf(first) : -1;
        if (j >= 0)
        {
            first.show();
            windowItems_[firstWindowMenuItem_ + j].setonly();
        }
    }
    markWindowMenuDirty();
}

/// Ported from `Fl_MacOS_Sys_Menu_Bar_Driver::rename_window()`: renames
/// the entry of `win` to its label.
package(fl) void renameWindow(FlWindow win)
{
    if (windowMenuStyle_ == WindowMenuStyle.noWindowMenu || firstWindowMenuItem_ < 1) return;
    int k = windowEntryOf(win);
    if (k < 0) return;
    string label = win.iconlabel() !is null ? win.iconlabel() : win.label();
    windowItems_[firstWindowMenuItem_ + k].label(label !is null ? label : "");
    markWindowMenuDirty();
}

/// Selects the entry of `win` in the Window menu, as the window that
/// became the main one (`windowDidBecomeMain:`).
package(fl) void selectWindow(FlWindow win)
{
    if (sysMenuBar_ is null || windowMenuStyle_ == WindowMenuStyle.noWindowMenu || firstWindowMenuItem_ < 1) return;
    int k = windowEntryOf(win);
    if (k < 0) return;
    MenuItem* item = &windowItems_[firstWindowMenuItem_ + k];
    if (item.value()) return;
    item.setonly();
    markWindowMenuDirty();
}

/// Whether windows are listed in a Window menu.
package(fl) bool hasWindowMenu()
{
    return sysMenuBar_ !is null && windowMenuStyle_ != WindowMenuStyle.noWindowMenu;
}

// ---------------------------------------------------------------------
// play_menu()
// ---------------------------------------------------------------------

/// The Accessibility API's attribute and action names (`kAXMenuBarAttribute`
/// and the others are macros for these strings).
private CFStringRef axString(string s)
{
    return CFStringCreateWithCString(null, s.toStringz, kCFStringEncodingUTF8);
}

/**
 * Ported from `Fl_MacOS_Sys_Menu_Bar_Driver::play_menu()`: opens the
 * native menu of the top-level `item`, as if it had been clicked, with
 * the Accessibility API (which may refuse, if the program isn't allowed
 * to use it: nothing happens then).
 */
package(fl) void playSysMenu(const(MenuItem)* item)
{
    auto pool = NSAutoreleasePool.alloc().init();
    scope (exit) pool.drain();
    NSString macName = localized(removeAmpersand(item.label()));
    CFStringRef axMenuBar = axString("AXMenuBar"), axChildren = axString("AXChildren"),
        axTitle = axString("AXTitle"), axPress = axString("AXPress");
    scope (exit)
    {
        CFRelease(axMenuBar);
        CFRelease(axChildren);
        CFRelease(axTitle);
        CFRelease(axPress);
    }
    AXUIElementRef appElement = AXUIElementCreateApplication(getpid());
    scope (exit) CFRelease(appElement);
    AXUIElementRef menuBar;
    CFArrayRef children;
    scope (exit)
    {
        if (menuBar !is null) CFRelease(menuBar);
        if (children !is null) CFRelease(children);
    }
    CFIndex count;
    AXError error = AXUIElementCopyAttributeValue(appElement, axMenuBar, cast(CFTypeRef*) &menuBar);
    if (error == kAXErrorSuccess) error = AXUIElementGetAttributeValueCount(menuBar, axChildren, &count);
    if (error == kAXErrorSuccess) error = AXUIElementCopyAttributeValues(menuBar, axChildren, 0, count, &children);
    if (error != kAXErrorSuccess) return;
    foreach (i; 2 .. count) // skip the Apple menu and the application menu
    {
        auto element = cast(AXUIElementRef) CFArrayGetValueAtIndex(children, i);
        CFTypeRef title;
        if (AXUIElementCopyAttributeValue(element, axTitle, &title) != kAXErrorSuccess) break;
        scope (exit) if (title !is null) CFRelease(title);
        if ((cast(NSString) cast(void*) title).isEqualToString(macName))
        {
            AXUIElementPerformAction(element, axPress);
            break;
        }
    }
}
