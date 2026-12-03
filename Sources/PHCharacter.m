// SPDX-License-Identifier: MIT
#import "PHCharacter.h"
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

// Each destination sample is a copy of one premultiplied RGBA source pixel.
// This also handles sizes such as 79 pt at 3x without a filtered second pass.
static void PHReleasePixels(void *info, const void *bytes, size_t count) {
    (void)info; (void)count; free((void *)bytes);
}

static CGImageRef PHCopyPixelFrame(CGImageRef src, size_t side, BOOL mirrored) CF_RETURNS_RETAINED {
    if (!src || CGImageGetWidth(src) != 32 || CGImageGetHeight(src) != 32 ||
        CGImageGetBitsPerPixel(src) != 32 || CGImageGetBitsPerComponent(src) != 8 ||
        !side || side > 1024) return NULL;
    if (side == 32) return CGImageRetain(src);
    size_t stride = CGImageGetBytesPerRow(src);
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(src));
    if (!data) return NULL;
    if (stride < 128 || (size_t)CFDataGetLength(data) / 32 < stride) { CFRelease(data); return NULL; }
    size_t length = side * side * 4;
    uint8_t *out = malloc(length);
    if (!out) { CFRelease(data); return NULL; }
    const uint8_t *in = CFDataGetBytePtr(data);
    uint8_t map[1024];
    for (size_t x = 0; x < side; x++) map[x] = (uint8_t)((2*x+1)*32/(2*side));
    size_t previous = SIZE_MAX;
    for (size_t y = 0; y < side; y++) {
        uint8_t *row = out + y*side*4;
        size_t sy = map[y];
        if (sy == previous) { memcpy(row, row-side*4, side*4); continue; }
        previous = sy;
        const uint8_t *sourceRow = in + sy*stride;
        for (size_t x = 0; x < side; x++) {
            size_t sx = mirrored ? 31-map[side-1-x] : map[x];
            memcpy(row+x*4, sourceRow+sx*4, 4);
        }
    }
    CFRelease(data);
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, out, length, PHReleasePixels);
    if (!provider) { free(out); return NULL; }
    CGImageRef image = CGImageCreate(side, side, 8, 32, side*4, CGImageGetColorSpace(src),
        CGImageGetBitmapInfo(src), provider, NULL, false, CGImageGetRenderingIntent(src));
    CGDataProviderRelease(provider);
    return image;
}

size_t PHSpritePixelSide(CALayer *layer) {
    CGFloat pixels = round(CGRectGetWidth(layer.bounds) * layer.contentsScale);
    return isfinite(pixels) && pixels >= 1 && pixels <= 1024 ? (size_t)pixels : 32;
}

NSArray *PHDisplayFrames(PHCharacter character, PHMood mood, PHCharacterEdge edge, size_t side, BOOL still) {
    NSArray *source = PHCharacterFrames(character, mood, edge);
    if (!source.count || side == 32 || side == 0 || side > 1024) return source;
    static NSCache<NSString *, NSArray *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 4;
        cache.totalCostLimit = 12 * 1024 * 1024;
    });
    NSString *key = [NSString stringWithFormat:@"%ld:%ld:%ld:%zu:%d", (long)character, (long)mood, (long)edge, side, still];
    NSArray *cached = [cache objectForKey:key];
    if (cached) return cached;
    NSUInteger count = still ? 1 : source.count;
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        CGImageRef image = PHCopyPixelFrame((__bridge CGImageRef)source[i], side, edge == PHCharacterRight);
        if (!image) return source;
        [result addObject:CFBridgingRelease(image)];
    }
    NSArray *frames = result.copy;
    [cache setObject:frames forKey:key cost:side*side*4*count];
    return frames;
}

NSString *PHCharacterName(PHCharacter character) {
    switch (character) {
        case PHCharacterGirl:  return @"星夹少女";
        case PHCharacterPony:  return @"彩虹小马";
        case PHCharacterWhale: return @"小蓝鲸";
        default:               return @"橘猫";
    }
}

