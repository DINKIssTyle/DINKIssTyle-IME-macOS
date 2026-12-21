#import <Foundation/Foundation.h>

static inline BOOL DKSTCheckDue(NSDate *last, NSDate *now) {
  return ![last isKindOfClass:NSDate.class] || [last compare:now] == NSOrderedDescending ||
      ![NSCalendar.currentCalendar isDate:last inSameDayAsDate:now];
}

static inline BOOL DKSTNumericVersion(NSString *version) {
  return version && [version rangeOfString:@"^[0-9]+([.][0-9]+){2,3}$"
                              options:NSRegularExpressionSearch].length == version.length &&
         version.length > 0;
}

static inline BOOL DKSTValidPackage(NSString *display, NSString *build, NSString *installed,
                                    NSString *url, NSString *type, NSString *channel) {
  if (channel.length || ![type isEqual:@"package"] || !DKSTNumericVersion(display) ||
      !DKSTNumericVersion(build) || !DKSTNumericVersion(installed) ||
      [build compare:installed options:NSNumericSearch] != NSOrderedDescending ||
      !([build isEqual:display] || [build hasPrefix:[display stringByAppendingString:@"."]])) return NO;
  NSString *expected = [NSString stringWithFormat:
      @"https://github.com/DINKIssTyle/DINKIssTyle-IME-macOS/releases/download/v%@/DKST-%@-macOS.pkg",
      display, display];
  return [expected isEqual:url];
}
