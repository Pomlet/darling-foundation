//
//  NSJSONSerialization.m
//  Foundation
//
//  Copyright (c) 2014 Apportable. All rights reserved.
//

#import <Foundation/NSJSONSerialization.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDecimalNumber.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/FoundationErrors.h>
#import <Foundation/NSError.h>
#import <Foundation/FoundationErrors.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSStream.h>
#import <Foundation/NSString.h>
#import "NSObjectInternal.h"
#import "NSBOMEncoding.h"
#import <CoreFoundation/CFCharacterSet.h>
#import <limits.h>
#import <math.h>
#import <xlocale.h>

@interface _NSJSONReader : NSObject
{
    id input;
    NSJSONReadingOptions kind;
    NSError *error;
}
@end

@interface _NSJSONWriter : NSObject
{
    NSOutputStream *outputStream;
    NSJSONWritingOptions kind;
    char *dataBuffer;
    NSUInteger dataBufferLen;
    NSUInteger dataLen;
    BOOL freeDataBuffer;
    char *tempBuffer;
    NSUInteger tempBufferLen;
    NSInteger totalDataWritten;
}
- (int)appendString:(NSString *)string range:(NSRange)range;
@end

@implementation _NSJSONReader

+ (BOOL)validForJSON:(id)obj depth:(NSUInteger)depth allowFragments:(BOOL)frags
{
    BOOL isString = [obj isNSString__];
    BOOL isNumber = [obj isNSNumber__];
    BOOL isArray = [obj isNSArray__];
    BOOL isDictionary = [obj isNSDictionary__];
    BOOL isNull = obj == [NSNull null];

    if (isString || isNumber || isNull)
    {
        // At the top level, only with fragments allowed.
        return depth != 1 || frags;
    }
    else if (isArray)
    {
        for (id item in (NSArray *)obj)
        {
            if (![_NSJSONReader validForJSON:item depth:depth + 1 allowFragments:frags])
            {
                return NO;
            }
        }
        return YES;
    }
    else if (isDictionary)
    {
        for (id key in (NSDictionary *)obj)
        {
            id item = [(NSDictionary *)obj objectForKey:key];
            if (![_NSJSONReader validForJSON:key depth:depth + 1 allowFragments:frags])
            {
                return NO;
            }
            if (![_NSJSONReader validForJSON:item depth:depth + 1 allowFragments:frags])
            {
                return NO;
            }
        }
        return YES;
    }
    return NO;
}

- (id)init
{
    self = [super init];
    if (self)
    {

    }
    return self;
}

- (void)dealloc
{
    [input release];
    [error release];
    [super dealloc];
}

- (id)parseStream:(NSInputStream *)stream options:(NSJSONReadingOptions)opts
{
    id parsed = nil;
    if (kind == 0)
    {
        NSMutableData *data = [[NSMutableData alloc] init];

        uint8_t buffer[4096];
        NSInteger length;
        while ((length = [stream read:buffer maxLength:sizeof(buffer)]) > 0)
        {
            [data appendBytes:buffer length:(NSUInteger)length];
        }

        if (length < 0 || [stream streamStatus] == NSStreamStatusError)
        {
            [self setError:[stream streamError]];
        }
        else
        {
            parsed = [self parseData:data options:opts];
        }
        [data release];
    }
    return parsed;
}

- (id)parseData:(NSData *)data options:(NSJSONReadingOptions)opts
{
    id parsed = nil;
    if (kind == 0)
    {
        NSUInteger bom = 0;
        NSStringEncoding encoding = [self findEncodingFromData:data withBOMSkipLength:&bom];
        if (encoding != NSUTF8StringEncoding)
        {
            NSString *str = [[NSString alloc] initWithBytes:[data bytes] length:[data length] encoding:encoding];
            data = [str dataUsingEncoding:NSUTF8StringEncoding];
            [str release];
            if (data == nil)
            {
                // TODO: fault here with an error?
                // and how can this even reasonably happen? JSON
                return nil;
            }
        }
        return [self parseUTF8JSONData:data skipBytes:bom options:opts];
    }
    return [parsed autorelease];
}

- (NSStringEncoding)findEncodingFromData:(NSData *)data withBOMSkipLength:(NSUInteger *)bomLength
{
    NSStringEncoding encoding = NSUTF8StringEncoding;
    uint32_t BOM;

    if ([data length] > 4)
    {
        [data getBytes:&BOM length:4];
        _NSDetectEncodingFromBOM(BOM, &encoding, bomLength);
    }

    return encoding;
}

static inline unichar incrementBuffer(unichar **buffer) {
    *buffer = *buffer + 1;
    return **buffer;
}

static inline BOOL is_utf8_whitespace(unichar *buffer) {
    return *buffer < 0x80 && isspace(*buffer);
}

static inline BOOL is_surrogate_lead(unichar c)
{
    return 0xD800 <= c && c <= 0xDBFF;
}

static inline BOOL is_surrogate_trail(unichar c)
{
    return 0xDC00 <= c && c <= 0xDFFF;
}

static inline BOOL allowsJSON5(NSJSONReadingOptions opts) {
    return (opts & NSJSONReadingJSON5Allowed) != 0;
}

static void setReadError(_NSJSONReader *reader, NSString *description) {
    [reader setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
        NSLocalizedDescriptionKey: description
    }]];
}

static inline BOOL isDigit(unichar c) {
    return '0' <= c && c <= '9';
}

static inline int hexDigitValue(unichar c) {
    if (isDigit(c)) {
        return c - '0';
    }
    if ('a' <= c && c <= 'f') {
        return c - 'a' + 10;
    }
    if ('A' <= c && c <= 'F') {
        return c - 'A' + 10;
    }
    return -1;
}

// Matches an exact, case-sensitive ASCII literal without reading past the terminating NUL.
static BOOL matchLiteral(const unichar *data, const char *literal) {
    for (; *literal != '\0'; literal++, data++) {
        if (*data != (unsigned char)*literal) {
            return NO;
        }
    }
    return YES;
}

