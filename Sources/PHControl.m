// SPDX-License-Identifier: MIT
#import "PHSession.h"
#import <errno.h>
#import <sys/wait.h>
#import <unistd.h>

NSNotificationName const PHControlDidChangeNotification = @"PHControlDidChange";

typedef NS_ENUM(NSUInteger, PHCommand) { Start, Stop, Restart };

static BOOL IsAbsent(int code) { return code == ENOENT || code == ECONNREFUSED; }
static BOOL SameSettings(PHSettings a, PHSettings b) {
    return a.size == b.size && a.x == b.x && a.y == b.y && a.fps == b.fps;
}
static NSTimeInterval Now(void) { return NSProcessInfo.processInfo.systemUptime; }

static NSString *StopInstance(void) {
    PHSettings d = PHDefaultSettings();
    if (!PHRequest(PHStop, d, NULL) && IsAbsent(errno)) return nil;
    NSTimeInterval deadline = Now() + 3;
    do {
        if (!PHRequest(PHQuery, d, NULL) && IsAbsent(errno)) return nil;
        usleep(60000);
    } while (Now() < deadline);
    return @"未能确认浮窗已退出，请再点一次停止。";
}

static NSString *ChildExitReason(int status) {
    if (WIFEXITED(status)) {
        int code = WEXITSTATUS(status);
        if (code == 69) return @"此设备没有提供可用的浮窗绘制上下文。";
        if (code == 73) return @"无法打开浮窗的本地控制通道。";
        return [NSString stringWithFormat:@"浮窗启动后退出（%d）。", code];
    }
    return [NSString stringWithFormat:@"浮窗进程被系统终止（信号 %d）。", WTERMSIG(status)];
}

static NSString *StartInstance(PHSettings settings) {
    PHReport report = {0};
    if (PHRequest(PHQuery, settings, &report)) {
        if (!report.contextID) return @"绘制上下文已失效，请重启浮窗。";
        return PHRequest(PHApply, settings, NULL) ? nil : @"浮窗没有确认设置，请重试。";
    }
    if (!IsAbsent(errno)) return @"无法联系现有浮窗，请先停止再启动。";
    pid_t pid = -1;
    int error = PHSpawnHUD(&pid);
    if (error) return [NSString stringWithFormat:@"无法启动浮窗（%@）。", [NSString stringWithUTF8String:strerror(error)]];
    NSString *failure = @"浮窗尚未回应。可以稍候重试或停止。";
    NSTimeInterval deadline = Now() + 5;
    do {
        if (PHRequest(PHQuery, settings, &report) && report.contextID && PHRequest(PHApply, settings, NULL)) {
            failure = nil;
            break;
        }
        if (pid > 0) {
            int status = 0;
            if (waitpid(pid, &status, WNOHANG) == pid) {
                pid = -1;
                // A competing start already owns the lock. Wait for its
                // response; never claim it is ready just because a PID exists.
                if (!WIFEXITED(status) || WEXITSTATUS(status) != 75) {
                    failure = ChildExitReason(status);
                    break;
                }
            }
        }
        usleep(70000);
    } while (Now() < deadline);
    if (pid > 0) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
            dispatch_async(dispatch_get_main_queue(), ^{ [PHControl.shared refresh]; });
        });
    }
    return failure;
}

@implementation PHControl {
    dispatch_queue_t _io;
    NSUInteger _generation, _settingsRevision;
    BOOL _refreshing, _applyScheduled, _applying;
}

+ (PHControl *)shared {
    static PHControl *control;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ control = [[self alloc] init]; });
    return control;
}

- (instancetype)init {
    if ((self = [super init])) {
        _settings = PHLoadSettings();
        _state = PHStateStopped;
        _statusText = @"未运行";
        _io = dispatch_queue_create("com.demo.pethud.control", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)changed {
    [NSNotificationCenter.defaultCenter postNotificationName:PHControlDidChangeNotification object:self];
}

- (void)show:(PHState)state text:(NSString *)text {
    if (_state == state && [_statusText isEqualToString:text]) return;
    _state = state;
    _statusText = text.copy;
    [self changed];
}

- (void)start { [self execute:Start]; }
- (void)stop { [self execute:Stop]; }
- (void)restart { [self execute:Restart]; }

- (void)execute:(PHCommand)command {
    if (_state == PHStateStarting || _state == PHStateStopping) return;
    NSUInteger ticket = ++_generation;
    PHSettings settings = _settings;
    if (command == Start) [self show:PHStateStarting text:@"正在启动…"];
    else [self show:PHStateStopping text:command == Restart ? @"正在重启…" : @"正在停止…"];
    dispatch_async(_io, ^{
        @autoreleasepool {
            NSString *failure = command == Start ? nil : StopInstance();
            if (!failure && command != Stop) failure = StartInstance(settings);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ticket != self->_generation) return;
                if (failure) [self show:PHStateError text:failure];
                else if (command == Stop) [self show:PHStateStopped text:@"未运行"];
                else {
                    [self show:PHStateRunning text:@"运行中"];
                    if (!SameSettings(settings, self->_settings)) [self scheduleApply];
                }
            });
        }
    });
}

- (void)refresh {
    if (_refreshing || _state == PHStateStarting || _state == PHStateStopping) return;
    _refreshing = YES;
    NSUInteger ticket = _generation;
    dispatch_async(_io, ^{
        PHReport report = {0};
        BOOL answered = PHRequest(PHQuery, PHDefaultSettings(), &report);
        int error = errno;
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_refreshing = NO;
            if (ticket != self->_generation) return;
            if (answered && report.contextID) {
                [self show:PHStateRunning text:@"运行中"];
                if (!SameSettings(report.settings, self->_settings)) [self scheduleApply];
            } else if (answered) {
                [self show:PHStateError text:@"浮窗进程仍在，但绘制上下文已失效。请重启。"];
            } else if (!IsAbsent(error)) {
                [self show:PHStateError text:@"浮窗没有回应。请重试或停止。"];
            } else if (self->_state != PHStateError) {
                [self show:PHStateStopped text:@"未运行"];
            }
        });
    });
}

- (void)applySettings:(PHSettings)settings {
    PHSettings clean = PHSanitize(settings);
    if (SameSettings(clean, _settings)) return;
    _settings = clean;
    _settingsRevision++;
    PHSaveSettings(clean);
    [self changed];
    [self scheduleApply];
}

// Coalesce dragging without losing the last slider value. No I/O on the UI thread.
- (void)scheduleApply {
    if (_applyScheduled || _applying || _state != PHStateRunning) return;
    _applyScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        self->_applyScheduled = NO;
        if (self->_state != PHStateRunning) return;
        self->_applying = YES;
        NSUInteger revision = self->_settingsRevision, ticket = self->_generation;
        PHSettings settings = self->_settings;
        dispatch_async(self->_io, ^{
            BOOL ok = PHRequest(PHApply, settings, NULL);
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_applying = NO;
                if (ticket != self->_generation) return;
                if (!ok) [self refresh];
                else if (revision != self->_settingsRevision) [self scheduleApply];
            });
        });
    });
}
@end
