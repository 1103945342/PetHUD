// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
//
// The pet overlay control panel. It only talks to PHControl, which owns the
// helper process; the preview below draws the shared pixel cat locally and
// never claims to show where the real overlay sits.
#import "RootViewController.h"
#import "PHCharacter.h"
#import "PHControl.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const NSTimeInterval PHRefreshInterval = 1.5;
static const NSTimeInterval PHApplyDelay = 0.06;

static NSString *PHStateName(PHState state) {
    switch (state) {
        case PHStateStopped:  return @"已停止";
        case PHStateStarting: return @"正在启动";
        case PHStateRunning:  return @"运行中";
        case PHStateStopping: return @"正在停止";
        case PHStateError:    return @"出错";
    }
    return @"未知";
}

static BOOL PHSameSettings(PHSettings a, PHSettings b) {
    return fabs(a.size - b.size) < 0.01 && fabs(a.x - b.x) < 0.001 &&
           fabs(a.y - b.y) < 0.001 && fabs(a.fps - b.fps) < 0.01;
}

static UILabel *PHLabel(NSString *text, UIFontTextStyle style, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

static UILabel *PHValueLabel(void) {
    UILabel *label = [UILabel new];
    UIFont *base = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
    label.font = [[UIFontMetrics defaultMetrics] scaledFontForFont:base];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = UIColor.secondaryLabelColor;
    label.textAlignment = NSTextAlignmentRight;
    label.numberOfLines = 1;
    return label;
}

// Only touch a label when its text really changes, so a 1.5 s refresh never
// lays the panel out again for nothing.
static void PHSetLabelText(UILabel *label, NSString *text) {
    if (![label.text isEqualToString:text]) {
        label.text = text;
    }
}

@interface RootViewController ()
@property (nonatomic, strong) PHControl *control;

@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *contentStack;

@property (nonatomic, strong) UILabel *stateLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIActivityIndicatorView *busyView;

@property (nonatomic, strong) UILabel *toggleLabel;
@property (nonatomic, strong) UISwitch *toggle;
@property (nonatomic, strong) UISegmentedControl *touchMode;
@property (nonatomic, strong) UIButton *restartButton;
@property (nonatomic, strong) UIButton *stopButton;

@property (nonatomic, strong) UISlider *sizeSlider;
@property (nonatomic, strong) UISlider *xSlider;
@property (nonatomic, strong) UISlider *ySlider;
@property (nonatomic, strong) UISlider *fpsSlider;
@property (nonatomic, strong) UILabel *sizeValueLabel;
@property (nonatomic, strong) UILabel *xValueLabel;
@property (nonatomic, strong) UILabel *yValueLabel;
@property (nonatomic, strong) UILabel *fpsValueLabel;

@property (nonatomic, strong) UIButton *resetButton;
@property (nonatomic, strong) UIButton *moodButton;
@property (nonatomic, strong) UIButton *characterButton;

@property (nonatomic, strong) UIView *previewBox;
@property (nonatomic, strong) UILabel *previewCaption;
@property (nonatomic, strong) CALayer *catLayer;

@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic) BOOL appeared;
@property (nonatomic) BOOL hasReloaded;
@property (nonatomic) PHState lastState;
@property (nonatomic) BOOL suppressToggleAction;

@property (nonatomic) NSUInteger applyGeneration;
@property (nonatomic) BOOL applyPending;
@property (nonatomic) PHSettings lastApplied;
@property (nonatomic) BOOL hasApplied;

@property (nonatomic) double previewFPS;
@property (nonatomic) BOOL previewReduceMotion;
@property (nonatomic) size_t previewPixels;
@property (nonatomic) NSInteger previewMood;
@end

@implementation RootViewController

