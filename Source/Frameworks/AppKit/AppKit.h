// Idunn's AppKit: windows, events, views, a few controls and nib files. It is a
// clean-room implementation: names, behavior and defaults come from Apple's
// public documentation, and the numbers of constants, where that has none, from
// the openly licensed bindings objc2-app-kit.
#pragma once

#include "../QuartzCore/QuartzCore.h"

@class NSApplication, NSWindow, NSView, NSEvent, NSScreen, NSMenu, NSMenuItem, NSTrackingArea, NSColor, NSAppearance, NSImage, NSImageRep, NSCursor, NSFont;

typedef enum : NSUInteger {
    NSEventTypeLeftMouseDown = 1,
    NSEventTypeLeftMouseUp,
    NSEventTypeRightMouseDown,
    NSEventTypeRightMouseUp,
    NSEventTypeMouseMoved,
    NSEventTypeLeftMouseDragged,
    NSEventTypeRightMouseDragged,
    NSEventTypeMouseEntered,
    NSEventTypeMouseExited,
    NSEventTypeKeyDown,
    NSEventTypeKeyUp,
    NSEventTypeFlagsChanged,
    NSEventTypeAppKitDefined,
    NSEventTypeSystemDefined,
    NSEventTypeApplicationDefined,
    NSEventTypePeriodic,
    NSEventTypeCursorUpdate,
    NSEventTypeScrollWheel = 22,
    NSEventTypeOtherMouseDown = 25,
    NSEventTypeOtherMouseUp,
    NSEventTypeOtherMouseDragged,
} NSEventType;
#define NSEventMaskAny (~0ul)
enum {
    NSEventModifierFlagCapsLock = 1 << 16,
    NSEventModifierFlagShift = 1 << 17,
    NSEventModifierFlagControl = 1 << 18,
    NSEventModifierFlagOption = 1 << 19,
    NSEventModifierFlagCommand = 1 << 20,
    NSEventModifierFlagNumericPad = 1 << 21,
    NSEventModifierFlagFunction = 1 << 23,
};
// Characters of keys that type nothing. Source/HostWindow.rs sends the same.
enum {
    NSUpArrowFunctionKey = 0xf700,
    NSDownArrowFunctionKey,
    NSLeftArrowFunctionKey,
    NSRightArrowFunctionKey,
    NSDeleteFunctionKey = 0xf728,
    NSHomeFunctionKey = 0xf729,
    NSEndFunctionKey = 0xf72b,
};
enum {
    NSWindowStyleMaskBorderless = 0,
    NSWindowStyleMaskTitled = 1,
    NSWindowStyleMaskClosable = 1 << 1,
    NSWindowStyleMaskMiniaturizable = 1 << 2,
    NSWindowStyleMaskResizable = 1 << 3,
    NSWindowStyleMaskFullScreen = 1 << 14,
};
enum { NSBackingStoreBuffered = 2 };
enum { NSTerminateCancel, NSTerminateNow, NSTerminateLater };
enum { NSViewMinXMargin = 1, NSViewWidthSizable = 2, NSViewMaxXMargin = 4, NSViewMinYMargin = 8, NSViewHeightSizable = 16, NSViewMaxYMargin = 32 };
enum {
    NSTrackingMouseEnteredAndExited = 1,
    NSTrackingMouseMoved = 2,
    NSTrackingInVisibleRect = 0x200,
    NSTrackingEnabledDuringMouseDrag = 0x400,
};

extern EXPORT NSString *const NSEventTrackingRunLoopMode, *const NSModalPanelRunLoopMode;
extern EXPORT NSString *const NSApplicationWillFinishLaunchingNotification, *const NSApplicationDidFinishLaunchingNotification,
    *const NSApplicationDidBecomeActiveNotification, *const NSApplicationDidResignActiveNotification,
    *const NSApplicationWillTerminateNotification;
extern EXPORT NSString *const NSWindowWillCloseNotification, *const NSWindowDidResizeNotification, *const NSWindowDidBecomeKeyNotification,
    *const NSWindowDidResignKeyNotification, *const NSWindowDidBecomeMainNotification, *const NSWindowDidResignMainNotification,
    *const NSWindowDidMiniaturizeNotification, *const NSWindowDidDeminiaturizeNotification,
    *const NSWindowDidChangeBackingPropertiesNotification, *const NSWindowDidEnterFullScreenNotification,
    *const NSWindowDidExitFullScreenNotification;

// ---- Events ----

