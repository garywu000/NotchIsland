// Spike A, route 2: run MediaRemote from inside /usr/bin/perl (an Apple platform binary),
// the technique open-source notch apps adopted after macOS 15.4 restricted MediaRemote.
// Build: make spike-nowplaying
#import <AppKit/AppKit.h>
#include <dlfcn.h>

typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*GetPIDFn)(dispatch_queue_t, void (^)(int));

// Called by perl as an XSUB; arguments are ignored.
void mr_probe(void *a, void *b) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    GetInfoFn getInfo = (GetInfoFn)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    GetPIDFn getPID = (GetPIDFn)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationPID");
    if (!getInfo) { printf("VERDICT: symbol missing\n"); return; }
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    getInfo(dispatch_get_global_queue(0, 0), ^(CFDictionaryRef info) {
        NSDictionary *d = (__bridge NSDictionary *)info;
        printf("perl-hosted keys (%lu)\n", (unsigned long)d.count);
        for (NSString *k in @[@"kMRMediaRemoteNowPlayingInfoTitle", @"kMRMediaRemoteNowPlayingInfoArtist",
                              @"kMRMediaRemoteNowPlayingInfoDuration", @"kMRMediaRemoteNowPlayingInfoPlaybackRate"]) {
            id v = d[k]; if (v) printf("  %s = %s\n", k.UTF8String, [[v description] UTF8String]);
        }
        printf("  artwork: %s\n", d[@"kMRMediaRemoteNowPlayingInfoArtworkData"] ? "yes" : "no");
        dispatch_semaphore_signal(s);
    });
    dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    if (getPID) {
        getPID(dispatch_get_global_queue(0, 0), ^(int pid) {
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            printf("  now playing app: pid %d %s\n", pid, app.bundleIdentifier.UTF8String ?: "-");
            dispatch_semaphore_signal(s);
        });
        dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    }
}