#pragma mark - Life cycle

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"宠物浮窗";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.control = PHControl.shared;
    self.previewFPS = -1;
    self.previewPixels = 0;
    self.previewMood = -1;

    [self buildInterface];
    [self reloadFromControl];

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(controlDidChange:)
                   name:PHControlDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(applicationWillResignActive:)
                   name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(applicationDidBecomeActive:)
                   name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(reduceMotionDidChange:)
                   name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.appeared = YES;
    [self reloadFromControl];
    [self animatePreviewForce:YES];
    [self startRefreshing];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.appeared = NO;
    [self stopRefreshing];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutPreview];
}

- (void)dealloc {
    [_refreshTimer invalidate];
}

#pragma mark - Interface

- (void)buildInterface {
    self.scrollView = [UIScrollView new];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.view addSubview:self.scrollView];

    self.contentStack = [UIStackView new];
    self.contentStack.axis = UILayoutConstraintAxisVertical;
    self.contentStack.alignment = UIStackViewAlignmentFill;
    self.contentStack.spacing = 0;
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.contentStack.layoutMargins = UIEdgeInsetsMake(16, 20, 28, 20);
    self.contentStack.layoutMarginsRelativeArrangement = YES;
    [self.scrollView addSubview:self.contentStack];

    UILayoutGuide *content = self.scrollView.contentLayoutGuide;
    UILayoutGuide *frame = self.scrollView.frameLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.contentStack.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.contentStack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [self.contentStack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.contentStack.widthAnchor constraintEqualToAnchor:frame.widthAnchor],
    ]];

    [self addStatusSection];
    [self addVisibilitySection];
    [self addCharacterSection];
    [self addMoodSection];
    [self addAppearanceSection];
    [self addResetSection];
    [self addPreviewSection];
}

- (void)addStatusSection {
    self.stateLabel = PHLabel(@"", UIFontTextStyleHeadline, UIColor.labelColor);
    [self.stateLabel setContentHuggingPriority:UILayoutPriorityRequired
                                       forAxis:UILayoutConstraintAxisHorizontal];

    self.busyView = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.busyView.hidesWhenStopped = YES;
    self.busyView.color = UIColor.secondaryLabelColor;
    self.busyView.isAccessibilityElement = NO;

    UIView *spacer = [UIView new];
    UIStackView *stateRow = [[UIStackView alloc] initWithArrangedSubviews:@[ self.stateLabel, self.busyView, spacer ]];
    stateRow.axis = UILayoutConstraintAxisHorizontal;
    stateRow.alignment = UIStackViewAlignmentCenter;
    stateRow.spacing = 8;

    self.statusLabel = PHLabel(@"", UIFontTextStyleSubheadline, UIColor.secondaryLabelColor);
    self.statusLabel.hidden = YES;

    UIStackView *body = [[UIStackView alloc] initWithArrangedSubviews:@[ stateRow, self.statusLabel ]];
    body.axis = UILayoutConstraintAxisVertical;
    body.spacing = 6;

    [self addSectionTitled:@"运行状态" views:@[ body ]];
}