// Original pixel cutouts. A period leaves the layer below visible. Each letter
// has a fixed colour across the cast, including the highlights on dark outlines.
static const uint32_t palette[128] = {
    ['#']=0x342E49, ['v']=0x51436B, ['h']=0x8560AE, ['l']=0xB28DDA,
    ['i']=0xD9BDEF, ['n']=0x434F7F, ['k']=0x6377AC, ['s']=0xFFDFC8,
    ['a']=0xEABAA5, ['p']=0xF5A2AC, ['r']=0xEC7787, ['o']=0xF5AA6B,
    ['y']=0xF6D67F, ['g']=0x82D6B1, ['u']=0x66C9D6, ['t']=0x347E9F,
    ['b']=0x65AAD5, ['d']=0x467AA9, ['e']=0xA1DCF0, ['c']=0xECF3E9,
    ['m']=0xB3CBD9, ['w']=0xFFFAEC
};

static void Fill(CGContextRef c, char mark, int x, int y, int width, int height) {
    uint32_t rgb = palette[(unsigned char)mark];
    CGContextSetRGBFillColor(c, (rgb >> 16) / 255., ((rgb >> 8) & 255) / 255.,
                             (rgb & 255) / 255., 1.0);
    CGContextFillRect(c, CGRectMake(x, y, width, height));
}

static void Stamp(CGContextRef c, const char *const *rows, int x, int y) {
    for (int row = 0; rows[row]; row++) {
        const char *line = rows[row];
        for (int col = 0; line[col];) {
            int start = col++;
            while (line[col] && line[col] == line[start]) col++;
            if (line[start] != '.') Fill(c, line[start], x + start, y + row, col - start, 1);
        }
    }
}

// Each prop has a distinct silhouette in frame zero for Reduce Motion. All
// variants share a ten-pixel box and the wrench pivots about its lower grip.
void PHDrawWorkCue(CGContextRef c, PHMood mood, unsigned f, int x, int y) {
    static const char *const wrenchRaised[] = {
        ".....##..#", "....#ec#.##", "....#me##e#", "....#mmemm#", "....##mmd#",
        "...#eb###", "..#eb#", ".#eb#", "#bm#", ".##", NULL
    };
    static const char *const wrenchTurned[] = {
        "...##.#", "..#ec#m#", "..#em#e#", "..#mmee#", "...#mm#",
        "...#bd#", "..#eb#", ".#eb#", "#bm#", ".##", NULL
    };
    static const char *const glass[] = {
        "#########", "#wwcccwc#", ".#eccce#", "..#ece#", "...#e#",
        "..#ece#", ".#eccce#", "#wccccwc#", "#########", NULL
    };
    static const char *const question[] = {
        ".######", "#wwwwww#", "#wc##cw#", "#wcwc#w#", "#www#ww#",
        "#ww#www#", "#wwwwww#", "#ww#www#", ".#ww###", ".###", NULL
    };
    static const char *const retry[] = {
        "...####", "..#gggg#", ".#gg##gg#", "#gg#..#gg#", "#gg#.#ggg#",
        "#gg#..#gg#", ".#gg#..#g#", "..#gg###.#", "...#gggg#", "....####", NULL
    };
    switch (mood) {
        case PHMoodToolUse:
            Stamp(c, f % 6 < 3 ? wrenchRaised : wrenchTurned, x, y);
            break;
        case PHMoodWaitingTool: {
            Stamp(c, glass, x, y);
            unsigned phase = (f / 2) % 3;
            if (phase == 0) Fill(c, 'o', x+2, y+2, 5, 1);
            if (phase < 2) Fill(c, 'y', x+3, y+3, 3, 1);
            Fill(c, 'o', x+4, y+4+(int)(f%3), 1, 1);
            Fill(c, 'y', x+3-(int)phase, y+7, 3+(int)phase*2, 1);
            break;
        }
        case PHMoodNeedsInput:
            Stamp(c, question, x, y+(f%6 == 3 || f%6 == 4));
            break;
        case PHMoodRetrying: {
            static const int glint[][2] = {{4,1},{7,2},{8,5},{5,8},{2,6},{1,3}};
            Stamp(c, retry, x, y);
            Fill(c, 'w', x+glint[f%6][0], y+glint[f%6][1], 1, 1);
            break;
        }
        default: break;
    }
}

