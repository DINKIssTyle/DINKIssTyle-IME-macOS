#import "PreferencesApp/DKSTUpdateLoader.h"
#import "DKSTSettingsViewControllers.h"
#import "DKSTConstants.h"
#import "DKSTShortcutRecorder.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@protocol DKSTApplicationDropTarget <NSObject>
- (BOOL)canAcceptApplicationDrag:(id<NSDraggingInfo>)draggingInfo;
- (BOOL)acceptApplicationDrag:(id<NSDraggingInfo>)draggingInfo;
@end

@interface DKSTCompatibilityViewController () <DKSTApplicationDropTarget,
                                               NSWindowDelegate>
@end

@interface DKSTApplicationDropTableView : NSTableView
@property(nonatomic, assign) id<DKSTApplicationDropTarget>
    applicationDropTarget;
@end

@implementation DKSTApplicationDropTableView

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
  return [_applicationDropTarget canAcceptApplicationDrag:sender]
             ? NSDragOperationCopy
             : NSDragOperationNone;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
  return [self draggingEntered:sender];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
  return [_applicationDropTarget canAcceptApplicationDrag:sender];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
  return [_applicationDropTarget acceptApplicationDrag:sender];
}

@end

// Helper to get shared defaults
static NSUserDefaults *sharedDefaults() {
  static NSUserDefaults *suiteDefaults = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    suiteDefaults = [[NSUserDefaults alloc] initWithSuiteName:kDKSTBundleID];
    [suiteDefaults registerDefaults:@{
      kDKSTEnableMoaJjikiKey : @YES,
      kDKSTFullCharacterDeleteKey : @NO,
      kDKSTEnableHanjaKey : @YES,
      kDKSTUseAppleHanjaDictionaryKey : @YES,
      kDKSTEnableCustomShiftKey : @NO,
      kDKSTUseMarkedTextForAllAppsKey : @NO,
      kDKSTMarkedTextAppBundleIDsKey : DKSTDefaultMarkedTextAppBundleIDs()
    }];
  });
  return suiteDefaults;
}

static void DKSTPublishUserPreferences(void) {
  [sharedDefaults() synchronize];
  [[NSDistributedNotificationCenter defaultCenter]
      postNotificationName:kDKSTUserDefaultsDidChangeNotification
                    object:nil
                  userInfo:nil
        deliverImmediately:YES];
}

static NSString *DKSTShellSingleQuotedString(NSString *value) {
  NSString *escaped = [value stringByReplacingOccurrencesOfString:@"'"
                                                       withString:@"'\\''"];
  return [NSString stringWithFormat:@"'%@'", escaped];
}

static NSString *DKSTAppleScriptDoubleQuotedString(NSString *value) {
  NSString *escaped = [value stringByReplacingOccurrencesOfString:@"\\"
                                                       withString:@"\\\\"];
  escaped = [escaped stringByReplacingOccurrencesOfString:@"\""
                                               withString:@"\\\""];
  return escaped;
}

static BOOL DKSTDictionaryEntryIsSeparator(NSDictionary *entry) {
  return [[entry objectForKey:@"separator"] boolValue] ||
         [[entry objectForKey:@"trigger"] isEqualToString:@"###DKST"];
}

static NSString *DKSTNormalizedDictionaryValues(NSString *values) {
  if (![values isKindOfClass:[NSString class]]) {
    return @"";
  }

  NSString *normalized = [values stringByReplacingOccurrencesOfString:@", "
                                                           withString:@","];
  normalized = [normalized stringByReplacingOccurrencesOfString:@" ,"
                                                     withString:@","];

  NSArray *parts = [normalized componentsSeparatedByString:@","];
  NSMutableArray *unique = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet set];
  NSCharacterSet *whitespace = [NSCharacterSet whitespaceCharacterSet];
  for (NSString *part in parts) {
    NSString *trimmed = [part stringByTrimmingCharactersInSet:whitespace];
    if ([trimmed length] > 0 && ![seen containsObject:trimmed]) {
      [seen addObject:trimmed];
      [unique addObject:trimmed];
    }
  }
  return [unique componentsJoinedByString:@","];
}

static NSMutableArray *DKSTCopyMarkedTextBundleIDsForSettings(void) {
  NSArray *saved =
      [sharedDefaults() arrayForKey:kDKSTMarkedTextAppBundleIDsKey];
  if (![saved count]) {
    saved = DKSTDefaultMarkedTextAppBundleIDs();
  }

  NSMutableArray *result = [[NSMutableArray alloc] init];
  NSCharacterSet *whitespace =
      [NSCharacterSet whitespaceAndNewlineCharacterSet];
  for (id object in saved) {
    if (![object isKindOfClass:[NSString class]]) {
      continue;
    }
    NSString *bundleID = [object stringByTrimmingCharactersInSet:whitespace];
    if ([bundleID length] > 0 && ![result containsObject:bundleID]) {
      [result addObject:bundleID];
    }
  }
  return result;
}

static NSArray *DKSTIMEInfoPlistCandidatePaths() {
  NSMutableArray *paths = [NSMutableArray array];
  NSBundle *mainBundle = [NSBundle mainBundle];
  NSString *settingsBundlePath = [mainBundle bundlePath];

  if ([settingsBundlePath length] > 0) {
    NSString *resourcesPath =
        [settingsBundlePath stringByDeletingLastPathComponent];
    NSString *contentsPath = [resourcesPath stringByDeletingLastPathComponent];
    NSString *imeBundlePath = [contentsPath stringByDeletingLastPathComponent];

    if ([[settingsBundlePath lastPathComponent]
            isEqualToString:@"DKSTSettings.app"] &&
        [[resourcesPath lastPathComponent] isEqualToString:@"Resources"] &&
        [[contentsPath lastPathComponent] isEqualToString:@"Contents"] &&
        [[imeBundlePath pathExtension] isEqualToString:@"app"]) {
      [paths
          addObject:[imeBundlePath
                        stringByAppendingPathComponent:@"Contents/Info.plist"]];
    }

    NSString *siblingIMEPath =
        [[settingsBundlePath stringByDeletingLastPathComponent]
            stringByAppendingPathComponent:@"DKST.app/Contents/Info.plist"];
    [paths addObject:siblingIMEPath];
  }

  [paths addObject:[@"~/Library/Input Methods/DKST.app/Contents/Info.plist"
                       stringByExpandingTildeInPath]];
  [paths addObject:@"/Library/Input Methods/DKST.app/Contents/Info.plist"];

  return paths;
}

static NSDictionary *DKSTIMEInfoPlist() {
  NSFileManager *fm = [NSFileManager defaultManager];
  for (NSString *path in DKSTIMEInfoPlistCandidatePaths()) {
    if (![path length] || ![fm fileExistsAtPath:path]) {
      continue;
    }

    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:path];
    if ([plist isKindOfClass:[NSDictionary class]]) {
      return plist;
    }
  }

  return [[NSBundle mainBundle] infoDictionary];
}

#pragma mark - Tab 1: General Settings

@implementation DKSTGeneralViewController {
  NSButton *moaJjikiCheckbox;
  NSButton *fullDeleteCheckbox;
  NSButton *hanjaConversionCheckbox;
  NSButton *appleHanjaDictionaryCheckbox;
  NSButton *customShiftCheckbox;
  DKSTShortcutRecorder *hanjaShortcutRecorder;
}

