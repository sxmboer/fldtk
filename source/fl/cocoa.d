/*
 * Objective-C declarations of the AppKit and Foundation classes the
 * macOS backend (`fl.platform_macos`) uses, written with D's
 * `extern (Objective-C)` support (https://dlang.org/spec/objc_interface.html):
 * each class is an `extern class` whose methods carry their Objective-C
 * selector, so a call such as `window.orderFront(null)` compiles to the
 * same `objc_msgSend()` an Objective-C compiler would emit for
 * `[window orderFront:nil]`.
 *
 * Only the methods FLTK's `Fl_cocoa.mm` calls are declared. `id` is
 * written `NSObject`. Memory is managed manually (`retain`/`release`/
 * `autorelease`), as in FLTK, which is built without ARC.
 */
module fl.cocoa;

version (OSX):

import core.attribute : selector;
public import fl.quartz : CGFloat, CGPoint, CGSize, CGRect, CGImageRef, CGContextRef, CFStringRef;

alias NSPoint = CGPoint;
alias NSSize = CGSize;
alias NSRect = CGRect;
alias NSInteger = long;
alias NSUInteger = ulong;
alias NSTimeInterval = double;
alias BOOL = bool;
alias SEL = void*;
alias Class = void*;
alias Protocol = void*;

struct NSRange
{
    NSUInteger location;
    NSUInteger length;
}

alias NSRangePointer = NSRange*;

enum NSInteger NSNotFound = NSInteger.max;

NSRange NSMakeRange(NSUInteger loc, NSUInteger len) pure nothrow @nogc { return NSRange(loc, len); }
NSRect NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) pure nothrow @nogc
{
    return NSRect(NSPoint(x, y), NSSize(w, h));
}
NSPoint NSMakePoint(CGFloat x, CGFloat y) pure nothrow @nogc { return NSPoint(x, y); }
NSSize NSMakeSize(CGFloat w, CGFloat h) pure nothrow @nogc { return NSSize(w, h); }

bool NSEqualRects(NSRect a, NSRect b) pure nothrow @nogc
{
    return a.origin.x == b.origin.x && a.origin.y == b.origin.y
        && a.size.width == b.size.width && a.size.height == b.size.height;
}

bool NSEqualPoints(NSPoint a, NSPoint b) pure nothrow @nogc { return a.x == b.x && a.y == b.y; }

struct NSOperatingSystemVersion
{
    NSInteger majorVersion, minorVersion, patchVersion;
}

// ---------------------------------------------------------------------
// Objective-C runtime
// ---------------------------------------------------------------------

extern (C) nothrow @nogc
{
    Class objc_getClass(const(char)* name);
    Protocol objc_getProtocol(const(char)* name);
    bool class_addProtocol(Class cls, Protocol protocol);
    SEL sel_registerName(const(char)* str);
    const(char)* sel_getName(SEL sel);

    void NSBeep();
}

// ---------------------------------------------------------------------
// Constants (AppKit/Foundation enums and globals)
// ---------------------------------------------------------------------

enum : NSUInteger
{
    NSWindowStyleMaskBorderless = 0,
    NSWindowStyleMaskTitled = 1 << 0,
    NSWindowStyleMaskClosable = 1 << 1,
    NSWindowStyleMaskMiniaturizable = 1 << 2,
    NSWindowStyleMaskResizable = 1 << 3,
    NSWindowStyleMaskFullScreen = 1 << 14,
}

enum NSUInteger NSBackingStoreBuffered = 2;

