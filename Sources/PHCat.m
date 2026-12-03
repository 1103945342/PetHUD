// SPDX-License-Identifier: MIT
#import "PHCharacter.h"
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>

typedef NS_ENUM(unsigned, Ink) { Outline, Ginger, Stripe, Cream, Rose, Tear, Shadow };
static const uint8_t inks[][4] = {
    {60, 42, 48, 255},    {247, 172, 91, 255}, {185, 102, 60, 255},
    {255, 236, 196, 255}, {232, 136, 136, 255}, {120, 168, 210, 255},
    {48, 32, 45, 55}
};
static void PixelRect(CGContextRef ctx, Ink ink, int x, int y, int w, int h) {
    const uint8_t *c = inks[ink];
    CGContextSetRGBFillColor(ctx, c[0]/255., c[1]/255., c[2]/255., c[3]/255.);
    CGContextFillRect(ctx, CGRectMake(x, y, w, h));
}

static Ink InkForMark(char mark) {
    switch (mark) {
        case 'o': return Ginger;
        case 't': return Stripe;
        case 'r': return Rose;
        case 'c': return Cream;
        default: return Outline;
    }
}

static void DrawMask(CGContextRef ctx, const char * const rows[], int count, int x, int y) {
    for (int r = 0; r < count; r++) {
        for (int c = 0; rows[r][c]; c++) {
            if (rows[r][c] != '.') PixelRect(ctx, InkForMark(rows[r][c]), x + c, y + r, 1, 1);
        }
    }
}

// Upright ears for every calm pose, flattened ears when the cat is unhappy.
static const char * const headUpright[] = {
    ".##...........##.", ".#o#.........#o#.", ".#ro#.......#or#.",
    ".#rro#######orr#.", ".#oooootootoooo#.", "#ooooootootooooo#",
    "#ooooooooooooooo#", "#ooooooooooooooo#", "#oocccooooocccoo#",
    ".#ccccccocccccc#.", ".#ccccccccccccc#.", "..##ccccccccc##..",
    "....#########...."
};
static const char * const headDroop[] = {
    ".................", ".##...........##.", ".#oo#.......#oo#.",
    ".#ooo#######ooo#.", ".#oooootootoooo#.", "#ooooootootooooo#",
    "#ooooooooooooooo#", "#ooooooooooooooo#", "#oocccooooocccoo#",
    ".#ccccccocccccc#.", ".#ccccccccccccc#.", "..##ccccccccc##..",
    "....#########...."
};

typedef NS_ENUM(unsigned, EyeStyle) { EyeOpen, EyeBlink, EyeHappy, EyeSad, EyeClosed };

static void DrawEyes(CGContextRef ctx, EyeStyle style, int top, int dx, int dy) {
    int y = top + 7 + dy;
    for (int side = 0; side < 2; side++) {
        int x = (side ? 16 : 9) + dx;
        switch (style) {
            case EyeOpen:   PixelRect(ctx, Outline, x, y, 2, 2); break;
            case EyeBlink:  PixelRect(ctx, Outline, x, y + 1, 2, 1); break;
            case EyeSad:    PixelRect(ctx, Outline, x, y + 1, 2, 1); break;
            case EyeClosed: PixelRect(ctx, Outline, x, y + 1, 2, 1); break;
            case EyeHappy:
                PixelRect(ctx, Outline, x, y + 1, 1, 1);
                PixelRect(ctx, Outline, x + 1, y, 1, 1);
                PixelRect(ctx, Outline, x + 2, y + 1, 1, 1);
                break;
        }
    }
}

static void DrawMouth(CGContextRef ctx, PHMood mood, int top) {
    switch (mood) {
        case PHMoodHappy:
            PixelRect(ctx, Outline, 12, top + 10, 1, 1);
            PixelRect(ctx, Outline, 15, top + 10, 1, 1);
            PixelRect(ctx, Outline, 13, top + 11, 2, 1);
            PixelRect(ctx, Rose, 13, top + 10, 2, 1);
            break;
        case PHMoodSad:
            PixelRect(ctx, Outline, 13, top + 11, 2, 1);
            PixelRect(ctx, Outline, 12, top + 10, 1, 1);
            PixelRect(ctx, Outline, 15, top + 10, 1, 1);
            break;
        case PHMoodSleeping:
            PixelRect(ctx, Rose, 14, top + 10, 1, 1);
            break;
        default:
            PixelRect(ctx, Rose, 13, top + 9, 2, 1);
            PixelRect(ctx, Outline, 14, top + 10, 1, 1);
            break;
    }
}

