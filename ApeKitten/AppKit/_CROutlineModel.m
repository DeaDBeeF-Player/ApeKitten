/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CROutlineModel.h"
#include <stdint.h>
#include <stdlib.h>

/* --- A hash table from items to pointers (open addressing) --- */

typedef struct {
    NSUInteger hash;
    void *item;  /* not retained here: the node or the set holds it */
    void *value; /* NULL: empty; TOMBSTONE: removed */
} CRItemEntry;

typedef struct {
    CRItemEntry *entries;
    size_t capacity; /* a power of 2, or 0 */
    size_t used;     /* live entries and tombstones */
    size_t count;    /* live entries */
} CRItemTable;

#define TOMBSTONE ((void *)(uintptr_t)1)

static NSUInteger item_hash(void *item) {
    uint64_t x = (uint64_t)[(__bridge id)item hash];
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33;
    return (NSUInteger)x;
}

static void table_place(CRItemEntry *entries, size_t capacity, CRItemEntry entry) {
    size_t i = entry.hash & (capacity - 1);
    while (entries[i].value) {
        i = (i + 1) & (capacity - 1);
    }
    entries[i] = entry;
}

static void table_insert(CRItemTable *table, void *item, void *value) {
    if ((table->used + 1) * 10 >= table->capacity * 7) {
        size_t capacity = 64;
        while (capacity < (table->count + 1) * 3) {
            capacity *= 2;
        }
        CRItemEntry *entries = calloc(capacity, sizeof(CRItemEntry));
        if (!entries) {
            abort();
        }
        for (size_t i = 0; i < table->capacity; i++) {
            if (table->entries[i].value && table->entries[i].value != TOMBSTONE) {
                table_place(entries, capacity, table->entries[i]);
            }
        }
        free(table->entries);
        table->entries = entries;
        table->capacity = capacity;
        table->used = table->count;
    }
    CRItemEntry entry = { item_hash(item), item, value };
    table_place(table->entries, table->capacity, entry);
    table->used++;
    table->count++;
}

/* The entry of an equal item, NULL without one */
static CRItemEntry *table_find(const CRItemTable *table, void *item) {
    if (!table->count) {
        return NULL;
    }
    NSUInteger hash = item_hash(item);
    for (size_t i = hash & (table->capacity - 1); table->entries[i].value; i = (i + 1) & (table->capacity - 1)) {
        CRItemEntry *entry = &table->entries[i];
        if (entry->value != TOMBSTONE && entry->hash == hash &&
            (entry->item == item || [(__bridge id)entry->item isEqual:(__bridge id)item])) {
            return entry;
        }
    }
    return NULL;
}

/* Removes the entry of this item with this value */
static void table_remove(CRItemTable *table, void *item, void *value) {
    if (!table->count) {
        return;
    }
    for (size_t i = item_hash(item) & (table->capacity - 1); table->entries[i].value;
         i = (i + 1) & (table->capacity - 1)) {
        if (table->entries[i].value == value && table->entries[i].item == item) {
            table->entries[i].value = TOMBSTONE;
            table->count--;
            return;
        }
    }
}

static void table_free(CRItemTable *table) {
    free(table->entries);
    *table = (CRItemTable){ 0 };
}

/* --- Partial sums over the children of a node --- */

static BOOL node_open(const CROutlineNode *node) {
    return !node->parent || (node->expandable && (node->expanded || node->group));
}

static CROutlineSum node_shown(const CROutlineNode *node) {
    BOOL open = node_open(node);
    return (CROutlineSum){ 1 + (open ? node->below.rows : 0), node->height + (open ? node->below.height : 0) };
}

/* The sums of the children which exist, made again */
static void node_rebuild_sums(CROutlineNode *node) {
    NSInteger n = node->childCount;
    node->below = (CROutlineSum){ 0, 0 };
    for (NSInteger i = 1; i <= n; i++) {
        CROutlineSum shown = node_shown(node->children[i - 1]);
        node->sums[i] = shown;
        node->below.rows += shown.rows;
        node->below.height += shown.height;
    }
    for (NSInteger i = 1; i <= n; i++) {
        NSInteger up = i + (i & -i);
        if (up <= n) {
            node->sums[up].rows += node->sums[i].rows;
            node->sums[up].height += node->sums[i].height;
        }
    }
}

/* What the children before `index` show */
static CROutlineSum node_sum_before(const CROutlineNode *node, NSInteger index) {
    CROutlineSum sum = { 0, 0 };
    for (NSInteger i = index; i > 0; i -= i & -i) {
        sum.rows += node->sums[i].rows;
        sum.height += node->sums[i].height;
    }
    return sum;
}

