/*
 * Bindings to the macOS C graphics APIs the Quartz backend uses:
 * CoreFoundation (strings, dictionaries, arrays, data), CoreGraphics
 * (contexts, paths, images, color spaces, displays, PDF contexts),
 * CoreText (fonts and text lines) and, from ApplicationServices, the
 * printing system (PrintCore) and the Accessibility API. The macOS
 * counterpart of `fl.xlib`/`fl.xft`.
 *
 * Only the functions and constants the macOS backend calls are declared,
 * with their C signatures from the macOS SDK headers
 * (`CoreFoundation/*.h`, `CoreGraphics/*.h`, `CoreText/*.h`,
 * `PrintCore/*.h`). The inline SDK helpers (`CGRectMake()`,
 * `CFRangeMake()`, ...) are written here in D.
 */
module fl.quartz;

version (OSX):

extern (C) nothrow @nogc:

// ---------------------------------------------------------------------
// CoreFoundation
// ---------------------------------------------------------------------

alias Boolean = ubyte;
alias UInt8 = ubyte;
alias UniChar = ushort;
alias CFIndex = long;
alias CFTypeID = ulong;
alias CFOptionFlags = ulong;
alias CFStringEncoding = uint;

struct __CFAllocator;
struct __CFString;
struct __CFDictionary;
struct __CFArray;
struct __CFData;
struct __CFNumber;
struct __CFAttributedString;

alias CFTypeRef = const(void)*;
alias CFAllocatorRef = const(__CFAllocator)*;
alias CFStringRef = const(__CFString)*;
alias CFMutableStringRef = __CFString*;
alias CFDictionaryRef = const(__CFDictionary)*;
alias CFMutableDictionaryRef = __CFDictionary*;
alias CFArrayRef = const(__CFArray)*;
alias CFDataRef = const(__CFData)*;
alias CFNumberRef = const(__CFNumber)*;
alias CFAttributedStringRef = const(__CFAttributedString)*;

struct CFRange
{
    CFIndex location;
    CFIndex length;
}

CFRange CFRangeMake(CFIndex loc, CFIndex len) pure { return CFRange(loc, len); }

enum : CFStringEncoding
{
    kCFStringEncodingMacRoman = 0,
    kCFStringEncodingUnicode = 0x0100,
    kCFStringEncodingUTF8 = 0x08000100,
}

alias CFNumberType = CFIndex;
enum CFNumberType kCFNumberFloat32Type = 5;
enum CFNumberType kCFNumberIntType = 9;

struct CFDictionaryKeyCallBacks
{
    CFIndex version_;
    void* retain, release, copyDescription, equal, hash;
}

struct CFDictionaryValueCallBacks
{
    CFIndex version_;
    void* retain, release, copyDescription, equal;
}

extern __gshared const CFAllocatorRef kCFAllocatorDefault;
extern __gshared const CFAllocatorRef kCFAllocatorNull;
extern __gshared const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks;
extern __gshared const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks;

void CFRelease(CFTypeRef cf);
CFTypeRef CFRetain(CFTypeRef cf);

CFStringRef CFStringCreateWithCString(CFAllocatorRef alloc, const(char)* cStr, CFStringEncoding encoding);
CFStringRef CFStringCreateWithBytes(CFAllocatorRef alloc, const(UInt8)* bytes, CFIndex numBytes,
    CFStringEncoding encoding, Boolean isExternalRepresentation);
CFStringRef CFStringCreateWithCharacters(CFAllocatorRef alloc, const(UniChar)* chars, CFIndex numChars);
CFStringRef CFStringCreateWithCharactersNoCopy(CFAllocatorRef alloc, const(UniChar)* chars,
    CFIndex numChars, CFAllocatorRef contentsDeallocator);
CFMutableStringRef CFStringCreateMutableWithExternalCharactersNoCopy(CFAllocatorRef alloc,
    UniChar* chars, CFIndex numChars, CFIndex capacity, CFAllocatorRef externalCharactersAllocator);
