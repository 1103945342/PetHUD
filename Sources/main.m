// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// From Luros's app template. A manual entry point rather than an annotated
// delegate: work that must finish before UIKit reads saved sessions runs
// here. UIKit reads Library/Saved Application State/<bundle id>.savedState
// before any scene delegate runs, and a leftover archive from an earlier
// Info.plist restores the old delegate. Background resumes do not enter
// main, so a live scene is left alone.
#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import "PHPetWindow.h"
#import "PHSession.h"
#import <stdio.h>
#import <string.h>
#import <errno.h>
#import <sysexits.h>

static void PrintStateFields(const PHReport *report) {
    unsigned manual = (unsigned)report->settings.action;
    printf("\"action\":%u,\"manual_action\":%u,\"agent_state\":",
           report->agentState ? report->agentState - 1 : manual, manual);
    const char *key = report->agentState ? PHAgentStateKey((PHMood)(report->agentState - 1)) : NULL;
    if (key) printf("\"%s\"", key);
    else fputs("null", stdout);
}

static int ReportAgentState(int argc, char *argv[]) {
    if (argc != 3) { puts("{\"ok\":false,\"error\":\"expected_one_state\"}"); return EX_USAGE; }
    BOOL clear = strcmp(argv[2], "clear") == 0;
    PHMood mood = PHMoodForAgentState(argv[2]);
    if (!clear && mood == PHMoodCount) {
        puts("{\"ok\":false,\"error\":\"unknown_state\"}");
        return EX_USAGE;
    }
    PHSettings payload = {0};
    if (!clear) payload.action = mood;
    PHReport report = {0};
    if (!PHRequest(clear ? PHClearAgentState : PHSetAgentState, payload, 0, &report)) {
        int error = errno;
        const char *reason = "hud_unavailable";
        if (error == ENOENT || error == ECONNREFUSED) reason = "hud_not_running";
        else if (error == EPROTONOSUPPORT) reason = "restart_hud";
        printf("{\"ok\":false,\"error\":\"%s\"}\n", reason);
        return EX_UNAVAILABLE;
    }
    uint32_t expected = clear ? 0 : (uint32_t)mood + 1;
    if (!report.contextID || report.agentState != expected) {
        puts("{\"ok\":false,\"error\":\"state_not_applied\"}");
        return EX_UNAVAILABLE;
    }
    fputs("{\"ok\":true,", stdout);
    PrintStateFields(&report);
    puts("}");
    return EX_OK;
}

static int ListAgentStates(void) {
    fputs("{\"states\":[", stdout);
    for (PHMood mood = PHMoodIdle; mood < PHMoodCount; mood++) {
        printf("%s\"%s\"", mood == PHMoodIdle ? "" : ",", PHAgentStateKey(mood));
    }
    puts("],\"release\":\"clear\"}");
    return EX_OK;
}

static void RemoveSavedSceneState(void) {
    NSString *bundleIdentifier = NSBundle.mainBundle.bundleIdentifier;
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    if (bundleIdentifier == nil || library == nil) {
        return;
    }
    NSURL *savedState = [[library URLByAppendingPathComponent:@"Saved Application State" isDirectory:YES]
        URLByAppendingPathComponent:[bundleIdentifier stringByAppendingString:@".savedState"]
                        isDirectory:YES];
    if (![NSFileManager.defaultManager fileExistsAtPath:savedState.path]) {
        return;
    }
    NSError *error = nil;
    if (![NSFileManager.defaultManager removeItemAtURL:savedState error:&error]) {
        NSLog(@"Could not clear saved scene state: %@", error);
    }
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc > 1 && strcmp(argv[1], "--agent-state") == 0) return ReportAgentState(argc, argv);
        if (argc > 1 && strcmp(argv[1], "--agent-states") == 0) {
            if (argc == 2) return ListAgentStates();
            puts("{\"ok\":false,\"error\":\"unexpected_arguments\"}");
            return EX_USAGE;
        }
        if (argc == 2 && strcmp(argv[1], "--hud") == 0) return PHRunHUD(NO);
        if (argc == 2 && strcmp(argv[1], "--hud-touch") == 0) {
            int result = PHRunHUD(YES);
            if (result) fprintf(stderr, "PetHUD touch window failed (%d): %s\n", result, PHPetWindow.diagnostic.UTF8String);
            return result;
        }
        if (argc == 2 && strcmp(argv[1], "--hud-status") == 0) {
            PHReport r = {0};
            if (!PHRequest(PHQuery, PHDefaultSettings(), 0, &r)) {
                puts("{\"running\":false}");
                return 1;
            }
            printf("{\"running\":%s,\"pid\":%d,\"context\":%u,\"size\":%.0f,\"x\":%.4f,\"y\":%.4f,\"fps\":%.0f,"
                   "\"frame\":[%.1f,%.1f,%.1f,%.1f],\"canvas\":[%.1f,%.1f],\"frames\":%u,"
                   "\"interactive\":%s,\"taps\":%u,\"drags\":%u,\"dragging\":%s,\"edge\":%u,",
                   r.contextID ? "true" : "false", r.pid, r.contextID, r.settings.size, r.settings.x, r.settings.y,
                   r.settings.fps, r.left, r.top, r.width, r.height, r.canvasWidth, r.canvasHeight, r.frames,
                   r.interactive ? "true" : "false", r.taps, r.drags, r.dragging ? "true" : "false",
                   (unsigned)r.settings.edge);
            PrintStateFields(&r);
            puts("}");
            return r.contextID ? 0 : 1;
        }
        RemoveSavedSceneState();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