- (void)loadView {
  NSStackView *stackView =
      [[[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 550, 450)] autorelease];
  stackView.orientation = NSUserInterfaceLayoutOrientationVertical;
  stackView.alignment = NSLayoutAttributeLeading;
  stackView.spacing = 12; // Tighter internal spacing
  stackView.edgeInsets = NSEdgeInsetsMake(30, 30, 30, 30);
  self.view = stackView;

  CGFloat leftColWidth = 240;

  // --- 섹션 1: 일반 ---
  NSTextField *generalHeader = [NSTextField labelWithString:@"일반"];
  generalHeader.font = [NSFont boldSystemFontOfSize:13];
  [stackView addView:generalHeader inGravity:NSStackViewGravityTop];

  moaJjikiCheckbox =
      [NSButton checkboxWithTitle:@"모아치기 (자모 순서 자동 보정)"
                           target:self
                           action:@selector(toggleMoaJjiki:)];
  fullDeleteCheckbox =
      [NSButton checkboxWithTitle:@"글자 단위로 삭제"
                           target:self
                           action:@selector(toggleFullDelete:)];
  NSStackView *genRow1 = [NSStackView
      stackViewWithViews:@[ moaJjikiCheckbox, fullDeleteCheckbox ]];
  genRow1.spacing = 20;
  [moaJjikiCheckbox.widthAnchor constraintEqualToConstant:leftColWidth].active =
      YES;
  [stackView addView:genRow1 inGravity:NSStackViewGravityTop];

  customShiftCheckbox =
      [NSButton checkboxWithTitle:@"Shift + 단자음/단모음 사용"
                           target:self
                           action:@selector(toggleCustomShift:)];
  [stackView addView:customShiftCheckbox inGravity:NSStackViewGravityTop];

  [stackView setCustomSpacing:25 afterView:customShiftCheckbox]; // Section gap

  // --- 섹션 2: 한자 및 사전 기능 ---
  NSTextField *dictHeader = [NSTextField labelWithString:@"한자 및 사전 기능"];
  dictHeader.font = [NSFont boldSystemFontOfSize:13];
  [stackView addView:dictHeader inGravity:NSStackViewGravityTop];

  hanjaConversionCheckbox =
      [NSButton checkboxWithTitle:@"한자(사전) 변환 입력 사용"
                           target:self
                           action:@selector(toggleHanjaConversion:)];
  hanjaShortcutRecorder =
      [[[DKSTShortcutRecorder alloc] initWithFrame:NSMakeRect(0, 0, 150, 26)]
          autorelease];
  hanjaShortcutRecorder.delegate = self;
  NSStackView *shortcutInputRow = [NSStackView stackViewWithViews:@[
    [NSTextField labelWithString:@"단축키:"], hanjaShortcutRecorder
  ]];
  shortcutInputRow.spacing = 8;

  NSStackView *dictRow1 = [NSStackView
      stackViewWithViews:@[ hanjaConversionCheckbox, shortcutInputRow ]];
  dictRow1.spacing = 20;
  [hanjaConversionCheckbox.widthAnchor constraintEqualToConstant:leftColWidth]
      .active = YES;
  [stackView addView:dictRow1 inGravity:NSStackViewGravityTop];

  appleHanjaDictionaryCheckbox =
      [NSButton checkboxWithTitle:@"Apple 시스템 한자 사전도 후보에 사용"
                           target:self
                           action:@selector(toggleAppleHanjaDictionary:)];
  [stackView addView:appleHanjaDictionaryCheckbox
           inGravity:NSStackViewGravityTop];

  // Flex spacer
  NSView *spacer = [[[NSView alloc] init] autorelease];
  [stackView addView:spacer inGravity:NSStackViewGravityTop];
  [stackView setCustomSpacing:0 afterView:spacer];

  self.preferredContentSize = NSMakeSize(550, 245);
}

- (void)viewWillAppear {
  [super viewWillAppear];
  [self refreshState];
}

- (void)refreshState {
  NSUserDefaults *defaults = sharedDefaults();

  moaJjikiCheckbox.state = [defaults boolForKey:kDKSTEnableMoaJjikiKey]
                               ? NSControlStateValueOn
                               : NSControlStateValueOff;
  fullDeleteCheckbox.state = [defaults boolForKey:kDKSTFullCharacterDeleteKey]
                                 ? NSControlStateValueOn
                                 : NSControlStateValueOff;
  hanjaConversionCheckbox.state = [defaults boolForKey:kDKSTEnableHanjaKey]
                                      ? NSControlStateValueOn
                                      : NSControlStateValueOff;
  appleHanjaDictionaryCheckbox.state =
      [defaults boolForKey:kDKSTUseAppleHanjaDictionaryKey]
          ? NSControlStateValueOn
          : NSControlStateValueOff;
  customShiftCheckbox.state = [defaults boolForKey:kDKSTEnableCustomShiftKey]
                                  ? NSControlStateValueOn
                                  : NSControlStateValueOff;
  [self loadHanjaShortcut];
}

- (void)loadHanjaShortcut {
  CFStringRef appID = (__bridge CFStringRef)kDKSTBundleID;
  CFPropertyListRef keyCodeRef = CFPreferencesCopyAppValue(
      (__bridge CFStringRef)kDKSTHanjaShortcutKeyCodeKey, appID);
  CFPropertyListRef modifiersRef = CFPreferencesCopyAppValue(
      (__bridge CFStringRef)kDKSTHanjaShortcutModifiersKey, appID);

  if (keyCodeRef && modifiersRef) {
    unsigned short keyCode =
        (unsigned short)[((__bridge NSNumber *)keyCodeRef) integerValue];
    NSUInteger modifiers =
        (NSUInteger)[((__bridge NSNumber *)modifiersRef)unsignedIntegerValue];
    [hanjaShortcutRecorder setShortcutWithKeyCode:keyCode modifiers:modifiers];
  }
  if (keyCodeRef)
    CFRelease(keyCodeRef);
  if (modifiersRef)
    CFRelease(modifiersRef);
}

- (IBAction)toggleMoaJjiki:(id)sender {
  [sharedDefaults() setBool:(moaJjikiCheckbox.state == NSControlStateValueOn)
                     forKey:kDKSTEnableMoaJjikiKey];
  DKSTPublishUserPreferences();
}

- (IBAction)toggleFullDelete:(id)sender {
  [sharedDefaults() setBool:(fullDeleteCheckbox.state == NSControlStateValueOn)
                     forKey:kDKSTFullCharacterDeleteKey];
  DKSTPublishUserPreferences();
}

- (IBAction)toggleHanjaConversion:(id)sender {
  [sharedDefaults()
      setBool:(hanjaConversionCheckbox.state == NSControlStateValueOn)
       forKey:kDKSTEnableHanjaKey];
  DKSTPublishUserPreferences();
}

- (IBAction)toggleAppleHanjaDictionary:(id)sender {
  [sharedDefaults()
      setBool:(appleHanjaDictionaryCheckbox.state == NSControlStateValueOn)
       forKey:kDKSTUseAppleHanjaDictionaryKey];
  DKSTPublishUserPreferences();
}

- (IBAction)toggleCustomShift:(id)sender {
  [sharedDefaults() setBool:(customShiftCheckbox.state == NSControlStateValueOn)
                     forKey:kDKSTEnableCustomShiftKey];
  DKSTPublishUserPreferences();
}

- (void)shortcutRecorder:(DKSTShortcutRecorder *)recorder
        didRecordKeyCode:(unsigned short)keyCode
               modifiers:(NSUInteger)modifiers {
  CFStringRef appID = (__bridge CFStringRef)kDKSTBundleID;
  CFPreferencesSetAppValue((__bridge CFStringRef)kDKSTHanjaShortcutKeyCodeKey,
                           (__bridge CFPropertyListRef) @(keyCode), appID);
  CFPreferencesSetAppValue((__bridge CFStringRef)kDKSTHanjaShortcutModifiersKey,
                           (__bridge CFPropertyListRef) @(modifiers), appID);
  CFPreferencesAppSynchronize(appID);

  [[NSDistributedNotificationCenter defaultCenter]
      postNotificationName:kDKSTHanjaShortcutDidChangeNotification
                    object:nil
                  userInfo:nil
        deliverImmediately:YES];
}