CFIndex CFStringGetLength(CFStringRef theString);
Boolean CFStringGetCString(CFStringRef theString, char* buffer, CFIndex bufferSize, CFStringEncoding encoding);
CFIndex CFStringGetMaximumSizeForEncoding(CFIndex length, CFStringEncoding encoding);
void CFStringGetCharacters(CFStringRef theString, CFRange range, UniChar* buffer);
CFDataRef CFStringCreateExternalRepresentation(CFAllocatorRef alloc, CFStringRef theString,
    CFStringEncoding encoding, UInt8 lossByte);

CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef allocator, CFIndex capacity,
    const(CFDictionaryKeyCallBacks)* keyCallBacks, const(CFDictionaryValueCallBacks)* valueCallBacks);
CFDictionaryRef CFDictionaryCreate(CFAllocatorRef allocator, const(void*)* keys, const(void*)* values,
    CFIndex numValues, const(CFDictionaryKeyCallBacks)* keyCallBacks,
    const(CFDictionaryValueCallBacks)* valueCallBacks);
void CFDictionarySetValue(CFMutableDictionaryRef theDict, const(void)* key, const(void)* value);

CFNumberRef CFNumberCreate(CFAllocatorRef allocator, CFNumberType theType, const(void)* valuePtr);

CFIndex CFArrayGetCount(CFArrayRef theArray);
const(void)* CFArrayGetValueAtIndex(CFArrayRef theArray, CFIndex idx);

CFDataRef CFDataCreate(CFAllocatorRef allocator, const(UInt8)* bytes, CFIndex length);
alias CFMutableDataRef = __CFData*;
CFMutableDataRef CFDataCreateMutable(CFAllocatorRef allocator, CFIndex capacity);
CFIndex CFDataGetLength(CFDataRef theData);
const(UInt8)* CFDataGetBytePtr(CFDataRef theData);

CFAttributedStringRef CFAttributedStringCreate(CFAllocatorRef alloc, CFStringRef str, CFDictionaryRef attributes);

// ---------------------------------------------------------------------
// CoreGraphics: geometry
// ---------------------------------------------------------------------

alias CGFloat = double;

struct CGPoint { CGFloat x = 0, y = 0; }
struct CGSize { CGFloat width = 0, height = 0; }
struct CGRect { CGPoint origin; CGSize size; }
struct CGAffineTransform { CGFloat a, b, c, d, tx, ty; }

CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat width, CGFloat height) pure
{
    return CGRect(CGPoint(x, y), CGSize(width, height));
}

CGPoint CGPointMake(CGFloat x, CGFloat y) pure { return CGPoint(x, y); }
CGSize CGSizeMake(CGFloat w, CGFloat h) pure { return CGSize(w, h); }

CGRect CGRectIntersection(CGRect r1, CGRect r2);
CGRect CGRectUnion(CGRect r1, CGRect r2);
CGRect CGRectOffset(CGRect rect, CGFloat dx, CGFloat dy);
bool CGRectIsEmpty(CGRect rect);
bool CGRectEqualToRect(CGRect rect1, CGRect rect2);
bool CGRectContainsRect(CGRect rect1, CGRect rect2);

// ---------------------------------------------------------------------
// CoreGraphics: contexts, colors, images
// ---------------------------------------------------------------------

struct CGContext;
struct CGColorSpace;
struct CGColor;
struct CGImage;
struct CGDataProvider;

alias CGContextRef = CGContext*;
alias CGColorSpaceRef = CGColorSpace*;
alias CGColorRef = CGColor*;
alias CGImageRef = CGImage*;
alias CGDataProviderRef = CGDataProvider*;
alias CGGlyph = ushort;

alias CGLineCap = int;
enum : CGLineCap { kCGLineCapButt = 0, kCGLineCapRound = 1, kCGLineCapSquare = 2 }
alias CGLineJoin = int;
enum : CGLineJoin { kCGLineJoinMiter = 0, kCGLineJoinRound = 1, kCGLineJoinBevel = 2 }