- (void)addVisibilitySection {
    self.toggleLabel = PHLabel(@"显示浮窗", UIFontTextStyleBody, UIColor.labelColor);
    [self.toggleLabel setContentHuggingPriority:UILayoutPriorityDefaultLow
                                        forAxis:UILayoutConstraintAxisHorizontal];

    self.toggle = [UISwitch new];
    [self.toggle addTarget:self action:@selector(toggleChanged:)
          forControlEvents:UIControlEventValueChanged];
    self.toggle.accessibilityLabel = @"显示浮窗";
    self.toggle.accessibilityIdentifier = @"pethud.visibility.toggle";
    self.toggle.accessibilityHint = @"启动或停止宠物浮窗";
    [self.toggle setContentHuggingPriority:UILayoutPriorityRequired
                                   forAxis:UILayoutConstraintAxisHorizontal];

    // The switch carries the same words for VoiceOver; keep the static copy
    // out of the accessibility tree so it is not read twice.
    self.toggleLabel.isAccessibilityElement = NO;
    self.toggleLabel.accessibilityElementsHidden = YES;

    UIStackView *toggleRow = [[UIStackView alloc] initWithArrangedSubviews:@[ self.toggleLabel, self.toggle ]];
    toggleRow.axis = UILayoutConstraintAxisHorizontal;
    toggleRow.alignment = UIStackViewAlignmentCenter;
    toggleRow.spacing = 12;

    UIButtonConfiguration *restartConfig = [UIButtonConfiguration tintedButtonConfiguration];
    self.restartButton = [self actionButtonWithTitle:@"重启" configuration:restartConfig];
    [self.restartButton addTarget:self action:@selector(restartTapped)
                 forControlEvents:UIControlEventTouchUpInside];
    self.restartButton.accessibilityHint = @"停止后重新启动浮窗";

    UIButtonConfiguration *stopConfig = [UIButtonConfiguration grayButtonConfiguration];
    self.stopButton = [self actionButtonWithTitle:@"停止" configuration:stopConfig];
    [self.stopButton addTarget:self action:@selector(stopTapped)
              forControlEvents:UIControlEventTouchUpInside];
    self.stopButton.accessibilityHint = @"停止浮窗并结束其进程";

    UIStackView *buttonRow = [[UIStackView alloc] initWithArrangedSubviews:@[ self.restartButton, self.stopButton ]];
    buttonRow.axis = UILayoutConstraintAxisHorizontal;
    buttonRow.distribution = UIStackViewDistributionFillEqually;
    buttonRow.spacing = 12;

    self.touchMode = [[UISegmentedControl alloc] initWithItems:@[@"互动", @"穿透"]];
    self.touchMode.accessibilityLabel = @"触摸方式";
    self.touchMode.accessibilityIdentifier = @"pethud.touchMode";
    [self.touchMode addTarget:self action:@selector(modeChanged:) forControlEvents:UIControlEventValueChanged];
    self.touchMode.accessibilityHint = @"互动时可轻点或拖动角色。穿透时可操作浮窗下方的内容。";
    [self addSectionTitled:@"显示" views:@[ toggleRow, buttonRow ]];
    [self addSectionTitled:@"触摸方式" views:@[ self.touchMode ]];
}

- (void)addCharacterSection {
    self.characterButton = [self actionButtonWithTitle:@"" configuration:[UIButtonConfiguration tintedButtonConfiguration]];
    self.characterButton.showsMenuAsPrimaryAction = YES;
    self.characterButton.accessibilityLabel = @"宠物形象";
    self.characterButton.accessibilityIdentifier = @"pethud.character";
    [self addSectionTitled:@"形象" views:@[self.characterButton]];
    [self updateCharacterButton];
}

