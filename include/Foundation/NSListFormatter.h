#import <Foundation/NSFormatter.h>

@class NSArray<ObjectType>, NSLocale, NSString;

NS_ASSUME_NONNULL_BEGIN

// Joins items into a locale's list form, such as "A, B, and C".
@interface NSListFormatter : NSFormatter
{
    NSLocale *_locale;
    NSFormatter *_itemFormatter;
}

@property (null_resettable, copy) NSLocale *locale;
@property (nullable, copy) NSFormatter *itemFormatter;

+ (NSString *)localizedStringByJoiningStrings:(NSArray<NSString *> *)strings;

- (nullable NSString *)stringFromItems:(NSArray *)items;
- (nullable NSString *)stringForObjectValue:(nullable id)obj;

@end

NS_ASSUME_NONNULL_END