static inline BOOL isLineTerminator(unichar c) {
    return c == '\n' || c == '\r' || c == 0x2028 || c == 0x2029;
}

// JSON5 white space adds vertical tab, form feed, the line and paragraph separators, the byte order mark
// and the other space separators to JSON's (https://spec.json5.org/#white-space).
static BOOL isJSON5Whitespace(unichar c) {
    if (c < 0x80) {
        return c == ' ' || ('\t' <= c && c <= '\r');
    }
    if (c == 0x2028 || c == 0x2029 || c == 0xFEFF) {
        return YES;
    }
    return CFCharacterSetIsCharacterMember(CFCharacterSetGetPredefined(kCFCharacterSetWhitespace), c);
}

// Advances past white space and, in JSON5, comments. Fails on a block comment without an end.
static BOOL skipIgnorable(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts) {
    unichar *data = *buffer;
    BOOL json5 = allowsJSON5(opts);

    while (YES) {
        if (json5 ? isJSON5Whitespace(*data) : is_utf8_whitespace(data)) {
            data++;
        } else if (json5 && data[0] == '/' && data[1] == '/') {
            data += 2;
            while (*data != '\0' && !isLineTerminator(*data)) {
                data++;
            }
        } else if (json5 && data[0] == '/' && data[1] == '*') {
            data += 2;
            while (*data != '\0' && !(data[0] == '*' && data[1] == '/')) {
                data++;
            }
            if (*data == '\0') {
                *buffer = data;
                setReadError(reader, @"unterminated comment");
                return NO;
            }
            data += 2;
        } else {
            break;
        }
    }

    *buffer = data;
    return YES;
}

// Like skipIgnorable, and fails when skipping reaches the end of the document, as more must follow.
static inline BOOL skipWhitespace(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts) {
    unichar *start = *buffer;

    if (!skipIgnorable(reader, buffer, opts)) {
        return NO;
    }
    if (**buffer == '\0' && *buffer != start) {
        setReadError(reader, @"unexpected end of document");
        return NO;
    }
    return YES;
}

static inline NSDictionary *parseDictionary(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);
static inline NSArray *parseArray(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);
static inline NSString *parseString(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);
static NSString *parseKey(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);
static inline NSNumber *parseNumber(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);
static inline NSNumber *parseBoolean(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);
static inline NSNull *parseNull(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);
static inline id parseObject(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth);

#define STACK_SIZE 31

typedef enum {
    JSONErrorNone = 0,
    JSONErrorEOF,
    JSONErrorMalformedDictionary,
    JSONErrorMalformedArray,
    JSONErrorMalformedStringEscaping,
    JSONErrorUnterminatedString,
    JSONErrorData, // NOTE: pass-through, handled by non-collection element's parser, e.g. parseNumber
    JSONErrorCatastrophic,
} JSONError;