- (void)updateCharacterButton {
    UIButton *button = self.characterButton;
    if (!button) return;
    PHCharacter current = self.control.character;
    NSString *name = PHCharacterName(current);
    UIButtonConfiguration *config = button.configuration;
    if (button.menu && [config.title isEqualToString:name]) return;
    config.title = name;
    config.imagePadding = 8;
    NSMutableArray<UIAction *> *options = [NSMutableArray arrayWithCapacity:PHCharacterCount];
    __weak typeof(self) weakSelf = self;
    for (PHCharacter character = PHCharacterCat; character < PHCharacterCount; character++) {
        id frame = PHCharacterFrames(character, PHMoodIdle, PHCharacterFree).firstObject;
        UIImage *portrait = frame ? [[UIImage imageWithCGImage:(__bridge CGImageRef)frame]
                                      imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : nil;
        UIAction *option = [UIAction actionWithTitle:PHCharacterName(character) image:portrait identifier:nil
                                             handler:^(__unused UIAction *item) {
            weakSelf.control.character = character;
        }];
        if (character == current) {
            option.state = UIMenuElementStateOn;
            config.image = portrait;
        }
        [options addObject:option];
    }
    button.configuration = config;
    button.accessibilityValue = name;
    button.menu = [UIMenu menuWithTitle:@"" children:options];
}

- (void)addMoodSection {
    self.moodButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration tintedButtonConfiguration];
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    config.image = [UIImage systemImageNamed:@"theatermasks.fill"];
    config.imagePadding = 8;
    self.moodButton.configuration = config;
    self.moodButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.moodButton.showsMenuAsPrimaryAction = YES;
    self.moodButton.accessibilityIdentifier = @"pethud.mood";
    self.moodButton.accessibilityLabel = @"动作";
    self.moodButton.accessibilityHint = @"选择当前角色的动作";
    [self.moodButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;

    [self addSectionTitled:@"动作" views:@[ self.moodButton ]];
    [self updateMoodButton];
}

- (PHMood)selectedMood {
    NSInteger value = (NSInteger)self.control.settings.action;
    if (value < 0 || value >= PHMoodCount) value = PHMoodIdle;
    return (PHMood)value;
}

- (PHMood)displayedMood {
    return self.control.agentMood == PHMoodCount ? [self selectedMood] : self.control.agentMood;
}

- (void)updateMoodButton {
    if (!self.moodButton) return;
    PHMood mood = [self selectedMood];
    BOOL active = self.control.agentMood != PHMoodCount;
    NSString *title = active ? [NSString stringWithFormat:@"Agent · %@", PHAgentStateTitle(self.control.agentMood)] : PHMoodName(mood);
    UIButtonConfiguration *config = self.moodButton.configuration;
    if (![config.title isEqualToString:title]) {
        config.title = title;
        self.moodButton.configuration = config;
        self.moodButton.accessibilityValue = title;
    }

    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIAction *> *actions = [NSMutableArray arrayWithCapacity:PHMoodCount];
    for (NSInteger value = 0; value < PHMoodCount; value++) {
        UIAction *action = [UIAction actionWithTitle:PHMoodName((PHMood)value) image:nil identifier:nil
                                             handler:^(__unused __kindof UIAction *chosen) {
            [weakSelf chooseMood:(PHMood)value];
        }];
        if (value == (NSInteger)mood) {
            action.state = UIMenuElementStateOn;
        }
        [actions addObject:action];
    }
    if (active) {
        UIAction *manual = [UIAction actionWithTitle:@"恢复手动动作" image:[UIImage systemImageNamed:@"arrow.uturn.backward"]
                                         identifier:nil handler:^(__unused UIAction *item) {
            [weakSelf.control clearAgentState];
        }];
        UIMenu *defaults = [UIMenu menuWithTitle:@"Agent 结束后的动作" children:actions];
        self.moodButton.menu = [UIMenu menuWithTitle:@"" children:@[manual, defaults]];
    } else {
        self.moodButton.menu = [UIMenu menuWithTitle:@"" children:actions];
    }
}

- (void)chooseMood:(PHMood)mood {
    PHSettings settings = self.control.settings;
    if ((NSInteger)settings.action == (NSInteger)mood) return;
    settings.action = mood;
    [self.control applySettings:settings];
    [self updateMoodButton];
    [self animatePreviewForce:YES];
    if (UIAccessibilityIsVoiceOverRunning()) {
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, PHMoodName(mood));
    }
}

- (void)addAppearanceSection {
    self.sizeSlider = [self sliderWithMin:32 max:144 value:64];
    self.sizeValueLabel = PHValueLabel();
    UIStackView *sizeBlock = [self sliderBlockWithTitle:@"大小" slider:self.sizeSlider valueLabel:self.sizeValueLabel];
    self.sizeSlider.accessibilityHint = @"32 到 144 点";

    self.xSlider = [self sliderWithMin:0 max:100 value:50];
    self.xValueLabel = PHValueLabel();
    UIStackView *xBlock = [self sliderBlockWithTitle:@"水平位置" slider:self.xSlider valueLabel:self.xValueLabel];
    self.xSlider.accessibilityHint = @"0 为左侧，100 为右侧";

    self.ySlider = [self sliderWithMin:0 max:100 value:50];
    self.yValueLabel = PHValueLabel();
    UIStackView *yBlock = [self sliderBlockWithTitle:@"垂直位置" slider:self.ySlider valueLabel:self.yValueLabel];
    self.ySlider.accessibilityHint = @"0 为顶部，100 为底部";

    self.fpsSlider = [self sliderWithMin:4 max:16 value:8];
    self.fpsValueLabel = PHValueLabel();
    UIStackView *fpsBlock = [self sliderBlockWithTitle:@"帧率" slider:self.fpsSlider valueLabel:self.fpsValueLabel];
    self.fpsSlider.accessibilityHint = @"每秒 4 到 16 帧";

    [self addSectionTitled:@"外观" views:@[ sizeBlock, xBlock, yBlock, fpsBlock ]];
}

