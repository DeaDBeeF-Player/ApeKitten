/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_COMPAT_H
#define APEKITTEN_APPKIT_COMPAT_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <AppKit/NSView.h>
#import <AppKit/NSCell.h>
#import <AppKit/NSControl.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSContainers.h>
#import <AppKit/NSWindow.h>
#import <AppKit/NSViewController.h>
#import <AppKit/NSTableView.h>
#import <AppKit/NSControlsExtra.h>
#import <AppKit/NSPasteboard.h>

/* --- Enums & Constants --- */

typedef NS_OPTIONS(NSUInteger, NSAutoresizingMaskOptions) {
    NSViewNotSizable    = 0,
    NSViewMinXMargin    = 1 << 0,
    NSViewWidthSizable  = 1 << 1,
    NSViewMaxXMargin    = 1 << 2,
    NSViewMinYMargin    = 1 << 3,
    NSViewHeightSizable = 1 << 4,
    NSViewMaxYMargin    = 1 << 5
};

typedef NS_ENUM(NSUInteger, NSLineBreakMode) {
    NSLineBreakByWordWrapping = 0,
    NSLineBreakByCharWrapping = 1,
    NSLineBreakByClipping = 2,
    NSLineBreakByTruncatingHead = 3,
    NSLineBreakByTruncatingTail = 4,
    NSLineBreakByTruncatingMiddle = 5
};

typedef NS_ENUM(NSUInteger, NSBorderType) {
    NSNoBorder = 0,
    NSLineBorder = 1,
    NSBezelBorder = 2,
    NSGrooveBorder = 3
};

typedef NS_ENUM(NSUInteger, NSBezelStyle) {
    NSBezelStyleRounded = 1,
    NSBezelStyleRegularSquare = 2,
    NSBezelStyleShadowlessSquare = 6,
    NSBezelStyleCircular = 7,
    NSBezelStyleHelpButton = 9,
    NSBezelStyleSmallSquare = 10,
    NSBezelStyleTexturedRounded = 11,
    NSBezelStyleInline = 15
};

typedef NS_ENUM(NSUInteger, NSTextFieldBezelStyle) {
    NSTextFieldSquareBezel = 0,
    NSTextFieldRoundedBezel = 1
};

typedef NS_ENUM(NSUInteger, NSCellImagePosition) {
    NSNoImage = 0,
    NSImageOnly = 1,
    NSImageLeft = 2,
    NSImageRight = 3,
    NSImageBelow = 4,
    NSImageAbove = 5,
    NSImageOverlaps = 6
};

typedef NS_ENUM(NSUInteger, NSCompositingOperation) {
    NSCompositingOperationClear = 0,
    NSCompositingOperationCopy = 1,
    NSCompositingOperationSourceOver = 2
};

typedef NS_ENUM(NSUInteger, NSSegmentSwitchTracking) {
    NSSegmentSwitchTrackingSelectOne = 0,
    NSSegmentSwitchTrackingSelectAny = 1,
    NSSegmentSwitchTrackingMomentary = 2
};

typedef NS_ENUM(NSInteger, NSSegmentStyle) {
    NSSegmentStyleAutomatic = 0,
    NSSegmentStyleRounded = 1,
    NSSegmentStyleSmallSquare = 6
};

typedef NS_ENUM(NSInteger, NSSegmentDistribution) {
    NSSegmentDistributionFit = 0,
    NSSegmentDistributionFill = 1,
    NSSegmentDistributionFillEqually = 2
};

typedef NS_OPTIONS(NSUInteger, NSTableColumnResizingOptions) {
    NSTableColumnNoResizing = 0,
    NSTableColumnAutoresizingMask = 1 << 0,
    NSTableColumnUserResizingMask = 1 << 1
};

typedef NS_ENUM(NSInteger, NSTableViewRowSizeStyle) {
    NSTableViewRowSizeStyleDefault = -1,
    NSTableViewRowSizeStyleCustom = 0,
    NSTableViewRowSizeStyleSmall = 1,
    NSTableViewRowSizeStyleMedium = 2,
    NSTableViewRowSizeStyleLarge = 3
};