alias NSEventType = NSUInteger;
enum : NSEventType
{
    NSEventTypeLeftMouseDown = 1,
    NSEventTypeLeftMouseUp = 2,
    NSEventTypeRightMouseDown = 3,
    NSEventTypeRightMouseUp = 4,
    NSEventTypeMouseMoved = 5,
    NSEventTypeLeftMouseDragged = 6,
    NSEventTypeRightMouseDragged = 7,
    NSEventTypeMouseEntered = 8,
    NSEventTypeMouseExited = 9,
    NSEventTypeKeyDown = 10,
    NSEventTypeKeyUp = 11,
    NSEventTypeFlagsChanged = 12,
    NSEventTypeApplicationDefined = 15,
    NSEventTypeScrollWheel = 22,
    NSEventTypeOtherMouseDown = 25,
    NSEventTypeOtherMouseUp = 26,
    NSEventTypeOtherMouseDragged = 27,
}

enum ulong NSEventMaskAny = ulong.max;
enum ulong NSEventMaskSystemDefined = 1UL << 14;

enum : NSUInteger
{
    NSEventModifierFlagCapsLock = 1 << 16,
    NSEventModifierFlagShift = 1 << 17,
    NSEventModifierFlagControl = 1 << 18,
    NSEventModifierFlagOption = 1 << 19,
    NSEventModifierFlagCommand = 1 << 20,
    NSEventModifierFlagNumericPad = 1 << 21,
    NSEventModifierFlagFunction = 1 << 23,
}

enum : NSInteger
{
    NSNormalWindowLevel = 0,
    NSFloatingWindowLevel = 3,
    NSStatusWindowLevel = 25,
}

enum : NSInteger { NSWindowBelow = -1, NSWindowOut = 0, NSWindowAbove = 1 }

enum : NSInteger { NSControlStateValueOff = 0, NSControlStateValueOn = 1 }

/// `NSMenuItem` key equivalents for the keys that have no character
/// (`NSEvent.h`, `NSText.h`).
enum : ushort
{
    NSTabCharacter = 0x0009,
    NSBackspaceCharacter = 0x0008,
    NSDeleteCharacter = 0x007f,
    NSUpArrowFunctionKey = 0xF700,
    NSDownArrowFunctionKey = 0xF701,
    NSLeftArrowFunctionKey = 0xF702,
    NSRightArrowFunctionKey = 0xF703,
    NSF1FunctionKey = 0xF704,
    NSHomeFunctionKey = 0xF729,
    NSEndFunctionKey = 0xF72B,
    NSPageUpFunctionKey = 0xF72C,
    NSPageDownFunctionKey = 0xF72D,
}

enum : NSUInteger
{
    NSTrackingMouseEnteredAndExited = 0x01,
    NSTrackingMouseMoved = 0x02,
    NSTrackingActiveAlways = 0x80,
}

enum NSInteger NSApplicationActivationPolicyRegular = 0;
enum NSUInteger NSTerminateCancel = 0;
enum : NSInteger
{
    NSWindowTabbingModeAutomatic = 0,
    NSWindowTabbingModePreferred = 1,
    NSWindowTabbingModeDisallowed = 2,
}
enum NSUInteger NSWindowCollectionBehaviorFullScreenNone = 1 << 9;

alias NSDragOperation = NSUInteger;
enum : NSDragOperation
{
    NSDragOperationNone = 0,
    NSDragOperationCopy = 1,
    NSDragOperationGeneric = 4,
}

alias NSDraggingContext = NSInteger;
enum : NSDraggingContext
{
    NSDraggingContextOutsideApplication = 0,
    NSDraggingContextWithinApplication = 1,
}

extern (C) extern __gshared
{
    NSString NSDefaultRunLoopMode;
    NSString NSPasteboardTypeString;
    NSString NSPasteboardTypeTIFF;
    NSString NSPasteboardTypePDF;
    NSString NSPasteboardTypeFileURL;
    NSString NSWindowWillCloseNotification;
    NSString NSViewFrameDidChangeNotification;
    NSString NSFontAttributeName;
}

// ---------------------------------------------------------------------
// Foundation
// ---------------------------------------------------------------------

extern (Objective-C):