/* The shown size of `node` changed from `before`: its ancestors follow, up to the first closed one */
static void node_propagate(CROutlineNode *node, CROutlineSum before) {
    CROutlineSum after = node_shown(node);
    /* (unsigned: a difference which is negative wraps, and adding it wraps back) */
    NSUInteger rows = after.rows - before.rows;
    CGFloat height = after.height - before.height;
    if (!rows && height == 0) {
        return;
    }
    while (node->parent) {
        CROutlineNode *parent = node->parent;
        for (NSInteger i = node->index + 1; i <= parent->childCount; i += i & -i) {
            parent->sums[i].rows += rows;
            parent->sums[i].height += height;
        }
        parent->below.rows += rows;
        parent->below.height += height;
        if (!node_open(parent)) {
            break;
        }
        node = parent;
    }
}

/* The child in whose rows (or heights) the target is, taking off what is before it from the target */
static NSInteger node_child_at_row(const CROutlineNode *node, NSUInteger *target) {
    NSInteger index = 0, step = 1;
    while (step * 2 <= node->childCount) {
        step *= 2;
    }
    for (; step; step /= 2) {
        if (index + step <= node->childCount && node->sums[index + step].rows <= *target) {
            index += step;
            *target -= node->sums[index].rows;
        }
    }
    return index < node->childCount ? index : node->childCount - 1;
}

static NSInteger node_child_at_offset(const CROutlineNode *node, CGFloat *target) {
    NSInteger index = 0, step = 1;
    while (step * 2 <= node->childCount) {
        step *= 2;
    }
    for (; step; step /= 2) {
        if (index + step <= node->childCount && node->sums[index + step].height <= *target) {
            index += step;
            *target -= node->sums[index].height;
        }
    }
    return index < node->childCount ? index : node->childCount - 1;
}

@implementation CROutlineModel {
    CROutlineNode *_root;
    CRItemTable _nodes;      /* item to node */
    CRItemTable _remembered; /* items which were expanded before the last reload and have no node yet */
    NSMutableArray *_rememberedItems; /* holds them */
    CROutlineNode **_selected;
    NSInteger _selectedCount, _selectedCapacity;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _root = [self _newNodeWithItem:nil parent:NULL index:0];
        _rememberedItems = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [self _freeChildrenOfNode:_root remember:NO];
    free(_root);
    free(_selected);
    table_free(&_nodes);
    table_free(&_remembered);
}

- (CROutlineNode *)_newNodeWithItem:(id)item parent:(CROutlineNode *)parent index:(NSInteger)index {
    CROutlineNode *node = calloc(1, sizeof(CROutlineNode));
    if (!node) {
        abort();
    }
    node->item = item ? (__bridge_retained void *)item : NULL;
    node->parent = parent;
    node->index = index;
    node->level = parent && parent->parent ? parent->level + 1 : 0;
    node->selectedSlot = -1;
    return node;
}

- (void)_remember:(void *)item {
    if (!table_find(&_remembered, item)) {
        [_rememberedItems addObject:(__bridge id)item];
        table_insert(&_remembered, item, item);
    }
}

- (void)_freeChildrenOfNode:(CROutlineNode *)node remember:(BOOL)remember {
    for (NSInteger i = 0; i < node->childCount; i++) {
        CROutlineNode *child = node->children[i];
        [self _freeChildrenOfNode:child remember:remember];
        [self deselectNode:child];
        if (remember && child->expanded) {
            [self _remember:child->item];
        }
        table_remove(&_nodes, child->item, child);
        (void)(__bridge_transfer id)child->item;
        free(child);
    }
    free(node->children);
    free(node->sums);
    node->children = NULL;
    node->sums = NULL;
    node->childCount = 0;
    node->below = (CROutlineSum){ 0, 0 };
    node->loaded = NO;
}