static inline NSDictionary *parseDictionary(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth)
{
    NSDictionary *dictionary = nil;
    id stack_keys[STACK_SIZE];
    id stack_values[STACK_SIZE];
    id *keys = &stack_keys[0];
    id *values = &stack_values[0];
    NSUInteger count = 0;
    NSUInteger capacity = STACK_SIZE;
    JSONError failure = JSONErrorNone;

    incrementBuffer(buffer); //skip '{'

    while (**buffer != '}') {
        if (!skipWhitespace(reader, buffer, opts)) {
            failure = JSONErrorData;
            break;
        }
        if (**buffer == '}') {
            failure = JSONErrorNone;
            break;
        }

        id key = parseKey(reader, buffer, opts, depth);
        if (key == nil) {
            failure = JSONErrorData;
            break;
        }

        if (!skipWhitespace(reader, buffer, opts)) {
            failure = JSONErrorData;
            break;
        }

        if (**buffer != ':') {
            failure = JSONErrorMalformedDictionary;
            break;
        } else if (!incrementBuffer(buffer)) {
            failure = JSONErrorEOF;
            break;
        }

        if (!skipWhitespace(reader, buffer, opts)) {
            failure = JSONErrorData;
            break;
        }

        id value = parseObject(reader, buffer, opts, depth);
        if (value == nil) {
            failure = JSONErrorData;
            break;
        }

        if (!skipWhitespace(reader, buffer, opts)) {
            failure = JSONErrorData;
            break;
        }

        if (**buffer == ',') {
            incrementBuffer(buffer);
        } else if (**buffer == '}') {
            failure = JSONErrorNone;
        } else {
            if (**buffer == '\0') {
                failure = JSONErrorEOF;
            } else {
                failure = JSONErrorMalformedDictionary;
            }
            break;
        }

        if (count + 1 > STACK_SIZE &&
            keys == &stack_keys[0] &&
            values == &stack_values[0]) {
            capacity *= 2;
            keys = malloc(sizeof(id) * capacity);
            if (keys == NULL) {
                failure = JSONErrorCatastrophic;
                break;
            }
            values = malloc(sizeof(id) * capacity);
            if (values == NULL) {
                failure = JSONErrorCatastrophic;
                break;
            }
            memcpy(keys, &stack_keys[0], sizeof(id) * count);
            memcpy(values, &stack_values[0], sizeof(id) * count);
        } else if (count + 1 > capacity) {
            capacity *= 2;
            keys = realloc(keys, sizeof(id) * capacity);
            if (keys == NULL) {
                failure = JSONErrorCatastrophic;
                break;
            }
            values = realloc(values, sizeof(id) * capacity);
            if (values == NULL) {
                failure = JSONErrorCatastrophic;
                break;
            }
        }

        keys[count] = key;
        values[count] = value;
        count++;
    }

    if (!failure) {
        incrementBuffer(buffer); // consume }
        if ((opts & NSJSONReadingMutableContainers) != 0) {
            dictionary = (NSDictionary *)CFDictionaryCreateMutable(kCFAllocatorDefault, count, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
            for (NSUInteger idx = 0; idx < count; idx++) {
                if ([(NSObject *)keys[idx] respondsToSelector:@selector(copyWithZone:)]) {
                    CFDictionarySetValue((CFMutableDictionaryRef)dictionary, keys[idx], values[idx]);
                } else {
                    CFRelease((CFMutableDictionaryRef)dictionary);
                    dictionary = nil;
                    // does this throw?
                    // @throw [NSException exceptionWithName:NSInvalidArgumentException reason:[NSString stringWithFormat:@""] userInfo:@{}];
                    break;
                }
            }
        } else {
            dictionary = (NSDictionary *)CFDictionaryCreate(kCFAllocatorDefault, (const void **)keys, (const void **)values, count, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        }
    } else {
        handleParseFailure(reader, failure);
    }

    for (NSUInteger idx = 0; idx < count; idx++) {
        if (keys != &stack_keys[0] && keys != NULL) {
            [keys[idx] release];
        } else if (keys == NULL) {
            [stack_keys[idx] release];
        }
        if (values != NULL) {
            [values[idx] release];
        } else if (values == NULL) {
            [stack_values[idx] release];
        }
    }

    if (keys != &stack_keys[0] && keys != NULL) {
        free(keys);
    }

    if (values != &stack_values[0] && values != NULL) {
        free(values);
    }

    return dictionary;
}

static inline NSArray *parseArray(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth) {
    NSArray *array = nil;
    id stack_values[STACK_SIZE];
    id *values = &stack_values[0];
    NSUInteger count = 0;
    NSUInteger capacity = STACK_SIZE;
    JSONError failure = JSONErrorNone;

    incrementBuffer(buffer); //skip '['

    while (**buffer != ']') {
        if (!skipWhitespace(reader, buffer, opts)) {
            failure = JSONErrorData;
            break;
        }
        if (**buffer == ']') {
            failure = JSONErrorNone;
            break;
        }

        id value = parseObject(reader, buffer, opts, depth);
        if (value == nil) {
            failure = JSONErrorData;
            break;
        }

        if (!skipWhitespace(reader, buffer, opts)) {
            failure = JSONErrorData;
            break;
        }

        if (**buffer == ',') {
            incrementBuffer(buffer);
        } else if (**buffer == ']') {
            failure = JSONErrorNone;
        } else {
            if (**buffer == '\0') {
                failure = JSONErrorEOF;
            } else {
                failure = JSONErrorMalformedArray;
            }
            break;
        }

        if (count + 1 > STACK_SIZE &&
            values == &stack_values[0]) {
            capacity *= 2;
            values = malloc(sizeof(id) * capacity);
            if (values == NULL) {
                failure = JSONErrorCatastrophic;
                break;
            }
            memcpy(values, &stack_values[0], sizeof(id) * count);
        } else if (count + 1 > capacity) {
            capacity *= 2;
            values = realloc(values, sizeof(id) * capacity);
            if (values == NULL) {
                failure = JSONErrorCatastrophic;
                break;
            }
        }

        values[count] = value;
        count++;
    }

    if (!failure) {
        incrementBuffer(buffer); // consume ]
        if ((opts & NSJSONReadingMutableContainers) != 0) {
            array = (NSArray *)CFArrayCreateMutable(kCFAllocatorDefault, count, &kCFTypeArrayCallBacks);
            for (CFIndex idx = 0; idx < count; idx++) {
                id object = values[idx];
                CFArrayInsertValueAtIndex((CFMutableArrayRef)array, idx, (const void *)object);
            }
        } else {
            array = (NSArray *)CFArrayCreate(kCFAllocatorDefault, (const void **)values, count, &kCFTypeArrayCallBacks);
        }
    } else {
        handleParseFailure(reader, failure);
    }

    for (NSUInteger idx = 0; idx < count; idx++) {
        if (values != NULL) {
            [values[idx] release];
        } else if (values == NULL) {
            [stack_values[idx] release];
        }
    }

    if (values != &stack_values[0] && values != NULL) {
        free(values);
    }

    return array;
}

static inline void handleParseFailure(_NSJSONReader *reader, JSONError failure) {
    switch(failure) {
        case JSONErrorEOF:
            // "{\"foo\" : \"bar\""
            // "[1,2" (improper terminator)
            [reader setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                NSLocalizedDescriptionKey: @"unexpected end of document"
            }]];
            break;
        case JSONErrorMalformedDictionary:
            // "{\"foo\" \"bar\"" (improper separator)
            [reader setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                NSLocalizedDescriptionKey: @"unable to parse dictionary"
            }]];
            break;
        case JSONErrorMalformedArray:
            // "[1 2" (improper separator)
            [reader setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                NSLocalizedDescriptionKey: @"unable to parse array"
            }]];
            break;
        case JSONErrorMalformedStringEscaping:
            [reader setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                NSLocalizedDescriptionKey: @"unable to parse string; invalid escaping"
            }]];
            break;
        case JSONErrorUnterminatedString:
            [reader setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                NSLocalizedDescriptionKey: @"unterminated string literal"
            }]];
            break;
        case JSONErrorCatastrophic:
            [reader setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                NSLocalizedDescriptionKey: @"unable to parse document; out of memory"
            }]];
            break;
        case JSONErrorNone:
        case JSONErrorData:
        default:
            break;
    }
}

typedef struct {
    unichar *characters;
    NSUInteger count;
    NSUInteger capacity;
    unichar storage[STACK_SIZE];
} JSONCharacters;

static inline void initCharacters(JSONCharacters *text) {
    text->characters = text->storage;
    text->count = 0;
    text->capacity = STACK_SIZE;
}

