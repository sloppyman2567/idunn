// The part of Security.framework available to the guest. Use libSystem's
// system random source. There is no keychain service.
#include "../Foundation/Foundation.h"

int CCRandomGenerateBytes(void *bytes, size_t count);
enum { errSecParam = -50, errSecNotAvailable = -25291 };

EXPORT const void *const kSecRandomDefault = NULL;
EXPORT int SecRandomCopyBytes(const void *random, size_t count, void *bytes) {
    if (random != kSecRandomDefault || (!bytes && count)) return errSecParam;
    return CCRandomGenerateBytes(bytes, count);
}

// Public dictionary keys and values from Security's SecItemConstants.c.
#define ITEM(name, value) EXPORT const void *const kSec##name = (__bridge const void *)@value
ITEM(Class, "class");
ITEM(ClassGenericPassword, "genp");
ITEM(ClassInternetPassword, "inet");
ITEM(AttrAccount, "acct");
ITEM(AttrService, "svce");
ITEM(AttrServer, "srvr");
ITEM(AttrLabel, "labl");
ITEM(AttrGeneric, "gena");
ITEM(AttrAccessGroup, "agrp");
ITEM(AttrSynchronizable, "sync");
ITEM(AttrSynchronizableAny, "syna");
ITEM(AttrAccessible, "pdmn");
ITEM(AttrAccessibleWhenUnlocked, "ak");
ITEM(AttrAccessibleAfterFirstUnlock, "ck");
ITEM(AttrAccessibleAlways, "dk");
ITEM(AttrAccessibleWhenUnlockedThisDeviceOnly, "aku");
ITEM(AttrAccessibleAfterFirstUnlockThisDeviceOnly, "cku");
ITEM(AttrAccessibleAlwaysThisDeviceOnly, "dku");
ITEM(AttrAccessibleWhenPasscodeSetThisDeviceOnly, "akpu");
ITEM(MatchLimit, "m_Limit");
ITEM(MatchLimitOne, "m_LimitOne");
ITEM(MatchLimitAll, "m_LimitAll");
ITEM(ReturnData, "r_Data");
ITEM(ReturnAttributes, "r_Attributes");
ITEM(ReturnRef, "r_Ref");
ITEM(ReturnPersistentRef, "r_PersistentRef");
ITEM(ValueData, "v_Data");
#undef ITEM

EXPORT int SecItemCopyMatching(const void *query, const void **result) {
    if (result) *result = NULL;
    return query ? errSecNotAvailable : errSecParam;
}
EXPORT int SecItemAdd(const void *attributes, const void **result) {
    if (result) *result = NULL;
    return attributes ? errSecNotAvailable : errSecParam;
}
EXPORT int SecItemUpdate(const void *query, const void *changes) {
    return query && changes ? errSecNotAvailable : errSecParam;
}
EXPORT int SecItemDelete(const void *query) {
    return query ? errSecNotAvailable : errSecParam;
}
