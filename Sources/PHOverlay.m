// SPDX-License-Identifier: MIT
#import "PHCharacter.h"
#import <notify.h>
#import "PHPetWindow.h"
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

// AccessibilityUtilities turns a raw HID event into a touch description.
@protocol PHAXEvent <NSObject>
+ (instancetype)representationWithHIDEvent:(void *)event hidStreamIdentifier:(NSString *)stream;
- (CGPoint)location;
- (BOOL)isTouchDown;
- (BOOL)isMove;
- (BOOL)isLift;
- (BOOL)isCancel;
@end

// The helper never becomes active, so UIKit delivers no touches to its window.
// These arrive from the system's own touch stream instead.
@class PHOverlay;
static PHOverlay *activeOverlay;
static void (*registerTouchCallback)(void (*)(void *, void *, void *, void *));
static void PHTouchEventCallback(void *target, void *refcon, void *service, void *event);

static NSString *CAOption(const char *name) {
    CFStringRef const *address = dlsym(RTLD_DEFAULT, name);
    return address ? (__bridge NSString *)*address : nil;
}

typedef struct {
    CGSize fixed, canvas;
    CGRect pet;
    CGFloat angle, scale;
    CGAffineTransform toFixed;
} PHGeometry;
static const CGFloat edgeInset = 4;

static PHGeometry PetGeometry(PHSettings s, UIInterfaceOrientation orientation) {
    UIScreen *screen = UIScreen.mainScreen;
    PHGeometry g = {.fixed = screen.fixedCoordinateSpace.bounds.size, .scale = screen.scale};
    if (g.fixed.width <= 0 || g.fixed.height <= 0 || g.scale <= 0) return g;
    g.canvas = UIInterfaceOrientationIsLandscape(orientation) ? CGSizeMake(g.fixed.height, g.fixed.width) : g.fixed;
    switch (orientation) {
        case UIInterfaceOrientationLandscapeLeft: g.angle = -M_PI_2; break;
        case UIInterfaceOrientationLandscapeRight: g.angle = M_PI_2; break;
        case UIInterfaceOrientationPortraitUpsideDown: g.angle = M_PI; break;
        default: break;
    }
    CGFloat side = MIN(s.size, MIN(g.canvas.width, g.canvas.height) - 2*edgeInset);
    if (side <= 0) return g;
    CGFloat x = edgeInset + s.x * (g.canvas.width - side - 2*edgeInset);
    if (s.edge > 0.5) x = (s.edge < 1.5) ? 0 : MAX(0, g.canvas.width - side);
    CGFloat y = edgeInset + s.y * (g.canvas.height - side - 2*edgeInset);
    g.pet = CGRectMake(round(x*g.scale)/g.scale, round(y*g.scale)/g.scale, side, side);
    CGAffineTransform t = CGAffineTransformMakeTranslation(g.fixed.width/2, g.fixed.height/2);
    t = CGAffineTransformRotate(t, g.angle);
    g.toFixed = CGAffineTransformTranslate(t, -g.canvas.width/2, -g.canvas.height/2);
    return g;
}

@interface PHOverlay : NSObject
@property (readonly) unsigned contextID;
- (BOOL)openInteractive:(BOOL)interactive;
- (void)handleHIDEvent:(void *)event;
- (BOOL)handle:(PHOperation)op settings:(PHSettings)settings fields:(PHFields)fields report:(PHReport *)report;
- (void)close;
@end

@implementation PHOverlay {
    id<PHDrawingContext> _context;
    id<PHWindowHost> _host;
    id<PHOrientationSource> _orientationObserver;
    PHPetWindow *_petWindow;
    CALayer *_root, *_plane, *_cat;
    UIInterfaceOrientation _orientation;
    PHSettings _settings;
    PHGeometry _geometry;
    unsigned _registeredID;
    uint32_t _drops;
    CGPoint _dragOrigin;
    BOOL _dragging, _staticPose, _closed;
    BOOL _touchActive, _touchMoved;
    CGPoint _touchStart;
    NSTimeInterval _touchBegan;
    PHMood _animatedMood;
    uint32_t _agentState;  // in-memory override, reset with the helper
    PHCharacter _character, _animatedCharacter;
    int _appearanceToken;
    BOOL _observingAppearance;
    BOOL _peeking, _peekLeft;
    double _animatedFPS;
    size_t _animatedPixels;
}

