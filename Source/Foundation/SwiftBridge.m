// What Swift's library asks of our classes when it turns strings and collections into
// its own. The names are in Swift's source, in stdlib/public/core.
#include "Text.h"

// Swift's own classes and ours answer which kind of object they are.
@implementation NSObject (SwiftKinds)
#define KIND(name)                                                                                 \
    -(BOOL)is##name##__ { return NO; }
KIND(NSArray)
KIND(NSData)
KIND(NSDate)
KIND(NSDictionary)
KIND(NSNumber)
KIND(NSOrderedSet)
KIND(NSSet)
KIND(NSString)
KIND(NSTimeZone)
KIND(NSValue)
- (BOOL)isNSObject__ {
    return YES;
}
@end
#undef KIND
#define KIND(name)                                                                                 \
    @implementation name(SwiftKind)                                                                \
    -(BOOL)is##name##__ { return YES; }                                                            \
    @end
KIND(NSArray)
KIND(NSData)
KIND(NSDate)
KIND(NSDictionary)
KIND(NSNumber)
KIND(NSSet)
KIND(NSValue)

@implementation NSString (SwiftBridge)
- (BOOL)isNSString__ {
    return YES;
}
// The text itself, if it is stored in that form. Strings that can change do not give it.
- (BOOL)stableText:(struct text *)text {
    return ![self isKindOfClass:[NSMutableString class]] && [self idunnGetText:text];
}
- (const char *)_fastCStringContents:(BOOL)needs_end {
    struct text text = {0};
    return [self stableText:&text] ? text.narrow : NULL; // there is always a zero at the end
}
- (const unichar *)_fastCharacterContents {
    struct text text = {0};
    return [self stableText:&text] && !text.narrow ? text.wide : NULL;
}

// As much of a range as fits, in whole characters.
- (BOOL)getBytes:(void *)buffer
         maxLength:(NSUInteger)size
        usedLength:(NSUInteger *)used
          encoding:(NSStringEncoding)encoding
           options:(NSUInteger)options
             range:(NSRange)range
    remainingRange:(NSRange *)rest {
    enum { LOSSY = 1, WITH_MARK = 2 };
    if (range.location > self.length || range.length > self.length - range.location) {
        idunn_out_of_range(self, _cmd, range.location + range.length, self.length);
    }
    NSUInteger at = range.location, end = at + range.length, count = 0;
    // Without the mark for the order of bytes, unless it is asked for.
    BOOL is_wide = encoding == NSUnicodeStringEncoding;
    if (is_wide && !(options & WITH_MARK)) encoding = NSUTF16LittleEndianStringEncoding;
    @autoreleasepool {
        while (at < end) {
            NSUInteger length = end - at < 1024 ? end - at : 1024;
            NSData *data = nil;
            for (;; length /= 2) {
                // Never between the two halves of one character.
                if (length && at + length < end && [self characterAtIndex:at + length - 1] >> 10 == 0xd800 >> 10 &&
                    [self characterAtIndex:at + length] >> 10 == 0xdc00 >> 10) {
                    length--;
                }
                if (!length) break;
                data = [[self substringWithRange:NSMakeRange(at, length)] dataUsingEncoding:encoding
                                                                       allowLossyConversion:options & LOSSY];
                if (data && (!buffer || data.length <= size - count)) break;
            }
            if (!length) break;
            if (buffer) memcpy((char *)buffer + count, data.bytes, data.length);
            count += data.length;
            at += length;
            if (is_wide) encoding = NSUTF16LittleEndianStringEncoding; // one mark is enough
        }
    }
    if (used) *used = count;
    if (rest) *rest = NSMakeRange(at, end - at);
    return at > range.location || !range.length;
}
@end

@implementation NSArray (SwiftBridge)
- (void)getObjects:(__unsafe_unretained id *)objects range:(NSRange)range {
    for (NSUInteger i = 0; i < range.length; i++) objects[i] = self[range.location + i];
}
@end
@implementation NSDictionary (SwiftBridge)
- (void)getObjects:(__unsafe_unretained id *)objects andKeys:(__unsafe_unretained id *)keys count:(NSUInteger)count {
    NSUInteger i = 0;
    for (id key in self) {
        if (i == count) break;
        if (keys) keys[i] = key;
        if (objects) objects[i] = self[key];
        i++;
    }
}
- (void)enumerateKeysAndObjectsWithOptions:(NSUInteger)options usingBlock:(void (^)(id key, id object, BOOL *stop))block {
    [self enumerateKeysAndObjectsUsingBlock:block];
}
@end
@implementation NSSet (SwiftBridge)
- (void)getObjects:(__unsafe_unretained id *)objects count:(NSUInteger)count {
    NSUInteger i = 0;
    for (id object in self) {
        if (i == count) break;
        objects[i++] = object;
    }
}
- (void)getObjects:(__unsafe_unretained id *)objects {
    [self getObjects:objects count:self.count];
}
@end
