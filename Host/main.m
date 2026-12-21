#import <Cocoa/Cocoa.h>
#import <signal.h>

// Host application: a small settings window for the Quick Look extension.
// It edits config.json (python_path + show_metadata) in the app's
// Application Support directory.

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
@property(nonatomic, strong) NSButton *showMetadataCheckbox;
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

- (void)saveConfig:(id)sender {
    NSString *pythonPath = [self.pythonPathField.stringValue
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *expandedPath = [pythonPath stringByExpandingTildeInPath];

    if (pythonPath.length > 0 && ![self isExecutableFile:expandedPath]) {
        [self setStatus:@"未保存：该路径不存在，或不是可执行文件。请填写 Python 解释器的绝对路径。"
                isError:YES];
        return;
    }

    NSMutableDictionary *config = [self loadConfig];
    if (pythonPath.length > 0) {
        config[@"python_path"] = pythonPath;
    } else {
        [config removeObjectForKey:@"python_path"];
    }
    config[@"show_metadata"] = @(self.showMetadataCheckbox.state == NSControlStateValueOn);

    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:config
                                                   options:NSJSONWritingPrettyPrinted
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

- (void)buildWindow {
    NSRect contentRect = NSMakeRect(0, 0, 560, 210);
    NSWindowStyleMask style = NSWindowStyleMaskTitled
        | NSWindowStyleMaskClosable
        | NSWindowStyleMaskMiniaturizable;
    self.window = [[NSWindow alloc] initWithContentRect:contentRect
                                              styleMask:style
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"DTA Parquet Quick Look";
    self.window.releasedWhenClosed = NO;

    NSView *content = self.window.contentView;

    NSTextField *pythonLabel = [NSTextField labelWithString:@"Python 解释器路径:"];
    pythonLabel.frame = NSMakeRect(20, 168, 200, 17);
    [content addSubview:pythonLabel];

    self.pythonPathField = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 136, 430, 24)];
    self.pythonPathField.placeholderString = @"/path/to/python";
    [content addSubview:self.pythonPathField];

    NSButton *browseButton = [NSButton buttonWithTitle:@"浏览…"
                                                target:self
                                                action:@selector(browsePython:)];
    browseButton.frame = NSMakeRect(458, 134, 82, 28);
    browseButton.bezelStyle = NSBezelStyleRounded;
    [content addSubview:browseButton];

    self.showMetadataCheckbox = [NSButton buttonWithTitle:@"显示元数据（变量标签、值标签、数据标签）"
                                                   target:nil
                                                   action:nil];
    [self.showMetadataCheckbox setButtonType:NSButtonTypeSwitch];
    self.showMetadataCheckbox.frame = NSMakeRect(20, 96, 520, 20);
    [content addSubview:self.showMetadataCheckbox];

    self.saveButton = [NSButton buttonWithTitle:@"保存"
                                         target:self
                                         action:@selector(saveConfig:)];
    self.saveButton.frame = NSMakeRect(20, 24, 100, 32);
    self.saveButton.bezelStyle = NSBezelStyleRounded;
    [content addSubview:self.saveButton];

    self.statusLabel = [NSTextField labelWithString:@""];
    self.statusLabel.frame = NSMakeRect(130, 10, 410, 60);
    self.statusLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [content addSubview:self.statusLabel];

    // Load current values from config.json.
    NSMutableDictionary *config = [self loadConfig];
    id pythonPath = config[@"python_path"];
    if ([pythonPath isKindOfClass:[NSString class]]) {
        self.pythonPathField.stringValue = pythonPath;
    }
    id showMetadata = config[@"show_metadata"];
    BOOL show = YES;
    if ([showMetadata isKindOfClass:[NSNumber class]]) {
        show = [showMetadata boolValue];
    }
    self.showMetadataCheckbox.state = show ? NSControlStateValueOn : NSControlStateValueOff;

    [self.window center];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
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
