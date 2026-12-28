// Nib files with a keyed archive.
//
// The order of the steps, and what happens to outlets and actions, is from "Nib Files" in Apple's
// Resource Programming Guide. No page describes the archive. Its keys are those that the files of
// programs have, and viraptor/ibtool, which writes such files, explains them.
#include "Host.h"

double strtod(const char *text, char **end);

BOOL appkit_numbers(NSString *text, CGFloat *numbers, int count) {
    const char *next = [text isKindOfClass:[NSString class]] ? text.UTF8String : NULL;
    CGFloat found[4];
    if (!next || count > 4) return NO;
    for (int i = 0; i < count; i++) {
        while (*next == '{' || *next == '}' || *next == ',' || *next == ' ') next++;
        char *end;
        found[i] = strtod(next, &end);
        if (end == next || __builtin_isnan(found[i]) || __builtin_isinf(found[i])) return NO;
        next = end;
    }
    for (int i = 0; i < count; i++) numbers[i] = found[i];
    return YES;
}

// ---- What is being loaded ----

// Stands for an object that is not there: an owner that is nil, or a class that nobody has.
@interface IdunnNoObject : NSObject <NSCoding>
@end
@implementation IdunnNoObject
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [super init];
}
- (void)encodeWithCoder:(NSCoder *)coder {
}
@end
static id real(id object) { return [object isKindOfClass:[IdunnNoObject class]] ? nil : object; }

@interface IdunnNibLoad : NSObject <NSKeyedUnarchiverDelegate> {
    @package
    NSString *name;
    id owner;
    BOOL has_owner;
    NSMutableSet *reported;
}
@end
// Files are loaded on the main thread. An object can load another file while it is created.
static IdunnNibLoad *current;

@implementation IdunnNibLoad
- (void)reportMissing:(NSString *)class {
    if (!class || [reported containsObject:class]) return;
    [reported addObject:class];
    NSLog(@"the nib file %@ uses the class %@, which is not there", name, class);
}
// The nearest class above it that is there does some of its work.
- (Class)unarchiver:(NSKeyedUnarchiver *)unarchiver cannotDecodeObjectOfClassName:(NSString *)class originalClasses:(NSArray *)classes {
    [self reportMissing:class];
    for (NSString *other in classes) {
        Class found = NSClassFromString(other);
        if (found && found != [NSObject class] && [found instancesRespondToSelector:@selector(initWithCoder:)]) return found;
    }
    return [IdunnNoObject class];
}
@end

// ---- Objects that are something else in the file ----

// These read one entry each, and give the real object in their place.
@interface IdunnNibCustomObject : NSObject
@end
@implementation IdunnNibCustomObject
- (id)initWithCoder:(NSCoder *)coder {
    // The owner is the first one that is read.
    if (!current->has_owner) {
        current->has_owner = YES;
        return current->owner ? current->owner : (id)[IdunnNoObject new];
    }
    NSString *name = [coder decodeObjectForKey:@"NSClassName"];
    Class class = NSClassFromString(name);
    if ([class isSubclassOfClass:[NSApplication class]]) return (id)[NSApplication sharedApplication];
    id object = [class new];
    if (object) return object;
    if (![name isEqualToString:@"FirstResponder"]) [current reportMissing:name];
    return (id)[IdunnNoObject new];
}
@end

@interface IdunnNibCustomView : NSObject
@end
@implementation IdunnNibCustomView
- (id)initWithCoder:(NSCoder *)coder {
    NSString *name = [coder decodeObjectForKey:@"NSClassName"];
    Class class = NSClassFromString(name);
    if (![class isSubclassOfClass:[NSView class]]) {
        [current reportMissing:name];
        class = [NSView class];
    }
    // Such a view gets no coder, but what it contains and how it behaves is in the file.
    NSView *read = [[NSView alloc] initWithCoder:coder];
    NSView *view = [[class alloc] initWithFrame:read.frame];
    view.autoresizingMask = read.autoresizingMask;
    view.autoresizesSubviews = read.autoresizesSubviews;
    view.hidden = read.hidden;
    if (read.identifier) view.identifier = read.identifier;
    if (read.appearance) view.appearance = read.appearance;
    if (read.wantsLayer) view.wantsLayer = YES;
    for (NSView *child in read.subviews) [view addSubview:child];
    return (id)view;
}
@end

