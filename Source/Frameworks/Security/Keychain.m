// Passwords that a program saves: SecItemAdd, and the calls that find, change and delete them.
//
// Not every Linux desktop has a keychain, so they are in a property list, Library/Keychains/<program>.plist, that only the
// user can read. It is not encrypted. A program sees its own passwords only, as one without access groups does on iOS.
//
// The names and texts are those of SecItemConstants.c in Apple's Security, the errors those of SecBase.h, and what odd
// queries do is from SecItem.cpp there.
#include "../Foundation/PrivateList.h"

uint32_t dyld_get_active_platform(void);

enum {
    errSecUnimplemented = -4,
    errSecIO = -36,
    errSecParam = -50,
    errSecNotAvailable = -25291,
    errSecDuplicateItem = -25299,
    errSecItemNotFound = -25300,
    errSecNoSuchAttr = -25303,
};
enum { PLATFORM_IOS = 2 };

#define ITEM(name, value) EXPORT const void *const kSec##name = (__bridge const void *)@value
ITEM(Class, "class");
ITEM(ClassGenericPassword, "genp");
ITEM(ClassInternetPassword, "inet");
ITEM(AttrAccount, "acct");
ITEM(AttrService, "svce");
ITEM(AttrServer, "srvr");
ITEM(AttrSecurityDomain, "sdmn");
ITEM(AttrProtocol, "ptcl");
ITEM(AttrAuthenticationType, "atyp");
ITEM(AttrPort, "port");
ITEM(AttrPath, "path");
ITEM(AttrLabel, "labl");
ITEM(AttrDescription, "desc");
ITEM(AttrComment, "icmt");
ITEM(AttrCreator, "crtr");
ITEM(AttrType, "type");
ITEM(AttrIsInvisible, "invi");
ITEM(AttrIsNegative, "nega");
ITEM(AttrCreationDate, "cdat");
ITEM(AttrModificationDate, "mdat");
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
ITEM(UseDataProtectionKeychain, "nleg");
#undef ITEM

// ---- What a program asks for ----

@interface IdunnQuery : NSObject {
@package
    NSMutableDictionary *attributes; // with the class and whether it synchronizes
    NSData *data;
    BOOL is_password, any_sync, wants_data, wants_attributes, wants_all;
    NSUInteger limit;
}
@end
@implementation IdunnQuery
@end

static BOOL is_among(NSString *key, NSString *keys) { return [[keys componentsSeparatedByString:@" "] containsObject:key]; }
static BOOL is_true(id value) { return [value isKindOfClass:[NSNumber class]] && [value boolValue]; }

static int parse(NSDictionary *from, IdunnQuery *query) {
    NSString *kind = from[@"class"];
    if (![kind isKindOfClass:[NSString class]] || !is_among(kind, @"genp inet cert keys idnt")) return errSecParam;
    query->is_password = is_among(kind, @"genp inet");
    query->attributes = [NSMutableDictionary dictionaryWithObject:[kind copy] forKey:@"class"];
    query->limit = 1;
    NSString *known = [kind isEqual:@"genp"] ? @"svce gena" : @"srvr sdmn ptcl atyp port path";
    for (NSString *key in from) {
        id value = from[key];
        if ([key isEqual:@"class"]) continue;
        if ([key isEqual:@"v_Data"]) {
            query->data = [value isKindOfClass:[NSString class]] ? [value dataUsingEncoding:NSUTF8StringEncoding] : [value copy];
            if (![query->data isKindOfClass:[NSData class]]) return errSecParam;
        } else if ([key isEqual:@"m_Limit"]) {
            const BOOL is_number = [value isKindOfClass:[NSNumber class]];
            if (is_number ? [value integerValue] < 0 : ![value isKindOfClass:[NSString class]]) return errSecParam;
            query->wants_all = [value isEqual:@"m_LimitAll"];
            query->limit = is_number ? [value integerValue] : 1;
        } else if ([key isEqual:@"r_Data"]) {
            query->wants_data = is_true(value);
        } else if ([key isEqual:@"r_Attributes"]) {
            query->wants_attributes = is_true(value);
        } else if ([key isEqual:@"sync"]) {
            query->any_sync = [value isEqual:@"syna"];
        } else if (is_among(key, @"acct labl desc icmt crtr type invi nega cdat mdat agrp pdmn") || is_among(key, known)) {
            const BOOL fits = [value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSData class]] || [value isKindOfClass:[NSNumber class]] ||
                              [value isKindOfClass:[NSDate class]];
            if (!fits) return errSecParam;
            query->attributes[key] = [value copy];
        } else if ([key hasPrefix:@"r_"]) {
            if (is_true(value)) return errSecUnimplemented;
        } else if ([key isEqual:@"u_ItemList"] || [key isEqual:@"accc"] || [key hasPrefix:@"m_"] || [key hasPrefix:@"v_"]) {
            // Without it the query would mean more passwords, and it may be one that deletes.
            return errSecUnimplemented;
        } else if (![key isEqual:@"nleg"] && ![key hasPrefix:@"u_"]) {
            return errSecNoSuchAttr;
        }
    }
    const BOOL syncs = is_true(from[@"sync"]);
    if (syncs) query->attributes[@"sync"] = @YES;
    // kSecAttrAccessGroup's page: on a Mac these count only for the data protection keychain.
    if (!syncs && !is_true(from[@"nleg"]) && dyld_get_active_platform() != PLATFORM_IOS) [query->attributes removeObjectsForKeys:@[ @"agrp", @"pdmn" ]];
    return 0;
}