typedef NS_ENUM(NSUInteger, NSTableViewColumnAutoresizingStyle) {
    NSTableViewNoColumnAutoresizing = 0,
    NSTableViewUniformColumnAutoresizingStyle = 1,
    NSTableViewSequentialColumnAutoresizingStyle = 2,
    NSTableViewReverseSequentialColumnAutoresizingStyle = 3,
    NSTableViewLastColumnOnlyAutoresizingStyle = 4,
    NSTableViewFirstColumnOnlyAutoresizingStyle = 5
};

typedef NS_ENUM(NSInteger, NSTableViewStyle) {
    NSTableViewStyleAutomatic = 0,
    NSTableViewStyleFullWidth = 1,
    NSTableViewStyleInset = 2
};

typedef NS_OPTIONS(NSUInteger, NSTableViewAnimationOptions) {
    NSTableViewAnimationEffectNone = 0,
    NSTableViewAnimationSlideUp = 0x10,
    NSTableViewAnimationSlideDown = 0x20
};

typedef NS_ENUM(NSInteger, NSSplitViewDividerStyle) {
    NSSplitViewDividerStyleThick = 1,
    NSSplitViewDividerStyleThin = 2,
    NSSplitViewDividerStylePaneSplitter = 3
};

typedef NS_ENUM(NSInteger, NSTableViewSelectionHighlightStyle) {
    NSTableViewSelectionHighlightStyleNone = -1,
    NSTableViewSelectionHighlightStyleRegular = 0,
    NSTableViewSelectionHighlightStyleSourceList = 1
};

typedef NS_ENUM(NSUInteger, NSTabViewBorderType) {
    NSTabViewBorderTypeNone = 0,
    NSTabViewBorderTypeLine = 1,
    NSTabViewBorderTypeBezel = 2
};

typedef NS_ENUM(NSUInteger, NSTabPosition) {
    NSTabPositionNone = 0,
    NSTabPositionTop = 1,
    NSTabPositionLeft = 2,
    NSTabPositionBottom = 3,
    NSTabPositionRight = 4
};

typedef NS_ENUM(NSInteger, NSDraggingFormation) {
    NSDraggingFormationDefault = 0,
    NSDraggingFormationNone = 1
};

typedef NS_ENUM(NSInteger, NSStackViewDistribution) {
    NSStackViewDistributionGravityAreas = -1,
    NSStackViewDistributionFill = 0,
    NSStackViewDistributionFillEqually = 1,
    NSStackViewDistributionFillProportionally = 2
};

typedef NS_ENUM(NSInteger, NSGridCellPlacement) {
    NSGridCellPlacementInherited = 0,
    NSGridCellPlacementNone = 1,
    NSGridCellPlacementLeading = 2,
    NSGridCellPlacementTop = 2,
    NSGridCellPlacementTrailing = 3,
    NSGridCellPlacementBottom = 3,
    NSGridCellPlacementCenter = 4,
    NSGridCellPlacementFill = 5
};

typedef NS_ENUM(NSInteger, NSGridRowAlignment) {
    NSGridRowAlignmentInherited = 0,
    NSGridRowAlignmentNone = 1,
    NSGridRowAlignmentFirstBaseline = 2,
    NSGridRowAlignmentLastBaseline = 3
};

typedef NS_ENUM(NSInteger, NSViewLayerContentsRedrawPolicy) {
    NSViewLayerContentsRedrawNever = 0,
    NSViewLayerContentsRedrawOnSetNeedsDisplay = 1,
    NSViewLayerContentsRedrawDuringViewResize = 2
};

typedef NS_ENUM(NSInteger, NSVisualEffectMaterial) {
    NSVisualEffectMaterialAppearanceBased = 0,
    NSVisualEffectMaterialHUDWindow = 13
};

typedef NS_ENUM(NSInteger, NSVisualEffectBlendingMode) {
    NSVisualEffectBlendingModeBehindWindow = 0,
    NSVisualEffectBlendingModeWithinWindow = 1
};

typedef NS_ENUM(NSInteger, NSVisualEffectState) {
    NSVisualEffectStateFollowsWindowActiveState = 0,
    NSVisualEffectStateActive = 1,
    NSVisualEffectStateInactive = 2
};

typedef NS_ENUM(NSUInteger, NSControlSize) {
    NSControlSizeRegular = 0,
    NSControlSizeSmall = 1,
    NSControlSizeMini = 2
};