static BOOL appendCharacter(_NSJSONReader *reader, JSONCharacters *text, unichar c) {
    if (text->count == text->capacity) {
        NSUInteger capacity = text->capacity * 2;
        BOOL inlineStorage = text->characters == text->storage;
        unichar *grown = inlineStorage ? malloc(sizeof(unichar) * capacity) : realloc(text->characters, sizeof(unichar) * capacity);

        if (grown == NULL) {
            setReadError(reader, @"unable to parse document; out of memory");
            return NO;
        }
        if (inlineStorage) {
            memcpy(grown, text->storage, sizeof(unichar) * text->count);
        }
        text->characters = grown;
        text->capacity = capacity;
    }

    text->characters[text->count++] = c;
    return YES;
}

// Returns a retained string and gives up the character storage.
static NSString *createString(JSONCharacters *text, NSJSONReadingOptions opts) {
    NSString *string;

    if ((opts & NSJSONReadingMutableLeaves) != 0) {
        string = [[NSMutableString alloc] initWithCharacters:text->characters length:text->count];
    } else if (text->characters != text->storage) {
        string = [[NSString alloc] initWithCharactersNoCopy:text->characters length:text->count freeWhenDone:YES];
        text->characters = text->storage;
    } else {
        string = [[NSString alloc] initWithCharacters:text->characters length:text->count];
    }
    return string;
}

static inline void freeCharacters(JSONCharacters *text) {
    if (text->characters != text->storage) {
        free(text->characters);
    }
}

static BOOL readHexCharacter(unichar **buffer, int digits, unichar *value) {
    unichar result = 0;

    for (int idx = 0; idx < digits; idx++) {
        int digit = hexDigitValue((*buffer)[idx]);
        if (digit < 0) {
            return NO;
        }
        result = result * 16 + digit;
    }

    *buffer += digits;
    *value = result;
    return YES;
}

// JSON5 escapes beyond JSON's (https://spec.json5.org/#escapes). escaped points at the character after
// the backslash.
static BOOL appendJSON5Escape(_NSJSONReader *reader, unichar **buffer, unichar *escaped, JSONCharacters *text) {
    unichar *data = escaped + 1;
    unichar decoded;

    switch (*escaped) {
        case '\0':
        case '1': case '2': case '3': case '4': case '5': case '6': case '7': case '8': case '9':
            goto invalid;
        case '0':
            if (isDigit(*data)) {
                goto invalid;
            }
            decoded = '\0';
            break;
        case 'v':
            decoded = '\v';
            break;
        case 'x':
            if (!readHexCharacter(&data, 2, &decoded)) {
                goto invalid;
            }
            break;
        case '\r':
        case '\n':
            // QUIRK: an escaped LF, CR or CRLF line terminator reads as a single LF; the JSON5 spec
            // removes the line continuation instead. An escaped U+2028 or U+2029 is removed as the
            // spec says. Evidence: black-box observation of NSJSONReadingJSON5Allowed on macOS 27.2.1
            // (tier 2). Test: tests/appkit/JSON5Reading.m, "line continuation reads as LF".
            if (*escaped == '\r' && *data == '\n') {
                data++;
            }
            decoded = '\n';
            break;
        case 0x2028:
        case 0x2029:
            *buffer = data;
            return YES;
        default:
            decoded = *escaped;
            break;
    }

    *buffer = data;
    return appendCharacter(reader, text, decoded);

invalid:
    setReadError(reader, @"unable to parse string; invalid escaping");
    return NO;
}

// Decodes the escape sequence whose backslash *buffer points at, appends it and advances past it.
static BOOL appendEscape(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, JSONCharacters *text) {
    unichar *data = *buffer + 1;
    unichar c = *data++;
    unichar decoded;

    switch (c) {
        case '"':
        case '\\':
        case '/':
            decoded = c;
            break;
        case 'b':
            decoded = '\b';
            break;
        case 'f':
            decoded = '\f';
            break;
        case 'n':
            decoded = '\n';
            break;
        case 'r':
            decoded = '\r';
            break;
        case 't':
            decoded = '\t';
            break;
        case 'u':
            if (!readHexCharacter(&data, 4, &decoded)) {
                goto invalid;
            }
            if (is_surrogate_lead(decoded)) {
                unichar trail;

                if (data[0] != '\\' || data[1] != 'u') {
                    goto invalid;
                }
                data += 2;
                if (!readHexCharacter(&data, 4, &trail) || !is_surrogate_trail(trail)) {
                    goto invalid;
                }
                if (!appendCharacter(reader, text, decoded)) {
                    return NO;
                }
                decoded = trail;
            } else if (is_surrogate_trail(decoded)) {
                setReadError(reader, @"illegal surrogate code point");
                return NO;
            }
            break;
        default:
            if (!allowsJSON5(opts)) {
                goto invalid;
            }
            return appendJSON5Escape(reader, buffer, data - 1, text);
    }

    *buffer = data;
    return appendCharacter(reader, text, decoded);

invalid:
    setReadError(reader, @"unable to parse string; invalid escaping");
    return NO;
}

static inline NSString *parseString(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth) {
    if (depth <= 1 && (opts & NSJSONReadingAllowFragments) == 0) {
        return nil;
    }

    unichar quote = **buffer;
    unichar *data = *buffer + 1;
    JSONCharacters text;
    NSString *string = nil;

    initCharacters(&text);
    while (YES) {
        unichar c = *data;

        if (c == quote) {
            string = createString(&text, opts);
            data++;
            break;
        }
        if (c == '\0') {
            setReadError(reader, @"unterminated string literal");
            break;
        }
        if (c < 0x20) {
            setReadError(reader, @"unescaped control character in string");
            break;
        }

        if (c == '\\') {
            if (!appendEscape(reader, &data, opts, &text)) {
                break;
            }
        } else if (appendCharacter(reader, &text, c)) {
            data++;
        } else {
            break;
        }
    }

    freeCharacters(&text);
    *buffer = data;
    return string;
}

