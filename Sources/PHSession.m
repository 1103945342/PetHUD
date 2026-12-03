// SPDX-License-Identifier: MIT
#import "PHSession.h"
#import <crt_externs.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <stddef.h>
#import <notify.h>
#import <poll.h>
#import <spawn.h>
#import <sys/file.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <unistd.h>

PHSettings PHDefaultSettings(void) {
    return (PHSettings){ .size = 80, .x = 0.82, .y = 0.68, .fps = 9, .action = 0, .edge = 0 };
}

static double Clamp(double n, double low, double high, double fallback) {
    return isfinite(n) ? fmin(high, fmax(low, n)) : fallback;
}

PHSettings PHSanitize(PHSettings s) {
    PHSettings d = PHDefaultSettings();
    return (PHSettings){ round(Clamp(s.size, 32, 144, d.size)),
                         Clamp(s.x, 0, 1, d.x), Clamp(s.y, 0, 1, d.y),
                         round(Clamp(s.fps, 4, 16, d.fps)),
                         round(Clamp(s.action, PHMoodIdle, PHMoodCount - 1, d.action)),
                         round(Clamp(s.edge, 0, 2, d.edge)) };
}

static double Setting(NSDictionary *dict, NSString *key, double fallback) {
    id n = dict[key];
    return [n isKindOfClass:NSNumber.class] ? [n doubleValue] : fallback;
}

PHFields PHChangedFields(PHSettings old, PHSettings updated) {
    PHFields fields = 0;
    if (old.size != updated.size) fields |= PHSize;
    if (old.x != updated.x) fields |= PHHorizontal;
    if (old.y != updated.y) fields |= PHVertical;
    if (old.fps != updated.fps) fields |= PHRate;
    if (old.action != updated.action) fields |= PHAction;
    if (old.edge != updated.edge) fields |= PHEdge;
    return fields;
}

PHSettings PHMergeFields(PHSettings base, PHSettings updated, PHFields fields) {
    if (fields & PHSize) base.size = updated.size;
    if (fields & PHHorizontal) base.x = updated.x;
    if (fields & PHVertical) base.y = updated.y;
    if (fields & PHRate) base.fps = updated.fps;
    if (fields & PHAction) base.action = updated.action;
    if (fields & PHEdge) base.edge = updated.edge;
    return PHSanitize(base);
}

// Both processes use the same preferences domain. Separate keys let the helper
// persist a drop without overwriting a slider edited concurrently by the panel.
static CFStringRef const domain = CFSTR("com.demo.pethud");
static CFStringRef const characterKey = CFSTR("pet.avatar");
const char PHAppearanceChanged[] = "com.demo.pethud/appearance-changed";

PHCharacter PHLoadCharacter(void) {
    CFPreferencesAppSynchronize(domain);
    id stored = CFBridgingRelease(CFPreferencesCopyAppValue(characterKey, domain));
    if (![stored isKindOfClass:NSNumber.class]) return PHCharacterCat;
    NSInteger value = [stored integerValue];
    return value >= PHCharacterCat && value < PHCharacterCount ? (PHCharacter)value : PHCharacterCat;
}

void PHSaveCharacter(PHCharacter character) {
    if (character < PHCharacterCat || character >= PHCharacterCount) return;
    CFPreferencesSetAppValue(characterKey, (__bridge CFNumberRef)@(character), domain);
    if (CFPreferencesAppSynchronize(domain)) notify_post(PHAppearanceChanged);
}

