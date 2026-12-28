// A property list with an array of dictionaries in the home folder's Library that only the user can read, for what
// programs save of sign-ins. It is not encrypted.
#pragma once

#include "Foundation.h"

enum { PRIVATE_LIST_NO_FOLDER = 1, PRIVATE_LIST_BROKEN = 2 };

// What the file of a program is called: by its bundle, or without one by itself.
EXPORT NSString *idunn_private_name(void);
// Empty if there is no file, and nil if there is one that cannot be read.
EXPORT NSMutableArray *idunn_private_list(NSString *folder, NSString *name);
// Calls `work` with the list while no other thread or program can change it, and saves the list if that returns 0.
// Returns what `work` does, or one of the numbers above, which leave the file as it is.
EXPORT int idunn_change_private_list(NSString *folder, NSString *name, int (^work)(NSMutableArray *items));
