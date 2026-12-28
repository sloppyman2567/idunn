// os_log. The numbers of the levels are those of xnu's os/log.h, and the names for Swift
// those of Swift's os.apinotes.
#pragma once
#include <_types.h>
#include <os/object.h>
#include <stdarg.h>
#include <stdint.h>

#ifdef __OBJC__
__attribute__((swift_name("OSLog"))) OBJC_EXPORT @interface OS_os_log : OS_object
- (instancetype)init __attribute__((availability(swift, unavailable, message = "Unavailable in Swift")));
@end
typedef OS_os_log *os_log_t;
#define OS_LOG_RETAINED __attribute__((ns_returns_retained))
#define OS_LOG_GLOBAL(name) ((__bridge os_log_t)(void *)&name)
#else
typedef struct os_log_s *os_log_t;
#define OS_LOG_RETAINED
#define OS_LOG_GLOBAL(name) (&name)
#endif
typedef uint8_t os_log_type_t __attribute__((swift_wrapper(struct), swift_name("OSLogType")));
extern struct os_log_s _os_log_default, _os_log_disabled;
#define OS_LOG_DEFAULT OS_LOG_GLOBAL(_os_log_default)
#define OS_LOG_DISABLED OS_LOG_GLOBAL(_os_log_disabled)

__BEGIN_DECLS
OS_LOG_RETAINED os_log_t _Nonnull os_log_create(const char *_Nonnull subsystem, const char *_Nonnull category)
    __attribute__((swift_name("OSLog.init(__subsystem:category:)")));
bool os_log_type_enabled(os_log_t _Nonnull log, os_log_type_t type) __attribute__((swift_name("OSLog.isEnabled(self:type:)")));
void _os_log_impl(void *_Nullable image, os_log_t _Nonnull log, os_log_type_t type, const char *_Nonnull format,
                  uint8_t *_Nonnull values, uint32_t size);
__END_DECLS
