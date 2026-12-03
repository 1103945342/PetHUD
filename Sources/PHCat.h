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
// Use a single static pose for Reduce Motion. No run-loop timer is required.
FOUNDATION_EXPORT void PHAnimateCat(CALayer *layer, PHMood mood, double fps, BOOL reduceMotion);
FOUNDATION_EXPORT NSString *PHMoodName(PHMood mood);