- (void)shortcutRecorderDidClear:(DKSTShortcutRecorder *)recorder {
  CFStringRef appID = (__bridge CFStringRef)kDKSTBundleID;
  CFPreferencesSetAppValue((__bridge CFStringRef)kDKSTHanjaShortcutKeyCodeKey,
                           NULL, appID);
  CFPreferencesSetAppValue((__bridge CFStringRef)kDKSTHanjaShortcutModifiersKey,
                           NULL, appID);
  CFPreferencesAppSynchronize(appID);

  [[NSDistributedNotificationCenter defaultCenter]
      postNotificationName:kDKSTHanjaShortcutDidChangeNotification
                    object:nil
                  userInfo:nil
        deliverImmediately:YES];
}

@end

#pragma mark - Tab 2: Mapping Settings

@implementation DKSTMappingViewController {
  NSTableView *tableView;
  NSMutableArray *mappingKeys;
  NSMutableDictionary *mappingDict;
}

- (void)loadView {
  NSStackView *stackView =
      [[[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)] autorelease];
  stackView.orientation = NSUserInterfaceLayoutOrientationVertical;
  stackView.alignment = NSLayoutAttributeLeading;
  stackView.spacing = 15;
  stackView.edgeInsets = NSEdgeInsetsMake(30, 30, 30, 30);
  self.view = stackView;

  NSTextField *descLabel =
      [NSTextField labelWithString:@"Shift + 단자음/ 단모음으로 자주 사용하는 "
                                   @"문구를 빠르게 작성하세요."];
  [stackView addView:descLabel inGravity:NSStackViewGravityTop];

  NSScrollView *scrollView =
      [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 440, 250)] autorelease];
  scrollView.hasVerticalScroller = YES;
  scrollView.borderType = NSBezelBorder;

  tableView = [[[NSTableView alloc] initWithFrame:scrollView.bounds] autorelease];
  NSTableColumn *keyCol =
      [[[NSTableColumn alloc] initWithIdentifier:@"Key"] autorelease];
  keyCol.title = @"키";
  keyCol.width = 100;
  keyCol.editable = NO;
  [tableView addTableColumn:keyCol];

  NSTableColumn *outCol =
      [[[NSTableColumn alloc] initWithIdentifier:@"Output"] autorelease];
  outCol.title = @"출력내용(Text/Emoji)";
  outCol.width = 300;
  outCol.editable = YES;
  [tableView addTableColumn:outCol];

  tableView.dataSource = self;
  tableView.delegate = self;
  tableView.usesAlternatingRowBackgroundColors = YES;

  scrollView.documentView = tableView;
  [stackView addView:scrollView inGravity:NSStackViewGravityTop];

  [mappingKeys release];
  mappingKeys = [[NSMutableArray alloc]
      initWithObjects:@"y (ㅛ)", @"u (ㅕ)", @"i (ㅑ)", @"a (ㅁ)", @"s (ㄴ)",
                      @"d (ㅇ)", @"f (ㄹ)", @"g (ㅎ)", @"h (ㅗ)", @"j (ㅓ)",
                      @"k (ㅏ)", @"l (ㅣ)", @"z (ㅋ)", @"x (ㅌ)", @"c (ㅊ)",
                      @"v (ㅍ)", @"b (ㅠ)", @"n (ㅜ)", @"m (ㅡ)", nil];

  self.preferredContentSize = NSMakeSize(550, 480);
}

- (void)dealloc {
  [mappingKeys release];
  [mappingDict release];
  [super dealloc];
}

- (void)viewWillAppear {
  [super viewWillAppear];
  [self loadData];
}

- (void)loadData {
  NSUserDefaults *defaults = sharedDefaults();

  NSDictionary *saved = [defaults dictionaryForKey:kDKSTCustomShiftMappingsKey];
  if (mappingDict) {
    [mappingDict release];
    mappingDict = nil;
  }

  if (saved) {
    mappingDict = [saved mutableCopy]; // Retain count 1
  } else {
    mappingDict = [[NSMutableDictionary alloc] init]; // Retain count 1
    for (NSString *key in mappingKeys)
      [mappingDict setObject:@"" forKey:key];
  }
  [tableView reloadData];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return mappingKeys.count;
}

- (id)tableView:(NSTableView *)tableView
    objectValueForTableColumn:(NSTableColumn *)tableColumn
                          row:(NSInteger)row {
  NSString *key = mappingKeys[row];
  if ([tableColumn.identifier isEqualToString:@"Key"])
    return key;
  return mappingDict[key];
}

- (void)tableView:(NSTableView *)tableView
    setObjectValue:(id)object
    forTableColumn:(NSTableColumn *)tableColumn
               row:(NSInteger)row {
  if ([tableColumn.identifier isEqualToString:@"Output"]) {
    NSString *key = mappingKeys[row];
    [mappingDict setObject:(NSString *)object forKey:key];
    [sharedDefaults() setObject:mappingDict forKey:kDKSTCustomShiftMappingsKey];
    DKSTPublishUserPreferences();
  }
}

@end

#pragma mark - Tab 3: Dictionary Settings

@implementation DKSTDictionaryViewController {
  NSTableView *tableView;
  NSMutableArray *allEntries;
  NSMutableArray *filteredEntries;
  NSSearchField *searchField;
  NSButton *updateButton;
  NSString *currentFilePath;
  BOOL isUpdatingDictionary;
}

- (void)loadView {
  NSStackView *stackView =
      [[[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)] autorelease];
  stackView.orientation = NSUserInterfaceLayoutOrientationVertical;
  stackView.alignment = NSLayoutAttributeLeading;
  stackView.spacing = 10;
  stackView.edgeInsets = NSEdgeInsetsMake(30, 30, 30, 30);
  self.view = stackView;

  searchField =
      [[[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 240, 22)] autorelease];
  updateButton =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 26)] autorelease];
  updateButton.title = @"온라인 업데이트";
  updateButton.bezelStyle = NSBezelStyleRounded;
  updateButton.target = self;
  updateButton.action = @selector(updateDictionary:);

  NSButton *saveButton =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 80, 26)] autorelease];
  saveButton.title = @"저장";
  saveButton.bezelStyle = NSBezelStyleRounded;
  saveButton.target = self;
  saveButton.action = @selector(saveDictionary:);

  NSStackView *topRow =
      [NSStackView stackViewWithViews:@[ searchField, updateButton, saveButton ]];
  searchField.delegate = self;
  searchField.placeholderString = @"문자, 또는 후보창 문자를 검색하세요.";
  [stackView addView:topRow inGravity:NSStackViewGravityTop];

  NSScrollView *scrollView =
      [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 440, 250)] autorelease];
  scrollView.hasVerticalScroller = YES;
  scrollView.borderType = NSBezelBorder;

  tableView = [[[NSTableView alloc] initWithFrame:scrollView.bounds] autorelease];
  NSTableColumn *trigCol =
      [[[NSTableColumn alloc] initWithIdentifier:@"trigger"] autorelease];
  trigCol.title = @"문자";
  trigCol.width = 80;
  [tableView addTableColumn:trigCol];

  NSTableColumn *valCol =
      [[[NSTableColumn alloc] initWithIdentifier:@"values"] autorelease];
  valCol.title = @"한자 후보창에 보여줄 문자";
  valCol.width = 330;
  [tableView addTableColumn:valCol];

  tableView.dataSource = self;
  tableView.delegate = self;
  tableView.usesAlternatingRowBackgroundColors = YES;
  scrollView.documentView = tableView;
  [stackView addView:scrollView inGravity:NSStackViewGravityTop];

  NSButton *addButton =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 70, 26)] autorelease];
  addButton.title = @"+ 추가";
  addButton.bezelStyle = NSBezelStyleRounded;
  addButton.target = self;
  addButton.action = @selector(addEntry:);

  NSButton *deleteButton =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 70, 26)] autorelease];
  deleteButton.title = @"- 제거";
  deleteButton.bezelStyle = NSBezelStyleRounded;
  deleteButton.target = self;
  deleteButton.action = @selector(deleteEntry:);

  NSView *spacer = [[[NSView alloc] init] autorelease];

  NSButton *openButton =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 26)] autorelease];
  openButton.title = @"파일 열기";
  openButton.bezelStyle = NSBezelStyleRounded;
  openButton.target = self;
  openButton.action = @selector(openDictionaryFile:);

  NSStackView *bottomRow = [NSStackView
      stackViewWithViews:@[ addButton, deleteButton, spacer, openButton ]];
  bottomRow.distribution = NSStackViewDistributionFill;
  [stackView addView:bottomRow inGravity:NSStackViewGravityTop];
  [bottomRow.widthAnchor constraintEqualToAnchor:stackView.widthAnchor
                                        constant:-60]
      .active = YES;

  self.preferredContentSize = NSMakeSize(550, 480);
  [self detectAndLoadFile];
}

