/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Built-in AppKit system images and SF Symbols, drawn with CG on a 16 pt @2x (32x32 px) canvas.
   Template images are drawn in solid black and tinted via `img.template = YES` (which also registers
   them for dark/light theme re-tinting). Non-template status/folder images keep their own colours. */

#import "_CRImage.h"
#import <dispatch/dispatch.h>
#import <math.h>
#import <string.h>

typedef enum {
    CRImgNone = 0,
    CRImgAdd,
    CRImgRemove,
    CRImgStopProgress,
    CRImgXMark,
    CRImgListView,
    CRImgAction,
    CRImgMultipleDocuments,
    CRImgDocument,
    CRImgCaution,
    CRImgRefresh,
    CRImgSearch,
    CRImgFollowLink,
    CRImgGoLeft,
    CRImgGoRight,
    CRImgChevronUp,
    CRImgChevronDown,
    CRImgQuickLook,
    CRImgShare,
    CRImgIconView,
    CRImgColumnView,
    CRImgFlowView,
    CRImgPath,
    CRImgSidebar,
    CRImgLockLocked,
    CRImgLockUnlocked,
    CRImgHome,
    CRImgBookmarks,
    CRImgEnterFullScreen,
    CRImgExitFullScreen,
    CRImgCheckmark,
    CRImgFolderTemplate,
    CRImgFolderSmart,
    CRImgFolderColor,
    CRImgTrashEmpty,
    CRImgTrashFull,
    CRImgInfo,
    CRImgAdvanced,
    CRImgNetwork,
    CRImgUser,
    CRImgUserGroup,
    CRImgComputer,
    CRImgStatusAvailable,
    CRImgStatusPartiallyAvailable,
    CRImgStatusUnavailable,
    CRImgStatusNone,
    CRImgPlay,
    CRImgPause,
    CRImgStop,
    CRImgPlayPause,
    CRImgSkipBack,
    CRImgSkipAhead,
    CRImgRewind,
    CRImgFastForward,
    CRImgVolumeMute,
    CRImgVolumeLow,
    CRImgVolumeMedium,
    CRImgVolumeHigh,
} _CRBuiltinImageKind;

