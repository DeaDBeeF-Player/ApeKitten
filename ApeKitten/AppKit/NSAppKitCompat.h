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

NS_ASSUME_NONNULL_BEGIN

typedef NS_OPTIONS(NSUInteger, NSAutoresizingMaskOptions) {
    NSViewNotSizable NS_SWIFT_NAME(none) = 0,
    NSViewMinXMargin NS_SWIFT_NAME(minXMargin) = 1 << 0,
    NSViewWidthSizable NS_SWIFT_NAME(width) = 1 << 1,
    NSViewMaxXMargin NS_SWIFT_NAME(maxXMargin) = 1 << 2,
    NSViewMinYMargin NS_SWIFT_NAME(minYMargin) = 1 << 3,
    NSViewHeightSizable NS_SWIFT_NAME(height) = 1 << 4,
    NSViewMaxYMargin NS_SWIFT_NAME(maxYMargin) = 1 << 5
} NS_SWIFT_NAME(NSView.AutoresizingMask);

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
} NS_SWIFT_NAME(NSButton.BezelStyle);

typedef NS_ENUM(NSUInteger, NSTextFieldBezelStyle) {
    NSTextFieldSquareBezel = 0,
    NSTextFieldRoundedBezel = 1
} NS_SWIFT_NAME(NSTextField.BezelStyle);

typedef NS_ENUM(NSUInteger, NSCellImagePosition) {
    NSNoImage = 0,
    NSImageOnly = 1,
    NSImageLeft = 2,
    NSImageRight = 3,
    NSImageBelow = 4,
    NSImageAbove = 5,
    NSImageOverlaps = 6
} NS_SWIFT_NAME(NSControl.ImagePosition);

typedef NS_ENUM(NSUInteger, NSCompositingOperation) {
    NSCompositingOperationClear = 0,
    NSCompositingOperationCopy = 1,
    NSCompositingOperationSourceOver = 2,
    NSCompositingOperationSourceIn = 3,
    NSCompositingOperationSourceOut = 4,
    NSCompositingOperationSourceAtop = 5,
    NSCompositingOperationDestinationOver = 6,
    NSCompositingOperationDestinationIn = 7,
    NSCompositingOperationDestinationOut = 8,
    NSCompositingOperationDestinationAtop = 9,
    NSCompositingOperationXOR NS_SWIFT_NAME(xor) = 10,
    NSCompositingOperationPlusDarker = 11, /* APEKITTEN STUB: with GTK this is NSCompositingOperationMultiply */
    NSCompositingOperationHighlight = 12, /* the same as NSCompositingOperationSourceOver */
    NSCompositingOperationPlusLighter = 13,
    NSCompositingOperationMultiply = 14,
    NSCompositingOperationScreen = 15,
    NSCompositingOperationOverlay = 16,
    NSCompositingOperationDarken = 17,
    NSCompositingOperationLighten = 18,
    NSCompositingOperationColorDodge = 19,
    NSCompositingOperationColorBurn = 20,
    NSCompositingOperationSoftLight = 21,
    NSCompositingOperationHardLight = 22,
    NSCompositingOperationDifference = 23,
    NSCompositingOperationExclusion = 24,
    NSCompositingOperationHue = 25,
    NSCompositingOperationSaturation = 26,
    NSCompositingOperationColor = 27,
    NSCompositingOperationLuminosity = 28
};

typedef NS_ENUM(NSUInteger, NSSegmentSwitchTracking) {
    NSSegmentSwitchTrackingSelectOne = 0,
    NSSegmentSwitchTrackingSelectAny = 1,
    NSSegmentSwitchTrackingMomentary = 2
} NS_SWIFT_NAME(NSSegmentedControl.SwitchTracking);

typedef NS_ENUM(NSInteger, NSSegmentStyle) {
    NSSegmentStyleAutomatic = 0,
    NSSegmentStyleRounded = 1,
    NSSegmentStyleSmallSquare = 6
} NS_SWIFT_NAME(NSSegmentedControl.Style);

typedef NS_ENUM(NSInteger, NSSegmentDistribution) {
    NSSegmentDistributionFit = 0,
    NSSegmentDistributionFill = 1,
    NSSegmentDistributionFillEqually = 2
} NS_SWIFT_NAME(NSSegmentedControl.Distribution);

typedef NS_OPTIONS(NSUInteger, NSTableColumnResizingOptions) {
    NSTableColumnNoResizing = 0,
    NSTableColumnAutoresizingMask = 1 << 0,
    NSTableColumnUserResizingMask = 1 << 1
} NS_SWIFT_NAME(NSTableColumn.ResizingOptions);

typedef NS_ENUM(NSInteger, NSTableViewRowSizeStyle) {
    NSTableViewRowSizeStyleDefault = -1,
    NSTableViewRowSizeStyleCustom = 0,
    NSTableViewRowSizeStyleSmall = 1,
    NSTableViewRowSizeStyleMedium = 2,
    NSTableViewRowSizeStyleLarge = 3
} NS_SWIFT_NAME(NSTableView.RowSizeStyle);

typedef NS_ENUM(NSUInteger, NSTableViewColumnAutoresizingStyle) {
    NSTableViewNoColumnAutoresizing = 0,
    NSTableViewUniformColumnAutoresizingStyle = 1,
    NSTableViewSequentialColumnAutoresizingStyle = 2,
    NSTableViewReverseSequentialColumnAutoresizingStyle = 3,
    NSTableViewLastColumnOnlyAutoresizingStyle = 4,
    NSTableViewFirstColumnOnlyAutoresizingStyle = 5
} NS_SWIFT_NAME(NSTableView.ColumnAutoresizingStyle);

typedef NS_ENUM(NSInteger, NSTableViewStyle) {
    NSTableViewStyleAutomatic = 0,
    NSTableViewStyleFullWidth = 1,
    NSTableViewStyleInset = 2,
    NSTableViewStyleSourceList = 3,
    NSTableViewStylePlain = 4
} NS_SWIFT_NAME(NSTableView.Style);

