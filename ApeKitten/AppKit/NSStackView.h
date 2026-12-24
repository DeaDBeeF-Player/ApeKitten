/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSSTACKVIEW_H
#define APEKITTEN_APPKIT_NSSTACKVIEW_H

#import <AppKit/NSView.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, NSUserInterfaceLayoutOrientation) {
    NSUserInterfaceLayoutOrientationHorizontal = 0,
    NSUserInterfaceLayoutOrientationVertical = 1
};

@interface NSStackView : NSView

@property (nonatomic, assign) NSUserInterfaceLayoutOrientation orientation;
@property (nonatomic, assign) CGFloat spacing;
@property (nonatomic, assign) NSEdgeInsets edgeInsets;
@property (nonatomic, assign) NSInteger distribution;
@property (nonatomic, assign) NSInteger alignment;
@property (nonatomic, assign) BOOL detachesHiddenViews;
@property (nonatomic, readonly, copy) NSArray<NSView *> *arrangedSubviews;

+ (instancetype)stackViewWithViews:(NSArray<NSView *> *)views;
- (void)addArrangedSubview:(NSView *)view;
- (void)insertArrangedSubview:(NSView *)view atIndex:(NSInteger)insertionIndex;
- (void)removeArrangedSubview:(NSView *)view;
- (void)setHuggingPriority:(NSLayoutPriority)huggingPriority forOrientation:(NSLayoutConstraintOrientation)orientation;
- (NSLayoutPriority)huggingPriorityForOrientation:(NSLayoutConstraintOrientation)orientation;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSSTACKVIEW_H */
