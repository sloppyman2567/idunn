#pragma once
#include <_types.h>
enum qos_class : unsigned {
    QOS_CLASS_USER_INTERACTIVE = 0x21,
    QOS_CLASS_USER_INITIATED = 0x19,
    QOS_CLASS_DEFAULT = 0x15,
    QOS_CLASS_UTILITY = 0x11,
    QOS_CLASS_BACKGROUND = 0x09,
    QOS_CLASS_UNSPECIFIED = 0
};
// Swift shows a plain enumeration as a structure and constants, and its library counts on it.
typedef enum qos_class qos_class_t;
#define QOS_MIN_RELATIVE_PRIORITY (-15)
__BEGIN_DECLS
qos_class_t qos_class_self(void);
__END_DECLS