static _CRBuiltinImageKind _cr_lookup_builtin_kind(NSString *name) {
    static const struct { const char *name; _CRBuiltinImageKind kind; } map[] = {
        /* Standard AppKit NSImageName* */
        { "NSAddTemplate", CRImgAdd },
        { "NSRemoveTemplate", CRImgRemove },
        { "NSStopProgressTemplate", CRImgStopProgress },
        { "NSStopProgressFreestandingTemplate", CRImgStopProgress },
        { "NSListViewTemplate", CRImgListView },
        { "NSActionTemplate", CRImgAction },
        { "NSPreferencesGeneral", CRImgAction },
        { "NSMultipleDocuments", CRImgMultipleDocuments },
        { "NSCaution", CRImgCaution },
        { "NSInvalidDataFreestandingTemplate", CRImgCaution },
        { "NSRefreshTemplate", CRImgRefresh },
        { "NSRefreshFreestandingTemplate", CRImgRefresh },
        { "NSRevealFreestandingTemplate", CRImgSearch },
        { "NSFollowLinkFreestandingTemplate", CRImgFollowLink },
        { "NSGoLeftTemplate", CRImgGoLeft },
        { "NSGoBackTemplate", CRImgGoLeft },
        { "NSGoRightTemplate", CRImgGoRight },
        { "NSGoForwardTemplate", CRImgGoRight },
        { "NSQuickLookTemplate", CRImgQuickLook },
        { "NSShareTemplate", CRImgShare },
        { "NSIconViewTemplate", CRImgIconView },
        { "NSColumnViewTemplate", CRImgColumnView },
        { "NSFlowViewTemplate", CRImgFlowView },
        { "NSPathTemplate", CRImgPath },
        { "NSLockLockedTemplate", CRImgLockLocked },
        { "NSLockUnlockedTemplate", CRImgLockUnlocked },
        { "NSHomeTemplate", CRImgHome },
        { "NSBookmarksTemplate", CRImgBookmarks },
        { "NSSmartBadgeTemplate", CRImgFolderSmart },
        { "NSEnterFullScreenTemplate", CRImgEnterFullScreen },
        { "NSExitFullScreenTemplate", CRImgExitFullScreen },
        { "NSMenuOnStateTemplate", CRImgCheckmark },
        { "NSMenuMixedStateTemplate", CRImgRemove },
        { "NSFolder", CRImgFolderColor },
        { "NSFolderBurnable", CRImgFolderColor },
        { "NSFolderSmart", CRImgFolderSmart },
        { "NSTrashEmpty", CRImgTrashEmpty },
        { "NSTrashFull", CRImgTrashFull },
        { "NSInfo", CRImgInfo },
        { "NSAdvanced", CRImgAdvanced },
        { "NSNetwork", CRImgNetwork },
        { "NSUser", CRImgUser },
        { "NSUserGroup", CRImgUserGroup },
        { "NSEveryone", CRImgUserGroup },
        { "NSComputer", CRImgComputer },
        { "NSApplicationIcon", CRImgComputer },
        { "NSStatusAvailable", CRImgStatusAvailable },
        { "NSStatusPartiallyAvailable", CRImgStatusPartiallyAvailable },
        { "NSStatusUnavailable", CRImgStatusUnavailable },
        { "NSStatusNone", CRImgStatusNone },
        /* TouchBar templates */
        { "NSTouchBarPlayTemplate", CRImgPlay },
        { "NSTouchBarPauseTemplate", CRImgPause },
        { "NSTouchBarPlayPauseTemplate", CRImgPlayPause },
        { "NSTouchBarSkipBackTemplate", CRImgSkipBack },
        { "NSTouchBarSkipAheadTemplate", CRImgSkipAhead },
        { "NSTouchBarRewindTemplate", CRImgRewind },
        { "NSTouchBarFastForwardTemplate", CRImgFastForward },
        { "NSTouchBarAddTemplate", CRImgAdd },
        { "NSTouchBarDeleteTemplate", CRImgTrashEmpty },
        { "NSTouchBarSearchTemplate", CRImgSearch },
        { "NSTouchBarFolderTemplate", CRImgFolderTemplate },
        { "NSTouchBarSidebarTemplate", CRImgSidebar },
        { "NSTouchBarAudioOutputMuteTemplate", CRImgVolumeMute },
        { "NSTouchBarAudioOutputVolumeLowTemplate", CRImgVolumeLow },
        { "NSTouchBarAudioOutputVolumeMediumTemplate", CRImgVolumeMedium },
        { "NSTouchBarAudioOutputVolumeHighTemplate", CRImgVolumeHigh },
        { "NSTouchBarGoBackTemplate", CRImgGoLeft },
        { "NSTouchBarGoForwardTemplate", CRImgGoRight },
        { "NSTouchBarRefreshTemplate", CRImgRefresh },
        { "NSTouchBarShareTemplate", CRImgShare },
        /* SF Symbols */
        { "plus", CRImgAdd },
        { "plus.circle", CRImgAdd },
        { "minus", CRImgRemove },
        { "minus.circle", CRImgRemove },
        { "xmark", CRImgXMark },
        { "xmark.circle", CRImgStopProgress },
        { "xmark.circle.fill", CRImgStopProgress },
        { "list.bullet", CRImgListView },
        { "gearshape", CRImgAction },
        { "gearshape.fill", CRImgAction },
        { "gear", CRImgAction },
        { "doc", CRImgDocument },
        { "doc.text", CRImgDocument },
        { "doc.on.doc", CRImgMultipleDocuments },
        { "exclamationmark.triangle", CRImgCaution },
        { "exclamationmark.triangle.fill", CRImgCaution },
        { "info.circle", CRImgInfo },
        { "info.circle.fill", CRImgInfo },
        { "magnifyingglass", CRImgSearch },
        { "arrow.clockwise", CRImgRefresh },
        { "arrow.counterclockwise", CRImgRefresh },
        { "arrow.right.circle", CRImgFollowLink },
        { "chevron.left", CRImgGoLeft },
        { "arrow.left", CRImgGoLeft },
        { "chevron.right", CRImgGoRight },
        { "arrow.right", CRImgGoRight },
        { "chevron.up", CRImgChevronUp },
        { "chevron.down", CRImgChevronDown },
        { "eye", CRImgQuickLook },
        { "eye.fill", CRImgQuickLook },
        { "square.and.arrow.up", CRImgShare },
        { "square.grid.2x2", CRImgIconView },
        { "rectangle.split.3x1", CRImgColumnView },
        { "sidebar.left", CRImgSidebar },
        { "lock", CRImgLockLocked },
        { "lock.fill", CRImgLockLocked },
        { "lock.open", CRImgLockUnlocked },
        { "lock.open.fill", CRImgLockUnlocked },
        { "house", CRImgHome },
        { "house.fill", CRImgHome },
        { "book", CRImgBookmarks },
        { "bookmark", CRImgBookmarks },
        { "folder", CRImgFolderTemplate },
        { "folder.fill", CRImgFolderTemplate },
        { "folder.badge.gearshape", CRImgFolderSmart },
        { "trash", CRImgTrashEmpty },
        { "trash.fill", CRImgTrashFull },
        { "globe", CRImgNetwork },
        { "network", CRImgNetwork },
        { "person", CRImgUser },
        { "person.fill", CRImgUser },
        { "person.2", CRImgUserGroup },
        { "person.2.fill", CRImgUserGroup },
        { "person.3", CRImgUserGroup },
        { "desktopcomputer", CRImgComputer },
        { "checkmark", CRImgCheckmark },
        { "play", CRImgPlay },
        { "play.fill", CRImgPlay },
        { "pause", CRImgPause },
        { "pause.fill", CRImgPause },
        { "stop", CRImgStop },
        { "stop.fill", CRImgStop },
        { "playpause", CRImgPlayPause },
        { "playpause.fill", CRImgPlayPause },
        { "backward.end", CRImgSkipBack },
        { "backward.end.fill", CRImgSkipBack },
        { "forward.end", CRImgSkipAhead },
        { "forward.end.fill", CRImgSkipAhead },
        { "backward", CRImgRewind },
        { "backward.fill", CRImgRewind },
        { "forward", CRImgFastForward },
        { "forward.fill", CRImgFastForward },
        { "speaker.slash", CRImgVolumeMute },
        { "speaker.slash.fill", CRImgVolumeMute },
        { "speaker.fill", CRImgVolumeLow },
        { "speaker.wave.1", CRImgVolumeLow },
        { "speaker.wave.2", CRImgVolumeMedium },
        { "speaker.wave.3", CRImgVolumeHigh },
        { "arrow.up.left.and.arrow.down.right", CRImgEnterFullScreen },
        { "arrow.down.right.and.arrow.up.left", CRImgExitFullScreen },
        { "sliders.horizontal", CRImgAdvanced },
    };
    const char *utf8 = [name UTF8String];
    if (!utf8) return CRImgNone;
    size_t count = sizeof(map) / sizeof(map[0]);
    for (size_t i = 0; i < count; i++) {
        if (strcmp(utf8, map[i].name) == 0) return map[i].kind;
    }
    return CRImgNone;
}

