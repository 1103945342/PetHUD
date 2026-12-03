// SPDX-License-Identifier: MIT
#import "PHPetWindow.h"
#import "PHCat.h"
#import <dlfcn.h>
#import <math.h>

// A standalone UIKit client, not the app's settings scene. UIKit owns event
// delivery. There is deliberately no device-wide input source in this helper.
@interface PHPetApplication : UIApplication
@end
@implementation PHPetApplication
+ (BOOL)usesScenes { return NO; }
@end
@interface PHPetAppDelegate : NSObject <UIApplicationDelegate>
@end
@implementation PHPetAppDelegate
@end
@interface UIApplication (PHPetPlugin)
- (void)__completeAndRunAsPlugin;
@end
@interface UIWindow (PHPetContext)
- (unsigned)_contextId;
@end

@interface PHPetBody : UIView
@property (nonatomic, copy) void (^petAction)(void);
@end
@implementation PHPetBody
- (BOOL)accessibilityActivate {
    if (!self.petAction) return NO;
    self.petAction();
    return YES;
}
@end

@implementation PHPetWindow {
    UIWindow *_window;
    PHPetBody *_body;
    CALayer *_art;
    CAShapeLayer *_heart;
    UIPanGestureRecognizer *_pan;
    CGPoint _fingerOffset;
    NSUInteger _reaction;
}

+ (BOOL)prepareApplication {
    static BOOL ready;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *gs = dlopen("/System/Library/PrivateFrameworks/GraphicsServices.framework/GraphicsServices", RTLD_LOCAL | RTLD_LAZY);
        void *bks = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LOCAL | RTLD_LAZY);
        void (*initializeGraphics)(void) = gs ? dlsym(gs, "GSInitialize") : NULL;
        void (*startDisplay)(void) = bks ? dlsym(bks, "BKSDisplayServicesStart") : NULL;
        void (*initializeApp)(void) = dlsym(RTLD_DEFAULT, "UIApplicationInitialize");
        void (*instantiate)(Class) = dlsym(RTLD_DEFAULT, "UIApplicationInstantiateSingleton");
        void (*initializeEvents)(int) = gs ? dlsym(gs, "GSEventInitialize") : NULL;
        void (*addMode)(CFStringRef) = gs ? dlsym(gs, "GSEventPushRunLoopMode") : NULL;
        if (!initializeGraphics || !startDisplay || !initializeApp || !instantiate || !initializeEvents || !addMode ||
            ![PHPetApplication instancesRespondToSelector:@selector(__completeAndRunAsPlugin)]) return;
        (void)[UIScreen class];
        (void)CFRunLoopGetMain();
        initializeGraphics();
        startDisplay();
        initializeApp();
        instantiate(PHPetApplication.class);
        UIApplication *app = UIApplication.sharedApplication;
        if (![app isKindOfClass:PHPetApplication.class]) return;
        static PHPetAppDelegate *delegate;
        delegate = [PHPetAppDelegate new];
        app.delegate = delegate;
        initializeEvents(0);
        addMode(kCFRunLoopDefaultMode);
        [app __completeAndRunAsPlugin];
        ready = YES;
    });
    return ready;
}

- (instancetype)initWithFrame:(CGRect)fixedFrame {
    if (!(self = [super init])) return nil;
    if (![UIApplication.sharedApplication isKindOfClass:PHPetApplication.class]) return nil;
    dlopen("/System/Library/PrivateFrameworks/AccessibilityUIUtilities.framework/AccessibilityUIUtilities", RTLD_LOCAL | RTLD_LAZY);
    Class windowClass = NSClassFromString(@"AXUIDaemonWindow");
    if (![windowClass isSubclassOfClass:UIWindow.class] || ![windowClass instancesRespondToSelector:@selector(_contextId)]) return nil;
    // initWithFrame: avoids presenting the daemon class's default screen-sized
    // window. Never make this key or assign the foreground app's window scene.
    _window = [[windowClass alloc] initWithFrame:fixedFrame];
    _window.hidden = YES;
    _window.backgroundColor = UIColor.clearColor;
    _window.opaque = NO;
    _window.windowLevel = UIWindowLevelStatusBar - 1;
    UIViewController *controller = [UIViewController new];
    _body = [[PHPetBody alloc] initWithFrame:(CGRect){CGPointZero, fixedFrame.size}];
    _body.backgroundColor = UIColor.clearColor;
    _body.opaque = NO;
    _body.clipsToBounds = YES;
    _body.isAccessibilityElement = YES;
    _body.accessibilityIdentifier = @"pethud.cat";
    _body.accessibilityLabel = @"像素猫";
    _body.accessibilityTraits = UIAccessibilityTraitButton;
    _body.accessibilityHint = @"轻点摸猫，拖动移位";
    controller.view = _body;
    _window.rootViewController = controller;
    _art = [CALayer layer];
    [_body.layer addSublayer:_art];
    _cat = PHNewCatLayer();
    [_art addSublayer:_cat];
    _heart = [CAShapeLayer layer];
    _heart.fillColor = [UIColor colorWithRed:1 green:.34 blue:.46 alpha:1].CGColor;
    _heart.strokeColor = [UIColor colorWithRed:.31 green:.13 blue:.19 alpha:1].CGColor;
    _heart.lineWidth = .55;
    _heart.opacity = 0;
    CGMutablePathRef path = CGPathCreateMutable();
    const CGPoint pts[] = {{0,1},{1,1},{1,0},{3,0},{3,1},{4,1},{4,0},{6,0},{6,1},{7,1},{7,3},{4,6},{3,6},{0,3}};
    CGPathAddLines(path, NULL, pts, sizeof(pts)/sizeof(pts[0]));
    CGPathCloseSubpath(path);
    _heart.path = path;
    CGPathRelease(path);
    _heart.bounds = CGRectMake(-.5,-.5,8,7);
    [_art addSublayer:_heart];
    __weak PHPetWindow *weakSelf = self;
    _body.petAction = ^{ [weakSelf pet]; };
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
    _pan.maximumNumberOfTouches = 1;
    [tap requireGestureRecognizerToFail:_pan];
    [_body addGestureRecognizer:_pan];
    [_body addGestureRecognizer:tap];
    if (![self placeInFrame:fixedFrame rotation:0]) return nil;
    _window.hidden = NO;
    [_window layoutIfNeeded];
    [CATransaction flush];
    if (![self placeInFrame:fixedFrame rotation:0] || !self.contextID) {
        [self close];
        return nil;
    }
    return self;
}

