// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#import "PHCharacter.h"

typedef struct {
    double size;  // 32...144 points
    double x, y;  // 0...1 within the available travel on each axis
    double fps;   // 4...16, integer
    double action; // User-selected PHMood, restored when Agent display ends.
    double edge;   // 0 none, 1 left, 2 right: the cat hangs on that edge
} PHSettings;

FOUNDATION_EXPORT PHSettings PHDefaultSettings(void);
typedef NS_ENUM(NSInteger, PHState) {
    PHStateStopped, PHStateStarting, PHStateRunning, PHStateStopping, PHStateError
};
FOUNDATION_EXPORT NSNotificationName const PHControlDidChangeNotification;

// UI-facing API: main thread only. Refresh queries the helper asynchronously.
@interface PHControl : NSObject
@property (class, nonatomic, readonly) PHControl *shared;
@property (nonatomic, readonly) PHState state;
@property (nonatomic, readonly, copy) NSString *statusText;
@property (nonatomic, readonly) PHSettings settings;
@property (nonatomic, readonly) PHMood agentMood; // PHMoodCount for manual display
@property (nonatomic) PHCharacter character;
@property (nonatomic, getter=isInteractive) BOOL interactive;
- (void)start;
- (void)stop;
- (void)restart;
- (void)refresh;
- (void)applySettings:(PHSettings)settings;
- (void)clearAgentState;
@end