PHSettings PHLoadSettings(void) {
    CFPreferencesAppSynchronize(domain);
    CFDictionaryRef values = CFPreferencesCopyMultiple(NULL, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    NSDictionary *p = CFBridgingRelease(values);
    NSDictionary *legacy = p[@"PetHUD.settings.1"];
    if (![legacy isKindOfClass:NSDictionary.class]) legacy = nil;
    PHSettings d = PHDefaultSettings();
    return PHSanitize((PHSettings){Setting(p,@"pet.size",Setting(legacy,@"size",d.size)),
                                   Setting(p,@"pet.x",Setting(legacy,@"x",d.x)),
                                   Setting(p,@"pet.y",Setting(legacy,@"y",d.y)),
                                   Setting(p,@"pet.fps",Setting(legacy,@"fps",d.fps)),
                                   Setting(p,@"pet.action",d.action),
                                   Setting(p,@"pet.edge",d.edge)});
}

void PHSaveFields(PHSettings s, PHFields fields) {
    NSMutableDictionary *changes = [NSMutableDictionary dictionaryWithCapacity:6];
    if (fields & PHSize) changes[@"pet.size"] = @(s.size);
    if (fields & PHHorizontal) changes[@"pet.x"] = @(s.x);
    if (fields & PHVertical) changes[@"pet.y"] = @(s.y);
    if (fields & PHRate) changes[@"pet.fps"] = @(s.fps);
    if (fields & PHAction) changes[@"pet.action"] = @(s.action);
    if (fields & PHEdge) changes[@"pet.edge"] = @(s.edge);
    if (!changes.count) return;
    CFPreferencesSetMultiple((__bridge CFDictionaryRef)changes, NULL, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(domain);
}

// A short address for sockaddr_un. Only the owner can traverse this directory.
// The lock is never unlinked, so overlapping starts always contend on one inode.
static NSString *ControlDirectory(void) {
    return [NSString stringWithFormat:@"/tmp/com.demo.pethud.%u", (unsigned)geteuid()];
}

static int SecureDirectory(BOOL create) {
    NSString *directory = ControlDirectory();
    const char *path = directory.fileSystemRepresentation;
    if (create && mkdir(path, 0700) && errno != EEXIST) return -1;
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW);
    if (fd < 0) return -1;
    struct stat info;
    if (fstat(fd, &info) || info.st_uid != geteuid() || (info.st_mode & 0077)) {
        close(fd);
        errno = EACCES;
        return -1;
    }
    return fd;
}

static struct sockaddr_un Address(void) {
    struct sockaddr_un address = {0};
    address.sun_family = AF_UNIX;
    address.sun_len = sizeof(address);
    NSString *path = [ControlDirectory() stringByAppendingPathComponent:@"hud.sock"];
    strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof(address.sun_path));
    return address;
}

static const uint32_t wireVersion = 0x50485432; // PHT2
struct Message { uint32_t version, operation, fields, reserved; PHSettings settings; };
struct Reply { uint32_t version, ok; PHReport report; };
// PHT2 originally ended PHReport with four padding bytes. Only read those
// bytes when a new helper acknowledges the requested extension in the reply.
static const uint32_t agentReportRequest = 0x41535431; // AST1
static const uint32_t replyOK = 1, replyHasAgentState = 2;
_Static_assert(offsetof(PHReport, agentState) == 124 && sizeof(PHReport) == 128,
               "Preserve the PHT2 reply layout");

static BOOL ValidMessage(const struct Message *msg) {
    if (msg->version != wireVersion) return NO;
    switch (msg->operation) {
        case PHApply: return msg->fields != 0 && !(msg->fields & ~PHAllFields);
        case PHSetAgentState: {
            double value = msg->settings.action;
            return msg->fields == 0 && value >= 0 && value < PHMoodCount && floor(value) == value;
        }
        case PHQuery: case PHStop: case PHClearAgentState: return msg->fields == 0;
        default: return NO;
    }
}

static BOOL SameUser(int fd) {
    uid_t uid;
    gid_t gid;
    if (getpeereid(fd, &uid, &gid) < 0) return NO;
    if (uid == geteuid()) return YES;
    errno = EACCES;
    return NO;
}

static void BoundIO(int fd) {
    const int one = 1;
    struct timeval timeout = {0, 400000};
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
}

static BOOL Transfer(int fd, void *bytes, size_t count, BOOL writing) {
    uint8_t *p = bytes;
    while (count) {
        ssize_t n = writing ? send(fd, p, count, 0) : recv(fd, p, count, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) {
            if (n == 0) errno = EPIPE;
            return NO;
        }
        p += n;
        count -= (size_t)n;
    }
    return YES;
}

static BOOL Connect(int fd) {
    struct sockaddr_un address = Address();
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) return NO;
    if (connect(fd, (const struct sockaddr *)&address, sizeof(address)) < 0) {
        if (errno != EINPROGRESS) return NO;
        struct pollfd waiter = {fd, POLLOUT, 0};
        int rc;
        do { rc = poll(&waiter, 1, 400); } while (rc < 0 && errno == EINTR);
        if (rc <= 0) {
            if (rc == 0) errno = ETIMEDOUT;
            return NO;
        }
        int error = 0;
        socklen_t len = sizeof(error);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &len) < 0) return NO;
        if (error) { errno = error; return NO; }
    }
    return fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == 0;
}

BOOL PHRequest(PHOperation op, PHSettings settings, PHFields fields, PHReport *result) {
    int directory = SecureDirectory(NO);
    if (directory < 0) return NO;
    close(directory);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return NO;
    BoundIO(fd);
    struct Message msg = {.version = wireVersion, .operation = op, .fields = fields,
                          .reserved = agentReportRequest, .settings = settings};
    struct Reply reply = {0};
    BOOL ok = Connect(fd) && SameUser(fd) && Transfer(fd, &msg, sizeof(msg), YES)
              && Transfer(fd, &reply, sizeof(reply), NO);
    int error = errno;
    close(fd);
    if (!ok) { errno = error; return NO; }
    if (reply.version != wireVersion) { errno = EPROTO; return NO; }
    if (!(reply.ok & replyHasAgentState)) {
        if (op == PHSetAgentState || op == PHClearAgentState) { errno = EPROTONOSUPPORT; return NO; }
        reply.report.agentState = 0;
    }
    if (!(reply.ok & replyOK) || reply.report.pid <= 0 || reply.report.agentState > PHMoodCount) {
        errno = EPROTO;
        return NO;
    }
    if (result) *result = reply.report;
    return YES;
}

