// The Network framework, as far as Swift's part of it needs it for the state of the
// network. What is weak here is missing in Source/Frameworks/Network.
#pragma once
#include <dispatch/dispatch.h>
#include <netinet/in.h>
#include <os/object.h>
#pragma clang assume_nonnull begin

typedef int32_t DNSServiceErrorType; // of <dns_sd.h>

#define NETWORK_OBJECT(name)                                                                       \
    @protocol OS_nw_##name <NSObject>                                                              \
    @end                                                                                           \
    typedef NSObject<OS_nw_##name> *nw_##name##_t
NETWORK_OBJECT(path);
NETWORK_OBJECT(path_monitor);
NETWORK_OBJECT(interface);
NETWORK_OBJECT(endpoint);
NETWORK_OBJECT(error);
#undef NETWORK_OBJECT
#define RETAINED OBJC_EXPORT __attribute__((ns_returns_retained))
#define MISSING_FUNCTION OBJC_EXPORT __attribute__((weak_import))
#define MISSING_RETAINED MISSING_FUNCTION __attribute__((ns_returns_retained))

typedef enum : uint32_t {
    nw_interface_type_other,
    nw_interface_type_wifi,
    nw_interface_type_cellular,
    nw_interface_type_wired,
    nw_interface_type_loopback,
} nw_interface_type_t;
RETAINED nw_interface_t _Nullable nw_interface_create_with_name(const char *name);
RETAINED nw_interface_t _Nullable nw_interface_create_with_index(uint32_t index);
OBJC_EXPORT nw_interface_type_t nw_interface_get_type(nw_interface_t interface);
OBJC_EXPORT const char *nw_interface_get_name(nw_interface_t interface);
OBJC_EXPORT uint32_t nw_interface_get_index(nw_interface_t interface);

typedef enum : uint32_t {
    nw_path_status_invalid,
    nw_path_status_satisfied,
    nw_path_status_unsatisfied,
    nw_path_status_satisfiable,
} nw_path_status_t;
OBJC_EXPORT nw_path_status_t nw_path_get_status(nw_path_t path);
OBJC_EXPORT void nw_path_enumerate_interfaces(nw_path_t path, bool (^__attribute__((noescape)) block)(nw_interface_t interface));
OBJC_EXPORT bool nw_path_uses_interface_type(nw_path_t path, nw_interface_type_t type);
OBJC_EXPORT bool nw_path_is_expensive(nw_path_t path);
OBJC_EXPORT bool nw_path_is_constrained(nw_path_t path);
OBJC_EXPORT bool nw_path_has_ipv4(nw_path_t path);
OBJC_EXPORT bool nw_path_has_ipv6(nw_path_t path);
OBJC_EXPORT bool nw_path_has_dns(nw_path_t path);
OBJC_EXPORT bool nw_path_is_equal(nw_path_t path, nw_path_t other);
RETAINED nw_endpoint_t _Nullable nw_path_copy_effective_local_endpoint(nw_path_t path);
RETAINED nw_endpoint_t _Nullable nw_path_copy_effective_remote_endpoint(nw_path_t path);

RETAINED nw_path_monitor_t nw_path_monitor_create(void);
RETAINED nw_path_monitor_t nw_path_monitor_create_with_type(nw_interface_type_t type);
OBJC_EXPORT void nw_path_monitor_prohibit_interface_type(nw_path_monitor_t monitor, nw_interface_type_t type);
OBJC_EXPORT void nw_path_monitor_set_queue(nw_path_monitor_t monitor, dispatch_queue_t queue);
OBJC_EXPORT void nw_path_monitor_set_update_handler(nw_path_monitor_t monitor, void (^handler)(nw_path_t path));
OBJC_EXPORT void nw_path_monitor_start(nw_path_monitor_t monitor);
OBJC_EXPORT void nw_path_monitor_cancel(nw_path_monitor_t monitor);

typedef enum : uint32_t {
    nw_endpoint_type_invalid,
    nw_endpoint_type_address,
    nw_endpoint_type_host,
    nw_endpoint_type_bonjour_service,
} nw_endpoint_type_t;
MISSING_FUNCTION nw_endpoint_type_t nw_endpoint_get_type(nw_endpoint_t endpoint);
MISSING_RETAINED nw_endpoint_t nw_endpoint_create_host(const char *host, const char *port);
MISSING_RETAINED nw_endpoint_t nw_endpoint_create_address(const struct sockaddr *address);
MISSING_RETAINED nw_endpoint_t nw_endpoint_create_bonjour_service(const char *name, const char *type, const char *domain);
MISSING_RETAINED nw_endpoint_t _Nullable nw_endpoint_create_unix(const char *path);
MISSING_RETAINED nw_interface_t _Nullable nw_endpoint_copy_interface(nw_endpoint_t endpoint);
MISSING_FUNCTION void nw_endpoint_set_interface(nw_endpoint_t endpoint, nw_interface_t _Nullable interface);
MISSING_FUNCTION const char *nw_endpoint_get_hostname(nw_endpoint_t endpoint);
MISSING_FUNCTION uint16_t nw_endpoint_get_port(nw_endpoint_t endpoint);
MISSING_FUNCTION const struct sockaddr *nw_endpoint_get_address(nw_endpoint_t endpoint);
MISSING_FUNCTION char *nw_endpoint_copy_address_string(nw_endpoint_t endpoint);
MISSING_FUNCTION const char *nw_endpoint_get_bonjour_service_name(nw_endpoint_t endpoint);
MISSING_FUNCTION const char *nw_endpoint_get_bonjour_service_type(nw_endpoint_t endpoint);
MISSING_FUNCTION const char *nw_endpoint_get_bonjour_service_domain(nw_endpoint_t endpoint);

typedef enum : uint32_t {
    nw_error_domain_invalid,
    nw_error_domain_posix,
    nw_error_domain_dns,
    nw_error_domain_tls,
} nw_error_domain_t;
MISSING_FUNCTION nw_error_domain_t nw_error_get_error_domain(nw_error_t error);
MISSING_FUNCTION int nw_error_get_error_code(nw_error_t error);
MISSING_FUNCTION const char *nwlog_get_string_for_dns_service_error(int32_t error);

#undef RETAINED
#undef MISSING_FUNCTION
#undef MISSING_RETAINED
#pragma clang assume_nonnull end