typedef NS_OPTIONS(NSUInteger, NSTableViewAnimationOptions) {
    NSTableViewAnimationEffectNone = 0,
    NSTableViewAnimationSlideUp = 0x10,
    NSTableViewAnimationSlideDown = 0x20
} NS_SWIFT_NAME(NSTableView.AnimationOptions);

typedef NS_ENUM(NSInteger, NSSplitViewDividerStyle) {
    NSSplitViewDividerStyleThick = 1,
    NSSplitViewDividerStyleThin = 2,
    NSSplitViewDividerStylePaneSplitter = 3
} NS_SWIFT_NAME(NSSplitView.DividerStyle);

typedef NS_ENUM(NSInteger, NSTableViewSelectionHighlightStyle) {
    NSTableViewSelectionHighlightStyleNone = -1,
    NSTableViewSelectionHighlightStyleRegular = 0,
    NSTableViewSelectionHighlightStyleSourceList = 1
} NS_SWIFT_NAME(NSTableView.SelectionHighlightStyle);

typedef NS_ENUM(NSInteger, NSDraggingFormation) {
    NSDraggingFormationDefault = 0,
    NSDraggingFormationNone = 1
};

typedef NS_ENUM(NSInteger, NSStackViewDistribution) {
    NSStackViewDistributionGravityAreas = -1,
    NSStackViewDistributionFill = 0,
    NSStackViewDistributionFillEqually = 1,
    NSStackViewDistributionFillProportionally = 2,
    NSStackViewDistributionEqualSpacing = 3,
    NSStackViewDistributionEqualCentering = 4
} NS_SWIFT_NAME(NSStackView.Distribution);

typedef NS_ENUM(NSInteger, NSGridCellPlacement) {
    NSGridCellPlacementInherited = 0,
    NSGridCellPlacementNone = 1,
    NSGridCellPlacementLeading = 2,
    NSGridCellPlacementTop = 2,
    NSGridCellPlacementTrailing = 3,
    NSGridCellPlacementBottom = 3,
    NSGridCellPlacementCenter = 4,
    NSGridCellPlacementFill = 5
} NS_SWIFT_NAME(NSGridCell.Placement);

typedef NS_ENUM(NSInteger, NSGridRowAlignment) {
    NSGridRowAlignmentInherited = 0,
    NSGridRowAlignmentNone = 1,
    NSGridRowAlignmentFirstBaseline = 2,
    NSGridRowAlignmentLastBaseline = 3
} NS_SWIFT_NAME(NSGridRow.Alignment);

typedef NS_ENUM(NSInteger, NSViewLayerContentsRedrawPolicy) {
    NSViewLayerContentsRedrawNever = 0,
    NSViewLayerContentsRedrawOnSetNeedsDisplay = 1,
    NSViewLayerContentsRedrawDuringViewResize = 2
} NS_SWIFT_NAME(NSView.LayerContentsRedrawPolicy);

typedef NS_ENUM(NSInteger, NSVisualEffectMaterial) {
    NSVisualEffectMaterialAppearanceBased = 0,
    NSVisualEffectMaterialHUDWindow = 13
} NS_SWIFT_NAME(NSVisualEffectView.Material);

typedef NS_ENUM(NSInteger, NSVisualEffectBlendingMode) {
    NSVisualEffectBlendingModeBehindWindow = 0,
    NSVisualEffectBlendingModeWithinWindow = 1
} NS_SWIFT_NAME(NSVisualEffectView.BlendingMode);

typedef NS_ENUM(NSInteger, NSVisualEffectState) {
    NSVisualEffectStateFollowsWindowActiveState = 0,
    NSVisualEffectStateActive = 1,
    NSVisualEffectStateInactive = 2
} NS_SWIFT_NAME(NSVisualEffectView.State);

typedef NS_ENUM(NSUInteger, NSControlSize) {
    NSControlSizeRegular = 0,
    NSControlSizeSmall = 1,
    NSControlSizeMini = 2
} NS_SWIFT_NAME(NSControl.ControlSize);

typedef NS_ENUM(NSUInteger, NSToolbarDisplayMode) {
    NSToolbarDisplayModeDefault = 0,
    NSToolbarDisplayModeIconAndLabel = 1,
    NSToolbarDisplayModeIconOnly = 2,
    NSToolbarDisplayModeLabelOnly = 3
} NS_SWIFT_NAME(NSToolbar.DisplayMode);

typedef NS_ENUM(NSUInteger, NSToolbarSizeMode) {
    NSToolbarSizeModeDefault = 0,
    NSToolbarSizeModeRegular = 1,
    NSToolbarSizeModeSmall = 2
} NS_SWIFT_NAME(NSToolbar.SizeMode);

typedef NS_ENUM(NSInteger, NSTitlebarSeparatorStyle) {
    NSTitlebarSeparatorStyleAutomatic = 0,
    NSTitlebarSeparatorStyleNone = 1,
    NSTitlebarSeparatorStyleLine = 2
};

typedef NS_ENUM(NSInteger, NSWindowOrderingMode) {
    NSWindowAbove = 1,
    NSWindowBelow = -1,
    NSWindowOut = 0
} NS_SWIFT_NAME(NSWindow.OrderingMode);

typedef NS_ENUM(NSUInteger, NSWindowButton) {
    NSWindowCloseButton = 0,
    NSWindowMiniaturizeButton = 1,
    NSWindowZoomButton = 2
} NS_SWIFT_NAME(NSWindow.ButtonType);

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
    NSLayoutAttributeFirstBaseline = 12,
    NSLayoutAttributeNotAnAttribute = 0
} NS_SWIFT_NAME(NSLayoutConstraint.Attribute);

