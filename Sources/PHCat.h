// SPDX-License-Identifier: MIT
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, PHMood) {
    PHMoodIdle = 0,
    PHMoodThinking,
    PHMoodTyping,
    PHMoodHappy,
    PHMoodSad,
    PHMoodSleeping,
    PHMoodCount
};

// A square, transparent layer in points. The caller owns its layout.
FOUNDATION_EXPORT CALayer *PHNewCatLayer(void);
FOUNDATION_EXPORT NSArray *PHFramesForMood(PHMood mood);
FOUNDATION_EXPORT NSUInteger PHFrameCountForMood(PHMood mood);
// Use a single static pose for Reduce Motion. No run-loop timer is required.
FOUNDATION_EXPORT void PHAnimateCat(CALayer *layer, PHMood mood, double fps, BOOL reduceMotion);
// A half head at the same scale as the full sprite, mirrored for the right edge.
FOUNDATION_EXPORT NSArray *PHPeekFrames(PHMood mood, BOOL leftSide);
FOUNDATION_EXPORT void PHAnimatePeek(CALayer *layer, PHMood mood, double fps, BOOL reduceMotion, BOOL leftSide);
FOUNDATION_EXPORT NSString *PHMoodName(PHMood mood);