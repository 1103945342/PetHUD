// SPDX-License-Identifier: MIT
#import "PHCat.h"
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>

typedef NS_ENUM(unsigned, Ink) { Outline, Ginger, Stripe, Cream, Rose, Shadow };
static const uint8_t inks[][4] = {
    {60, 42, 48, 255}, {247, 172, 91, 255}, {185, 102, 60, 255},
    {255, 236, 196, 255}, {232, 136, 136, 255}, {48, 32, 45, 55}
};
static void PixelRect(CGContextRef ctx, Ink ink, int x, int y, int w, int h) {
    const uint8_t *c = inks[ink];
    CGContextSetRGBFillColor(ctx, c[0]/255., c[1]/255., c[2]/255., c[3]/255.);
    CGContextFillRect(ctx, CGRectMake(x, y, w, h));
}

// The face and bib share a silhouette. Marks move with the head, while
// the curled tail and paws use their own offsets through the eight poses.
static CGImageRef MakePose(unsigned frame) CF_RETURNS_RETAINED {
    static const int lift[] = {0,0,0,1,2,2,1,0};
    static const int tipX[] = {25,26,27,28,28,27,26,25};
    static const int tipY[] = {16,15,15,14,13,13,14,15};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 32, 32, 8, 32*4, space,
                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return NULL;
    CGContextClearRect(ctx, CGRectMake(0, 0, 32, 32));
    CGContextTranslateCTM(ctx, 0, 32);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextSetShouldAntialias(ctx, false);
    PixelRect(ctx, Shadow, 7+lift[frame], 29, 17-2*lift[frame], 1);
    CGContextTranslateCTM(ctx, 0, -lift[frame]);

    int x = tipX[frame], y = tipY[frame];
    PixelRect(ctx, Outline, 19, 23, 7, 4);
    PixelRect(ctx, Outline, 24, 19, 4, 7);
    PixelRect(ctx, Outline, MIN(25,x), y+2, abs(x-25)+4, 6);
    PixelRect(ctx, Outline, x, y, 3, 4);
    PixelRect(ctx, Ginger, 21, 24, 5, 2);
    PixelRect(ctx, Ginger, 25, 20, 2, 5);
    PixelRect(ctx, Ginger, MIN(26,x+1), y+3, abs(x-25)+1, 5);
    PixelRect(ctx, Cream, x+1, y+1, 1, 3);

    PixelRect(ctx, Outline, 7, 18, 15, 9);
    PixelRect(ctx, Outline, 8, 25, 14, 3);
    PixelRect(ctx, Ginger, 8, 18, 13, 8);
    PixelRect(ctx, Stripe, 8, 21, 3, 1);
    PixelRect(ctx, Stripe, 8, 23, 2, 1);
    PixelRect(ctx, Cream, 13, 20, 6, 5);
    PixelRect(ctx, Cream, 14, 25, 4, 1);
    PixelRect(ctx, Outline, 7, 26, 6, 3);
    PixelRect(ctx, Outline, 16, 26, 6, 3);
    PixelRect(ctx, Cream, 8, 27, 4, 1);
    PixelRect(ctx, Cream, 17, 27, 4, 1);

    static const char * const head[] = {
        ".##...........##.", ".#o#.........#o#.", ".#ro#.......#or#.",
        ".#rro#######orr#.", ".#oooootootoooo#.", "#ooooootootooooo#",
        "#ooooooooooooooo#", "#ooooooooooooooo#", "#oocccooooocccoo#",
        ".#ccccccocccccc#.", ".#ccccccccccccc#.", "..##ccccccccc##..",
        "....#########...."
    };
    int top = frame == 1 || frame == 2 ? 8 : 7;
    for (unsigned row = 0; row < sizeof(head)/sizeof(head[0]); row++) {
        for (int col = 0; head[row][col]; col++) {
            const char mark = head[row][col];
            if (mark == '.') continue;
            Ink ink = Outline;
            switch (mark) {
                case 'o': ink = Ginger; break;
                case 't': ink = Stripe; break;
                case 'r': ink = Rose; break;
                case 'c': ink = Cream; break;
            }
            PixelRect(ctx, ink, 5+col, top+(int)row, 1, 1);
        }
    }
    int eyeHeight = frame == 2 ? 1 : 2;
    PixelRect(ctx, Outline, 9, top+7, 2, eyeHeight);
    PixelRect(ctx, Outline, 16, top+7, 2, eyeHeight);
    PixelRect(ctx, Rose, 13, top+9, 2, 1);
    PixelRect(ctx, Outline, 14, top+10, 1, 1);
    PixelRect(ctx, Outline, 3, top+9, 4, 1);
    PixelRect(ctx, Outline, 20, top+9, 4, 1);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

static NSArray *CatFrames(void) {
    static NSArray *frames;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *poses = [NSMutableArray arrayWithCapacity:8];
        for (unsigned i = 0; i < 8; ++i) {
            CGImageRef image = MakePose(i);
            if (image) [poses addObject:CFBridgingRelease(image)];
        }
        frames = poses.copy;
    });
    return frames;
}

CALayer *PHNewCatLayer(void) {
    CALayer *cat = [CALayer layer];
    cat.opaque = NO;
    cat.contents = CatFrames().firstObject;
    cat.minificationFilter = kCAFilterNearest;
    cat.magnificationFilter = kCAFilterNearest;
    cat.contentsGravity = kCAGravityResizeAspect;
    return cat;
}

void PHAnimateCat(CALayer *cat, double fps, BOOL reduceMotion) {
    [cat removeAnimationForKey:@"pet.frames"];
    if (reduceMotion || CatFrames().count != 8) return;
    CAKeyframeAnimation *cycle = [CAKeyframeAnimation animationWithKeyPath:@"contents"];
    cycle.values = CatFrames();
    cycle.calculationMode = kCAAnimationDiscrete;
    cycle.duration = cycle.values.count / fmax(1., fps);
    cycle.repeatCount = HUGE_VALF;
    [cat addAnimation:cycle forKey:@"pet.frames"];
}