// Ink the mark into the head's existing pixels so tucking never widens its silhouette.
void PHDrawPeekWorkMark(CGContextRef c, PHMood mood, unsigned frame, int x, int y) {
    static const char *const tool[]    = {"..#.#", "..###", ".#u#", "#u#", "##", NULL};
    static const char *const waiting[] = {"#####", ".#y#", "..#", ".#y#", "#####", NULL};
    static const char *const input[]   = {".###", ".#y#", "..#", "...", "..#", NULL};
    static const char *const retry[]   = {".###", "#g.#", "#..##", "#...#", ".###", NULL};
    const char *const *mark;
    switch (mood) {
        case PHMoodToolUse: mark = tool; break;
        case PHMoodWaitingTool: mark = waiting; break;
        case PHMoodNeedsInput: mark = input; break;
        case PHMoodRetrying: mark = retry; break;
        default: return;
    }
    CGContextSaveGState(c);
    CGContextSetBlendMode(c, kCGBlendModeSourceAtop);
    Stamp(c, mark, x, y);
    if (frame >= 3) Fill(c, 'w', x+2, y+1, 1, 1);
    CGContextRestoreGState(c);
}

// Lilac bob, swept fringe, a gold star barrette, and a sailor collar over a
// pleated indigo dress. The two irises are drawn separately from the fringe.
static const char *const girlHead[] = {
    "..........##", ".........#h#", ".....#####h####", "...##hllllllhhh##",
    "..#hlliilllhhhhhhh#", ".#hlllhhhhhlhhhhhh#", ".#hllhhhllhhhhlhyh#",
    "#hhlhhhlhhhlhhhywyh#", "#hhhhhahhhahhhahyhh#", "#hhhsaaahassssashhh#",
    "#hhlsssssssssssslhh#", "#hhlsssssssssssslhh#", "#hvlsppsssssssppshv#",
    "#hvhsssssssssssshhv#", "#hvv#asssssssssa#vh#", ".#vhv##aaaaaaa##vh#",
    "..#vh#.#######.#vh#", "...##...........##", NULL
};
static const char *const girlBody[] = {
    ".....##aa##", "...##wcaacw##", "..#wwwbccbwww#", ".#ccwkbrrbkwcc#",
    ".#ccw#nprrn#wc#", ".#ss#nkrrkn#ss#", "..##.######.##",
    "....#kkllkk#", "...#kknkklnk#", "..#kknkkklnkk#", "..#cccccccccc#",
    "...##########", "....#ss#.#ss#", "....#vn#.#nv#", "...#vvv#.#vvv#",
    "...#####.#####", NULL
};

// The muzzle projects beyond the forehead. Four staggered hooves and the
// flowing six-colour mane distinguish the pony even in a still frame.
static const char *const ponyHead[] = {
    ".....##....#", ".....#c#..#c#", "....#ca###cc#", "...#rrooyygc#",
    "..#rrooyygggc#", ".#rooygguuwcc#", ".#royguuccccc#", "#roygubccccccc#",
    "#oygublccccccc##", "#ygublccccccwwcc#", ".#ubl#cccccccsaa#",
    "..#l#cccccccaa#s#", "...#cccccc#sssss#", "...#cmccc##aaaa#",
    "....#mmm#..####", ".....###", NULL
};
static const char *const ponyBody[] = {
    ".........#####", ".......##wwww#", "...####cwwwwcc#", ".##wwwwwcccccc#",
    "#wcccccccccccca#", "#ccccyccccccccm#", "#cccywyccccccmm#", "#ccccyccccccmmm#",
    ".#ccccccmmmmmm#", ".#cc#mm#####cc##", ".#cc#mc#...#cc#m#",
    ".#cm#.m#...#cm#mm#", "#cm#.#d#...#cm#.dd#", "#dd#..##..#dd#..##",
    "####......####", NULL
};
static const char *const ponyTail[] = {
    "..####", ".#rroy##", "#royyggo#", "#oyyguug#", "#yygubll#",
    "#ygubl#.#", "#gubl#", "#ubl#", ".#l#", "..#", NULL
};