typedef NS_ENUM(NSUInteger, NSToolbarDisplayMode) {
    NSToolbarDisplayModeDefault = 0,
    NSToolbarDisplayModeIconAndLabel = 1,
    NSToolbarDisplayModeIconOnly = 2,
    NSToolbarDisplayModeLabelOnly = 3
};

typedef NS_ENUM(NSUInteger, NSToolbarSizeMode) {
    NSToolbarSizeModeDefault = 0,
    NSToolbarSizeModeRegular = 1,
    NSToolbarSizeModeSmall = 2
};

typedef NS_ENUM(NSInteger, NSTitlebarSeparatorStyle) {
    NSTitlebarSeparatorStyleAutomatic = 0,
    NSTitlebarSeparatorStyleNone = 1,
    NSTitlebarSeparatorStyleLine = 2
};

typedef NS_ENUM(NSInteger, NSWindowOrderingMode) {
    NSWindowAbove = 1,
    NSWindowBelow = -1,
    NSWindowOut = 0
};

typedef NS_ENUM(NSUInteger, NSWindowButton) {
    NSWindowCloseButton = 0,
    NSWindowMiniaturizeButton = 1,
    NSWindowZoomButton = 2
};

typedef NS_ENUM(NSInteger, NSLayoutAttribute) {
    NSLayoutAttributeLeft = 1,
    NSLayoutAttributeRight = 2,
    NSLayoutAttributeTop = 3,
    NSLayoutAttributeBottom = 4,
    NSLayoutAttributeLeading = 5,
    NSLayoutAttributeTrailing = 6,
    NSLayoutAttributeWidth = 7,
    NSLayoutAttributeHeight = 8,
    NSLayoutAttributeCenterX = 9,
    NSLayoutAttributeCenterY = 10,
    NSLayoutAttributeLastBaseline = 11,
    NSLayoutAttributeFirstBaseline = 12
};

typedef NS_OPTIONS(NSUInteger, NSTrackingAreaOptions) {
    NSTrackingMouseEnteredAndExited = 0x01,
    NSTrackingMouseMoved            = 0x02,
    NSTrackingCursorUpdate          = 0x04,
    NSTrackingActiveInActiveApp     = 0x40,
    NSTrackingActiveAlways          = 0x80,
    NSTrackingInVisibleRect         = 0x200
};

enum {
    NSWindowStyleMaskUtilityWindow      = 1 << 4,
    NSWindowStyleMaskNonactivatingPanel = 1 << 7,
    NSWindowStyleMaskFullSizeContentView = 1 << 15
};

enum {
    NSUpArrowFunctionKey    = 0xF700,
    NSDownArrowFunctionKey  = 0xF701,
    NSLeftArrowFunctionKey  = 0xF702,
    NSRightArrowFunctionKey = 0xF703,
    NSHomeFunctionKey       = 0xF729,
    NSEndFunctionKey        = 0xF72B,
    NSPageUpFunctionKey     = 0xF72C,
    NSPageDownFunctionKey   = 0xF72D
};

enum {
    kGenericFolderIcon = 0x666C6472
};

extern NSString *NSFileTypeForHFSTypeCode(uint32_t hfsFileTypeCode);

static const NSEventModifierFlags NSEventModifierFlagDeviceIndependentFlagsMask = 0xffff0000UL;
static const NSUInteger NSEventMaskLeftMouseUp = 1UL << NSEventTypeLeftMouseUp;

typedef CGFloat NSFontWeight;
static const NSFontWeight NSFontWeightRegular = 0.0;
static const NSFontWeight NSFontWeightMedium = 0.23;
static const NSFontWeight NSFontWeightSemibold = 0.30;
static const NSFontWeight NSFontWeightBold = 0.40;

typedef NSString *NSFontTextStyle;
extern NSFontTextStyle const NSFontTextStyleTitle1;
extern NSFontTextStyle const NSFontTextStyleTitle3;
extern NSFontTextStyle const NSFontTextStyleBody;

extern NSString *const NSBaselineOffsetAttributeName;
extern NSString *const NSFilenamesPboardType;
extern NSString *const NSStringPboardType;