/* --- Shorthands for the path functions --- */

static void _cr_move(CGContextRef c, CGFloat x, CGFloat y) { CGContextMoveToPoint(c, x, y); }
static void _cr_line(CGContextRef c, CGFloat x, CGFloat y) { CGContextAddLineToPoint(c, x, y); }
static void _cr_arc(CGContextRef c, CGFloat x, CGFloat y, CGFloat r, CGFloat from, CGFloat to) {
    CGContextAddArc(c, x, y, r, from, to, 0);
}
static void _cr_rect(CGContextRef c, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGContextAddRect(c, CGRectMake(x, y, w, h));
}

/* The generic folder icon (the file type icon of a folder): a red folder, as macOS draws it */
@implementation NSImage (CRGenericIcons)

static NSImage *_cr_draw_folder_icon(void) {
    const int W = 56, H = 56; /* 2x of 28 points */
    NSImage *img = [[NSImage alloc] _initWithPixelSize:NSMakeSize(28, 28)];
    CGImageRelease(img->_surface);
    img->_surface = _CRImageCreateBlank(W, H);
    if (!img->_surface) return nil;
    CGContextRef c = _crb_image_context(img->_surface);
    /* the back with its tab, then the front: both rounded */
    CGFloat r = 5.0;
    CGContextSetRGBFillColor(c, 0.80, 0.22, 0.20, 1.0);
    _cr_arc(c, 6 + r, 8 + r, r, M_PI, 1.5 * M_PI);
    _cr_arc(c, 24 - r, 8 + r, r, 1.5 * M_PI, 2 * M_PI);
    _cr_line(c, 24, 12);
    _cr_line(c, 50 - r, 12);
    _cr_arc(c, 50 - r, 12 + r, r, 1.5 * M_PI, 2 * M_PI);
    _cr_line(c, 50, 46 - r);
    _cr_arc(c, 50 - r, 46 - r, r, 0, 0.5 * M_PI);
    _cr_arc(c, 6 + r, 46 - r, r, 0.5 * M_PI, M_PI);
    CGContextClosePath(c);
    CGContextFillPath(c);
    const CGFloat components[8] = { 0.95, 0.38, 0.34, 1.0, 0.85, 0.24, 0.22, 1.0 };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef grad = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGContextSaveGState(c);
    _cr_arc(c, 6 + r, 18 + r, r, M_PI, 1.5 * M_PI);
    _cr_arc(c, 50 - r, 18 + r, r, 1.5 * M_PI, 2 * M_PI);
    _cr_arc(c, 50 - r, 46 - r, r, 0, 0.5 * M_PI);
    _cr_arc(c, 6 + r, 46 - r, r, 0.5 * M_PI, M_PI);
    CGContextClosePath(c);
    CGContextClip(c);
    CGContextDrawLinearGradient(c, grad, CGPointMake(0, 18), CGPointMake(0, 46),
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(c);
    CGGradientRelease(grad);
    CGColorSpaceRelease(space);
    CGContextRelease(c);
    return img;
}

+ (NSImage *)_genericFolderIcon {
    static NSImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        icon = _cr_draw_folder_icon();
    });
    return icon;
}