// One continuous round brow and throat; the flukes and near flipper are separate
// cutouts so they can stroke through the water without bending the face.
static const char *const whaleBody[] = {
    "..........########", ".......###ebbbbbbb##", ".....##beeebbbbbbbbb##",
    "....#beewwebbbbbbbbbbb#", "...#dbbebbbbbbbbbbbbbbb#", "..#dbbbbbbbbbbbbbbbbbbb#",
    ".#ddbbbbbbbbbbbbbbbbbbbb#", "#ddbbbbbbbbbbbbbbbbbbbbb#", "#ddbbbbbbbbbbbbbbbbbbbbb#",
    ".#ddbbbbbbbbbbbbbbbbeeec#", "..#ddbbbbbbbbbbbbbeccccc#", "...#ddbbbbbbbbeeecccccc#",
    "....##ddbbbeeecccccccc#", "......##dmeccccwcccc##", "........##mccccccc##",
    "..........########", NULL
};
static const char *const whaleTail[] = {
    "##.....##", "#b#...#b#", "#eb#.#be#", ".#bb#bd#", "..#bbb#", "...#bd#",
    "....#bd#", "....#bbd#", ".....#bbd#", "......####", NULL
};
static const char *const whaleFin[] = {
    "###", "#bb##", ".#bdb#", "..#bdb#", "...##dd#", ".....##", NULL
};

static int BodyLift(PHMood mood, unsigned frame) {
    static const int hop[] = {0, 1, 2, 2, 1, 0};
    if (mood == PHMoodHappy) return hop[frame % 6];
    if (mood == PHMoodIdle) return (frame == 3 || frame == 4);
    if (mood == PHMoodSleeping) return (frame == 2 || frame == 3);
    return 0;
}

// The eye's anchor is the top lash. Its row remains on the grid for every mood.
static void Eye(CGContextRef c, int x, int y, PHMood mood, unsigned frame, char iris) {
    if (mood == PHMoodHappy) {
        Fill(c, '#', x, y+1, 1, 1); Fill(c, '#', x+1, y, 1, 1); Fill(c, '#', x+2, y+1, 1, 1);
        return;
    }
    if (mood == PHMoodSleeping || mood == PHMoodSad || (mood == PHMoodIdle && frame == 6)) {
        Fill(c, '#', x, y+1, 3, 1);
        if (mood == PHMoodSad) {
            Fill(c, '#', x+2, y, 1, 1);
            Fill(c, 'e', x+1, y+2+(int)(frame/2), 1, 2);
        }
        return;
    }
    if (mood == PHMoodWaitingTool && frame == 4) {
        Fill(c, '#', x, y+1, 3, 1);
        return;
    }
    if (mood == PHMoodThinking || mood == PHMoodToolUse || (mood == PHMoodRetrying && frame >= 3)) x++;
    if (mood == PHMoodTyping || (mood == PHMoodToolUse && frame >= 3)) y++;
    if (mood == PHMoodNeedsInput && (frame == 3 || frame == 4)) y--;
    Fill(c, '#', x, y, 3, 2);
    Fill(c, iris, x+1, y+2, 2, 1);
    Fill(c, 'w', x, y+1, 1, 1);
}