static BOOL isIdentifierStart(const unichar *data) {
    unichar c = *data;

    if (c == '$' || c == '_' || c == '\\') {
        return YES;
    }
    if (is_surrogate_lead(c) && is_surrogate_trail(data[1])) {
        UTF32Char scalar = 0x10000 + ((c - 0xD800) << 10) + (data[1] - 0xDC00);
        return CFCharacterSetIsLongCharacterMember(CFCharacterSetGetPredefined(kCFCharacterSetLetter), scalar);
    }
    return CFCharacterSetIsCharacterMember(CFCharacterSetGetPredefined(kCFCharacterSetLetter), c);
}

// QUIRK: an unquoted JSON5 key must start like an identifier (a letter, '$', '_' or an escape), but
// then runs to the next white space, ':' or comment start, so it may hold characters such as '-',
// '.', ',' or brackets that ECMAScript identifiers exclude. Escapes in it are decoded. The JSON5 spec
// allows identifier characters only. Evidence: black-box observation of NSJSONReadingJSON5Allowed on
// macOS 27.2.1 (tier 2). Test: tests/appkit/JSON5Reading.m, "unquoted key runs to the colon".
static NSString *parseIdentifierKey(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts) {
    unichar *data = *buffer;
    JSONCharacters text;
    NSString *key = nil;

    if (!isIdentifierStart(data)) {
        setReadError(reader, @"invalid first character in unquoted object key");
        return nil;
    }

    initCharacters(&text);
    while (YES) {
        unichar c = *data;

        if (c == ':' || isJSON5Whitespace(c) || (c == '/' && (data[1] == '/' || data[1] == '*'))) {
            key = createString(&text, opts);
            break;
        }
        if (c == '\0') {
            setReadError(reader, @"unexpected end of document");
            break;
        }
        if (c < 0x20) {
            setReadError(reader, @"unescaped control character in object key");
            break;
        }

        if (c == '\\') {
            if (!appendEscape(reader, &data, opts, &text)) {
                break;
            }
        } else if (appendCharacter(reader, &text, c)) {
            data++;
        } else {
            break;
        }
    }

    freeCharacters(&text);
    *buffer = data;
    return key;
}

static NSString *parseKey(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth) {
    unichar c = **buffer;

    if (c == '"' || (c == '\'' && allowsJSON5(opts))) {
        return parseString(reader, buffer, opts, depth + 1);
    }
    if (allowsJSON5(opts)) {
        return parseIdentifierKey(reader, buffer, opts);
    }

    setReadError(reader, @"object key is not a string");
    return nil;
}

// Integers that fit 64 bits read as long long, or unsigned long long above LLONG_MAX. Returns nil for a
// negative magnitude beyond LLONG_MIN.
static NSNumber *createIntegerNumber(uint64_t magnitude, BOOL negative) {
    if (!negative) {
        if (magnitude <= LLONG_MAX) {
            return [[NSNumber alloc] initWithLongLong:(long long)magnitude];
        }
        return [[NSNumber alloc] initWithUnsignedLongLong:magnitude];
    }

    if (magnitude > (uint64_t)LLONG_MAX + 1) {
        return nil;
    }
    return [[NSNumber alloc] initWithLongLong:magnitude == (uint64_t)LLONG_MAX + 1 ? LLONG_MIN : -(long long)magnitude];
}

static NSNumber *parseHexNumber(_NSJSONReader *reader, unichar **buffer, unichar *digits, BOOL negative) {
    unichar *data = digits;
    uint64_t magnitude = 0;
    int digit;

    while ((digit = hexDigitValue(*data)) >= 0) {
        if (magnitude > UINT64_MAX >> 4) {
            setReadError(reader, @"number is out of range");
            return nil;
        }
        magnitude = magnitude << 4 | digit;
        data++;
    }
    if (data == digits) {
        setReadError(reader, @"unable to parse number");
        return nil;
    }

    NSNumber *number = createIntegerNumber(magnitude, negative);
    if (number == nil) {
        setReadError(reader, @"number is out of range");
        return nil;
    }
    *buffer = data;
    return number;
}

// Decimal digits a double holds exactly enough to round-trip; longer numbers read as NSDecimalNumber.
#define DOUBLE_SIGNIFICANT_DIGITS 17

static NSNumber *createDecimalNumber(unichar *start, unichar *end) {
    NSString *text = [[NSString alloc] initWithCharacters:start length:end - start];
    NSDecimalNumber *number = [[NSDecimalNumber alloc] initWithString:text];

    [text release];
    if ([number isEqualToNumber:[NSDecimalNumber notANumber]]) {
        [number release];
        return nil;
    }
    return number;
}

static NSNumber *createDoubleNumber(unichar *start, unichar *end) {
    char stackText[64];
    NSUInteger length = end - start;
    char *text = length < sizeof(stackText) ? stackText : malloc(length + 1);

    if (text == NULL) {
        return nil;
    }
    for (NSUInteger idx = 0; idx < length; idx++) {
        text[idx] = (char)start[idx];
    }
    text[length] = '\0';

    double value = strtod_l(text, NULL, LC_C_LOCALE);
    if (text != stackText) {
        free(text);
    }
    if (isinf(value)) {
        return nil;
    }
    return [[NSNumber alloc] initWithDouble:value];
}

