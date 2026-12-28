// Saved passwords, in the home folder that the test makes. Expected values are those of Apple's pages of SecItemAdd,
// SecItemCopyMatching, SecItemUpdate, SecItemDelete and errSecDuplicateItem, and of SecItem.cpp and SecBase.h in
// Apple's Security. The first argument says what to do. Returns 42, or 1 after printing the line of the failed check.
#include "../Source/Frameworks/Foundation/Foundation.h"

int printf(const char *pattern, ...);
extern id const kSecClass, kSecClassGenericPassword, kSecClassInternetPassword, kSecAttrAccount, kSecAttrService, kSecAttrServer, kSecAttrPort, kSecAttrLabel,
    kSecAttrAccessible, kSecAttrAccessibleAfterFirstUnlock, kSecAttrSynchronizable, kSecAttrSynchronizableAny, kSecAttrModificationDate, kSecMatchLimit,
    kSecMatchLimitAll, kSecReturnData, kSecReturnAttributes, kSecReturnRef, kSecValueData;
int SecItemAdd(NSDictionary *attributes, id __strong *result);
int SecItemCopyMatching(NSDictionary *query, id __strong *result);
int SecItemUpdate(NSDictionary *query, NSDictionary *changes);
int SecItemDelete(NSDictionary *query);
enum { UNIMPLEMENTED = -4, IO_ERROR = -36, PARAMETER = -50, DUPLICATE = -25299, NOT_FOUND = -25300, NO_ATTRIBUTE = -25303 };

#define CHECK(...)                                                                                 \
    if (!(__VA_ARGS__)) return __LINE__

static NSData *data(NSString *text) { return [text dataUsingEncoding:NSUTF8StringEncoding]; }
static NSMutableDictionary *login(NSString *name) {
    return [@{kSecClass: kSecClassGenericPassword, kSecAttrAccount: name} mutableCopy];
}
static NSMutableDictionary *with(NSMutableDictionary *query, id key, id value) {
    query[key] = value;
    return query;
}
static NSString *password(NSMutableDictionary *query) {
    id found = nil;
    if (SecItemCopyMatching(with(query, kSecReturnData, @YES), &found)) return nil;
    return [[NSString alloc] initWithData:found encoding:NSUTF8StringEncoding];
}
static NSUInteger count(NSMutableDictionary *query) {
    id found = nil;
    query[kSecMatchLimit] = kSecMatchLimitAll;
    return SecItemCopyMatching(with(query, kSecReturnAttributes, @YES), &found) ? 0 : [found count];
}

