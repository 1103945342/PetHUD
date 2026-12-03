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

@protocol PHCatalystContext <NSObject>
+ (instancetype)remoteContextWithOptions:(NSDictionary *)options;
@property (nonatomic, strong) CALayer *layer;
- (unsigned)contextId;
- (void)invalidate;
@end

// Private selectors are invoked through NSInvocation so a missing one is simply
// skipped instead of trapping the helper.
static BOOL PHInvokeClassBOOL(Class cls, NSString *name, BOOL value) {
    SEL sel = NSSelectorFromString(name);
    if (![cls respondsToSelector:sel]) return NO;
    NSMethodSignature *signature = [cls methodSignatureForSelector:sel];
    if (signature.numberOfArguments != 3) return NO;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = cls;
    invocation.selector = sel;
    [invocation setArgument:&value atIndex:2];
    [invocation invoke];
    return YES;
}

static BOOL PHInvokeObject(id object, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (![object respondsToSelector:sel]) return NO;
    NSMethodSignature *signature = [object methodSignatureForSelector:sel];
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = object;
    invocation.selector = sel;
    [invocation invoke];
    return YES;
}

static BOOL PHInvokeObjectBOOL(id object, NSString *name, BOOL value) {
    SEL sel = NSSelectorFromString(name);
    if (![object respondsToSelector:sel]) return NO;
    NSMethodSignature *signature = [object methodSignatureForSelector:sel];
    if (signature.numberOfArguments != 3) return NO;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = object;
    invocation.selector = sel;
    [invocation setArgument:&value atIndex:2];
    [invocation invoke];
    return YES;
}

// A system window that this process draws into its own CAContext, so UIKit
// creates the context even while the helper runs in the background.
@interface PHPetUIKitWindow : UIWindow
@end
@implementation PHPetUIKitWindow
+ (BOOL)_isSystemWindow { return YES; }
+ (BOOL)_allowsContextsInBackground { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
- (BOOL)_ignoresHitTest { return NO; }
- (BOOL)_alwaysGetsContexts { return YES; }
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
    id<PHCatalystContext> _context;
    PHPetBody *_body;
    CALayer *_art;
    CAShapeLayer *_heart;
    UIPanGestureRecognizer *_pan;
    CGPoint _fingerOffset;
    NSUInteger _reaction;
}

static NSString *preparationDiagnostic = @"not started";
void PHSetWindowDiagnostic(NSString *text) { preparationDiagnostic = text; }
+ (NSString *)diagnostic { return preparationDiagnostic; }

+ (BOOL)prepareApplication {
    static BOOL ready;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        preparationDiagnostic = @"loading frameworks";
        void *gs = dlopen("/System/Library/PrivateFrameworks/GraphicsServices.framework/GraphicsServices", RTLD_LOCAL | RTLD_LAZY);
        void *bks = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LOCAL | RTLD_LAZY);
        void (*initializeGraphics)(void) = gs ? dlsym(gs, "GSInitialize") : NULL;
        void (*startDisplay)(void) = bks ? dlsym(bks, "BKSDisplayServicesStart") : NULL;
        void (*initializeApp)(void) = dlsym(RTLD_DEFAULT, "UIApplicationInitialize");
        void (*instantiate)(Class) = dlsym(RTLD_DEFAULT, "UIApplicationInstantiateSingleton");
        void (*initializeEvents)(int) = gs ? dlsym(gs, "GSEventInitialize") : NULL;
        void (*addMode)(CFStringRef) = gs ? dlsym(gs, "GSEventPushRunLoopMode") : NULL;
        if (!initializeGraphics) { preparationDiagnostic = @"missing GSInitialize"; return; }
        if (!startDisplay) { preparationDiagnostic = @"missing BKSDisplayServicesStart"; return; }
        if (!initializeApp) { preparationDiagnostic = @"missing UIApplicationInitialize"; return; }
        if (!instantiate) { preparationDiagnostic = @"missing UIApplicationInstantiateSingleton"; return; }
        if (!initializeEvents) { preparationDiagnostic = @"missing GSEventInitialize"; return; }
        if (!addMode) { preparationDiagnostic = @"missing GSEventPushRunLoopMode"; return; }
        if (![PHPetApplication instancesRespondToSelector:@selector(__completeAndRunAsPlugin)]) {
            preparationDiagnostic = @"missing __completeAndRunAsPlugin";
            return;
        }
        preparationDiagnostic = @"initializing";
        (void)[UIScreen class];
        (void)CFRunLoopGetMain();
        initializeGraphics();
        startDisplay();
        initializeApp();
        instantiate(PHPetApplication.class);
        UIApplication *app = UIApplication.sharedApplication;
        if (![app isKindOfClass:PHPetApplication.class]) {
            preparationDiagnostic = @"application subclass not instantiated";
            return;
        }
        static PHPetAppDelegate *delegate;
        delegate = [PHPetAppDelegate new];
        app.delegate = delegate;
        PHInvokeObjectBOOL(app, @"_accessibilityInit", YES);
        initializeEvents(0);
        addMode(kCFRunLoopDefaultMode);
        [app __completeAndRunAsPlugin];
        PHInvokeClassBOOL(UIWindow.class, @"_setAllWindowsKeepContextInBackground:", YES);
        preparationDiagnostic = @"ready";
        ready = YES;
    });
    return ready;
}

