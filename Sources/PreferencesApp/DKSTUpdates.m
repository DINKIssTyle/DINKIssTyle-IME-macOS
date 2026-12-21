#import "DKSTUpdateLoader.h"
#import "DKSTUpdatePolicy.h"
#import <Carbon/Carbon.h>
#import <Security/Security.h>
#import <Sparkle/Sparkle.h>

static NSString *const systemPath = @"/Library/Input Methods/DKST.app";
static NSString *const pendingKey = @"DKSTPendingInstallation";
static NSString *const lastKey = @"DKSTLastAutomaticCheck";
static NSString *const sourceID = @"com.dinkisstyle.inputmethod.DKST.hangul";

static NSString *userPath(void) {
  return [@"~/Library/Input Methods/DKST.app" stringByExpandingTildeInPath];
}

static NSDictionary *info(NSString *path) {
  return [NSDictionary dictionaryWithContentsOfFile:
      [path stringByAppendingPathComponent:@"Contents/Info.plist"]];
}

static BOOL verifiedSystemApp(void) {
  SecStaticCodeRef code = NULL;
  SecRequirementRef requirement = NULL;
  NSString *rule = @"anchor apple generic and identifier \"com.dinkisstyle.inputmethod.DKST\" and certificate leaf[subject.OU] = \"QQ3GJ5KGP2\"";
  BOOL ok = SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:systemPath],
      kSecCSDefaultFlags, &code) == errSecSuccess &&
      SecRequirementCreateWithString((__bridge CFStringRef)rule, kSecCSDefaultFlags,
                                     &requirement) == errSecSuccess &&
      SecStaticCodeCheckValidity(code, kSecCSStrictValidate | kSecCSCheckNestedCode |
                                 kSecCSCheckAllArchitectures, requirement) == errSecSuccess;
  if (code) CFRelease(code);
  if (requirement) CFRelease(requirement);
  return ok;
}

static void notice(NSString *text) {
  NSAlert *alert = [NSAlert new];
  alert.messageText = @"DKST 업데이트";
  alert.informativeText = text;
  [alert runModal];
}

static BOOL sourceSelected(void) {
  TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
  if (!current) return NO;
  BOOL selected = [sourceID isEqual:(__bridge NSString *)
      TISGetInputSourceProperty(current, kTISPropertyInputSourceID)];
  CFRelease(current);
  return selected;
}

static BOOL registerSource(BOOL select) {
  OSStatus result = TISRegisterInputSource((__bridge CFURLRef)[NSURL fileURLWithPath:systemPath]);
  NSDictionary *filter = @{(__bridge NSString *)kTISPropertyInputSourceID:sourceID};
  NSArray *sources = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter, true));
  for (id value in sources) {
    TISInputSourceRef source = (__bridge TISInputSourceRef)value;
    if (TISEnableInputSource(source) == noErr && (!select || TISSelectInputSource(source) == noErr))
      return YES;
  }
  NSLog(@"DKST update: input source registration status %d", (int)result);
  return NO;
}

