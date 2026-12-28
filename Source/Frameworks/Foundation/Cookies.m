// Cookies, as in RFC 6265. The names of properties and what a program can leave out are from
// swift-corelibs-foundation's HTTPCookie.swift and HTTPCookieStorage.swift.
#include "PrivateList.h"

size_t strspn(const char *text, const char *accepted);
int atoi(const char *text);

NSString *const NSHTTPCookieName = @"Name";
NSString *const NSHTTPCookieValue = @"Value";
NSString *const NSHTTPCookieOriginURL = @"OriginURL";
NSString *const NSHTTPCookieVersion = @"Version";
NSString *const NSHTTPCookieDomain = @"Domain";
NSString *const NSHTTPCookiePath = @"Path";
NSString *const NSHTTPCookieSecure = @"Secure";
NSString *const NSHTTPCookieExpires = @"Expires";
NSString *const NSHTTPCookieComment = @"Comment";
NSString *const NSHTTPCookieCommentURL = @"CommentURL";
NSString *const NSHTTPCookieDiscard = @"Discard";
NSString *const NSHTTPCookieMaximumAge = @"Max-Age";
NSString *const NSHTTPCookiePort = @"Port";
NSString *const NSHTTPCookieSameSitePolicy = @"SameSite";
NSString *const NSHTTPCookieSameSiteLax = @"lax";
NSString *const NSHTTPCookieSameSiteStrict = @"strict";
NSString *const NSHTTPCookieManagerAcceptPolicyChangedNotification = @"NSHTTPCookieManagerAcceptPolicyChangedNotification";
NSString *const NSHTTPCookieManagerCookiesChangedNotification = @"NSHTTPCookieManagerCookiesChangedNotification";
#define HTTP_ONLY @"HttpOnly"