EXPORT @interface NSEvent : NSObject <NSCopying>
@property(readonly) NSEventType type;
@property(readonly) NSUInteger modifierFlags;
@property(readonly) NSTimeInterval timestamp;
@property(readonly, weak) NSWindow *window;
@property(readonly) NSInteger windowNumber;
@property(readonly) NSPoint locationInWindow;
@property(readonly) NSInteger clickCount;
@property(readonly) NSInteger buttonNumber;
@property(readonly) float pressure;
@property(readonly) CGFloat deltaX;
@property(readonly) CGFloat deltaY;
@property(readonly) CGFloat deltaZ;
@property(readonly) CGFloat scrollingDeltaX;
@property(readonly) CGFloat scrollingDeltaY;
@property(readonly) BOOL hasPreciseScrollingDeltas;
@property(readonly) NSUInteger phase;
@property(readonly) NSUInteger momentumPhase;
@property(readonly, getter=isDirectionInvertedFromDevice) BOOL directionInvertedFromDevice;
@property(readonly, copy) NSString *characters;
@property(readonly, copy) NSString *charactersIgnoringModifiers;
@property(readonly) unsigned short keyCode;
@property(readonly, getter=isARepeat) BOOL ARepeat;
@property(readonly) short subtype;
@property(readonly) NSInteger data1;
@property(readonly) NSInteger data2;
+ (NSEvent *)otherEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSUInteger)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(id)context
                        subtype:(short)subtype
                          data1:(NSInteger)data1
                          data2:(NSInteger)data2;
+ (NSEvent *)mouseEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSUInteger)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(id)context
                    eventNumber:(NSInteger)number
                     clickCount:(NSInteger)clicks
                       pressure:(float)pressure;
+ (NSEvent *)keyEventWithType:(NSEventType)type
                        location:(NSPoint)location
                   modifierFlags:(NSUInteger)flags
                       timestamp:(NSTimeInterval)time
                    windowNumber:(NSInteger)window
                         context:(id)context
                      characters:(NSString *)characters
     charactersIgnoringModifiers:(NSString *)plain
                       isARepeat:(BOOL)repeats
                         keyCode:(unsigned short)code;
+ (NSPoint)mouseLocation;
+ (NSUInteger)modifierFlags;
+ (NSUInteger)pressedMouseButtons;
+ (id)addLocalMonitorForEventsMatchingMask:(NSUInteger)mask handler:(NSEvent * (^)(NSEvent *event))handler;
+ (void)removeMonitor:(id)monitor;
@end

// Commands that keys stand for. NSResponder does not have the methods, so the
// search for a responder goes on until one that does.
@protocol NSStandardKeyBindingResponding <NSObject>
@optional
- (void)insertNewline:(id)sender;
- (void)insertTab:(id)sender;
- (void)insertBacktab:(id)sender;
- (void)cancelOperation:(id)sender;
- (void)deleteBackward:(id)sender;
- (void)deleteForward:(id)sender;
- (void)deleteWordBackward:(id)sender;
- (void)deleteWordForward:(id)sender;
- (void)deleteToBeginningOfLine:(id)sender;
- (void)deleteToEndOfLine:(id)sender;
- (void)moveLeft:(id)sender;
- (void)moveRight:(id)sender;
- (void)moveUp:(id)sender;
- (void)moveDown:(id)sender;
- (void)moveWordLeft:(id)sender;
- (void)moveWordRight:(id)sender;
- (void)moveToLeftEndOfLine:(id)sender;
- (void)moveToRightEndOfLine:(id)sender;
- (void)moveToBeginningOfDocument:(id)sender;
- (void)moveToEndOfDocument:(id)sender;
- (void)moveLeftAndModifySelection:(id)sender;
- (void)moveRightAndModifySelection:(id)sender;
- (void)moveUpAndModifySelection:(id)sender;
- (void)moveDownAndModifySelection:(id)sender;
- (void)moveWordLeftAndModifySelection:(id)sender;
- (void)moveWordRightAndModifySelection:(id)sender;
- (void)moveToLeftEndOfLineAndModifySelection:(id)sender;
- (void)moveToRightEndOfLineAndModifySelection:(id)sender;
- (void)moveToBeginningOfDocumentAndModifySelection:(id)sender;
- (void)moveToEndOfDocumentAndModifySelection:(id)sender;
@end

EXPORT @interface NSResponder : NSObject
@property(weak) NSResponder *nextResponder;
@property(readonly) BOOL acceptsFirstResponder;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (BOOL)performKeyEquivalent:(NSEvent *)event;
- (void)noResponderFor:(SEL)selector;
- (BOOL)tryToPerform:(SEL)action with:(id)object;
- (void)doCommandBySelector:(SEL)selector;
- (void)interpretKeyEvents:(NSArray *)events;
- (void)insertText:(id)text;
- (void)mouseDown:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;
- (void)mouseMoved:(NSEvent *)event;
- (void)mouseDragged:(NSEvent *)event;
- (void)mouseEntered:(NSEvent *)event;
- (void)mouseExited:(NSEvent *)event;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)rightMouseDragged:(NSEvent *)event;
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseUp:(NSEvent *)event;
- (void)otherMouseDragged:(NSEvent *)event;
- (void)scrollWheel:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;
- (void)flagsChanged:(NSEvent *)event;
- (void)cursorUpdate:(NSEvent *)event;
@end

