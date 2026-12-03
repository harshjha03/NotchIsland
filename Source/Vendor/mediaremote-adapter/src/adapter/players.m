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

/// Calls `body` with (bundleID, playerPath) for every client, then waits.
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
                    NSData *art = d[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
                    if ([art isKindOfClass:NSData.class]) e[@"artworkData"] = [art base64EncodedStringWithOptions:0];
                    @synchronized (out) { [out addObject:e]; }
                }
                dispatch_group_leave(group);
            });
        });
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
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
    __block BOOL matched = NO;
    eachClient(^(NSString *bid, id path, dispatch_group_t group) {
        if (![bid isEqualToString:target]) return;
        matched = YES;
        dispatch_group_enter(group);
        send(command, (__bridge CFDictionaryRef)options, path, 0, dispatch_get_global_queue(0, 0),
             ^(uint32_t err, CFArrayRef status) { dispatch_group_leave(group); });
    });
    // Client bundle didn't match (e.g. a browser reporting a helper id):
    // fall back to the system now-playing app, like `send`.
    Boolean (*sendCommand)(uint32_t, CFDictionaryRef) = mr("MRMediaRemoteSendCommand");
    if (!matched && sendCommand) sendCommand(command, (__bridge CFDictionaryRef)options);
}
