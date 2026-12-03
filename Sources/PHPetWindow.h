// SPDX-License-Identifier: MIT
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

// The only interactive surface in the helper is this cat-sized window.
@interface PHPetWindow : NSObject
@property (nonatomic, readonly) unsigned contextID;
@property (nonatomic, readonly) CALayer *cat;
@property (nonatomic, readonly) NSUInteger tapCount;
@property (copy, nonatomic) void (^move)(CGPoint fixedCenter, UIGestureRecognizerState state);
- (void)celebrate;
+ (BOOL)prepareApplication;
+ (NSString *)diagnostic;
- (instancetype)initWithFrame:(CGRect)fixedFrame;
- (BOOL)placeInFrame:(CGRect)fixedFrame rotation:(CGFloat)rotation;
- (void)cancelDrag;
- (void)close;
@end