- (void)dealloc {
  [allEntries release];
  [filteredEntries release];
  [currentFilePath release];
  [super dealloc];
}

- (void)detectAndLoadFile {
  NSString *userPath = DKSTUserDictionaryPath();
  NSFileManager *fm = [NSFileManager defaultManager];

  if ([fm fileExistsAtPath:userPath]) {
    [self loadFile:userPath];
  } else {
    NSString *bundledPath = [[NSBundle mainBundle] pathForResource:@"hanja"
                                                            ofType:@"txt"];
    if ([bundledPath length]) {
      [self loadFile:bundledPath];
    }
  }
}

- (void)loadFile:(NSString *)path {
  if (allEntries) {
    [allEntries release];
    allEntries = nil;
  }
  if (filteredEntries) {
    [filteredEntries release];
    filteredEntries = nil;
  }

  [currentFilePath release];
  currentFilePath = [path copy]; // Ensure path is kept
  allEntries = [[NSMutableArray alloc] init];
  NSString *content = [NSString stringWithContentsOfFile:path
                                                encoding:NSUTF8StringEncoding
                                                   error:nil];
  if (!content)
    return;

  NSArray *lines = [content componentsSeparatedByString:@"\n"];
  for (NSString *line in lines) {
    if (line.length == 0)
      continue;
    NSRange colon = [line rangeOfString:@":"];
    if (colon.location != NSNotFound) {
      NSString *trigger = [line substringToIndex:colon.location];
      NSString *values = [line substringFromIndex:colon.location + 1];
      [allEntries
          addObject:[NSMutableDictionary
                        dictionaryWithObjectsAndKeys:trigger, @"trigger",
                                                     values, @"values", nil]];
    } else if ([line containsString:@"###DKST"]) {
      [allEntries
          addObject:[NSMutableDictionary
                        dictionaryWithObjectsAndKeys:@"###DKST", @"trigger",
                                                     @"사용자 데이터",
                                                     @"values", @YES,
                                                     @"separator", nil]];
    }
  }
  filteredEntries = [allEntries mutableCopy];
  [tableView reloadData];
}

- (void)controlTextDidChange:(NSNotification *)obj {
  if (obj.object == searchField) {
    NSString *filter = searchField.stringValue;

    if (filteredEntries) {
      [filteredEntries release];
      filteredEntries = nil;
    }

    if (filter.length == 0) {
      filteredEntries = [allEntries mutableCopy];
    } else {
      filteredEntries = [[NSMutableArray alloc] init];
      for (NSDictionary *e in allEntries) {
        NSString *trigger = e[@"trigger"];
        NSString *values = e[@"values"];
        BOOL match = NO;
        if (trigger &&
            [trigger localizedCaseInsensitiveContainsString:filter]) {
          match = YES;
        } else if (values &&
                   [values localizedCaseInsensitiveContainsString:filter]) {
          match = YES;
        }
        if (match)
          [filteredEntries addObject:e];
      }
    }
    [tableView reloadData];
  }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return filteredEntries.count;
}
- (id)tableView:(NSTableView *)tableView
    objectValueForTableColumn:(NSTableColumn *)tableColumn
                          row:(NSInteger)row {
  NSDictionary *entry = filteredEntries[row];
  if (DKSTDictionaryEntryIsSeparator(entry)) {
    if ([tableColumn.identifier isEqualToString:@"trigger"]) {
      return @"";
    }
    return @"──────── 사용자 데이터 ────────";
  }
  return entry[tableColumn.identifier];
}

- (BOOL)tableView:(NSTableView *)tableView
    shouldEditTableColumn:(NSTableColumn *)tableColumn
                      row:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)filteredEntries.count) {
    return NO;
  }
  return !DKSTDictionaryEntryIsSeparator(filteredEntries[row]);
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)filteredEntries.count) {
    return NO;
  }
  return !DKSTDictionaryEntryIsSeparator(filteredEntries[row]);
}

- (CGFloat)tableView:(NSTableView *)aTableView heightOfRow:(NSInteger)row {
  if (row >= 0 && row < (NSInteger)filteredEntries.count &&
      DKSTDictionaryEntryIsSeparator(filteredEntries[row])) {
    return 30.0;
  }
  return aTableView.rowHeight;
}

- (void)tableView:(NSTableView *)tableView
    willDisplayCell:(id)cell
     forTableColumn:(NSTableColumn *)tableColumn
                row:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)filteredEntries.count) {
    return;
  }

  if (!DKSTDictionaryEntryIsSeparator(filteredEntries[row])) {
    if ([cell respondsToSelector:@selector(setEditable:)]) {
      [cell setEditable:YES];
    }
    if ([cell respondsToSelector:@selector(setTextColor:)]) {
      [cell setTextColor:[NSColor labelColor]];
    }
    if ([cell respondsToSelector:@selector(setFont:)]) {
      [cell setFont:[NSFont systemFontOfSize:[NSFont systemFontSize]]];
    }
    if ([cell respondsToSelector:@selector(setAlignment:)]) {
      [cell setAlignment:NSTextAlignmentNatural];
    }
    return;
  }

  if ([cell respondsToSelector:@selector(setEditable:)]) {
    [cell setEditable:NO];
  }
  if ([cell respondsToSelector:@selector(setTextColor:)]) {
    [cell setTextColor:[NSColor secondaryLabelColor]];
  }
  if ([cell respondsToSelector:@selector(setFont:)]) {
    [cell setFont:[NSFont boldSystemFontOfSize:12.0]];
  }
  if ([cell respondsToSelector:@selector(setAlignment:)]) {
    [cell setAlignment:NSTextAlignmentCenter];
  }
}

- (void)tableView:(NSTableView *)tableView
    setObjectValue:(id)object
    forTableColumn:(NSTableColumn *)tableColumn
               row:(NSInteger)row {
  NSMutableDictionary *entry = filteredEntries[row];
  if (DKSTDictionaryEntryIsSeparator(entry)) {
    return;
  }
  NSString *newValue = (NSString *)object;

  // Real-time Correction for "values" column
  if ([tableColumn.identifier isEqualToString:@"values"]) {
    newValue = DKSTNormalizedDictionaryValues(newValue);
  }

  // Also strip colons from the trigger column
  if ([tableColumn.identifier isEqualToString:@"trigger"]) {
    newValue = [newValue stringByReplacingOccurrencesOfString:@":"
                                                   withString:@""];
  }

  [entry setObject:newValue forKey:tableColumn.identifier];
}

- (void)addEntry:(id)sender {
  NSMutableDictionary *newE = [NSMutableDictionary
      dictionaryWithObjectsAndKeys:@"", @"trigger", @"", @"values", nil];
  [allEntries addObject:newE];

  if (filteredEntries)
    [filteredEntries release];
  filteredEntries = [allEntries mutableCopy];

  [tableView reloadData];
  [tableView selectRowIndexes:[NSIndexSet
                                  indexSetWithIndex:filteredEntries.count - 1]
         byExtendingSelection:NO];
  [tableView scrollRowToVisible:filteredEntries.count - 1];
}

- (void)deleteEntry:(id)sender {
  NSInteger row = tableView.selectedRow;
  if (row >= 0) {
    if (DKSTDictionaryEntryIsSeparator(filteredEntries[row])) {
      return;
    }
    [allEntries removeObject:filteredEntries[row]];
    [filteredEntries removeObjectAtIndex:row];
    [tableView reloadData];
  }
}

