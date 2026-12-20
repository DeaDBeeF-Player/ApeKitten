/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CROutlineModel.h: the tree of the items of an outline view which the data source has been asked for. No view code.
 *
 * A node has children only once it was open. Each node knows the number and the height of the rows its subtree shows,
 * and keeps a tree of partial sums over its children, so that the row of an item, the item of a row and a change of
 * what is open cost the depth times the logarithm of the number of siblings, not the number of rows.
 */
#ifndef APEKITTEN_CROUTLINEMODEL_H
#define APEKITTEN_CROUTLINEMODEL_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    NSUInteger rows;
    CGFloat height;
} CROutlineSum;

typedef struct CROutlineNode {
    void *item; /* retained; NULL for the root */
    struct CROutlineNode *_Nullable parent;
    struct CROutlineNode *_Nonnull *_Nullable children; /* once loaded */
    CROutlineSum *_Nullable sums;                       /* partial sums (a Fenwick tree) of the children */
    NSInteger childCount;                               /* of the loaded children */
    NSInteger index;                                    /* among the children of the parent */
    CROutlineSum below;                                 /* what the children show, together */
    CGFloat height;                                     /* of its row */
    NSInteger level;                                    /* 0 for a top level item */
    NSInteger selectedSlot;                             /* its place among the selected ones, -1: not selected */
    BOOL loaded, expandable, group, expanded;
} CROutlineNode;

/* Where the model takes the items from */
@protocol CROutlineModelSource <NSObject>
- (NSInteger)_modelNumberOfChildrenOfItem:(nullable id)item;
- (id)_modelChild:(NSInteger)index ofItem:(nullable id)item;
- (void)_modelDescribeItem:(id)item
                expandable:(BOOL *)expandable
                     group:(BOOL *)group
                    height:(CGFloat *)height;
@end

@interface CROutlineModel : NSObject

@property (nonatomic, weak, nullable) id<CROutlineModelSource> source;

/* Forgets every node and asks for the top level again; the items which were expanded are expanded again where they
   turn up (by isEqual:). With no source the model is empty. */
- (void)reload;
/* Forgets the nodes and the expansion state */
- (void)clear;
/* Asks again for what is below a node */
- (void)reloadChildrenOfNode:(CROutlineNode *)node;

- (CROutlineNode *)root;
/* The node of an item which was loaded, NULL else */
- (nullable CROutlineNode *)nodeForItem:(nullable id)item;

- (NSInteger)numberOfRows;
/* The height of all rows */
- (CGFloat)height;
/* -1: the node is below a collapsed one (or is the root) */
- (NSInteger)rowOfNode:(const CROutlineNode *)node;
- (nullable CROutlineNode *)nodeAtRow:(NSInteger)row;
/* The top of the row of a node which is shown, from the top of the first row */
- (CGFloat)offsetOfNode:(const CROutlineNode *)node;
/* The node of the row at an offset from the top of the first row, NULL outside of the rows */
- (nullable CROutlineNode *)nodeAtOffset:(CGFloat)offset;
/* The node of the next row */
- (nullable CROutlineNode *)nodeAfter:(const CROutlineNode *)node;
/* How many rows the node and what is open below it take */
- (NSUInteger)numberOfRowsOfNode:(const CROutlineNode *)node;

/* Opens a node (the root: nothing), with `deep` everything below it too. The items which were opened are added to
   `changed`, each one before those below it. */
- (void)expandNode:(CROutlineNode *)node deep:(BOOL)deep changed:(NSMutableArray *)changed;
/* Closes a node, with `deep` everything below it too; each item is added to `changed` after those below it */
- (void)collapseNode:(CROutlineNode *)node deep:(BOOL)deep changed:(NSMutableArray *)changed;

- (void)setHeight:(CGFloat)height ofNode:(CROutlineNode *)node;
/* Asks the source for the height of every loaded item again */
- (void)reloadHeights;

/* The selection: it stays with the items while rows come and go */
- (NSInteger)numberOfSelectedNodes;
- (CROutlineNode *)selectedNodeAtIndex:(NSInteger)index; /* in no particular order */
- (void)selectNode:(CROutlineNode *)node;
- (void)deselectNode:(CROutlineNode *)node;
- (void)deselectAll;
/* Deselects what is hidden below a collapsed node; YES if something was */
- (BOOL)deselectHidden;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CROUTLINEMODEL_H */