int PHSpawnHUD(BOOL interactive, pid_t *childPID) {
    NSString *path = NSBundle.mainBundle.executablePath;
    if (!path.length) return ENOENT;
    posix_spawnattr_t attr;
    int error = posix_spawnattr_init(&attr);
    if (error) return error;
    posix_spawn_file_actions_t actions;
    error = posix_spawn_file_actions_init(&actions);
    if (!error) {
        error = posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT);
        if (!error) error = posix_spawnattr_setpgroup(&attr, 0);
        for (int fd = 0; !error && fd <= 2; fd++) {
            error = posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd ? O_WRONLY : O_RDONLY, 0);
        }
        if (!error) {
            char *args[] = {(char *)path.fileSystemRepresentation,
                            (char *)(interactive ? "--hud-touch" : "--hud"), NULL};
            error = posix_spawn(childPID, args[0], &actions, &attr, args, *_NSGetEnviron());
        }
        posix_spawn_file_actions_destroy(&actions);
    }
    posix_spawnattr_destroy(&attr);
    return error;
}

static BOOL Fail(NSError **error) {
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
    return NO;
}

@implementation PHListener {
    int _directory, _lock, _fd;
    BOOL _ownsSocket;
    dispatch_source_t _source;
}

- (instancetype)initWithError:(NSError **)error {
    self = [super init];
    if (!self) return nil;
    _lock = _fd = -1;
    _directory = SecureDirectory(YES);
    if (_directory < 0) { Fail(error); return nil; }
    _lock = openat(_directory, "hud.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (_lock < 0 || flock(_lock, LOCK_EX | LOCK_NB) != 0) { Fail(error); return nil; }
    return self;
}

- (BOOL)listenWithHandler:(PHRequestHandler)handler error:(NSError **)error {
    struct stat info;
    if (fstatat(_directory, "hud.sock", &info, AT_SYMLINK_NOFOLLOW) == 0) {
        if (!S_ISSOCK(info.st_mode) || info.st_uid != geteuid()) { errno = EACCES; return Fail(error); }
        if (unlinkat(_directory, "hud.sock", 0) < 0) return Fail(error);
    } else if (errno != ENOENT) return Fail(error);
    _fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (_fd < 0) return Fail(error);
    struct sockaddr_un addr = Address();
    if (bind(_fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) return Fail(error);
    _ownsSocket = YES;
    if (listen(_fd, 8) < 0 || fcntl(_fd, F_SETFL, O_NONBLOCK) < 0) return Fail(error);
    dispatch_queue_t queue = dispatch_queue_create("com.demo.pethud.listener", DISPATCH_QUEUE_SERIAL);
    int server = _fd;
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, server, 0, queue);
    dispatch_source_set_event_handler(_source, ^{
        @autoreleasepool {
            int client = accept(server, NULL, NULL);
            if (client < 0) return;
            fcntl(client, F_SETFL, 0);
            BoundIO(client);
            struct Message msg = {0};
            __block struct Reply reply = {.version = wireVersion};
            if (SameUser(client) && Transfer(client, &msg, sizeof(msg), NO) && msg.version == wireVersion) {
                if (msg.reserved == agentReportRequest) reply.ok = replyHasAgentState;
                if (ValidMessage(&msg)) {
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        if (handler((PHOperation)msg.operation, msg.settings, msg.fields, &reply.report))
                            reply.ok |= replyOK;
                    });
                }
                if (!(reply.ok & replyHasAgentState)) reply.report.agentState = 0;
            }
            Transfer(client, &reply, sizeof(reply), YES);
            close(client);
            if (msg.operation == PHStop && (reply.ok & replyOK)) {
                dispatch_async(dispatch_get_main_queue(), ^{ CFRunLoopStop(CFRunLoopGetMain()); });
            }
        }
    });
    dispatch_source_set_cancel_handler(_source, ^{ close(server); });
    dispatch_resume(_source);
    return YES;
}

- (void)dealloc {
    if (_source) dispatch_source_cancel(_source);
    else if (_fd >= 0) close(_fd);
    if (_ownsSocket) unlinkat(_directory, "hud.sock", 0);
    if (_lock >= 0) close(_lock);
    if (_directory >= 0) close(_directory);
}
@end