// Strict JSON numbers follow RFC 8259 section 6. JSON5 adds a leading '+', hexadecimal integers,
// Infinity, NaN and a leading or trailing decimal point (https://spec.json5.org/#numbers).
static inline NSNumber *parseNumber(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth) {
    if (depth <= 1 && (opts & NSJSONReadingAllowFragments) == 0) {
        return nil;
    }

    BOOL json5 = allowsJSON5(opts);
    unichar *start = *buffer;
    unichar *data = start;
    BOOL negative = NO;

    if (*data == '-' || (json5 && *data == '+')) {
        negative = *data == '-';
        data++;
    }

    if (json5 && matchLiteral(data, "Infinity")) {
        *buffer = data + strlen("Infinity");
        return [[NSNumber alloc] initWithDouble:negative ? -INFINITY : INFINITY];
    }
    if (json5 && matchLiteral(data, "NaN")) {
        *buffer = data + strlen("NaN");
        return [[NSNumber alloc] initWithDouble:NAN];
    }
    if (json5 && data[0] == '0' && (data[1] == 'x' || data[1] == 'X')) {
        return parseHexNumber(reader, buffer, data + 2, negative);
    }

    unichar *integer = data;
    while (isDigit(*data)) {
        data++;
    }
    NSUInteger integerDigits = data - integer;

    NSUInteger fractionDigits = 0;
    BOOL hasFraction = *data == '.';
    if (hasFraction) {
        unichar *fraction = ++data;
        while (isDigit(*data)) {
            data++;
        }
        fractionDigits = data - fraction;
    }

    BOOL hasExponent = *data == 'e' || *data == 'E';
    if (hasExponent) {
        data++;
        if (*data == '+' || *data == '-') {
            data++;
        }
        if (!isDigit(*data)) {
            setReadError(reader, @"unable to parse number");
            return nil;
        }
        while (isDigit(*data)) {
            data++;
        }
    }

    BOOL validDigits = json5 ? (integerDigits > 0 || fractionDigits > 0) : (integerDigits > 0 && (!hasFraction || fractionDigits > 0));
    if (!validDigits) {
        setReadError(reader, @"unable to parse number");
        return nil;
    }
    if (integerDigits > 1 && *integer == '0') {
        setReadError(reader, @"number with a leading zero");
        return nil;
    }
    *buffer = data;

    NSNumber *number = nil;
    BOOL integral = fractionDigits == 0 && !hasExponent;
    if (integral) {
        uint64_t magnitude = 0;
        BOOL overflow = NO;

        for (unichar *digit = integer; digit < integer + integerDigits && !overflow; digit++) {
            overflow = magnitude > (UINT64_MAX - (*digit - '0')) / 10;
            magnitude = magnitude * 10 + (*digit - '0');
        }
        if (!overflow) {
            number = createIntegerNumber(magnitude, negative);
        }
    }

    if (number == nil) {
        BOOL leadingZero = integerDigits == 1 && *integer == '0';
        NSUInteger significantDigits = integerDigits - (leadingZero ? 1 : 0) + fractionDigits;

        if (significantDigits > DOUBLE_SIGNIFICANT_DIGITS) {
            number = createDecimalNumber(start, data);
        } else {
            number = createDoubleNumber(start, data);
        }
    }
    if (number == nil) {
        setReadError(reader, @"number is out of range");
    }
    return number;
}

static inline NSNumber *parseBoolean(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth) {
    if (depth <= 1 && (opts & NSJSONReadingAllowFragments) == 0) {
        return nil;
    }

    if (matchLiteral(*buffer, "true")) {
        *buffer = *buffer + 4;
        return @YES;
    } else if (matchLiteral(*buffer, "false")) {
        *buffer = *buffer + 5;
        return @NO;
    }

    setReadError(reader, @"unable to parse boolean");
    return nil;
}

static inline NSNull *parseNull(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth) {
    if (depth <= 1 && (opts & NSJSONReadingAllowFragments) == 0) {
        return nil;
    }

    if (matchLiteral(*buffer, "null")) {
        *buffer = *buffer + 4;
        return [NSNull null];
    }

    setReadError(reader, @"unable to parse null element");
    return nil;
}

static inline id parseObject(_NSJSONReader *reader, unichar **buffer, NSJSONReadingOptions opts, NSUInteger depth) {
    switch (**buffer) {
        case '[':
            return parseArray(reader, buffer, opts, depth + 1);
        case '{':
            return parseDictionary(reader, buffer, opts, depth + 1);
        case '"':
            return parseString(reader, buffer, opts, depth + 1);
        case '\'':
            if (allowsJSON5(opts)) {
                return parseString(reader, buffer, opts, depth + 1);
            }
            break;
        case 'n':
            return parseNull(reader, buffer, opts, depth + 1);
        case 't':
        case 'f':
            return parseBoolean(reader, buffer, opts, depth + 1);
        case '\0':
            return nil;
    }
    return parseNumber(reader, buffer, opts, depth + 1);
}

- (id)parseUTF8JSONData:(NSData *)data skipBytes:(NSUInteger)skip options:(NSJSONReadingOptions)opts
{
    id jsonObject = nil;
    unichar *jsonBuffer = NULL;
    unichar *jsonData = NULL;
    NSString *str = nil;
    if (kind == 0)
    {
        do {
            kind = opts;
            input = [data retain];
            str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            jsonBuffer = (unichar *)malloc(sizeof(unichar) * ([str length] + 1));
            if (jsonBuffer == NULL)
            {
                break;
            }
            jsonData = jsonBuffer;

            [str getCharacters:jsonData range:NSMakeRange(0, [str length])];
            jsonData[[str length]] = '\0';
            jsonData += skip;
            if (!skipWhitespace(self, &jsonData, opts))
            {
                break;
            }
            if ((opts & NSJSONReadingAllowFragments) == 0 &&
                *jsonData != '[' &&
                *jsonData != '{')
            {
                [self setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                    NSLocalizedDescriptionKey: @"expected object or array when NSJSONReadingAllowFragments is not set"
                }]];
            }
            jsonObject = parseObject(self, &jsonData, opts, 0);
            if (jsonObject == nil)
            {
                if ([self error] == nil)
                {
                    [self setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                        NSLocalizedDescriptionKey: @"unexpected end of document"
                    }]];
                }
                break;
            }
            // Only white space, and comments in JSON5, may follow the top-level value.
            if (!skipIgnorable(self, &jsonData, opts))
            {
                [jsonObject release];
                jsonObject = nil;
                break;
            }
            if (*jsonData != '\0')
            {
                [jsonObject release];
                jsonObject = nil;
                [self setError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:@{
                    NSLocalizedDescriptionKey: @"garbage at end of document"
                }]];
            }

        } while (0);
    }
    if (jsonBuffer != NULL)
    {
        free(jsonBuffer);
    }
    [str release];
    return jsonObject;
}