extern class NSObject
{
    static NSObject alloc() @selector("alloc");
    NSObject init() @selector("init");
    NSObject retain() @selector("retain");
    void release() @selector("release");
    NSObject autorelease() @selector("autorelease");
    BOOL isKindOfClass(Class cls) @selector("isKindOfClass:");
    BOOL respondsToSelector(SEL sel) @selector("respondsToSelector:");
    BOOL conformsToProtocol(Protocol p) @selector("conformsToProtocol:");
    NSObject performSelector(SEL sel) @selector("performSelector:");
}

extern class NSString : NSObject
{
    static NSString stringWithUTF8String(const(char)* s) @selector("stringWithUTF8String:");
    static NSString stringWithCharacters(const(ushort)* chars, NSUInteger length) @selector("stringWithCharacters:length:");
    const(char)* UTF8String() @selector("UTF8String");
    NSUInteger length() @selector("length");
    BOOL isEqualToString(NSString s) @selector("isEqualToString:");
    NSString substringToIndex(NSUInteger i) @selector("substringToIndex:");
    NSString substringFromIndex(NSUInteger i) @selector("substringFromIndex:");
    NSString uppercaseString() @selector("uppercaseString");
    NSString stringByAppendingString(NSString s) @selector("stringByAppendingString:");
    NSString stringByStandardizingPath() @selector("stringByStandardizingPath");
    NSString stringByDeletingLastPathComponent() @selector("stringByDeletingLastPathComponent");
}

extern class NSAttributedString : NSObject
{
    override static NSAttributedString alloc() @selector("alloc");
    NSAttributedString initWithString(NSString s, NSDictionary attributes) @selector("initWithString:attributes:");
    NSString string() @selector("string");
}

extern class NSDictionary : NSObject
{
    static NSDictionary dictionaryWithObject(NSObject object, NSObject key) @selector("dictionaryWithObject:forKey:");
}

extern class NSArray : NSObject
{
    static NSArray arrayWithObject(NSObject o) @selector("arrayWithObject:");
    static NSArray arrayWithObjects(const(NSObject)* objects, NSUInteger count) @selector("arrayWithObjects:count:");
    NSUInteger count() @selector("count");
    NSObject objectAtIndex(NSUInteger i) @selector("objectAtIndex:");
    BOOL containsObject(NSObject o) @selector("containsObject:");
}

extern class NSURL : NSObject
{
    static NSURL URLWithString(NSString s) @selector("URLWithString:");
    BOOL isFileURL() @selector("isFileURL");
    const(char)* fileSystemRepresentation() @selector("fileSystemRepresentation");
}

extern class NSData : NSObject
{
    NSUInteger length() @selector("length");
    const(void)* bytes() @selector("bytes");
}

extern class NSDate : NSObject
{
    static NSDate dateWithTimeIntervalSinceNow(NSTimeInterval secs) @selector("dateWithTimeIntervalSinceNow:");
    static NSDate distantPast() @selector("distantPast");
}

extern class NSAutoreleasePool : NSObject
{
    override static NSAutoreleasePool alloc() @selector("alloc");
    override NSAutoreleasePool init() @selector("init");
    void drain() @selector("drain");
}

extern class NSNotification : NSObject
{
    NSObject object() @selector("object");
}

extern class NSNotificationCenter : NSObject
{
    static NSNotificationCenter defaultCenter() @selector("defaultCenter");
    void addObserver(NSObject observer, SEL sel, NSString name, NSObject object)
        @selector("addObserver:selector:name:object:");
}

extern class NSProcessInfo : NSObject
{
    static NSProcessInfo processInfo() @selector("processInfo");
    NSString processName() @selector("processName");
    NSOperatingSystemVersion operatingSystemVersion() @selector("operatingSystemVersion");
}

extern class NSBundle : NSObject
{
    static NSBundle mainBundle() @selector("mainBundle");
    NSString executablePath() @selector("executablePath");
    NSString bundlePath() @selector("bundlePath");
    NSObject objectForInfoDictionaryKey(NSString key) @selector("objectForInfoDictionaryKey:");
    NSString localizedStringForKey(NSString key, NSString value, NSString table)
        @selector("localizedStringForKey:value:table:");
}