- (void)updateDictionary:(id)sender {
  (void)sender;
  if (isUpdatingDictionary) {
    return;
  }

  // Use the bundled update script first, then fall back to a relative dev path.
  NSString *scriptPath = [[NSBundle mainBundle] pathForResource:@"dictup"
                                                         ofType:@"sh"];
  if (!scriptPath) {
    scriptPath = [[[[[NSBundle mainBundle] bundlePath]
        stringByDeletingLastPathComponent] stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@"dictup.sh"];
  }

  if (![scriptPath length] ||
      ![[NSFileManager defaultManager] fileExistsAtPath:scriptPath]) {
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    alert.messageText = @"사전 업데이트 스크립트(dictup.sh)를 찾을 수 없습니다.";
    [alert runModal];
    return;
  }

  isUpdatingDictionary = YES;
  updateButton.enabled = NO;
  updateButton.title = @"업데이트 중...";

  NSString *scriptPathCopy = [scriptPath copy];
  NSString *targetPathCopy =
      [([currentFilePath length] ? currentFilePath : DKSTUserDictionaryPath())
          copy];
  [self retain];

  dispatch_async(
      dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
          BOOL succeeded = NO;
          NSString *errorMessage = nil;

          NSTask *task = [[[NSTask alloc] init] autorelease];
          task.launchPath = @"/bin/bash";
          task.arguments = @[ scriptPathCopy ];

          NSPipe *errorPipe = [NSPipe pipe];
          task.standardError = errorPipe;
          task.standardOutput = [NSPipe pipe];

          @try {
            [task launch];
            [task waitUntilExit];
            if (task.terminationStatus == 0) {
              succeeded = YES;
            } else {
              NSData *errData =
                  [[errorPipe fileHandleForReading] readDataToEndOfFile];
              NSString *stderrStr = [[[NSString alloc]
                  initWithData:errData
                      encoding:NSUTF8StringEncoding] autorelease];
              errorMessage = [stderrStr
                  stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
              if (![errorMessage length]) {
                errorMessage = [NSString
                    stringWithFormat:@"종료 코드 %d", task.terminationStatus];
              }
            }
          } @catch (NSException *exception) {
            errorMessage = [exception reason] ?: @"스크립트 실행 실패";
          }

          NSString *finalError = [errorMessage copy];
          dispatch_async(dispatch_get_main_queue(), ^{
            self->isUpdatingDictionary = NO;
            self->updateButton.enabled = YES;
            self->updateButton.title = @"온라인 업데이트";

            if (succeeded) {
              [self loadFile:targetPathCopy];
              [[NSDistributedNotificationCenter defaultCenter]
                  postNotificationName:kDKSTDictionaryDidChangeNotification
                                object:nil
                              userInfo:nil
                    deliverImmediately:YES];
              NSAlert *a = [[[NSAlert alloc] init] autorelease];
              a.messageText = @"온라인 업데이트가 완료되었습니다.";
              [a runModal];
            } else {
              DKSTLog(@"Update failed: %@", finalError);
              NSAlert *a = [[[NSAlert alloc] init] autorelease];
              a.messageText = [NSString
                  stringWithFormat:@"업데이트 중 오류가 발생했습니다: %@",
                                   finalError ?: @"알 수 없는 오류"];
              [a runModal];
            }

            [finalError release];
            [scriptPathCopy release];
            [targetPathCopy release];
            [self release];
          });
        }
      });
}

- (void)saveDictionary:(id)sender {
  (void)sender;
  NSString *targetPath =
      [currentFilePath length] ? currentFilePath : DKSTUserDictionaryPath();
  if (![targetPath length]) {
    NSAlert *a = [[[NSAlert alloc] init] autorelease];
    a.messageText = @"사전 파일 경로를 확인할 수 없습니다.";
    [a runModal];
    return;
  }

  NSMutableString *outS = [NSMutableString string];
  for (NSDictionary *e in allEntries) {
    NSString *trigger = e[@"trigger"];
    NSString *values = e[@"values"];

    NSString *cleanValues = DKSTNormalizedDictionaryValues(values);

    // Also clean trigger
    NSString *cleanTrigger = [trigger stringByReplacingOccurrencesOfString:@":"
                                                                withString:@""];

    if (DKSTDictionaryEntryIsSeparator(e)) {
      [outS appendFormat:@"\n###DKST\n"];
    } else {
      [outS appendFormat:@"%@:%@\n", cleanTrigger, cleanValues];
    }
  }

  NSError *error = nil;
  if ([outS writeToFile:targetPath
             atomically:YES
               encoding:NSUTF8StringEncoding
                  error:&error]) {
    [[NSDistributedNotificationCenter defaultCenter]
        postNotificationName:kDKSTDictionaryDidChangeNotification
                      object:nil
                    userInfo:nil
          deliverImmediately:YES];
    NSAlert *a = [[[NSAlert alloc] init] autorelease];
    a.messageText = @"저장되었습니다.";
    [a runModal];
  } else {
    // Fallback to admin permission if needed (properly escaped)
    NSString *tempFilename = [NSString
        stringWithFormat:@"dkst-hanja-%@.txt", [[NSUUID UUID] UUIDString]];
    NSString *temp =
        [NSTemporaryDirectory() stringByAppendingPathComponent:tempFilename];
    NSError *tempError = nil;
    if (![outS writeToFile:temp
                atomically:YES
                  encoding:NSUTF8StringEncoding
                     error:&tempError]) {
      NSAlert *a = [[[NSAlert alloc] init] autorelease];
      a.messageText =
          [NSString stringWithFormat:@"임시 파일 저장에 실패했습니다: %@",
                                     tempError.localizedDescription
                                         ?: @"알 수 없는 오류"];
      [a runModal];
      return;
    }

    NSString *shellCommand =
        [NSString stringWithFormat:@"/bin/cp -f %@ %@",
                                   DKSTShellSingleQuotedString(temp),
                                   DKSTShellSingleQuotedString(targetPath)];
    NSString *script = [NSString
        stringWithFormat:
            @"do shell script \"%@\" with administrator privileges",
            DKSTAppleScriptDoubleQuotedString(shellCommand)];
    NSAppleScript *as = [[[NSAppleScript alloc] initWithSource:script] autorelease];
    NSDictionary *errorInfo = nil;
    NSAppleEventDescriptor *result = [as executeAndReturnError:&errorInfo];
    [[NSFileManager defaultManager] removeItemAtPath:temp error:nil];

    if (result) {
      [[NSDistributedNotificationCenter defaultCenter]
          postNotificationName:kDKSTDictionaryDidChangeNotification
                        object:nil
                      userInfo:nil
            deliverImmediately:YES];
      NSAlert *a = [[[NSAlert alloc] init] autorelease];
      a.messageText = @"저장되었습니다.";
      [a runModal];
    } else {
      DKSTLog(@"Admin save failed: %@", errorInfo);
      NSAlert *a = [[[NSAlert alloc] init] autorelease];
      a.messageText = [NSString
          stringWithFormat:@"저장에 실패했습니다: %@",
                           errorInfo[NSAppleScriptErrorMessage]
                               ?: error.localizedDescription
                               ?: @"알 수 없는 오류"];
      [a runModal];
    }
  }
}

- (void)openDictionaryFile:(id)sender {
  (void)sender;
  if ([currentFilePath length] > 0) {
    [[NSWorkspace sharedWorkspace]
        openURL:[NSURL fileURLWithPath:currentFilePath]];
  }
}

@end

#pragma mark - Tab 4: Compatibility Settings

@implementation DKSTCompatibilityViewController {
  NSButton *compatibilityExtensionsCheckbox;
  NSButton *useMarkedTextForAllAppsCheckbox;
  NSTableView *tableView;
  NSMutableArray *bundleIDs;
  NSMutableDictionary *appMetadataCache;
  NSTableView *runningAppsTableView;
  NSMutableArray *runningApps;
  NSPanel *runningAppsPanel;
}

