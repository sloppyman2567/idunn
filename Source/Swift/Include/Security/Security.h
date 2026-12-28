#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <MacTypes.h>
typedef struct CF_BRIDGED(id) __SecTrust *SecTrustRef;
OBJC_EXPORT __attribute__((weak_import)) CFStringRef _Nullable SecCopyErrorMessageString(OSStatus status, void *_Nullable reserved);