alias CGImageAlphaInfo = uint;
enum : CGImageAlphaInfo
{
    kCGImageAlphaNone = 0,
    kCGImageAlphaPremultipliedLast = 1,
    kCGImageAlphaPremultipliedFirst = 2,
    kCGImageAlphaLast = 3,
}
alias CGBitmapInfo = uint;
enum CGBitmapInfo kCGBitmapByteOrder32Little = 2 << 12;
alias kCGBitmapByteOrder32Host = kCGBitmapByteOrder32Little; // arm64 and x86_64 are little-endian

alias CGColorRenderingIntent = int;
enum CGColorRenderingIntent kCGRenderingIntentDefault = 0;

extern __gshared const CFStringRef kCGColorSpaceSRGB;
extern __gshared const CFStringRef kCGColorSpaceGenericRGB;

void CGContextSaveGState(CGContextRef c);
void CGContextRestoreGState(CGContextRef c);
void CGContextSetRGBFillColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
void CGContextSetRGBStrokeColor(CGContextRef c, CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
void CGContextFillRect(CGContextRef c, CGRect rect);
void CGContextStrokeRect(CGContextRef c, CGRect rect);
void CGContextClearRect(CGContextRef c, CGRect rect);
void CGContextMoveToPoint(CGContextRef c, CGFloat x, CGFloat y);
void CGContextAddLineToPoint(CGContextRef c, CGFloat x, CGFloat y);
void CGContextAddArc(CGContextRef c, CGFloat x, CGFloat y, CGFloat radius,
    CGFloat startAngle, CGFloat endAngle, int clockwise);
void CGContextClosePath(CGContextRef c);
void CGContextStrokePath(CGContextRef c);
void CGContextFillPath(CGContextRef c);
void CGContextSetShouldAntialias(CGContextRef c, bool shouldAntialias);
void CGContextSetLineWidth(CGContextRef c, CGFloat width);
void CGContextSetLineCap(CGContextRef c, CGLineCap cap);
void CGContextSetLineJoin(CGContextRef c, CGLineJoin join);
void CGContextSetLineDash(CGContextRef c, CGFloat phase, const(CGFloat)* lengths, size_t count);
void CGContextClipToRect(CGContextRef c, CGRect rect);
void CGContextClipToRects(CGContextRef c, const(CGRect)* rects, size_t count);
void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask);
void CGContextTranslateCTM(CGContextRef c, CGFloat tx, CGFloat ty);
void CGContextScaleCTM(CGContextRef c, CGFloat sx, CGFloat sy);
void CGContextRotateCTM(CGContextRef c, CGFloat angle);
CGAffineTransform CGContextGetCTM(CGContextRef c);
void CGContextDrawImage(CGContextRef c, CGRect rect, CGImageRef image);
void CGContextSetTextMatrix(CGContextRef c, CGAffineTransform t);
void CGContextSetTextPosition(CGContextRef c, CGFloat x, CGFloat y);
void CGContextFlush(CGContextRef c);
void CGContextRelease(CGContextRef c);

CGContextRef CGBitmapContextCreate(void* data, size_t width, size_t height, size_t bitsPerComponent,
    size_t bytesPerRow, CGColorSpaceRef space, uint bitmapInfo);
CGImageRef CGBitmapContextCreateImage(CGContextRef context);
size_t CGBitmapContextGetWidth(CGContextRef context);
size_t CGBitmapContextGetHeight(CGContextRef context);
size_t CGBitmapContextGetBytesPerRow(CGContextRef context);
size_t CGBitmapContextGetBitsPerPixel(CGContextRef context);
void* CGBitmapContextGetData(CGContextRef context);
CGImageAlphaInfo CGBitmapContextGetAlphaInfo(CGContextRef context);

CGColorSpaceRef CGColorSpaceCreateDeviceRGB();
CGColorSpaceRef CGColorSpaceCreateDeviceGray();
CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef name);
void CGColorSpaceRelease(CGColorSpaceRef space);
CGColorRef CGColorCreate(CGColorSpaceRef space, const(CGFloat)* components);