typedef NS_OPTIONS(NSUInteger, NSTrackingAreaOptions) {
    NSTrackingMouseEnteredAndExited    = 0x01,
    NSTrackingMouseMoved               = 0x02,
    NSTrackingCursorUpdate             = 0x04,  /* cursorUpdate: when the pointer comes in; not with ActiveAlways */
    /* when the area counts: one of these */
    NSTrackingActiveWhenFirstResponder = 0x10,
    NSTrackingActiveInKeyWindow        = 0x20,
    NSTrackingActiveInActiveApp        = 0x40,
    NSTrackingActiveAlways             = 0x80,
    NSTrackingAssumeInside             = 0x100, /* the first event is mouseExited:, wherever the pointer is at first */
    NSTrackingInVisibleRect            = 0x200,
    NSTrackingEnabledDuringMouseDrag   = 0x400  /* mouseEntered: with a button down too, not only after the release */
} NS_SWIFT_NAME(NSTrackingArea.Options);

enum {
    NSUpArrowFunctionKey    = 0xF700,
    NSDownArrowFunctionKey  = 0xF701,
    NSLeftArrowFunctionKey  = 0xF702,
    NSRightArrowFunctionKey = 0xF703,
    NSInsertFunctionKey     = 0xF727,
    NSDeleteFunctionKey     = 0xF728,
    NSHomeFunctionKey      = 0xF729,
    NSEndFunctionKey        = 0xF72B,
    NSPageUpFunctionKey     = 0xF72C,
    NSPageDownFunctionKey   = 0xF72D
};

/* Function keys, same values as AppKit's NSEvent.h (F1 = 0xF704 ... F35 = 0xF726) */
enum {
    NSF1FunctionKey  = 0xF704,
    NSF2FunctionKey  = 0xF705,
    NSF3FunctionKey  = 0xF706,
    NSF4FunctionKey  = 0xF707,
    NSF5FunctionKey  = 0xF708,
    NSF6FunctionKey  = 0xF709,
    NSF7FunctionKey  = 0xF70A,
    NSF8FunctionKey  = 0xF70B,
    NSF9FunctionKey  = 0xF70C,
    NSF10FunctionKey = 0xF70D,
    NSF11FunctionKey = 0xF70E,
    NSF12FunctionKey = 0xF70F,
    NSF13FunctionKey = 0xF710,
    NSF14FunctionKey = 0xF711,
    NSF15FunctionKey = 0xF712,
    NSF16FunctionKey = 0xF713,
    NSF17FunctionKey = 0xF714,
    NSF18FunctionKey = 0xF715,
    NSF19FunctionKey = 0xF716,
    NSF20FunctionKey = 0xF717,
    NSF21FunctionKey = 0xF718,
    NSF22FunctionKey = 0xF719,
    NSF23FunctionKey = 0xF71A,
    NSF24FunctionKey = 0xF71B,
    NSF25FunctionKey = 0xF71C,
    NSF26FunctionKey = 0xF71D,
    NSF27FunctionKey = 0xF71E,
    NSF28FunctionKey = 0xF71F,
    NSF29FunctionKey = 0xF720,
    NSF30FunctionKey = 0xF721,
    NSF31FunctionKey = 0xF722,
    NSF32FunctionKey = 0xF723,
    NSF33FunctionKey = 0xF724,
    NSF34FunctionKey = 0xF725,
    NSF35FunctionKey = 0xF726
};

enum {
    kGenericFolderIcon = 0x666C6472
};

extern NSString *NSFileTypeForHFSTypeCode(uint32_t hfsFileTypeCode);

static const NSEventModifierFlags NSEventModifierFlagDeviceIndependentFlagsMask = 0xffff0000UL;

typedef CGFloat NSFontWeight NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSFont.Weight);
static const NSFontWeight NSFontWeightRegular NS_SWIFT_NAME(regular) = 0.0;
static const NSFontWeight NSFontWeightMedium NS_SWIFT_NAME(medium) = 0.23;
static const NSFontWeight NSFontWeightSemibold NS_SWIFT_NAME(semibold) = 0.30;
static const NSFontWeight NSFontWeightBold NS_SWIFT_NAME(bold) = 0.40;

typedef NSString *NSFontTextStyle NS_TYPED_ENUM NS_SWIFT_NAME(NSFont.TextStyle);
extern NSFontTextStyle const NSFontTextStyleTitle1;
extern NSFontTextStyle const NSFontTextStyleTitle3;
extern NSFontTextStyle const NSFontTextStyleBody;

extern NSString *const NSFilenamesPboardType NS_SWIFT_UNAVAILABLE("use 'PasteboardType.fileURL'");
extern NSString *const NSStringPboardType NS_SWIFT_UNAVAILABLE("use 'PasteboardType.string'");

