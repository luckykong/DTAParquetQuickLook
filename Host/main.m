#import <Cocoa/Cocoa.h>
#import <signal.h>
#import "../Shared/PreviewSettings.h"

// Host application: the settings window for the Quick Look extension. It edits
// config.json in the app's Application Support directory.

static NSString * const AppSupportName = @"DTA Parquet Quick Look";
static const NSTimeInterval PythonCheckTimeout = 30;

// Imports what data_preview.py needs and prints one JSON object that maps each
// module to its version, or to null when it cannot be imported.
static NSString * const PythonCheckScript =
    @"import importlib, json\n"
     "result = {}\n"
     "for name in ('pandas', 'pyarrow'):\n"
     "    try:\n"
     "        module = importlib.import_module(name)\n"
     "        if name == 'pyarrow':\n"
     "            importlib.import_module('pyarrow.parquet')\n"
     "        result[name] = str(module.__version__)\n"
     "    except Exception:\n"
     "        result[name] = None\n"
     "print('\\n' + json.dumps(result))\n";

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSTextField *pythonPathField;
// Controls by config.json key.
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSTextField *> *numberFields;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSButton *> *checkboxes;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSPopUpButton *> *popUps;
@property(nonatomic, strong) NSButton *saveButton;
@property(nonatomic, strong) NSTextField *statusLabel;
@end

@implementation AppDelegate

- (NSString *)configDirectory {
    return [NSHomeDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"Library/Application Support/%@", AppSupportName]];
}

- (NSString *)configPath {
    return [[self configDirectory] stringByAppendingPathComponent:@"config.json"];
}

- (NSMutableDictionary *)loadConfig {
    NSData *data = [NSData dataWithContentsOfFile:[self configPath]];
    if (data == nil) return [NSMutableDictionary dictionary];
    NSError *error = nil;
    id object = [NSJSONSerialization JSONObjectWithData:data
                                                options:NSJSONReadingMutableContainers
                                                  error:&error];
    if (error != nil || ![object isKindOfClass:[NSMutableDictionary class]]) {
        return [NSMutableDictionary dictionary];
    }
    return (NSMutableDictionary *)object;
}

- (void)setStatus:(NSString *)text isError:(BOOL)isError {
    self.statusLabel.stringValue = text;
    self.statusLabel.textColor = isError ? [NSColor systemRedColor]
                                         : [NSColor secondaryLabelColor];
}

- (BOOL)isExecutableFile:(NSString *)path {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    return path.isAbsolutePath
        && [fileManager fileExistsAtPath:path isDirectory:&isDirectory]
        && !isDirectory
        && [fileManager isExecutableFileAtPath:path];
}

// Run PythonCheckScript with the given interpreter. Blocks until it finishes or
// times out, so call it off the main thread. Returns the message to display.
- (NSString *)checkPythonAtPath:(NSString *)path usable:(BOOL *)usable {
    *usable = NO;

    NSTask *task = [[NSTask alloc] init];
    NSPipe *outputPipe = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = @[@"-c", PythonCheckScript];
    // "-c" puts the working directory on sys.path; keep it neutral.
    task.currentDirectoryURL = [NSURL fileURLWithPath:@"/"];
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    task.standardOutput = outputPipe;
    task.standardError = [NSFileHandle fileHandleWithNullDevice];

    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        return [NSString stringWithFormat:@"已保存，但无法运行该解释器：%@",
                launchError.localizedDescription];
    }

    __block BOOL timedOut = NO;
    dispatch_block_t onTimeout = dispatch_block_create(0, ^{
        timedOut = YES;
        kill(task.processIdentifier, SIGKILL);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(PythonCheckTimeout * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), onTimeout);
    NSData *output = [outputPipe.fileHandleForReading readDataToEndOfFile];
    dispatch_block_cancel(onTimeout);
    [task waitUntilExit];

    if (timedOut) {
        return @"已保存，但检查 pandas 和 pyarrow 超时，请确认该解释器能正常运行。";
    }

    NSString *text = [[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding];
    NSString *lastLine = [[text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]]
        componentsSeparatedByString:@"\n"].lastObject;
    NSData *json = [lastLine dataUsingEncoding:NSUTF8StringEncoding];
    id result = json.length > 0
        ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil]
        : nil;
    if (task.terminationStatus != 0 || ![result isKindOfClass:[NSDictionary class]]) {
        return @"已保存，但该文件不能作为 Python 3 解释器正常运行，请检查路径。";
    }

    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSString *name in @[@"pandas", @"pyarrow"]) {
        if (![result[name] isKindOfClass:[NSString class]]) [missing addObject:name];
    }
    if (missing.count > 0) {
        return [NSString stringWithFormat:
            @"已保存，但该 Python 无法导入 %@。使用 uv、venv 等虚拟环境时，"
             "请填写环境目录内的 bin/python，不要填写它指向的真实路径。",
            [missing componentsJoinedByString:@" 和 "]];
    }

    *usable = YES;
    return [NSString stringWithFormat:
        @"已保存（pandas %@，pyarrow %@）。关闭并重新打开预览窗口后生效。",
        result[@"pandas"], result[@"pyarrow"]];
}

