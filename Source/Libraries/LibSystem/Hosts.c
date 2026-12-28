// Names and addresses of computers, and the network interfaces of this one. The host looks
// names up (Source/HostNames.rs). Layouts and errors are from Libinfo's netdb.h and
// ifaddrs.h, and xnu's netinet/in.h, net/if.h and net/if_dl.h.
#include "Thread.h"

enum { AF_UNSPEC = 0, AF_INET = 2, AF_LINK = 18, AF_INET6 = 30 };
enum { ENXIO = 6, ENOSPC = 28, EAFNOSUPPORT = 47 };
enum { SOCK_STREAM = 1 };

struct sockaddr {
    uint8_t length, family;
};
struct sockaddr_in {
    uint8_t length, family;
    uint16_t port;
    uint8_t address[4];
    char zeros[8];
};
struct sockaddr_in6 {
    uint8_t length, family;
    uint16_t port;
    uint32_t flow;
    uint8_t address[16];
    uint32_t scope;
};
struct sockaddr_dl {
    uint8_t length, family;
    uint16_t index;
    uint8_t type, name_length, address_length, selector_length;
    char name[];
};

EXPORT const uint8_t in6addr_any[16] __attribute__((aligned(4))) = {0};
EXPORT const uint8_t in6addr_loopback[16] __attribute__((aligned(4))) = {[15] = 1};

enum operation { LOOK_UP, NAME, WAIT, TAKE, INTERFACES };
struct pair {
    long first, second;
};
static struct pair ask_host(enum operation operation, long a, long b, long c, long d, long e,
                            long f) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = e;
    register long x5 __asm__("x5") = f;
    register long x16 __asm__("x16") = operation;
    __asm__ volatile("svc #0x56"
                     : "+r"(x0), "+r"(x1)
                     : "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x16)
                     : "memory", "cc");
    return (struct pair){x0, x1};
}
// Waits for the answer to a question, which the caller frees. Returns an error of netdb.h.
static int get_answer(long question, void **answer, size_t *size) {
    enum { EAI_MEMORY = 6 };
    if (!question) return EAI_MEMORY;
    struct pair result = ask_host(WAIT, question, 0, 0, 0, 0, 0);
    if (result.first) return (int)result.first;
    *size = (size_t)result.second;
    *answer = malloc(*size + 1);
    ask_host(TAKE, question, (long)*answer, 0, 0, 0, 0);
    return *answer ? 0 : EAI_MEMORY;
}

// ---- Addresses as text ----

unsigned if_nametoindex(const char *name);

EXPORT const char *inet_ntop(int family, const void *address, char *text, unsigned size) {
    const uint8_t *bytes = address;
    char result[48];
    int length = 0;
#define ADD(...) (length += snprintf(result + length, sizeof result - (size_t)length, __VA_ARGS__))
    if (address && family == AF_INET) {
        ADD("%u.%u.%u.%u", bytes[0], bytes[1], bytes[2], bytes[3]);
    } else if (address && family == AF_INET6) {
        // "::" stands for the longest row of zeros, or the first of them.
        unsigned words[8];
        int start = -1, count = 1;
        for (int i = 0; i < 8; i++) words[i] = (unsigned)(bytes[2 * i] << 8 | bytes[2 * i + 1]);
        for (int i = 0; i < 8; i++) {
            int end = i;
            while (end < 8 && !words[end]) end++;
            if (end - i > count) {
                start = i;
                count = end - i;
            }
            if (end > i) i = end;
        }
        // The last 4 bytes of these are an IPv4 address.
        _Bool ends_in_ipv4 = start == 0 && (count == 6 || (count == 5 && words[5] == 0xffff));
        for (int i = 0; i < 8; i++) {
            if (i == start) {
                ADD(i + count == 8 ? "::" : ":");
                i += count - 1;
            } else if (i == 6 && ends_in_ipv4) {
                ADD(":%u.%u.%u.%u", bytes[12], bytes[13], bytes[14], bytes[15]);
                break;
            } else {
                ADD(i ? ":%x" : "%x", words[i]);
            }
        }
    } else {
        errno = EAFNOSUPPORT;
        return NULL;
    }
#undef ADD
    if ((unsigned)length >= size) {
        errno = ENOSPC;
        return NULL;
    }
    return memcpy(text, result, (size_t)length + 1);
}
EXPORT char *inet_ntoa(uint32_t address) {
    static char text[16];
    return (char *)inet_ntop(AF_INET, &address, text, sizeof text);
}