// ---- Screens, colors and menus ----

EXPORT @interface NSScreen : NSObject
+ (NSArray *)screens;
+ (NSScreen *)mainScreen;
@property(readonly) NSRect frame;
@property(readonly) NSRect visibleFrame;
@property(readonly) CGFloat backingScaleFactor;
@property(readonly) NSInteger maximumFramesPerSecond;
@property(readonly, copy) NSString *localizedName;
@property(readonly, copy) NSDictionary *deviceDescription;
- (NSRect)convertRectToBacking:(NSRect)rect;
@end

extern EXPORT NSString *const NSAppearanceNameAqua, *const NSAppearanceNameDarkAqua;
EXPORT @interface NSAppearance : NSObject <NSCoding>
@property(readonly, copy) NSString *name;
+ (NSAppearance *)appearanceNamed:(NSString *)name;
// The one that colors of the system follow, which is that of the view that draws.
+ (NSAppearance *)currentDrawingAppearance;
@end

EXPORT @interface NSColor : NSObject <NSCopying, NSCoding>
+ (NSColor *)colorWithSRGBRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (NSColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (NSColor *)clearColor;
+ (NSColor *)blackColor;
+ (NSColor *)whiteColor;
// Colors of the system, which change with the appearance.
+ (NSColor *)windowBackgroundColor;
+ (NSColor *)labelColor;
+ (NSColor *)textColor;
+ (NSColor *)textBackgroundColor;
+ (NSColor *)controlColor;
+ (NSColor *)controlTextColor;
+ (NSColor *)disabledControlTextColor;
+ (NSColor *)controlBackgroundColor;
@property(readonly) CGColorRef CGColor;
- (void)set;
- (void)setFill;
@property(readonly) CGFloat redComponent;
@property(readonly) CGFloat greenComponent;
@property(readonly) CGFloat blueComponent;
@property(readonly) CGFloat alphaComponent;
@end

// The desktop's own font. Only the size and whether it is bold count.
EXPORT @interface NSFont : NSObject <NSCopying, NSCoding>
@property(readonly, copy) NSString *fontName;
@property(readonly) CGFloat pointSize;
+ (CGFloat)systemFontSize;
+ (CGFloat)smallSystemFontSize;
+ (NSFont *)systemFontOfSize:(CGFloat)size;
+ (NSFont *)boldSystemFontOfSize:(CGFloat)size;
@end

// Pictures from PNG files. `name@2x.png` belongs to `name.png` and has twice its pixels.
EXPORT @interface NSImage : NSObject
@property NSSize size;
@property(readonly, getter=isValid) BOOL valid;
+ (NSImage *)imageNamed:(NSString *)name;
- (instancetype)initWithContentsOfFile:(NSString *)path;
- (instancetype)initWithData:(NSData *)data;
// An empty one, for representations.
- (instancetype)initWithSize:(NSSize)size;
@property(readonly, copy) NSArray *representations;
- (void)addRepresentation:(NSImageRep *)representation;
- (void)removeRepresentation:(NSImageRep *)representation;
- (void)drawInRect:(NSRect)rect;
@end

// A picture as a program has it in memory.
EXPORT @interface NSImageRep : NSObject
@property NSSize size;
@property NSInteger pixelsWide, pixelsHigh, bitsPerSample;
@property(getter=hasAlpha) BOOL alpha;
@property(copy) NSString *colorSpaceName;
@end
enum {
    NSBitmapFormatAlphaFirst = 1 << 0,
    NSBitmapFormatAlphaNonpremultiplied = 1 << 1,
};
extern EXPORT NSString *const NSDeviceRGBColorSpace, *const NSCalibratedRGBColorSpace, *const NSDeviceWhiteColorSpace, *const NSCalibratedWhiteColorSpace;
EXPORT @interface NSBitmapImageRep : NSImageRep
@property(readonly) unsigned char *bitmapData;
@property(readonly) NSUInteger bitmapFormat;
@property(readonly) NSInteger bitsPerPixel, bytesPerRow, bytesPerPlane, numberOfPlanes, samplesPerPixel;
@property(readonly, getter=isPlanar) BOOL planar;
// Gray or RGB, both maybe with alpha, in one plane with 8 bits for each sample. Nil for others.
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
                              pixelsWide:(NSInteger)width
                              pixelsHigh:(NSInteger)height
                           bitsPerSample:(NSInteger)bits
                         samplesPerPixel:(NSInteger)samples
                                hasAlpha:(BOOL)has_alpha
                                isPlanar:(BOOL)is_planar
                          colorSpaceName:(NSString *)space
                            bitmapFormat:(NSUInteger)format
                             bytesPerRow:(NSInteger)row
                            bitsPerPixel:(NSInteger)pixel;
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
                              pixelsWide:(NSInteger)width
                              pixelsHigh:(NSInteger)height
                           bitsPerSample:(NSInteger)bits
                         samplesPerPixel:(NSInteger)samples
                                hasAlpha:(BOOL)has_alpha
                                isPlanar:(BOOL)is_planar
                          colorSpaceName:(NSString *)space
                             bytesPerRow:(NSInteger)row
                            bitsPerPixel:(NSInteger)pixel;
@end

EXPORT @interface NSCursor : NSObject
@property(readonly) NSImage *image;
@property(readonly) NSPoint hotSpot; // from the top left corner
@property(class, readonly) NSCursor *currentCursor;
@property(class, readonly) NSCursor *arrowCursor, *IBeamCursor, *IBeamCursorForVerticalLayout, *crosshairCursor, *closedHandCursor,
    *openHandCursor, *pointingHandCursor, *operationNotAllowedCursor, *dragLinkCursor, *dragCopyCursor, *contextualMenuCursor,
    *resizeLeftCursor, *resizeRightCursor, *resizeLeftRightCursor, *resizeUpCursor, *resizeDownCursor, *resizeUpDownCursor;
- (instancetype)initWithImage:(NSImage *)image hotSpot:(NSPoint)point;
- (void)set;
- (void)push;
- (void)pop;
+ (void)pop;
// Each hide needs an unhide.
+ (void)hide;
+ (void)unhide;
+ (void)setHiddenUntilMouseMoves:(BOOL)hides;
@end

EXPORT void NSRectFill(NSRect rect);

// Menus are not shown yet, but their keys work.
EXPORT @interface NSMenu : NSObject <NSCoding>
@property(copy) NSString *title;
@property(readonly, copy) NSArray *itemArray;
@property(readonly) NSInteger numberOfItems;
@property(weak) NSMenu *supermenu;
@property BOOL autoenablesItems;
@property(weak) id delegate;
- (instancetype)initWithTitle:(NSString *)title;
- (void)addItem:(NSMenuItem *)item;
- (NSMenuItem *)addItemWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
- (void)insertItem:(NSMenuItem *)item atIndex:(NSInteger)index;
- (void)removeItem:(NSMenuItem *)item;
- (NSMenuItem *)itemAtIndex:(NSInteger)index;
- (void)setSubmenu:(NSMenu *)menu forItem:(NSMenuItem *)item;
- (BOOL)performKeyEquivalent:(NSEvent *)event;
@end
EXPORT @interface NSMenuItem : NSObject <NSCoding>
@property(copy) NSString *title;
@property SEL action;
@property(weak) id target;
@property(copy) NSString *keyEquivalent;
@property NSUInteger keyEquivalentModifierMask;
@property(retain) NSMenu *submenu;
@property(weak) NSMenu *menu;
@property NSInteger tag;
@property NSInteger state;
@property(getter=isEnabled) BOOL enabled;
@property(getter=isHidden) BOOL hidden;
@property(retain) id representedObject;
@property(readonly, getter=isSeparatorItem) BOOL separatorItem;
@property(readonly) BOOL hasSubmenu;
+ (NSMenuItem *)separatorItem;
- (instancetype)initWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key;
@end

// ---- Rectangles, which are Foundation's ----

extern EXPORT const NSPoint NSZeroPoint;
extern EXPORT const NSSize NSZeroSize;
extern EXPORT const NSRect NSZeroRect;
EXPORT BOOL NSPointInRect(NSPoint point, NSRect rect);

// ---- Views and windows ----

EXPORT @interface NSTrackingArea : NSObject
@property(readonly) NSRect rect;
@property(readonly) NSUInteger options;
@property(readonly, weak) id owner;
@property(readonly, copy) NSDictionary *userInfo;
- (instancetype)initWithRect:(NSRect)rect options:(NSUInteger)options owner:(id)owner userInfo:(NSDictionary *)info;
@end

// How our own classes read what nib files say about them. Nothing writes nib files.
EXPORT @interface NSView : NSResponder <NSCoding>
@property(nonatomic) NSRect frame;
@property(nonatomic) NSRect bounds;
@property(readonly, weak) NSWindow *window;
@property(readonly, weak) NSView *superview;
@property(readonly, copy) NSArray *subviews;
@property NSUInteger autoresizingMask;
@property BOOL autoresizesSubviews;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic) BOOL wantsLayer;
@property(nonatomic, retain) CALayer *layer;
@property NSInteger layerContentsRedrawPolicy, layerContentsPlacement;
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector;
@property(nonatomic) BOOL needsDisplay;
@property BOOL needsLayout;
@property BOOL wantsBestResolutionOpenGLSurface;
@property(copy) NSString *identifier;
@property NSInteger tag;
@property(nonatomic) CGFloat alphaValue;
@property(nonatomic, retain) NSAppearance *appearance;
@property(readonly) NSAppearance *effectiveAppearance;
@property(readonly, getter=isFlipped) BOOL flipped;
@property(readonly, getter=isOpaque) BOOL opaque;
@property(readonly) BOOL wantsUpdateLayer;
@property(readonly) BOOL mouseDownCanMoveWindow;
@property(readonly) NSRect visibleRect;
@property(readonly, copy) NSArray *trackingAreas;
- (instancetype)initWithFrame:(NSRect)frame;
- (void)setFrameSize:(NSSize)size;
- (void)setFrameOrigin:(NSPoint)origin;
- (void)addSubview:(NSView *)view;
- (void)removeFromSuperview;
- (void)resizeSubviewsWithOldSize:(NSSize)size;
- (void)resizeWithOldSuperviewSize:(NSSize)size;
- (void)viewWillMoveToWindow:(NSWindow *)window;
- (void)viewDidMoveToWindow;
- (void)viewWillMoveToSuperview:(NSView *)view;
- (void)viewDidMoveToSuperview;
- (void)viewDidChangeBackingProperties;
- (void)viewWillStartLiveResize;
- (void)viewDidEndLiveResize;
- (BOOL)isDescendantOf:(NSView *)view;
- (CALayer *)makeBackingLayer;
- (void)updateLayer;
- (void)layout;
- (void)display;
- (void)setNeedsDisplayInRect:(NSRect)rect;
- (void)drawRect:(NSRect)rect;
- (NSView *)hitTest:(NSPoint)point;
- (BOOL)acceptsFirstMouse:(NSEvent *)event;
- (NSPoint)convertPoint:(NSPoint)point fromView:(NSView *)view;
- (NSPoint)convertPoint:(NSPoint)point toView:(NSView *)view;
- (NSRect)convertRect:(NSRect)rect fromView:(NSView *)view;
- (NSRect)convertRect:(NSRect)rect toView:(NSView *)view;
- (NSSize)convertSizeToBacking:(NSSize)size;
- (NSRect)convertRectToBacking:(NSRect)rect;
- (NSPoint)convertPointToBacking:(NSPoint)point;
- (NSRect)convertRectFromBacking:(NSRect)rect;
- (void)addTrackingArea:(NSTrackingArea *)area;
- (void)removeTrackingArea:(NSTrackingArea *)area;
- (void)updateTrackingAreas;
// The pointer over parts of the view. A subclass adds them in resetCursorRects.
- (void)resetCursorRects;
- (void)discardCursorRects;
- (void)addCursorRect:(NSRect)rect cursor:(NSCursor *)cursor;
- (void)removeCursorRect:(NSRect)rect cursor:(NSCursor *)cursor;
@end