#pragma mark - Settings and controls

- (NSString *)textForNumber:(double)number {
    return [NSString stringWithFormat:@"%.10g", number];
}

// Fill the controls from a config dictionary; missing or invalid entries show
// their defaults, so an empty dictionary restores all of them.
- (void)showSettings:(NSDictionary *)config {
    for (NSString *key in self.numberFields) {
        self.numberFields[key].stringValue =
            [self textForNumber:PreviewNumberValue(config, key)];
    }

#define SHOW_BOOL(key, defaultValue) { \
        id value = config[@#key]; \
        BOOL on = [value respondsToSelector:@selector(boolValue)] \
            ? [value boolValue] : defaultValue; \
        self.checkboxes[@#key].state = on ? NSControlStateValueOn : NSControlStateValueOff; \
    }
    PREVIEW_BOOL_SETTINGS(SHOW_BOOL)
#undef SHOW_BOOL

#define SHOW_CHOICE(key, defaultValue) { \
        NSPopUpButton *popUp = self.popUps[@#key]; \
        id value = config[@#key]; \
        NSInteger index = value != nil ? [popUp indexOfItemWithRepresentedObject:value] : -1; \
        if (index < 0) index = [popUp indexOfItemWithRepresentedObject:@defaultValue]; \
        [popUp selectItemAtIndex:index]; \
    }
    PREVIEW_CHOICE_SETTINGS(SHOW_CHOICE)
#undef SHOW_CHOICE

    [self updateDependentControls:nil];
}

// Read and validate the controls. On failure, explain it in the status label,
// focus the field, and return nil.
- (NSDictionary *)settingsFromControls {
    NSMutableDictionary *settings = [NSMutableDictionary dictionary];
    for (NSUInteger index = 0; index < PreviewNumberSettingCount; index++) {
        PreviewNumberSetting setting = PreviewNumberSettings[index];
        NSString *key = @(setting.key);
        NSTextField *field = self.numberFields[key];
        NSString *text = [[field.stringValue
            stringByReplacingOccurrencesOfString:@"," withString:@""]
            stringByReplacingOccurrencesOfString:@"，" withString:@""];

        double number = 0;
        NSScanner *scanner = [NSScanner scannerWithString:text];
        BOOL valid = [scanner scanDouble:&number] && scanner.atEnd
            && number >= setting.minimum && number <= setting.maximum
            && (!setting.isInteger || number == floor(number));
        if (!valid) {
            [self setStatus:[NSString stringWithFormat:@"未保存：“%@”应为 %@ 到 %@ 之间的%@。",
                             field.accessibilityLabel,
                             [self textForNumber:setting.minimum],
                             [self textForNumber:setting.maximum],
                             setting.isInteger ? @"整数" : @"数字"]
                    isError:YES];
            [self.window makeFirstResponder:field];
            return nil;
        }
        settings[key] = setting.isInteger ? @((long long)number) : @(number);
    }

    if ([settings[@"initial_rows"] doubleValue] > [settings[@"extended_rows"] doubleValue]) {
        [self setStatus:@"未保存：“默认显示行数”不能大于“大文件最多读取行数”。" isError:YES];
        [self.window makeFirstResponder:self.numberFields[@"initial_rows"]];
        return nil;
    }

    for (NSString *key in self.checkboxes) {
        BOOL on = self.checkboxes[key].state == NSControlStateValueOn;
        settings[key] = on ? @YES : @NO; // true/false in the JSON, not 1/0
    }
    for (NSString *key in self.popUps) {
        settings[key] = self.popUps[key].selectedItem.representedObject;
    }
    return settings;
}

- (void)updateDependentControls:(id)sender {
    self.popUps[@"value_label_mode"].enabled =
        self.checkboxes[@"show_metadata"].state == NSControlStateValueOn;
    self.numberFields[@"stats_top_n"].enabled =
        self.checkboxes[@"show_stats"].state == NSControlStateValueOn;
}

- (void)restoreDefaults:(id)sender {
    [self showSettings:@{}];
    [self setStatus:@"已填入默认值（Python 路径不变），点“保存”后生效。" isError:NO];
}

- (void)saveConfig:(id)sender {
    NSString *pythonPath = [self.pythonPathField.stringValue
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *expandedPath = [pythonPath stringByExpandingTildeInPath];

    if (pythonPath.length > 0 && ![self isExecutableFile:expandedPath]) {
        [self setStatus:@"未保存：该路径不存在，或不是可执行文件。请填写 Python 解释器的绝对路径。"
                isError:YES];
        return;
    }

    NSDictionary *settings = [self settingsFromControls];
    if (settings == nil) return; // the status label says what is wrong

    NSMutableDictionary *config = [self loadConfig];
    [config addEntriesFromDictionary:settings];
    if (pythonPath.length > 0) {
        config[@"python_path"] = pythonPath;
    } else {
        [config removeObjectForKey:@"python_path"];
    }

    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:config
                                                   options:NSJSONWritingPrettyPrinted
                                                         | NSJSONWritingSortedKeys
                                                         | NSJSONWritingWithoutEscapingSlashes
                                                     error:&error];
    if (data == nil) {
        [self setStatus:[NSString stringWithFormat:@"保存失败: %@", error.localizedDescription]
                isError:YES];
        return;
    }

    NSFileManager *fileManager = [NSFileManager defaultManager];
    [fileManager createDirectoryAtPath:[self configDirectory]
           withIntermediateDirectories:YES
                            attributes:nil
                                 error:nil];
    BOOL ok = [data writeToFile:[self configPath] options:NSDataWritingAtomic error:&error];
    if (!ok) {
        [self setStatus:[NSString stringWithFormat:@"保存失败: %@", error.localizedDescription]
                isError:YES];
        return;
    }
    if (pythonPath.length == 0) {
        [self setStatus:@"已保存。关闭并重新打开预览窗口后生效。" isError:NO];
        return;
    }

    // The settings are already on disk; the check only reports whether the
    // chosen interpreter can render previews.
    [self setStatus:@"已保存，正在检查 pandas 和 pyarrow…" isError:NO];
    self.saveButton.enabled = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL usable = NO;
        NSString *message = [self checkPythonAtPath:expandedPath usable:&usable];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setStatus:message isError:!usable];
            self.saveButton.enabled = YES;
        });
    });
}

