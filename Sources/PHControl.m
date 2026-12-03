// SPDX-License-Identifier: MIT
#import "PHSession.h"
#import <errno.h>
#import <sys/wait.h>
#import <unistd.h>

NSNotificationName const PHControlDidChangeNotification = @"PHControlDidChange";
static NSString *const modeKey = @"pet.interactive";
typedef NS_ENUM(NSUInteger, PHCommand) { Start, Stop, Restart };
static BOOL IsAbsent(int code) { return code == ENOENT || code == ECONNREFUSED; }
static NSTimeInterval Now(void) { return NSProcessInfo.processInfo.systemUptime; }

static NSString *StopInstance(void) {
    PHSettings d = PHDefaultSettings();
    if (!PHRequest(PHStop, d, 0, NULL) && IsAbsent(errno)) return nil;
    NSTimeInterval deadline = Now() + 3;
    do {
        if (!PHRequest(PHQuery, d, 0, NULL) && IsAbsent(errno)) return nil;
        usleep(60000);
    } while (Now() < deadline);
    return @"未能确认浮窗已退出，请再点一次停止。";
}

static NSString *ChildExitReason(int status) {
    if (WIFEXITED(status)) {
        int code = WEXITSTATUS(status);
        if (code == 68) return @"互动窗口未能启动。可切换到穿透模式后重试。";
        if (code == 69) return @"此设备没有提供可用的浮窗绘制上下文。";
        if (code == 73) return @"无法打开浮窗的本地控制通道。";
        return [NSString stringWithFormat:@"浮窗启动后退出（%d）。", code];
    }
    return [NSString stringWithFormat:@"浮窗进程被系统终止（信号 %d）。", WTERMSIG(status)];
}

static NSString *StartInstance(BOOL interactive, PHReport *report) {
    PHSettings unused = PHDefaultSettings();
    if (PHRequest(PHQuery, unused, 0, report)) {
        if (!report->contextID) return @"绘制上下文已失效，请重启浮窗。";
        if (!!report->interactive != interactive) return @"当前窗口的模式不同，请点重启。";
        return nil;
    }
    if (!IsAbsent(errno)) return @"无法联系现有浮窗，请先停止再启动。";
    pid_t pid = -1;
    int error = PHSpawnHUD(interactive, &pid);
    if (error) return [NSString stringWithFormat:@"无法启动浮窗（%@）。", [NSString stringWithUTF8String:strerror(error)]];
    NSString *failure = @"浮窗尚未回应。可以稍候重试或停止。";
    NSTimeInterval deadline = Now() + 6;
    do {
        if (PHRequest(PHQuery, unused, 0, report) && report->contextID) {
            failure = (!!report->interactive == interactive) ? nil : @"另一个模式的浮窗仍在运行，请重启。";
            break;
        }
        if (pid > 0) {
            int status = 0;
            if (waitpid(pid, &status, WNOHANG) == pid) {
                pid = -1;
                if (!WIFEXITED(status) || WEXITSTATUS(status) != 75) {
                    failure = ChildExitReason(status);
                    break;
                }
            }
        }
        usleep(65000);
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
    PHFields _dirty;
    BOOL _refreshing, _applyScheduled, _applying;
}
@synthesize interactive = _interactive;
@synthesize character = _character;

- (void)setCharacter:(PHCharacter)character {
    if (character < PHCharacterCat || character >= PHCharacterCount || character == _character) return;
    _character = character;
    dispatch_async(_io, ^{ PHSaveCharacter(character); });
    [self changed];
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
        _agentMood = PHMoodCount;
        _character = PHLoadCharacter();
        NSNumber *savedMode = [NSUserDefaults.standardUserDefaults objectForKey:modeKey];
        _interactive = [savedMode isKindOfClass:NSNumber.class] ? savedMode.boolValue : YES;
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
    BOOL resetAgent = state != PHStateRunning && _agentMood != PHMoodCount;
    if (_state == state && [_statusText isEqualToString:text] && !resetAgent) return;
    if (resetAgent) _agentMood = PHMoodCount;
    _state = state;
    _statusText = text.copy;
    [self changed];
}

- (void)setInteractive:(BOOL)interactive {
    if (_interactive == interactive || _state == PHStateStarting || _state == PHStateStopping) return;
    _interactive = interactive;
    [NSUserDefaults.standardUserDefaults setBool:interactive forKey:modeKey];
    if (_state == PHStateRunning || _state == PHStateError) [self restart];
    else [self changed];
}

- (void)start { [self execute:Start]; }
- (void)stop { [self execute:Stop]; }
- (void)restart { [self execute:Restart]; }

// Read from the live helper. Never turn a status refresh into a position write.
- (void)acceptReport:(PHReport)report {
    PHSettings merged = PHMergeFields(_settings, report.settings, PHAllFields & ~_dirty);
    PHMood reportedMood = report.agentState ? (PHMood)(report.agentState - 1) : PHMoodCount;
    if (PHChangedFields(_settings, merged) || reportedMood != _agentMood) {
        _settings = merged;
        _agentMood = reportedMood;
        [self changed];
    }
    [self show:PHStateRunning text:report.interactive ? @"运行中 · 互动窗口" : @"运行中 · 触摸穿透"];
}

- (void)clearAgentState {
    if (_state != PHStateRunning) return;
    NSUInteger ticket = _generation, revision = ++_settingsRevision;
    dispatch_async(_io, ^{
        PHReport report = {0};
        BOOL ok = PHRequest(PHClearAgentState, PHDefaultSettings(), 0, &report);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ticket != self->_generation) return;
            if (ok && revision == self->_settingsRevision) [self acceptReport:report];
            else [self refresh];
        });
    });
}