extern class NSThread : NSObject
{
    static BOOL isMultiThreaded() @selector("isMultiThreaded");
    static void detachNewThreadSelector(SEL sel, NSObject target, NSObject arg)
        @selector("detachNewThreadSelector:toTarget:withObject:");
}

// ---------------------------------------------------------------------
// AppKit
// ---------------------------------------------------------------------

extern class NSEvent : NSObject
{
    NSEventType type() @selector("type");
    short subtype() @selector("subtype");
    NSUInteger modifierFlags() @selector("modifierFlags");
    ushort keyCode() @selector("keyCode");
    NSString characters() @selector("characters");
    NSString charactersIgnoringModifiers() @selector("charactersIgnoringModifiers");
    NSPoint locationInWindow() @selector("locationInWindow");
    NSWindow window() @selector("window");
    NSInteger buttonNumber() @selector("buttonNumber");
    NSInteger clickCount() @selector("clickCount");
    BOOL hasPreciseScrollingDeltas() @selector("hasPreciseScrollingDeltas");
    CGFloat scrollingDeltaX() @selector("scrollingDeltaX");
    CGFloat scrollingDeltaY() @selector("scrollingDeltaY");
    CGFloat deltaX() @selector("deltaX");
    CGFloat deltaY() @selector("deltaY");
    CGFloat magnification() @selector("magnification");
    static NSPoint mouseLocation() @selector("mouseLocation");
    static NSEvent otherEventWithType(NSEventType type, NSPoint location, NSUInteger flags,
        NSTimeInterval time, NSInteger wNum, NSObject context, short subtype, NSInteger d1, NSInteger d2)
        @selector("otherEventWithType:location:modifierFlags:timestamp:windowNumber:context:subtype:data1:data2:");
    static NSEvent keyEventWithType(NSEventType type, NSPoint location, NSUInteger flags,
        NSTimeInterval time, NSInteger wNum, NSObject context, NSString characters,
        NSString charactersIgnoringModifiers, BOOL isARepeat, ushort keyCode)
        @selector("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:");
}

extern class NSResponder : NSObject
{
}

extern class NSMenu : NSObject
{
    override static NSMenu alloc() @selector("alloc");
    NSMenu initWithTitle(NSString title) @selector("initWithTitle:");
    NSInteger numberOfItems() @selector("numberOfItems");
    NSMenuItem itemAtIndex(NSInteger i) @selector("itemAtIndex:");
    NSMenuItem itemWithTitle(NSString title) @selector("itemWithTitle:");
    NSInteger indexOfItem(NSMenuItem item) @selector("indexOfItem:");
    void addItem(NSMenuItem item) @selector("addItem:");
    void insertItem(NSMenuItem item, NSInteger index) @selector("insertItem:atIndex:");
    void removeItem(NSMenuItem item) @selector("removeItem:");
    void removeItemAtIndex(NSInteger index) @selector("removeItemAtIndex:");
    NSMenuItem addItemWithTitle(NSString title, SEL action, NSString key)
        @selector("addItemWithTitle:action:keyEquivalent:");
    void setSubmenu(NSMenu menu, NSMenuItem item) @selector("setSubmenu:forItem:");
    void setAutoenablesItems(BOOL b) @selector("setAutoenablesItems:");
    BOOL performKeyEquivalent(NSEvent e) @selector("performKeyEquivalent:");
    void performActionForItemAtIndex(NSInteger i) @selector("performActionForItemAtIndex:");
}