- (void)loadView {
  NSStackView *stackView =
      [[[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)] autorelease];
  stackView.orientation = NSUserInterfaceLayoutOrientationVertical;
  stackView.alignment = NSLayoutAttributeLeading;
  stackView.spacing = 15;
  stackView.edgeInsets = NSEdgeInsetsMake(30, 30, 30, 30);
  self.view = stackView;

  compatibilityExtensionsCheckbox =
      [NSButton checkboxWithTitle:@"실험적인 호환성 확장 사용"
                           target:self
                           action:@selector(toggleCompatibilityExtensions:)];
  compatibilityExtensionsCheckbox.enabled = NO;
  compatibilityExtensionsCheckbox.state = NSControlStateValueOff;
  [stackView addView:compatibilityExtensionsCheckbox
           inGravity:NSStackViewGravityTop];

  useMarkedTextForAllAppsCheckbox = [NSButton
      checkboxWithTitle:@"모든 앱에서 밑줄 조합 방식(Marked Text) 사용"
                 target:self
                 action:@selector(toggleUseMarkedTextForAllApps:)];
  [stackView addView:useMarkedTextForAllAppsCheckbox
           inGravity:NSStackViewGravityTop];

  NSTextField *desc =
      [NSTextField labelWithString:@"아래에 등록한 앱은 밑줄 조합 방식을 "
                                   @"강제하여 한글 입력 호환성을 개선합니다."];
  [stackView addView:desc inGravity:NSStackViewGravityTop];

  NSScrollView *scrollView =
      [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 440, 250)] autorelease];
  scrollView.hasVerticalScroller = YES;
  scrollView.borderType = NSBezelBorder;

  tableView = [[[DKSTApplicationDropTableView alloc]
      initWithFrame:scrollView.bounds] autorelease];
  ((DKSTApplicationDropTableView *)tableView).applicationDropTarget = self;
  [tableView registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
  NSTableColumn *col =
      [[[NSTableColumn alloc] initWithIdentifier:@"BundleID"] autorelease];
  col.title = @"앱 / Bundle ID";
  col.width = 420;
  [tableView addTableColumn:col];

  tableView.dataSource = self;
  tableView.delegate = self;
  tableView.rowHeight = 34;
  tableView.usesAlternatingRowBackgroundColors = YES;
  scrollView.documentView = tableView;
  [stackView addView:scrollView inGravity:NSStackViewGravityTop];

  NSButton *runningAppsBtn =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 26)] autorelease];
  runningAppsBtn.title = @"실행 중인 앱";
  runningAppsBtn.bezelStyle = NSBezelStyleRounded;
  runningAppsBtn.target = self;
  runningAppsBtn.action = @selector(showRunningApps:);

  NSButton *addAppBtn =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 70, 26)] autorelease];
  addAppBtn.title = @"+ 추가";
  addAppBtn.bezelStyle = NSBezelStyleRounded;
  addAppBtn.target = self;
  addAppBtn.action = @selector(addApp:);

  NSButton *removeAppBtn =
      [[[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 70, 26)] autorelease];
  removeAppBtn.title = @"- 제거";
  removeAppBtn.bezelStyle = NSBezelStyleRounded;
  removeAppBtn.target = self;
  removeAppBtn.action = @selector(removeApp:);

  NSStackView *btnRow = [NSStackView
      stackViewWithViews:@[ runningAppsBtn, addAppBtn, removeAppBtn ]];
  btnRow.spacing = 10;
  [stackView addView:btnRow inGravity:NSStackViewGravityTop];

  NSTextField *dropHint = [NSTextField
      labelWithString:
          @"팁: Finder에서 앱 번들을 목록으로 드래그해도 추가할 수 있습니다."];
  dropHint.textColor = [NSColor secondaryLabelColor];
  dropHint.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
  [stackView addView:dropHint inGravity:NSStackViewGravityTop];

  [appMetadataCache release];
  appMetadataCache = [[NSMutableDictionary alloc] init];

  self.preferredContentSize = NSMakeSize(550, 550);
}

- (void)viewWillAppear {
  [super viewWillAppear];
  compatibilityExtensionsCheckbox.state = NSControlStateValueOff;
  useMarkedTextForAllAppsCheckbox.state =
      [sharedDefaults() boolForKey:kDKSTUseMarkedTextForAllAppsKey]
          ? NSControlStateValueOn
          : NSControlStateValueOff;
  [bundleIDs release];
  bundleIDs = DKSTCopyMarkedTextBundleIDsForSettings();
  [tableView reloadData];
}

- (IBAction)toggleCompatibilityExtensions:(id)sender {
  (void)sender;
  [sharedDefaults()
      setBool:(compatibilityExtensionsCheckbox.state == NSControlStateValueOn)
       forKey:kDKSTEnableCompatibilityExtensionsKey];
  DKSTPublishUserPreferences();
}

- (IBAction)toggleUseMarkedTextForAllApps:(id)sender {
  (void)sender;
  [sharedDefaults()
      setBool:(useMarkedTextForAllAppsCheckbox.state == NSControlStateValueOn)
       forKey:kDKSTUseMarkedTextForAllAppsKey];
  DKSTPublishUserPreferences();
}

- (void)saveData {
  if (!bundleIDs) {
    bundleIDs = [[NSMutableArray alloc] init];
  }
  [sharedDefaults() setObject:bundleIDs forKey:kDKSTMarkedTextAppBundleIDsKey];
  DKSTPublishUserPreferences();
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)aTableView {
  if (aTableView == runningAppsTableView) {
    return runningApps.count;
  }
  return bundleIDs.count;
}

- (id)tableView:(NSTableView *)aTableView
    objectValueForTableColumn:(NSTableColumn *)tableColumn
                          row:(NSInteger)row {
  if (aTableView == runningAppsTableView) {
    if (row < 0 || row >= (NSInteger)runningApps.count) {
      return @"";
    }
    NSRunningApplication *app = runningApps[row];
    return [NSString stringWithFormat:@"%@ — %@", app.localizedName ?: @"",
                                      app.bundleIdentifier ?: @""];
  }
  if (row < 0 || row >= (NSInteger)bundleIDs.count) {
    return @"";
  }
  return bundleIDs[row];
}

- (NSDictionary *)cachedApplicationMetadataForBundleID:(NSString *)bundleID {
  if (![bundleID length]) {
    return nil;
  }
  NSDictionary *cached = [appMetadataCache objectForKey:bundleID];
  if (cached) {
    return cached;
  }

  NSMutableDictionary *entry = [NSMutableDictionary dictionary];
  NSURL *applicationURL = [[NSWorkspace sharedWorkspace]
      URLForApplicationWithBundleIdentifier:bundleID];
  if (applicationURL) {
    NSBundle *applicationBundle = [NSBundle bundleWithURL:applicationURL];
    NSDictionary *localizedInfo = applicationBundle.localizedInfoDictionary;
    NSDictionary *info = applicationBundle.infoDictionary;
    NSString *displayName =
        localizedInfo[@"CFBundleDisplayName"]
            ?: localizedInfo[@"CFBundleName"]
            ?: info[@"CFBundleDisplayName"]
            ?: info[@"CFBundleName"]
            ?: applicationURL.URLByDeletingPathExtension.lastPathComponent;
    if ([displayName length] > 0) {
      entry[@"displayName"] = displayName;
    }
    NSImage *icon =
        [[NSWorkspace sharedWorkspace] iconForFile:applicationURL.path];
    if (icon) {
      entry[@"icon"] = icon;
    }
    entry[@"notInstalled"] = @NO;
  } else {
    entry[@"notInstalled"] = @YES;
  }

  NSDictionary *immutable = [[entry copy] autorelease];
  [appMetadataCache setObject:immutable forKey:bundleID];
  return immutable;
}