static int first(void) {
    id found = @1;
    CHECK(SecItemCopyMatching(login(@"a"), &found) == NOT_FOUND && !found && SecItemDelete(login(@"a")) == NOT_FOUND);
    // As Roblox does it: with a time when it can be read, which does not count on a Mac.
    NSMutableDictionary *item = with(with(login(@"a"), kSecValueData, data(@"one")), kSecAttrAccessible, kSecAttrAccessibleAfterFirstUnlock);
    CHECK(!SecItemAdd(item, NULL) && SecItemAdd(item, NULL) == DUPLICATE);
    CHECK([password(login(@"a")) isEqual:@"one"]);
    // The data does not say which password it is.
    item[kSecValueData] = data(@"two");
    CHECK(!SecItemDelete(item) && !password(login(@"a")) && !SecItemAdd(item, &found) && !found);
    CHECK([password(login(@"a")) isEqual:@"two"]);

    // The same name for another service, and a server's.
    CHECK(!SecItemAdd(with(with(login(@"a"), kSecAttrService, @"mail"), kSecValueData, @"text"), NULL));
    CHECK([password(with(login(@"a"), kSecAttrService, @"mail")) isEqual:@"text"] && count(login(@"a")) == 2);
    NSMutableDictionary *server = [@{kSecClass: kSecClassInternetPassword, kSecAttrServer: @"example.com", kSecAttrPort: @80} mutableCopy];
    CHECK(!SecItemAdd(server, NULL) && !SecItemAdd(with(server, kSecAttrPort, @443), NULL) && SecItemAdd(server, NULL) == DUPLICATE);

    // Several results at once.
    found = nil;
    NSMutableDictionary *query = with(with(with(login(@"a"), kSecAttrService, @"mail"), kSecReturnData, @YES), kSecReturnAttributes, @YES);
    CHECK(!SecItemCopyMatching(query, &found) && [found[kSecValueData] isEqual:data(@"text")] && [found[kSecAttrAccount] isEqual:@"a"] && found[kSecAttrModificationDate]);
    CHECK(!SecItemCopyMatching(with(login(@"a"), kSecReturnAttributes, @YES), &found) && !found[kSecValueData]);
    CHECK(!SecItemCopyMatching(with(with(login(@"a"), kSecReturnData, @YES), kSecMatchLimit, @2), &found) && [found isKindOfClass:[NSArray class]] && [found count] == 2);
    CHECK(SecItemCopyMatching(with(with(login(@"a"), kSecReturnData, @YES), kSecMatchLimit, kSecMatchLimitAll), &found) == PARAMETER && !found);

    // One that synchronizes is another password, and only comes if it is asked for.
    CHECK(!SecItemAdd(with(with(login(@"a"), kSecAttrSynchronizable, @YES), kSecValueData, data(@"cloud")), NULL) && count(login(@"a")) == 2);
    CHECK([password(with(login(@"a"), kSecAttrSynchronizable, @YES)) isEqual:@"cloud"] && count(with(login(@"a"), kSecAttrSynchronizable, kSecAttrSynchronizableAny)) == 3);

    // Changes.
    CHECK(!SecItemUpdate(with(login(@"a"), kSecAttrService, @"mail"), @{kSecValueData: data(@"new"), kSecAttrLabel: @"Mail"}));
    CHECK([password(with(login(@"a"), kSecAttrLabel, @"Mail")) isEqual:@"new"] && [password(with(login(@"a"), kSecAttrSynchronizable, @YES)) isEqual:@"cloud"]);
    CHECK(SecItemUpdate(login(@"b"), @{kSecAttrLabel: @"b"}) == NOT_FOUND && SecItemUpdate(login(@"a"), @{kSecReturnData: @YES}) == PARAMETER);
    CHECK(!SecItemAdd(with(login(@"b"), kSecAttrService, @"mail"), NULL));
    CHECK(SecItemUpdate(with(login(@"b"), kSecAttrService, @"mail"), @{kSecAttrAccount: @"a"}) == DUPLICATE && count(login(@"b")) == 1);

    // What cannot be done must not mean something else, least of all here.
    CHECK(SecItemDelete(with(login(@"a"), @"m_ItemList", @[])) == UNIMPLEMENTED && SecItemDelete(with(login(@"a"), @"nobody", @1)) == NO_ATTRIBUTE && count(login(@"a")) == 2);
    CHECK(SecItemCopyMatching(with(login(@"a"), kSecReturnRef, @YES), &found) == UNIMPLEMENTED && SecItemCopyMatching(login(@"a"), NULL) == PARAMETER);
    CHECK(SecItemAdd(@{kSecAttrAccount: @"a"}, NULL) == PARAMETER && SecItemAdd(NULL, NULL) == PARAMETER && SecItemAdd(with(login(@"c"), kSecValueData, @1), NULL) == PARAMETER);
    CHECK(SecItemAdd(@{kSecClass: @"cert"}, NULL) == UNIMPLEMENTED && SecItemCopyMatching(@{kSecClass: @"cert"}, &found) == NOT_FOUND);
    return 0;
}
static int second(void) {
    CHECK([password(login(@"a")) isEqual:@"two"] && count(login(@"a")) == 2 && count([@{kSecClass: kSecClassInternetPassword} mutableCopy]) == 2);
    CHECK(!SecItemDelete(login(@"a")) && !count(login(@"a")) && [password(with(login(@"a"), kSecAttrSynchronizable, @YES)) isEqual:@"cloud"]);
    return 0;
}
// Another program with the same name does the same at the same time.
static int many(NSString *prefix) {
    for (int i = 0; i < 25; i++) {
        NSMutableDictionary *item = with(login([prefix stringByAppendingFormat:@"%d", i]), kSecAttrLabel, @"many");
        CHECK(!SecItemAdd(item, NULL));
    }
    return 0;
}
static int broken(void) {
    id found = nil;
    CHECK(SecItemCopyMatching(login(@"a"), &found) == IO_ERROR && SecItemAdd(login(@"z"), NULL) == IO_ERROR);
    return 0;
}

int main(int arguments, const char **argument) {
    @autoreleasepool {
        NSString *what = [NSString stringWithUTF8String:argument[1]];
        int line = [what isEqual:@"first"]    ? first()
                   : [what isEqual:@"second"] ? second()
                   : [what isEqual:@"count"]  ? (count(with([@{kSecClass: kSecClassGenericPassword} mutableCopy], kSecAttrLabel, @"many")) == 50 ? 0 : __LINE__)
                   : [what isEqual:@"broken"] ? broken()
                                              : many(what);
        if (line) printf("line %d\n", line);
        return line ? 1 : 42;
    }
}