- (void)addResetSection {
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.title = @"恢复默认设置";
    self.resetButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.resetButton.configuration = config;
    self.resetButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.resetButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.resetButton.accessibilityHint = @"大小、位置和帧率回到默认值";
    [self.resetButton addTarget:self action:@selector(resetTapped)
               forControlEvents:UIControlEventTouchUpInside];
    [self.resetButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;

    [self addSectionTitled:@"默认值" views:@[ self.resetButton ]];
}

- (void)addPreviewSection {
    self.previewBox = [UIView new];
    self.previewBox.translatesAutoresizingMaskIntoConstraints = NO;
    self.previewBox.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.previewBox.layer.cornerRadius = 12;
    self.previewBox.layer.cornerCurve = kCACornerCurveContinuous;
    self.previewBox.layer.masksToBounds = YES;
    self.previewBox.isAccessibilityElement = YES;
    self.previewBox.accessibilityTraits = UIAccessibilityTraitImage;
    self.previewBox.accessibilityLabel = @"宠物预览";
    self.previewBox.accessibilityHint = @"预览不代表浮窗在屏幕上的实际位置";
    [self.previewBox.heightAnchor constraintEqualToConstant:168].active = YES;

    self.catLayer = PHNewCatLayer();
    [self.previewBox.layer addSublayer:self.catLayer];

    self.previewCaption = PHLabel(@"依据当前设置绘制，不代表浮窗在屏幕上的实际位置。",
                                  UIFontTextStyleCaption1, UIColor.secondaryLabelColor);

    [self addSectionTitled:@"预览" views:@[ self.previewBox, self.previewCaption ]];
}

- (void)addSectionTitled:(NSString *)title views:(NSArray<UIView *> *)views {
    UILabel *header = PHLabel(title, UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    header.accessibilityTraits = UIAccessibilityTraitHeader;

    NSMutableArray<UIView *> *items = [NSMutableArray arrayWithObject:header];
    [items addObjectsFromArray:views];

    UIStackView *section = [[UIStackView alloc] initWithArrangedSubviews:items];
    section.axis = UILayoutConstraintAxisVertical;
    section.spacing = 12;
    [section setCustomSpacing:8 afterView:header];

    UIView *previous = self.contentStack.arrangedSubviews.lastObject;
    if (previous) {
        [self.contentStack setCustomSpacing:28 afterView:previous];
    }
    [self.contentStack addArrangedSubview:section];
}

- (UIButton *)actionButtonWithTitle:(NSString *)title configuration:(UIButtonConfiguration *)configuration {
    configuration.title = title;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleMedium;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.configuration = configuration;
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}

- (UISlider *)sliderWithMin:(float)min max:(float)max value:(float)value {
    UISlider *slider = [UISlider new];
    slider.minimumValue = min;
    slider.maximumValue = max;
    slider.value = value;
    slider.continuous = YES;
    [slider addTarget:self action:@selector(sliderValueChanged:)
       forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(sliderEditingEnded:)
       forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    return slider;
}

- (UIStackView *)sliderBlockWithTitle:(NSString *)title
                               slider:(UISlider *)slider
                           valueLabel:(UILabel *)valueLabel {
    UILabel *titleLabel = PHLabel(title, UIFontTextStyleSubheadline, UIColor.labelColor);
    [titleLabel setContentHuggingPriority:UILayoutPriorityDefaultLow
                                  forAxis:UILayoutConstraintAxisHorizontal];
    [titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                forAxis:UILayoutConstraintAxisHorizontal];
    [valueLabel setContentHuggingPriority:UILayoutPriorityRequired
                                  forAxis:UILayoutConstraintAxisHorizontal];
    [valueLabel setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                forAxis:UILayoutConstraintAxisHorizontal];

    slider.accessibilityLabel = title;

    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[ titleLabel, valueLabel ]];
    top.axis = UILayoutConstraintAxisHorizontal;
    top.alignment = UIStackViewAlignmentFirstBaseline;
    top.spacing = 8;

    UIStackView *block = [[UIStackView alloc] initWithArrangedSubviews:@[ top, slider ]];
    block.axis = UILayoutConstraintAxisVertical;
    block.spacing = 8;
    return block;
}

#pragma mark - State

- (void)controlDidChange:(NSNotification *)note {
    [self reloadFromControl];
}

- (void)reloadFromControl {
    PHControl *control = self.control;
    if (!control) {
        return;
    }

    PHState state = control.state;
    NSString *status = control.statusText ?: @"";
    NSString *stateName = PHStateName(state);

    BOOL showErrorDetail = state == PHStateError && status.length > 0;
    NSString *headline = (state == PHStateError || !status.length) ? stateName : status;
    PHSetLabelText(self.stateLabel, headline);
    self.stateLabel.textColor = showErrorDetail ? UIColor.systemRedColor : UIColor.labelColor;
    self.stateLabel.accessibilityLabel = [NSString stringWithFormat:@"状态：%@", headline];
    PHSetLabelText(self.statusLabel, showErrorDetail ? status : @"");
    self.statusLabel.hidden = !showErrorDetail;

    BOOL busy = (state == PHStateStarting || state == PHStateStopping);
    if (busy) {
        [self.busyView startAnimating];
    } else {
        [self.busyView stopAnimating];
    }

    BOOL shown = (state == PHStateStarting || state == PHStateRunning || state == PHStateStopping);
    self.suppressToggleAction = YES;
    self.toggle.on = shown;
    self.suppressToggleAction = NO;

    self.touchMode.selectedSegmentIndex = control.isInteractive ? 0 : 1;
    self.touchMode.enabled = !busy;
    self.toggle.enabled = !busy;
    self.restartButton.enabled = !busy && (state == PHStateRunning || state == PHStateError);
    self.stopButton.enabled = !busy && (state == PHStateRunning || state == PHStateStarting ||
                                        state == PHStateError);
    self.resetButton.enabled = !busy;
    for (UISlider *slider in @[ self.sizeSlider, self.xSlider, self.ySlider, self.fpsSlider ]) {
        slider.enabled = !busy;
    }

    // A refresh must not undo a value the user just moved while its apply is
    // still on its way out.
    if (!self.applyPending) {
        PHSettings settings = control.settings;
        if (!self.sizeSlider.isTracking) self.sizeSlider.value = (float)settings.size;
        if (!self.xSlider.isTracking) self.xSlider.value = (float)(settings.x * 100.0);
        if (!self.ySlider.isTracking) self.ySlider.value = (float)(settings.y * 100.0);
        if (!self.fpsSlider.isTracking) self.fpsSlider.value = (float)settings.fps;
    }

    [self updateValueLabels];
    [self updateCharacterButton];
    [self updateMoodButton];
    [self layoutPreview];
    [self animatePreviewForce:NO];
    [self updatePreviewAccessibility];

    if (self.hasReloaded && state != self.lastState) {
        [self announceState:state];
    }
    self.hasReloaded = YES;
    self.lastState = state;
}

- (void)announceState:(PHState)state {
    if (!UIAccessibilityIsVoiceOverRunning()) {
        return;
    }
    NSString *text = PHStateName(state);
    NSString *status = self.statusLabel.hidden ? nil : self.statusLabel.text;
    if (status.length && ![status isEqualToString:text]) {
        text = [NSString stringWithFormat:@"%@，%@", text, status];
    }
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
}

#pragma mark - Actions

- (void)toggleChanged:(UISwitch *)sender {
    if (self.suppressToggleAction) {
        return;
    }
    // Only re-read when the control already moved, so a switch the user just
    // flipped never snaps back while start/stop is still settling.
    PHState before = self.control.state;
    if (sender.isOn) {
        [self.control start];
    } else {
        [self.control stop];
    }
    if (self.control.state != before) {
        [self reloadFromControl];
    }
}

- (void)modeChanged:(UISegmentedControl *)sender {
    if (self.applyPending) [self applyNow];
    self.control.interactive = sender.selectedSegmentIndex == 0;
}

- (void)restartTapped {
    PHState before = self.control.state;
    [self.control restart];
    if (self.control.state != before) {
        [self reloadFromControl];
    }
}

- (void)stopTapped {
    PHState before = self.control.state;
    [self.control stop];
    if (self.control.state != before) {
        [self reloadFromControl];
    }
}

- (void)resetTapped {
    PHSettings defaults = PHDefaultSettings();

    self.sizeSlider.value = (float)defaults.size;
    self.xSlider.value = (float)(defaults.x * 100.0);
    self.ySlider.value = (float)(defaults.y * 100.0);
    self.fpsSlider.value = (float)defaults.fps;

    [self updateValueLabels];
    [self layoutPreview];
    [self animatePreviewForce:NO];
    [self updatePreviewAccessibility];
    [self applyNow];

    if (UIAccessibilityIsVoiceOverRunning()) {
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, @"已恢复默认设置");
    }
}

- (void)sliderValueChanged:(UISlider *)sender {
    [self updateValueLabels];
    if (sender == self.sizeSlider) {
        [self layoutPreview];
    }
    if (sender == self.fpsSlider) {
        [self animatePreviewForce:NO];
    }
    [self updatePreviewAccessibility];
    [self scheduleApply];
}

- (void)sliderEditingEnded:(UISlider *)sender {
    [self applyNow];
}

#pragma mark - Settings

- (PHSettings)settingsFromSliders {
    PHSettings settings = self.control.settings;
    settings.size = round(self.sizeSlider.value);
    settings.x = round(self.xSlider.value) / 100.0;
    settings.y = round(self.ySlider.value) / 100.0;
    settings.fps = round(self.fpsSlider.value);
    return settings;
}

- (void)scheduleApply {
    if (self.applyPending) return;
    self.applyPending = YES;
    self.applyGeneration += 1;
    NSUInteger token = self.applyGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(PHApplyDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        RootViewController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.applyGeneration != token) {
            return;
        }
        [strongSelf applyNow];
    });
}