// A standard object for which the program has a class of its own.
@interface IdunnNibClassSwapper : NSObject
@end
@implementation IdunnNibClassSwapper
- (id)initWithCoder:(NSCoder *)coder {
    NSString *name = [coder decodeObjectForKey:@"NSClassName"];
    Class class = NSClassFromString(name);
    if (!class) {
        [current reportMissing:name];
        class = NSClassFromString([coder decodeObjectForKey:@"NSOriginalClassName"]);
    }
    if (![class instancesRespondToSelector:@selector(initWithCoder:)]) return (id)[IdunnNoObject new];
    return [[class alloc] initWithCoder:coder];
}
@end

// Pictures and sounds by name.
@interface IdunnNibCustomResource : NSObject
@end
@implementation IdunnNibCustomResource
- (id)initWithCoder:(NSCoder *)coder {
    if (![[coder decodeObjectForKey:@"NSClassName"] isEqual:@"NSImage"]) return nil;
    return (id)[NSImage imageNamed:[coder decodeObjectForKey:@"NSResourceName"]];
}
@end

@interface IdunnNibWindow : NSObject
@end
@implementation IdunnNibWindow
- (id)initWithCoder:(NSCoder *)coder {
    enum { IS_KEPT_WHEN_CLOSED = 0x40000000, HIDES_ON_DEACTIVATE = 1u << 31 };
    CGFloat rect[4] = {0, 0, 100, 100}, size[2];
    appkit_numbers([coder decodeObjectForKey:@"NSWindowRect"], rect, 4);
    unsigned flags = (unsigned)[coder decodeInt64ForKey:@"NSWTFlags"];
    NSString *name = [coder decodeObjectForKey:@"NSWindowClass"];
    Class class = NSClassFromString(name);
    if (![class isSubclassOfClass:[NSWindow class]]) {
        [current reportMissing:name];
        class = [NSWindow class];
    }
    NSWindow *window = [[class alloc] initWithContentRect:CGRectMake(rect[0], rect[1], rect[2], rect[3])
                                                styleMask:(NSUInteger)[coder decodeInt64ForKey:@"NSWindowStyleMask"]
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
    if (!window) return (id)[IdunnNoObject new];
    NSString *title = [coder decodeObjectForKey:@"NSWindowTitle"];
    if (title) window.title = title;
    window.hidesOnDeactivate = (flags & HIDES_ON_DEACTIVATE) != 0;
    window.releasedWhenClosed = !(flags & IS_KEPT_WHEN_CLOSED);
    // The one that closing gives up. Who loads the file only gets its own references.
    if (window.releasedWhenClosed) (void)(__bridge_retained void *)window;
    window.titlebarAppearsTransparent = [coder decodeBoolForKey:@"NSTitlebarAppearsTransparent"];
    window.titleVisibility = [coder decodeIntegerForKey:@"NSWindowTitleVisibility"];
    window.restorable = [coder decodeBoolForKey:@"NSWindowIsRestorable"];
    if (appkit_numbers([coder decodeObjectForKey:@"NSMinSize"], size, 2)) window.minSize = CGSizeMake(size[0], size[1]);
    if (appkit_numbers([coder decodeObjectForKey:@"NSMaxSize"], size, 2)) window.maxSize = CGSizeMake(size[0], size[1]);
    NSView *view = real([coder decodeObjectForKey:@"NSWindowView"]);
    if (view) window.contentView = view;
    return (id)window;
}
@end

// ---- Connections ----

@interface IdunnNibConnector : NSObject {
    @package
    id source, destination;
    NSString *label;
}
- (void)connect;
@end
@implementation IdunnNibConnector
- (id)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        source = real([coder decodeObjectForKey:@"NSSource"]);
        destination = real([coder decodeObjectForKey:@"NSDestination"]);
        label = [coder decodeObjectForKey:@"NSLabel"];
    }
    return self;
}
- (void)connect {
}
@end
@interface IdunnNibOutletConnector : IdunnNibConnector
@end
@implementation IdunnNibOutletConnector
- (void)connect {
    if (!source || !destination || !label) return;
    @try {
        [source setValue:destination forKey:label];
    } @catch (NSException *exception) {
        if (![exception.name isEqualToString:NSUndefinedKeyException]) @throw;
        NSLog(@"%@ has no outlet %@ for the nib file %@", [source class], label, current->name);
    }
}
@end
@interface IdunnNibControlConnector : IdunnNibConnector
@end
@implementation IdunnNibControlConnector
- (void)connect {
    SEL action = NSSelectorFromString(label);
    if (![source respondsToSelector:@selector(setAction:)] || (destination && ![destination respondsToSelector:action])) return;
    [source setTarget:destination];
    [source setAction:action];
}
@end

// ---- The file ----