- (unsigned)contextID {
    if (_petWindow) return _petWindow.contextID;
    if ([_context respondsToSelector:@selector(valid)] && ![_context valid]) return 0;
    return _context.contextId;
}

- (BOOL)makePassiveCanvas {
    Class<PHDrawingContext> cls = (Class)NSClassFromString(@"CAContext");
    NSString *ignoreHit = CAOption("kCAContextIgnoresHitTest");
    NSString *displayable = CAOption("kCAContextDisplayable");
    if (!ignoreHit || !displayable || ![cls respondsToSelector:@selector(remoteContextWithOptions:)]) return NO;
    _context = [cls remoteContextWithOptions:@{ignoreHit:@YES, displayable:@NO}];
    if (![_context respondsToSelector:@selector(setLayer:)] || ![_context respondsToSelector:@selector(contextId)]) return NO;
    _root = [CALayer layer];
    _root.anchorPoint = CGPointZero;
    _root.position = CGPointZero;
    _root.masksToBounds = YES;
    _plane = [CALayer layer];
    _cat = PHNewCatLayer();
    [_root addSublayer:_plane];
    [_plane addSublayer:_cat];
    _context.layer = _root;
    return _cat.contents != nil;
}

- (BOOL)openInteractive:(BOOL)interactive {
    if (interactive && ![PHPetWindow prepareApplication]) return NO;
    _orientation = UIInterfaceOrientationPortrait;
    _settings = PHLoadSettings();
    // Register before the initial read so a selection made during startup is not lost.
    __weak PHOverlay *appearanceOwner = self;
    _observingAppearance = notify_register_dispatch(PHAppearanceChanged, &_appearanceToken,
        dispatch_get_main_queue(), ^(int token) {
            (void)token;
            PHOverlay *overlay = appearanceOwner;
            if (!overlay || overlay->_closed) return;
            PHCharacter selected = PHLoadCharacter();
            if (selected == overlay->_character) return;
            overlay->_character = selected;
            if (![overlay layoutPet]) CFRunLoopStop(CFRunLoopGetMain());
        }) == NOTIFY_STATUS_OK;
    _character = PHLoadCharacter();
    dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY | RTLD_LOCAL);
    Class cls = NSClassFromString(@"SBSAccessibilityWindowHostingController");
    if (![cls instancesRespondToSelector:@selector(registerWindowWithContextID:atLevel:)]) return NO;
    _host = [[cls alloc] init];
    if (!_host) return NO;
    if (interactive) {
        PHGeometry g = PetGeometry(_settings, _orientation);
        if (CGRectIsEmpty(g.pet)) return NO;
        _petWindow = [[PHPetWindow alloc] initWithFrame:g.pet];
        if (!_petWindow) return NO;
        _cat = _petWindow.cat;
        if (!_cat.contents) return NO;
        __weak PHOverlay *weakSelf = self;
        _petWindow.move = ^(CGPoint center, UIGestureRecognizerState phase) {
            [weakSelf moveToFixedCenter:center phase:phase];
        };
    } else if (![self makePassiveCanvas]) return NO;
    if (![self layoutPet]) return NO;
    dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY | RTLD_LOCAL);
    Class orientationClass = NSClassFromString(@"FBSOrientationObserver");
    if ([orientationClass instancesRespondToSelector:@selector(setHandler:)]) {
        _orientationObserver = [[orientationClass alloc] init];
        __weak PHOverlay *weakSelf = self;
        [_orientationObserver setHandler:^(id<PHOrientationUpdate> update) {
            if (![update respondsToSelector:@selector(orientation)]) return;
            NSInteger value = update.orientation;
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf useOrientation:value]; });
        }];
        if ([_orientationObserver respondsToSelector:@selector(activeInterfaceOrientation)]) [self useOrientation:_orientationObserver.activeInterfaceOrientation];
    }
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(screenChanged:) name:UIScreenModeDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(screenChanged:) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    if (_petWindow) [self installTouchMonitor];
    return self.contextID != 0;
}