extern NSString *const NSImageNameAddTemplate NS_SWIFT_NAME(NSImage.addTemplateName);
extern NSString *const NSImageNameRemoveTemplate NS_SWIFT_NAME(NSImage.removeTemplateName);
extern NSString *const NSImageNameActionTemplate NS_SWIFT_NAME(NSImage.actionTemplateName);
extern NSString *const NSImageNameListViewTemplate NS_SWIFT_NAME(NSImage.listViewTemplateName);
extern NSString *const NSImageNameStopProgressTemplate NS_SWIFT_NAME(NSImage.stopProgressTemplateName);
extern NSString *const NSImageNameStopProgressFreestandingTemplate NS_SWIFT_NAME(NSImage.stopProgressFreestandingTemplateName);
extern NSString *const NSImageNameMultipleDocuments NS_SWIFT_NAME(NSImage.multipleDocumentsName);
extern NSString *const NSImageNameCaution NS_SWIFT_NAME(NSImage.cautionName);
extern NSString *const NSImageNameRefreshTemplate NS_SWIFT_NAME(NSImage.refreshTemplateName);
extern NSString *const NSImageNameRefreshFreestandingTemplate NS_SWIFT_NAME(NSImage.refreshFreestandingTemplateName);
extern NSString *const NSImageNameRevealFreestandingTemplate NS_SWIFT_NAME(NSImage.revealFreestandingTemplateName);
extern NSString *const NSImageNameFollowLinkFreestandingTemplate NS_SWIFT_NAME(NSImage.followLinkFreestandingTemplateName);
extern NSString *const NSImageNameInvalidDataFreestandingTemplate NS_SWIFT_NAME(NSImage.invalidDataFreestandingTemplateName);
extern NSString *const NSImageNameGoLeftTemplate NS_SWIFT_NAME(NSImage.goLeftTemplateName);
extern NSString *const NSImageNameGoRightTemplate NS_SWIFT_NAME(NSImage.goRightTemplateName);
extern NSString *const NSImageNameGoBackTemplate NS_SWIFT_NAME(NSImage.goBackTemplateName);
extern NSString *const NSImageNameGoForwardTemplate NS_SWIFT_NAME(NSImage.goForwardTemplateName);
extern NSString *const NSImageNameQuickLookTemplate NS_SWIFT_NAME(NSImage.quickLookTemplateName);
extern NSString *const NSImageNameShareTemplate NS_SWIFT_NAME(NSImage.shareTemplateName);
extern NSString *const NSImageNameIconViewTemplate NS_SWIFT_NAME(NSImage.iconViewTemplateName);
extern NSString *const NSImageNameColumnViewTemplate NS_SWIFT_NAME(NSImage.columnViewTemplateName);
extern NSString *const NSImageNameFlowViewTemplate NS_SWIFT_NAME(NSImage.flowViewTemplateName);
extern NSString *const NSImageNamePathTemplate NS_SWIFT_NAME(NSImage.pathTemplateName);
extern NSString *const NSImageNameLockLockedTemplate NS_SWIFT_NAME(NSImage.lockLockedTemplateName);
extern NSString *const NSImageNameLockUnlockedTemplate NS_SWIFT_NAME(NSImage.lockUnlockedTemplateName);
extern NSString *const NSImageNameHomeTemplate NS_SWIFT_NAME(NSImage.homeTemplateName);
extern NSString *const NSImageNameBookmarksTemplate NS_SWIFT_NAME(NSImage.bookmarksTemplateName);
extern NSString *const NSImageNameSmartBadgeTemplate NS_SWIFT_NAME(NSImage.smartBadgeTemplateName);
extern NSString *const NSImageNameEnterFullScreenTemplate NS_SWIFT_NAME(NSImage.enterFullScreenTemplateName);
extern NSString *const NSImageNameExitFullScreenTemplate NS_SWIFT_NAME(NSImage.exitFullScreenTemplateName);
extern NSString *const NSImageNameMenuOnStateTemplate NS_SWIFT_NAME(NSImage.menuOnStateTemplateName);
extern NSString *const NSImageNameMenuMixedStateTemplate NS_SWIFT_NAME(NSImage.menuMixedStateTemplateName);
extern NSString *const NSImageNameFolder NS_SWIFT_NAME(NSImage.folderName);
extern NSString *const NSImageNameFolderSmart NS_SWIFT_NAME(NSImage.folderSmartName);
extern NSString *const NSImageNameFolderBurnable NS_SWIFT_NAME(NSImage.folderBurnableName);
extern NSString *const NSImageNameTrashEmpty NS_SWIFT_NAME(NSImage.trashEmptyName);
extern NSString *const NSImageNameTrashFull NS_SWIFT_NAME(NSImage.trashFullName);
extern NSString *const NSImageNameInfo NS_SWIFT_NAME(NSImage.infoName);
extern NSString *const NSImageNameAdvanced NS_SWIFT_NAME(NSImage.advancedName);
extern NSString *const NSImageNamePreferencesGeneral NS_SWIFT_NAME(NSImage.preferencesGeneralName);
extern NSString *const NSImageNameNetwork NS_SWIFT_NAME(NSImage.networkName);
extern NSString *const NSImageNameUser NS_SWIFT_NAME(NSImage.userName);
extern NSString *const NSImageNameUserGroup NS_SWIFT_NAME(NSImage.userGroupName);
extern NSString *const NSImageNameEveryone NS_SWIFT_NAME(NSImage.everyoneName);
extern NSString *const NSImageNameComputer NS_SWIFT_NAME(NSImage.computerName);
extern NSString *const NSImageNameApplicationIcon NS_SWIFT_NAME(NSImage.applicationIconName);
extern NSString *const NSImageNameStatusAvailable NS_SWIFT_NAME(NSImage.statusAvailableName);
extern NSString *const NSImageNameStatusPartiallyAvailable NS_SWIFT_NAME(NSImage.statusPartiallyAvailableName);
extern NSString *const NSImageNameStatusUnavailable NS_SWIFT_NAME(NSImage.statusUnavailableName);
extern NSString *const NSImageNameStatusNone NS_SWIFT_NAME(NSImage.statusNoneName);
extern NSString *const NSImageNameTouchBarPlayTemplate NS_SWIFT_NAME(NSImage.touchBarPlayTemplateName);
extern NSString *const NSImageNameTouchBarPauseTemplate NS_SWIFT_NAME(NSImage.touchBarPauseTemplateName);
extern NSString *const NSImageNameTouchBarPlayPauseTemplate NS_SWIFT_NAME(NSImage.touchBarPlayPauseTemplateName);
extern NSString *const NSImageNameTouchBarSkipBackTemplate NS_SWIFT_NAME(NSImage.touchBarSkipBackTemplateName);
extern NSString *const NSImageNameTouchBarSkipAheadTemplate NS_SWIFT_NAME(NSImage.touchBarSkipAheadTemplateName);
extern NSString *const NSImageNameTouchBarRewindTemplate NS_SWIFT_NAME(NSImage.touchBarRewindTemplateName);
extern NSString *const NSImageNameTouchBarFastForwardTemplate NS_SWIFT_NAME(NSImage.touchBarFastForwardTemplateName);
extern NSString *const NSImageNameTouchBarAddTemplate NS_SWIFT_NAME(NSImage.touchBarAddTemplateName);
extern NSString *const NSImageNameTouchBarDeleteTemplate NS_SWIFT_NAME(NSImage.touchBarDeleteTemplateName);
extern NSString *const NSImageNameTouchBarSearchTemplate NS_SWIFT_NAME(NSImage.touchBarSearchTemplateName);
extern NSString *const NSImageNameTouchBarFolderTemplate NS_SWIFT_NAME(NSImage.touchBarFolderTemplateName);
extern NSString *const NSImageNameTouchBarSidebarTemplate NS_SWIFT_NAME(NSImage.touchBarSidebarTemplateName);
extern NSString *const NSImageNameTouchBarAudioOutputMuteTemplate NS_SWIFT_NAME(NSImage.touchBarAudioOutputMuteTemplateName);
extern NSString *const NSImageNameTouchBarAudioOutputVolumeLowTemplate NS_SWIFT_NAME(NSImage.touchBarAudioOutputVolumeLowTemplateName);
extern NSString *const NSImageNameTouchBarAudioOutputVolumeMediumTemplate NS_SWIFT_NAME(NSImage.touchBarAudioOutputVolumeMediumTemplateName);
extern NSString *const NSImageNameTouchBarAudioOutputVolumeHighTemplate NS_SWIFT_NAME(NSImage.touchBarAudioOutputVolumeHighTemplateName);
extern NSString *const NSImageNameTouchBarGoBackTemplate NS_SWIFT_NAME(NSImage.touchBarGoBackTemplateName);
extern NSString *const NSImageNameTouchBarGoForwardTemplate NS_SWIFT_NAME(NSImage.touchBarGoForwardTemplateName);
extern NSString *const NSImageNameTouchBarRefreshTemplate NS_SWIFT_NAME(NSImage.touchBarRefreshTemplateName);
extern NSString *const NSImageNameTouchBarShareTemplate NS_SWIFT_NAME(NSImage.touchBarShareTemplateName);

