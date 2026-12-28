#pragma once
#include <_types.h>
typedef struct __nl_cat_d *nl_catd;
#define NL_CAT_LOCALE 1
__BEGIN_DECLS
nl_catd catopen(const char *name, int flags);
char *catgets(nl_catd catalog, int set, int message, const char *other);
int catclose(nl_catd catalog);
__END_DECLS