static void DrawZ(CGContextRef ctx, int x, int y) {
    PixelRect(ctx, Outline, x, y, 3, 1);
    PixelRect(ctx, Outline, x + 1, y + 1, 1, 1);
    PixelRect(ctx, Outline, x, y + 2, 3, 1);
}

static void DrawStar(CGContextRef ctx, int x, int y) {
    PixelRect(ctx, Rose, x, y + 1, 1, 1);
    PixelRect(ctx, Rose, x + 1, y, 1, 3);
    PixelRect(ctx, Rose, x + 2, y + 1, 1, 1);
}

// One pose of one mood, drawn on a 32×32 grid.
static CGImageRef MakeFrame(PHMood mood, unsigned i) CF_RETURNS_RETAINED {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 32, 32, 8, 32*4, space,
                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return NULL;
    CGContextClearRect(ctx, CGRectMake(0, 0, 32, 32));
    CGContextTranslateCTM(ctx, 0, 32);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextSetShouldAntialias(ctx, false);

    int lift = 0, tailX = 25, tailY = 16, top = 7, eyeDX = 0, eyeDY = 0;
    EyeStyle eyes = EyeOpen;
    BOOL droop = NO;

    switch (mood) {
        case PHMoodIdle: {
            static const int up[] = {0,0,0,1,2,2,1,0};
            static const int tx[] = {25,26,27,28,28,27,26,25};
            static const int ty[] = {16,15,15,14,13,13,14,15};
            lift = up[i]; tailX = tx[i]; tailY = ty[i];
            if (i == 2) eyes = EyeBlink;
            if (i == 1 || i == 2) top = 8;
            break;
        }
        case PHMoodThinking: {
            static const int tx[] = {25,26,26,27,26,25};
            tailX = tx[i]; tailY = 16 - (int)(i % 3);
            eyeDX = 1;
            top = 7;
            break;
        }
        case PHMoodTyping:
            eyeDY = 1;
            top = 7;
            tailX = 26 + (int)(i % 2);
            tailY = 15;
            break;
        case PHMoodHappy: {
            static const int jump[] = {0,1,2,3,3,1};
            lift = jump[i];
            eyes = EyeHappy;
            top = 7;
            tailX = 26 + (int)(i % 2) * 2;
            tailY = 14 - (int)(i % 2);
            break;
        }
        case PHMoodSad:
            lift = 1; droop = YES; top = 8; eyes = EyeSad;
            tailX = 24; tailY = 21;
            break;
        case PHMoodSleeping: {
            static const int breath[] = {0,1,0,1,0,1};
            lift = 0; top = 7 + breath[i]; eyes = EyeClosed;
            tailX = 25; tailY = 20;
            break;
        }
        case PHMoodToolUse:
            eyeDX = 1; eyeDY = 1; top += i >= 3;
            tailY += i >= 3;
            break;
        case PHMoodWaitingTool:
            eyeDX = 1; eyes = i == 4 ? EyeBlink : EyeOpen;
            break;
        case PHMoodNeedsInput:
            top -= i == 3 || i == 4;
            break;
        case PHMoodRetrying:
            eyeDX = i >= 3; tailX += i % 3;
            break;
        case PHMoodCount:
            break;
    }

    PixelRect(ctx, Shadow, 7 + lift, 29, 17 - 2*lift, 1);
    CGContextTranslateCTM(ctx, 0, -lift);

    // Tail first so the body overlaps its root.
    PixelRect(ctx, Outline, 19, 23, 7, 4);
    PixelRect(ctx, Outline, 24, 19, 4, 7);
    PixelRect(ctx, Outline, MIN(25,tailX), tailY+2, abs(tailX-25)+4, 6);
    PixelRect(ctx, Outline, tailX, tailY, 3, 4);
    PixelRect(ctx, Ginger, 21, 24, 5, 2);
    PixelRect(ctx, Ginger, 25, 20, 2, 5);
    PixelRect(ctx, Ginger, MIN(26,tailX+1), tailY+3, abs(tailX-25)+1, 5);
    PixelRect(ctx, Cream, tailX+1, tailY+1, 1, 3);

    PixelRect(ctx, Outline, 7, 18, 15, 9);
    PixelRect(ctx, Outline, 8, 25, 14, 3);
    PixelRect(ctx, Ginger, 8, 18, 13, 8);
    PixelRect(ctx, Stripe, 8, 21, 3, 1);
    PixelRect(ctx, Stripe, 8, 23, 2, 1);
    PixelRect(ctx, Cream, 13, 20, 6, 5);
    PixelRect(ctx, Cream, 14, 25, 4, 1);

    if (mood == PHMoodTyping) {
        // Both paws hover over a small keyboard and take turns tapping.
        int leftY = (i % 2 == 0) ? 26 : 27;
        int rightY = (i % 2 == 0) ? 27 : 26;
        PixelRect(ctx, Outline, 8, leftY, 6, 2);
        PixelRect(ctx, Outline, 17, rightY, 6, 2);
        PixelRect(ctx, Cream, 9, leftY, 4, 1);
        PixelRect(ctx, Cream, 18, rightY, 4, 1);
        for (int k = 0; k < 7; k++) {
            PixelRect(ctx, Tear, 5 + k*4, 30, 3, 1);
            PixelRect(ctx, Tear, 6 + k*4, 31, 2, 1);
        }
    } else {
        PixelRect(ctx, Outline, 7, 26, 6, 3);
        PixelRect(ctx, Outline, 16, 26, 6, 3);
        PixelRect(ctx, Cream, 8, 27, 4, 1);
        PixelRect(ctx, Cream, 17, 27, 4, 1);
    }

    DrawMask(ctx, droop ? headDroop : headUpright, 13, 5, top);
    DrawEyes(ctx, eyes, top, eyeDX, eyeDY);
    DrawMouth(ctx, mood, top);

    if (mood != PHMoodSad) {
        PixelRect(ctx, Outline, 3, top+9, 4, 1);
        PixelRect(ctx, Outline, 20, top+9, 4, 1);
    }

    if (mood == PHMoodToolUse) {
        int y = 16 + (i >= 3);
        PHDrawWorkCue(ctx, mood, i, 19, y);
        PixelRect(ctx, Outline, 16, y+7, 6, 3);
        PixelRect(ctx, Cream, 17, y+7, 4, 2);
    } else {
        PHDrawWorkCue(ctx, mood, i, 22, 1);
    }
    switch (mood) {
        case PHMoodThinking: {
            int count = 1 + (int)(i / 2);            // one thought grows to three
            for (int k = 0; k < count; k++) {
                PixelRect(ctx, Cream, 23 + k, 8 - k*3, 2, 2);
                PixelRect(ctx, Outline, 23 + k, 9 - k*3, 1, 1);
            }
            // Paw resting under the chin while it thinks.
            PixelRect(ctx, Outline, 12, top + 12, 5, 2);
            PixelRect(ctx, Cream, 13, top + 12, 3, 1);
            break;
        }
        case PHMoodHappy:
            if (i >= 2) DrawStar(ctx, 25, 2);
            if (i >= 4) DrawStar(ctx, 21, 0);
            break;
        case PHMoodSad: {
            int tearY = top + 9 + (int)i;
            if (tearY < 30) {
                PixelRect(ctx, Tear, 8, tearY, 1, 2);
                if (i > 2) PixelRect(ctx, Tear, 17, top + 9 + (int)(i - 2), 1, 2);
            }
            break;
        }
        case PHMoodSleeping: {
            int rise = (int)i;
            DrawZ(ctx, 24, 7 - rise);
            if (i > 1) DrawZ(ctx, 22, 3 - rise/2);
            break;
        }
        default:
            break;
    }

    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// Half a head peeking in from the edge at the same scale as the full cat. The
// outer half stays off screen and nothing else is drawn.
static CGImageRef MakePeekFrame(PHMood mood, unsigned i, BOOL left) CF_RETURNS_RETAINED {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 32, 32, 8, 32*4, space,
                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return NULL;
    CGContextClearRect(ctx, CGRectMake(0, 0, 32, 32));
    CGContextTranslateCTM(ctx, 0, 32);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextSetShouldAntialias(ctx, false);
    if (!left) {
        CGContextTranslateCTM(ctx, 32, 0);
        CGContextScaleCTM(ctx, -1, 1);
    }

    int top = 5, eyeDX = 0, eyeDY = 0;
    EyeStyle eyes = EyeOpen;
    switch (mood) {
        case PHMoodIdle:     if (i % 8 == 2) eyes = EyeBlink; break;
        case PHMoodThinking: eyeDX = 1; break;
        case PHMoodTyping:   eyeDY = 1; break;
        case PHMoodHappy:    eyes = EyeHappy; break;
        case PHMoodSad:      eyes = EyeSad; top = 6; break;
        case PHMoodSleeping: eyes = EyeClosed; break;
        case PHMoodToolUse: eyeDY = i >= 3; break;
        case PHMoodWaitingTool: eyes = i == 4 ? EyeBlink : EyeOpen; break;
        case PHMoodNeedsInput: eyeDY = (i == 3 || i == 4) ? -1 : 0; break;
        case PHMoodRetrying: eyeDX = i >= 3; break;
        default: break;
    }

    // Keep the tucked face on the full cat's pixel grid.
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, -12, 3);
    DrawMask(ctx, mood == PHMoodSad ? headDroop : headUpright, 13, 5, top);
    PHDrawPeekWorkMark(ctx, mood, i, 14, top+3);
    DrawEyes(ctx, eyes, top, eyeDX, eyeDY);
    DrawMouth(ctx, mood, top);
    if (mood != PHMoodSad) {
        PixelRect(ctx, Outline, 3, top+9, 4, 1);
        PixelRect(ctx, Outline, 20, top+9, 4, 1);
    }
    switch (mood) {
        case PHMoodThinking: {
            int count = 1 + (int)(i / 2);
            for (int k = 0; k < count; k++) {
                PixelRect(ctx, Cream, 23 + k, 8 - k*3, 2, 2);
                PixelRect(ctx, Outline, 23 + k, 9 - k*3, 1, 1);
            }
            break;
        }
        case PHMoodHappy:
            if (i >= 2) DrawStar(ctx, 21, 0);
            break;
        case PHMoodSad:
            if (top + 9 + (int)i < 30) PixelRect(ctx, Tear, 17, top + 9 + (int)i, 1, 2);
            break;
        case PHMoodSleeping:
            DrawZ(ctx, 20, 5 - (int)(i % 4));
            break;
        default:
            break;
    }
    CGContextRestoreGState(ctx);

    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

NSArray *PHPeekFrames(PHMood mood, BOOL leftSide) {
    static NSArray *cache[PHMoodCount][2];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSInteger m = 0; m < PHMoodCount; m++) {
            for (NSInteger side = 0; side < 2; side++) {
                NSMutableArray *poses = [NSMutableArray array];
                for (unsigned i = 0; i < 6; i++) {
                    CGImageRef image = MakePeekFrame((PHMood)m, i, side == 0);
                    if (image) [poses addObject:CFBridgingRelease(image)];
                }
                cache[m][side] = poses.copy;
            }
        }
    });
    if (mood < 0 || mood >= PHMoodCount) mood = PHMoodIdle;
    return cache[mood][leftSide ? 0 : 1];
}

