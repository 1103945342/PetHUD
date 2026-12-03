// SPDX-License-Identifier: MIT
#import "PHCharacter.h"
#import <CoreGraphics/CoreGraphics.h>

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
    if (mood == PHMoodThinking) x++;
    if (mood == PHMoodTyping) y++;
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
    }
}

static void DrawWhale(CGContextRef c, PHMood mood, unsigned f, BOOL headOnly) {
    if (!headOnly) Stamp(c, whaleTail, 1, 9+(int)(f == 2 || f == 3));
    Stamp(c, whaleBody, 6, 9);
    Eye(c, 23, 15, mood, f, 'd');
    Fill(c, 'p', 25, 19, 2, 1);
    Fill(c, 't', 27, 19, 2, 1); Fill(c, 't', 29, 18, 1, 1);
    if (!headOnly) {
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
    CGContextRestoreGState(c);
    if (!tucked) DrawMoodCue(c, mood, f);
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
