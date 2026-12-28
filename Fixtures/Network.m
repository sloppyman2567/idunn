// Idunn's Network framework. Prints each update of a path monitor, and ends after as
// many as the first argument says. Tests/Network.rs changes the network meanwhile.
#include "../Source/Frameworks/Network/Network.h"

int printf(const char *pattern, ...), fflush(void *file);
int atoi(const char *text);
void exit(int code);
unsigned alarm(unsigned seconds);
id dispatch_queue_create(const char *name, id attribute) __attribute__((ns_returns_retained));
uint64_t dispatch_time(uint64_t when, int64_t delta);
void dispatch_after(uint64_t when, id queue, void (^block)(void));
void dispatch_main(void) __attribute__((noreturn));

#define CHECK(...)                                                                                 \
    do {                                                                                           \
        if (!(__VA_ARGS__)) {                                                                      \
            printf("line %d: %s\n", __LINE__, #__VA_ARGS__);                                       \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)

int main(int count, char **arguments) {
    @autoreleasepool {
        CHECK(count == 2);
        alarm(30);
        CHECK(!nw_interface_create_with_name("../net/lo") && !nw_interface_create_with_name("none"));
        nw_interface_t loopback = nw_interface_create_with_name("lo");
        CHECK(loopback && nw_interface_get_type(loopback) == nw_interface_type_loopback);
        nw_interface_t same = nw_interface_create_with_index(nw_interface_get_index(loopback));
        CHECK(!strcmp(nw_interface_get_name(same), "lo"));

        id queue = dispatch_queue_create("paths", nil);
        // Cancelled before it starts, and never told about anything.
        nw_path_monitor_t idle = nw_path_monitor_create();
        nw_path_monitor_set_update_handler(idle, ^(nw_path_t path) { CHECK(!path); });
        nw_path_monitor_set_queue(idle, queue);
        nw_path_monitor_cancel(idle);
        nw_path_monitor_start(idle);
        // Nothing leads out over the loopback.
        nw_path_monitor_t inside = nw_path_monitor_create_with_type(nw_interface_type_loopback);
        nw_path_monitor_set_queue(inside, queue);
        nw_path_monitor_set_update_handler(inside, ^(nw_path_t path) { CHECK(nw_path_get_status(path) == nw_path_status_unsatisfied); });
        nw_path_monitor_start(inside);

        // A handler that comes after the first look is still told.
        static BOOL is_told;
        nw_path_monitor_t late = nw_path_monitor_create_with_type(nw_interface_type_loopback);
        nw_path_monitor_set_queue(late, queue);
        nw_path_monitor_start(late);
        dispatch_after(dispatch_time(0, 1000000000), queue, ^{
            nw_path_monitor_set_update_handler(late, ^(nw_path_t path) { is_told = YES; });
        });

        int all = atoi(arguments[1]);
        __block int left = all;
        nw_path_monitor_t monitor = nw_path_monitor_create();
        nw_path_monitor_set_queue(monitor, queue);
        nw_path_monitor_set_cancel_handler(monitor, ^{ exit(42); });
        nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
            CHECK(left > 0 && nw_path_is_equal(path, path) && !nw_path_copy_effective_remote_endpoint(path));
            printf("%s%s%s", nw_path_get_status(path) == nw_path_status_satisfied ? "online" : "offline",
                   nw_path_has_ipv4(path) ? " ipv4" : "", nw_path_has_ipv6(path) ? " ipv6" : "");
            nw_path_enumerate_interfaces(path, ^(nw_interface_t interface) {
                CHECK(nw_path_uses_interface_type(path, nw_interface_get_type(interface)));
                printf(" %s:%d", nw_interface_get_name(interface), nw_interface_get_type(interface));
                return YES;
            });
            printf("\n");
            fflush(NULL);
            if (--left) return;
            CHECK(is_told || all == 1);
            nw_path_monitor_cancel(monitor);
        });
        nw_path_monitor_start(monitor);
        nw_path_monitor_start(monitor);
    }
    dispatch_main();
}
