// SPDX-License-Identifier: MIT
#import "PHControl.h"
#import <stdint.h>

typedef NS_ENUM(uint32_t, PHOperation) {
    PHQuery = 1, PHApply, PHStop, PHSetAgentState, PHClearAgentState
};
typedef NS_OPTIONS(uint32_t, PHFields) {
    PHSize = 1 << 0, PHHorizontal = 1 << 1, PHVertical = 1 << 2, PHRate = 1 << 3,
    PHAction = 1 << 4,
    PHEdge = 1 << 5,
    PHPosition = PHHorizontal | PHVertical,
    PHAllFields = PHSize | PHPosition | PHRate | PHAction | PHEdge
};
typedef struct {
    uint32_t contextID; int32_t pid; PHSettings settings;
    double left, top, width, height;   // cat rect in oriented screen points
    double canvasWidth, canvasHeight;
    uint32_t frames, interactive, taps, drags, dragging;
    // Uses the former PHT2 tail padding when both endpoints negotiate it.
    uint32_t agentState;  // 0 for manual, otherwise one plus the live PHMood
} PHReport;
typedef BOOL (^PHRequestHandler)(PHOperation, PHSettings, PHFields, PHReport *);

PHSettings PHSanitize(PHSettings settings);
PHFields PHChangedFields(PHSettings old, PHSettings updated);
PHSettings PHMergeFields(PHSettings base, PHSettings updated, PHFields fields);
PHSettings PHLoadSettings(void);
// Appearance has its own preference and signal; it is not part of the socket ABI.
extern const char PHAppearanceChanged[];
PHCharacter PHLoadCharacter(void);
void PHSaveCharacter(PHCharacter character);
void PHSaveFields(PHSettings settings, PHFields fields);
BOOL PHRequest(PHOperation operation, PHSettings settings, PHFields fields, PHReport *report);
int PHSpawnHUD(BOOL interactive, pid_t *childPID);

@interface PHListener : NSObject
- (instancetype)initWithError:(NSError **)error;
- (BOOL)listenWithHandler:(PHRequestHandler)handler error:(NSError **)error;
@end

int PHRunHUD(BOOL interactive);