@end

static void _cr_draw_speaker_cone(CGContextRef c) {
    _cr_move(c, 5, 12.5);
    _cr_line(c, 10, 12.5);
    _cr_line(c, 16, 7.5);
    _cr_line(c, 16, 24.5);
    _cr_line(c, 10, 19.5);
    _cr_line(c, 5, 19.5);
    CGContextClosePath(c);
    CGContextFillPath(c);
}

static void _cr_draw_status_dot(CGContextRef c, CGFloat r, CGFloat g, CGFloat b) {
    _cr_arc(c, 16, 16, 9.5, 0, 2.0 * M_PI);
    CGContextSetRGBFillColor(c, r, g, b, 1.0);
    CGContextSetRGBStrokeColor(c, 0, 0, 0, 0.22);
    CGContextSetLineWidth(c, 1.5);
    CGContextDrawPath(c, kCGPathFillStroke);
}

NSImage *_CRBuiltinImage(NSString *name) {
    _CRBuiltinImageKind kind = _cr_lookup_builtin_kind(name);
    if (kind == CRImgNone) return nil;
    if (kind == CRImgFolderColor) return [NSImage _genericFolderIcon];

    NSImage *img = [[NSImage alloc] _initWithPixelSize:NSMakeSize(32, 32)];
    if (!img->_surface) return nil;
    CGContextRef c = _crb_image_context(img->_surface);
    CGContextSetLineWidth(c, 2.4);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    BOOL isTemplate = YES;

    switch (kind) {
        case CRImgAdd: /* + */
            _cr_move(c, 8, 16); _cr_line(c, 24, 16);
            _cr_move(c, 16, 8); _cr_line(c, 16, 24);
            CGContextStrokePath(c);
            break;
        case CRImgRemove: /* - */
            _cr_move(c, 8, 16); _cr_line(c, 24, 16);
            CGContextStrokePath(c);
            break;
        case CRImgStopProgress: /* x in a circle */
            _cr_arc(c, 16, 16, 11, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_move(c, 11.5, 11.5); _cr_line(c, 20.5, 20.5);
            _cr_move(c, 20.5, 11.5); _cr_line(c, 11.5, 20.5);
            CGContextStrokePath(c);
            break;
        case CRImgXMark: /* x */
            _cr_move(c, 9, 9); _cr_line(c, 23, 23);
            _cr_move(c, 23, 9); _cr_line(c, 9, 23);
            CGContextStrokePath(c);
            break;
        case CRImgListView: /* list */
            for (int i = 0; i < 3; i++) {
                _cr_arc(c, 8, 9 + i * 7, 1.4, 0, 2.0 * M_PI); CGContextFillPath(c);
                _cr_move(c, 13, 9 + i * 7); _cr_line(c, 25, 9 + i * 7);
                CGContextStrokePath(c);
            }
            break;
        case CRImgAction: { /* a gear: a body with 8 trapezoid teeth and a hole */
            const int teeth = 8;
            const double rOuter = 13.0, rRoot = 9.6, rHole = 4.3;
            const double pitch = 2.0 * M_PI / teeth;
            for (int i = 0; i < teeth; i++) {
                double a = i * pitch;
                double pts[4][2] = {
                    { a - pitch * 0.30, rRoot }, { a - pitch * 0.18, rOuter },
                    { a + pitch * 0.18, rOuter }, { a + pitch * 0.30, rRoot },
                };
                for (int k = 0; k < 4; k++) {
                    double x = 16 + pts[k][1] * __builtin_cos(pts[k][0]);
                    double y = 16 + pts[k][1] * __builtin_sin(pts[k][0]);
                    if (i == 0 && k == 0) _cr_move(c, x, y); else _cr_line(c, x, y);
                }
            }
            CGContextClosePath(c);
            _cr_move(c, 16 + rHole, 16); /* the hole is a path of its own: no line to where its arc starts */
            _cr_arc(c, 16, 16, rHole, 0, 2.0 * M_PI);
            CGContextEOFillPath(c);
            break;
        }
        case CRImgMultipleDocuments: /* two sheets */
            CGContextSetLineWidth(c, 2.0);
            _cr_rect(c, 6, 9, 14, 17); CGContextStrokePath(c);
            _cr_rect(c, 12, 5, 14, 17); CGContextStrokePath(c);
            break;
        case CRImgDocument: /* single sheet with folded corner */
            CGContextSetLineWidth(c, 2.0);
            _cr_move(c, 8, 5); _cr_line(c, 19, 5);
            _cr_line(c, 24, 10); _cr_line(c, 24, 27);
            _cr_line(c, 8, 27); CGContextClosePath(c);
            CGContextStrokePath(c);
            _cr_move(c, 19, 5); _cr_line(c, 19, 10); _cr_line(c, 24, 10);
            CGContextStrokePath(c);
            _cr_move(c, 11.5, 15.5); _cr_line(c, 20.5, 15.5);
            _cr_move(c, 11.5, 20.5); _cr_line(c, 18.5, 20.5);
            CGContextStrokePath(c);
            break;
        case CRImgCaution: /* warning triangle */
            _cr_move(c, 16, 5); _cr_line(c, 28, 26); _cr_line(c, 4, 26); CGContextClosePath(c);
            CGContextStrokePath(c);
            _cr_move(c, 16, 12); _cr_line(c, 16, 19); CGContextStrokePath(c);
            _cr_arc(c, 16, 22.5, 1.3, 0, 2.0 * M_PI); CGContextFillPath(c);
            break;
        case CRImgRefresh: /* circular arrow */
            _cr_arc(c, 16, 16, 9.5, -0.35 * M_PI, 1.35 * M_PI);
            CGContextStrokePath(c);
            _cr_move(c, 18.5, 3.5);
            _cr_line(c, 23.5, 8.5);
            _cr_line(c, 17.5, 11.0);
            CGContextStrokePath(c);
            break;
        case CRImgSearch: /* magnifying glass */
            _cr_arc(c, 13.5, 13.5, 7.5, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_move(c, 19.2, 19.2); _cr_line(c, 26.5, 26.5);
            CGContextStrokePath(c);
            break;
        case CRImgFollowLink: /* right arrow in circle */
            CGContextSetLineWidth(c, 2.0);
            _cr_arc(c, 16, 16, 11.0, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_move(c, 10.5, 16); _cr_line(c, 21.0, 16);
            _cr_move(c, 16.5, 11.5); _cr_line(c, 21.5, 16); _cr_line(c, 16.5, 20.5);
            CGContextStrokePath(c);
            break;
        case CRImgGoLeft:
            _cr_move(c, 20, 7); _cr_line(c, 11, 16); _cr_line(c, 20, 25);
            CGContextStrokePath(c);
            break;
        case CRImgGoRight:
            _cr_move(c, 12, 7); _cr_line(c, 21, 16); _cr_line(c, 12, 25);
            CGContextStrokePath(c);
            break;
        case CRImgChevronUp:
            _cr_move(c, 7, 20); _cr_line(c, 16, 11); _cr_line(c, 25, 20);
            CGContextStrokePath(c);
            break;
        case CRImgChevronDown:
            _cr_move(c, 7, 12); _cr_line(c, 16, 21); _cr_line(c, 25, 12);
            CGContextStrokePath(c);
            break;
        case CRImgQuickLook: /* eye */
            CGContextSetLineWidth(c, 2.2);
            _cr_move(c, 4, 16);
            CGContextAddCurveToPoint(c, 9.5, 7.5, 22.5, 7.5, 28, 16);
            CGContextAddCurveToPoint(c, 22.5, 24.5, 9.5, 24.5, 4, 16);
            CGContextStrokePath(c);
            _cr_arc(c, 16, 16, 4.0, 0, 2.0 * M_PI);
            CGContextFillPath(c);
            break;
        case CRImgShare: /* box with upward arrow */
            CGContextSetLineWidth(c, 2.2);
            _cr_move(c, 11.5, 13); _cr_line(c, 7.5, 13);
            _cr_line(c, 7.5, 26.5); _cr_line(c, 24.5, 26.5);
            _cr_line(c, 24.5, 13); _cr_line(c, 20.5, 13);
            CGContextStrokePath(c);
            _cr_move(c, 16, 19.5); _cr_line(c, 16, 5.5);
            _cr_move(c, 11.5, 10); _cr_line(c, 16, 5.5); _cr_line(c, 20.5, 10);
            CGContextStrokePath(c);
            break;
        case CRImgIconView: /* 2x2 grid */
            CGContextSetLineWidth(c, 2.0);
            _cr_rect(c, 6, 6, 8, 8);
            _cr_rect(c, 18, 6, 8, 8);
            _cr_rect(c, 6, 18, 8, 8);
            _cr_rect(c, 18, 18, 8, 8);
            CGContextStrokePath(c);
            break;
        case CRImgColumnView: /* 3-column rectangle */
            CGContextSetLineWidth(c, 2.0);
            _cr_rect(c, 4.5, 6.5, 23, 19);
            _cr_move(c, 12.2, 6.5); _cr_line(c, 12.2, 25.5);
            _cr_move(c, 19.8, 6.5); _cr_line(c, 19.8, 25.5);
            CGContextStrokePath(c);
            break;
        case CRImgFlowView: /* cover flow */
            CGContextSetLineWidth(c, 2.0);
            _cr_rect(c, 10.5, 7, 11, 18);
            _cr_move(c, 6, 10); _cr_line(c, 6, 22);
            _cr_move(c, 26, 10); _cr_line(c, 26, 22);
            CGContextStrokePath(c);
            break;
        case CRImgPath: /* path bar */
            CGContextSetLineWidth(c, 2.0);
            _cr_rect(c, 4.5, 10.5, 23, 11);
            _cr_move(c, 11, 13.5); _cr_line(c, 13.5, 16); _cr_line(c, 11, 18.5);
            _cr_move(c, 18.5, 13.5); _cr_line(c, 21, 16); _cr_line(c, 18.5, 18.5);
            CGContextStrokePath(c);
            break;
        case CRImgSidebar: /* sidebar toggle */
            CGContextSetLineWidth(c, 2.0);
            _cr_rect(c, 4.5, 6.5, 23, 19);
            _cr_move(c, 12.5, 6.5); _cr_line(c, 12.5, 25.5);
            _cr_move(c, 7.2, 11.5); _cr_line(c, 9.8, 11.5);
            _cr_move(c, 7.2, 16.0); _cr_line(c, 9.8, 16.0);
            _cr_move(c, 7.2, 20.5); _cr_line(c, 9.8, 20.5);
            CGContextStrokePath(c);
            break;
        case CRImgLockLocked:
            CGContextSetLineWidth(c, 2.2);
            _cr_arc(c, 16, 11.5, 5.0, M_PI, 2.0 * M_PI);
            _cr_move(c, 11, 11.5); _cr_line(c, 11, 15.5);
            _cr_move(c, 21, 11.5); _cr_line(c, 21, 15.5);
            CGContextStrokePath(c);
            _cr_rect(c, 7.5, 15.5, 17, 11.5);
            CGContextStrokePath(c);
            _cr_arc(c, 16, 21, 1.8, 0, 2.0 * M_PI);
            CGContextFillPath(c);
            break;
        case CRImgLockUnlocked:
            CGContextSetLineWidth(c, 2.2);
            _cr_arc(c, 20, 10.0, 5.0, M_PI, 2.0 * M_PI);
            _cr_move(c, 15, 10.0); _cr_line(c, 15, 15.5);
            CGContextStrokePath(c);
            _cr_rect(c, 6.5, 15.5, 17, 11.5);
            CGContextStrokePath(c);
            _cr_arc(c, 15, 21, 1.8, 0, 2.0 * M_PI);
            CGContextFillPath(c);
            break;
        case CRImgHome:
            CGContextSetLineWidth(c, 2.2);
            _cr_move(c, 4.5, 16); _cr_line(c, 16, 5.5); _cr_line(c, 27.5, 16);
            CGContextStrokePath(c);
            _cr_move(c, 8.5, 14.5); _cr_line(c, 8.5, 26);
            _cr_line(c, 23.5, 26); _cr_line(c, 23.5, 14.5);
            CGContextStrokePath(c);
            _cr_rect(c, 13.5, 19, 5, 7);
            CGContextStrokePath(c);
            break;
        case CRImgBookmarks: /* open book */
            CGContextSetLineWidth(c, 2.0);
            _cr_move(c, 16, 10); _cr_line(c, 5, 8); _cr_line(c, 5, 23.5); _cr_line(c, 16, 25.5);
            _cr_line(c, 27, 23.5); _cr_line(c, 27, 8); CGContextClosePath(c);
            _cr_move(c, 16, 10); _cr_line(c, 16, 25.5);
            CGContextStrokePath(c);
            break;
        case CRImgEnterFullScreen:
            _cr_move(c, 18.5, 13.5); _cr_line(c, 25.5, 6.5);
            _cr_move(c, 19.5, 6.5); _cr_line(c, 25.5, 6.5); _cr_line(c, 25.5, 12.5);
            _cr_move(c, 13.5, 18.5); _cr_line(c, 6.5, 25.5);
            _cr_move(c, 6.5, 19.5); _cr_line(c, 6.5, 25.5); _cr_line(c, 12.5, 25.5);
            CGContextStrokePath(c);
            break;
        case CRImgExitFullScreen:
            _cr_move(c, 25.5, 6.5); _cr_line(c, 18.5, 13.5);
            _cr_move(c, 18.5, 7.5); _cr_line(c, 18.5, 13.5); _cr_line(c, 24.5, 13.5);
            _cr_move(c, 6.5, 25.5); _cr_line(c, 13.5, 18.5);
            _cr_move(c, 7.5, 18.5); _cr_line(c, 13.5, 18.5); _cr_line(c, 13.5, 24.5);
            CGContextStrokePath(c);
            break;
        case CRImgCheckmark:
            _cr_move(c, 7, 17); _cr_line(c, 13.5, 23.5); _cr_line(c, 25, 9.5);
            CGContextStrokePath(c);
            break;
        case CRImgFolderTemplate:
            CGContextSetLineWidth(c, 2.0);
            _cr_move(c, 4.5, 8.5); _cr_line(c, 13, 8.5);
            _cr_line(c, 15.5, 11.5); _cr_line(c, 27.5, 11.5);
            _cr_line(c, 27.5, 25); _cr_line(c, 4.5, 25);
            CGContextClosePath(c);
            CGContextStrokePath(c);
            break;
        case CRImgFolderSmart:
            CGContextSetLineWidth(c, 2.0);
            _cr_move(c, 4.5, 8.5); _cr_line(c, 13, 8.5);
            _cr_line(c, 15.5, 11.5); _cr_line(c, 27.5, 11.5);
            _cr_line(c, 27.5, 25); _cr_line(c, 4.5, 25);
            CGContextClosePath(c);
            CGContextStrokePath(c);
            _cr_arc(c, 16, 18.2, 3.2, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            break;
        case CRImgTrashEmpty:
        case CRImgTrashFull:
            CGContextSetLineWidth(c, 2.0);
            _cr_move(c, 6.5, 9.5); _cr_line(c, 25.5, 9.5);
            _cr_move(c, 12.5, 9.5); _cr_line(c, 12.5, 6.5);
            _cr_line(c, 19.5, 6.5); _cr_line(c, 19.5, 9.5);
            _cr_move(c, 9, 9.5); _cr_line(c, 10.5, 26);
            _cr_line(c, 21.5, 26); _cr_line(c, 23, 9.5);
            _cr_move(c, 13.8, 13.5); _cr_line(c, 14.2, 22.5);
            _cr_move(c, 18.2, 13.5); _cr_line(c, 17.8, 22.5);
            if (kind == CRImgTrashFull) {
                _cr_move(c, 11, 14); _cr_line(c, 21, 14);
                _cr_move(c, 11.5, 18.5); _cr_line(c, 20.5, 18.5);
            }
            CGContextStrokePath(c);
            break;
        case CRImgInfo: /* i in circle */
            CGContextSetLineWidth(c, 2.2);
            _cr_arc(c, 16, 16, 11.2, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_arc(c, 16, 10.5, 1.4, 0, 2.0 * M_PI);
            CGContextFillPath(c);
            _cr_move(c, 16, 14.5); _cr_line(c, 16, 22.5);
            CGContextStrokePath(c);
            break;
        case CRImgAdvanced: { /* 3 horizontal sliders */
            CGContextSetLineWidth(c, 2.0);
            const double ys[3] = { 9.0, 16.0, 23.0 };
            const double ks[3] = { 12.0, 20.5, 14.0 };
            for (int i = 0; i < 3; i++) {
                _cr_move(c, 5.5, ys[i]); _cr_line(c, ks[i] - 2.6, ys[i]);
                _cr_move(c, ks[i] + 2.6, ys[i]); _cr_line(c, 26.5, ys[i]);
                CGContextStrokePath(c);
                _cr_arc(c, ks[i], ys[i], 2.4, 0, 2.0 * M_PI);
                CGContextFillPath(c);
            }
            break;
        }
        case CRImgNetwork: /* globe */
            CGContextSetLineWidth(c, 2.0);
            _cr_arc(c, 16, 16, 11.0, 0, 2.0 * M_PI);
            _cr_move(c, 5, 16); _cr_line(c, 27, 16);
            _cr_move(c, 16, 5); _cr_line(c, 16, 27);
            CGContextStrokePath(c);
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 16, 16);
            CGContextScaleCTM(c, 0.52, 1.0);
            _cr_arc(c, 0, 0, 11.0, 0, 2.0 * M_PI);
            CGContextRestoreGState(c);
            CGContextStrokePath(c);
            break;
        case CRImgUser:
            CGContextSetLineWidth(c, 2.2);
            _cr_arc(c, 16, 11, 4.5, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_arc(c, 16, 27.5, 9.0, M_PI, 2.0 * M_PI);
            CGContextStrokePath(c);
            break;
        case CRImgUserGroup:
            CGContextSetLineWidth(c, 2.0);
            _cr_arc(c, 12.5, 11.5, 4.0, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_arc(c, 12.5, 26.5, 7.5, M_PI, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_arc(c, 21.5, 12.5, 3.2, 0, 2.0 * M_PI);
            CGContextStrokePath(c);
            _cr_arc(c, 21.5, 26.0, 6.0, 1.25 * M_PI, 2.0 * M_PI);
            CGContextStrokePath(c);
            break;
        case CRImgComputer:
            CGContextSetLineWidth(c, 2.0);
            _cr_rect(c, 4.5, 6.5, 23, 15.5);
            _cr_move(c, 16, 22); _cr_line(c, 16, 26);
            _cr_move(c, 10, 26); _cr_line(c, 22, 26);
            CGContextStrokePath(c);
            break;
        case CRImgStatusAvailable:
            _cr_draw_status_dot(c, 0.20, 0.78, 0.35);
            isTemplate = NO;
            break;
        case CRImgStatusPartiallyAvailable:
            _cr_draw_status_dot(c, 0.96, 0.72, 0.12);
            isTemplate = NO;
            break;
        case CRImgStatusUnavailable:
            _cr_draw_status_dot(c, 0.92, 0.26, 0.24);
            isTemplate = NO;
            break;
        case CRImgStatusNone:
            _cr_draw_status_dot(c, 0.62, 0.62, 0.65);
            isTemplate = NO;
            break;
        case CRImgPlay:
            _cr_move(c, 10, 7); _cr_line(c, 25, 16); _cr_line(c, 10, 25);
            CGContextClosePath(c);
            CGContextFillPath(c);
            break;
        case CRImgPause:
            _cr_rect(c, 9, 7, 5, 18);
            _cr_rect(c, 18, 7, 5, 18);
            CGContextFillPath(c);
            break;
        case CRImgStop:
            _cr_rect(c, 8.5, 8.5, 15, 15);
            CGContextFillPath(c);
            break;
        case CRImgPlayPause:
            _cr_move(c, 5, 9); _cr_line(c, 16, 16); _cr_line(c, 5, 23);
            CGContextClosePath(c);
            _cr_rect(c, 18.5, 9, 3.2, 14);
            _cr_rect(c, 23.8, 9, 3.2, 14);
            CGContextFillPath(c);
            break;
        case CRImgSkipBack:
            _cr_rect(c, 7, 8, 3.2, 16);
            _cr_move(c, 24.5, 8); _cr_line(c, 11.5, 16); _cr_line(c, 24.5, 24);
            CGContextClosePath(c);
            CGContextFillPath(c);
            break;
        case CRImgSkipAhead:
            _cr_move(c, 7.5, 8); _cr_line(c, 20.5, 16); _cr_line(c, 7.5, 24);
            CGContextClosePath(c);
            _cr_rect(c, 21.8, 8, 3.2, 16);
            CGContextFillPath(c);
            break;
        case CRImgRewind:
            _cr_move(c, 16, 9); _cr_line(c, 5, 16); _cr_line(c, 16, 23); CGContextClosePath(c);
            _cr_move(c, 27, 9); _cr_line(c, 16, 16); _cr_line(c, 27, 23); CGContextClosePath(c);
            CGContextFillPath(c);
            break;
        case CRImgFastForward:
            _cr_move(c, 5, 9); _cr_line(c, 16, 16); _cr_line(c, 5, 23); CGContextClosePath(c);
            _cr_move(c, 16, 9); _cr_line(c, 27, 16); _cr_line(c, 16, 23); CGContextClosePath(c);
            CGContextFillPath(c);
            break;
        case CRImgVolumeMute:
            _cr_draw_speaker_cone(c);
            _cr_move(c, 20, 12.5); _cr_line(c, 26.5, 19.5);
            _cr_move(c, 26.5, 12.5); _cr_line(c, 20, 19.5);
            CGContextStrokePath(c);
            break;
        case CRImgVolumeLow:
        case CRImgVolumeMedium:
        case CRImgVolumeHigh: {
            _cr_draw_speaker_cone(c);
            int waves = (kind == CRImgVolumeLow) ? 1 : (kind == CRImgVolumeMedium ? 2 : 3);
            CGContextSetLineWidth(c, 2.0);
            for (int i = 0; i < waves; i++) {
                double r = 4.2 + i * 3.4;
                _cr_arc(c, 16.5, 16, r, -0.32 * M_PI, 0.32 * M_PI);
                CGContextStrokePath(c);
            }
            break;
        }
        case CRImgFolderColor:
        case CRImgNone:
            break;
    }
    CGContextRelease(c);
    img.size = NSMakeSize(16, 16);
    img.template = isTemplate;
    return img;
}