// Touches come from the system touch stream; only points inside the cat are ours.
- (void)installTouchMonitor {
    if (!registerTouchCallback) {
        void *board = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LOCAL | RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/AccessibilityUtilities.framework/AccessibilityUtilities", RTLD_LOCAL | RTLD_LAZY);
        registerTouchCallback = board ? dlsym(board, "BKSHIDEventRegisterEventCallback") : NULL;
        if (!registerTouchCallback) return;
        registerTouchCallback(PHTouchEventCallback);
    }
    activeOverlay = self;
}

- (void)handleHIDEvent:(void *)event {
    Class<PHAXEvent> repClass = (Class)NSClassFromString(@"AXEventRepresentation");
    if (!repClass || !event) return;
    id<PHAXEvent> rep = [repClass representationWithHIDEvent:event hidStreamIdentifier:@"UIApplicationEvents"];
    if (!rep) return;
    CGPoint location = [rep location];
    BOOL down = [rep isTouchDown], move = [rep isMove];
    BOOL up = [rep isLift] || [rep isCancel];
    if (!down && !move && !up) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self handleTouchAt:location down:down move:move up:up];
    });
}

- (void)handleTouchAt:(CGPoint)point down:(BOOL)down move:(BOOL)move up:(BOOL)up {
    if (_closed || !_petWindow) return;
    if (down) {
        if (!CGRectContainsPoint(_geometry.pet, point)) return;
        _touchActive = YES;
        _touchMoved = NO;
        _touchStart = point;
        _touchBegan = CFAbsoluteTimeGetCurrent();
        [self moveToFixedCenter:point phase:UIGestureRecognizerStateBegan];
        return;
    }
    if (!_touchActive) return;
    if (move) {
        if (hypot(point.x - _touchStart.x, point.y - _touchStart.y) > 6) _touchMoved = YES;
        [self moveToFixedCenter:point phase:UIGestureRecognizerStateChanged];
        return;
    }
    if (!up) return;
    _touchActive = NO;
    if (_touchMoved) {
        [self moveToFixedCenter:point phase:UIGestureRecognizerStateEnded];
    } else if (_settings.edge != 0) {
        // Tapping the peeking cat pops it back onto the screen.
        _dragging = NO;
        _settings.edge = 0;
        PHSaveFields(_settings, PHEdge);
        if (![self layoutPet]) CFRunLoopStop(CFRunLoopGetMain());
        [_petWindow celebrate];
    } else {
        // A tap does not move the cat: restore it and greet instead.
        _dragging = NO;
        _settings.x = _dragOrigin.x;
        _settings.y = _dragOrigin.y;
        if (![self layoutPet]) CFRunLoopStop(CFRunLoopGetMain());
        [_petWindow celebrate];
    }
}