- (void)applyNow {
    self.applyPending = NO;
    self.applyGeneration += 1;

    PHSettings settings = [self settingsFromSliders];
    if (self.hasApplied && PHSameSettings(settings, self.lastApplied)) {
        return;
    }
    self.hasApplied = YES;
    self.lastApplied = settings;
    [self.control applySettings:settings];
}

- (void)updateValueLabels {
    int size = (int)lroundf(self.sizeSlider.value);
    int x = (int)lroundf(self.xSlider.value);
    int y = (int)lroundf(self.ySlider.value);
    int fps = (int)lroundf(self.fpsSlider.value);

    PHSetLabelText(self.sizeValueLabel, [NSString stringWithFormat:@"%d pt", size]);
    PHSetLabelText(self.xValueLabel, [NSString stringWithFormat:@"%d%%", x]);
    PHSetLabelText(self.yValueLabel, [NSString stringWithFormat:@"%d%%", y]);
    PHSetLabelText(self.fpsValueLabel, [NSString stringWithFormat:@"%d FPS", fps]);

    self.sizeSlider.accessibilityValue = [NSString stringWithFormat:@"%d 点", size];
    self.xSlider.accessibilityValue = [NSString stringWithFormat:@"%d%%", x];
    self.ySlider.accessibilityValue = [NSString stringWithFormat:@"%d%%", y];
    self.fpsSlider.accessibilityValue = [NSString stringWithFormat:@"%d 帧每秒", fps];
}