- (void)setError:(NSError *)err
{
    if (![error isEqual:err])
    {
        [error release];
        error = [err retain];
    }
}

- (NSError *)error
{
    return error;
}

@end

static inline BOOL writeString(_NSJSONWriter *writer, NSString *object, NSJSONWritingOptions opts, NSUInteger depth);
static inline BOOL writeDictionary(_NSJSONWriter *writer, NSDictionary *object, NSJSONWritingOptions opts, NSUInteger depth);
static inline BOOL writeArray(_NSJSONWriter *writer, id object, NSJSONWritingOptions opt, NSUInteger depth);
static inline BOOL writeNull(_NSJSONWriter *writer, NSNull *object, NSJSONWritingOptions opt, NSUInteger depth);
static inline BOOL writeBoolean(_NSJSONWriter *writer, NSNumber *object, NSJSONWritingOptions opt, NSUInteger depth);
static inline BOOL writeNumber(_NSJSONWriter *writer, NSNumber *object, NSJSONWritingOptions opt, NSUInteger depth);
static inline BOOL writeObject(_NSJSONWriter *writer, id object, NSJSONWritingOptions opts, NSUInteger depth);

// JSON strings may not contain '"', '\\' or control characters (RFC 8259, 7).
static NSString *escapeString(NSString *string) {
    NSUInteger length = [string length];
    unichar *chars = malloc(length * sizeof(unichar));
    if (chars == NULL && length != 0) {
        return nil;
    }
    [string getCharacters:chars range:NSMakeRange(0, length)];
    NSMutableString *result = [NSMutableString stringWithCapacity:length];
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = chars[i];
        NSString *escape = nil;
        switch (c) {
            case '"': escape = @"\\\""; break;
            case '\\': escape = @"\\\\"; break;
            case '\b': escape = @"\\b"; break;
            case '\f': escape = @"\\f"; break;
            case '\n': escape = @"\\n"; break;
            case '\r': escape = @"\\r"; break;
            case '\t': escape = @"\\t"; break;
            default:
                if (c < 0x20) {
                    escape = [NSString stringWithFormat:@"\\u%04x", c];
                }
                break;
        }
        if (escape != nil) {
            CFStringAppendCharacters((CFMutableStringRef)result, chars + start, i - start);
            [result appendString:escape];
            start = i + 1;
        }
    }
    CFStringAppendCharacters((CFMutableStringRef)result, chars + start, length - start);
    free(chars);
    return result;
}

static inline BOOL writeString(_NSJSONWriter *writer, NSString *object, NSJSONWritingOptions opts, NSUInteger depth) {
    NSString *escaped = escapeString(object);
    if (escaped != nil) {
        [writer appendString:[NSString stringWithFormat:@"\"%@\"", escaped] range:NSMakeRange(0, 0)];
        return YES;
    }
    return NO;
}

static inline BOOL writeDictionary(_NSJSONWriter *writer, NSDictionary *object, NSJSONWritingOptions opts, NSUInteger depth) {
    BOOL pretty = (opts & NSJSONWritingPrettyPrinted) != 0;
    if (pretty) {
        [writer appendString:@"{\n" range:NSMakeRange(0, 0)];
    } else {
        [writer appendString:@"{" range:NSMakeRange(0, 0)];
    }
    NSUInteger count = [object count];
    NSUInteger idx = 0;

    for (id key in object) {
        id value = object[key];
        if (pretty) {
            for (NSUInteger i = 0; i < depth; i++) {
                [writer appendString:@"\t" range:NSMakeRange(0, 0)];
            }
        }

        if (!writeObject(writer, key, (opts | ~(NSJSONWritingPrettyPrinted)), depth)) {
            return NO;
        }

        [writer appendString:@":" range:NSMakeRange(0, 0)];
        if (!writeObject(writer, value, opts, depth)) {
            return NO;
        }

        if (idx + 1 < count) {
            [writer appendString:@"," range:NSMakeRange(0, 0)];
        }
        if (pretty) {
            [writer appendString:@"\n" range:NSMakeRange(0, 0)];
        }
        idx++;
    }

    [writer appendString:@"}" range:NSMakeRange(0, 0)];
    return YES;
}

static inline BOOL writeArray(_NSJSONWriter *writer, id object, NSJSONWritingOptions opts, NSUInteger depth) {
    BOOL pretty = (opts & NSJSONWritingPrettyPrinted) != 0;
    if (pretty) {
        [writer appendString:@"[\n" range:NSMakeRange(0, 0)];
    } else {
        [writer appendString:@"[" range:NSMakeRange(0, 0)];
    }
    NSUInteger count = [object count];
    NSUInteger idx = 0;

    for (id value in object) {
        if (pretty) {
            for (NSUInteger i = 0; i < depth; i++) {
                [writer appendString:@"\t" range:NSMakeRange(0, 0)];
            }
        }

        if (!writeObject(writer, value, opts, depth)) {
            return NO;
        }

        if (idx + 1 < count) {
            [writer appendString:@"," range:NSMakeRange(0, 0)];
        }
        if (pretty) {
            [writer appendString:@"\n" range:NSMakeRange(0, 0)];
        }
        idx++;
    }

    [writer appendString:@"]" range:NSMakeRange(0, 0)];
    return YES;
}

static inline BOOL writeNull(_NSJSONWriter *writer, NSNull *object, NSJSONWritingOptions opts, NSUInteger depth) {
    [writer appendString:@"null" range:NSMakeRange(0, 0)];
    return YES;
}

static inline BOOL writeBoolean(_NSJSONWriter *writer, NSNumber *object, NSJSONWritingOptions opts, NSUInteger depth) {
    if ((CFBooleanRef)object == kCFBooleanTrue) {
        [writer appendString:@"true" range:NSMakeRange(0, 0)];
    } else if ((CFBooleanRef)object == kCFBooleanFalse) {
        [writer appendString:@"false" range:NSMakeRange(0, 0)];
    }
    return YES;
}

