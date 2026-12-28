// Grand Central Dispatch. Its names in Swift are in Swift's Dispatch.apinotes.
#pragma once
#include <Block.h>
#include <_types.h>
#include <os/object.h>
#include <stdint.h>
#include <sys/qos.h>

#ifdef __OBJC__
// Objects come from the functions below, and never from `init`.
#define DISPATCH_CLASS(name)                                                                                           \
    OBJC_EXPORT @interface OS_dispatch_##name : OS_dispatch_object                                                     \
    - (instancetype)init __attribute__((availability(swift, unavailable, message = "Unavailable in Swift"))); \
    @end                                                                                                               \
    typedef OS_dispatch_##name *dispatch_##name##_t
#define DISPATCH_BRIDGE __bridge
#define DISPATCH_RETAINED __attribute__((ns_returns_retained))
__attribute__((weak_import)) OBJC_EXPORT @interface OS_dispatch_object : OS_object
@end
typedef OS_dispatch_object *dispatch_object_t;
@protocol OS_dispatch_source <NSObject>
@end
OBJC_EXPORT @interface OS_dispatch_source : OS_dispatch_object <OS_dispatch_source>
- (instancetype)init __attribute__((availability(swift, unavailable, message = "Unavailable in Swift")));
@end
typedef OS_dispatch_source<OS_dispatch_source> *dispatch_source_t;
// Every source has the protocols of all kinds.
#define DISPATCH_SOURCE_KIND(name)                                                                                     \
    @protocol OS_dispatch_source_##name <OS_dispatch_source>                                                           \
    @end                                                                                                               \
    @interface OS_dispatch_source () <OS_dispatch_source_##name>                                                       \
    @end
DISPATCH_SOURCE_KIND(mach_send)
DISPATCH_SOURCE_KIND(mach_recv)
DISPATCH_SOURCE_KIND(memorypressure)
DISPATCH_SOURCE_KIND(proc)
DISPATCH_SOURCE_KIND(read)
DISPATCH_SOURCE_KIND(signal)
DISPATCH_SOURCE_KIND(timer)
DISPATCH_SOURCE_KIND(data_add)
DISPATCH_SOURCE_KIND(data_or)
DISPATCH_SOURCE_KIND(data_replace)
DISPATCH_SOURCE_KIND(vnode)
DISPATCH_SOURCE_KIND(write)
#else
#define DISPATCH_CLASS(name) typedef struct dispatch_##name##_s *dispatch_##name##_t
#define DISPATCH_BRIDGE
#define DISPATCH_RETAINED
typedef void *dispatch_object_t;
typedef struct dispatch_source_s *dispatch_source_t;
#endif
DISPATCH_CLASS(queue);
DISPATCH_CLASS(queue_attr);
DISPATCH_CLASS(group);
DISPATCH_CLASS(semaphore);
DISPATCH_CLASS(data);
#ifdef __OBJC__
__attribute__((weak_import))
#endif
DISPATCH_CLASS(io);
typedef dispatch_queue_t dispatch_queue_global_t, dispatch_queue_main_t;

typedef intptr_t dispatch_once_t;
typedef uint64_t dispatch_time_t;
typedef qos_class_t dispatch_qos_class_t;
typedef long dispatch_queue_priority_t;
typedef int dispatch_fd_t;
typedef void (*dispatch_function_t)(void *_Nullable);
typedef void (^dispatch_block_t)(void);
#define DISPATCH_TIME_NOW ((dispatch_time_t)0)
#define DISPATCH_TIME_FOREVER (~(dispatch_time_t)0)
#define NSEC_PER_SEC 1000000000ull
#define NSEC_PER_MSEC 1000000ull
#define USEC_PER_SEC 1000000ull
#define NSEC_PER_USEC 1000ull
#define DISPATCH_ENUM(name, type)                                                                                      \
    enum __attribute__((enum_extensibility(open))) name : type;                                                        \
    typedef enum name name##_t;                                                                                        \
    enum name : type
#define DISPATCH_FLAGS(name, type)                                                                                     \
    enum __attribute__((flag_enum, enum_extensibility(open))) name : type;                                             \
    typedef enum name name##_t;                                                                                        \
    enum name : type

__BEGIN_DECLS
#pragma clang assume_nonnull begin
void dispatch_once(dispatch_once_t *once, void (__attribute__((noescape)) ^block)(void));
void dispatch_once_f(dispatch_once_t *once, void *_Nullable context, dispatch_function_t function);
void dispatch_retain(dispatch_object_t object), dispatch_release(dispatch_object_t object);
void *_Nullable dispatch_get_context(dispatch_object_t object);
void dispatch_set_context(dispatch_object_t object, void *_Nullable context);
void dispatch_set_target_queue(dispatch_object_t object, dispatch_queue_t _Nullable queue);
void dispatch_activate(dispatch_object_t object), dispatch_suspend(dispatch_object_t object), dispatch_resume(dispatch_object_t object);