extern NSString *const NSAppearanceNameAqua;
extern NSString *const NSAppearanceNameDarkAqua;
extern NSString *const NSAppearanceNameVibrantLight;
extern NSString *const NSAppearanceNameVibrantDark;

extern NSString *const NSWindowWillCloseNotification NS_SWIFT_NAME(NSWindow.willCloseNotification);
extern NSString *const NSWindowDidBecomeKeyNotification NS_SWIFT_NAME(NSWindow.didBecomeKeyNotification);
extern NSString *const NSWindowDidResignKeyNotification NS_SWIFT_NAME(NSWindow.didResignKeyNotification);
extern NSString *const NSWindowDidBecomeMainNotification NS_SWIFT_NAME(NSWindow.didBecomeMainNotification);
extern NSString *const NSWindowDidResignMainNotification NS_SWIFT_NAME(NSWindow.didResignMainNotification);
/* The frame has another size, whoever changed it. On GTK a shown window tells of a size which the program sets a moment
   after -setFrame:display:, when it has it. */
extern NSString *const NSWindowDidResizeNotification NS_SWIFT_NAME(NSWindow.didResizeNotification);
/* The window's scale factor changed (it moved to a monitor with another scale); the userInfo has the old factor
   (NSNumber) under NSBackingPropertyOldScaleFactorKey */
extern NSString *const NSWindowDidChangeBackingPropertiesNotification NS_SWIFT_NAME(NSWindow.didChangeBackingPropertiesNotification);
extern NSString *const NSBackingPropertyOldScaleFactorKey NS_SWIFT_NAME(NSWindow.oldScaleFactorUserInfoKey);
extern NSString *const NSWindowDidChangeOcclusionStateNotification NS_SWIFT_NAME(NSWindow.didChangeOcclusionStateNotification);
/* The program became the active one, or another one did (see -[NSApplication isActive]) */
extern NSString *const NSApplicationWillBecomeActiveNotification NS_SWIFT_NAME(NSApplication.willBecomeActiveNotification);
extern NSString *const NSApplicationDidBecomeActiveNotification NS_SWIFT_NAME(NSApplication.didBecomeActiveNotification);
extern NSString *const NSApplicationWillResignActiveNotification NS_SWIFT_NAME(NSApplication.willResignActiveNotification);
extern NSString *const NSApplicationDidResignActiveNotification NS_SWIFT_NAME(NSApplication.didResignActiveNotification);
extern NSString *const NSViewFrameDidChangeNotification NS_SWIFT_NAME(NSView.frameDidChangeNotification);
extern NSString *const NSViewBoundsDidChangeNotification NS_SWIFT_NAME(NSView.boundsDidChangeNotification);
extern NSString *const NSControlTextDidBeginEditingNotification NS_SWIFT_NAME(NSControl.textDidBeginEditingNotification);
extern NSString *const NSControlTextDidChangeNotification NS_SWIFT_NAME(NSControl.textDidChangeNotification);
extern NSString *const NSControlTextDidEndEditingNotification NS_SWIFT_NAME(NSControl.textDidEndEditingNotification);
/* The key of the userInfo of the end of editing notification: what moved the user on (an NSNumber of an NSTextMovement) */
extern NSString *const NSTextMovementUserInfoKey NS_SWIFT_NAME(NSText.movementUserInfoKey);

/* How an edit of a text ended: the number under NSTextMovementUserInfoKey (0 for what is none of the others, as losing
   the focus) */
typedef NS_ENUM(NSInteger, NSTextMovement) {
    NSTextMovementReturn NS_SWIFT_NAME(return) = 0x10,
    NSTextMovementTab NS_SWIFT_NAME(tab) = 0x11,
    NSTextMovementBacktab NS_SWIFT_NAME(backtab) = 0x12,
    NSTextMovementLeft NS_SWIFT_NAME(left) = 0x13,
    NSTextMovementRight NS_SWIFT_NAME(right) = 0x14,
    NSTextMovementUp NS_SWIFT_NAME(up) = 0x15,
    NSTextMovementDown NS_SWIFT_NAME(down) = 0x16,
    NSTextMovementCancel NS_SWIFT_NAME(cancel) = 0x17,
    NSTextMovementOther NS_SWIFT_NAME(other) = 0
};
enum {
    NSIllegalTextMovement = 0,
    NSReturnTextMovement = 0x10,
    NSTabTextMovement = 0x11,
    NSBacktabTextMovement = 0x12,
    NSLeftTextMovement = 0x13,
    NSRightTextMovement = 0x14,
    NSUpTextMovement = 0x15,
    NSDownTextMovement = 0x16,
    NSCancelTextMovement = 0x17,
    NSOtherTextMovement = 0
};

