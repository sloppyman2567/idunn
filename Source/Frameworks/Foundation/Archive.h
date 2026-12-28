// What property lists, archivers and the classes that can be archived share.
#pragma once

#include "Foundation.h"

// The number of an object in an archive. Property lists have a type for it.
@interface IdunnReference : NSObject
@property(readonly) unsigned number;
+ (IdunnReference *)referenceWithNumber:(unsigned)number;
@end

// A dictionary of an archive that is being filled or read.
@interface IdunnScope : NSObject {
    @package
    NSMutableDictionary *values;
    NSUInteger next; // the number for the next value without a key
}
@end

// Values that are in the object itself, not somewhere else in the archive.
@interface NSCoder (Archive)
- (void)idunnSetValue:(id)value forKey:(NSString *)key;
- (id)idunnValueForKey:(NSString *)key;
- (void)idunnEncodeObjects:(NSArray *)objects forKey:(NSString *)key;
- (NSArray *)idunnDecodeObjectsForKey:(NSString *)key; // nil after a mistake
- (void)idunnFail:(NSInteger)code exception:(NSString *)name format:(NSString *)format, ...;
@end

// Keys that start with a dollar sign are the archive's own.
static inline NSString *idunn_archive_key(NSString *key) { return [key hasPrefix:@"$"] ? [@"$" stringByAppendingString:key] : key; }

enum { IDUNN_ARCHIVE_VERSION = 100000 };