static NSString *trim(NSString *text) {
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

// RFC 6265, 5.1.1: the parts of a date come in any order, with nearly anything between them.
static NSDate *cookie_date(NSString *text) {
    static const char MONTHS[] = "janfebmaraprmayjunjulaugsepoctnovdec";
    int day = 0, month = 0, year = -1, hour = -1, minute = 0, second = 0;
    const char *at = text.lowercaseString.UTF8String;
    while (at && *at) {
        size_t size = strspn(at, "0123456789:abcdefghijklmnopqrstuvwxyz");
        if (!size) {
            at++;
            continue;
        }
        int digits = (int)strspn(at, "0123456789");
        if (hour < 0 && digits && at[digits] == ':') {
            const char *rest = at;
            int parts[3] = {0};
            for (int i = 0; i < 3 && rest; i++) {
                parts[i] = atoi(rest);
                rest = strchr(rest, ':');
                if (rest) rest++;
            }
            hour = parts[0];
            minute = parts[1];
            second = parts[2];
        } else if (!day && (digits == 1 || digits == 2)) {
            day = atoi(at);
        } else if (year < 0 && (digits == 2 || digits == 4)) {
            year = atoi(at);
            if (year < 70) year += 2000;
            if (year < 100) year += 1900;
        } else if (!month && !digits && size >= 3) {
            for (int i = 0; i < 12; i++) {
                if (!strncmp(at, MONTHS + 3 * i, 3)) month = i + 1;
            }
        }
        at += size;
    }
    if (day < 1 || day > 31 || !month || year < 1601 || hour < 0 || hour > 23 || minute > 59 || second > 59) return nil;
    long long seconds = idunn_days(year, month, day) * 86400 + hour * 3600 + minute * 60 + second;
    return [NSDate dateWithTimeIntervalSince1970:(double)seconds];
}

@implementation NSHTTPCookie {
    @package
    NSDate *created;
}
+ (instancetype)cookieWithProperties:(NSDictionary *)properties {
    return [[self alloc] initWithProperties:properties];
}
- (instancetype)initWithProperties:(NSDictionary *)properties {
    if (!(self = [super init])) return nil;
    NSString *(^text)(NSString *) = ^NSString *(NSString *key) {
        id value = properties[key];
        return [value isKindOfClass:[NSString class]] ? value : [value isKindOfClass:[NSNumber class]] ? [value stringValue] : nil;
    };
    id origin = properties[NSHTTPCookieOriginURL];
    if ([origin isKindOfClass:[NSString class]]) origin = [NSURL URLWithString:origin];
    _name = text(NSHTTPCookieName);
    _value = text(NSHTTPCookieValue);
    _path = text(NSHTTPCookiePath);
    _domain = (text(NSHTTPCookieDomain) ?: [origin host]).lowercaseString;
    if (!_name.length || !_value || !_path.length || !_domain.length) return nil;
    created = [NSDate date];
    _version = (NSUInteger)text(NSHTTPCookieVersion).integerValue;
    _isSecure = properties[NSHTTPCookieSecure] && ![text(NSHTTPCookieSecure) isEqualToString:@"0"] &&
                [text(NSHTTPCookieSecure) caseInsensitiveCompare:@"FALSE"] != NSOrderedSame;
    _isHTTPOnly = properties[HTTP_ONLY] != nil;
    _comment = text(NSHTTPCookieComment);
    id comment_url = properties[NSHTTPCookieCommentURL];
    _commentURL = [comment_url isKindOfClass:[NSString class]] ? [NSURL URLWithString:comment_url] : comment_url;
    _sameSitePolicy = text(NSHTTPCookieSameSitePolicy).lowercaseString;
    if (text(NSHTTPCookiePort)) {
        NSMutableArray *ports = [NSMutableArray array];
        for (NSString *port in [text(NSHTTPCookiePort) componentsSeparatedByString:@","]) [ports addObject:@(port.integerValue)];
        _portList = ports;
    }
    // Max-Age counts more than Expires.
    id expires = properties[NSHTTPCookieExpires];
    if (text(NSHTTPCookieMaximumAge)) {
        _expiresDate = [created dateByAddingTimeInterval:text(NSHTTPCookieMaximumAge).doubleValue];
    } else {
        _expiresDate = [expires isKindOfClass:[NSString class]] ? cookie_date(expires) : expires;
    }
    BOOL discards = [text(NSHTTPCookieDiscard) caseInsensitiveCompare:@"TRUE"] == NSOrderedSame && text(NSHTTPCookieDiscard);
    _isSessionOnly = discards || !_expiresDate;
    NSMutableDictionary *all = [properties mutableCopy];
    all[NSHTTPCookieDomain] = _domain;
    all[NSHTTPCookieVersion] = @(_version);
    all[NSHTTPCookieDiscard] = _isSessionOnly ? @"TRUE" : @"FALSE";
    if (_expiresDate) all[NSHTTPCookieExpires] = _expiresDate;
    _properties = [all copy];
    return self;
}
- (NSUInteger)hash {
    return _name.hash ^ _domain.hash ^ _path.hash;
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[NSHTTPCookie class]]) return NO;
    NSHTTPCookie *other = object;
    return [_name isEqual:other.name] && [_value isEqual:other.value] && [_domain isEqual:other.domain] && [_path isEqual:other.path];
}
- (NSString *)description {
    return [NSString stringWithFormat:@"<NSHTTPCookie name:%@ value:%@ expiresDate:%@ sessionOnly:%@ domain:%@ path:%@ isSecure:%@>",
                                      _name, _value, _expiresDate, _isSessionOnly ? @"TRUE" : @"FALSE", _domain, _path,
                                      _isSecure ? @"TRUE" : @"FALSE"];
}

// A domain with a dot in front is for all computers in it, and one without only for itself.
static BOOL domain_fits(NSString *domain, NSString *host) {
    if (![domain hasPrefix:@"."]) return [host isEqualToString:domain];
    return [host hasSuffix:domain] || [host isEqualToString:[domain substringFromIndex:1]];
}
// RFC 6265, 5.1.4
static BOOL path_fits(NSString *folder, NSString *path) {
    if (!path.length) path = @"/";
    return [path hasPrefix:folder] &&
           (path.length == folder.length || [folder hasSuffix:@"/"] || [path characterAtIndex:folder.length] == '/');
}