/* --- Delegate Protocols --- */

@protocol NSWindowDelegate <NSObject>
@optional
- (BOOL)windowShouldClose:(NSWindow *)sender;
- (void)windowWillClose:(NSNotification *)notification;
- (void)windowDidResize:(NSNotification *)notification;
- (void)windowDidBecomeKey:(NSNotification *)notification;
- (void)windowDidResignKey:(NSNotification *)notification;
- (void)windowDidBecomeMain:(NSNotification *)notification;
- (void)windowDidResignMain:(NSNotification *)notification;
/* The user drags the edge of the window: the size the frame is to have, which may be the one asked about. Not for a size
   which the program sets, as in AppKit. On Windows asked before the window takes the size. On GTK the system sizes the
   window and tells afterwards: the window then takes the size the delegate wants, so it may be seen in the other one for
   a moment, and the delegate may be asked too when the content needs more room. Known limit: not asked when the window is
   maximized (AppKit asks for -zoom:). */
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)frameSize;
- (void)windowDidChangeBackingProperties:(NSNotification *)notification;
/* Asked each time the window's undoManager is read, until the window has made one of its own (when this returns nil) */
- (nullable NSUndoManager *)windowWillReturnUndoManager:(NSWindow *)window;
@end

/* The editing delegate methods of AppKit (NSControl.h): NSTextFieldDelegate and NSTableViewDelegate have them.
   Implemented here: the three notifications; textShouldBeginEditing: (asked, before the text of an edit which would be
   the first changes, with the text as it was; NO keeps the text as it was, and it is asked again for the next change);
   textView:doCommandBySelector: (Return: insertNewline:, Escape: cancelOperation:, Tab: insertTab:, Shift-Tab:
   insertBacktab: are offered first; YES: handled); isValidObject: then textShouldEndEditing: (asked, in this order,
   when the user changed the text and something ends the edit (Return, Tab, another field, ...); NO from either keeps
   the edit going; not asked for an edit which changed nothing).
   APEKITTEN STUB: didFailToFormatString:, didFailToValidatePartialString: and textView:completions: are declared and
   never called. */
@protocol NSTextFieldDelegate <NSControlTextEditingDelegate>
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
- (NSRect)splitView:(NSSplitView *)splitView effectiveRect:(NSRect)proposedEffectiveRect forDrawnRect:(NSRect)drawnRect ofDividerAtIndex:(NSInteger)dividerIndex;
- (void)splitViewDidResizeSubviews:(NSNotification *)notification;
@end

/* --- Controls, Views & Layout Helpers --- */

@interface NSSecureTextField : NSTextField
@end

extern NSString *const NSComboBoxSelectionDidChangeNotification NS_SWIFT_NAME(NSComboBox.selectionDidChangeNotification);
extern NSString *const NSComboBoxWillPopUpNotification NS_SWIFT_NAME(NSComboBox.willPopUpNotification);
extern NSString *const NSComboBoxWillDismissNotification NS_SWIFT_NAME(NSComboBox.willDismissNotification);

@protocol NSComboBoxDelegate <NSTextFieldDelegate>
@optional
- (void)comboBoxSelectionDidChange:(NSNotification *)notification;
- (void)comboBoxWillPopUp:(NSNotification *)notification;
- (void)comboBoxWillDismiss:(NSNotification *)notification;
@end

@interface NSComboBox : NSTextField
@property (readonly) NSInteger numberOfItems;
@property (readonly) NSInteger indexOfSelectedItem;
@property (nonatomic, assign) NSInteger numberOfVisibleItems;
@property (nonatomic, assign) BOOL completes;
@property (readonly, copy) NSArray *objectValues;
@property (nullable, readonly, strong) id objectValueOfSelectedItem;
- (void)addItemWithObjectValue:(id)object NS_SWIFT_NAME(addItem(withObjectValue:));
- (void)addItemsWithObjectValues:(NSArray *)objects NS_SWIFT_NAME(addItems(withObjectValues:));
- (void)insertItemWithObjectValue:(id)object atIndex:(NSInteger)index NS_SWIFT_NAME(insertItem(withObjectValue:at:));
- (void)removeItemWithObjectValue:(id)object NS_SWIFT_NAME(removeItem(withObjectValue:));
- (void)removeItemAtIndex:(NSInteger)index;
- (void)removeAllItems;
- (void)selectItemAtIndex:(NSInteger)index;
- (void)deselectItemAtIndex:(NSInteger)index;
- (void)selectItemWithObjectValue:(nullable id)object NS_SWIFT_NAME(selectItem(withObjectValue:));
- (id)itemObjectValueAtIndex:(NSInteger)index;
- (NSInteger)indexOfItemWithObjectValue:(id)object NS_SWIFT_NAME(indexOfItem(withObjectValue:));
@end

/* APEKITTEN STUB (partly): the cell of an NSTextField (see NSCell.h); text colour, background, placeholder are the field's
   (a cell of no field keeps them), bezelStyle and the attributed placeholder are only kept, setUpFieldEditorAttributes:
   changes nothing */
@interface NSTextFieldCell : NSActionCell
- (instancetype)initTextCell:(NSString *)string NS_DESIGNATED_INITIALIZER;
@property (nullable, nonatomic, strong) NSColor *backgroundColor;
@property (nonatomic, assign) BOOL drawsBackground;
@property (nullable, nonatomic, strong) NSColor *textColor;
@property (nullable, nonatomic, copy) NSString *placeholderString;
@property (nullable, nonatomic, copy) NSAttributedString *placeholderAttributedString; /* APEKITTEN STUB: only kept */
@property (nonatomic, assign) NSUInteger bezelStyle; /* APEKITTEN STUB: only kept */
- (NSText *)setUpFieldEditorAttributes:(NSText *)textObj; /* APEKITTEN STUB: returns its argument */
@end