- (BOOL)layoutPet {
    if (_closed) return NO;
    PHGeometry g = PetGeometry(_settings, _orientation);
    if (CGRectIsEmpty(g.pet)) return NO;
    _geometry = g;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    BOOL placed = YES;
    if (_petWindow) {
        placed = [_petWindow placeInFrame:CGRectApplyAffineTransform(g.pet, g.toFixed) rotation:g.angle];
    } else {
        _root.bounds = (CGRect){CGPointZero,g.fixed};
        _root.contentsScale = _plane.contentsScale = _cat.contentsScale = g.scale;
        _plane.bounds = (CGRect){CGPointZero,g.canvas};
        _plane.position = CGPointMake(g.fixed.width/2, g.fixed.height/2);
        _plane.affineTransform = CGAffineTransformMakeRotation(g.angle);
        _cat.frame = g.pet;
    }
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    PHMood mood = _agentState ? (PHMood)(_agentState - 1) : (PHMood)(NSInteger)_settings.action;
    BOOL peek = _settings.edge > 0.5;
    BOOL peekLeft = _settings.edge < 1.5;
    size_t pixels = PHSpritePixelSide(_cat);
    if (_animatedFPS != _settings.fps || _staticPose != reduce || _animatedMood != mood ||
        _animatedCharacter != _character || _peeking != peek || _peekLeft != peekLeft || _animatedPixels != pixels) {
        _animatedPixels = pixels;
        _animatedFPS = _settings.fps;
        _staticPose = reduce;
        _animatedMood = mood;
        _animatedCharacter = _character;
        _peeking = peek;
        _peekLeft = peekLeft;
        PHCharacterEdge edge = peek ? (peekLeft ? PHCharacterLeft : PHCharacterRight) : PHCharacterFree;
        PHAnimateCharacter(_cat, _character, mood, _animatedFPS, reduce, edge);
    }
    [CATransaction commit];
    unsigned currentID = self.contextID;
    if (!placed || !currentID) return NO;
    if (_registeredID != currentID) {
        [CATransaction flush];
        if (_registeredID && [_host respondsToSelector:@selector(unregisterWindowWithContextID:)]) [_host unregisterWindowWithContextID:_registeredID];
        [_host registerWindowWithContextID:currentID atLevel:UIWindowLevelStatusBar-1.0];
        _registeredID = currentID;
    }
    return YES;
}

- (void)moveToFixedCenter:(CGPoint)fixedCenter phase:(UIGestureRecognizerState)phase {
    if (_closed) return;
    if (phase == UIGestureRecognizerStateBegan) {
        _dragOrigin = CGPointMake(_settings.x, _settings.y);
        _dragging = YES;
        if (_settings.edge != 0) _settings.edge = 0;   // dragging pulls it back out
    }
    if (!_dragging) return;
    if (phase == UIGestureRecognizerStateCancelled || phase == UIGestureRecognizerStateFailed) {
        _settings.x = _dragOrigin.x;
        _settings.y = _dragOrigin.y;
        _dragging = NO;
    } else {
        CGPoint p = CGPointApplyAffineTransform(fixedCenter, CGAffineTransformInvert(_geometry.toFixed));
        CGFloat side = _geometry.pet.size.width;
        CGFloat dx = _geometry.canvas.width - side - 2*edgeInset;
        CGFloat dy = _geometry.canvas.height - side - 2*edgeInset;
        if (dx > 0) _settings.x = (p.x-side/2-edgeInset)/dx;
        if (dy > 0) _settings.y = (p.y-side/2-edgeInset)/dy;
        _settings = PHSanitize(_settings);
        if (phase == UIGestureRecognizerStateEnded) {
            _dragging = NO;
            // Released close to a side: tuck the cat onto that edge.
            if (p.x < side * 0.5) _settings.edge = 1;
            else if (p.x > _geometry.canvas.width - side * 0.5) _settings.edge = 2;
            else _settings.edge = 0;
            ++_drops;
            PHSaveFields(_settings, PHPosition | PHEdge);
        }
    }
    if (![self layoutPet]) CFRunLoopStop(CFRunLoopGetMain());
}

- (void)useOrientation:(NSInteger)value {
    UIInterfaceOrientation orientation = (UIInterfaceOrientation)value;
    if (_closed || orientation == _orientation || !(UIInterfaceOrientationIsPortrait(orientation) || UIInterfaceOrientationIsLandscape(orientation))) return;
    if (_dragging) [_petWindow cancelDrag];
    _orientation = orientation;
    if (![self layoutPet]) CFRunLoopStop(CFRunLoopGetMain());
}

- (void)screenChanged:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{ if (!self->_closed && ![self layoutPet]) CFRunLoopStop(CFRunLoopGetMain()); });
}

