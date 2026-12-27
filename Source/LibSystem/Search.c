// Search trees (search.h). Each node starts with the pointer to its key, which
// programs read. A random priority keeps the tree flat: no node has a lower one
// than its children.
#include "LibSystem.h"

struct node {
    const void *key;
    struct node *left, *right;
    uint32_t priority;
};
typedef int comparison(const void *left, const void *right);

EXPORT void *tfind(const void *key, void *const *root, comparison *compare) {
    struct node *node = root ? *root : NULL;
    while (node) {
        int order = compare(key, node->key);
        if (!order) break;
        node = order < 0 ? node->left : node->right;
    }
    return node;
}

EXPORT void *tsearch(const void *key, void **root, comparison *compare) {
    if (!root) return NULL;
    struct node *found = tfind(key, root, compare);
    if (found) return found;
    struct node *new = malloc(sizeof *new);
    if (!new) return NULL;
    *new = (struct node){key, NULL, NULL, arc4random()};
    struct node **place = (struct node **)root;
    while (*place && (*place)->priority >= new->priority)
        place = compare(key, (*place)->key) < 0 ? &(*place)->left : &(*place)->right;
    // The new node goes here, and what was here goes to its two sides.
    struct node *rest = *place, **smaller = &new->left, **larger = &new->right;
    *place = new;
    while (rest) {
        if (compare(key, rest->key) < 0) {
            *larger = rest;
            larger = &rest->left;
            rest = rest->left;
        } else {
            *smaller = rest;
            smaller = &rest->right;
            rest = rest->right;
        }
    }
    *smaller = *larger = NULL;
    return new;
}

// Returns the parent, or for the root something that is not NULL.
EXPORT void *tdelete(const void *restrict key, void **restrict root, comparison *compare) {
    if (!root || !*root) return NULL;
    struct node **place = (struct node **)root, *parent = (struct node *)root;
    for (int order; *place && (order = compare(key, (*place)->key));) {
        parent = *place;
        place = order < 0 ? &parent->left : &parent->right;
    }
    struct node *old = *place;
    if (!old) return NULL;
    struct node *left = old->left, *right = old->right;
    while (left && right) {
        struct node **higher = left->priority > right->priority ? &left : &right;
        *place = *higher;
        place = higher == &left ? &left->right : &right->left;
        *higher = *place;
    }
    *place = left ? left : right;
    free(old);
    return parent;
}

static void walk(const struct node *node, void (*action)(const void *node, int when, int depth),
                 int depth) {
    enum { FIRST, BETWEEN, LAST, LEAF };
    if (!node->left && !node->right) {
        action(node, LEAF, depth);
        return;
    }
    action(node, FIRST, depth);
    if (node->left) walk(node->left, action, depth + 1);
    action(node, BETWEEN, depth);
    if (node->right) walk(node->right, action, depth + 1);
    action(node, LAST, depth);
}
EXPORT void twalk(const void *root, void (*action)(const void *node, int when, int depth)) {
    if (root && action) walk(root, action, 0);
}
