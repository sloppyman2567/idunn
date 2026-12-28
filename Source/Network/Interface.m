// The computer's network interfaces, from what Linux shows in /sys/class/net.
#include "Network.h"

typedef struct file FILE;
FILE *fopen(const char *path, const char *mode);
size_t fread(void *to, size_t size, size_t count, FILE *file);
int fclose(FILE *file);

NSString *idunn_read_file(NSString *path) {
    FILE *file = fopen(path.fileSystemRepresentation, "r");
    if (!file) return nil;
    NSMutableData *data = [NSMutableData data];
    char part[1024];
    for (size_t size; (size = fread(part, 1, sizeof part, file));) [data appendBytes:part length:size];
    fclose(file);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSString *folder_of(NSString *name) { return [@"/sys/class/net" stringByAppendingPathComponent:name]; }
static BOOL has(NSString *folder, NSString *name) {
    return [[NSFileManager defaultManager] fileExistsAtPath:[folder stringByAppendingPathComponent:name]];
}

static nw_interface_type_t type_of(NSString *name, int depth) {
    enum { ARPHRD_LOOPBACK = 772 };
    NSString *folder = folder_of(name);
    if ([idunn_read_file([folder stringByAppendingPathComponent:@"type"]) intValue] == ARPHRD_LOOPBACK) return nw_interface_type_loopback;
    NSString *kind = idunn_read_file([folder stringByAppendingPathComponent:@"uevent"]);
    if (has(folder, @"wireless") || [kind containsString:@"DEVTYPE=wlan\n"]) return nw_interface_type_wifi;
    if ([kind containsString:@"DEVTYPE=wwan\n"]) return nw_interface_type_cellular;
    if (has(folder, @"device")) return nw_interface_type_wired;
    // A bridge, bond or VLAN is what it goes over. They can lie on each other.
    for (NSString *entry in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL]) {
        if (![entry hasPrefix:@"lower_"] || depth == 4) continue;
        nw_interface_type_t lower = type_of([entry substringFromIndex:6], depth + 1);
        if (lower != nw_interface_type_other) return lower;
    }
    return nw_interface_type_other;
}

@implementation IdunnInterface
- (NSString *)description {
    return name;
}
@end

nw_interface_t nw_interface_create_with_name(const char *text) {
    NSString *name = text ? [NSString stringWithUTF8String:text] : nil;
    // The name becomes a part of a path.
    if (!name.length || [name hasPrefix:@"."] || [name containsString:@"/"]) return nil;
    int index = [idunn_read_file([folder_of(name) stringByAppendingPathComponent:@"ifindex"]) intValue];
    if (index <= 0) return nil;
    IdunnInterface *interface = [IdunnInterface new];
    interface->name = name;
    interface->index = (uint32_t)index;
    interface->type = type_of(name, 0);
    return interface;
}
nw_interface_t nw_interface_create_with_index(uint32_t index) {
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/sys/class/net" error:NULL]) {
        IdunnInterface *interface = nw_interface_create_with_name(name.UTF8String);
        if (interface && interface->index == index) return interface;
    }
    return nil;
}
nw_interface_type_t nw_interface_get_type(nw_interface_t interface) { return interface->type; }
const char *nw_interface_get_name(nw_interface_t interface) { return interface->name.UTF8String; }
uint32_t nw_interface_get_index(nw_interface_t interface) { return interface->index; }

void *nw_retain(void *object) { return object ? (__bridge_retained void *)(__bridge id)object : NULL; }
void nw_release(void *object) { (void)(__bridge_transfer id)object; }