static inline BOOL writeNumber(_NSJSONWriter *writer, NSNumber *object, NSJSONWritingOptions opts, NSUInteger depth) {
    NSString *value = [object stringValue];
    [writer appendString:value range:NSMakeRange(0, 0)];
    return YES;
}

static inline BOOL writeObject(_NSJSONWriter *writer, id object, NSJSONWritingOptions opts, NSUInteger depth) {
    BOOL allowFragments = (opts & NSJSONWritingFragmentsAllowed) != 0;
    if (![_NSJSONReader validForJSON:object depth:depth + 1 allowFragments:allowFragments]) {
        // TODO populate error here
        return NO;
    }

    if ([object isKindOfClass:[NSString class]]) {
        return writeString(writer, object, opts, depth + 1);
    } else if ([object isKindOfClass:[NSDictionary class]]) {
        return writeDictionary(writer, object, opts, depth + 1);
    } else if ([object isKindOfClass:[NSArray class]]) {
        return writeArray(writer, object, opts, depth + 1);
    } else if (object == [NSNull null]) {
        return writeNull(writer, object, opts, depth + 1);
    } else if ((CFBooleanRef)object == kCFBooleanTrue || (CFBooleanRef)object == kCFBooleanFalse) {
        return writeBoolean(writer, object, opts, depth + 1);
    } else if ([object isKindOfClass:[NSNumber class]]) {
        return writeNumber(writer, object, opts, depth + 1);
    } else {
        // TODO how did we even get to here?!
        return NO;
    }
}

@implementation _NSJSONWriter

- (id)init
{
    self = [super init];
    if (self)
    {

    }
    return self;
}

- (void)dealloc
{
    [outputStream release];
    [super dealloc];
}

- (NSInteger)appendString:(NSString *)string range:(NSRange)range
{
    const char *buffer = [string UTF8String];
    NSUInteger length = [string lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

    NSInteger written = 0;
    while ([outputStream hasSpaceAvailable] && length > written) {
        written += [outputStream write:buffer + written maxLength:length];
    }

    if (length < written) {
        #warning TODO: handle incomplete writes w/ buffering
    }
    totalDataWritten += written;
    return written;
}

- (void)resizeTemporaryBuffer:(size_t)size
{

}

- (NSInteger)writeRootObject:(id)object toStream:(NSOutputStream *)stream options:(NSJSONWritingOptions)opts error:(NSError **)error
{
    if (outputStream != stream)
    {
        [outputStream release];
        outputStream = [stream retain];
    }
    totalDataWritten = 0;
    writeObject(self, object, opts, 0);
    return totalDataWritten;
}

- (NSData *)dataWithRootObject:(id)object options:(NSJSONWritingOptions)options error:(NSError **)error
{
    NSOutputStream *stream = [[NSOutputStream alloc] initToMemory];
    [stream open];
    [self writeRootObject:object toStream:stream options:options error:error];
    NSData *data = [[stream propertyForKey:NSStreamDataWrittenToMemoryStreamKey] retain];
    [stream release];
    return [data autorelease];
}

@end

// Writing an object that would not give valid JSON raises, as documented.
static void raiseIfInvalidForWriting(id obj, NSJSONWritingOptions opt)
{
    if (![_NSJSONReader validForJSON:obj depth:1 allowFragments:(opt & NSJSONWritingFragmentsAllowed) != 0])
    {
        [NSException raise:NSInvalidArgumentException format:@"Invalid type in JSON write"];
    }
}

@implementation NSJSONSerialization

+ (BOOL)isValidJSONObject:(id)obj
{
    return [_NSJSONReader validForJSON:obj depth:1 allowFragments:NO];
}

+ (NSData *)dataWithJSONObject:(id)obj options:(NSJSONWritingOptions)opt error:(NSError **)error
{
    if (obj == nil)
    {
        [NSException raise:NSInvalidArgumentException format:@"object parameter is nil"];
        return nil;
    }
    raiseIfInvalidForWriting(obj, opt);
    _NSJSONWriter *writer = [[_NSJSONWriter alloc] init];
    NSData *data = [writer dataWithRootObject:obj options:opt error:error];
    [writer release];
    return data;
}

+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error
{
    _NSJSONReader *reader = [[_NSJSONReader alloc] init];
    id parsed = [reader parseData:data options:opt];
    if (error && parsed == nil) {
        *error = [[[reader error] retain] autorelease];
        if (*error == nil) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain
                code:NSPropertyListReadCorruptError userInfo:nil];
        }
    }
    [reader release];
    return parsed;
}


+ (NSInteger)writeJSONObject:(id)obj toStream:(NSOutputStream *)stream options:(NSJSONWritingOptions)opt error:(NSError **)error
{
    if (obj == nil)
    {
        [NSException raise:NSInvalidArgumentException format:@"object parameter is nil"];
        return 0;
    }
    if ([stream streamStatus] < NSStreamStatusOpen)
    {
        [NSException raise:NSInvalidArgumentException format:@"stream must be open before usage"];
        return 0;
    }
    raiseIfInvalidForWriting(obj, opt);
    _NSJSONWriter *writer = [[_NSJSONWriter alloc] init];
    NSInteger written = [writer writeRootObject:obj toStream:stream options:opt error:error];
    [writer release];
    return written;
}

+ (id)JSONObjectWithStream:(NSInputStream *)stream options:(NSJSONReadingOptions)opt error:(NSError **)error
{
    if ([stream streamStatus] < NSStreamStatusOpen)
    {
        [NSException raise:NSInvalidArgumentException format:@"stream must be open before usage"];
        return nil;
    }
    _NSJSONReader *reader = [[_NSJSONReader alloc] init];
    id parsed = [reader parseStream:stream options:opt];
    if (error != NULL && parsed == nil)
    {
        *error = [[[reader error] retain] autorelease];
        if (*error == nil)
        {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain
                code:NSPropertyListReadCorruptError userInfo:nil];
        }
    }
    [reader release];
    return parsed;
}

@end