// Four decimal numbers, also with zeros in front, as in Libc's inet_pton.c and its test. Returns
// the end of the text, or NULL.
static const char *read_ipv4(const char *text, uint8_t bytes[4]) {
    for (int i = 0; i < 4; i++) {
        if (i && *text++ != '.') return NULL;
        unsigned value = 0;
        const char *start = text;
        for (; isdigit((unsigned char)*text); text++) {
            value = value * 10 + (unsigned)(*text - '0');
            if (value > 255) return NULL;
        }
        if (text == start) return NULL;
        bytes[i] = (uint8_t)value;
    }
    return text;
}
static int digit_value(char c) {
    if (isdigit((unsigned char)c)) return c - '0';
    int letter = tolower((unsigned char)c);
    return letter >= 'a' && letter <= 'f' ? letter - 'a' + 10 : -1;
}
static _Bool read_ipv6(const char *text, uint8_t result[16]) {
    uint8_t bytes[16] = {0};
    int size = 0, gap = -1;
    if (*text == ':' && *++text != ':') return 0;
    while (*text) {
        if (*text == ':') {
            // The second colon of two.
            if (gap >= 0) return 0;
            gap = size;
            text++;
            continue;
        }
        if (size <= 12) {
            const char *end = read_ipv4(text, bytes + size);
            if (end && !*end) {
                size += 4;
                text = end;
                break;
            }
        }
        unsigned value = 0;
        const char *start = text;
        for (; digit_value(*text) >= 0; text++) {
            value = value << 4 | (unsigned)digit_value(*text);
            if (value > 0xffff) return 0;
        }
        if (text == start || size > 14) return 0;
        bytes[size++] = (uint8_t)(value >> 8);
        bytes[size++] = (uint8_t)value;
        if (!*text) break;
        // One colon goes before another number or colon.
        if (*text++ != ':' || !*text) return 0;
    }
    if (gap < 0 ? size != 16 : size > 14) return 0;
    memset(result, 0, 16);
    int before = gap < 0 ? size : gap;
    memcpy(result, bytes, (size_t)before);
    memcpy(result + 16 - (size - before), bytes + before, (size_t)(size - before));
    return 1;
}
EXPORT int inet_pton(int family, const char *restrict text, void *restrict result) {
    uint8_t bytes[4];
    if (family == AF_INET) {
        const char *end = read_ipv4(text, bytes);
        if (!end || *end) return 0;
        memcpy(result, bytes, sizeof bytes);
        return 1;
    }
    if (family == AF_INET6) {
        // The zone after "%" names an interface, whose index goes into a link-local address.
        char address[64];
        const char *zone = strrchr(text, '%');
        size_t length = zone ? (size_t)(zone - text) : strlen(text);
        if (length >= sizeof address) return 0;
        memcpy(address, text, length);
        address[length] = 0;
        uint8_t *to = result;
        if (!read_ipv6(address, to)) return 0;
        if (zone && to[0] == 0xfe && (to[1] & 0xc0) == 0x80) {
            unsigned index = if_nametoindex(zone + 1);
            to[2] = (uint8_t)(index >> 8);
            to[3] = (uint8_t)index;
        }
        return 1;
    }
    errno = EAFNOSUPPORT;
    return -1;
}
// One to four numbers, which can be octal or hexadecimal. The last one fills the rest.
EXPORT int inet_aton(const char *text, uint32_t *result) {
    uint32_t address = 0;
    for (int part = 0; part < 4; part++) {
        if (!isdigit((unsigned char)*text)) return 0;
        char *end;
        unsigned long value = strtoul(text, &end, 0);
        text = end;
        if (*text == '.' && part < 3) {
            if (value > 255) return 0;
            address |= (uint32_t)value << (24 - 8 * part);
            text++;
            continue;
        }
        if ((*text && !isspace((unsigned char)*text)) || value > UINT32_MAX >> (8 * part)) return 0;
        if (result) *result = __builtin_bswap32(address | (uint32_t)value);
        return 1;
    }
    return 0;
}
EXPORT uint32_t inet_addr(const char *text) {
    uint32_t address;
    return inet_aton(text, &address) ? address : UINT32_MAX; // INADDR_NONE
}

// ---- Names ----

struct addrinfo {
    int flags, family, type, protocol;
    uint32_t address_size;
    char *canonical_name;
    struct sockaddr *address;
    struct addrinfo *next;
};
// An address in the host's answer.
struct found {
    int type, protocol;
    uint8_t address[28];
};

