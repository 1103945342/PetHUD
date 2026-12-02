// SPDX-License-Identifier: MIT
#import <QuartzCore/QuartzCore.h>

// A square, transparent layer in points. The caller owns its layout.
FOUNDATION_EXPORT CALayer *PHNewCatLayer(void);
// Use a single static pose for Reduce Motion. No run-loop timer is required.
FOUNDATION_EXPORT void PHAnimateCat(CALayer *layer, double fps, BOOL reduceMotion);
