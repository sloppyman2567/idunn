#pragma once
#include <_types.h>
typedef unsigned char uuid_t[16];
typedef char uuid_string_t[37];
__BEGIN_DECLS
void uuid_generate_random(uuid_t result), uuid_copy(uuid_t to, const uuid_t from);
int uuid_parse(const uuid_string_t text, uuid_t result), uuid_compare(const uuid_t left, const uuid_t right);
void uuid_unparse(const uuid_t uuid, uuid_string_t text), uuid_unparse_upper(const uuid_t uuid, uuid_string_t text);
__END_DECLS
