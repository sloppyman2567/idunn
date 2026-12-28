// NSCache. Several threads may use one.
#include "Foundation.h"

@implementation NSCache {
    struct table table;
    NSUInteger limit;
}
- (void)dealloc {
    idunn_table_clear(&table);
}
- (id)objectForKey:(id)key {
    @synchronized(self) {
        return idunn_table_value(&table, key);
    }
}
- (void)setObject:(id)object forKey:(id)key {
    if (!object || !key) return;
    @synchronized(self) {
        idunn_table_set(&table, key, object, YES);
        [self shrink:key];
    }
}
- (void)setObject:(id)object forKey:(id)key cost:(NSUInteger)cost {
    [self setObject:object forKey:key];
}
- (void)removeObjectForKey:(id)key {
    @synchronized(self) {
        idunn_table_remove(&table, key);
    }
}
- (void)removeAllObjects {
    @synchronized(self) {
        idunn_table_clear(&table);
    }
}
- (NSUInteger)countLimit {
    return limit;
}
- (void)setCountLimit:(NSUInteger)value {
    @synchronized(self) {
        limit = value;
        [self shrink:nil];
    }
}
// Which objects go is not defined. The newest one stays.
- (void)shrink:(id)newest {
    while (limit && table.count > limit) {
        NSUInteger position = 0;
        id key = idunn_table_next(&table, &position, NULL);
        if (key == newest) key = idunn_table_next(&table, &position, NULL);
        if (!key) return;
        idunn_table_remove(&table, key);
    }
}
@end