- (void)browsePython:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    // Keep symlinks: a virtual environment's bin/python links to a shared
    // interpreter that does not have the environment's packages.
    panel.resolvesAliases = NO;
    panel.title = @"选择 Python 解释器";
    panel.prompt = @"选择";
    if ([panel runModal] == NSModalResponseOK) {
        self.pythonPathField.stringValue = panel.URL.path;
    }
}

#pragma mark - Window

- (NSTextField *)hint:(NSString *)text {
    NSTextField *label = [NSTextField labelWithString:text];
    label.textColor = [NSColor secondaryLabelColor];
    return label;
}

- (NSView *)row:(NSArray<NSView *> *)views {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = NSLayoutAttributeFirstBaseline;
    stack.spacing = 6;
    return stack;
}

- (NSTextField *)numberField:(NSString *)key name:(NSString *)name {
    PreviewNumberSetting setting = PreviewNumberSettingForKey(key);
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.alignment = NSTextAlignmentRight;
    field.accessibilityLabel = name;
    field.toolTip = [NSString stringWithFormat:@"可填 %@ 到 %@，默认 %@",
                     [self textForNumber:setting.minimum],
                     [self textForNumber:setting.maximum],
                     [self textForNumber:setting.defaultValue]];
    [field.widthAnchor constraintEqualToConstant:70].active = YES;
    self.numberFields[key] = field;
    return field;
}

- (NSButton *)checkbox:(NSString *)key title:(NSString *)title {
    NSButton *checkbox = [NSButton checkboxWithTitle:title
                                              target:self
                                              action:@selector(updateDependentControls:)];
    self.checkboxes[key] = checkbox;
    return checkbox;
}

