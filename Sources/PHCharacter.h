// SPDX-License-Identifier: MIT
#import "PHCat.h"

// Stable preference values. New installations start with the original tabby.
typedef NS_ENUM(NSInteger, PHCharacter) {
    PHCharacterCat = 0, PHCharacterGirl, PHCharacterPony, PHCharacterWhale, PHCharacterCount
};

typedef NS_ENUM(NSInteger, PHCharacterEdge) {
    PHCharacterFree = 0, PHCharacterLeft, PHCharacterRight
};

FOUNDATION_EXPORT NSString *PHCharacterName(PHCharacter character);
// Every pose uses the same transparent 32 by 32 canvas, including the edge poses.
FOUNDATION_EXPORT NSArray *PHCharacterFrames(PHCharacter character, PHMood mood, PHCharacterEdge edge);
FOUNDATION_EXPORT void PHAnimateCharacter(CALayer *layer, PHCharacter character, PHMood mood,
                                          double fps, BOOL reduceMotion, PHCharacterEdge edge);
