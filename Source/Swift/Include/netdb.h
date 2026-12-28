// Names and addresses of computers. Idunn's libSystem does not have the functions yet.
#pragma once
#include <sys/socket.h>
struct addrinfo {
    int ai_flags, ai_family, ai_socktype, ai_protocol;
    socklen_t ai_addrlen;
    char *ai_canonname;
    struct sockaddr *ai_addr;
    struct addrinfo *ai_next;
};
#define AI_NUMERICHOST 0x00000004
#define AI_DEFAULT 0x00000600
#define NI_NUMERICHOST 0x00000002
__BEGIN_DECLS
__attribute__((weak_import)) int getaddrinfo(const char *name, const char *service, const struct addrinfo *hints, struct addrinfo **result);
__attribute__((weak_import)) void freeaddrinfo(struct addrinfo *list);
__attribute__((weak_import)) int getnameinfo(const struct sockaddr *address, socklen_t size, char *name, socklen_t name_size, char *service,
                                             socklen_t service_size, int flags);
__END_DECLS
