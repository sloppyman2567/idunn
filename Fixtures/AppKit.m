// Idunn's AppKit: a program with one window that draws with Metal, gets events,
// changes its size and closes. The argument is triangle/AAPLShaders from the
// tests in External/indium. Returns 42, 77 if there is no software Vulkan
// driver, or 1 after printing the line of the check that failed.
//
// With a second argument it stays open and prints its events, to try it by hand.
#include "../Source/Frameworks/AppKit/AppKit.h"

int printf(const char *pattern, ...);
void exit(int code);

#define CHECK(...)                                                                                                     \
    do {                                                                                                               \
        if (!(__VA_ARGS__)) {                                                                                          \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                                           \
            exit(1);                                                                                                   \
        }                                                                                                              \
    } while (0)

enum { WIDTH = 320, HEIGHT = 200, FRAMES = 5 };

static BOOL stays_open;
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLRenderPipelineState> pipeline;

@interface Canvas : NSView <NSStandardKeyBindingResponding> {
    @public
    NSMutableString *typed;
    NSPoint pressed, released;
    int presses, lines, entered;
    NSCursor *cursor; // over its top half
    NSView *heir;     // gets the keys instead
}
@end
@interface WKWebView : NSView
@end
@interface NSImage ()
- (IdunnCanvas *)idunnCanvas;
@end
@implementation Canvas
- (BOOL)becomeFirstResponder {
    if (heir) [self.window makeFirstResponder:heir];
    return YES;
}
- (void)resetCursorRects {
    CGSize size = self.bounds.size;
    [self addCursorRect:CGRectMake(0, size.height / 2, size.width, size.height / 2) cursor:cursor];
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) typed = [NSMutableString string];
    return self;
}
- (BOOL)acceptsFirstResponder {
    return !heir;
}
- (CALayer *)makeBackingLayer {
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.device = device;
    return layer;
}
- (void)note:(NSEvent *)event {
    if (!stays_open) return;
    BOOL is_key = event.type == NSEventTypeKeyDown || event.type == NSEventTypeKeyUp;
    printf("event %lu at %g,%g button %ld clicks %ld scroll %g,%g key %d '%s' flags %lx\n", event.type, event.locationInWindow.x,
           event.locationInWindow.y, event.buttonNumber, event.clickCount, event.scrollingDeltaX, event.scrollingDeltaY, event.keyCode,
           is_key ? event.characters.UTF8String : "", event.modifierFlags);
}
- (void)mouseDown:(NSEvent *)event {
    [self note:event];
    pressed = [self convertPoint:event.locationInWindow fromView:nil];
    presses++;
}
- (void)mouseUp:(NSEvent *)event {
    [self note:event];
    released = event.locationInWindow;
}
- (void)mouseEntered:(NSEvent *)event {
    entered++;
}
- (void)mouseDragged:(NSEvent *)event {
    [self note:event];
}
- (void)rightMouseDown:(NSEvent *)event {
    [self note:event];
}
- (void)scrollWheel:(NSEvent *)event {
    [self note:event];
}
- (void)flagsChanged:(NSEvent *)event {
    [self note:event];
}
- (void)keyDown:(NSEvent *)event {
    [self note:event];
    [self interpretKeyEvents:@[event]];
}
- (void)insertText:(id)text {
    [typed appendString:text];
}
- (void)insertNewline:(id)sender {
    lines++;
}
@end

@interface Writer : NSTextView <NSTextViewDelegate> {
    @public
    int changes, selections;
}
@end
@implementation Writer
- (void)textDidChange:(NSNotification *)notification {
    changes++;
}
- (void)textViewDidChangeSelection:(NSNotification *)notification {
    selections++;
}
@end

// Changes its display link from inside of its call. Only the run loop keeps the link.
@interface Beat : NSObject {
    @public
    __weak CADisplayLink *link;
    int calls;
    double duration;
}
@end
@implementation Beat
- (void)step:(CADisplayLink *)sender {
    if (calls++) {
        [sender invalidate];
    } else {
        sender.preferredFramesPerSecond = 30;
        sender.paused = YES;
        [self performSelector:@selector(goOn) withObject:nil afterDelay:0.01];
    }
    duration += sender.duration;
}
- (void)goOn {
    link.paused = NO;
}
@end