- (NSTableCellView *)tableView:(NSTableView *)aTableView
            viewForTableColumn:(NSTableColumn *)tableColumn
                           row:(NSInteger)row {
  NSString *identifier = aTableView == runningAppsTableView
                             ? @"RunningApplicationCell"
                             : @"CompatibilityApplicationCell";
  NSTableCellView *cell = [aTableView makeViewWithIdentifier:identifier
                                                       owner:self];
  if (!cell) {
    cell = [[[NSTableCellView alloc]
        initWithFrame:NSMakeRect(0, 0, tableColumn.width, 34)] autorelease];
    cell.identifier = identifier;

    NSImageView *imageView = [[[NSImageView alloc]
        initWithFrame:NSMakeRect(4, 3, 28, 28)] autorelease];
    imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    imageView.autoresizingMask = NSViewMaxXMargin;
    cell.imageView = imageView;
    [cell addSubview:imageView];

    NSTextField *textField = [[[NSTextField alloc]
        initWithFrame:NSMakeRect(40, 7, tableColumn.width - 44, 20)]
        autorelease];
    textField.bezeled = NO;
    textField.drawsBackground = NO;
    textField.editable = NO;
    textField.selectable = NO;
    textField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    textField.autoresizingMask = NSViewWidthSizable;
    cell.textField = textField;
    [cell addSubview:textField];
  }

  NSString *bundleID = nil;
  NSString *displayName = nil;
  NSImage *icon = nil;
  BOOL applicationIsNotInstalled = NO;
  if (aTableView == runningAppsTableView) {
    if (row >= 0 && row < (NSInteger)runningApps.count) {
      NSRunningApplication *app = runningApps[row];
      bundleID = app.bundleIdentifier;
      displayName = app.localizedName;
      icon = app.icon;
    }
  } else if (row >= 0 && row < (NSInteger)bundleIDs.count) {
    bundleID = bundleIDs[row];
    NSDictionary *metadata =
        [self cachedApplicationMetadataForBundleID:bundleID];
    displayName = metadata[@"displayName"];
    icon = metadata[@"icon"];
    applicationIsNotInstalled = [metadata[@"notInstalled"] boolValue];
  }

  cell.textField.stringValue =
      displayName.length > 0
          ? [NSString stringWithFormat:@"%@ — %@", displayName, bundleID ?: @""]
          : bundleID ?: @"";
  cell.textField.toolTip = bundleID;
  if (!icon && applicationIsNotInstalled) {
    icon = [NSImage imageNamed:@"Not_Installed"];
  }
  cell.imageView.image =
      icon ?: [NSImage imageNamed:NSImageNameApplicationIcon];
  return cell;
}

- (void)tableView:(NSTableView *)tableView
    setObjectValue:(id)object
    forTableColumn:(NSTableColumn *)tableColumn
               row:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)bundleIDs.count ||
      ![object isKindOfClass:[NSString class]]) {
    return;
  }
  NSString *bundleID = [(NSString *)object
      stringByTrimmingCharactersInSet:[NSCharacterSet
                                          whitespaceAndNewlineCharacterSet]];
  if (![bundleID length]) {
    return;
  }
  bundleIDs[row] = bundleID;
  [self saveData];
}

- (BOOL)addBundleIdentifier:(NSString *)bundleID {
  NSString *trimmed = [bundleID
      stringByTrimmingCharactersInSet:[NSCharacterSet
                                          whitespaceAndNewlineCharacterSet]];
  if (![trimmed length]) {
    return NO;
  }
  if (!bundleIDs) {
    bundleIDs = [[NSMutableArray alloc] init];
  }
  if ([bundleIDs containsObject:trimmed]) {
    return NO;
  }
  [bundleIDs addObject:trimmed];
  [tableView reloadData];
  [self saveData];
  return YES;
}

- (void)addApp:(id)sender {
  (void)sender;
  NSOpenPanel *p = [NSOpenPanel openPanel];
  if (@available(macOS 11.0, *)) {
    p.allowedContentTypes = @[ UTTypeApplicationBundle ];
  } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    p.allowedFileTypes = @[ @"app" ];
#pragma clang diagnostic pop
  }
  p.allowsMultipleSelection = YES;
  if ([p runModal] == NSModalResponseOK) {
    for (NSURL *url in p.URLs) {
      [self
          addBundleIdentifier:[[NSBundle bundleWithURL:url] bundleIdentifier]];
    }
  }
}

