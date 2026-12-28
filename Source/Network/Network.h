// Idunn's Network framework: only whether and how the computer is connected. It is
// a clean-room implementation: names and behavior come from Apple's public
// documentation, and the numbers of constants from the openly licensed .NET
// bindings (NWEnums.cs in dotnet/macios). There are no connections.
#pragma once

#include "../Foundation/Foundation.h"

@class IdunnInterface, IdunnPath, IdunnPathMonitor;
typedef IdunnInterface *nw_interface_t;
typedef IdunnPath *nw_path_t;
typedef IdunnPathMonitor *nw_path_monitor_t;
typedef NSObject *nw_endpoint_t;
typedef enum : uint32_t {
    nw_interface_type_other,
    nw_interface_type_wifi,
    nw_interface_type_cellular,
    nw_interface_type_wired,
    nw_interface_type_loopback,
} nw_interface_type_t;
typedef enum : uint32_t {
    nw_path_status_invalid,
    nw_path_status_satisfied,
    nw_path_status_unsatisfied,
    nw_path_status_satisfiable,
} nw_path_status_t;

#define RETAINED EXPORT __attribute__((ns_returns_retained))

RETAINED nw_interface_t nw_interface_create_with_name(const char *name);
RETAINED nw_interface_t nw_interface_create_with_index(uint32_t index);
EXPORT nw_interface_type_t nw_interface_get_type(nw_interface_t interface);
EXPORT const char *nw_interface_get_name(nw_interface_t interface);
EXPORT uint32_t nw_interface_get_index(nw_interface_t interface);

EXPORT nw_path_status_t nw_path_get_status(nw_path_t path);
EXPORT void nw_path_enumerate_interfaces(nw_path_t path, BOOL (^block)(nw_interface_t interface));
EXPORT BOOL nw_path_uses_interface_type(nw_path_t path, nw_interface_type_t type);
EXPORT BOOL nw_path_is_expensive(nw_path_t path);
EXPORT BOOL nw_path_is_constrained(nw_path_t path);
EXPORT BOOL nw_path_has_ipv4(nw_path_t path);
EXPORT BOOL nw_path_has_ipv6(nw_path_t path);
EXPORT BOOL nw_path_has_dns(nw_path_t path);
EXPORT BOOL nw_path_is_equal(nw_path_t path, nw_path_t other);
RETAINED nw_endpoint_t nw_path_copy_effective_local_endpoint(nw_path_t path);
RETAINED nw_endpoint_t nw_path_copy_effective_remote_endpoint(nw_path_t path);

RETAINED nw_path_monitor_t nw_path_monitor_create(void);
RETAINED nw_path_monitor_t nw_path_monitor_create_with_type(nw_interface_type_t type);
EXPORT void nw_path_monitor_prohibit_interface_type(nw_path_monitor_t monitor, nw_interface_type_t type);
EXPORT void nw_path_monitor_set_queue(nw_path_monitor_t monitor, id queue);
EXPORT void nw_path_monitor_set_update_handler(nw_path_monitor_t monitor, void (^handler)(nw_path_t path));
EXPORT void nw_path_monitor_set_cancel_handler(nw_path_monitor_t monitor, void (^handler)(void));
EXPORT void nw_path_monitor_start(nw_path_monitor_t monitor);
EXPORT void nw_path_monitor_cancel(nw_path_monitor_t monitor);

EXPORT void *nw_retain(void *object);
EXPORT void nw_release(void *object);

// Interface.m
@interface IdunnInterface : NSObject {
    @package
    nw_interface_type_t type;
    uint32_t index;
    NSString *name;
}
@end
// The text of a file of the host's, or nil. Files in /proc say that they are empty.
NSString *idunn_read_file(NSString *path);