// Sparkle relaunches the original settings path. Move only this user's
// approved, unchanged copy, after the new system installation is verified.
static BOOL finishInstall(void) {
  NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
  NSDictionary *pending = [defaults dictionaryForKey:pendingKey];
  if (!pending) return NO;
  [defaults removeObjectForKey:pendingKey];
  [defaults synchronize];
  if (![pending[@"build"] isEqual:info(systemPath)[@"CFBundleVersion"]] || !verifiedSystemApp())
    return NO;
  NSFileManager *fm = NSFileManager.defaultManager;
  BOOL migrate = pending[@"userBuild"] != nil;
  BOOL reopen = migrate && [NSBundle.mainBundle.bundlePath hasPrefix:[userPath() stringByAppendingString:@"/"]];
  if (migrate && [fm fileExistsAtPath:userPath()]) {
    NSString *backup = pending[@"backup"];
    NSString *dir = [@"~/Library/Application Support/DKST/Backups/" stringByExpandingTildeInPath];
    if (![backup isKindOfClass:NSString.class] ||
        ![userPath().stringByResolvingSymlinksInPath isEqual:userPath()] ||
        ![pending[@"userBuild"] isEqual:info(userPath())[@"CFBundleVersion"]] ||
        ![backup.stringByDeletingLastPathComponent isEqual:dir.stringByStandardizingPath] ||
        ![fm contentsEqualAtPath:backup andPath:userPath()] ||
        ![fm trashItemAtURL:[NSURL fileURLWithPath:userPath()] resultingItemURL:NULL error:nil]) {
      notice(@"시스템 설치는 완료됐지만 사용자 설치본을 정리하지 못했습니다. 두 설치 위치를 확인해 주세요.");
      return NO;
    }
  }
  if (!registerSource([pending[@"selected"] boolValue]))
    notice(@"업데이트를 설치했습니다. 입력기가 보이지 않으면 로그아웃 후 다시 로그인해 주세요.");
  if (reopen) {
    NSURL *url = [NSURL fileURLWithPath:[systemPath stringByAppendingPathComponent:@"Contents/Resources/DKSTSettings.app"]];
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.createsNewApplicationInstance = YES;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config
      completionHandler:^(NSRunningApplication *app, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (app) [NSApp terminate:nil];
          else notice(error.localizedDescription);
        });
      }];
    return YES;
  }
  return NO;
}

@interface DKSTUpdates : SPUStandardUserDriver <DKSTUpdateService, SPUUpdaterDelegate>
@property(nonatomic,strong) SPUUpdater *updater;
@property(nonatomic,copy) NSDictionary *installation;
@end

@implementation DKSTUpdates
+ (void)checkManually:(BOOL)manual {
  static DKSTUpdates *driver;
  NSString *path = NSBundle.mainBundle.bundlePath;
  for (int i = 0; i < 3; i++) path = path.stringByDeletingLastPathComponent;
  if (!([path isEqual:systemPath] || [path isEqual:userPath()])) {
    if (manual) [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
      @"https://github.com/DINKIssTyle/DINKIssTyle-IME-macOS/releases"]];
    return;
  }
  if (!manual && finishInstall()) return;
  NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
  if (!manual && !DKSTCheckDue([defaults objectForKey:lastKey], NSDate.date)) return;
  if (!driver) {
    NSBundle *host = [NSBundle bundleWithPath:path];
    if (![host.bundleIdentifier isEqual:@"com.dinkisstyle.inputmethod.DKST"]) {
      if (manual) notice(@"설치된 DKST 입력기를 찾을 수 없습니다.");
      return;
    }
    driver = [[self alloc] initWithHostBundle:host delegate:nil];
    driver.updater = [[SPUUpdater alloc] initWithHostBundle:host applicationBundle:NSBundle.mainBundle
                                               userDriver:driver delegate:driver];
    NSError *error = nil;
    if (![driver.updater startUpdater:&error]) {
      driver.updater = nil;
      driver = nil;
      if (manual) notice(error.localizedDescription);
      return;
    }
  }
  if (manual) {
    if (driver.updater.canCheckForUpdates) [driver.updater checkForUpdates];
    else notice(@"업데이트를 확인하고 있습니다. 잠시 후 다시 시도해 주세요.");
  } else if (!driver.updater.sessionInProgress) {
    [defaults setObject:NSDate.date forKey:lastKey];
    [driver.updater checkForUpdatesInBackground];
  }
}