EXPORT void freeaddrinfo(struct addrinfo *list) {
    while (list) {
        struct addrinfo *next = list->next;
        free(list->address);
        free(list->canonical_name);
        free(list);
        list = next;
    }
}
EXPORT int getaddrinfo(const char *restrict name, const char *restrict service,
                       const struct addrinfo *restrict hints, struct addrinfo **restrict result) {
    enum { EAI_MEMORY = 6, AI_CANONNAME = 2 };
    if (!result) return 0;
    *result = NULL;
    static const struct addrinfo NONE;
    if (!hints) hints = &NONE;
    void *answer;
    size_t size;
    long question = ask_host(LOOK_UP, (long)name, (long)service, hints->family, hints->type,
                             hints->protocol, hints->flags)
                        .first;
    int error = get_answer(question, &answer, &size);
    if (error) return error;
    const char *canonical_name = answer;
    size_t start = (strlen(canonical_name) + 4) & ~(size_t)3;
    struct addrinfo **end = result;
    for (; start + sizeof(struct found) <= size; start += sizeof(struct found)) {
        struct found found;
        memcpy(&found, (char *)answer + start, sizeof found);
        struct addrinfo *entry = calloc(1, sizeof *entry);
        if (entry) entry->address = malloc(found.address[0]);
        if (!entry || !entry->address) {
            free(entry);
            error = EAI_MEMORY;
            break;
        }
        entry->family = found.address[1];
        entry->type = found.type;
        entry->protocol = found.protocol;
        entry->address_size = found.address[0];
        memcpy(entry->address, found.address, entry->address_size);
        if (hints->flags & AI_CANONNAME && *canonical_name) {
            entry->canonical_name = strdup(canonical_name);
        }
        *end = entry;
        end = &entry->next;
    }
    free(answer);
    if (error) {
        freeaddrinfo(*result);
        *result = NULL;
    }
    return error;
}
EXPORT const char *gai_strerror(int error) {
    static const char *const TEXTS[] = {
        [1] = "Address family for nodename not supported",
        [2] = "Temporary failure in name resolution",
        [3] = "Invalid value for ai_flags",
        [4] = "Non-recoverable failure in name resolution",
        [5] = "ai_family not supported",
        [6] = "Memory allocation failure",
        [7] = "No address associated with nodename",
        [8] = "nodename nor servname provided, or not known",
        [9] = "servname not supported for ai_socktype",
        [10] = "ai_socktype not supported",
        [11] = "System error",
        [12] = "Bad hints",
        [13] = "ai_protocol not supported",
        [14] = "argument buffer overflow",
    };
    if (error < 1 || error > 14) return "Unknown error";
    return TEXTS[error];
}

EXPORT int getnameinfo(const struct sockaddr *restrict address, unsigned address_size,
                       char *restrict name, unsigned name_size, char *restrict service,
                       unsigned service_size, int flags) {
    enum { EAI_FAIL = 4, EAI_OVERFLOW = 14, NI_NUMERICHOST = 2, NI_NUMERICSERV = 8 };
    if (!address) return EAI_FAIL;
    if (!name) name_size = 0;
    if (!service) service_size = 0;
    if (!name_size && !service_size) return 0;
    // What nobody asks for needs no lookup.
    if (!name_size) flags |= NI_NUMERICHOST;
    if (!service_size) flags |= NI_NUMERICSERV;
    void *answer;
    size_t size;
    long question = ask_host(NAME, (long)address, address_size, flags, 0, 0, 0).first;
    int error = get_answer(question, &answer, &size);
    if (error) return error;
    const char *found_name = answer, *found_service = found_name + strlen(found_name) + 1;
    if ((name_size && strlcpy(name, found_name, name_size) >= name_size) ||
        (service_size && strlcpy(service, found_service, service_size) >= service_size)) {
        error = EAI_OVERFLOW;
    }
    free(answer);
    return error;
}

// The older functions give a result that stays until the thread's next call.
enum { HOST_NOT_FOUND = 1, TRY_AGAIN = 2, NO_RECOVERY = 3 };
struct hostent {
    char *name;
    char **aliases;
    int family, address_size;
    char **addresses;
};
struct servent {
    char *name;
    char **aliases;
    int port;
    char *protocol;
};
enum { MOST_ADDRESSES = 32, MOST_ALIASES = 16 };
struct host {
    struct hostent entry;
    char *none, *list[MOST_ADDRESSES + 1];
    uint8_t addresses[MOST_ADDRESSES][16];
    char name[1025];
    struct servent service;
    char line[1024], *service_aliases[MOST_ALIASES + 1];
};
// The results of this thread, or NULL without memory. They are freed with the thread.
static struct host *thread_host(void) {
    struct thread *thread = current_thread();
    if (!thread->host) thread->host = malloc(sizeof(struct host));
    return thread->host;
}

EXPORT int h_errno;

