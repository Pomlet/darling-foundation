#import <Foundation/NSArray.h>
#import <Foundation/NSFormatter.h>
#import <Foundation/NSString.h>

@interface NSPersonNameComponentsFormatter : NSFormatter
@end

@implementation NSPersonNameComponentsFormatter

- (NSString *)stringFromPersonNameComponents:(id)components
{
    if (!components) return @"";

    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *key in @[@"namePrefix", @"givenName", @"middleName", @"familyName", @"nameSuffix"]) {
        NSString *part = [components valueForKey:key];
        if ([part length]) [parts addObject:part];
    }
    return [parts componentsJoinedByString:@" "];
}

- (NSString *)stringForObjectValue:(id)object
{
    return [self stringFromPersonNameComponents:object];
}

@end
