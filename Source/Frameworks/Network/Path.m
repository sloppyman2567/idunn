// Whether the computer is connected: it is if a route leads everywhere. A monitor
// looks at Linux's tables of routes every two seconds, on the program's queue.
#include "Network.h"

struct source_type;
extern const struct source_type _dispatch_source_type_timer;
id dispatch_source_create(const struct source_type *type, uintptr_t handle, unsigned long mask, id queue)
    __attribute__((ns_returns_retained));
void dispatch_source_set_timer(id source, uint64_t start, uint64_t interval, uint64_t leeway);
void dispatch_source_set_event_handler(id source, void (^block)(void));
void dispatch_source_set_cancel_handler(id source, void (^block)(void));
void dispatch_source_cancel(id source);
void dispatch_resume(id source);
void dispatch_async(id queue, void (^block)(void));
long long strtoll(const char *text, char **end, int base);

enum { ALL_TYPES = -1 };
enum { NOW = 0, SECOND = 1000000000 };

@interface IdunnPath : NSObject {
    @package
    NSArray *interfaces; // the best one first
    BOOL has_ipv4, has_ipv6, has_dns;
}
@end
@implementation IdunnPath
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ %@", interfaces.count ? @"satisfied" : @"unsatisfied",
                                      [interfaces componentsJoinedByString:@", "]];
}
@end

// ---- Routes ----

struct route_table {
    NSString *file;
    int fields, name, destination, prefix, flags, metric; // and their places in a line
    BOOL is_mask;                                         // of the prefix: all of it, or its length
};
static const struct route_table route_tables[] = {
    {@"/proc/net/route", 11, 0, 1, 7, 3, 6, YES},
    {@"/proc/net/ipv6_route", 10, 9, 0, 1, 8, 5, NO},
};

static uint32_t number(NSString *text, int base) { return (uint32_t)strtoll(text.UTF8String, NULL, base); }
static BOOL is_zero(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        if ([text characterAtIndex:i] != '0') return NO;
    }
    return YES;
}