extern class NSMenuItem : NSObject
{
    override static NSMenuItem alloc() @selector("alloc");
    static NSMenuItem separatorItem() @selector("separatorItem");
    NSMenuItem initWithTitle(NSString title, SEL action, NSString key)
        @selector("initWithTitle:action:keyEquivalent:");
    NSString title() @selector("title");
    void setAttributedTitle(NSAttributedString title) @selector("setAttributedTitle:");
    NSInteger tag() @selector("tag");
    void setTag(NSInteger tag) @selector("setTag:");
    NSInteger state() @selector("state");
    void setState(NSInteger state) @selector("setState:");
    BOOL isEnabled() @selector("isEnabled");
    void setEnabled(BOOL b) @selector("setEnabled:");
    void setTarget(NSObject target) @selector("setTarget:");
    SEL action() @selector("action");
    NSString keyEquivalent() @selector("keyEquivalent");
    void setKeyEquivalent(NSString key) @selector("setKeyEquivalent:");
    NSUInteger keyEquivalentModifierMask() @selector("keyEquivalentModifierMask");
    void setKeyEquivalentModifierMask(NSUInteger mask) @selector("setKeyEquivalentModifierMask:");
    NSMenu menu() @selector("menu");
    NSMenu submenu() @selector("submenu");
    void setSubmenu(NSMenu menu) @selector("setSubmenu:");
    BOOL hasSubmenu() @selector("hasSubmenu");
    NSMenuItem parentItem() @selector("parentItem");
    BOOL isSeparatorItem() @selector("isSeparatorItem");
}

extern class NSFont : NSObject
{
    static NSFont boldSystemFontOfSize(CGFloat size) @selector("boldSystemFontOfSize:");
    static CGFloat systemFontSize() @selector("systemFontSize");
}

extern class NSApplication : NSResponder
{
    static NSApplication sharedApplication() @selector("sharedApplication");
    void setDelegate(NSObject d) @selector("setDelegate:");
    NSObject delegate_() @selector("delegate");
    void finishLaunching() @selector("finishLaunching");
    void stop(NSObject sender) @selector("stop:");
    BOOL isRunning() @selector("isRunning");
    BOOL isActive() @selector("isActive");
    void activateIgnoringOtherApps(BOOL flag) @selector("activateIgnoringOtherApps:");
    BOOL setActivationPolicy(NSInteger policy) @selector("setActivationPolicy:");
    NSEvent nextEventMatchingMask(ulong mask, NSDate until, NSString mode, BOOL dequeue)
        @selector("nextEventMatchingMask:untilDate:inMode:dequeue:");
    void sendEvent(NSEvent e) @selector("sendEvent:");
    void postEvent(NSEvent e, BOOL atStart) @selector("postEvent:atStart:");
    NSWindow keyWindow() @selector("keyWindow");
    NSWindow windowWithWindowNumber(NSInteger n) @selector("windowWithWindowNumber:");
    NSEvent currentEvent() @selector("currentEvent");
    void setMainMenu(NSMenu m) @selector("setMainMenu:");
    NSMenu mainMenu() @selector("mainMenu");
    NSWindow mainWindow() @selector("mainWindow");
    NSMenu servicesMenu() @selector("servicesMenu");
    void setServicesMenu(NSMenu m) @selector("setServicesMenu:");
    void updateWindows() @selector("updateWindows");
    void orderFrontCharacterPalette(NSObject sender) @selector("orderFrontCharacterPalette:");
    void orderFrontStandardAboutPanel(NSObject sender) @selector("orderFrontStandardAboutPanel:");
}

extern class NSGraphicsContext : NSObject
{
    static NSGraphicsContext currentContext() @selector("currentContext");
    CGContextRef CGContext() @selector("CGContext");
}

extern class NSTextInputContext : NSObject
{
    BOOL handleEvent(NSEvent e) @selector("handleEvent:");
    void discardMarkedText() @selector("discardMarkedText");
}

extern class NSTrackingArea : NSObject
{
    override static NSTrackingArea alloc() @selector("alloc");
    NSTrackingArea initWithRect(NSRect r, NSUInteger options, NSObject owner, NSObject userInfo)
        @selector("initWithRect:options:owner:userInfo:");
}

