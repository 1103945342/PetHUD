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
// The context uses upright, pixel-aligned sprite coordinates (y grows down).
FOUNDATION_EXPORT void PHDrawWorkCue(CGContextRef ctx, PHMood mood, unsigned frame, int x, int y);
FOUNDATION_EXPORT void PHDrawPeekWorkMark(CGContextRef ctx, PHMood mood, unsigned frame, int x, int y);
// Every pose uses the same transparent 32 by 32 canvas, including the edge poses.
FOUNDATION_EXPORT NSArray *PHCharacterFrames(PHCharacter character, PHMood mood, PHCharacterEdge edge);
FOUNDATION_EXPORT size_t PHSpritePixelSide(CALayer *layer);
FOUNDATION_EXPORT NSArray *PHDisplayFrames(PHCharacter character, PHMood mood, PHCharacterEdge edge,
                                           size_t pixelSide, BOOL still);
FOUNDATION_EXPORT void PHAnimateCharacter(CALayer *layer, PHCharacter character, PHMood mood,
                                          double fps, BOOL reduceMotion, PHCharacterEdge edge);