- (BOOL)handle:(PHOperation)op settings:(PHSettings)settings fields:(PHFields)fields report:(PHReport *)out {
    if (op == PHApply) {
        if (_dragging && (fields & (PHSize|PHPosition))) [_petWindow cancelDrag];
        _settings = PHMergeFields(_settings, settings, fields);
        if (![self layoutPet]) return NO;
    } else if (op == PHSetAgentState || op == PHClearAgentState) {
        uint32_t next = op == PHClearAgentState ? 0 : 1 + (uint32_t)settings.action;
        if (next != _agentState) {
            uint32_t previous = _agentState;
            _agentState = next;
            if (![self layoutPet]) { _agentState = previous; return NO; }
        }
    }
    CGRect frame = _geometry.pet;
    CAKeyframeAnimation *animation = (id)[_cat animationForKey:@"pet.frames"];
    *out = (PHReport){.contextID=self.contextID, .pid=getpid(), .settings=_settings,
        .left=frame.origin.x, .top=frame.origin.y, .width=frame.size.width, .height=frame.size.height,
        .canvasWidth=_geometry.canvas.width, .canvasHeight=_geometry.canvas.height,
        .frames=animation ? (uint32_t)animation.values.count : 1,
        .interactive=_petWindow != nil, .taps=(uint32_t)_petWindow.tapCount, .drags=_drops, .dragging=_dragging,
        .agentState=_agentState};
    return YES;
}

- (void)close {
    _closed = YES;
    if (_observingAppearance) {
        notify_cancel(_appearanceToken);
        _observingAppearance = NO;
    }
    if (activeOverlay == self) activeOverlay = nil;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_orientationObserver setHandler:nil];
    if ([_orientationObserver respondsToSelector:@selector(invalidate)]) [_orientationObserver invalidate];
    _orientationObserver = nil;
    if (_registeredID && [_host respondsToSelector:@selector(unregisterWindowWithContextID:)]) [_host unregisterWindowWithContextID:_registeredID];
    _registeredID = 0;
    [_petWindow close];
    _petWindow = nil;
    if ([_context respondsToSelector:@selector(setLayer:)]) _context.layer = nil;
    if ([_context respondsToSelector:@selector(invalidate)]) [_context invalidate];
    _context = nil;
    _host = nil;
    [CATransaction flush];
}
@end

static void HoldRunLoop(void *unused) { (void)unused; }

static void PHTouchEventCallback(void *target, void *refcon, void *service, void *event) {
    (void)target; (void)refcon; (void)service;
    PHOverlay *overlay = activeOverlay;
    if (!overlay) return;
    [overlay handleHIDEvent:event];
}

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

int PHRunHUD(BOOL interactive) {
    NSError *error = nil;
    __attribute__((objc_precise_lifetime)) PHListener *listener = [[PHListener alloc] initWithError:&error];
    if (!listener) return error.code == EWOULDBLOCK ? 75 : 73;
    PHOverlay *overlay = [PHOverlay new];
    @try {
        if (![overlay openInteractive:interactive]) return interactive ? 68 : 69;
        if (![listener listenWithHandler:^BOOL(PHOperation op, PHSettings s, PHFields fields, PHReport *out) {
            return [overlay handle:op settings:s fields:fields report:out];
        } error:&error]) return 73;
        os_log(OS_LOG_DEFAULT, "PetHUD ready: context=%{public}u interactive=%d", overlay.contextID, interactive);
        dispatch_source_t watch = WatchOwnExecutable();
        CFRunLoopSourceContext hold = {.perform=HoldRunLoop};
        CFRunLoopSourceRef source = CFRunLoopSourceCreate(NULL, 0, &hold);
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
        CFRunLoopRun();
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
        CFRelease(source);
        if (watch) dispatch_source_cancel(watch);
    } @catch (NSException *exception) {
        os_log_error(OS_LOG_DEFAULT, "PetHUD window error: %{public}@ %{public}@", exception.name, exception.reason);
        return interactive ? 68 : 69;
    } @finally { [overlay close]; }
    return 0;
}