extern NSString *const NSImageNameAddTemplate;
extern NSString *const NSImageNameRemoveTemplate;
extern NSString *const NSImageNameActionTemplate;
extern NSString *const NSImageNameListViewTemplate;
extern NSString *const NSImageNameStopProgressTemplate;
extern NSString *const NSImageNameStopProgressFreestandingTemplate;
extern NSString *const NSImageNameMultipleDocuments;
extern NSString *const NSImageNameCaution;
extern NSString *const NSImageNameRefreshTemplate;
extern NSString *const NSImageNameRefreshFreestandingTemplate;
extern NSString *const NSImageNameRevealFreestandingTemplate;
extern NSString *const NSImageNameFollowLinkFreestandingTemplate;
extern NSString *const NSImageNameInvalidDataFreestandingTemplate;
extern NSString *const NSImageNameGoLeftTemplate;
extern NSString *const NSImageNameGoRightTemplate;
extern NSString *const NSImageNameGoBackTemplate;
extern NSString *const NSImageNameGoForwardTemplate;
extern NSString *const NSImageNameQuickLookTemplate;
extern NSString *const NSImageNameShareTemplate;
extern NSString *const NSImageNameIconViewTemplate;
extern NSString *const NSImageNameColumnViewTemplate;
extern NSString *const NSImageNameFlowViewTemplate;
extern NSString *const NSImageNamePathTemplate;
extern NSString *const NSImageNameLockLockedTemplate;
extern NSString *const NSImageNameLockUnlockedTemplate;
extern NSString *const NSImageNameHomeTemplate;
extern NSString *const NSImageNameBookmarksTemplate;
extern NSString *const NSImageNameSmartBadgeTemplate;
extern NSString *const NSImageNameEnterFullScreenTemplate;
extern NSString *const NSImageNameExitFullScreenTemplate;
extern NSString *const NSImageNameMenuOnStateTemplate;
extern NSString *const NSImageNameMenuMixedStateTemplate;
extern NSString *const NSImageNameFolder;
extern NSString *const NSImageNameFolderSmart;
extern NSString *const NSImageNameFolderBurnable;
extern NSString *const NSImageNameTrashEmpty;
extern NSString *const NSImageNameTrashFull;
extern NSString *const NSImageNameInfo;
extern NSString *const NSImageNameAdvanced;
extern NSString *const NSImageNamePreferencesGeneral;
extern NSString *const NSImageNameNetwork;
extern NSString *const NSImageNameUser;
extern NSString *const NSImageNameUserGroup;
extern NSString *const NSImageNameEveryone;
extern NSString *const NSImageNameComputer;
extern NSString *const NSImageNameApplicationIcon;
extern NSString *const NSImageNameStatusAvailable;
extern NSString *const NSImageNameStatusPartiallyAvailable;
extern NSString *const NSImageNameStatusUnavailable;
extern NSString *const NSImageNameStatusNone;
extern NSString *const NSImageNameTouchBarPlayTemplate;
extern NSString *const NSImageNameTouchBarPauseTemplate;
extern NSString *const NSImageNameTouchBarPlayPauseTemplate;
extern NSString *const NSImageNameTouchBarSkipBackTemplate;
extern NSString *const NSImageNameTouchBarSkipAheadTemplate;
extern NSString *const NSImageNameTouchBarRewindTemplate;
extern NSString *const NSImageNameTouchBarFastForwardTemplate;
extern NSString *const NSImageNameTouchBarAddTemplate;
extern NSString *const NSImageNameTouchBarDeleteTemplate;
extern NSString *const NSImageNameTouchBarSearchTemplate;
extern NSString *const NSImageNameTouchBarFolderTemplate;
extern NSString *const NSImageNameTouchBarSidebarTemplate;
extern NSString *const NSImageNameTouchBarAudioOutputMuteTemplate;
extern NSString *const NSImageNameTouchBarAudioOutputVolumeLowTemplate;
extern NSString *const NSImageNameTouchBarAudioOutputVolumeMediumTemplate;
extern NSString *const NSImageNameTouchBarAudioOutputVolumeHighTemplate;
extern NSString *const NSImageNameTouchBarGoBackTemplate;
extern NSString *const NSImageNameTouchBarGoForwardTemplate;
extern NSString *const NSImageNameTouchBarRefreshTemplate;
extern NSString *const NSImageNameTouchBarShareTemplate;

extern NSString *const NSAppearanceNameAqua;
extern NSString *const NSAppearanceNameDarkAqua;
extern NSString *const NSAppearanceNameVibrantLight;
extern NSString *const NSAppearanceNameVibrantDark;