alias CGDataProviderReleaseDataCallback = extern (C) void function(void* info, const(void)* data, size_t size);
CGDataProviderRef CGDataProviderCreateWithData(void* info, const(void)* data, size_t size,
    CGDataProviderReleaseDataCallback releaseData);
void CGDataProviderRelease(CGDataProviderRef provider);

CGImageRef CGImageCreate(size_t width, size_t height, size_t bitsPerComponent, size_t bitsPerPixel,
    size_t bytesPerRow, CGColorSpaceRef space, uint bitmapInfo, CGDataProviderRef provider,
    const(CGFloat)* decode, bool shouldInterpolate, CGColorRenderingIntent intent);
CGImageRef CGImageMaskCreate(size_t width, size_t height, size_t bitsPerComponent, size_t bitsPerPixel,
    size_t bytesPerRow, CGDataProviderRef provider, const(CGFloat)* decode, bool shouldInterpolate);
void CGImageRelease(CGImageRef image);
size_t CGImageGetWidth(CGImageRef image);
size_t CGImageGetHeight(CGImageRef image);

// ---------------------------------------------------------------------
// CoreGraphics: PDF contexts
// ---------------------------------------------------------------------

struct CGDataConsumer;
alias CGDataConsumerRef = CGDataConsumer*;

CGDataConsumerRef CGDataConsumerCreateWithCFData(CFMutableDataRef data);
void CGDataConsumerRelease(CGDataConsumerRef consumer);
CGContextRef CGPDFContextCreate(CGDataConsumerRef consumer, const(CGRect)* mediaBox, CFDictionaryRef auxiliaryInfo);
void CGPDFContextClose(CGContextRef context);
void CGContextBeginPage(CGContextRef c, const(CGRect)* mediaBox);
void CGContextEndPage(CGContextRef c);

// ---------------------------------------------------------------------
// ApplicationServices: the printing system (PrintCore, PMPrintSession)
// ---------------------------------------------------------------------

alias OSStatus = int;
enum OSStatus noErr = 0;

struct OpaquePMPrintSession;
struct OpaquePMPageFormat;
struct OpaquePMPrintSettings;
struct OpaquePMPaper;
alias PMPrintSession = OpaquePMPrintSession*;
alias PMPageFormat = OpaquePMPageFormat*;
alias PMPrintSettings = OpaquePMPrintSettings*;
alias PMPaper = OpaquePMPaper*;

struct PMRect
{
    double top;
    double left;
    double bottom;
    double right;
}

alias PMPaperMargins = PMRect;
alias PMOrientation = ushort;
enum : PMOrientation
{
    kPMPortrait = 1,
    kPMLandscape = 2,
    kPMReversePortrait = 3,
    kPMReverseLandscape = 4,
}

OSStatus PMGetFirstPage(PMPrintSettings printSettings, uint* first);
OSStatus PMGetLastPage(PMPrintSettings printSettings, uint* last);
OSStatus PMSessionBeginCGDocumentNoDialog(PMPrintSession printSession, PMPrintSettings printSettings,
    PMPageFormat pageFormat);
OSStatus PMSessionEndDocumentNoDialog(PMPrintSession printSession);
OSStatus PMSessionBeginPageNoDialog(PMPrintSession printSession, PMPageFormat pageFormat, const(PMRect)* pageFrame);
OSStatus PMSessionEndPageNoDialog(PMPrintSession printSession);
OSStatus PMSessionGetCGGraphicsContext(PMPrintSession printSession, CGContextRef* context);
OSStatus PMSessionError(PMPrintSession printSession);
OSStatus PMGetPageFormatPaper(PMPageFormat format, PMPaper* paper);
OSStatus PMPaperGetMargins(PMPaper paper, PMPaperMargins* paperMargins);
OSStatus PMGetOrientation(PMPageFormat pageFormat, PMOrientation* orientation);
OSStatus PMGetAdjustedPageRect(PMPageFormat pageFormat, PMRect* pageRect);