@protocol NSWindowDelegate <NSObject>
@optional
- (BOOL)windowShouldClose:(NSWindow *)window;
- (NSSize)windowWillResize:(NSWindow *)window toSize:(NSSize)size;
- (void)windowWillClose:(NSNotification *)notification;
- (void)windowDidResize:(NSNotification *)notification;
- (void)windowDidBecomeKey:(NSNotification *)notification;
- (void)windowDidResignKey:(NSNotification *)notification;
- (void)windowDidBecomeMain:(NSNotification *)notification;
- (void)windowDidResignMain:(NSNotification *)notification;
- (void)windowDidMiniaturize:(NSNotification *)notification;
- (void)windowDidDeminiaturize:(NSNotification *)notification;
- (void)windowDidChangeBackingProperties:(NSNotification *)notification;
- (void)windowDidEnterFullScreen:(NSNotification *)notification;
- (void)windowDidExitFullScreen:(NSNotification *)notification;
@end

EXPORT @interface NSWindow : NSResponder
- (instancetype)initWithContentRect:(NSRect)rect styleMask:(NSUInteger)style backing:(NSUInteger)backing defer:(BOOL)defers;
- (instancetype)initWithContentRect:(NSRect)rect
                          styleMask:(NSUInteger)style
                            backing:(NSUInteger)backing
                              defer:(BOOL)defers
                             screen:(NSScreen *)screen;