@interface NSSearchFieldCell : NSTextFieldCell
@property (nullable, nonatomic, strong) id cancelButtonCell;
@end

@interface NSTableRowView : NSView
@property (nonatomic, assign, getter=isSelected) BOOL selected;
@property (nonatomic, assign, getter=isEmphasized) BOOL emphasized;
@property (nonatomic, readonly) NSBackgroundStyle interiorBackgroundStyle;
- (nullable id)viewAtColumn:(NSInteger)column;
@end

typedef NS_ENUM(NSInteger, NSSplitViewItemBehavior) {
    NSSplitViewItemBehaviorDefault = 0,
    NSSplitViewItemBehaviorSidebar = 1,
    NSSplitViewItemBehaviorContentList = 2
} NS_SWIFT_NAME(NSSplitViewItem.Behavior);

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
+ (instancetype)sidebarWithViewController:(NSViewController *)viewController NS_SWIFT_NAME(init(sidebarWithViewController:));
@end

@interface NSSplitViewController : NSViewController
@property (nonatomic, strong) NSSplitView *splitView;
@property (nonatomic, copy) NSArray<NSSplitViewItem *> *splitViewItems;
- (void)addSplitViewItem:(NSSplitViewItem *)splitViewItem;
- (void)removeSplitViewItem:(NSSplitViewItem *)splitViewItem;
- (nullable NSSplitViewItem *)splitViewItemForViewController:(NSViewController *)viewController;
/* Collapses or expands the first collapsible (sidebar) item */
- (void)toggleSidebar:(nullable id)sender;
@end

@class NSGridView;
@class NSGridRow;
@class NSGridColumn;

@interface NSGridCell : NSObject
@property (class, readonly, strong) NSView *emptyContentView;
/* A view which is set becomes a subview of the grid; the one before stays a subview, but the grid no longer places it */
@property (nullable, nonatomic, strong) NSView *contentView;
@property (nullable, nonatomic, readonly, weak) NSGridRow *row;
@property (nullable, nonatomic, readonly, weak) NSGridColumn *column;
@property (nonatomic, assign) NSGridCellPlacement xPlacement;
@property (nonatomic, assign) NSGridCellPlacement yPlacement;
@end

@interface NSGridRow : NSObject
@property (nullable, nonatomic, readonly, weak) NSGridView *gridView;
@property (nonatomic, readonly) NSInteger numberOfCells;
@property (nonatomic, assign) NSGridRowAlignment yAlignment;
@property (nonatomic, assign) NSGridRowAlignment rowAlignment;
@property (nonatomic, assign) CGFloat topPadding;
@property (nonatomic, assign) CGFloat bottomPadding;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
- (NSGridCell *)cellAtIndex:(NSInteger)index;
- (void)mergeCellsInRange:(NSRange)range;
@end

@interface NSGridColumn : NSObject
@property (nullable, nonatomic, readonly, weak) NSGridView *gridView;
@property (nonatomic, readonly) NSInteger numberOfCells;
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
- (nullable NSString *)stringForType:(NSPasteboardType)type;
- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type;
- (nullable NSData *)dataForType:(NSPasteboardType)type;
- (BOOL)setPropertyList:(id)propertyList forType:(NSPasteboardType)type;
@end

@interface NSScreen : NSObject
@property (readonly) NSRect frame;
@property (readonly) NSRect visibleFrame;
@property (readonly) CGFloat backingScaleFactor;
@property (class, nullable, readonly, strong) NSScreen *mainScreen;
@property (class, readonly, copy) NSArray<NSScreen *> *screens;
@end

/* The standard cursors are shared objects (the same one every time). -set shows the cursor for the window the pointer is
   over; the cursor rects of the views (NSView) decide what the pointer looks like when no view has said so with -set
   while handling the motion. */
@interface NSCursor : NSObject
@property (class, readonly, strong) NSCursor *arrowCursor;
@property (class, readonly, strong) NSCursor *IBeamCursor;
@property (class, readonly, strong) NSCursor *IBeamCursorForVerticalLayout;
@property (class, readonly, strong) NSCursor *crosshairCursor;
@property (class, readonly, strong) NSCursor *closedHandCursor;
@property (class, readonly, strong) NSCursor *openHandCursor;
@property (class, readonly, strong) NSCursor *pointingHandCursor;
@property (class, readonly, strong) NSCursor *resizeLeftCursor;
@property (class, readonly, strong) NSCursor *resizeRightCursor;
@property (class, readonly, strong) NSCursor *resizeLeftRightCursor;
@property (class, readonly, strong) NSCursor *resizeUpCursor;
@property (class, readonly, strong) NSCursor *resizeDownCursor;
@property (class, readonly, strong) NSCursor *resizeUpDownCursor;
@property (class, readonly, strong) NSCursor *disappearingItemCursor;
@property (class, readonly, strong) NSCursor *operationNotAllowedCursor;
@property (class, readonly, strong) NSCursor *dragLinkCursor;
@property (class, readonly, strong) NSCursor *dragCopyCursor;
@property (class, readonly, strong) NSCursor *contextualMenuCursor;
/* The cursor which was set last (the arrow before any was) */
@property (class, readonly, strong) NSCursor *currentCursor;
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
@property (class, readonly, strong) NSColorSpace *sRGBColorSpace;
@property (class, readonly, strong) NSColorSpace *genericRGBColorSpace;
@property (class, readonly, strong) NSColorSpace *deviceRGBColorSpace;
@end

@class NSBezierPath;

/* The first colour goes on before the start of a gradient, the last one after its end */
typedef NS_OPTIONS(NSUInteger, NSGradientDrawingOptions) {
    NSGradientDrawsBeforeStartingLocation = 1 << 0,
    NSGradientDrawsAfterEndingLocation = 1 << 1
} NS_SWIFT_NAME(NSGradient.DrawingOptions);