// ---------------------------------------------------------------------
// CoreGraphics: displays, window levels, keyboard state
// ---------------------------------------------------------------------

alias CGDirectDisplayID = uint;
alias CGDisplayCount = uint;
alias CGError = int;

CGDirectDisplayID CGMainDisplayID();
CGRect CGDisplayBounds(CGDirectDisplayID display);
CGSize CGDisplayScreenSize(CGDirectDisplayID display);
CGError CGGetActiveDisplayList(uint maxDisplays, CGDirectDisplayID* activeDisplays, CGDisplayCount* displayCount);
int CGShieldingWindowLevel();

alias CGEventSourceStateID = int;
enum CGEventSourceStateID kCGEventSourceStateCombinedSessionState = 0;
alias CGKeyCode = ushort;
bool CGEventSourceKeyState(CGEventSourceStateID stateID, CGKeyCode key);

// ---------------------------------------------------------------------
// CoreText
// ---------------------------------------------------------------------

struct __CTFont;
struct __CTLine;
struct __CTFontDescriptor;
struct __CTFontCollection;

alias CTFontRef = const(__CTFont)*;
alias CTLineRef = const(__CTLine)*;
alias CTFontDescriptorRef = const(__CTFontDescriptor)*;
alias CTFontCollectionRef = const(__CTFontCollection)*;

alias CTFontOrientation = uint;
enum CTFontOrientation kCTFontOrientationHorizontal = 1;

extern __gshared const CFStringRef kCTFontAttributeName;
extern __gshared const CFStringRef kCTForegroundColorAttributeName;
extern __gshared const CFStringRef kCTKernAttributeName;
extern __gshared const CFStringRef kCTFontCollectionRemoveDuplicatesOption;

CTFontRef CTFontCreateWithName(CFStringRef name, CGFloat size, const(CGAffineTransform)* matrix);
CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef descriptor, CGFloat size,
    const(CGAffineTransform)* matrix);
CTFontRef CTFontCreateForString(CTFontRef currentFont, CFStringRef string, CFRange range);
bool CTFontGetGlyphsForCharacters(CTFontRef font, const(UniChar)* characters, CGGlyph* glyphs, CFIndex count);
double CTFontGetAdvancesForGlyphs(CTFontRef font, CTFontOrientation orientation, const(CGGlyph)* glyphs,
    CGSize* advances, CFIndex count);
CGFloat CTFontGetAscent(CTFontRef font);
CGFloat CTFontGetDescent(CTFontRef font);
CFStringRef CTFontCopyFullName(CTFontRef font);
CFStringRef CTFontCopyPostScriptName(CTFontRef font);

CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef attrString);
double CTLineGetTypographicBounds(CTLineRef line, CGFloat* ascent, CGFloat* descent, CGFloat* leading);
CGRect CTLineGetImageBounds(CTLineRef line, CGContextRef context);
CGFloat CTLineGetOffsetForStringIndex(CTLineRef line, CFIndex charIndex, CGFloat* secondaryOffset);
void CTLineDraw(CTLineRef line, CGContextRef context);

CTFontCollectionRef CTFontCollectionCreateFromAvailableFonts(CFDictionaryRef options);
CFArrayRef CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionRef collection);

// ---------------------------------------------------------------------
// ApplicationServices: the Accessibility API
// ---------------------------------------------------------------------

struct __AXUIElement;
alias AXUIElementRef = const(__AXUIElement)*;
alias AXError = int;
enum AXError kAXErrorSuccess = 0;

AXUIElementRef AXUIElementCreateApplication(int pid);
AXError AXUIElementCopyAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef* value);
AXError AXUIElementGetAttributeValueCount(AXUIElementRef element, CFStringRef attribute, CFIndex* count);
AXError AXUIElementCopyAttributeValues(AXUIElementRef element, CFStringRef attribute, CFIndex index,
    CFIndex maxValues, CFArrayRef* values);
AXError AXUIElementPerformAction(AXUIElementRef element, CFStringRef action);