static BOOL matches(NSDictionary *item, IdunnQuery *query) {
    if (!query->any_sync && is_true(item[@"sync"]) != is_true(query->attributes[@"sync"])) return NO;
    for (NSString *key in query->attributes) {
        if (![query->attributes[key] isEqual:item[key]]) return NO;
    }
    return YES;
}
// Whether a keychain cannot have both (errSecDuplicateItem's page).
static BOOL is_same_item(NSDictionary *left, NSDictionary *right) {
    for (NSString *key in [@"class acct svce srvr sdmn ptcl atyp port path agrp sync" componentsSeparatedByString:@" "]) {
        const id a = left[key], b = right[key];
        if (a != b && ![(a ? a : @"") isEqual:b ? b : @""]) return NO;
    }
    return YES;
}
static id result_for(NSDictionary *item, IdunnQuery *query) {
    NSData *data = item[@"v_Data"] ? item[@"v_Data"] : [NSData data];
    if (!query->wants_attributes) return query->wants_data ? data : nil;
    NSMutableDictionary *result = [item mutableCopy];
    result[@"v_Data"] = query->wants_data ? data : nil;
    return [result copy];
}

// ---- The file ----

#define FOLDER @"Keychains"
static NSMutableArray *load(void) { return idunn_private_list(FOLDER, idunn_private_name()); }
static int change(int (^work)(NSMutableArray *items)) {
    const int status = idunn_change_private_list(FOLDER, idunn_private_name(), work);
    return status == PRIVATE_LIST_NO_FOLDER ? errSecNotAvailable : status == PRIVATE_LIST_BROKEN ? errSecIO : status;
}

// ---- What a program calls ----

EXPORT int SecItemCopyMatching(NSDictionary *from, const void **result) {
    if (result) *result = NULL;
    // A program for iOS may only ask whether there is one.
    if (!from || (!result && dyld_get_active_platform() != PLATFORM_IOS)) return errSecParam;
    IdunnQuery *query = [IdunnQuery new];
    const int status = parse(from, query);
    if (status) return status;
    // Not all of them with their data, because each could ask the user (SecItemCopyMatching's page).
    if (query->is_password && query->wants_all && query->wants_data) return errSecParam;
    NSArray *items = load();
    if (!items) return errSecIO;
    NSMutableArray *found = [NSMutableArray array];
    BOOL is_there = NO;
    for (NSDictionary *item in items) {
        if (!query->wants_all && found.count >= query->limit) break;
        if (!matches(item, query)) continue;
        is_there = YES;
        const id object = result_for(item, query);
        if (!object) break;
        [found addObject:object];
    }
    if (!is_there) return errSecItemNotFound;
    if (result && found.count) *result = (__bridge_retained const void *)(query->wants_all || query->limit > 1 ? [found copy] : found[0]);
    return 0;
}
EXPORT int SecItemAdd(NSDictionary *attributes, const void **result) {
    if (result) *result = NULL;
    if (!attributes) return errSecParam;
    IdunnQuery *query = [IdunnQuery new];
    int status = parse(attributes, query);
    if (status) return status;
    if (!query->is_password) return errSecUnimplemented;
    if (query->any_sync) return errSecParam;
    NSMutableDictionary *item = query->attributes;
    item[@"cdat"] = item[@"mdat"] = [NSDate date];
    item[@"v_Data"] = query->data;
    status = change(^int(NSMutableArray *items) {
        for (NSDictionary *each in items) {
            if (is_same_item(each, item)) return errSecDuplicateItem;
        }
        [items addObject:item];
        return 0;
    });
    const id object = result && !status ? result_for(item, query) : nil;
    if (object) *result = (__bridge_retained const void *)object;
    return status;
}
EXPORT int SecItemUpdate(NSDictionary *from, NSDictionary *changes) {
    if (!from || !changes) return errSecParam;
    IdunnQuery *query = [IdunnQuery new], *wanted = [IdunnQuery new];
    int status = parse(from, query);
    if (status) return status;
    for (NSString *key in changes) {
        // "Only real keychain attributes are permitted".
        if (![key isEqual:@"v_Data"] && ([key isEqual:@"class"] || [key hasPrefix:@"m_"] || [key hasPrefix:@"r_"] || [key hasPrefix:@"u_"] || [key hasPrefix:@"v_"])) {
            return errSecParam;
        }
    }
    NSMutableDictionary *all = [changes mutableCopy];
    all[@"class"] = query->attributes[@"class"];
    if (from[@"nleg"]) all[@"nleg"] = from[@"nleg"];
    if ((status = parse(all, wanted))) return status;
    if (wanted->any_sync) return errSecParam;
    return change(^int(NSMutableArray *items) {
        BOOL is_there = NO;
        for (NSUInteger i = 0; i < items.count; i++) {
            if (!matches(items[i], query)) continue;
            is_there = YES;
            NSMutableDictionary *item = [items[i] mutableCopy];
            [item addEntriesFromDictionary:wanted->attributes];
            if (changes[@"sync"] && !is_true(changes[@"sync"])) [item removeObjectForKey:@"sync"];
            if (wanted->data) item[@"v_Data"] = wanted->data;
            item[@"mdat"] = [NSDate date];
            for (NSUInteger other = 0; other < items.count; other++) {
                if (other != i && is_same_item(items[other], item)) return errSecDuplicateItem;
            }
            items[i] = item;
        }
        return is_there ? 0 : errSecItemNotFound;
    });
}
EXPORT int SecItemDelete(NSDictionary *from) {
    if (!from) return errSecParam;
    IdunnQuery *query = [IdunnQuery new];
    const int status = parse(from, query);
    if (status) return status;
    return change(^int(NSMutableArray *items) {
        const NSUInteger before = items.count;
        for (NSUInteger i = before; i-- > 0;) {
            if (matches(items[i], query)) [items removeObjectAtIndex:i];
        }
        return items.count < before ? 0 : errSecItemNotFound;
    });
}
