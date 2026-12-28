#pragma once
#include <_types.h>
typedef struct _copyfile_state *copyfile_state_t;
#define COPYFILE_DATA 8
__BEGIN_DECLS
copyfile_state_t copyfile_state_alloc(void);
int copyfile_state_free(copyfile_state_t state), fcopyfile(int from, int to, copyfile_state_t state, unsigned flags);
__END_DECLS