extern class NSCursor : NSObject
{
    override static NSCursor alloc() @selector("alloc");
    static NSCursor arrowCursor() @selector("arrowCursor");
    static NSCursor crosshairCursor() @selector("crosshairCursor");
    static NSCursor IBeamCursor() @selector("IBeamCursor");
    static NSCursor pointingHandCursor() @selector("pointingHandCursor");
    static NSCursor openHandCursor() @selector("openHandCursor");
    static NSCursor resizeUpDownCursor() @selector("resizeUpDownCursor");
    static NSCursor resizeLeftRightCursor() @selector("resizeLeftRightCursor");
    static NSCursor resizeUpCursor() @selector("resizeUpCursor");
    static NSCursor resizeRightCursor() @selector("resizeRightCursor");
    static NSCursor resizeLeftCursor() @selector("resizeLeftCursor");
    static NSCursor resizeDownCursor() @selector("resizeDownCursor");
    NSCursor initWithImage(NSImage image, NSPoint hotSpot) @selector("initWithImage:hotSpot:");
    void set_() @selector("set");
}

extern class NSColor : NSObject
{
    static NSColor clearColor() @selector("clearColor");
}

extern class NSImage : NSObject
{
    override static NSImage alloc() @selector("alloc");
    NSImage initWithCGImage(CGImageRef image, NSSize size) @selector("initWithCGImage:size:");
}

extern class NSView : NSResponder
{
    NSView initWithFrame(NSRect frame) @selector("initWithFrame:");
    NSRect frame() @selector("frame");
    NSRect bounds() @selector("bounds");
    NSWindow window() @selector("window");
    void setNeedsDisplay(BOOL flag) @selector("setNeedsDisplay:");
    void display() @selector("display");
    void displayIfNeededIgnoringOpacity() @selector("displayIfNeededIgnoringOpacity");
    NSTextInputContext inputContext() @selector("inputContext");
    NSArray trackingAreas() @selector("trackingAreas");
    void addTrackingArea(NSTrackingArea a) @selector("addTrackingArea:");
    void removeTrackingArea(NSTrackingArea a) @selector("removeTrackingArea:");
    void updateTrackingAreas() @selector("updateTrackingAreas");
    void addCursorRect(NSRect r, NSCursor c) @selector("addCursorRect:cursor:");
    NSSize convertSizeToBacking(NSSize s) @selector("convertSizeToBacking:");
    BOOL acceptsFirstResponder() @selector("acceptsFirstResponder");
    BOOL performKeyEquivalent(NSEvent e) @selector("performKeyEquivalent:");
    void keyUp(NSEvent e) @selector("keyUp:");
    void registerForDraggedTypes(NSArray types) @selector("registerForDraggedTypes:");
    /// Returns the `NSDraggingSession`.
    NSObject beginDraggingSessionWithItems(NSArray items, NSEvent event, NSObject source)
        @selector("beginDraggingSessionWithItems:event:source:");
}