/* Asks for the children of a node, and for what is below those which are open at once */
- (void)_loadNode:(CROutlineNode *)node {
    id<CROutlineModelSource> source = _source;
    if (node->loaded || !source) {
        return;
    }
    node->loaded = YES;
    id item = (__bridge id)node->item;
    NSInteger count = [source _modelNumberOfChildrenOfItem:item];
    if (count <= 0) {
        return;
    }
    node->children = calloc((size_t)count, sizeof(CROutlineNode *));
    node->sums = calloc((size_t)count + 1, sizeof(CROutlineSum));
    if (!node->children || !node->sums) {
        abort();
    }
    for (NSInteger i = 0; i < count; i++) {
        id childItem = [source _modelChild:i ofItem:item];
        CROutlineNode *child = [self _newNodeWithItem:childItem parent:node index:i];
        BOOL expandable = NO, group = NO;
        CGFloat height = 0;
        [source _modelDescribeItem:childItem expandable:&expandable group:&group height:&height];
        child->expandable = expandable;
        child->group = group;
        child->height = height;
        table_insert(&_nodes, child->item, child);
        node->children[i] = child;
        node->childCount = i + 1;
        CRItemEntry *remembered = table_find(&_remembered, child->item);
        if (remembered && expandable) {
            child->expanded = YES;
            table_remove(&_remembered, remembered->item, remembered->value);
        }
        if (node_open(child)) {
            [self _loadNode:child];
        }
    }
    node_rebuild_sums(node);
}

- (void)reload {
    /* (only what was expanded now is kept: what an earlier reload remembered and never saw again is dropped) */
    table_free(&_remembered);
    NSMutableArray *old = _rememberedItems;
    _rememberedItems = [NSMutableArray array];
    [self _freeChildrenOfNode:_root remember:YES];
    [old removeAllObjects];
    [self _loadNode:_root];
}

- (void)clear {
    [self _freeChildrenOfNode:_root remember:NO];
    table_free(&_remembered);
    [_rememberedItems removeAllObjects];
}

- (void)reloadChildrenOfNode:(CROutlineNode *)node {
    CROutlineSum before = node_shown(node);
    [self _freeChildrenOfNode:node remember:YES];
    if (node->item) {
        BOOL expandable = NO, group = NO;
        CGFloat height = 0;
        [_source _modelDescribeItem:(__bridge id)node->item expandable:&expandable group:&group height:&height];
        node->expandable = expandable;
        node->group = group;
        node->height = height;
        if (!expandable) {
            node->expanded = NO;
        }
    }
    if (node_open(node)) {
        [self _loadNode:node];
    }
    node_propagate(node, before);
}

- (CROutlineNode *)root {
    return _root;
}

- (CROutlineNode *)nodeForItem:(id)item {
    if (!item) {
        return NULL;
    }
    CRItemEntry *entry = table_find(&_nodes, (__bridge void *)item);
    return entry ? entry->value : NULL;
}

- (NSInteger)numberOfRows {
    return (NSInteger)_root->below.rows;
}

- (CGFloat)height {
    return _root->below.height;
}

- (NSUInteger)numberOfRowsOfNode:(const CROutlineNode *)node {
    return node->parent ? node_shown(node).rows : node->below.rows;
}

- (NSInteger)rowOfNode:(const CROutlineNode *)node {
    if (!node->parent) {
        return -1;
    }
    NSUInteger row = 0;
    for (const CROutlineNode *n = node; n->parent; n = n->parent) {
        const CROutlineNode *parent = n->parent;
        if (!node_open(parent)) {
            return -1;
        }
        row += node_sum_before(parent, n->index).rows;
        if (parent->parent) {
            row += 1;
        }
    }
    return (NSInteger)row;
}

- (CGFloat)offsetOfNode:(const CROutlineNode *)node {
    CGFloat offset = 0;
    for (const CROutlineNode *n = node; n->parent; n = n->parent) {
        const CROutlineNode *parent = n->parent;
        offset += node_sum_before(parent, n->index).height;
        if (parent->parent) {
            offset += parent->height;
        }
    }
    return offset;
}

- (CROutlineNode *)nodeAtRow:(NSInteger)row {
    if (row < 0 || (NSUInteger)row >= _root->below.rows) {
        return NULL;
    }
    NSUInteger left = (NSUInteger)row;
    CROutlineNode *node = _root;
    for (;;) {
        CROutlineNode *child = node->children[node_child_at_row(node, &left)];
        if (!left || !child->childCount) {
            return child;
        }
        left -= 1;
        node = child;
    }
}

- (CROutlineNode *)nodeAtOffset:(CGFloat)offset {
    if (offset < 0 || offset >= _root->below.height) {
        return NULL;
    }
    CROutlineNode *node = _root;
    for (;;) {
        CROutlineNode *child = node->children[node_child_at_offset(node, &offset)];
        if (offset < child->height || !node_open(child) || !child->childCount) {
            return child;
        }
        offset -= child->height;
        node = child;
    }
}

- (CROutlineNode *)nodeAfter:(const CROutlineNode *)node {
    if (node_open(node) && node->childCount) {
        return node->children[0];
    }
    for (; node->parent; node = node->parent) {
        if (node->index + 1 < node->parent->childCount) {
            return node->parent->children[node->index + 1];
        }
    }
    return NULL;
}

