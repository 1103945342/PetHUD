// SPDX-License-Identifier: MIT
#import "PHControl.h"
#import <stdint.h>

// Fixed-size, app-private local messages. Both endpoints are this executable.
typedef NS_ENUM(uint32_t, PHOperation) { PHQuery = 1, PHApply, PHStop };
typedef struct {
    uint32_t contextID; int32_t pid; PHSettings settings;
    double left, top, width, height;   // actual layer frame, in oriented points
    double canvasWidth, canvasHeight;
    uint32_t frames;                  // 1 for a static pose
} PHReport;
typedef BOOL (^PHRequestHandler)(PHOperation, PHSettings, PHReport *);

PHSettings PHSanitize(PHSettings settings);
PHSettings PHLoadSettings(void);
void PHSaveSettings(PHSettings settings);
BOOL PHRequest(PHOperation operation, PHSettings settings, PHReport *report);
int PHSpawnHUD(pid_t *childPID);  // Returns a posix_spawn error or zero.

// Owns the per-user instance lock throughout its lifetime.
@interface PHListener : NSObject
- (instancetype)initWithError:(NSError **)error;
- (BOOL)listenWithHandler:(PHRequestHandler)handler error:(NSError **)error;
@end

int PHRunHUD(void);