extern class NSWindow : NSResponder
{
    static NSRect frameRectForContentRect(NSRect r, NSUInteger style) @selector("frameRectForContentRect:styleMask:");
    NSWindow initWithContentRect(NSRect r, NSUInteger style, NSUInteger backing, BOOL defer)
        @selector("initWithContentRect:styleMask:backing:defer:");
    void setContentView(NSView v) @selector("setContentView:");
    NSView contentView() @selector("contentView");
    void makeKeyAndOrderFront(NSObject sender) @selector("makeKeyAndOrderFront:");
    void orderFront(NSObject sender) @selector("orderFront:");
    void orderOut(NSObject sender) @selector("orderOut:");
    void makeKeyWindow() @selector("makeKeyWindow");
    void close() @selector("close");
    NSRect frame() @selector("frame");
    void setFrame(NSRect r, BOOL display) @selector("setFrame:display:");
    void setFrameOrigin(NSPoint p) @selector("setFrameOrigin:");
    NSString title() @selector("title");
    void setTitle(NSString s) @selector("setTitle:");
    void setMiniwindowTitle(NSString s) @selector("setMiniwindowTitle:");
    void setDelegate(NSObject d) @selector("setDelegate:");
    NSInteger level() @selector("level");
    void setLevel(NSInteger l) @selector("setLevel:");
    BOOL isVisible() @selector("isVisible");
    BOOL isKeyWindow() @selector("isKeyWindow");
    BOOL isMiniaturized() @selector("isMiniaturized");
    BOOL isZoomed() @selector("isZoomed");
    void miniaturize(NSObject sender) @selector("miniaturize:");
    void deminiaturize(NSObject sender) @selector("deminiaturize:");
    void performZoom(NSObject sender) @selector("performZoom:");
    void setHasShadow(BOOL b) @selector("setHasShadow:");
    void setAcceptsMouseMovedEvents(BOOL b) @selector("setAcceptsMouseMovedEvents:");
    void setOpaque(BOOL b) @selector("setOpaque:");
    void setBackgroundColor(NSColor c) @selector("setBackgroundColor:");
    void setMinSize(NSSize s) @selector("setMinSize:");
    void setMaxSize(NSSize s) @selector("setMaxSize:");
    void center() @selector("center");
    NSPoint cascadeTopLeftFromPoint(NSPoint p) @selector("cascadeTopLeftFromPoint:");
    void setRestorable(BOOL b) @selector("setRestorable:");
    void setTabbingMode(NSInteger m) @selector("setTabbingMode:");
    void invalidateCursorRectsForView(NSView v) @selector("invalidateCursorRectsForView:");
    NSArray tabbedWindows() @selector("tabbedWindows");
    NSInteger tabbingMode() @selector("tabbingMode");
    void selectPreviousTab(NSObject sender) @selector("selectPreviousTab:");
    void selectNextTab(NSObject sender) @selector("selectNextTab:");
    void moveTabToNewWindow(NSObject sender) @selector("moveTabToNewWindow:");
    void mergeAllWindows(NSObject sender) @selector("mergeAllWindows:");
    NSWindow parentWindow() @selector("parentWindow");
    NSArray childWindows() @selector("childWindows");
    void addChildWindow(NSWindow w, NSInteger ordered) @selector("addChildWindow:ordered:");
    void removeChildWindow(NSWindow w) @selector("removeChildWindow:");
    void orderWindow(NSInteger place, NSInteger other) @selector("orderWindow:relativeTo:");
    NSInteger windowNumber() @selector("windowNumber");
    void setIgnoresMouseEvents(BOOL b) @selector("setIgnoresMouseEvents:");
    BOOL makeFirstResponder(NSResponder r) @selector("makeFirstResponder:");
    NSResponder firstResponder() @selector("firstResponder");
    NSUInteger styleMask() @selector("styleMask");
    void setStyleMask(NSUInteger m) @selector("setStyleMask:");
    void toggleFullScreen(NSObject sender) @selector("toggleFullScreen:");
    NSRect convertRectToScreen(NSRect r) @selector("convertRectToScreen:");
    NSPoint mouseLocationOutsideOfEventStream() @selector("mouseLocationOutsideOfEventStream");
    NSUInteger collectionBehavior() @selector("collectionBehavior");
    void setCollectionBehavior(NSUInteger b) @selector("setCollectionBehavior:");
    BOOL canBecomeKeyWindow() @selector("canBecomeKeyWindow");
    BOOL canBecomeMainWindow() @selector("canBecomeMainWindow");
    NSRect constrainFrameRect(NSRect r, NSScreen s) @selector("constrainFrameRect:toScreen:");
    void sendEvent(NSEvent e) @selector("sendEvent:");
}

extern class NSScreen : NSObject
{
    static NSArray screens() @selector("screens");
    NSRect frame() @selector("frame");
    NSRect visibleFrame() @selector("visibleFrame");
}

