// What the files of Grand Central Dispatch share.
#pragma once

#include "Thread.h"

enum kind { SEMAPHORE, GROUP, QUEUE, ATTRIBUTE, SOURCE, DATA, LOG };

// Every object starts with this. For Objective-C it is an object as well, with a
// class that libobjc makes. Static objects live forever.
#define STATIC_OBJECT UINT32_MAX
struct object {
    void *class;
    uint32_t references;
    enum kind kind;
    struct queue *target;
    void *context;
    void (*finalizer)(void *context);
};
void *new_object(enum kind kind, size_t size); // zeroed
void dispatch_retain(void *object);
void dispatch_release(void *object);
_Bool try_retain(void *object); // false if it is already being freed
#define CLASS(name) extern void *name##_class[5] __asm__("_OBJC_CLASS_$_OS_dispatch_" #name)
CLASS(queue);
CLASS(queue_attr);
CLASS(data);
#undef CLASS
extern void *log_class[5] __asm__("_OBJC_CLASS_$_OS_os_log");

typedef void (^block_t)(void);
typedef void function_t(void *);
void *_Block_copy(const void *block);
void _Block_release(const void *block);

// Gives an object's description to `use`, or NULL if it has none.
void describe_object(void *object, void (*use)(void *context, const char *text), void *context);

// A call for later: a function with an argument, or a block, which it owns.
struct call {
    function_t *function;
    void *argument;
    _Bool is_block;
};
struct call call_block(block_t block);
void run_call(struct call call); // a block is released

// Queue.c
struct group;
void dispatch_group_leave(struct group *group);
void submit(struct queue *queue, struct call call, struct group *group, _Bool is_barrier);
struct queue *default_target(struct queue *queue); // the default queue for NULL
void dispose_queue(struct queue *queue);
void suspend_queue(struct queue *queue);
void resume_queue(struct queue *queue);
void activate_queue(struct queue *queue);
void retarget_queue(struct queue *queue, struct queue *target);
_Bool add_worker_if_stuck(void); // whether to ask again soon
void forget_workers(void); // in the child of a fork
NORETURN void crash(const char *reason);

// Source.c
void dispose_source(void *source);
void suspend_source(void *source);
void resume_source(void *source);
void activate_source(void *source);
void watch_workers(void); // call add_worker_if_stuck now and then
void forget_manager(void); // in the child of a fork

// Dispatch.c. Times are nanoseconds of mach_absolute_time, or negative for the
// wall clock. Programs only pass them on, except for these.
#define TIME_NOW 0ull
#define WALL_TIME_NOW (~1ull)
#define TIME_FOREVER (~0ull)
uint64_t time_left(uint64_t when); // in nanoseconds
uint64_t dispatch_time(uint64_t when, int64_t delta);
