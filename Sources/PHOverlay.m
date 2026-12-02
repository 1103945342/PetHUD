// SPDX-License-Identifier: MIT
#import "PHCat.h"
#import "PHSession.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <math.h>
#import <os/log.h>
#import <unistd.h>

@protocol PHDrawingContext <NSObject>
+ (instancetype)remoteContextWithOptions:(NSDictionary *)options;
@property (nonatomic, strong) CALayer *layer;
@property (nonatomic, readonly) unsigned contextId;
- (BOOL)valid;
- (void)invalidate;
@end
@protocol PHWindowHost <NSObject>
- (void)registerWindowWithContextID:(unsigned)contextId atLevel:(double)level;
- (void)unregisterWindowWithContextID:(unsigned)contextId;
@end
@protocol PHOrientationUpdate <NSObject>
- (NSInteger)orientation;
@end
@protocol PHOrientationSource <NSObject>
- (NSInteger)activeInterfaceOrientation;
- (void)setHandler:(void (^)(id<PHOrientationUpdate> update))handler;
- (void)invalidate;
@end

// Fail closed if a version lacks the compositor's ignore-hit-test option.
static NSString *CAOption(const char *name) {
    CFStringRef const *address = dlsym(RTLD_DEFAULT, name);
    return address ? (__bridge NSString *)*address : nil;
}

@interface PHOverlay : NSObject
@property (readonly) unsigned contextID;
@property (readonly) PHSettings settings;
- (BOOL)open;
- (void)apply:(PHSettings)settings;
- (void)close;
@end

@implementation PHOverlay {
    id<PHDrawingContext> _context;
    id<PHWindowHost> _host;
    id<PHOrientationSource> _orientationObserver;
    UIInterfaceOrientation _orientation;
    CALayer *_root, *_plane, *_cat;
    CGFloat _scale;
    double _animatedFPS;
    BOOL _staticPose;
}

- (unsigned)contextID {
    if ([_context respondsToSelector:@selector(valid)] && ![_context valid]) return 0;
    return _context.contextId;
}

- (BOOL)open {
    Class<PHDrawingContext> contextClass = (Class)NSClassFromString(@"CAContext");
    dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY | RTLD_LOCAL);
    Class hostClass = NSClassFromString(@"SBSAccessibilityWindowHostingController");
    NSString *hitTest = CAOption("kCAContextIgnoresHitTest");
    NSString *displayable = CAOption("kCAContextDisplayable");
    if (!hitTest || !displayable || ![contextClass respondsToSelector:@selector(remoteContextWithOptions:)] ||
        ![hostClass instancesRespondToSelector:@selector(registerWindowWithContextID:atLevel:)]) return NO;
    _context = [contextClass remoteContextWithOptions:@{hitTest:@YES, displayable:@NO}];
    if (![_context respondsToSelector:@selector(setLayer:)] || ![_context respondsToSelector:@selector(contextId)]) return NO;
    _host = [[hostClass alloc] init];
    if (!_host) return NO;
    _root = [CALayer layer];
    _root.anchorPoint = CGPointZero;
    _root.position = CGPointZero;
    _root.masksToBounds = YES;
    _plane = [CALayer layer];
    _cat = PHNewCatLayer();
    if (!_cat.contents) return NO;
    [_root addSublayer:_plane];
    [_plane addSublayer:_cat];
    _orientation = UIInterfaceOrientationPortrait;
    _settings = PHLoadSettings();
    dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY | RTLD_LOCAL);
    Class orientClass = NSClassFromString(@"FBSOrientationObserver");
    if ([orientClass instancesRespondToSelector:@selector(setHandler:)]) {
        _orientationObserver = [[orientClass alloc] init];
        __weak typeof(self) weakSelf = self;
        [_orientationObserver setHandler:^(id<PHOrientationUpdate> update) {
            if (![update respondsToSelector:@selector(orientation)]) return;
            NSInteger value = update.orientation;
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf useOrientation:value]; });
        }];
        if ([_orientationObserver respondsToSelector:@selector(activeInterfaceOrientation)]) {
            [self useOrientation:_orientationObserver.activeInterfaceOrientation];
        }
    }
    [self apply:_settings];
    if (_scale <= 0) return NO;
    _context.layer = _root;
    [CATransaction flush];
    unsigned contextId = self.contextID;
    if (!contextId) return NO;
    // Ordinary applications and SpringBoard own the input; this process has
    // no UIApplication, UIWindow, event handler, or HID connection.
    [_host registerWindowWithContextID:contextId atLevel:UIWindowLevelStatusBar - 1.0];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:)
          name:UIScreenModeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:)
          name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    return YES;
}

- (void)useOrientation:(NSInteger)value {
    UIInterfaceOrientation orientation = (UIInterfaceOrientation)value;
    if (orientation == _orientation ||
        !(UIInterfaceOrientationIsPortrait(orientation) || UIInterfaceOrientationIsLandscape(orientation))) return;
    _orientation = orientation;
    [self apply:_settings];
}

- (void)screenChanged:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{ [self apply:self->_settings]; });
}