- (instancetype)initWithFrame:(CGRect)fixedFrame {
    if (!(self = [super init])) return nil;
    if (![UIApplication.sharedApplication isKindOfClass:PHPetApplication.class]) {
        PHSetWindowDiagnostic(@"UIApplication is not the plugin instance");
        return nil;
    }
    dlopen("/System/Library/PrivateFrameworks/AccessibilityUIUtilities.framework/AccessibilityUIUtilities", RTLD_LOCAL | RTLD_LAZY);
    Class windowClass = NSClassFromString(@"AXUIDaemonWindow");
    if (![windowClass isSubclassOfClass:UIWindow.class]) windowClass = PHPetUIKitWindow.class;
    PHSetWindowDiagnostic(@"creating window");
    // initWithFrame: avoids presenting the daemon class's default screen-sized
    // window. Never make this key or assign the foreground app's window scene.
    _window = [[windowClass alloc] initWithFrame:[self screenRectForFixed:fixedFrame]];
    PHInvokeObjectBOOL(_window, @"_setAlwaysGetsContexts:", YES);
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
    if (![self placeInFrame:[self screenRectForFixed:fixedFrame] rotation:0]) {
        PHSetWindowDiagnostic([NSString stringWithFormat:@"placement rejected %@", NSStringFromCGRect(_window.frame)]);
        return nil;
    }
    _window.hidden = NO;
    [_window makeKeyAndVisible];
    [_window layoutIfNeeded];
    [CATransaction flush];
    BOOL placed = [self placeInFrame:[self screenRectForFixed:fixedFrame] rotation:0];
    unsigned context = [_window _contextId];
    if (!context && [_window respondsToSelector:NSSelectorFromString(@"_orderFrontWithoutMakingKey")]) {
        PHInvokeObject(_window, @"_orderFrontWithoutMakingKey");
        [CATransaction flush];
        context = [_window _contextId];
    }
    if (!context) context = [self attachOwnContext];
    if (!placed || !context) {
        id bound = [_window valueForKey:@"_boundContext"];
        id layerContext = [_window valueForKey:@"_layerContext"];
        unsigned boundID = [[bound valueForKey:@"contextId"] unsignedIntValue];
        unsigned layerID = [[layerContext valueForKey:@"contextId"] unsignedIntValue];
        BOOL hasContext = [[_window valueForKey:@"_hasContext"] boolValue];
        PHSetWindowDiagnostic([NSString stringWithFormat:@"placed=%d ctx=%u bound=%@(%u) layer=%@(%u) has=%d state=%ld",
            placed, context, bound ? NSStringFromClass([bound class]) : @"-", boundID,
            layerContext ? NSStringFromClass([layerContext class]) : @"-", layerID, hasContext,
            (long)UIApplication.sharedApplication.applicationState]);
        [self close];
        return nil;
    }
    PHSetWindowDiagnostic(@"window ready");
    return self;
}