@interface IdunnNibObjects : NSObject {
    @package
    NSArray *connections, *objects, *parents;
    NSSet *visible_windows;
    id root;
}
@end
@implementation IdunnNibObjects
- (id)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        root = [coder decodeObjectForKey:@"NSRoot"];
        objects = [coder decodeObjectForKey:@"NSObjectsKeys"];
        parents = [coder decodeObjectForKey:@"NSObjectsValues"];
        connections = [coder decodeObjectForKey:@"NSConnections"];
        visible_windows = [coder decodeObjectForKey:@"NSVisibleWindows"];
    }
    return self;
}
@end

@implementation NSObject (NSNibAwaking)
- (void)awakeFromNib {
}
@end

static IdunnNibObjects *read_nib(NSData *data) {
    static const char *const NAMES[][2] = {
        {"NSIBObjectData", "IdunnNibObjects"},
        {"NSCustomObject", "IdunnNibCustomObject"},
        {"NSCustomView", "IdunnNibCustomView"},
        {"NSClassSwapper", "IdunnNibClassSwapper"},
        {"NSCustomResource", "IdunnNibCustomResource"},
        {"NSWindowTemplate", "IdunnNibWindow"},
        // Views stay where the file has them. AppKit does not follow constraints yet.
        {"NSLayoutConstraint", "IdunnNoObject"},
        {"NSNibConnector", "IdunnNibConnector"},
        {"NSNibOutletConnector", "IdunnNibOutletConnector"},
        {"NSNibControlConnector", "IdunnNibControlConnector"},
    };
    NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingWithData:data];
    unarchiver.delegate = current;
    for (NSUInteger i = 0; i < sizeof NAMES / sizeof *NAMES; i++) {
        [unarchiver setClass:NSClassFromString([NSString stringWithUTF8String:NAMES[i][1]]) forClassName:[NSString stringWithUTF8String:NAMES[i][0]]];
    }
    IdunnNibObjects *found = [unarchiver decodeObjectForKey:@"IB.objectdata"];
    [unarchiver finishDecoding];
    return [found isKindOfClass:[IdunnNibObjects class]] ? found : nil;
}

@implementation NSBundle (NSNibLoading)
- (BOOL)loadNibNamed:(NSString *)name owner:(id)owner topLevelObjects:(NSArray **)top {
    NSString *path = [self pathForResource:name.stringByDeletingPathExtension ofType:@"nib"];
    BOOL is_folder = NO;
    // A folder has the archive for older systems, and one in another format for macOS 10.13 and later.
    if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&is_folder] && is_folder) {
        path = [path stringByAppendingPathComponent:@"keyedobjects.nib"];
    }
    NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
    if (!data) {
        NSLog(@"there is no nib file %@ in %@", name, self.bundlePath);
        return NO;
    }
    if (data.length >= 10 && !__builtin_memcmp(data.bytes, "NIBArchive", 10)) {
        NSLog(@"the nib file %@ is in the format NIBArchive, which Idunn cannot read yet", name);
        return NO;
    }
    [NSApplication sharedApplication];
    IdunnNibLoad *before = current;
    current = [IdunnNibLoad new];
    current->name = name;
    current->owner = owner;
    current->reported = [NSMutableSet set];
    @try {
        IdunnNibObjects *file = nil;
        @try {
            file = read_nib(data);
        } @catch (NSException *exception) {
            // The program's own classes may throw as well, but only the archive throws these.
            if (![@[NSInvalidArgumentException, NSInvalidUnarchiveOperationException] containsObject:exception.name]) @throw;
            NSLog(@"cannot read the nib file %@: %@", name, exception.reason);
        }
        if (!file) return NO;
        for (IdunnNibConnector *connector in file->connections) {
            if ([connector isKindOfClass:[IdunnNibConnector class]]) [connector connect];
        }
        // The owner comes last, when everything else is ready.
        for (id object in file->objects) {
            if (object != owner) [object awakeFromNib];
        }
        [owner awakeFromNib];
        for (NSWindow *window in file->visible_windows) {
            if ([window isKindOfClass:[NSWindow class]]) [window makeKeyAndOrderFront:nil];
        }
        if (top) {
            NSMutableArray *found = [NSMutableArray array];
            NSUInteger count = file->objects.count;
            for (NSUInteger i = 0; i < count && i < file->parents.count; i++) {
                if (file->parents[i] == file->root && real(file->objects[i])) [found addObject:file->objects[i]];
            }
            *top = found;
        }
        return YES;
    } @finally {
        current = before;
    }
}
@end