- (void)apply:(PHSettings)settings {
    _settings = PHSanitize(settings);
    UIScreen *screen = UIScreen.mainScreen;
    CGSize fixed = screen.fixedCoordinateSpace.bounds.size;
    CGFloat scale = screen.scale;
    if (fixed.width <= 0 || fixed.height <= 0 || scale <= 0) return;
    _scale = scale;
    BOOL landscape = UIInterfaceOrientationIsLandscape(_orientation);
    CGSize available = landscape ? CGSizeMake(fixed.height, fixed.width) : fixed;
    CGFloat angle = 0;
    if (_orientation == UIInterfaceOrientationLandscapeLeft) angle = -M_PI_2;
    else if (_orientation == UIInterfaceOrientationLandscapeRight) angle = M_PI_2;
    else if (_orientation == UIInterfaceOrientationPortraitUpsideDown) angle = M_PI;
    CGFloat inset = 4;
    CGFloat side = fmin(_settings.size, fmin(available.width, available.height) - 2*inset);
    CGFloat x = inset + _settings.x * (available.width - side - 2*inset);
    CGFloat y = inset + _settings.y * (available.height - side - 2*inset);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _root.bounds = (CGRect){CGPointZero, fixed};
    _root.contentsScale = _plane.contentsScale = _cat.contentsScale = scale;
    _plane.bounds = (CGRect){CGPointZero, available};
    _plane.position = CGPointMake(fixed.width/2., fixed.height/2.);
    _plane.affineTransform = CGAffineTransformMakeRotation(angle);
    _cat.bounds = CGRectMake(0, 0, side, side);
    _cat.position = CGPointMake(round(x * scale)/scale + side/2., round(y * scale)/scale + side/2.);
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    if (_animatedFPS != _settings.fps || _staticPose != reduce) {
        _animatedFPS = _settings.fps;
        _staticPose = reduce;
        PHAnimateCat(_cat, _animatedFPS, reduce);
    }
    [CATransaction commit];
}

- (PHReport)report {
    CGRect frame = _cat.frame;
    CGSize canvas = _plane.bounds.size;
    CAKeyframeAnimation *animation = (id)[_cat animationForKey:@"pet.frames"];
    return (PHReport){.contextID=self.contextID, .pid=getpid(), .settings=_settings,
        .left=frame.origin.x, .top=frame.origin.y, .width=frame.size.width, .height=frame.size.height,
        .canvasWidth=canvas.width, .canvasHeight=canvas.height,
        .frames=animation ? (uint32_t)animation.values.count : 1};
}

- (void)close {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_orientationObserver setHandler:nil];
    if ([_orientationObserver respondsToSelector:@selector(invalidate)]) [_orientationObserver invalidate];
    _orientationObserver = nil;
    if ([_host respondsToSelector:@selector(unregisterWindowWithContextID:)] && self.contextID) {
        [_host unregisterWindowWithContextID:self.contextID];
    }
    if ([_context respondsToSelector:@selector(setLayer:)]) _context.layer = nil;
    if ([_context respondsToSelector:@selector(invalidate)]) [_context invalidate];
    _context = nil;
    _host = nil;
    [CATransaction flush];
}
@end

static void HoldRunLoop(void *unused) { (void)unused; }

static dispatch_source_t WatchOwnExecutable(void) {
    int fd = open(NSBundle.mainBundle.executablePath.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
    if (fd < 0) return nil;
    dispatch_source_t watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd,
                  DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, dispatch_get_main_queue());
    if (!watch) { close(fd); return nil; }
    dispatch_source_set_event_handler(watch, ^{ CFRunLoopStop(CFRunLoopGetMain()); });
    dispatch_source_set_cancel_handler(watch, ^{ close(fd); });
    dispatch_resume(watch);
    return watch;
}

int PHRunHUD(void) {
    NSError *error = nil;
    // The listener must hold the instance lock even before a context is created.
    __attribute__((objc_precise_lifetime)) PHListener *listener = [[PHListener alloc] initWithError:&error];
    if (!listener) return error.code == EWOULDBLOCK ? 75 : 73;
    PHOverlay *overlay = [PHOverlay new];
    @try {
        if (![overlay open]) return 69;
        if (![listener listenWithHandler:^BOOL(PHOperation op, PHSettings s, PHReport *report) {
            if (op == PHApply) [overlay apply:s];
            *report = [overlay report];
            return op != PHApply || report->contextID != 0;
        } error:&error]) return 73;
        os_log(OS_LOG_DEFAULT, "PetHUD ready: context=%{public}u pid=%{public}d", overlay.contextID, getpid());
        dispatch_source_t watch = WatchOwnExecutable();
        CFRunLoopSourceContext hold = {.perform = HoldRunLoop};
        CFRunLoopSourceRef source = CFRunLoopSourceCreate(NULL, 0, &hold);
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
        CFRunLoopRun();
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
        CFRelease(source);
        if (watch) dispatch_source_cancel(watch);
    } @catch (NSException *exception) {
        os_log_error(OS_LOG_DEFAULT, "PetHUD could not host the context: %{public}@", exception.name);
        return 69;
    } @finally {
        [overlay close];
    }
    return 0;
}