static void DrawGirl(CGContextRef c, PHMood mood, unsigned f, BOOL headOnly) {
    if (!headOnly) Stamp(c, girlBody, 8, 15);
    Stamp(c, girlHead, 6, 2);
    Eye(c, 11, 12, mood, f, 'u'); Eye(c, 18, 12, mood, f, 'u');
    Fill(c, mood == PHMoodHappy ? 'r' : 'a', 15, 16, 2, 1);
    if (mood == PHMoodHappy) Fill(c, 'p', 15, 17, 2, 1);
    if (!headOnly && mood == PHMoodTyping) {
        Fill(c, '#', 10, 23+(int)(f%2), 4, 3); Fill(c, 's', 11, 24+(int)(f%2), 2, 1);
        Fill(c, '#', 18, 24-(int)(f%2), 4, 3); Fill(c, 's', 19, 25-(int)(f%2), 2, 1);
    } else if (!headOnly && mood == PHMoodToolUse) {
        int y = 13 + (f >= 3);
        PHDrawWorkCue(c, mood, f, 20, y);
        Fill(c, '#', 19, y+7, 5, 3); Fill(c, 's', 20, y+7, 3, 2);
    }
}

static void DrawPony(CGContextRef c, PHMood mood, unsigned f, BOOL headOnly) {
    if (!headOnly) {
        int swing = (f == 2 || f == 3);
        Stamp(c, ponyTail, 1, 13-swing);
        Stamp(c, ponyBody, 7, 14);
    }
    Stamp(c, ponyHead, 14, 4);
    Eye(c, 23, 10, mood, f, 'h');
    if (!headOnly && mood == PHMoodTyping) {
        int tip = 24+(int)(f % 2);
        Fill(c, '#', 21, tip-1, 4, 3); Fill(c, 'm', 22, tip, 2, 1);
    } else if (!headOnly && mood == PHMoodToolUse) {
        int y = 16 + (f >= 3);
        PHDrawWorkCue(c, mood, f, 20, y);
        Fill(c, '#', 20, y+6, 4, 3); Fill(c, 'm', 21, y+7, 2, 1);
    }
}

static void DrawWhale(CGContextRef c, PHMood mood, unsigned f, BOOL headOnly) {
    if (!headOnly) Stamp(c, whaleTail, 1, 9+(int)(f == 2 || f == 3));
    Stamp(c, whaleBody, 6, 9);
    Eye(c, 23, 15, mood, f, 'd');
    Fill(c, 'p', 25, 19, 2, 1);
    Fill(c, 't', 27, 19, 2, 1); Fill(c, 't', 29, 18, 1, 1);
    if (!headOnly) {
        if (mood == PHMoodToolUse) {
            // Pivot the handle at the flipper tip, with the jaws clear of the eye.
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 19, 0);
            CGContextScaleCTM(c, -1, 1);
            PHDrawWorkCue(c, mood, f, 0, 15 + (f >= 3));
            CGContextRestoreGState(c);
        }
        Stamp(c, whaleFin, 12, 19+(int)(mood == PHMoodTyping ? (f%2)*2 : f/3 == 1));
        if (mood == PHMoodIdle || mood == PHMoodHappy) {
            int rise = (int)(f % 4);
            Fill(c, 'u', 20, 7-rise, 1, 2+rise);
            Fill(c, 'e', 18, 6-rise, 2, 2); Fill(c, 'b', 17, 7-rise, 1, 2);
            Fill(c, 'e', 21, 5-rise, 2, 2); Fill(c, 'u', 23, 6-rise, 1, 2);
        }
    }
}