static struct hostent *give_host(struct host *host, int family, int count) {
    host->none = NULL;
    for (int i = 0; i < count; i++) host->list[i] = (char *)host->addresses[i];
    host->list[count] = NULL;
    host->entry = (struct hostent){host->name, &host->none, family, family == AF_INET ? 4 : 16,
                                  host->list};
    h_errno = 0;
    return &host->entry;
}
static struct hostent *no_host(int error) {
    enum { EAI_AGAIN = 2, EAI_NONAME = 8 };
    h_errno = error == EAI_NONAME ? HOST_NOT_FOUND : error == EAI_AGAIN ? TRY_AGAIN : NO_RECOVERY;
    return NULL;
}
EXPORT struct hostent *gethostbyname2(const char *name, int family) {
    enum { AI_CANONNAME = 2, EAI_MEMORY = 6 };
    struct host *host = thread_host();
    if (!host) return no_host(EAI_MEMORY);
    struct addrinfo hints = {AI_CANONNAME, family, SOCK_STREAM, 0, 0, NULL, NULL, NULL}, *list;
    int error = getaddrinfo(name, NULL, &hints, &list);
    if (error) return no_host(error);
    int count = 0;
    strlcpy(host->name, list->canonical_name ? list->canonical_name : name, sizeof host->name);
    for (struct addrinfo *entry = list; entry && count < MOST_ADDRESSES; entry = entry->next) {
        if (entry->family == AF_INET) {
            memcpy(host->addresses[count++], ((struct sockaddr_in *)entry->address)->address, 4);
        } else {
            memcpy(host->addresses[count++], ((struct sockaddr_in6 *)entry->address)->address, 16);
        }
    }
    freeaddrinfo(list);
    return give_host(host, family, count);
}
EXPORT struct hostent *gethostbyname(const char *name) { return gethostbyname2(name, AF_INET); }
EXPORT struct hostent *gethostbyaddr(const void *address, unsigned size, int family) {
    enum { EAI_FAIL = 4, EAI_MEMORY = 6, NI_NAMEREQD = 4 };
    struct host *host = thread_host();
    if (!host) return no_host(EAI_MEMORY);
    union {
        struct sockaddr any;
        struct sockaddr_in ipv4;
        struct sockaddr_in6 ipv6;
    } from = {{0}};
    unsigned expected = family == AF_INET ? 4 : 16;
    if ((family != AF_INET && family != AF_INET6) || size != expected) return no_host(EAI_FAIL);
    from.any.length = family == AF_INET ? sizeof from.ipv4 : sizeof from.ipv6;
    from.any.family = (uint8_t)family;
    memcpy(family == AF_INET ? from.ipv4.address : from.ipv6.address, address, size);
    int error = getnameinfo(&from.any, from.any.length, host->name, sizeof host->name, NULL, 0,
                            NI_NAMEREQD);
    if (error) return no_host(error);
    memcpy(host->addresses[0], address, size);
    return give_host(host, family, 1);
}
EXPORT const char *hstrerror(int error) {
    static const char *const TEXTS[] = {"Resolver Error 0 (no error)", "Unknown host",
                                        "Host name lookup failure", "Unknown server error",
                                        "No address associated with name"};
    if (error < 0) return "Resolver internal error";
    return error < 5 ? TEXTS[error] : "Unknown resolver error";
}

// ---- Services ----

FILE *fopen(const char *restrict path, const char *restrict mode);
char *fgets(char *restrict text, int size, FILE *restrict stream);
int fclose(FILE *stream);
char *strtok_r(char *restrict text, const char *restrict separators, char **restrict rest);

// The first line of /etc/services with a name or alias, or else with a port, which has the order
// of the network. Any protocol will do for NULL (`_fsi_get_service` in Libinfo).
static struct servent *find_service(const char *name, int port, const char *protocol) {
    struct host *host = thread_host();
    FILE *file = host ? fopen("/etc/services", "r") : NULL;
    if (!file) return NULL;
    struct servent *found = NULL, *entry = &host->service;
    while (!found && fgets(host->line, sizeof host->line, file)) {
        char *comment = strchr(host->line, '#'), *rest;
        if (comment) *comment = 0;
        entry->name = strtok_r(host->line, " \t\n", &rest);
        char *number = entry->name ? strtok_r(NULL, " \t\n", &rest) : NULL;
        entry->protocol = number ? strchr(number, '/') : NULL;
        if (!entry->protocol) continue;
        entry->protocol++;
        entry->port = __builtin_bswap16((uint16_t)strtol(number, NULL, 10));
        entry->aliases = host->service_aliases;
        _Bool matches = name ? !strcmp(entry->name, name) : entry->port == port;
        int count = 0;
        for (char *alias; count < MOST_ALIASES && (alias = strtok_r(NULL, " \t\n", &rest));) {
            matches |= name && !strcmp(alias, name);
            entry->aliases[count++] = alias;
        }
        entry->aliases[count] = NULL;
        if (matches && (!protocol || !strcmp(entry->protocol, protocol))) found = entry;
    }
    fclose(file);
    return found;
}
EXPORT struct servent *getservbyname(const char *name, const char *protocol) {
    return name ? find_service(name, 0, protocol) : NULL;
}
EXPORT struct servent *getservbyport(int port, const char *protocol) {
    return port ? find_service(NULL, port, protocol) : NULL;
}