// Queues
extern struct dispatch_queue_s _dispatch_main_q;
extern struct dispatch_queue_attr_s _dispatch_queue_attr_concurrent;
#define DISPATCH_QUEUE_CONCURRENT ((DISPATCH_BRIDGE dispatch_queue_attr_t)&_dispatch_queue_attr_concurrent)
static inline dispatch_queue_main_t dispatch_get_main_queue(void) {
    return (DISPATCH_BRIDGE dispatch_queue_main_t)&_dispatch_main_q;
}
dispatch_queue_global_t dispatch_get_global_queue(intptr_t identifier, uintptr_t flags);
DISPATCH_ENUM(dispatch_autorelease_frequency, unsigned long){DISPATCH_AUTORELEASE_FREQUENCY_INHERIT, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM, DISPATCH_AUTORELEASE_FREQUENCY_NEVER};
dispatch_queue_attr_t dispatch_queue_attr_make_initially_inactive(dispatch_queue_attr_t _Nullable attribute);
dispatch_queue_attr_t dispatch_queue_attr_make_with_autorelease_frequency(dispatch_queue_attr_t _Nullable attribute, dispatch_autorelease_frequency_t frequency);
dispatch_queue_attr_t dispatch_queue_attr_make_with_qos_class(dispatch_queue_attr_t _Nullable attribute, dispatch_qos_class_t qos, int priority);
DISPATCH_RETAINED dispatch_queue_t dispatch_queue_create_with_target(const char *_Nullable label, dispatch_queue_attr_t _Nullable attribute, dispatch_queue_t _Nullable target)
    __asm__("_dispatch_queue_create_with_target$V2");