static void DrawMoodCue(CGContextRef c, PHMood mood, unsigned f) {
    if (mood == PHMoodTyping) {
        Fill(c, '#', 6, 26, 20, 4); Fill(c, 'k', 7, 27, 18, 2);
        for (int key = 0; key < 6; key++) Fill(c, key == (int)f+1 ? 'y' : 'e', 8+3*key, 27, 2, 1);
        Fill(c, 'c', 13, 28, 6, 1);
    } else if (mood == PHMoodThinking) {
        for (int dot = 0; dot <= (int)f/2; dot++) {
            Fill(c, 'v', 25+dot*2, 8-dot*3, 2, 2); Fill(c, 'c', 25+dot*2, 8-dot*3, 1, 1);
        }
    } else if (mood == PHMoodSleeping) {
        int y = 5-(int)(f/2);
        Fill(c, 't', 26,y,4,1); Fill(c, 't', 28,y+1,1,1); Fill(c, 't', 27,y+2,1,1); Fill(c, 't',26,y+3,4,1);
    } else if (mood == PHMoodHappy && f >= 2) {
        Fill(c, 'y', 28,3,1,5); Fill(c, 'y', 26,5,5,1); Fill(c, 'w', 28,5,1,1);
    }
}

static CGImageRef MakeCharacterFrame(PHCharacter character, PHMood mood, unsigned f,
                                     PHCharacterEdge edge) CF_RETURNS_RETAINED {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, 32, 32, 8, 128, space,
                           kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!c) return NULL;
    CGContextClearRect(c, CGRectMake(0, 0, 32, 32));
    CGContextTranslateCTM(c, 0, 32);
    CGContextScaleCTM(c, 1, -1);
    CGContextSetShouldAntialias(c, false);
    BOOL tucked = edge != PHCharacterFree;
    if (edge == PHCharacterRight) {
        CGContextTranslateCTM(c, 32, 0);
        CGContextScaleCTM(c, -1, 1);
    }
    CGContextSaveGState(c);
    if (tucked) {
        // Slice through the face in its normal coordinate space. Horizontal
        // mirroring chooses the other edge without resizing the head.
        static const int faceCut[] = {0, 15, 22, 21};
        CGContextTranslateCTM(c, -faceCut[character], character == PHCharacterGirl ? 4 : 2);
    } else {
        CGContextTranslateCTM(c, 0, -BodyLift(mood, f));
    }
    switch (character) {
        case PHCharacterGirl:  DrawGirl(c, mood, f, tucked); break;
        case PHCharacterPony:  DrawPony(c, mood, f, tucked); break;
        case PHCharacterWhale: DrawWhale(c, mood, f, tucked); break;
        default: break;
    }
    if (tucked) {
        static const int markX[] = {0, 17, 22, 21}, markY[] = {0, 5, 13, 10};
        PHDrawPeekWorkMark(c, mood, f, markX[character], markY[character]);
    }
    CGContextRestoreGState(c);
    if (!tucked) {
        DrawMoodCue(c, mood, f);
        if (mood != PHMoodToolUse) PHDrawWorkCue(c, mood, f, 1, 1);
    }
    CGImageRef result = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return result;
}

NSArray *PHCharacterFrames(PHCharacter character, PHMood mood, PHCharacterEdge edge) {
    if (mood < 0 || mood >= PHMoodCount) mood = PHMoodIdle;
    if (edge < PHCharacterFree || edge > PHCharacterRight) edge = PHCharacterFree;
    if (character <= PHCharacterCat || character >= PHCharacterCount) {
        return edge == PHCharacterFree ? PHFramesForMood(mood) : PHPeekFrames(mood, edge == PHCharacterLeft);
    }
    // The helper only renders combinations actually selected by the user.
    static NSArray *cache[PHCharacterCount][PHMoodCount][3];
    static dispatch_once_t once[PHCharacterCount][PHMoodCount][3];
    dispatch_once(&once[character][mood][edge], ^{
        NSMutableArray *poses = [NSMutableArray array];
        for (unsigned f = 0; f < PHFrameCountForMood(mood); f++) {
            CGImageRef image = MakeCharacterFrame(character, mood, f, edge);
            if (image) [poses addObject:CFBridgingRelease(image)];
        }
        cache[character][mood][edge] = poses.copy;
    });
    return cache[character][mood][edge];
}
