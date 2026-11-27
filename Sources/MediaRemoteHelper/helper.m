// Now Playing helper (Milestone 2, written by Claude).
// macOS 15.4+ only serves MediaRemote to Apple-signed processes, so NotchIsland loads this dylib into
// /usr/bin/perl (proven in docs/spikes/now-playing.md). It talks to the app over pipes:
//   stdout: one JSON object per line   stdin: play | pause | toggle | next | previous | seek <seconds>
// Uses a PRIVATE framework (MediaRemote), resolved at runtime. Runs only on the user's own Mac.
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <stdio.h>
#include "MediaRemoteHelper.h"

typedef void (*RegisterFn)(dispatch_queue_t);
typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*GetPIDFn)(dispatch_queue_t, void (^)(int));
typedef void (*GetPlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef Boolean (*SendCommandFn)(int, CFDictionaryRef);
typedef void (*SetElapsedFn)(double);

static RegisterFn mrRegister; static GetInfoFn mrGetInfo; static GetPIDFn mrGetPID;
static GetPlayingFn mrGetPlaying; static SendCommandFn mrSend; static SetElapsedFn mrSetElapsed;
static NSUInteger lastArtworkHash = 0;
static NSString *lastTrackKey = nil;
static NSData *lastLine = nil;
static BOOL refreshPending = NO;
static NSUInteger refreshGeneration = 0;   // drops responses from an older refresh (Codex review M2 #9)

static void scheduleRefresh(void);

static void emit(NSDictionary *obj) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingSortedKeys error:nil];
    if (!json || [json isEqualToData:lastLine]) return;   // MediaRemote sends bursts of identical updates
    lastLine = json;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static id orNull(id v) { return v ?: [NSNull null]; }

static void refresh(void) {
    NSUInteger generation = ++refreshGeneration;
    mrGetInfo(dispatch_get_main_queue(), ^(CFDictionaryRef raw) { @autoreleasepool {
        if (generation != refreshGeneration) return;
        NSDictionary *info = (__bridge NSDictionary *)raw;
        NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"];   // may be nil
        // No session at all → none. A session with playback but no title still counts: the app shows the
        // playing app's name (design review #9; Codex review M2 r2 #8).
        if (info.count == 0) { lastArtworkHash = 0; lastTrackKey = nil; emit(@{@"none": @YES}); return; }
        if (!title) title = @"";
        mrGetPID(dispatch_get_main_queue(), ^(int pid) {
            if (generation != refreshGeneration) return;
            mrGetPlaying(dispatch_get_main_queue(), ^(Boolean playing) { @autoreleasepool {
                if (generation != refreshGeneration) return;
                // Confirm the playing app didn't change between the callbacks; otherwise try again (r2 #4).
                mrGetPID(dispatch_get_main_queue(), ^(int pidAgain) {
                if (pidAgain != pid) { scheduleRefresh(); return; }
                NSString *bundleID = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier;
                NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                NSString *trackKey = [NSString stringWithFormat:@"%@\n%@", title, info[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @""];
                BOOL newTrack = ![trackKey isEqual:lastTrackKey];
                lastTrackKey = trackKey;
                // Artwork often arrives a moment after the title, and some updates omit it: only report a change
                // when new artwork arrives, or when the track changed and it has none (so stale art is cleared).
                BOOL changed = NO;
                if (art) {
                    NSUInteger h = art.hash ^ art.length;
                    changed = h != lastArtworkHash;
                    lastArtworkHash = h;
                } else if (newTrack) {
                    changed = lastArtworkHash != 0;
                    lastArtworkHash = 0;
                }
                NSDate *ts = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
                emit(@{
                    @"title": title,
                    @"artist": info[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @"",
                    @"album": info[@"kMRMediaRemoteNowPlayingInfoAlbum"] ?: @"",
                    @"duration": orNull(info[@"kMRMediaRemoteNowPlayingInfoDuration"]),
                    @"elapsed": info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] ?: @0,
                    @"timestamp": @((ts ?: [NSDate date]).timeIntervalSince1970),
                    @"playing": @(playing),
                    @"bundleID": orNull(bundleID),
                    @"artwork": (changed && art) ? [art base64EncodedStringWithOptions:0] : [NSNull null],
                    @"artworkChanged": @(changed),
                });
                });
            }});
        });
    }});
}

/// Notifications arrive in bursts; coalesce them into one refresh.
static void scheduleRefresh(void) {
    refreshGeneration++;   // a source change invalidates any refresh already in flight (r2 #4)
    if (refreshPending) return;
    refreshPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        refreshPending = NO;
        refresh();
    });
}

static void handleCommand(NSString *line) {
    NSArray *parts = [line componentsSeparatedByString:@" "];
    NSString *cmd = parts.firstObject;
    // MRMediaRemoteCommand values: play 0, pause 1, togglePlayPause 2, nextTrack 4, previousTrack 5.
    if ([cmd isEqual:@"play"]) mrSend(0, NULL);
    else if ([cmd isEqual:@"pause"]) mrSend(1, NULL);
    else if ([cmd isEqual:@"toggle"]) mrSend(2, NULL);
    else if ([cmd isEqual:@"next"]) mrSend(4, NULL);
    else if ([cmd isEqual:@"previous"]) mrSend(5, NULL);
    else if ([cmd isEqual:@"seek"] && parts.count > 1 && mrSetElapsed) mrSetElapsed([parts[1] doubleValue]);
    scheduleRefresh();
}

void nih_run(void *a, void *b) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    mrRegister = (RegisterFn)dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    mrGetInfo = (GetInfoFn)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    mrGetPID = (GetPIDFn)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationPID");
    mrGetPlaying = (GetPlayingFn)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    mrSend = (SendCommandFn)dlsym(h, "MRMediaRemoteSendCommand");
    mrSetElapsed = (SetElapsedFn)dlsym(h, "MRMediaRemoteSetElapsedTime");
    if (!mrRegister || !mrGetInfo || !mrGetPID || !mrGetPlaying || !mrSend) {
        emit(@{@"error": @"MediaRemote unavailable"});
        exit(2);
    }
    mrRegister(dispatch_get_main_queue());
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) { scheduleRefresh(); }];
    }
    // Commands from the app; when the app goes away stdin closes and we exit with it.
    [NSThread detachNewThreadWithBlock:^{
        char buf[256];
        while (fgets(buf, sizeof buf, stdin)) { @autoreleasepool {
            NSString *line = [[NSString stringWithUTF8String:buf]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (line.length) dispatch_async(dispatch_get_main_queue(), ^{ handleCommand(line); });
        }}
        exit(0);
    }];
    refresh();
    CFRunLoopRun();
}