extern NSString *const NSWindowWillCloseNotification;
extern NSString *const NSWindowDidBecomeKeyNotification;
extern NSString *const NSWindowDidResignKeyNotification;
/* The window's scale factor changed (it moved to a monitor with another scale); the userInfo has the old factor
   (NSNumber) under NSBackingPropertyOldScaleFactorKey */
extern NSString *const NSWindowDidChangeBackingPropertiesNotification;
extern NSString *const NSBackingPropertyOldScaleFactorKey;
extern NSString *const NSWindowDidChangeOcclusionStateNotification;
extern NSString *const NSApplicationDidBecomeActiveNotification;
extern NSString *const NSApplicationDidResignActiveNotification;
extern NSString *const NSViewFrameDidChangeNotification;
extern NSString *const NSViewBoundsDidChangeNotification;
extern NSString *const NSControlTextDidBeginEditingNotification;
extern NSString *const NSControlTextDidChangeNotification;
extern NSString *const NSControlTextDidEndEditingNotification;

/* --- Delegate Protocols --- */

@protocol NSWindowDelegate <NSObject>
@optional
- (BOOL)windowShouldClose:(NSWindow *)sender;
- (void)windowWillClose:(NSNotification *)notification;
- (void)windowDidResize:(NSNotification *)notification;
- (void)windowDidBecomeKey:(NSNotification *)notification;
- (void)windowDidResignKey:(NSNotification *)notification;
- (void)windowDidChangeBackingProperties:(NSNotification *)notification;
@end

@protocol NSTextFieldDelegate <NSObject>
@optional
- (void)controlTextDidBeginEditing:(NSNotification *)obj;
- (void)controlTextDidChange:(NSNotification *)obj;
- (void)controlTextDidEndEditing:(NSNotification *)obj;
@end

@protocol NSSearchFieldDelegate <NSTextFieldDelegate>
@optional
- (void)searchFieldDidStartSearching:(NSSearchField *)sender;
- (void)searchFieldDidEndSearching:(NSSearchField *)sender;
@end

@protocol NSSplitViewDelegate <NSObject>
@optional
- (CGFloat)splitView:(NSSplitView *)splitView constrainMinCoordinate:(CGFloat)proposedMinimumPosition ofSubviewAt:(NSInteger)dividerIndex;
- (CGFloat)splitView:(NSSplitView *)splitView constrainMaxCoordinate:(CGFloat)proposedMaximumPosition ofSubviewAt:(NSInteger)dividerIndex;
- (CGFloat)splitView:(NSSplitView *)splitView constrainSplitPosition:(CGFloat)proposedPosition ofSubviewAt:(NSInteger)dividerIndex;
- (void)splitViewDidResizeSubviews:(NSNotification *)notification;
@end

@protocol NSTabViewDelegate <NSObject>
@optional
- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem;
@end

/* --- Controls, Views & Layout Helpers --- */

@interface NSSecureTextField : NSTextField
@end

@interface NSComboBox : NSTextField
@property (readonly) NSInteger numberOfItems;
@property (readonly) NSInteger indexOfSelectedItem;
@property (nonatomic, assign) NSInteger numberOfVisibleItems;
@property (nonatomic, assign) BOOL completes;
- (void)addItemWithObjectValue:(id)object;
- (void)addItemsWithObjectValues:(NSArray *)objects;
- (void)removeAllItems;
- (void)selectItemAtIndex:(NSInteger)index;
- (id)itemObjectValueAtIndex:(NSInteger)index;
@end

@interface NSTextFieldCell : NSCell
@end

@interface NSSearchFieldCell : NSTextFieldCell
@property (nonatomic, strong) id cancelButtonCell;
@end

@interface NSTableRowView : NSView
@property (nonatomic, assign, getter=isSelected) BOOL selected;
@property (nonatomic, assign, getter=isEmphasized) BOOL emphasized;
- (id)viewAtColumn:(NSInteger)column;
/* ApeKitten: the cell view of the row's first column (the tables keep no other row objects) */
@property (nonatomic, strong) NSView *_firstCellView;
@end

typedef NS_ENUM(NSInteger, NSSplitViewItemBehavior) {
    NSSplitViewItemBehaviorDefault = 0,
    NSSplitViewItemBehaviorSidebar = 1,
    NSSplitViewItemBehaviorContentList = 2
};

