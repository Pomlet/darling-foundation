#import <Foundation/NSObject.h>

@interface NSScriptSuiteRegistry : NSObject {}
+ (NSScriptSuiteRegistry *)sharedScriptSuiteRegistry;
+ (void)setSharedScriptSuiteRegistry:(NSScriptSuiteRegistry *)registry;
@end
