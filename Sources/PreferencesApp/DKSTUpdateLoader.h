#import <Cocoa/Cocoa.h>

@protocol DKSTUpdateService <NSObject>
+ (void)checkManually:(BOOL)manual;
@end

// Sparkle is loaded only by the settings process on supported systems.
static inline void DKSTCheckUpdates(BOOL manual) {
  if (@available(macOS 12.0, *)) {
    NSString *path = [NSBundle.mainBundle.builtInPlugInsPath
        stringByAppendingPathComponent:@"DKSTUpdates.bundle"];
    Class<DKSTUpdateService> service = [NSBundle bundleWithPath:path].principalClass;
    if (service && [service respondsToSelector:@selector(checkManually:)]) {
      [service checkManually:manual];
      return;
    }
  }
  if (manual) {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
        @"https://github.com/DINKIssTyle/DINKIssTyle-IME-macOS/releases"]];
  }
}