@interface NSSplitViewItem : NSObject
@property (nonatomic, strong) NSViewController *viewController;
@property (nonatomic, assign, getter=isCollapsed) BOOL collapsed;
@property (nonatomic, assign) BOOL canCollapse;
@property (nonatomic, readonly) NSSplitViewItemBehavior behavior;
/* Which pane gives up or takes space first when the split view resizes: the lowest priority does. */
@property (nonatomic, assign) NSLayoutPriority holdingPriority;
/* -1 means unspecified */
@property (nonatomic, assign) CGFloat minimumThickness;
@property (nonatomic, assign) CGFloat maximumThickness;
+ (instancetype)splitViewItemWithViewController:(NSViewController *)viewController;
+ (instancetype)sidebarWithViewController:(NSViewController *)viewController;
@end

@interface NSSplitViewController : NSViewController
@property (nonatomic, strong) NSSplitView *splitView;
@property (nonatomic, copy) NSArray<NSSplitViewItem *> *splitViewItems;
- (void)addSplitViewItem:(NSSplitViewItem *)splitViewItem;
/* Collapses or expands the first collapsible (sidebar) item */
- (void)toggleSidebar:(id)sender;
@end

@interface NSGridCell : NSObject
@property (class, readonly, strong) NSView *emptyContentView;
@property (nonatomic, strong) NSView *contentView;
@property (nonatomic, assign) NSGridCellPlacement xPlacement;
@property (nonatomic, assign) NSGridCellPlacement yPlacement;
@end

@interface NSGridRow : NSObject
@property (nonatomic, assign) NSGridRowAlignment yAlignment;
@property (nonatomic, assign) NSGridRowAlignment rowAlignment;
@property (nonatomic, assign) CGFloat topPadding;
@property (nonatomic, assign) CGFloat bottomPadding;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
- (NSGridCell *)cellAtIndex:(NSInteger)index;
- (void)mergeCellsInRange:(NSRange)range;
@end

@interface NSGridColumn : NSObject
@property (nonatomic, assign) NSGridCellPlacement xPlacement;
@property (nonatomic, assign) CGFloat width;
@property (nonatomic, assign) CGFloat leadingPadding;
@property (nonatomic, assign) CGFloat trailingPadding;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
- (NSGridCell *)cellAtIndex:(NSInteger)index;
@end

@interface NSLayoutGuide : NSObject
@property (nonatomic, weak) NSView *owningView;
@property (readonly) NSRect frame;
@property (readonly) NSLayoutXAxisAnchor *leadingAnchor;
@property (readonly) NSLayoutXAxisAnchor *trailingAnchor;
@property (readonly) NSLayoutYAxisAnchor *topAnchor;
@property (readonly) NSLayoutYAxisAnchor *bottomAnchor;
@property (readonly) NSLayoutDimension *widthAnchor;
@property (readonly) NSLayoutDimension *heightAnchor;
@end

@interface NSPasteboardItem : NSObject <NSPasteboardWriting>
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)type;
- (NSString *)stringForType:(NSPasteboardType)type;
- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type;
- (NSData *)dataForType:(NSPasteboardType)type;
- (BOOL)setPropertyList:(id)propertyList forType:(NSPasteboardType)type;
@end

@interface NSScreen : NSObject
@property (readonly) NSRect frame;
@property (readonly) NSRect visibleFrame;
@property (readonly) CGFloat backingScaleFactor;
+ (NSScreen *)mainScreen;
+ (NSArray<NSScreen *> *)screens;
@end

/* The standard cursors are shared objects (the same one every time). -set shows the cursor for the window the pointer is
   over; the cursor rects of the views (NSView) decide what the pointer looks like when no view has said so with -set
   while handling the motion. */
