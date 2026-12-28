#pragma once
#include <sys/socket.h>
typedef uint16_t in_port_t;
typedef uint32_t in_addr_t;
struct in_addr {
    in_addr_t s_addr;
};
struct sockaddr_in {
    uint8_t sin_len;
    sa_family_t sin_family;
    in_port_t sin_port;
    struct in_addr sin_addr;
    char sin_zero[8];
};
typedef struct in6_addr {
    union {
        uint8_t __u6_addr8[16];
        uint16_t __u6_addr16[8];
        uint32_t __u6_addr32[4];
    } __u6_addr;
} in6_addr_t;
struct sockaddr_in6 {
    uint8_t sin6_len;
    sa_family_t sin6_family;
    in_port_t sin6_port;
    uint32_t sin6_flowinfo;
    struct in6_addr sin6_addr;
    uint32_t sin6_scope_id;
};
#define INADDR_ANY (uint32_t)0x00000000
#define INADDR_BROADCAST (uint32_t)0xffffffff
#define INADDR_LOOPBACK (uint32_t)0x7f000001
#define INADDR_UNSPEC_GROUP (uint32_t)0xe0000000
#define INADDR_ALLHOSTS_GROUP (uint32_t)0xe0000001
#define INADDR_ALLRTRS_GROUP (uint32_t)0xe0000002
#define INADDR_ALLRPTS_GROUP (uint32_t)0xe0000016
#define INADDR_ALLMDNS_GROUP (uint32_t)0xe00000fb
#define IN_CLASSB_NET 0xffff0000
#define IN_CLASSD_NET 0xf0000000
#define IN_LINKLOCALNETNUM (uint32_t)0xA9FE0000
// Idunn's libSystem does not have these yet.
#define ADDRESS extern __attribute__((weak_import)) const struct in6_addr
ADDRESS in6addr_any, in6addr_loopback, in6addr_nodelocal_allnodes, in6addr_linklocal_allnodes, in6addr_linklocal_allrouters;
#undef ADDRESS