- (BOOL)updater:(SPUUpdater *)updater shouldProceedWithUpdate:(SUAppcastItem *)item
    updateCheck:(SPUUpdateCheck)check error:(NSError **)error {
  if (item.signingValidationStatus != SPUAppcastSigningValidationStatusSucceeded ||
      item.informationOnlyUpdate || item.releaseNotesURL || item.contentLength == 0) {
    if (error) *error = [NSError errorWithDomain:@"DKSTUpdates" code:2 userInfo:@{
        NSLocalizedDescriptionKey:@"서명된 정식 업데이트 정보를 확인할 수 없습니다."}];
    return NO;
  }
  for (NSString *path in @[systemPath, userPath()]) {
    if (![NSFileManager.defaultManager fileExistsAtPath:path]) continue;
    NSDictionary *installed = info(path);
    if (![installed[@"CFBundleIdentifier"] isEqual:updater.hostBundle.bundleIdentifier] ||
        !DKSTValidPackage(item.displayVersionString, item.versionString, installed[@"CFBundleVersion"],
                          item.fileURL.absoluteString, item.installationType, item.channel)) {
      if (error) *error = [NSError errorWithDomain:@"DKSTUpdates" code:1 userInfo:@{
        NSLocalizedDescriptionKey:@"설치된 두 위치의 버전 또는 정식 패키지 정보를 확인할 수 없어 설치를 중단했습니다."}];
      return NO;
    }
  }
  return YES;
}

- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state
                                reply:(void (^)(SPUUserUpdateChoice))reply {
  [super dismissUpdateInstallation];
  self.installation = nil;
  NSError *problem = nil;
  if (![self updater:self.updater shouldProceedWithUpdate:item
          updateCheck:SPUUpdateCheckUpdatesInBackground error:&problem]) {
    notice(problem.localizedDescription);
    reply(SPUUserUpdateChoiceDismiss);
    return;
  }
  NSFileManager *fm = NSFileManager.defaultManager;
  BOOL migrate = [fm fileExistsAtPath:userPath()];
  NSAlert *alert = [NSAlert new];
  alert.messageText = [NSString stringWithFormat:@"DKST %@ 업데이트", item.displayVersionString];
  alert.informativeText = [NSString stringWithFormat:@"현재 버전 %@\n\n%@\n\n설치 중 입력기와 환경설정이 종료됩니다. 입력 중인 글을 먼저 확정해 주세요.%@",
      self.updater.hostBundle.infoDictionary[@"CFBundleShortVersionString"], item.itemDescription ?: @"",
      migrate ? @"\n사용자 설치본을 백업하고 모든 사용자를 위한 시스템 설치로 이전합니다." : @""];
  [alert addButtonWithTitle:migrate ? @"이전 및 업데이트 설치" : @"업데이트 설치"].keyEquivalent = @"";
  [alert addButtonWithTitle:@"나중에"].keyEquivalent = @"\033";
  if ([alert runModal] != NSAlertFirstButtonReturn) {
    reply(SPUUserUpdateChoiceDismiss);
    return;
  }
  NSMutableDictionary *pending = [@{@"build":item.versionString} mutableCopy];
  if (migrate) {
    NSString *dir = [@"~/Library/Application Support/DKST/Backups" stringByExpandingTildeInPath];
    NSString *backup = [dir stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSError *error = nil;
    NSString *version = info(userPath())[@"CFBundleVersion"];
    if (!version || ![userPath().stringByResolvingSymlinksInPath isEqual:userPath()] ||
        ![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![fm copyItemAtPath:userPath() toPath:backup error:&error]) {
      notice(error.localizedDescription ?: @"사용자 설치본을 백업할 수 없습니다.");
      reply(SPUUserUpdateChoiceDismiss);
      return;
    }
    pending[@"userBuild"] = version;
    pending[@"backup"] = backup;
  }
  self.installation = pending;
  reply(SPUUserUpdateChoiceInstall);
}

- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply {
  reply(SPUUserUpdateChoiceInstall);
}

- (void)updater:(SPUUpdater *)updater willInstallUpdate:(SUAppcastItem *)item {
  if (![self.installation[@"build"] isEqual:item.versionString]) return;
  NSMutableDictionary *pending = self.installation.mutableCopy;
  pending[@"selected"] = @(sourceSelected());
  [NSUserDefaults.standardUserDefaults setObject:pending forKey:pendingKey];
  [NSUserDefaults.standardUserDefaults synchronize];
}
@end
