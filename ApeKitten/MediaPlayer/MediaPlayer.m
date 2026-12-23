/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <MediaPlayer/MediaPlayer.h>

NSString *const MPMediaItemPropertyTitle = @"title";
NSString *const MPMediaItemPropertyArtist = @"artist";
NSString *const MPMediaItemPropertyAlbumTitle = @"albumTitle";
NSString *const MPMediaItemPropertyArtwork = @"artwork";
NSString *const MPMediaItemPropertyPlaybackDuration = @"playbackDuration";
NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime = @"MPNowPlayingInfoPropertyElapsedPlaybackTime";
NSString *const MPNowPlayingInfoPropertyPlaybackRate = @"MPNowPlayingInfoPropertyPlaybackRate";
NSString *const MPNowPlayingInfoPropertyIsLiveStream = @"MPNowPlayingInfoPropertyIsLiveStream";
NSString *const MPNowPlayingInfoPropertyMediaType = @"MPNowPlayingInfoPropertyMediaType";

@implementation MPRemoteCommandEvent
@end

@implementation MPChangePlaybackPositionCommandEvent
@end

@implementation MPRemoteCommand

- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *event))handler {
    (void)handler;
    return [[NSObject alloc] init];
}

- (void)addTarget:(id)target action:(SEL)action {
    (void)target;
    (void)action;
}

- (void)removeTarget:(id)target {
    (void)target;
}

- (void)removeTarget:(id)target action:(SEL)action {
    (void)target;
    (void)action;
}

@end

@implementation MPRemoteCommandCenter

+ (MPRemoteCommandCenter *)sharedCommandCenter {
    static MPRemoteCommandCenter *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[MPRemoteCommandCenter alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _playCommand = [[MPRemoteCommand alloc] init];
        _pauseCommand = [[MPRemoteCommand alloc] init];
        _togglePlayPauseCommand = [[MPRemoteCommand alloc] init];
        _stopCommand = [[MPRemoteCommand alloc] init];
        _nextTrackCommand = [[MPRemoteCommand alloc] init];
        _previousTrackCommand = [[MPRemoteCommand alloc] init];
        _changePlaybackPositionCommand = [[MPRemoteCommand alloc] init];
    }
    return self;
}

@end

@implementation MPMediaItemArtwork

- (instancetype)initWithBoundsSize:(CGSize)boundsSize requestHandler:(NSImage *(^)(CGSize size))requestHandler {
    (void)requestHandler;
    self = [super init];
    if (self) {
        _boundsSize = boundsSize;
    }
    return self;
}

@end

@implementation MPNowPlayingInfoCenter

+ (MPNowPlayingInfoCenter *)defaultCenter {
    static MPNowPlayingInfoCenter *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[MPNowPlayingInfoCenter alloc] init];
    });
    return shared;
}

@end
