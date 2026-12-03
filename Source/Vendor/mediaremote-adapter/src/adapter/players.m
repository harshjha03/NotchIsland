// NotchIsland addition (not upstream): per-app now-playing.
//
// The stock adapter only sees the ONE system "now playing" app, so with
// Spotify + a browser both playing, one of them is invisible. Control
// Center lists every client; these do the same via the same private API.
//
//   players                 -> one JSON array line, one entry per client
//   send-to <bundle> <cmd>  -> MRMediaRemoteSendCommandToPlayer
//                              (env NOTCH_POSITION = seconds for cmd 24)
//
// Clients are named by their PARENT app when they have one (browser media
// helpers), matching the stream's `parentApplicationBundleIdentifier`, so
// the Swift side dedupes and targets one id per app.
//
// Signatures reverse-engineered on macOS 27 (disassembly): PathCreate takes
// (origin, client, player); InfoForPlayer / SendCommandToPlayer as typed
// below. PRIVATE API — re-verify with `players` after OS updates.

#import <Foundation/Foundation.h>
#include <dlfcn.h>

typedef void (*GetClientsFn)(dispatch_queue_t, void (^)(CFArrayRef));
typedef CFStringRef (*ClientBundleFn)(id);
typedef id (*LocalOriginFn)(void);
typedef CFTypeRef (*PathCreateFn)(id, id, id);
typedef void (*InfoForPlayerFn)(id, id, dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*SendToPlayerFn)(uint32_t, CFDictionaryRef, id, uint32_t, dispatch_queue_t,
                               void (^)(uint32_t, CFArrayRef));

static void *mr(const char *name) {
    static void *handle;
    if (!handle) handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    return handle ? dlsym(handle, name) : NULL;
}

/// Calls `body` with (bundleID, playerPath) for every client, then waits
/// (max 3 s; a hung client's late reply is dropped by the callers).
static void eachClient(void (^body)(NSString *, id, dispatch_group_t)) {
    GetClientsFn getClients = mr("MRMediaRemoteGetNowPlayingClients");
    ClientBundleFn bundle = mr("MRNowPlayingClientGetBundleIdentifier");
    LocalOriginFn origin = mr("MRMediaRemoteGetLocalOrigin");
    PathCreateFn pathCreate = mr("MRNowPlayingPlayerPathCreate");
    if (!getClients || !bundle || !origin || !pathCreate) return;
    dispatch_queue_t q = dispatch_queue_create("notch.players", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    getClients(q, ^(CFArrayRef clients) {
        for (id client in (__bridge NSArray *)clients) {
            NSString *bid = (__bridge NSString *)bundle(client);
            if ([client respondsToSelector:@selector(parentApplicationBundleIdentifier)]) {
                NSString *parent = [client performSelector:@selector(parentApplicationBundleIdentifier)];
                if ([parent isKindOfClass:NSString.class] && parent.length) bid = parent;
            }
            id path = (__bridge_transfer id)pathCreate(origin(), client, nil);
            if (bid && path) body(bid, path, group);
        }
        dispatch_group_leave(group);
    });
    dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
}

void adapter_players(void) {
    InfoForPlayerFn info = mr("MRMediaRemoteGetNowPlayingInfoForPlayer");
    NSMutableArray *out = [NSMutableArray array];
    if (info) {
        eachClient(^(NSString *bid, id path, dispatch_group_t group) {
            dispatch_group_enter(group);
            info(path, nil, dispatch_get_global_queue(0, 0), ^(CFDictionaryRef raw) {
                NSDictionary *d = (__bridge NSDictionary *)raw;
                NSString *title = d[@"kMRMediaRemoteNowPlayingInfoTitle"];
                if (title.length) {
                    NSMutableDictionary *e = [@{
                        @"bundleIdentifier": bid,
                        @"title": title,
                        @"artist": d[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @"",
                        @"duration": d[@"kMRMediaRemoteNowPlayingInfoDuration"] ?: @0,
                        @"elapsedTime": d[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] ?: @0,
                        @"playing": @([d[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue] > 0),
                    } mutableCopy];
                    NSDate *stamp = d[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
                    if ([stamp isKindOfClass:NSDate.class]) e[@"timestamp"] = @(stamp.timeIntervalSince1970);
                    @synchronized (out) { [out addObject:e]; }
                }
                dispatch_group_leave(group);
            });
        });
    }
    // Snapshot under the lock: after a timeout, late callbacks may still add.
    NSArray *snapshot;
    @synchronized (out) { snapshot = [out copy]; }
    NSData *json = [NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil];
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

void adapter_send_to(void) {
    SendToPlayerFn send = mr("MRMediaRemoteSendCommandToPlayer");
    NSString *target = NSProcessInfo.processInfo.environment[@"NOTCH_BUNDLE"];
    uint32_t command = (uint32_t)NSProcessInfo.processInfo.environment[@"NOTCH_COMMAND"].intValue;
    NSString *position = NSProcessInfo.processInfo.environment[@"NOTCH_POSITION"];
    if (!send || !target) return;
    NSDictionary *options = nil;
    CFStringRef *posKey = mr("kMRMediaRemoteOptionPlaybackPosition");
    if (position && posKey) options = @{(__bridge NSString *)*posKey: @(position.doubleValue)};
    // No match → do nothing. Never fall back to the system now-playing app:
    // that's how a tap meant for one player toggled another.
    eachClient(^(NSString *bid, id path, dispatch_group_t group) {
        if (![bid isEqualToString:target]) return;
        dispatch_group_enter(group);
        send(command, (__bridge CFDictionaryRef)options, path, 0, dispatch_get_global_queue(0, 0),
             ^(uint32_t err, CFArrayRef status) { dispatch_group_leave(group); });
    });
}