@property(nonatomic, copy) NSString *title;
@property(nonatomic) NSUInteger styleMask;
@property(nonatomic, retain) NSView *contentView;
@property(weak) id<NSWindowDelegate> delegate;
@property(readonly) NSRect frame;
@property(readonly) NSInteger windowNumber;
@property(readonly, getter=isVisible) BOOL visible;
@property(readonly, getter=isKeyWindow) BOOL keyWindow;
@property(readonly, getter=isMainWindow) BOOL mainWindow;
@property(readonly, getter=isMiniaturized) BOOL miniaturized;
@property(readonly, getter=isZoomed) BOOL zoomed;
@property(readonly) BOOL canBecomeKeyWindow;
@property(readonly) BOOL canBecomeMainWindow;
@property(readonly) CGFloat backingScaleFactor;
@property(readonly) NSScreen *screen;
@property(readonly) NSResponder *firstResponder;
@property(readonly) NSUInteger occlusionState;
@property(readonly) NSPoint mouseLocationOutsideOfEventStream;
@property(getter=isReleasedWhenClosed) BOOL releasedWhenClosed;
@property BOOL acceptsMouseMovedEvents;
@property BOOL ignoresMouseEvents;
@property(getter=isOpaque) BOOL opaque;
@property(nonatomic, copy) NSColor *backgroundColor;
@property(nonatomic, retain) NSAppearance *appearance;
@property(readonly) NSAppearance *effectiveAppearance;
@property BOOL hidesOnDeactivate;
@property BOOL hasShadow;
@property CGFloat alphaValue;
@property NSInteger level;
@property NSUInteger collectionBehavior;
@property NSInteger tabbingMode;
@property BOOL titlebarAppearsTransparent;
@property NSInteger titleVisibility;
@property(getter=isMovableByWindowBackground) BOOL movableByWindowBackground;
@property(getter=isRestorable) BOOL restorable;
@property NSSize contentMinSize;
@property NSSize contentMaxSize;
@property NSSize minSize;
@property NSSize maxSize;
@property NSSize contentAspectRatio;
+ (NSRect)contentRectForFrameRect:(NSRect)frame styleMask:(NSUInteger)style;
+ (NSRect)frameRectForContentRect:(NSRect)content styleMask:(NSUInteger)style;
- (NSRect)contentRectForFrameRect:(NSRect)frame;
- (NSRect)frameRectForContentRect:(NSRect)content;
- (void)setFrame:(NSRect)frame display:(BOOL)displays;
- (void)setFrame:(NSRect)frame display:(BOOL)displays animate:(BOOL)animates;
- (void)setFrameOrigin:(NSPoint)origin;
- (void)setFrameTopLeftPoint:(NSPoint)point;
- (void)setContentSize:(NSSize)size;
- (void)center;
- (void)makeKeyAndOrderFront:(id)sender;
- (void)makeKeyWindow;
- (void)makeMainWindow;
- (void)orderFront:(id)sender;
- (void)orderFrontRegardless;
- (void)orderOut:(id)sender;
- (void)close;
- (void)performClose:(id)sender;
- (void)miniaturize:(id)sender;
- (void)deminiaturize:(id)sender;
- (void)zoom:(id)sender;
- (void)toggleFullScreen:(id)sender;
- (BOOL)makeFirstResponder:(NSResponder *)responder;
- (void)sendEvent:(NSEvent *)event;
- (NSRect)convertRectToBacking:(NSRect)rect;
- (NSRect)convertRectFromBacking:(NSRect)rect;
- (NSRect)convertRectToScreen:(NSRect)rect;
- (NSRect)convertRectFromScreen:(NSRect)rect;
- (NSPoint)convertPointToScreen:(NSPoint)point;
- (NSPoint)convertPointFromScreen:(NSPoint)point;
@property(readonly) BOOL areCursorRectsEnabled;
- (void)enableCursorRects;
- (void)disableCursorRects;
- (void)discardCursorRects;
- (void)resetCursorRects;
- (void)invalidateCursorRectsForView:(NSView *)view;
+ (NSInteger)windowNumberAtPoint:(NSPoint)point belowWindowWithWindowNumber:(NSInteger)number;
- (void)display;
- (void)update;
@end