- (unsigned)contextID { return _window.hidden ? 0 : [_window _contextId]; }

- (BOOL)placeInFrame:(CGRect)rect rotation:(CGFloat)rotation {
    if (!_window || CGRectIsEmpty(rect) || !isfinite(rect.origin.x) || !isfinite(rect.origin.y)) return NO;
    UIScreen *screen = _window.screen;
    CGRect frame = [screen.coordinateSpace convertRect:rect fromCoordinateSpace:screen.fixedCoordinateSpace];
    if (!CGRectEqualToRect(_window.frame, frame)) _window.frame = frame;
    CGRect actual = _window.frame;
    if (fabs(CGRectGetWidth(actual)-frame.size.width)>1 || fabs(CGRectGetHeight(actual)-frame.size.height)>1 ||
        fabs(actual.origin.x-frame.origin.x)>1 || fabs(actual.origin.y-frame.origin.y)>1) {
        _window.hidden = YES;
        return NO;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _art.bounds = (CGRect){CGPointZero, rect.size};
    _art.position = CGPointMake(rect.size.width/2, rect.size.height/2);
    CGPoint a = [screen.coordinateSpace convertPoint:CGPointZero fromCoordinateSpace:screen.fixedCoordinateSpace];
    CGPoint b = [screen.coordinateSpace convertPoint:CGPointMake(1,0) fromCoordinateSpace:screen.fixedCoordinateSpace];
    _art.affineTransform = CGAffineTransformMakeRotation(rotation + atan2(b.y-a.y,b.x-a.x));
    _cat.frame = _art.bounds;
    _heart.position = CGPointMake(rect.size.width*.78, rect.size.height*.18);
    _heart.affineTransform = CGAffineTransformMakeScale(rect.size.width/32., rect.size.height/32.);
    [CATransaction commit];
    return YES;
}

- (void)pet {
    _tapCount++;
    NSUInteger generation = ++_reaction;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _heart.opacity = 1;
    [CATransaction commit];
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        CAKeyframeAnimation *bounce = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.y"];
        bounce.values = @[@0, @(-_cat.bounds.size.height*.10), @0];
        bounce.duration = .30;
        [_cat addAnimation:bounce forKey:@"pet.greeting"];
    }
    __weak PHPetWindow *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 750*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        PHPetWindow *s = weakSelf;
        if (!s || s->_reaction != generation) return;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        s->_heart.opacity = 0;
        [CATransaction commit];
    });
}

- (void)tapped:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateRecognized) [self pet];
}

- (void)panned:(UIPanGestureRecognizer *)pan {
    if (!_move) return;
    id<UICoordinateSpace> fixed = _window.screen.fixedCoordinateSpace;
    CGPoint local = [pan locationInView:_window];
    CGPoint finger = [_window convertPoint:local toCoordinateSpace:fixed];
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint delta = [pan translationInView:_window];
        CGPoint down = [_window convertPoint:CGPointMake(local.x-delta.x, local.y-delta.y) toCoordinateSpace:fixed];
        CGPoint center = [_window convertPoint:CGPointMake(CGRectGetMidX(_window.bounds), CGRectGetMidY(_window.bounds)) toCoordinateSpace:fixed];
        _fingerOffset = CGPointMake(center.x-down.x, center.y-down.y);
    }
    _move(CGPointMake(finger.x+_fingerOffset.x, finger.y+_fingerOffset.y), pan.state);
}

- (void)cancelDrag { _pan.enabled = NO; _pan.enabled = YES; }
- (void)close {
    _move = nil;
    _body.petAction = nil;
    _window.hidden = YES;
    _window.rootViewController = nil;
    _window = nil;
}
@end