/* Opens everything from `node` down; the sums are made from the bottom up, the ancestors are not told */
- (void)_expandAll:(CROutlineNode *)node changed:(NSMutableArray *)changed {
    if (node->parent) {
        if (!node->expandable) {
            return;
        }
        if (!node->expanded) {
            node->expanded = YES;
            [changed addObject:(__bridge id)node->item];
        }
    }
    [self _loadNode:node];
    for (NSInteger i = 0; i < node->childCount; i++) {
        [self _expandAll:node->children[i] changed:changed];
    }
    if (node->childCount) {
        node_rebuild_sums(node);
    }
}

- (void)expandNode:(CROutlineNode *)node deep:(BOOL)deep changed:(NSMutableArray *)changed {
    if (node->parent && (!node->expandable || (node->expanded && !deep))) {
        return;
    }
    CROutlineSum before = node_shown(node);
    if (deep) {
        [self _expandAll:node changed:changed];
    }
    else if (node->parent) {
        node->expanded = YES;
        [changed addObject:(__bridge id)node->item];
        [self _loadNode:node];
    }
    node_propagate(node, before);
}

- (void)_collapseAll:(CROutlineNode *)node changed:(NSMutableArray *)changed {
    BOOL touched = NO;
    for (NSInteger i = 0; i < node->childCount; i++) {
        CROutlineNode *child = node->children[i];
        if (child->childCount) {
            [self _collapseAll:child changed:changed];
            touched = YES;
        }
        if (child->expanded) {
            child->expanded = NO;
            [changed addObject:(__bridge id)child->item];
            touched = YES;
        }
    }
    if (touched) {
        node_rebuild_sums(node);
    }
}

- (void)collapseNode:(CROutlineNode *)node deep:(BOOL)deep changed:(NSMutableArray *)changed {
    CROutlineSum before = node_shown(node);
    if (deep) {
        [self _collapseAll:node changed:changed];
    }
    if (node->parent && node->expanded) {
        node->expanded = NO;
        [changed addObject:(__bridge id)node->item];
    }
    node_propagate(node, before);
}

- (void)setHeight:(CGFloat)height ofNode:(CROutlineNode *)node {
    if (!node->parent || node->height == height) {
        return;
    }
    CROutlineSum before = node_shown(node);
    node->height = height;
    node_propagate(node, before);
}

- (void)_reloadHeightsBelow:(CROutlineNode *)node {
    for (NSInteger i = 0; i < node->childCount; i++) {
        CROutlineNode *child = node->children[i];
        BOOL expandable = NO, group = NO;
        CGFloat height = child->height;
        [_source _modelDescribeItem:(__bridge id)child->item expandable:&expandable group:&group height:&height];
        child->height = height;
        [self _reloadHeightsBelow:child];
    }
    if (node->childCount) {
        node_rebuild_sums(node);
    }
}

- (void)reloadHeights {
    [self _reloadHeightsBelow:_root];
}

- (NSInteger)numberOfSelectedNodes {
    return _selectedCount;
}

- (CROutlineNode *)selectedNodeAtIndex:(NSInteger)index {
    return _selected[index];
}

- (void)selectNode:(CROutlineNode *)node {
    if (!node->parent || node->selectedSlot >= 0) {
        return;
    }
    if (_selectedCount == _selectedCapacity) {
        _selectedCapacity = _selectedCapacity ? _selectedCapacity * 2 : 16;
        _selected = realloc(_selected, (size_t)_selectedCapacity * sizeof(CROutlineNode *));
        if (!_selected) {
            abort();
        }
    }
    node->selectedSlot = _selectedCount;
    _selected[_selectedCount++] = node;
}

- (void)deselectNode:(CROutlineNode *)node {
    NSInteger slot = node->selectedSlot;
    if (slot < 0) {
        return;
    }
    CROutlineNode *last = _selected[--_selectedCount];
    _selected[slot] = last;
    last->selectedSlot = slot;
    node->selectedSlot = -1;
}

- (void)deselectAll {
    while (_selectedCount) {
        _selected[--_selectedCount]->selectedSlot = -1;
    }
}

- (BOOL)deselectHidden {
    BOOL removed = NO;
    for (NSInteger i = _selectedCount - 1; i >= 0; i--) {
        CROutlineNode *node = _selected[i];
        for (CROutlineNode *up = node->parent; up; up = up->parent) {
            if (!node_open(up)) {
                [self deselectNode:node];
                removed = YES;
                break;
            }
        }
    }
    return removed;
}

@end