// ---- Interfaces ----

struct ifaddrs {
    struct ifaddrs *next;
    char *name;
    unsigned flags;
    struct sockaddr *address, *netmask, *destination;
    void *data;
};
// An address in the host's answer. The counts are packets, bytes, errors and dropped packets,
// first received and then sent, multicasts and collisions.
struct found_interface {
    char name[16];
    uint32_t flags, counts[10];
    uint8_t addresses[3][36];
};
struct if_data {
    uint8_t type, type_length, physical, address_length, header_length, quotas[2], unused;
    uint32_t mtu, metric, speed, packets_in, errors_in, packets_out, errors_out, collisions,
        bytes_in, bytes_out, multicasts_in, multicasts_out, dropped_in, unknown, timings[2];
    int last_change[2];
    uint32_t reserved[4];
};
_Static_assert(sizeof(struct if_data) == 96, "the layout of macOS");
// One piece of memory for each entry, so that freeing it is simple.
struct interface_entry {
    struct ifaddrs entry;
    struct if_data data;
    struct found_interface found;
};

EXPORT void freeifaddrs(struct ifaddrs *list) {
    while (list) {
        struct ifaddrs *next = list->next;
        free(list);
        list = next;
    }
}
EXPORT int getifaddrs(struct ifaddrs **result) {
    void *answer;
    size_t size;
    if (get_answer(ask_host(INTERFACES, 0, 0, 0, 0, 0, 0).first, &answer, &size)) {
        errno = ENOMEM;
        return -1;
    }
    struct ifaddrs *list = NULL, **end = &list;
    const struct found_interface *all = answer;
    for (size_t i = 0; i < size / sizeof *all; i++) {
        struct interface_entry *new = calloc(1, sizeof *new);
        if (!new) {
            freeifaddrs(list);
            free(answer);
            errno = ENOMEM;
            return -1;
        }
        new->found = all[i];
        struct ifaddrs *entry = &new->entry;
        entry->name = new->found.name;
        entry->flags = new->found.flags;
        struct sockaddr **addresses[] = {&entry->address, &entry->netmask, &entry->destination};
        for (int j = 0; j < 3; j++) {
            uint8_t *address = new->found.addresses[j];
            if (address[0]) *addresses[j] = (struct sockaddr *)address;
        }
        if (entry->address->family == AF_LINK) {
            const struct sockaddr_dl *link = (struct sockaddr_dl *)entry->address;
            const uint32_t *counts = new->found.counts;
            new->data = (struct if_data){.type = link->type,
                                         .address_length = link->address_length,
                                         .packets_in = counts[0],
                                         .packets_out = counts[1],
                                         .bytes_in = counts[2],
                                         .bytes_out = counts[3],
                                         .errors_in = counts[4],
                                         .errors_out = counts[5],
                                         .dropped_in = counts[6],
                                         .multicasts_in = counts[8],
                                         .collisions = counts[9]};
            entry->data = &new->data;
        }
        *end = entry;
        end = &entry->next;
    }
    free(answer);
    *result = list;
    return 0;
}

// The link address of the interface with a name, or else with an index.
static unsigned find_interface(const char *name, unsigned index, char *result) {
    struct ifaddrs *list;
    unsigned found = 0;
    if (getifaddrs(&list)) return 0;
    for (struct ifaddrs *entry = list; entry && !found; entry = entry->next) {
        if (entry->address->family != AF_LINK) continue;
        unsigned this = ((struct sockaddr_dl *)entry->address)->index;
        if (name ? strcmp(entry->name, name) : this != index) continue;
        found = this;
        if (result) strlcpy(result, entry->name, 16);
    }
    freeifaddrs(list);
    if (!found) errno = ENXIO;
    return found;
}
EXPORT unsigned if_nametoindex(const char *name) { return find_interface(name, 0, NULL); }
EXPORT char *if_indextoname(unsigned index, char *name) {
    return find_interface(NULL, index, name) ? name : NULL;
}
