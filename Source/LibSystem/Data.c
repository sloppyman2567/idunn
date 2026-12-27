// Dispatch data: bytes that never change, in one piece. Joining two makes a copy.
#include "Dispatch.h"

struct data {
    struct object object;
    const char *bytes;
    size_t size;
    block_t destructor;
    struct data *owner; // of the bytes, instead of a destructor
};
EXPORT struct data _dispatch_data_empty = {
    .object = {data_class, STATIC_OBJECT, DATA, NULL, NULL, NULL}, .bytes = ""};
// Programs pass these on, and nothing calls them.
EXPORT const block_t _dispatch_data_destructor_free = ^{ __builtin_trap(); };
EXPORT const block_t _dispatch_data_destructor_munmap = ^{ __builtin_debugtrap(); };

void dispose_data(void *pointer) {
    struct data *data = pointer;
    if (data->owner) return dispatch_release(data->owner);
    if (data->destructor == _dispatch_data_destructor_free) {
        free((void *)data->bytes);
    } else if (data->destructor == _dispatch_data_destructor_munmap) {
        munmap((void *)data->bytes, data->size);
    } else if (data->destructor) {
        submit(default_target(data->object.target),
               (struct call){NULL, (void *)data->destructor, 1}, NULL, 0);
    }
}
static struct data *copy_of(const void *first, size_t first_size, const void *second, size_t second_size) {
    char *bytes = malloc(first_size + second_size + 1);
    if (!bytes) abort();
    memcpy(bytes, first, first_size);
    memcpy(bytes + first_size, second, second_size);
    struct data *data = new_object(DATA, sizeof *data);
    data->bytes = bytes;
    data->size = first_size + second_size;
    data->destructor = _dispatch_data_destructor_free;
    return data;
}
// Without a destructor the bytes are copied.
EXPORT struct data *dispatch_data_create(const void *bytes, size_t size, struct queue *queue,
                                         block_t destructor) {
    if (!destructor) return size ? copy_of(bytes, size, "", 0) : &_dispatch_data_empty;
    struct data *data = new_object(DATA, sizeof *data);
    data->bytes = bytes;
    data->size = size;
    _Bool is_known = destructor == _dispatch_data_destructor_free ||
                     destructor == _dispatch_data_destructor_munmap;
    data->destructor = is_known ? destructor : (block_t)_Block_copy((void *)destructor);
    if (queue) dispatch_retain(data->object.target = queue);
    return data;
}
EXPORT size_t dispatch_data_get_size(struct data *data) { return data->size; }
EXPORT struct data *dispatch_data_create_map(struct data *data, const void **bytes, size_t *size) {
    if (bytes) *bytes = data->bytes;
    if (size) *size = data->size;
    dispatch_retain(data);
    return data;
}
EXPORT struct data *dispatch_data_create_concat(struct data *first, struct data *second) {
    if (first->size && second->size) return copy_of(first->bytes, first->size, second->bytes, second->size);
    struct data *result = first->size ? first : second;
    dispatch_retain(result);
    return result;
}
EXPORT struct data *dispatch_data_create_subrange(struct data *data, size_t offset, size_t size) {
    if (offset >= data->size || !size) return &_dispatch_data_empty;
    if (size > data->size - offset) size = data->size - offset;
    struct data *part = new_object(DATA, sizeof *part);
    dispatch_retain(data);
    part->owner = data;
    part->bytes = data->bytes + offset;
    part->size = size;
    return part;
}
EXPORT struct data *dispatch_data_copy_region(struct data *data, size_t location, size_t *offset) {
    *offset = 0;
    if (location >= data->size) return &_dispatch_data_empty;
    dispatch_retain(data);
    return data;
}
EXPORT _Bool dispatch_data_apply(struct data *data, _Bool (^block)(struct data *region, size_t offset,
                                                                   const void *bytes, size_t size)) {
    return !data->size || block(data, 0, data->bytes, data->size);
}