NSArray *idunn_cookies(NSArray *lines, NSURL *url) {
    NSMutableArray *cookies = [NSMutableArray array];
    NSString *host = url.host.lowercaseString;
    for (NSString *line in host.length ? lines : nil) {
        NSArray *parts = [line componentsSeparatedByString:@";"];
        NSMutableDictionary *properties = [NSMutableDictionary dictionary];
        for (NSUInteger i = 0; i < parts.count; i++) {
            NSRange equals = [parts[i] rangeOfString:@"="];
            BOOL has_value = equals.location != NSNotFound;
            NSString *name = trim(has_value ? [parts[i] substringToIndex:equals.location] : parts[i]);
            NSString *value = has_value ? trim([parts[i] substringFromIndex:equals.location + 1]) : @"";
            if (i == 0) {
                if (!has_value) break;
                properties[NSHTTPCookieName] = name;
                properties[NSHTTPCookieValue] = value;
                continue;
            }
            NSString *lower = name.lowercaseString;
            if ([lower isEqualToString:@"domain"] && value.length) {
                properties[NSHTTPCookieDomain] = [value hasPrefix:@"."] ? value : [@"." stringByAppendingString:value];
            } else if ([lower isEqualToString:@"path"] && [value hasPrefix:@"/"]) {
                properties[NSHTTPCookiePath] = value;
            } else if ([lower isEqualToString:@"expires"]) {
                properties[NSHTTPCookieExpires] = cookie_date(value);
            } else if ([lower isEqualToString:@"max-age"] && value.length) {
                properties[NSHTTPCookieMaximumAge] = value;
            } else if ([lower isEqualToString:@"secure"]) {
                properties[NSHTTPCookieSecure] = @"TRUE";
            } else if ([lower isEqualToString:@"httponly"]) {
                properties[HTTP_ONLY] = @"TRUE";
            } else if ([lower isEqualToString:@"samesite"]) {
                properties[NSHTTPCookieSameSitePolicy] = value.lowercaseString;
            }
        }
        NSString *domain = [properties[NSHTTPCookieDomain] lowercaseString];
        if (!domain) {
            properties[NSHTTPCookieDomain] = host;
        } else if (!domain_fits(domain, host)) {
            continue;
        } else if ([[domain substringFromIndex:1] rangeOfString:@"."].location == NSNotFound) {
            // Nobody owns ".com". A computer can name itself.
            if (![[domain substringFromIndex:1] isEqualToString:host]) continue;
            properties[NSHTTPCookieDomain] = host;
        }
        if (!properties[NSHTTPCookiePath]) {
            // The folder of the page
            NSString *path = url.path;
            NSRange slash = [path rangeOfString:@"/" options:NSBackwardsSearch];
            BOOL has_folder = slash.location != NSNotFound && slash.location > 0;
            properties[NSHTTPCookiePath] = has_folder ? [path substringToIndex:slash.location] : @"/";
        }
        NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:properties];
        if (cookie) [cookies addObject:cookie];
    }
    return cookies;
}

// Several cookies can stand in one field with commas between them, and dates have commas too. A
// new cookie begins where a name and "=" follow.
+ (NSArray *)cookiesWithResponseHeaderFields:(NSDictionary *)fields forURL:(NSURL *)url {
    NSString *all = nil;
    for (NSString *name in fields) {
        if ([name caseInsensitiveCompare:@"Set-Cookie"] == NSOrderedSame) all = fields[name];
    }
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *part in [all componentsSeparatedByString:@","]) {
        NSRange equals = [part rangeOfString:@"="], semicolon = [part rangeOfString:@";"];
        NSString *name = equals.location == NSNotFound ? nil : trim([part substringToIndex:equals.location]);
        BOOL is_new = name.length && [name rangeOfString:@" "].location == NSNotFound && equals.location < semicolon.location;
        if (is_new || !lines.count) {
            [lines addObject:part];
        } else {
            lines[lines.count - 1] = [NSString stringWithFormat:@"%@,%@", lines.lastObject, part];
        }
    }
    return idunn_cookies(lines, url);
}
+ (NSDictionary *)requestHeaderFieldsWithCookies:(NSArray *)cookies {
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSHTTPCookie *cookie in cookies) [pairs addObject:[NSString stringWithFormat:@"%@=%@", cookie.name, cookie.value]];
    return pairs.count ? @{@"Cookie" : [pairs componentsJoinedByString:@"; "]} : @{};
}
@end