- (NSPopUpButton *)popUp:(NSString *)key
                    name:(NSString *)name
                 choices:(NSArray<NSArray<NSString *> *> *)choices {
    NSPopUpButton *popUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (NSArray<NSString *> *choice in choices) {
        [popUp addItemWithTitle:choice[1]];
        popUp.lastItem.representedObject = choice[0];
    }
    popUp.accessibilityLabel = name;
    self.popUps[key] = popUp;
    return popUp;
}

- (void)addRow:(NSString *)title view:(NSView *)view toGrid:(NSGridView *)grid {
    NSView *label = title.length > 0 ? [NSTextField labelWithString:title]
                                     : NSGridCell.emptyContentView;
    [grid addRowWithViews:@[label, view]];
}

- (void)addSeparatorToGrid:(NSGridView *)grid {
    NSBox *line = [[NSBox alloc] init];
    line.boxType = NSBoxSeparator;
    NSGridRow *row = [grid addRowWithViews:@[line]];
    [row mergeCellsInRange:NSMakeRange(0, 2)];
    row.topPadding = 6;
    row.bottomPadding = 6;
    [row cellAtIndex:0].xPlacement = NSGridCellPlacementFill;
}

- (void)buildWindow {
    self.numberFields = [NSMutableDictionary dictionary];
    self.checkboxes = [NSMutableDictionary dictionary];
    self.popUps = [NSMutableDictionary dictionary];

    NSWindowStyleMask style = NSWindowStyleMaskTitled
        | NSWindowStyleMaskClosable
        | NSWindowStyleMaskMiniaturizable;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 640, 600)
                                              styleMask:style
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"DTA Parquet Quick Look";
    self.window.releasedWhenClosed = NO;

    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 8;
    grid.columnSpacing = 10;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;

    // General
    self.pythonPathField = [NSTextField textFieldWithString:@""];
    self.pythonPathField.placeholderString = @"/path/to/env/bin/python";
    self.pythonPathField.accessibilityLabel = @"Python 解释器";
    self.pythonPathField.lineBreakMode = NSLineBreakByTruncatingHead;
    [self.pythonPathField.widthAnchor constraintEqualToConstant:380].active = YES;
    NSButton *browseButton = [NSButton buttonWithTitle:@"浏览…"
                                                target:self
                                                action:@selector(browsePython:)];
    [self addRow:@"Python 解释器：" view:[self row:@[self.pythonPathField, browseButton]]
          toGrid:grid];
    [self addRow:@"渲染超时：" view:[self row:@[
        [self numberField:@"timeout_seconds" name:@"渲染超时"], [self hint:@"秒"]]]
          toGrid:grid];
    [self addSeparatorToGrid:grid];

    // Rows
    [self addRow:@"默认显示：" view:[self row:@[
        [self hint:@"前"], [self numberField:@"initial_rows" name:@"默认显示行数"],
        [self hint:@"行"]]] toGrid:grid];
    [self addRow:@"大文件最多读取：" view:[self row:@[
        [self hint:@"前"], [self numberField:@"extended_rows" name:@"大文件最多读取行数"],
        [self hint:@"行"]]] toGrid:grid];
    [self addRow:@"可显示全部数据：" view:[self row:@[
        [self hint:@"不超过"], [self numberField:@"max_full_rows" name:@"显示全部数据的行数上限"],
        [self hint:@"行，且不超过"],
        [self numberField:@"max_full_cells" name:@"显示全部数据的单元格上限"],
        [self hint:@"个单元格"]]] toGrid:grid];
    [self addSeparatorToGrid:grid];

    // Cells and metadata
    [self addRow:@"数字精度：" view:[self row:@[
        [self numberField:@"significant_digits" name:@"数字精度"],
        [self hint:@"位有效数字（整数部分始终完整显示）"]]] toGrid:grid];
    [self addRow:@"文本宽度：" view:[self row:@[
        [self numberField:@"max_text_width" name:@"文本宽度"],
        [self hint:@"个英文字符，超出部分悬停查看"]]] toGrid:grid];
    [self addRow:@"" view:[self checkbox:@"highlight_missing" title:@"突出显示缺失值和空值"]
          toGrid:grid];
    [self addRow:@"" view:[self checkbox:@"show_metadata"
                                   title:@"显示元数据（变量标签、值标签、数据标签）"]
          toGrid:grid];
    [self addRow:@"有值标签的单元格：" view:[self popUp:@"value_label_mode"
                                        name:@"有值标签的单元格"
                                     choices:@[
        @[@"code", @"显示数值，悬停查看标签"],
        @[@"label", @"显示标签，悬停查看数值"],
        @[@"both", @"同时显示数值和标签"],
    ]] toGrid:grid];
    [self addSeparatorToGrid:grid];

    // Statistics panel
    [self addRow:@"" view:[self checkbox:@"show_stats" title:@"显示列统计面板（点击列名查看）"]
          toGrid:grid];
    [self addRow:@"取值分布：" view:[self row:@[
        [self hint:@"列出前"], [self numberField:@"stats_top_n" name:@"取值分布"],
        [self hint:@"个最常见的值"]]] toGrid:grid];
    [self addSeparatorToGrid:grid];

    // Appearance
    [self addRow:@"外观：" view:[self popUp:@"theme" name:@"外观" choices:@[
        @[@"auto", @"跟随系统"], @[@"light", @"浅色"], @[@"dark", @"深色"],
    ]] toGrid:grid];
    [self addRow:@"表格字号：" view:[self row:@[
        [self numberField:@"font_size" name:@"表格字号"], [self hint:@"像素"]]] toGrid:grid];
    [self addRow:@"预览窗口：" view:[self row:@[
        [self hint:@"宽"], [self numberField:@"window_width" name:@"预览窗口宽度"],
        [self hint:@"高"], [self numberField:@"window_height" name:@"预览窗口高度"]]]
          toGrid:grid];

    // Status and buttons
    self.statusLabel = [NSTextField wrappingLabelWithString:@""];
    self.statusLabel.selectable = NO;
    NSButton *defaultsButton = [NSButton buttonWithTitle:@"恢复默认"
                                                  target:self
                                                  action:@selector(restoreDefaults:)];
    self.saveButton = [NSButton buttonWithTitle:@"保存"
                                         target:self
                                         action:@selector(saveConfig:)];
    self.saveButton.keyEquivalent = @"\r";

    NSView *content = self.window.contentView;
    for (NSView *view in @[grid, self.statusLabel, defaultsButton, self.saveButton]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [grid.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [grid.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [grid.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [self.statusLabel.topAnchor constraintEqualToAnchor:grid.bottomAnchor constant:16],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:grid.leadingAnchor],
        // Room for three lines, so that messages do not resize the window.
        [self.statusLabel.heightAnchor constraintEqualToConstant:50],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14],
        [defaultsButton.leadingAnchor constraintEqualToAnchor:self.statusLabel.trailingAnchor
                                                     constant:12],
        [defaultsButton.centerYAnchor constraintEqualToAnchor:self.saveButton.centerYAnchor],
        [self.saveButton.leadingAnchor constraintEqualToAnchor:defaultsButton.trailingAnchor
                                                      constant:8],
        [self.saveButton.trailingAnchor constraintEqualToAnchor:grid.trailingAnchor],
        [self.saveButton.topAnchor constraintEqualToAnchor:self.statusLabel.topAnchor],
    ]];
    [self.statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                               forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSMutableDictionary *config = [self loadConfig];
    id pythonPath = config[@"python_path"];
    if ([pythonPath isKindOfClass:[NSString class]]) {
        self.pythonPathField.stringValue = pythonPath;
    }
    [self showSettings:config];

    [content layoutSubtreeIfNeeded];
    [self.window setContentSize:content.fittingSize];
    [self.window center];
}

// Without a menu bar, Command-C/V/A/W/Q do nothing in the window.
- (void)buildMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenu *appMenu = [[NSMenu alloc] init];
    [appMenu addItemWithTitle:@"退出 DTA Parquet Quick Look"
                       action:@selector(terminate:) keyEquivalent:@"q"];
    [mainMenu addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = appMenu;

    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"编辑"];
    [editMenu addItemWithTitle:@"撤销" action:@selector(undo:) keyEquivalent:@"z"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    [mainMenu addItemWithTitle:@"编辑" action:nil keyEquivalent:@""].submenu = editMenu;

    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"窗口"];
    [windowMenu addItemWithTitle:@"关闭" action:@selector(performClose:) keyEquivalent:@"w"];
    [mainMenu addItemWithTitle:@"窗口" action:nil keyEquivalent:@""].submenu = windowMenu;

    NSApp.mainMenu = mainMenu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self buildMenu];
    [self buildWindow];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