- (CGRect)screenRectForFixed:(CGRect)fixedRect {
    UIScreen *screen = _window.screen ?: UIScreen.mainScreen;
    return [screen.coordinateSpace convertRect:fixedRect fromCoordinateSpace:screen.fixedCoordinateSpace];
}

// The helper never becomes active, so UIKit allocates no window context. This
// context carries the window's view tree instead and, because it is displayable
// and does not ignore hit tests, the system routes touches on the cat here.
- (unsigned)attachOwnContext {
    Class contextClass = NSClassFromString(@"CAContext");
    if (![contextClass respondsToSelector:@selector(remoteContextWithOptions:)]) return 0;
    CFStringRef const *display = dlsym(RTLD_DEFAULT, "kCAContextDisplayable");
    CFStringRef const *ignore = dlsym(RTLD_DEFAULT, "kCAContextIgnoresHitTest");
    if (!display || !ignore) return 0;
    _context = [(Class<PHCatalystContext>)contextClass remoteContextWithOptions:
                @{(__bridge NSString *)*display: @NO, (__bridge NSString *)*ignore: @NO}];
    if (!_context) return 0;
    _context.layer = _window.layer;
    [_window layoutIfNeeded];
    [CATransaction flush];
    return [_context contextId];
}

- (unsigned)contextID {
    if (_window.hidden) return 0;
    unsigned own = _context ? [_context contextId] : 0;
    return own ? own : [_window _contextId];
}

- (BOOL)placeInFrame:(CGRect)screenRect rotation:(CGFloat)rotation {
    if (!_window || CGRectIsEmpty(screenRect) || !isfinite(screenRect.origin.x) || !isfinite(screenRect.origin.y)) return NO;
    CGFloat scale = (_window.screen ?: UIScreen.mainScreen).scale;
    if (!isfinite(scale) || scale <= 0) return NO;
    CGRect frame = CGRectMake(round(screenRect.origin.x*scale)/scale, round(screenRect.origin.y*scale)/scale,
                              round(screenRect.size.width*scale)/scale, round(screenRect.size.height*scale)/scale);
    _art.contentsScale = _cat.contentsScale = scale;
    if (!CGRectEqualToRect(_window.frame, frame)) _window.frame = frame;
    CGRect actual = _window.frame;
    if (!CGRectIsEmpty(actual) && (fabs(CGRectGetWidth(actual)-frame.size.width)>1 || fabs(CGRectGetHeight(actual)-frame.size.height)>1 ||
        fabs(actual.origin.x-frame.origin.x)>1 || fabs(actual.origin.y-frame.origin.y)>1)) return NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _art.bounds = (CGRect){CGPointZero, frame.size};
    _art.position = CGPointMake(frame.size.width/2, frame.size.height/2);
    _art.affineTransform = CGAffineTransformMakeRotation(rotation);
    _cat.frame = _art.bounds;
    _heart.position = CGPointMake(frame.size.width*.78, frame.size.height*.18);
    _heart.affineTransform = CGAffineTransformMakeScale(frame.size.width/32., frame.size.height/32.);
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
        CGFloat scale = _cat.contentsScale;
        NSMutableArray<NSNumber *> *offsets = [NSMutableArray arrayWithCapacity:19];
        for (int i = 0; i <= 18; i++) {
            CGFloat pixels = round(_cat.bounds.size.height * .10 * scale * sin(M_PI * i / 18.));
            [offsets addObject:@(-pixels / scale)];
        }
        bounce.values = offsets;
        bounce.calculationMode = kCAAnimationDiscrete;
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
- (void)celebrate { [self pet]; }
- (void)close {
    _move = nil;
    _body.petAction = nil;
    if (_context) {
        _context.layer = nil;
        [_context invalidate];
        _context = nil;
    }
    _window.hidden = YES;
    _window.rootViewController = nil;
    _window = nil;
}
@end