static BOOL is_old(NSDate *expires) { return expires && expires.timeIntervalSinceNow <= 0; }

// ---- The file ----

#define FOLDER @"Cookies"
#define CREATED @"Created"

// Nil for a cookie that ends with the program.
static NSDictionary *saved_form(NSHTTPCookie *cookie) {
    if (cookie.isSessionOnly) return nil;
    NSMutableDictionary *saved = [NSMutableDictionary dictionary];
    for (NSString *key in cookie.properties) {
        id value = cookie.properties[key];
        if ([value isKindOfClass:[NSURL class]]) value = [value absoluteString];
        const BOOL fits = [value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSDate class]];
        // The age counts from now, and the date is there too.
        if (fits && ![key isEqual:NSHTTPCookieMaximumAge]) saved[key] = value;
    }
    saved[CREATED] = cookie->created;
    return saved;
}
static NSHTTPCookie *from_saved(NSDictionary *saved) {
    NSMutableDictionary *properties = [saved mutableCopy];
    [properties removeObjectForKey:CREATED];
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:properties];
    if (cookie && [saved[CREATED] isKindOfClass:[NSDate class]]) cookie->created = saved[CREATED];
    return cookie;
}

// The shared cookies stay until they expire, and each program has its own (NSHTTPCookieStorage's page).
// Apple does not document its file.
@implementation NSHTTPCookieStorage {
    NSMutableArray *all;
    NSHTTPCookieAcceptPolicy policy;
    NSString *file; // or nil, if they are only in memory
}
+ (NSHTTPCookieStorage *)sharedHTTPCookieStorage {
    static NSHTTPCookieStorage *shared;
    @synchronized([NSHTTPCookieStorage class]) {
        if (!shared) shared = [[self alloc] initWithFile:idunn_private_name()];
        return shared;
    }
}
+ (NSHTTPCookieStorage *)sharedCookieStorageForGroupContainerIdentifier:(NSString *)identifier {
    static NSMutableDictionary *groups;
    @synchronized([NSHTTPCookieStorage class]) {
        if (!groups) groups = [NSMutableDictionary dictionary];
        if (!groups[identifier]) groups[identifier] = [[self alloc] initWithFile:identifier];
        return groups[identifier];
    }
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    all = [NSMutableArray array];
    policy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
    return self;
}
- (instancetype)initWithFile:(NSString *)name {
    if (!(self = [self init])) return nil;
    file = [name copy];
    for (NSDictionary *saved in idunn_private_list(FOLDER, file)) {
        NSHTTPCookie *cookie = from_saved(saved);
        if (cookie) [all addObject:cookie];
    }
    return self;
}
- (void)tell:(NSString *)notification {
    [[NSNotificationCenter defaultCenter] postNotificationName:notification object:self];
}
- (NSHTTPCookieAcceptPolicy)cookieAcceptPolicy {
    return policy;
}
- (void)setCookieAcceptPolicy:(NSHTTPCookieAcceptPolicy)new {
    policy = new;
    [self tell:NSHTTPCookieManagerAcceptPolicyChangedNotification];
}
// With the lock
- (void)dropOld {
    for (NSUInteger i = all.count; i-- > 0;) {
        if (is_old([all[i] expiresDate])) [all removeObjectAtIndex:i];
    }
}
- (void)dropLike:(NSHTTPCookie *)cookie {
    for (NSUInteger i = all.count; i-- > 0;) {
        NSHTTPCookie *old = all[i];
        if ([old.name isEqual:cookie.name] && [old.domain isEqual:cookie.domain] && [old.path isEqual:cookie.path]) {
            [all removeObjectAtIndex:i];
        }
    }
}
// With the lock. Takes what `drops` says out of the file and puts `new` into it. Another copy of the program may have
// put others there. If that fails, the cookies are still in memory.
- (void)save:(NSHTTPCookie *)new without:(BOOL (^)(NSDictionary *saved))drops {
    if (!file) return;
    NSDictionary *form = new ? saved_form(new) : nil;
    idunn_change_private_list(FOLDER, file, ^int(NSMutableArray *items) {
        const NSUInteger before = items.count;
        for (NSUInteger i = before; i-- > 0;) {
            id expires = items[i][NSHTTPCookieExpires];
            if (drops(items[i]) || ([expires isKindOfClass:[NSDate class]] && is_old(expires))) [items removeObjectAtIndex:i];
        }
        const BOOL is_new = form && !is_old(form[NSHTTPCookieExpires]);
        if (is_new) [items addObject:form];
        return is_new || items.count < before ? 0 : -1; // nothing to write
    });
}
- (void)save:(NSHTTPCookie *)new like:(NSHTTPCookie *)cookie {
    [self save:new without:^BOOL(NSDictionary *saved) {
        return [cookie.name isEqual:saved[NSHTTPCookieName]] && [cookie.domain isEqual:saved[NSHTTPCookieDomain]] && [cookie.path isEqual:saved[NSHTTPCookiePath]];
    }];
}
- (NSArray *)cookies {
    @synchronized(self) {
        [self dropOld];
        return [all copy];
    }
}
- (void)setCookie:(NSHTTPCookie *)cookie {
    if (!cookie || policy == NSHTTPCookieAcceptPolicyNever) return;
    @synchronized(self) {
        [self dropLike:cookie];
        [all addObject:cookie];
        // A date in the past takes a cookie away.
        [self dropOld];
        [self save:cookie like:cookie];
    }
    [self tell:NSHTTPCookieManagerCookiesChangedNotification];
}
- (void)deleteCookie:(NSHTTPCookie *)cookie {
    @synchronized(self) {
        [self dropLike:cookie];
        [self save:nil like:cookie];
    }
    [self tell:NSHTTPCookieManagerCookiesChangedNotification];
}
- (void)removeCookiesSinceDate:(NSDate *)date {
    @synchronized(self) {
        for (NSUInteger i = all.count; i-- > 0;) {
            if ([((NSHTTPCookie *)all[i])->created compare:date] != NSOrderedAscending) [all removeObjectAtIndex:i];
        }
        [self save:nil without:^BOOL(NSDictionary *saved) {
            id created = saved[CREATED];
            return [created isKindOfClass:[NSDate class]] && [created compare:date] != NSOrderedAscending;
        }];
    }
    [self tell:NSHTTPCookieManagerCookiesChangedNotification];
}
- (NSArray *)cookiesForURL:(NSURL *)url {
    NSString *host = url.host.lowercaseString;
    NSMutableArray *found = [NSMutableArray array];
    for (NSHTTPCookie *cookie in host ? self.cookies : nil) {
        BOOL is_safe = !cookie.isSecure || [url.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame;
        if (is_safe && domain_fits(cookie.domain, host) && path_fits(cookie.path, url.path)) [found addObject:cookie];
    }
    // Longer paths come first.
    [found sortUsingComparator:^NSComparisonResult(NSHTTPCookie *left, NSHTTPCookie *right) {
        return [@(right.path.length) compare:@(left.path.length)];
    }];
    return found;
}
- (void)setCookies:(NSArray *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)main {
    NSString *host = url.host.lowercaseString, *main_host = main.host.lowercaseString;
    if (!host || policy == NSHTTPCookieAcceptPolicyNever) return;
    if (main_host && policy != NSHTTPCookieAcceptPolicyAlways && ![main_host hasSuffix:host] && ![host hasSuffix:main_host]) return;
    for (NSHTTPCookie *cookie in cookies) {
        if (domain_fits(cookie.domain, host)) [self setCookie:cookie];
    }
}
- (NSArray *)sortedCookiesUsingDescriptors:(NSArray *)descriptors {
    return [self.cookies sortedArrayUsingDescriptors:descriptors];
}
@end
