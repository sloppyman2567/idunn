// @synchronized: a recursive mutex for each object that is in use as a lock.
#include "Runtime.h"

struct monitor {
    pthread_mutex_t mutex;
    size_t users; // threads that hold it or wait for it
    struct monitor *next; // in the list of unused ones
};
static struct lock table_lock;
static struct map monitors;
static struct monitor *unused;

enum { NOT_OWNER = -1 };

EXPORT int objc_sync_enter(id object) {
    if (!object) return 0;
    os_unfair_lock_lock(&table_lock);
    void **found = map_add(&monitors, object);
    struct monitor *monitor = *found;
    if (!monitor) {
        if (unused) {
            monitor = unused;
            unused = monitor->next;
        } else {
            monitor = allocate(sizeof *monitor);
            pthread_mutexattr_t recursive;
            pthread_mutexattr_init(&recursive);
            pthread_mutexattr_settype(&recursive, PTHREAD_MUTEX_RECURSIVE);
            pthread_mutex_init(&monitor->mutex, &recursive);
        }
        *found = monitor;
    }
    monitor->users++;
    os_unfair_lock_unlock(&table_lock);
    return pthread_mutex_lock(&monitor->mutex);
}

EXPORT int objc_sync_exit(id object) {
    if (!object) return 0;
    os_unfair_lock_lock(&table_lock);
    void **found = map_find(&monitors, object);
    struct monitor *monitor = found ? *found : NULL;
    int result = monitor && pthread_mutex_unlock(&monitor->mutex) == 0 ? 0 : NOT_OWNER;
    if (!result && --monitor->users == 0) {
        map_remove(&monitors, object);
        monitor->next = unused;
        unused = monitor;
    }
    os_unfair_lock_unlock(&table_lock);
    return result;
}