#pragma mark - Preview

- (void)layoutPreview {
    CGRect bounds = self.previewBox.bounds;
    if (CGRectGetWidth(bounds) <= 0 || CGRectGetHeight(bounds) <= 0) {
        return;
    }

    UIWindow *window = self.previewBox.window;
    CGFloat scale = (window.screen ?: UIScreen.mainScreen).scale;
    CGFloat available = MIN(CGRectGetWidth(bounds), CGRectGetHeight(bounds)) - 16;
    if (scale <= 0 || available < 1) return;
    CGFloat side = round(MIN((CGFloat)lroundf(self.sizeSlider.value), available) * scale) / scale;
    CGPoint origin = CGPointMake(CGRectGetMidX(bounds) - side/2, CGRectGetMidY(bounds) - side/2);
    if (window) origin = [self.previewBox convertPoint:origin toView:window];
    origin = CGPointMake(round(origin.x * scale) / scale, round(origin.y * scale) / scale);
    if (window) origin = [self.previewBox convertPoint:origin fromView:window];
    CGRect frame = (CGRect){origin, {side, side}};
    if (CGRectEqualToRect(frame, self.catLayer.frame) && self.catLayer.contentsScale == scale) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.catLayer.contentsScale = scale;
    self.catLayer.frame = frame;
    [CATransaction commit];
    [self animatePreviewForce:NO];
}