EXPORT @interface NSPanel : NSWindow
@property(getter=isFloatingPanel) BOOL floatingPanel;
@property BOOL becomesKeyOnlyIfNeeded;
@property BOOL worksWhenModal;
@end

// ---- Controls ----

typedef enum : NSUInteger {
    NSTextAlignmentLeft,
    NSTextAlignmentCenter,
    NSTextAlignmentRight,
    NSTextAlignmentNatural = 4,
} NSTextAlignment;
typedef enum : NSUInteger {
    NSNoImage,
    NSImageOnly,
    NSImageLeft,
    NSImageRight,
    NSImageBelow,
    NSImageAbove,
    NSImageOverlaps,
} NSCellImagePosition;
typedef enum : NSUInteger {
    NSImageScaleProportionallyDown,
    NSImageScaleAxesIndependently,
    NSImageScaleNone,
    NSImageScaleProportionallyUpOrDown,
} NSImageScaling;
typedef enum : NSUInteger {
    NSImageAlignCenter,
    NSImageAlignTop,
    NSImageAlignTopLeft,
    NSImageAlignTopRight,
    NSImageAlignLeft,
    NSImageAlignBottom,
    NSImageAlignBottomLeft,
    NSImageAlignBottomRight,
    NSImageAlignRight,
} NSImageAlignment;

