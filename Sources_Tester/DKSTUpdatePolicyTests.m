#import "../Sources/PreferencesApp/DKSTUpdatePolicy.h"

int main(void) {
  @autoreleasepool {
    NSDate *now = NSDate.date;
    NSCAssert(DKSTCheckDue(nil, now), @"first launch");
    NSCAssert(!DKSTCheckDue(now, now), @"same day");
    NSCAssert(DKSTCheckDue([now dateByAddingTimeInterval:-90000], now), @"next day");
    NSCAssert(DKSTCheckDue([now dateByAddingTimeInterval:60], now), @"clock reset");
    NSString *url = @"https://github.com/DINKIssTyle/DINKIssTyle-IME-macOS/releases/download/v2.8.10/DKST-2.8.10-macOS.pkg";
    NSCAssert(DKSTValidPackage(@"2.8.10", @"2.8.10.1", @"2.8.9.1", url, @"package", nil), @"numeric version");
    for (NSString *bad in @[@"2.8.10.1", @"2.8.11.1", @"2.8.10-beta", @"", @"unknown"]) {
      NSCAssert(!DKSTValidPackage(@"2.8.10", @"2.8.10.1", bad, url, @"package", nil), @"bad installed version");
    }
    for (NSString *bad in @[@"2.8.10-rc1", @"2.8.10-beta", @"2.8.9", @""]) {
      NSCAssert(!DKSTValidPackage(bad, @"2.8.10.1", @"2.8.7", url, @"package", nil), @"non-release");
    }
    NSCAssert(!DKSTValidPackage(@"2.8.10", @"2.8.10.1", @"2.8.7", url, @"package", @"beta"), @"channel");
    NSCAssert(!DKSTValidPackage(@"2.8.10", @"2.8.10.1", @"2.8.7", url, @"application", nil), @"type");
    NSCAssert(!DKSTValidPackage(@"2.8.10", @"2.8.10.1", @"2.8.7", [url stringByAppendingString:@".zip"], @"package", nil), @"URL");
  }
  return 0;
}