- (void)execute:(PHCommand)command {
    if (_state == PHStateStarting || _state == PHStateStopping) return;
    NSUInteger ticket = ++_generation;
    BOOL interactive = _interactive;
    PHSettings settings = _settings;
    PHFields pending = _dirty;
    if (command == Start) [self show:PHStateStarting text:@"正在启动…"];
    else [self show:PHStateStopping text:command == Restart ? @"正在重启…" : @"正在停止…"];
    dispatch_async(_io, ^{
        @autoreleasepool {
            if (pending) PHSaveFields(settings, pending);
            NSString *failure = command == Start ? nil : StopInstance();
            PHReport report = {0};
            if (!failure && command != Stop) failure = StartInstance(interactive, &report);
            PHSettings saved = command == Stop && !failure ? PHLoadSettings() : settings;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ticket != self->_generation) return;
                if (failure) [self show:PHStateError text:failure];
                else if (command == Stop) {
                    self->_settings = PHMergeFields(saved, self->_settings, self->_dirty);
                    [self show:PHStateStopped text:@"未运行"];
                } else {
                    [self acceptReport:report];
                    [self scheduleApply];
                }
            });
        }
    });
}

- (void)refresh {
    if (_refreshing || _state == PHStateStarting || _state == PHStateStopping) return;
    _refreshing = YES;
    NSUInteger ticket = _generation, revision = _settingsRevision;
    dispatch_async(_io, ^{
        PHReport report = {0};
        BOOL answered = PHRequest(PHQuery, PHDefaultSettings(), 0, &report);
        int error = errno;
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_refreshing = NO;
            if (ticket != self->_generation) return;
            if (answered && report.contextID) {
                if (revision == self->_settingsRevision) [self acceptReport:report];
                if (self->_dirty) [self scheduleApply];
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
    PHFields edited = PHChangedFields(_settings, clean);
    if (!edited) return;
    _settings = clean;
    _settingsRevision++;
    if (_state != PHStateStopped) _dirty |= edited;
    dispatch_async(_io, ^{ PHSaveFields(clean, edited); });
    [self changed];
    [self scheduleApply];
}

- (void)scheduleApply {
    if (!_dirty || _applyScheduled || _applying || _state != PHStateRunning) return;
    _applyScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        self->_applyScheduled = NO;
        if (!self->_dirty || self->_state != PHStateRunning) return;
        self->_applying = YES;
        NSUInteger revision = self->_settingsRevision, ticket = self->_generation;
        PHFields fields = self->_dirty;
        PHSettings settings = self->_settings;
        dispatch_async(self->_io, ^{
            PHReport report = {0};
            BOOL ok = PHRequest(PHApply, settings, fields, &report);
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_applying = NO;
                if (ticket != self->_generation) return;
                if (ok && revision == self->_settingsRevision) {
                    self->_dirty &= ~fields;
                    [self acceptReport:report];
                }
                if (!ok) [self refresh];
                else [self scheduleApply];
            });
        });
    });
}
@end