void PHAnimatePeek(CALayer *cat, PHMood mood, double fps, BOOL reduceMotion, BOOL leftSide) {
    PHAnimateCharacter(cat, PHCharacterCat, mood, fps, reduceMotion,
                       leftSide ? PHCharacterLeft : PHCharacterRight);
}

NSUInteger PHFrameCountForMood(PHMood mood) {
    switch (mood) {
        case PHMoodIdle: return 8;
        case PHMoodThinking: return 6;
        case PHMoodTyping: return 4;
        case PHMoodHappy: return 6;
        case PHMoodSad: return 6;
        case PHMoodSleeping: case PHMoodToolUse: case PHMoodWaitingTool:
        case PHMoodNeedsInput: case PHMoodRetrying: return 6;
        default: return 1;
    }
}

NSArray *PHFramesForMood(PHMood mood) {
    static NSArray *cache[PHMoodCount];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSInteger m = 0; m < PHMoodCount; m++) {
            NSMutableArray *poses = [NSMutableArray array];
            for (NSUInteger i = 0; i < PHFrameCountForMood((PHMood)m); i++) {
                CGImageRef image = MakeFrame((PHMood)m, (unsigned)i);
                if (image) [poses addObject:CFBridgingRelease(image)];
            }
            cache[m] = poses.copy;
        }
    });
    if (mood < 0 || mood >= PHMoodCount) mood = PHMoodIdle;
    return cache[mood];
}