extern class NSPasteboard : NSObject
{
    static NSPasteboard generalPasteboard() @selector("generalPasteboard");
    NSInteger clearContents() @selector("clearContents");
    BOOL setString(NSString s, NSString type) @selector("setString:forType:");
    NSString stringForType(NSString type) @selector("stringForType:");
    NSString availableTypeFromArray(NSArray types) @selector("availableTypeFromArray:");
    NSData dataForType(NSString type) @selector("dataForType:");
    NSInteger changeCount() @selector("changeCount");
    NSArray types() @selector("types");
    /// `NSPasteboardItem`s.
    NSArray pasteboardItems() @selector("pasteboardItems");
    static NSPasteboard pasteboardWithUniqueName() @selector("pasteboardWithUniqueName");
    BOOL writeObjects(NSArray objects) @selector("writeObjects:");
    void releaseGlobally() @selector("releaseGlobally");
}

extern class NSPasteboardItem : NSObject
{
    override static NSPasteboardItem alloc() @selector("alloc");
    override NSPasteboardItem init() @selector("init");
    BOOL setString(NSString s, NSString type) @selector("setString:forType:");
    NSString stringForType(NSString type) @selector("stringForType:");
}

extern class NSDraggingItem : NSObject
{
    override static NSDraggingItem alloc() @selector("alloc");
    NSDraggingItem initWithPasteboardWriter(NSObject writer) @selector("initWithPasteboardWriter:");
    void setDraggingFrame(NSRect frame, NSObject contents) @selector("setDraggingFrame:contents:");
}

/// The information a drag destination gets about a drag
/// (the `NSDraggingInfo` protocol).
interface NSDraggingInfo
{
    NSPasteboard draggingPasteboard() @selector("draggingPasteboard");
    NSPoint draggingLocation() @selector("draggingLocation");
}

/// The protocol of a drag source, which `FLView` implements.
interface NSDraggingSource
{
    NSDragOperation draggingSession(NSObject session, NSDraggingContext context)
        @selector("draggingSession:sourceOperationMaskForDraggingContext:");
}

extern class NSBitmapImageRep : NSObject
{
    override static NSBitmapImageRep alloc() @selector("alloc");
    NSBitmapImageRep initWithData(NSData d) @selector("initWithData:");
    ubyte* bitmapData() @selector("bitmapData");
    NSInteger bitsPerPixel() @selector("bitsPerPixel");
    NSInteger bytesPerRow() @selector("bytesPerRow");
    NSInteger pixelsWide() @selector("pixelsWide");
    NSInteger pixelsHigh() @selector("pixelsHigh");
    NSInteger samplesPerPixel() @selector("samplesPerPixel");
}

/// The text input protocol `FLView` implements, so that AppKit's input
/// methods (dead keys, the accent menu, CJK input, the character palette)
/// deliver their text to it.
interface NSTextInputClient
{
    void insertText(NSObject str, NSRange replacementRange) @selector("insertText:replacementRange:");
    void setMarkedText(NSObject str, NSRange selectedRange, NSRange replacementRange)
        @selector("setMarkedText:selectedRange:replacementRange:");
    void unmarkText() @selector("unmarkText");
    NSRange selectedRange() @selector("selectedRange");
    NSRange markedRange() @selector("markedRange");
    BOOL hasMarkedText() @selector("hasMarkedText");
    NSAttributedString attributedSubstringForProposedRange(NSRange range, NSRangePointer actual)
        @selector("attributedSubstringForProposedRange:actualRange:");
    NSArray validAttributesForMarkedText() @selector("validAttributesForMarkedText");
    NSRect firstRectForCharacterRange(NSRange range, NSRangePointer actual)
        @selector("firstRectForCharacterRange:actualRange:");
    NSUInteger characterIndexForPoint(NSPoint p) @selector("characterIndexForPoint:");
    void doCommandBySelector(SEL sel) @selector("doCommandBySelector:");
}