// Adds the interfaces of a table's default routes, with their metrics.
static BOOL add_routes(const struct route_table *table, NSMutableDictionary *metrics, BOOL (^is_allowed)(NSString *name)) {
    enum { RTF_UP = 1, RTF_REJECT = 0x200 }; // Linux's
    BOOL found = NO;
    for (NSString *line in [idunn_read_file(table->file) componentsSeparatedByString:@"\n"]) {
        NSMutableArray *parts = [NSMutableArray array];
        for (NSString *part in [line componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
            if (part.length) [parts addObject:part];
        }
        if ((int)parts.count < table->fields || !is_zero(parts[table->destination]) || !is_zero(parts[table->prefix])) continue;
        uint32_t flags = number(parts[table->flags], 16), metric = number(parts[table->metric], table->is_mask ? 10 : 16);
        NSString *name = parts[table->name];
        if (!(flags & RTF_UP) || flags & RTF_REJECT || !is_allowed(name)) continue;
        found = YES;
        NSNumber *old = metrics[name];
        if (!old || old.unsignedIntValue > metric) metrics[name] = @(metric);
    }
    return found;
}

static IdunnPath *current_path(int required, unsigned prohibited) {
    IdunnPath *path = [IdunnPath new];
    NSMutableDictionary *metrics = [NSMutableDictionary dictionary], *known = [NSMutableDictionary dictionary];
    BOOL (^is_allowed)(NSString *) = ^(NSString *name) {
        IdunnInterface *interface = known[name];
        if (!interface) {
            interface = nw_interface_create_with_name(name.UTF8String);
            if (!interface) return NO;
            known[name] = interface;
        }
        // Linux's operstates.rst: `unknown` counts as usable. Others are, for example, without a cable.
        NSString *state = idunn_read_file([NSString stringWithFormat:@"/sys/class/net/%@/operstate", name]);
        if (![state hasPrefix:@"up"] && ![state hasPrefix:@"unknown"]) return NO;
        return (BOOL)((required == ALL_TYPES || interface->type == (nw_interface_type_t)required) && !(prohibited >> interface->type & 1));
    };
    path->has_ipv4 = add_routes(&route_tables[0], metrics, is_allowed);
    path->has_ipv6 = add_routes(&route_tables[1], metrics, is_allowed);
    NSArray *names = [metrics.allKeys sortedArrayUsingComparator:^(NSString *left, NSString *right) {
        NSComparisonResult order = [metrics[left] compare:metrics[right]];
        return order ? order : [left compare:right];
    }];
    NSMutableArray *interfaces = [NSMutableArray array];
    for (NSString *name in names) [interfaces addObject:known[name]];
    path->interfaces = interfaces;
    for (NSString *line in [idunn_read_file(@"/etc/resolv.conf") componentsSeparatedByString:@"\n"]) {
        if (interfaces.count && [line hasPrefix:@"nameserver"]) path->has_dns = YES;
    }
    return path;
}

// ---- Paths ----

nw_path_status_t nw_path_get_status(nw_path_t path) {
    return path->interfaces.count ? nw_path_status_satisfied : nw_path_status_unsatisfied;
}
void nw_path_enumerate_interfaces(nw_path_t path, BOOL (^block)(nw_interface_t interface)) {
    for (IdunnInterface *interface in path->interfaces) {
        if (!block(interface)) break;
    }
}
BOOL nw_path_uses_interface_type(nw_path_t path, nw_interface_type_t type) {
    for (IdunnInterface *interface in path->interfaces) {
        if (interface->type == type) return YES;
    }
    return NO;
}
BOOL nw_path_is_expensive(nw_path_t path) { return nw_path_uses_interface_type(path, nw_interface_type_cellular); }
BOOL nw_path_is_constrained(nw_path_t path) { return NO; } // Linux has no such setting
BOOL nw_path_has_ipv4(nw_path_t path) { return path->has_ipv4; }
BOOL nw_path_has_ipv6(nw_path_t path) { return path->has_ipv6; }
BOOL nw_path_has_dns(nw_path_t path) { return path->has_dns; }
BOOL nw_path_is_equal(nw_path_t path, nw_path_t other) {
    if (path->has_ipv4 != other->has_ipv4 || path->has_ipv6 != other->has_ipv6 || path->has_dns != other->has_dns ||
        path->interfaces.count != other->interfaces.count) {
        return NO;
    }
    for (NSUInteger i = 0; i < path->interfaces.count; i++) {
        IdunnInterface *left = path->interfaces[i], *right = other->interfaces[i];
        if (left->index != right->index || left->type != right->type || ![left->name isEqualToString:right->name]) return NO;
    }
    return YES;
}
// Only the path of a connection has these.
nw_endpoint_t nw_path_copy_effective_local_endpoint(nw_path_t path) { return nil; }
nw_endpoint_t nw_path_copy_effective_remote_endpoint(nw_path_t path) { return nil; }

// ---- Monitors ----

@interface IdunnPathMonitor : NSObject {
    @package // under @synchronized, except `last`, which only the queue uses
    int required;
    unsigned prohibited; // a bit for each type
    BOOL is_cancelled;
    id queue, timer;
    void (^update_handler)(nw_path_t path);
    void (^cancel_handler)(void);
    IdunnPath *last;
}
@end
@implementation IdunnPathMonitor
- (void)look {
    int own_required;
    unsigned own_prohibited;
    @synchronized(self) {
        own_required = required;
        own_prohibited = prohibited;
    }
    IdunnPath *path = current_path(own_required, own_prohibited);
    if (last && nw_path_is_equal(last, path)) return;
    void (^handler)(nw_path_t);
    @synchronized(self) {
        handler = update_handler; // nil after it was cancelled
    }
    if (!handler) return; // one that is set later gets this path
    last = path;
    handler(path);
}
@end

nw_path_monitor_t nw_path_monitor_create(void) {
    IdunnPathMonitor *monitor = [IdunnPathMonitor new];
    monitor->required = ALL_TYPES;
    return monitor;
}
nw_path_monitor_t nw_path_monitor_create_with_type(nw_interface_type_t type) {
    IdunnPathMonitor *monitor = [IdunnPathMonitor new];
    monitor->required = (int)type;
    return monitor;
}
void nw_path_monitor_prohibit_interface_type(nw_path_monitor_t monitor, nw_interface_type_t type) {
    @synchronized(monitor) {
        if (type <= nw_interface_type_loopback) monitor->prohibited |= 1u << type;
    }
}
void nw_path_monitor_set_queue(nw_path_monitor_t monitor, id queue) {
    @synchronized(monitor) {
        monitor->queue = queue;
    }
}
void nw_path_monitor_set_update_handler(nw_path_monitor_t monitor, void (^handler)(nw_path_t path)) {
    @synchronized(monitor) {
        if (!monitor->is_cancelled) monitor->update_handler = handler;
    }
}
void nw_path_monitor_set_cancel_handler(nw_path_monitor_t monitor, void (^handler)(void)) {
    @synchronized(monitor) {
        if (!monitor->is_cancelled) monitor->cancel_handler = handler;
    }
}
// The first update comes at once. A monitor stays until it is cancelled.
void nw_path_monitor_start(nw_path_monitor_t monitor) {
    @synchronized(monitor) {
        if (monitor->timer || monitor->is_cancelled || !monitor->queue) return;
        monitor->timer = dispatch_source_create(&_dispatch_source_type_timer, 0, 0, monitor->queue);
        dispatch_source_set_timer(monitor->timer, NOW, 2ull * SECOND, SECOND / 2);
        dispatch_source_set_event_handler(monitor->timer, ^{ [monitor look]; });
        dispatch_resume(monitor->timer);
    }
}
void nw_path_monitor_cancel(nw_path_monitor_t monitor) {
    @synchronized(monitor) {
        if (monitor->is_cancelled) return;
        monitor->is_cancelled = YES;
        void (^handler)(void) = monitor->cancel_handler;
        // The handlers often hold the monitor.
        monitor->update_handler = nil;
        monitor->cancel_handler = nil;
        if (monitor->timer) {
            if (handler) dispatch_source_set_cancel_handler(monitor->timer, handler);
            dispatch_source_cancel(monitor->timer);
        } else if (handler && monitor->queue) {
            dispatch_async(monitor->queue, handler);
        }
    }
}