// One table drives the command vocabulary, the displayed status and the manual menu.
static const struct {
    const char *key;
    NSString * __unsafe_unretained moodTitle;
    NSString * __unsafe_unretained stateTitle;
} stateNames[PHMoodCount] = {
    [PHMoodIdle]        = {"idle", @"待机", @"空闲"},
    [PHMoodThinking]    = {"thinking", @"思考中", @"思考中"},
    [PHMoodTyping]      = {"responding", @"敲键盘", @"正在回复"},
    [PHMoodHappy]       = {"completed", @"高兴", @"已完成"},
    [PHMoodSad]         = {"failed", @"难过", @"任务失败"},
    [PHMoodSleeping]    = {"sleeping", @"睡觉", @"休眠"},
    [PHMoodToolUse]     = {"tool_use", @"使用工具", @"使用工具"},
    [PHMoodWaitingTool] = {"waiting_tool", @"等待工具返回", @"等待工具返回"},
    [PHMoodNeedsInput]  = {"needs_input", @"等你回应", @"等你回应"},
    [PHMoodRetrying]    = {"retrying", @"正在重试", @"正在重试"}
};

NSString *PHMoodName(PHMood mood) {
    return stateNames[mood >= 0 && mood < PHMoodCount ? mood : PHMoodIdle].moodTitle;
}

