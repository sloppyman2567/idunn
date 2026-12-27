#pragma once
#include <_types.h>
struct mach_timebase_info {
    uint32_t numer, denom;
};
typedef struct mach_timebase_info mach_timebase_info_data_t, *mach_timebase_info_t;
__BEGIN_DECLS
int mach_timebase_info(mach_timebase_info_t info);
uint64_t mach_absolute_time(void);
__END_DECLS