- (void)animatePreviewForce:(BOOL)force {
    if (!self.catLayer) {
        return;
    }
    double fps = round(self.fpsSlider.value);
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    PHMood mood = [self displayedMood];
    PHCharacter character = self.control.character;
    PHCharacterEdge edge = (PHCharacterEdge)(NSInteger)self.control.settings.edge;
    NSInteger signature = (character * PHMoodCount + mood) * 3 + edge;
    size_t pixels = PHSpritePixelSide(self.catLayer);
    if (!force && fabs(fps - self.previewFPS) < 0.5 && reduceMotion == self.previewReduceMotion &&
        signature == self.previewMood && pixels == self.previewPixels) {
        return;
    }
    self.previewPixels = pixels;
    self.previewFPS = fps;
    self.previewReduceMotion = reduceMotion;
    self.previewMood = signature;
    PHAnimateCharacter(self.catLayer, character, mood, fps, reduceMotion, edge);
}

- (void)updatePreviewAccessibility {
    int size = (int)lroundf(self.sizeSlider.value);
    int fps = (int)lroundf(self.fpsSlider.value);
    NSString *display = self.control.agentMood == PHMoodCount ? PHMoodName([self selectedMood])
                       : [NSString stringWithFormat:@"Agent，%@", PHAgentStateTitle(self.control.agentMood)];
    NSMutableString *value = [NSMutableString stringWithFormat:@"%@，%@，大小 %d 点，帧率 %d 帧每秒",
                              PHCharacterName(self.control.character), display, size, fps];
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [value appendString:@"，减弱动态效果已开启，显示静止画面"];
    }
    self.previewBox.accessibilityValue = value;
}

- (void)reduceMotionDidChange:(NSNotification *)note {
    [self animatePreviewForce:YES];
    [self updatePreviewAccessibility];
}

#pragma mark - Refresh

- (void)startRefreshing {
    if (self.refreshTimer || !self.appeared ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        return;
    }
    [self.control refresh];

    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:PHRefreshInterval
                                                     repeats:YES
                                                       block:^(__unused NSTimer *tick) {
        [weakSelf.control refresh];
    }];
    timer.tolerance = 0.3;
    self.refreshTimer = timer;
}

- (void)stopRefreshing {
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
}

- (void)applicationWillResignActive:(NSNotification *)note {
    [self stopRefreshing];
}

- (void)applicationDidBecomeActive:(NSNotification *)note {
    if (self.appeared) {
        [self reloadFromControl];
        [self startRefreshing];
    }
}

@end