NSString *PHAgentStateTitle(PHMood mood) {
    return mood >= 0 && mood < PHMoodCount ? stateNames[mood].stateTitle : @"手动";
}

const char *PHAgentStateKey(PHMood mood) {
    return mood >= 0 && mood < PHMoodCount ? stateNames[mood].key : NULL;
}

PHMood PHMoodForAgentState(const char *key) {
    if (key) {
        for (PHMood mood = PHMoodIdle; mood < PHMoodCount; mood++) {
            if (strcmp(key, stateNames[mood].key) == 0) return mood;
        }
    }
    return PHMoodCount;
}

CALayer *PHNewCatLayer(void) {
    CALayer *cat = [CALayer layer];
    cat.opaque = NO;
    cat.contents = PHFramesForMood(PHMoodIdle).firstObject;
    cat.minificationFilter = kCAFilterNearest;
    cat.magnificationFilter = kCAFilterNearest;
    cat.contentsGravity = kCAGravityResizeAspect;
    return cat;
}

void PHAnimateCharacter(CALayer *layer, PHCharacter character, PHMood mood, double fps,
                        BOOL reduceMotion, PHCharacterEdge edge) {
    if (!layer) return;
    NSArray *frames = PHDisplayFrames(character, mood, edge, PHSpritePixelSide(layer), reduceMotion);
    if (!frames.count) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer removeAnimationForKey:@"pet.frames"];
    layer.contents = frames.firstObject;
    layer.opacity = edge == PHCharacterFree ? 1.0f : 0.8f;
    if (!reduceMotion && frames.count > 1) {
        double rate = fps;
        if (mood == PHMoodTyping && edge == PHCharacterFree) rate *= 1.5;
        else if (mood == PHMoodSleeping) rate *= 0.55;
        else if (mood == PHMoodWaitingTool || mood == PHMoodNeedsInput) rate *= 0.5;
        else if (mood == PHMoodThinking) rate *= 0.8;
        CAKeyframeAnimation *cycle = [CAKeyframeAnimation animationWithKeyPath:@"contents"];
        cycle.values = frames;
        cycle.calculationMode = kCAAnimationDiscrete;
        cycle.duration = frames.count / fmax(2., rate);
        cycle.repeatCount = HUGE_VALF;
        [layer addAnimation:cycle forKey:@"pet.frames"];
    }
    [CATransaction commit];
}

void PHAnimateCat(CALayer *layer, PHMood mood, double fps, BOOL reduceMotion) {
    PHAnimateCharacter(layer, PHCharacterCat, mood, fps, reduceMotion, PHCharacterFree);
}