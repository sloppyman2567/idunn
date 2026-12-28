// NSUUID. The work is done by the functions in Source/Libraries/LibSystem/Uuid.c.
#include "Foundation.h"

void uuid_generate_random(unsigned char *uuid);
int uuid_parse(const char *text, unsigned char *uuid);
void uuid_unparse(const unsigned char *uuid, char *text);

@implementation NSUUID {
    unsigned char bytes[16];
}
+ (instancetype)UUID {
    return [self new];
}
- (instancetype)init {
    if ((self = [super init])) uuid_generate_random(bytes);
    return self;
}
- (instancetype)initWithUUIDString:(NSString *)string {
    if (!(self = [super init])) return nil;
    return string && uuid_parse(string.UTF8String, bytes) == 0 ? self : nil;
}
- (instancetype)initWithUUIDBytes:(const unsigned char *)from {
    if ((self = [super init]) && from) memcpy(bytes, from, sizeof bytes);
    return self;
}
- (void)getUUIDBytes:(unsigned char *)to {
    memcpy(to, bytes, sizeof bytes);
}
- (NSString *)UUIDString {
    char text[37];
    uuid_unparse(bytes, text);
    return [NSString stringWithUTF8String:text];
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSUUID class]]) return NO;
    return memcmp(bytes, ((NSUUID *)object)->bytes, sizeof bytes) == 0;
}
- (NSUInteger)hash {
    NSUInteger parts[2];
    memcpy(parts, bytes, sizeof parts);
    return parts[0] ^ parts[1];
}
- (id)copyWithZone:(void *)zone {
    return self;
}
- (NSString *)description {
    return self.UUIDString;
}
@end