- (NSArray *)applicationBundleIdentifiersFromDraggingInfo:
    (id<NSDraggingInfo>)draggingInfo {
  NSPasteboard *pasteboard = draggingInfo.draggingPasteboard;
  NSArray *fileURLs = [pasteboard
      readObjectsForClasses:@[ [NSURL class] ]
                    options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
  NSMutableArray *result = [NSMutableArray array];
  for (NSURL *fileURL in fileURLs) {
    if (![fileURL isFileURL] ||
        [[fileURL pathExtension] caseInsensitiveCompare:@"app"] !=
            NSOrderedSame) {
      continue;
    }
    NSString *bundleID = [[NSBundle bundleWithURL:fileURL] bundleIdentifier];
    if ([bundleID length] > 0 && ![result containsObject:bundleID]) {
      [result addObject:bundleID];
    }
  }
  return result;
}

- (BOOL)canAcceptApplicationDrag:(id<NSDraggingInfo>)draggingInfo {
  return [[self applicationBundleIdentifiersFromDraggingInfo:draggingInfo]
             count] > 0;
}

- (BOOL)acceptApplicationDrag:(id<NSDraggingInfo>)draggingInfo {
  BOOL foundApplication = NO;
  for (NSString *bundleID in
       [self applicationBundleIdentifiersFromDraggingInfo:draggingInfo]) {
    foundApplication = YES;
    [self addBundleIdentifier:bundleID];
  }
  return foundApplication;
}

- (void)showRunningApps:(id)sender {
  [runningApps release];
  runningApps = [[NSMutableArray alloc] init];

  NSMutableSet *seenBundleIDs = [NSMutableSet set];
  for (NSRunningApplication *app in [NSWorkspace sharedWorkspace]
           .runningApplications) {
    NSString *bundleID = app.bundleIdentifier;
    if (app.activationPolicy == NSApplicationActivationPolicyProhibited ||
        ![bundleID length] || [seenBundleIDs containsObject:bundleID]) {
      continue;
    }
    [seenBundleIDs addObject:bundleID];
    [runningApps addObject:app];
  }
  [runningApps sortUsingComparator:^NSComparisonResult(
                   NSRunningApplication *left, NSRunningApplication *right) {
    return [(left.localizedName ?: left.bundleIdentifier)
        localizedStandardCompare:(right.localizedName
                                      ?: right.bundleIdentifier)];
  }];

  NSRect panelRect = NSMakeRect(0, 0, 500, 390);
  runningAppsPanel = [[NSPanel alloc]
      initWithContentRect:panelRect
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskResizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  runningAppsPanel.title = @"실행 중인 앱";
  runningAppsPanel.minSize = NSMakeSize(420, 300);
  runningAppsPanel.delegate = self;

  NSView *contentView = runningAppsPanel.contentView;
  NSTextField *instruction =
      [NSTextField labelWithString:@"추가할 앱을 더블클릭하세요."];
  instruction.frame = NSMakeRect(20, 354, 460, 20);
  instruction.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
  [contentView addSubview:instruction];

  NSScrollView *scrollView = [[[NSScrollView alloc]
      initWithFrame:NSMakeRect(20, 58, 460, 286)] autorelease];
  scrollView.hasVerticalScroller = YES;
  scrollView.borderType = NSBezelBorder;
  scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  runningAppsTableView =
      [[[NSTableView alloc] initWithFrame:scrollView.bounds] autorelease];
  NSTableColumn *column = [[[NSTableColumn alloc]
      initWithIdentifier:@"RunningApplication"] autorelease];
  column.title = @"앱 / Bundle ID";
  column.width = 440;
  [runningAppsTableView addTableColumn:column];
  runningAppsTableView.dataSource = self;
  runningAppsTableView.delegate = self;
  runningAppsTableView.rowHeight = 34;
  runningAppsTableView.usesAlternatingRowBackgroundColors = YES;
  runningAppsTableView.target = self;
  runningAppsTableView.doubleAction = @selector(addSelectedRunningApp:);
  scrollView.documentView = runningAppsTableView;
  [contentView addSubview:scrollView];

  NSButton *addButton = [[[NSButton alloc]
      initWithFrame:NSMakeRect(330, 18, 72, 28)] autorelease];
  addButton.title = @"추가";
  addButton.bezelStyle = NSBezelStyleRounded;
  addButton.target = self;
  addButton.action = @selector(addSelectedRunningApp:);
  addButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
  [contentView addSubview:addButton];

  NSButton *cancelButton = [[[NSButton alloc]
      initWithFrame:NSMakeRect(408, 18, 72, 28)] autorelease];
  cancelButton.title = @"취소";
  cancelButton.bezelStyle = NSBezelStyleRounded;
  cancelButton.target = self;
  cancelButton.action = @selector(closeRunningAppsPanel:);
  cancelButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
  [contentView addSubview:cancelButton];

  [runningAppsPanel center];
  [NSApp runModalForWindow:runningAppsPanel];
  [runningAppsPanel orderOut:nil];
  [runningAppsPanel release];
  runningAppsPanel = nil;
  runningAppsTableView = nil;
}

- (void)addSelectedRunningApp:(id)sender {
  NSInteger row = runningAppsTableView.selectedRow;
  if (row < 0 || row >= (NSInteger)runningApps.count) {
    NSBeep();
    return;
  }
  NSRunningApplication *app = runningApps[row];
  [self addBundleIdentifier:app.bundleIdentifier];
  [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)closeRunningAppsPanel:(id)sender {
  [NSApp abortModal];
}

- (void)windowWillClose:(NSNotification *)notification {
  if (notification.object == runningAppsPanel &&
      NSApp.modalWindow == runningAppsPanel) {
    [NSApp abortModal];
  }
}

- (void)removeApp:(id)sender {
  NSInteger row = tableView.selectedRow;
  if (row >= 0 && row < (NSInteger)bundleIDs.count) {
    [bundleIDs removeObjectAtIndex:row];
    [tableView reloadData];
    [self saveData];
  }
}

- (void)dealloc {
  if (runningAppsPanel) {
    [NSApp abortModal];
    [runningAppsPanel orderOut:nil];
    [runningAppsPanel release];
  }
  [appMetadataCache release];
  [runningApps release];
  [bundleIDs release];
  [super dealloc];
}

@end

#pragma mark - Tab 5: About Settings

@implementation DKSTAboutViewController

- (void)loadView {
  NSStackView *stackView =
      [[[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)] autorelease];
  stackView.orientation = NSUserInterfaceLayoutOrientationVertical;
  stackView.alignment = NSLayoutAttributeCenterX;
  stackView.spacing = 20;
  stackView.edgeInsets = NSEdgeInsetsMake(30, 30, 30, 30);
  self.view = stackView;

  // App Icon (128x128)
  NSImageView *iconView =
      [[[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 128, 128)] autorelease];
  iconView.image = [NSImage imageNamed:@"icon"];
  [iconView.widthAnchor constraintEqualToConstant:128].active = YES;
  [iconView.heightAnchor constraintEqualToConstant:128].active = YES;
  [stackView addView:iconView inGravity:NSStackViewGravityTop];

  [stackView setCustomSpacing:20 afterView:iconView];

  NSTextField *titleLabel =
      [NSTextField labelWithString:@"DKST macOS용 한글입력기"];
  titleLabel.font = [NSFont boldSystemFontOfSize:24];
  titleLabel.alignment = NSTextAlignmentCenter;
  [stackView addView:titleLabel inGravity:NSStackViewGravityTop];

  // Read IME Version from the bundled or installed input method Info.plist.
  NSDictionary *imePlist = DKSTIMEInfoPlist();
  NSString *imeVersion = imePlist[@"DKSTVersionDisplay"] ?: imePlist[@"CFBundleShortVersionString"] ?: @"Unknown";

  NSTextField *imeVerLabel = [NSTextField
      labelWithString:[NSString
                          stringWithFormat:@"입력기 버전: %@", imeVersion]];
  imeVerLabel.alignment = NSTextAlignmentCenter;
  [stackView addView:imeVerLabel inGravity:NSStackViewGravityTop];

  // Preferences Version from macro
#ifndef DKST_PREFS_VERSION
#define DKST_PREFS_VERSION "2.0.0"
#endif
  NSString *prefsVersion = @DKST_PREFS_VERSION;
  NSTextField *prefsVerLabel = [NSTextField
      labelWithString:[NSString
                          stringWithFormat:@"환경설정 버전: %@", prefsVersion]];
  prefsVerLabel.alignment = NSTextAlignmentCenter;
  [stackView addView:prefsVerLabel inGravity:NSStackViewGravityTop];

  NSButton *check = [NSButton buttonWithTitle:@"업데이트 확인…" target:self
                                       action:@selector(checkForUpdates:)];
  if (@available(macOS 12.0, *)) {
    check.toolTip = @"환경설정을 실행하면 하루 한 번 자동으로 확인합니다.";
  } else {
    check.title = @"GitHub에서 업데이트 확인…";
  }
  [stackView addView:check inGravity:NSStackViewGravityTop];

  // Links
  NSButton *githubButton = [NSButton buttonWithTitle:@"GitHub 페이지"
                                              target:self
                                              action:@selector(openGitHub:)];
  [githubButton setBordered:NO];
  NSMutableAttributedString *githubTitle = [[[NSMutableAttributedString alloc]
      initWithString:githubButton.title] autorelease];
  [githubTitle addAttribute:NSForegroundColorAttributeName
                      value:[NSColor linkColor]
                      range:NSMakeRange(0, githubTitle.length)];
  [githubTitle addAttribute:NSUnderlineStyleAttributeName
                      value:@(NSUnderlineStyleSingle)
                      range:NSMakeRange(0, githubTitle.length)];
  githubButton.attributedTitle = githubTitle;

  NSButton *supportButton = [NSButton buttonWithTitle:@"후원"
                                               target:self
                                               action:@selector(openSupport:)];
  [supportButton setBordered:NO];
  NSMutableAttributedString *supportTitle = [[[NSMutableAttributedString alloc]
      initWithString:supportButton.title] autorelease];
  [supportTitle addAttribute:NSForegroundColorAttributeName
                       value:[NSColor linkColor]
                       range:NSMakeRange(0, supportTitle.length)];
  [supportTitle addAttribute:NSUnderlineStyleAttributeName
                       value:@(NSUnderlineStyleSingle)
                       range:NSMakeRange(0, supportTitle.length)];
  supportButton.attributedTitle = supportTitle;

  NSStackView *linkRow =
      [NSStackView stackViewWithViews:@[ githubButton, supportButton ]];
  linkRow.spacing = 20;
  [stackView addView:linkRow inGravity:NSStackViewGravityTop];

  NSTextField *copyLabel =
      [NSTextField labelWithString:@"(C) 2026 DINKI'ssTyle"];
  copyLabel.alignment = NSTextAlignmentCenter;
  copyLabel.textColor = [NSColor secondaryLabelColor];
  copyLabel.font = [NSFont systemFontOfSize:11];
  [stackView addView:copyLabel inGravity:NSStackViewGravityTop];

  self.preferredContentSize = NSMakeSize(550, 465);
}

- (void)checkForUpdates:(id)sender {
  (void)sender;
  DKSTCheckUpdates(YES);
}

- (void)openGitHub:(id)sender {
  [[NSWorkspace sharedWorkspace]
      openURL:[NSURL
                  URLWithString:
                      @"https://github.com/DINKIssTyle/DINKIssTyle-IME-macOS"]];
}

- (void)openSupport:(id)sender {
  [[NSWorkspace sharedWorkspace]
      openURL:[NSURL URLWithString:@"https://github.com/sponsors/DINKIssTyle"]];
}

@end