@interface NSGradient : NSObject <NSCopying>
- (nullable instancetype)initWithStartingColor:(NSColor *)startingColor endingColor:(NSColor *)endingColor;
/* evenly spaced from 0 to 1 */
- (nullable instancetype)initWithColors:(NSArray<NSColor *> *)colorArray;
/* pairs of a colour and its location (a CGFloat), then nil */
- (nullable instancetype)initWithColorsAndLocations:(NSColor *)firstColor, ... __attribute__((sentinel));
/* locations: one for each colour, or NULL for evenly spaced ones. They may be in any order and outside of 0 to 1, which
   is the part that is drawn. There are only RGB colour spaces. */
- (nullable instancetype)initWithColors:(NSArray<NSColor *> *)colorArray
                            atLocations:(nullable const CGFloat *)locations
                             colorSpace:(NSColorSpace *)colorSpace NS_DESIGNATED_INITIALIZER;
@property (readonly, strong) NSColorSpace *colorSpace;
@property (readonly) NSInteger numberOfColorStops;
/* The stops are ordered by location */
- (void)getColor:(NSColor * _Nonnull * _Nullable)color location:(nullable CGFloat *)location atIndex:(NSInteger)index;
- (NSColor *)interpolatedColorAtLocation:(CGFloat)location;
/* angle: in degrees, counterclockwise from the x axis in the coordinates of the current context */
- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle;
/* Inside of the path, which has the two end colours at its first and last points in the direction of the angle */
- (void)drawInBezierPath:(NSBezierPath *)path angle:(CGFloat)angle;
/* These two are limited by the clip of the context only */
- (void)drawFromPoint:(NSPoint)startingPoint
              toPoint:(NSPoint)endingPoint
              options:(NSGradientDrawingOptions)options;
- (void)drawFromCenter:(NSPoint)startCenter
                radius:(CGFloat)startRadius
              toCenter:(NSPoint)endCenter
                radius:(CGFloat)endRadius
               options:(NSGradientDrawingOptions)options;
/* Circles around a point, up to the farthest corner. The point is 0, 0 in the centre and -1 or 1 at the edges. */
- (void)drawInRect:(NSRect)rect relativeCenterPosition:(NSPoint)relativeCenterPosition;
- (void)drawInBezierPath:(NSBezierPath *)path relativeCenterPosition:(NSPoint)relativeCenterPosition;
@end

/* x' = m11*x + m21*y + tX, y' = m12*x + m22*y + tY */
typedef struct {
    CGFloat m11, m12, m21, m22;
    CGFloat tX, tY;
} NSAffineTransformStruct;

@class NSBezierPath;

@interface NSAffineTransform : NSObject <NSCopying>
+ (NSAffineTransform *)transform;
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithTransform:(NSAffineTransform *)transform NS_DESIGNATED_INITIALIZER;
@property NSAffineTransformStruct transformStruct;

/* As on macOS, each of these applies to points before what the receiver already does */
- (void)translateXBy:(CGFloat)deltaX yBy:(CGFloat)deltaY;
- (void)rotateByDegrees:(CGFloat)angle;
- (void)rotateByRadians:(CGFloat)angle;
- (void)scaleBy:(CGFloat)scale;
- (void)scaleXBy:(CGFloat)scaleX yBy:(CGFloat)scaleY;

/* A transform without an inverse is left as it is (macOS raises an exception) */
- (void)invert;
/* The other transform is applied after the receiver (append) or before it (prepend) */
- (void)appendTransform:(NSAffineTransform *)transform;
- (void)prependTransform:(NSAffineTransform *)transform;

- (NSPoint)transformPoint:(NSPoint)point;
- (NSSize)transformSize:(NSSize)size;
- (NSBezierPath *)transformBezierPath:(NSBezierPath *)path;

/* concat adds the receiver to the current graphics context's transform; set replaces what has been applied since
   the context was made */
- (void)concat;
- (void)set;
@end

@interface NSBitmapImageRep : NSObject <NSCopying>
@property (readonly) NSInteger pixelsWide;
@property (readonly) NSInteger pixelsHigh;
@property (nullable, readonly) unsigned char *bitmapData;
- (nullable instancetype)initWithBitmapDataPlanes:(unsigned char * _Nullable * _Nullable)planes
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

@interface NSTrackingArea : NSObject <NSCopying>
@property (readonly) NSRect rect;
@property (readonly) NSTrackingAreaOptions options;
@property (readonly, weak) id owner;
@property (nullable, readonly, copy) NSDictionary *userInfo;
/* The options need a type (what the owner is told of: entered and exited, moved, the cursor) and one of
   NSTrackingActive...: without them Apple's raises NSInvalidArgumentException, this library ends the program with a
   message, the same as an exception nobody catches. */
- (instancetype)initWithRect:(NSRect)rect
                     options:(NSTrackingAreaOptions)options
                       owner:(nullable id)owner
                    userInfo:(nullable NSDictionary *)userInfo;
@end

@interface NSAnimationContext : NSObject
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) BOOL allowsImplicitAnimation;
@property (nullable, nonatomic, strong) id timingFunction;
@property (class, readonly, strong) NSAnimationContext *currentContext;
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *context))changes
        completionHandler:(nullable void (^)(void))completionHandler;
@end

@interface NSAppearance : NSObject
@property (readonly, copy) NSString *name;
+ (nullable NSAppearance *)appearanceNamed:(NSString *)name;
@property (null_unspecified, class, readonly, strong) NSAppearance *currentAppearance;
/* The first of the names which is the same kind (light or dark) as the receiver, nil if there is none */
- (nullable NSString *)bestMatchFromAppearancesWithNames:(NSArray<NSString *> *)appearances NS_SWIFT_NAME(bestMatch(from:));
@end

@interface NSTrackingSeparatorToolbarItem : NSToolbarItem
+ (instancetype)trackingSeparatorToolbarItemWithIdentifier:(NSToolbarItemIdentifier)identifier
                                                 splitView:(NSSplitView *)splitView
                                              dividerIndex:(NSInteger)dividerIndex;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_COMPAT_H */