@interface Program : NSObject <NSApplicationDelegate, NSWindowDelegate> {
    Beat *beat;
    NSWindow *window;
    Canvas *canvas;
    int frames, shown, step, commands, resized, questions;
    BOOL will_launch, is_key, is_closed;
}
@end
@implementation Program
- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    will_launch = YES;
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    CHECK(will_launch && notification.object == NSApp && NSApp.running);
    CHECK(NSAppKitVersionNumber == 2487);
    CHECK([NSScreen mainScreen].frame.size.width >= 1 && [NSScreen mainScreen].backingScaleFactor >= 1);
    NSUInteger style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    window = [[NSWindow alloc] initWithContentRect:CGRectMake(0, 0, WIDTH, HEIGHT) styleMask:style backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = @"Idunn";
    window.delegate = self;
    canvas = [[Canvas alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
    canvas.wantsLayer = YES;
    window.contentView = canvas;
    CHECK(canvas.window == window && canvas.frame.size.width == WIDTH && canvas.layer.bounds.size.height == HEIGHT);
    CHECK([window makeFirstResponder:canvas] && window.firstResponder == canvas);
    [window makeKeyAndOrderFront:nil];
    CHECK(is_key && window.visible && NSApp.keyWindow == window && [NSApp.windows containsObject:window]);
    beat = [Beat new];
    @autoreleasepool {
        CADisplayLink *link = [canvas displayLinkWithTarget:beat selector:@selector(step:)];
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        beat->link = link;
    }
    [[canvas displayLinkWithTarget:self selector:@selector(draw:)] addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}
- (void)windowDidBecomeKey:(NSNotification *)notification {
    is_key = YES;
}
- (void)windowDidResize:(NSNotification *)notification {
    resized++;
    if (stays_open) printf("size %g,%g\n", canvas.frame.size.width, canvas.frame.size.height);
}

// A triangle with the first corner red, on blue.
- (void)draw:(NSTimer *)timer {
    static const struct {
        float x, y, unused[2], color[4];
    } corners[] = {{250, -250, {0, 0}, {1, 0, 0, 1}}, {-250, -250, {0, 0}, {0, 1, 0, 1}}, {0, 250, {0, 0}, {0, 0, 1, 1}}};
    CAMetalLayer *layer = (CAMetalLayer *)canvas.layer;
    CGSize size = layer.drawableSize;
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    // The window was not drawn for a second, which can happen without a screen.
    if (!drawable && layer.displaySyncEnabled) return;
    CHECK(drawable && drawable.texture.width == (NSUInteger)size.width && drawable.texture.height == (NSUInteger)size.height);
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = (MTLClearColor){0, 0, 0.5, 1};
    id<MTLCommandBuffer> commandBuffer = [queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
    unsigned viewport[2] = {640, 640};
    [encoder setRenderPipelineState:pipeline];
    [encoder setVertexBytes:corners length:sizeof corners atIndex:0];
    [encoder setVertexBytes:viewport length:sizeof viewport atIndex:1];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    [drawable addPresentedHandler:^(id<MTLDrawable> presented) {
        [self performSelectorOnMainThread:@selector(countPicture) withObject:nil waitUntilDone:NO];
    }];
    [commandBuffer presentDrawable:drawable];
    [commandBuffer commit];
    if (++frames % FRAMES == 0 && !stays_open) [self next];
}
- (void)countPicture {
    shown++;
}

- (void)post:(NSEventType)type at:(NSPoint)point {
    [NSApp postEvent:[NSEvent mouseEventWithType:type
                                        location:point
                                   modifierFlags:0
                                       timestamp:0
                                    windowNumber:window.windowNumber
                                         context:nil
                                     eventNumber:0
                                      clickCount:1
                                        pressure:1]
             atStart:NO];
}
- (void)type:(NSString *)text flags:(NSUInteger)flags {
    [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:CGPointMake(0, 0)
                                 modifierFlags:flags
                                     timestamp:0
                                  windowNumber:window.windowNumber
                                       context:nil
                                    characters:text
                   charactersIgnoringModifiers:text
                                     isARepeat:NO
                                       keyCode:0]
             atStart:NO];
}
- (void)move:(NSPoint)point {
    [window sendEvent:[NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                         location:point
                                    modifierFlags:0
                                        timestamp:0
                                     windowNumber:window.windowNumber
                                          context:nil
                                      eventNumber:0
                                       clickCount:0
                                         pressure:0]];
}
- (void)checkCursors {
    NSBitmapImageRep *bitmap = [NSBitmapImageRep alloc];
    bitmap = [bitmap initWithBitmapDataPlanes:NULL
                                   pixelsWide:4
                                   pixelsHigh:2
                                bitsPerSample:8
                              samplesPerPixel:4
                                     hasAlpha:YES
                                     isPlanar:NO
                               colorSpaceName:NSDeviceRGBColorSpace
                                 bitmapFormat:NSBitmapFormatAlphaNonpremultiplied
                                  bytesPerRow:20
                                 bitsPerPixel:32];
    CHECK(bitmap.bitmapData && bitmap.size.width == 4 && bitmap.bytesPerRow == 20 && bitmap.hasAlpha);
    const unsigned char red[4] = {200, 0, 40, 128};
    for (int i = 0; i < 4; i++) bitmap.bitmapData[20 + 4 + i] = red[i];
    NSImage *image = [[NSImage alloc] initWithSize:bitmap.size];
    [image addRepresentation:bitmap];
    CHECK(image.representations.count == 1);
    const unsigned char *pixels = image.idunnCanvas.pixels.bytes;
    CHECK(pixels[20] == 20 && pixels[21] == 0 && pixels[22] == 100 && pixels[23] == 128 && !pixels[3] && !pixels[27]);
    CHECK(![[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                   pixelsWide:4
                                                   pixelsHigh:2
                                                bitsPerSample:8
                                              samplesPerPixel:4
                                                     hasAlpha:YES
                                                     isPlanar:NO
                                               colorSpaceName:NSDeviceRGBColorSpace
                                                  bytesPerRow:15
                                                 bitsPerPixel:32]);

    NSCursor *own = [[NSCursor alloc] initWithImage:image hotSpot:CGPointMake(1, 1)];
    CHECK(own.image == image && own.hotSpot.x == 1 && [NSCursor currentCursor] == [NSCursor arrowCursor]);
    canvas->cursor = own;
    [window invalidateCursorRectsForView:canvas];
    [self move:CGPointMake(20, HEIGHT - 10)];
    CHECK([NSCursor currentCursor] == own);
    [[NSCursor pointingHandCursor] push];
    CHECK([NSCursor currentCursor] == [NSCursor pointingHandCursor]);
    [NSCursor pop];
    CHECK([NSCursor currentCursor] == own);
    canvas->cursor = [NSCursor IBeamCursor];
    [window resetCursorRects];
    [self move:CGPointMake(30, HEIGHT - 10)];
    CHECK([NSCursor currentCursor] == [NSCursor IBeamCursor]);
    [self move:CGPointMake(20, 10)];
    CHECK([NSCursor currentCursor] == [NSCursor arrowCursor]);
    // One that the program sets stays.
    [own set];
    [self move:CGPointMake(21, 10)];
    CHECK([NSCursor currentCursor] == own);
    [NSCursor hide];
    [NSCursor unhide];
}
- (void)press:(NSString *)characters flags:(NSUInteger)flags {
    [NSApp sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:CGPointMake(0, 0)
                                 modifierFlags:flags
                                     timestamp:0
                                  windowNumber:window.windowNumber
                                       context:nil
                                    characters:characters
                   charactersIgnoringModifiers:characters
                                     isARepeat:NO
                                       keyCode:0]];
}
- (void)checkText {
    enum { SHIFT = NSEventModifierFlagShift, OPTION = NSEventModifierFlagOption, COMMAND = NSEventModifierFlagCommand };
    NSString *left = @"\uf702", *delete = @"\x7f";
    Writer *writer = [[Writer alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
    writer.delegate = writer;
    [canvas addSubview:writer];
    // The canvas passes the keys on while it gets them, and does not accept them itself, as the view of Roblox.
    CHECK([window makeFirstResponder:nil] && window.firstResponder == window);
    canvas->heir = writer;
    CHECK([window makeFirstResponder:canvas] && window.firstResponder == writer);
    canvas->heir = nil;
    [self press:@"one" flags:0];
    [self press:@" two" flags:0];
    CHECK([writer.string isEqualToString:@"one two"] && writer->changes == 2 && writer->selections == 2 && writer.selectedRange.location == 7);
    [self press:left flags:OPTION];
    CHECK(writer.selectedRange.location == 4);
    [self press:left flags:SHIFT];
    [self press:left flags:SHIFT];
    CHECK(NSEqualRanges(writer.selectedRange, NSMakeRange(2, 2)));
    [self press:delete flags:0];
    CHECK([writer.string isEqualToString:@"ontwo"] && writer.selectedRange.location == 2);
    // An accent goes with its letter, and both halves of an emoji.
    writer.string = @"e\u0301\U0001f600";
    [self press:delete flags:0];
    CHECK(writer.string.length == 2);
    [self press:delete flags:0];
    CHECK(!writer.string.length);
    [self press:delete flags:0];

    // What an input method does.
    NSRange none = NSMakeRange(NSNotFound, 0);
    [writer insertText:@"a" replacementRange:none];
    CHECK(!writer.hasMarkedText && writer.markedRange.location == NSNotFound);
    [writer setMarkedText:@"ni" selectedRange:NSMakeRange(2, 0) replacementRange:none];
    [writer setMarkedText:@"nih" selectedRange:NSMakeRange(3, 0) replacementRange:none];
    CHECK(writer.hasMarkedText && NSEqualRanges(writer.markedRange, NSMakeRange(1, 3)) && [writer.string isEqualToString:@"anih"]);
    [writer insertText:@"\u4f60" replacementRange:none];
    CHECK(!writer.hasMarkedText && [writer.string isEqualToString:@"a\u4f60"]);

    NSPasteboard *board = [NSPasteboard generalPasteboard];
    NSInteger count = board.changeCount;
    [self press:@"a" flags:COMMAND];
    [self press:@"c" flags:NSEventModifierFlagControl];
    CHECK(board.changeCount > count && [[board stringForType:NSStringPboardType] isEqualToString:@"a\u4f60"]);
    [self press:left flags:0];
    [self press:@"v" flags:COMMAND];
    CHECK([writer.string isEqualToString:@"a\u4f60a\u4f60"] && writer.selectedRange.location == 2);
    [board clearContents];
    CHECK(![board stringForType:NSPasteboardTypeString].length);
    writer.editable = NO;
    [self press:@"x" flags:0];
    CHECK(writer.string.length == 4);
    [writer removeFromSuperview];
    CHECK([window makeFirstResponder:canvas]);

    WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
    CHECK([[web valueForKey:@"userAgent"] hasPrefix:@"Mozilla/5.0 (Macintosh;"]);
}
- (void)menuCommand:(id)sender {
    commands++;
}
- (void)next {
    switch (step++) {
    case 0:
        CHECK(shown > 0);
        NSPoint inside = [window convertPointToScreen:CGPointMake(20, 30)];
        CHECK([NSWindow windowNumberAtPoint:inside belowWindowWithWindowNumber:0] == window.windowNumber);
        CHECK(![NSWindow windowNumberAtPoint:inside belowWindowWithWindowNumber:window.windowNumber]);
        CHECK(NSPointInRect(inside, window.frame) && NSPointInRect(CGPointMake(0, 0), CGRectMake(0, 0, 1, 1)));
        CHECK(!NSPointInRect(CGPointMake(1, 0), CGRectMake(0, 0, 1, 1)) && !NSPointInRect(NSZeroRect.origin, NSZeroRect));
        CHECK(![NSWindow windowNumberAtPoint:CGPointMake(-9000, 0) belowWindowWithWindowNumber:0]);
        CHECK(beat->calls == 2 && beat->duration > 0 && !beat->link);
        // Enough of waiting for the screen, which may be slow or none.
        ((CAMetalLayer *)canvas.layer).displaySyncEnabled = NO;
        [self post:NSEventTypeLeftMouseDown at:CGPointMake(20, 30)];
        // The view that got the press also gets the release outside of it.
        [self post:NSEventTypeLeftMouseUp at:CGPointMake(-5, 900)];
        [self type:@"h" flags:0];
        [self type:@"i" flags:0];
        [self type:@"\r" flags:0];
        [self type:@"k" flags:NSEventModifierFlagCommand];
        break;
    case 1:
        [self checkCursors];
        [self checkText];
        CHECK(canvas->presses == 1 && canvas->pressed.x == 20 && canvas->pressed.y == 30);
        CHECK(canvas->released.x == -5 && canvas->released.y == 900);
        CHECK([canvas->typed isEqualToString:@"hi"] && canvas->lines == 1 && commands == 1);
        resized = 0;
        [window setContentSize:CGSizeMake(400, 240)];
        break;
    case 2:
        CHECK(resized && canvas.frame.size.width == 400 && canvas.frame.size.height == 240);
        CHECK(((CAMetalLayer *)canvas.layer).drawableSize.width == 400);
        [window performClose:nil];
        CHECK(questions == 1 && window.visible && !is_closed);
        [window performClose:nil];
        break;
    default: CHECK(!"the program ends after its last window");
    }
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    return stays_open || ++questions == 2;
}
- (void)windowWillClose:(NSNotification *)notification {
    is_closed = YES;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)application {
    return YES;
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    CHECK(is_closed && !window.visible && !NSApp.windows.count);
    // Nearly every picture was shown by now, and none twice.
    CHECK(shown <= frames && shown >= frames - 3);
    exit(42);
}
@end

int main(int count, const char **arguments) {
    @autoreleasepool {
        if (count < 2) return 2;
        stays_open = count > 2;
        device = MTLCreateSystemDefaultDevice();
        // The computer's own card is not for tests.
        if (!device || ![device.name hasPrefix:@"llvmpipe"]) return 77;
        queue = [device newCommandQueue];
        id<MTLLibrary> library = [device newLibraryWithFile:[NSString stringWithUTF8String:arguments[1]] error:NULL];
        MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
        descriptor.vertexFunction = [library newFunctionWithName:@"vertexShader"];
        descriptor.fragmentFunction = [library newFunctionWithName:@"fragmentShader"];
        descriptor.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:NULL];
        CHECK(pipeline);

        NSApplication *application = [NSApplication sharedApplication];
        Program *program = [Program new];
        application.delegate = program;
        [application setActivationPolicy:0];
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        [menu addItemWithTitle:@"Command" action:@selector(menuCommand:) keyEquivalent:@"k"];
        application.mainMenu = menu;
        [application run];
    }
    return 3;
}