DISPATCH_RETAINED dispatch_queue_t dispatch_queue_create(const char *_Nullable label, dispatch_queue_attr_t _Nullable attribute);
const char *dispatch_queue_get_label(dispatch_queue_t _Nullable queue);
dispatch_qos_class_t dispatch_queue_get_qos_class(dispatch_queue_t queue, int *_Nullable priority);
void dispatch_async(dispatch_queue_t queue, dispatch_block_t block);
void dispatch_async_f(dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_sync(dispatch_queue_t queue, __attribute__((noescape)) dispatch_block_t block);
void dispatch_barrier_async(dispatch_queue_t queue, dispatch_block_t block);
void dispatch_barrier_sync(dispatch_queue_t queue, __attribute__((noescape)) dispatch_block_t block);
void dispatch_apply(size_t count, dispatch_queue_t _Nullable queue, void (__attribute__((noescape)) ^block)(size_t index));
void dispatch_after(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block);
void dispatch_after_f(dispatch_time_t when, dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_queue_set_specific(dispatch_queue_t queue, const void *key, void *_Nullable context, dispatch_function_t _Nullable destructor);
void *_Nullable dispatch_queue_get_specific(dispatch_queue_t queue, const void *key), *_Nullable dispatch_get_specific(const void *key);
void dispatch_assert_queue(dispatch_queue_t queue) __asm__("_dispatch_assert_queue$V2");
void dispatch_assert_queue_not(dispatch_queue_t queue) __asm__("_dispatch_assert_queue_not$V2");
void dispatch_assert_queue_barrier(dispatch_queue_t queue);
__attribute__((noreturn)) void dispatch_main(void);

// Blocks
DISPATCH_FLAGS(dispatch_block_flags, unsigned long){
    DISPATCH_BLOCK_BARRIER = 1, DISPATCH_BLOCK_DETACHED = 2, DISPATCH_BLOCK_ASSIGN_CURRENT = 4,
    DISPATCH_BLOCK_NO_QOS_CLASS = 8, DISPATCH_BLOCK_INHERIT_QOS_CLASS = 16, DISPATCH_BLOCK_ENFORCE_QOS_CLASS = 32};
DISPATCH_RETAINED dispatch_block_t dispatch_block_create(dispatch_block_flags_t flags, dispatch_block_t block);
DISPATCH_RETAINED dispatch_block_t dispatch_block_create_with_qos_class(dispatch_block_flags_t flags, dispatch_qos_class_t qos, int priority, dispatch_block_t block);
void dispatch_block_perform(dispatch_block_flags_t flags, __attribute__((noescape)) dispatch_block_t block);
intptr_t dispatch_block_wait(dispatch_block_t block, dispatch_time_t timeout);
void dispatch_block_notify(dispatch_block_t block, dispatch_queue_t queue, dispatch_block_t notification);
void dispatch_block_cancel(dispatch_block_t block);
intptr_t dispatch_block_testcancel(dispatch_block_t block);

// Groups, semaphores and time
DISPATCH_RETAINED dispatch_group_t dispatch_group_create(void);
void dispatch_group_async(dispatch_group_t group, dispatch_queue_t queue, dispatch_block_t block);
intptr_t dispatch_group_wait(dispatch_group_t group, dispatch_time_t timeout);
void dispatch_group_notify(dispatch_group_t group, dispatch_queue_t queue, dispatch_block_t block);
void dispatch_group_enter(dispatch_group_t group), dispatch_group_leave(dispatch_group_t group);
DISPATCH_RETAINED dispatch_semaphore_t dispatch_semaphore_create(intptr_t value);
intptr_t dispatch_semaphore_wait(dispatch_semaphore_t semaphore, dispatch_time_t timeout);
intptr_t dispatch_semaphore_signal(dispatch_semaphore_t semaphore);
dispatch_time_t dispatch_time(dispatch_time_t when, int64_t nanoseconds);
dispatch_time_t dispatch_walltime(const struct timespec *_Nullable when, int64_t nanoseconds);

// Data
extern struct dispatch_data_s _dispatch_data_empty;
#define dispatch_data_empty ((DISPATCH_BRIDGE dispatch_data_t)&_dispatch_data_empty)
#define DISPATCH_DATA_DESTRUCTOR_DEFAULT NULL
extern const dispatch_block_t _dispatch_data_destructor_free, _dispatch_data_destructor_munmap;
typedef bool (^dispatch_data_applier_t)(dispatch_data_t region, size_t offset, const void *bytes, size_t size);
DISPATCH_RETAINED dispatch_data_t dispatch_data_create(const void *bytes, size_t size, dispatch_queue_t _Nullable queue, dispatch_block_t _Nullable destructor);
size_t dispatch_data_get_size(dispatch_data_t data);
DISPATCH_RETAINED dispatch_data_t dispatch_data_create_map(dispatch_data_t data, const void *_Nullable *_Nullable bytes, size_t *_Nullable size);
DISPATCH_RETAINED dispatch_data_t dispatch_data_create_concat(dispatch_data_t first, dispatch_data_t second);
DISPATCH_RETAINED dispatch_data_t dispatch_data_create_subrange(dispatch_data_t data, size_t offset, size_t length);
bool dispatch_data_apply(dispatch_data_t data, __attribute__((noescape)) dispatch_data_applier_t applier);
DISPATCH_RETAINED dispatch_data_t dispatch_data_copy_region(dispatch_data_t data, size_t location, size_t *offset);

// Channels. Idunn does not have them yet.
#define DISPATCH_NOT_THERE __attribute__((weak_import))
typedef unsigned long dispatch_io_type_t;
typedef unsigned long dispatch_io_close_flags_t, dispatch_io_interval_flags_t;
typedef void (^dispatch_io_handler_t)(bool done, dispatch_data_t _Nullable data, int error);
DISPATCH_NOT_THERE DISPATCH_RETAINED dispatch_io_t dispatch_io_create(dispatch_io_type_t type, dispatch_fd_t file, dispatch_queue_t queue, void (^cleanup)(int error));
DISPATCH_NOT_THERE DISPATCH_RETAINED dispatch_io_t dispatch_io_create_with_path(dispatch_io_type_t type, const char *path, int flags, mode_t mode, dispatch_queue_t queue, void (^cleanup)(int error));
DISPATCH_NOT_THERE DISPATCH_RETAINED dispatch_io_t dispatch_io_create_with_io(dispatch_io_type_t type, dispatch_io_t io, dispatch_queue_t queue, void (^cleanup)(int error));
DISPATCH_NOT_THERE void dispatch_io_read(dispatch_io_t channel, off_t offset, size_t length, dispatch_queue_t queue, dispatch_io_handler_t handler);
DISPATCH_NOT_THERE void dispatch_io_write(dispatch_io_t channel, off_t offset, dispatch_data_t data, dispatch_queue_t queue, dispatch_io_handler_t handler);
DISPATCH_NOT_THERE void dispatch_io_close(dispatch_io_t channel, dispatch_io_close_flags_t flags), dispatch_io_barrier(dispatch_io_t channel, dispatch_block_t block);
DISPATCH_NOT_THERE dispatch_fd_t dispatch_io_get_descriptor(dispatch_io_t channel);
DISPATCH_NOT_THERE void dispatch_io_set_high_water(dispatch_io_t channel, size_t size), dispatch_io_set_low_water(dispatch_io_t channel, size_t size);
DISPATCH_NOT_THERE void dispatch_io_set_interval(dispatch_io_t channel, uint64_t interval, dispatch_io_interval_flags_t flags);
DISPATCH_NOT_THERE void dispatch_read(dispatch_fd_t file, size_t length, dispatch_queue_t queue, void (^handler)(dispatch_data_t data, int error));
DISPATCH_NOT_THERE void dispatch_write(dispatch_fd_t file, dispatch_data_t data, dispatch_queue_t queue, void (^handler)(dispatch_data_t _Nullable data, int error));

// Sources
typedef const struct dispatch_source_type_s *dispatch_source_type_t;
#define DISPATCH_SOURCE_TYPE(name, symbol, ...)                                                                        \
    __VA_ARGS__ extern const struct dispatch_source_type_s _dispatch_source_type_##symbol;
DISPATCH_SOURCE_TYPE(DATA_ADD, data_add)
DISPATCH_SOURCE_TYPE(DATA_OR, data_or)
DISPATCH_SOURCE_TYPE(READ, read)
DISPATCH_SOURCE_TYPE(WRITE, write)
DISPATCH_SOURCE_TYPE(SIGNAL, signal, DISPATCH_NOT_THERE)
DISPATCH_SOURCE_TYPE(TIMER, timer)
DISPATCH_SOURCE_TYPE(DATA_REPLACE, data_replace, DISPATCH_NOT_THERE)
DISPATCH_SOURCE_TYPE(MACH_SEND, mach_send, DISPATCH_NOT_THERE)
DISPATCH_SOURCE_TYPE(MACH_RECV, mach_recv, DISPATCH_NOT_THERE)
DISPATCH_SOURCE_TYPE(MEMORYPRESSURE, memorypressure, DISPATCH_NOT_THERE)
DISPATCH_SOURCE_TYPE(PROC, proc, DISPATCH_NOT_THERE)
DISPATCH_SOURCE_TYPE(VNODE, vnode, DISPATCH_NOT_THERE)
#define DISPATCH_SOURCE_TYPE_DATA_ADD (&_dispatch_source_type_data_add)
#define DISPATCH_SOURCE_TYPE_DATA_OR (&_dispatch_source_type_data_or)
#define DISPATCH_SOURCE_TYPE_DATA_REPLACE (&_dispatch_source_type_data_replace)
#define DISPATCH_SOURCE_TYPE_READ (&_dispatch_source_type_read)
#define DISPATCH_SOURCE_TYPE_WRITE (&_dispatch_source_type_write)
#define DISPATCH_SOURCE_TYPE_SIGNAL (&_dispatch_source_type_signal)
#define DISPATCH_SOURCE_TYPE_TIMER (&_dispatch_source_type_timer)
#define DISPATCH_SOURCE_TYPE_MACH_SEND (&_dispatch_source_type_mach_send)
#define DISPATCH_SOURCE_TYPE_MACH_RECV (&_dispatch_source_type_mach_recv)
#define DISPATCH_SOURCE_TYPE_MEMORYPRESSURE (&_dispatch_source_type_memorypressure)
#define DISPATCH_SOURCE_TYPE_PROC (&_dispatch_source_type_proc)
#define DISPATCH_SOURCE_TYPE_VNODE (&_dispatch_source_type_vnode)
DISPATCH_RETAINED dispatch_source_t dispatch_source_create(dispatch_source_type_t type, uintptr_t handle, uintptr_t mask, dispatch_queue_t _Nullable queue);
void dispatch_source_set_event_handler(dispatch_source_t source, dispatch_block_t _Nullable handler);
void dispatch_source_set_event_handler_f(dispatch_source_t source, dispatch_function_t _Nullable handler);
void dispatch_source_set_cancel_handler(dispatch_source_t source, dispatch_block_t _Nullable handler);
void dispatch_source_set_registration_handler(dispatch_source_t source, dispatch_block_t _Nullable handler);
void dispatch_source_cancel(dispatch_source_t source);
intptr_t dispatch_source_testcancel(dispatch_source_t source);
uintptr_t dispatch_source_get_handle(dispatch_source_t source), dispatch_source_get_mask(dispatch_source_t source), dispatch_source_get_data(dispatch_source_t source);
void dispatch_source_merge_data(dispatch_source_t source, uintptr_t value);
void dispatch_source_set_timer(dispatch_source_t source, dispatch_time_t start, uint64_t interval, uint64_t leeway);
#pragma clang assume_nonnull end
__END_DECLS