// A cell has what a control shows, and draws it.
EXPORT @interface NSCell : NSObject <NSCoding>
@property(weak) NSView *controlView;
@property(copy) NSString *stringValue;
@property(retain) NSImage *image;
@property(retain) NSFont *font;
@property NSTextAlignment alignment;
@property(getter=isEnabled) BOOL enabled;
@property(getter=isHighlighted) BOOL highlighted;
@property NSInteger state;
@property NSInteger tag;
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view;
- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view;
@end
EXPORT @interface NSActionCell : NSCell
@property(weak) id target;
@property SEL action;
@end
EXPORT @interface NSTextFieldCell : NSActionCell
@end
EXPORT @interface NSImageCell : NSCell
@property NSImageScaling imageScaling;
@property NSImageAlignment imageAlignment;
@end
EXPORT @interface NSButtonCell : NSActionCell
@property(copy) NSString *title;
@property(copy) NSString *keyEquivalent;
@property(getter=isBordered) BOOL bordered;
@property NSUInteger bezelStyle;
@property(copy) NSColor *bezelColor;
@property NSCellImagePosition imagePosition;
@end

EXPORT @interface NSControl : NSView
@property(nonatomic, retain) NSCell *cell;
@property(weak) id target;
@property SEL action;
@property(getter=isEnabled) BOOL enabled;
@property(retain) NSFont *font;
@property NSTextAlignment alignment;
@property(copy) NSString *stringValue;
+ (Class)cellClass;
- (BOOL)sendAction:(SEL)action to:(id)target;
- (void)performClick:(id)sender;
@end
EXPORT @interface NSButton : NSControl
@property(copy) NSString *title;
@property(retain) NSImage *image;
@property(copy) NSString *keyEquivalent;
@property(getter=isBordered) BOOL bordered;
@property NSUInteger bezelStyle;
@property(copy) NSColor *bezelColor;
@property NSCellImagePosition imagePosition;
@property NSInteger state;
- (void)highlight:(BOOL)is_highlighted;
@end
EXPORT @interface NSImageView : NSControl
@property(retain) NSImage *image;
@property NSImageScaling imageScaling;
@property NSImageAlignment imageAlignment;
@end

typedef enum : NSUInteger { NSBoxPrimary, NSBoxSeparator = 2, NSBoxCustom = 4 } NSBoxType;
typedef enum : NSUInteger { NSNoBorder, NSLineBorder, NSBezelBorder, NSGrooveBorder } NSBorderType;
// Only custom boxes are drawn, without a title.
EXPORT @interface NSBox : NSView
@property(nonatomic) NSBoxType boxType;
@property(nonatomic) NSBorderType borderType;
@property(nonatomic) CGFloat borderWidth;
@property(nonatomic) CGFloat cornerRadius;
@property(nonatomic, copy) NSColor *fillColor;
@property(nonatomic, copy) NSColor *borderColor;
@property(nonatomic, getter=isTransparent) BOOL transparent;
@property(copy) NSString *title;
@property NSUInteger titlePosition;
@property(nonatomic, retain) NSView *contentView;
@end

// It keeps text for NSAlert's accessory view, and draws nothing.
// What input methods need. A view with these methods gets its text from interpretKeyEvents:.
@protocol NSTextInputClient
- (void)insertText:(id)text replacementRange:(NSRange)range;
- (void)doCommandBySelector:(SEL)selector;
- (void)setMarkedText:(id)text selectedRange:(NSRange)selection replacementRange:(NSRange)range;
- (void)unmarkText;
- (NSRange)selectedRange;
- (NSRange)markedRange;
- (BOOL)hasMarkedText;
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRange *)actual;
- (NSArray *)validAttributesForMarkedText;
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRange *)actual;
- (NSUInteger)characterIndexForPoint:(NSPoint)point;
@end
@class NSTextView;
@protocol NSTextViewDelegate <NSObject>
@optional
- (BOOL)textShouldBeginEditing:(NSTextView *)view;
- (void)textDidBeginEditing:(NSNotification *)notification;
- (void)textDidChange:(NSNotification *)notification;
- (void)textDidEndEditing:(NSNotification *)notification;
- (BOOL)textView:(NSTextView *)view shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)text;
- (NSRange)textView:(NSTextView *)view willChangeSelectionFromCharacterRange:(NSRange)old toCharacterRange:(NSRange)new;
- (void)textViewDidChangeSelection:(NSNotification *)notification;
- (BOOL)textView:(NSTextView *)view doCommandBySelector:(SEL)selector;
@end
extern EXPORT NSString *const NSTextDidBeginEditingNotification, *const NSTextDidChangeNotification, *const NSTextDidEndEditingNotification,
    *const NSTextViewDidChangeSelectionNotification;
EXPORT @interface NSTextView : NSView <NSTextInputClient>
@property(readonly) NSMutableAttributedString *textStorage;
@property(copy) NSString *string;
@property(weak) id<NSTextViewDelegate> delegate;
@property(getter=isEditable) BOOL editable;
@property(getter=isSelectable) BOOL selectable;
@property(getter=isFieldEditor) BOOL fieldEditor;
@property BOOL drawsBackground;
@property NSRange selectedRange;
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)text;
- (void)didChangeText;
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)text;
- (void)selectAll:(id)sender;
- (void)copy:(id)sender;
- (void)cut:(id)sender;
- (void)paste:(id)sender;
- (void)delete:(id)sender;
@end