@interface NSCursor : NSObject
+ (NSCursor *)arrowCursor;
+ (NSCursor *)IBeamCursor;
+ (NSCursor *)IBeamCursorForVerticalLayout;
+ (NSCursor *)crosshairCursor;
+ (NSCursor *)closedHandCursor;
+ (NSCursor *)openHandCursor;
+ (NSCursor *)pointingHandCursor;
+ (NSCursor *)resizeLeftCursor;
+ (NSCursor *)resizeRightCursor;
+ (NSCursor *)resizeLeftRightCursor;
+ (NSCursor *)resizeUpCursor;
+ (NSCursor *)resizeDownCursor;
+ (NSCursor *)resizeUpDownCursor;
+ (NSCursor *)disappearingItemCursor;
+ (NSCursor *)operationNotAllowedCursor;
+ (NSCursor *)dragLinkCursor;
+ (NSCursor *)dragCopyCursor;
+ (NSCursor *)contextualMenuCursor;
/* The cursor which was set last (the arrow before any was) */
+ (NSCursor *)currentCursor;
/* The pointer is not drawn while hidden (calls nest), or until it moves */
+ (void)hide;
+ (void)unhide;
+ (void)setHiddenUntilMouseMoves:(BOOL)flag;
- (void)set;
/* push makes the receiver the current cursor and keeps the previous one; +pop brings that back */
- (void)push;
+ (void)pop;
- (void)pop;
@end

@interface NSColorSpace : NSObject
+ (NSColorSpace *)sRGBColorSpace;
+ (NSColorSpace *)genericRGBColorSpace;
+ (NSColorSpace *)deviceRGBColorSpace;
@end

@interface NSGradient : NSObject
- (instancetype)initWithStartingColor:(NSColor *)startingColor endingColor:(NSColor *)endingColor;
- (instancetype)initWithColors:(NSArray<NSColor *> *)colorArray;
- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle;
@end

@interface NSAffineTransform : NSObject
+ (NSAffineTransform *)transform;
- (void)translateXBy:(CGFloat)deltaX yBy:(CGFloat)deltaY;
- (void)scaleBy:(CGFloat)scale;
- (void)scaleXBy:(CGFloat)scaleX yBy:(CGFloat)scaleY;
- (void)concat;
@end

@interface NSBitmapImageRep : NSObject
@property (readonly) NSInteger pixelsWide;
@property (readonly) NSInteger pixelsHigh;
@property (readonly) unsigned char *bitmapData;
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
                              pixelsWide:(NSInteger)width
                              pixelsHigh:(NSInteger)height
                           bitsPerSample:(NSInteger)bps
                         samplesPerPixel:(NSInteger)spp
                                hasAlpha:(BOOL)alpha
                                isPlanar:(BOOL)isPlanar
                          colorSpaceName:(NSString *)colorSpaceName
                             bytesPerRow:(NSInteger)rBytes
                            bitsPerPixel:(NSInteger)pBits;
@end

/* --- Stubbed macOS-specific AppKit helpers --- */

@interface NSVisualEffectView : NSView
@property (nonatomic, assign) NSVisualEffectMaterial material;
@property (nonatomic, assign) NSVisualEffectBlendingMode blendingMode;
@property (nonatomic, assign) NSVisualEffectState state;
@end

@interface NSTrackingArea : NSObject
@property (readonly) NSRect rect;
@property (readonly) NSTrackingAreaOptions options;
@property (readonly, weak) id owner;
@property (readonly, copy) NSDictionary *userInfo;
- (instancetype)initWithRect:(NSRect)rect
                     options:(NSTrackingAreaOptions)options
                       owner:(id)owner
                    userInfo:(NSDictionary *)userInfo;
@end

@interface NSAnimationContext : NSObject
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) BOOL allowsImplicitAnimation;
@property (nonatomic, strong) id timingFunction;
+ (NSAnimationContext *)currentContext;
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes
        completionHandler:(void (^)(void))completionHandler;
@end

@interface NSAppearance : NSObject
@property (readonly, copy) NSString *name;
+ (NSAppearance *)appearanceNamed:(NSString *)name;
+ (NSAppearance *)currentAppearance;
/* The first of the names which is the same kind (light or dark) as the receiver, nil if there is none */
- (NSString *)bestMatchFromAppearancesWithNames:(NSArray<NSString *> *)appearances;
@end

@interface NSTrackingSeparatorToolbarItem : NSToolbarItem
+ (instancetype)trackingSeparatorToolbarItemWithIdentifier:(NSToolbarItemIdentifier)identifier
                                                 splitView:(NSSplitView *)splitView
                                              dividerIndex:(NSInteger)dividerIndex;
@end

#endif /* APEKITTEN_APPKIT_COMPAT_H */