// The general one is the desktop's clipboard, which gets and gives only text.
extern EXPORT NSString *const NSPasteboardTypeString, *const NSStringPboardType, *const NSPasteboardNameGeneral, *const NSGeneralPboard;
EXPORT @interface NSPasteboard : NSObject
+ (NSPasteboard *)generalPasteboard;
+ (NSPasteboard *)pasteboardWithName:(NSString *)name;
@property(readonly) NSString *name;
@property(readonly) NSInteger changeCount;
@property(readonly, copy) NSArray *types;
- (NSInteger)clearContents;
- (NSInteger)declareTypes:(NSArray *)types owner:(id)owner;
- (NSInteger)addTypes:(NSArray *)types owner:(id)owner;
- (NSString *)availableTypeFromArray:(NSArray *)types;
- (BOOL)setString:(NSString *)string forType:(NSString *)type;
- (NSString *)stringForType:(NSString *)type;
- (BOOL)setData:(NSData *)data forType:(NSString *)type;
- (NSData *)dataForType:(NSString *)type;
- (BOOL)writeObjects:(NSArray *)objects;
@end

enum { NSAlertFirstButtonReturn = 1000 };
EXPORT @interface NSAlert : NSObject
@property(copy) NSString *messageText;
@property(copy) NSString *informativeText;
@property(retain) NSView *accessoryView;
@property NSUInteger alertStyle;
@property(readonly, copy) NSArray *buttons;
- (NSButton *)addButtonWithTitle:(NSString *)title;
- (NSInteger)runModal;
@end

// ---- Nib files ----

@interface NSObject (NSNibAwaking)
- (void)awakeFromNib;
@end
@interface NSBundle (NSNibLoading)
- (BOOL)loadNibNamed:(NSString *)name owner:(id)owner topLevelObjects:(NSArray **)objects;
@end

// ---- The application ----

@protocol NSApplicationDelegate <NSObject>
@optional
- (void)applicationWillFinishLaunching:(NSNotification *)notification;
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (void)applicationDidBecomeActive:(NSNotification *)notification;
- (void)applicationDidResignActive:(NSNotification *)notification;
- (void)applicationWillTerminate:(NSNotification *)notification;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)application;
- (NSUInteger)applicationShouldTerminate:(NSApplication *)application;
@end

EXPORT @interface NSApplication : NSResponder
+ (NSApplication *)sharedApplication;
@property(weak) id<NSApplicationDelegate> delegate;
@property(readonly, getter=isRunning) BOOL running;
@property(readonly, getter=isActive) BOOL active;
@property(readonly, getter=isHidden) BOOL hidden;
@property(readonly) NSEvent *currentEvent;
@property(readonly, copy) NSArray *windows;
@property(readonly) NSWindow *keyWindow;
@property(readonly) NSWindow *mainWindow;
@property(retain) NSMenu *mainMenu;
@property(retain) NSMenu *windowsMenu;
@property(retain) NSMenu *servicesMenu;
@property(retain) NSMenu *helpMenu;
@property(retain) NSImage *applicationIconImage;
@property(readonly) NSInteger activationPolicy;
@property NSUInteger presentationOptions;
- (BOOL)setActivationPolicy:(NSInteger)policy;
- (void)finishLaunching;
- (void)run;
- (void)stop:(id)sender;
- (void)terminate:(id)sender;
- (void)replyToApplicationShouldTerminate:(BOOL)terminates;
- (void)activateIgnoringOtherApps:(BOOL)ignores;
- (void)activate;
- (void)hide:(id)sender;
- (void)unhide:(id)sender;
- (void)hideOtherApplications:(id)sender;
- (void)unhideAllApplications:(id)sender;
- (NSEvent *)nextEventMatchingMask:(NSUInteger)mask untilDate:(NSDate *)limit inMode:(NSString *)mode dequeue:(BOOL)removes;
- (void)postEvent:(NSEvent *)event atStart:(BOOL)first;
- (void)discardEventsMatchingMask:(NSUInteger)mask beforeEvent:(NSEvent *)event;
- (void)sendEvent:(NSEvent *)event;
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender;
- (id)targetForAction:(SEL)action to:(id)target from:(id)sender;
- (NSWindow *)windowWithWindowNumber:(NSInteger)number;
- (void)updateWindows;
@end

EXPORT extern NSApplication *NSApp;
EXPORT extern const double NSAppKitVersionNumber;
EXPORT int NSApplicationMain(int count, const char *arguments[]);
EXPORT BOOL NSApplicationLoad(void);
EXPORT void NSBeep(void);
