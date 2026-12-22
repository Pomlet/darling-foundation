// path-private-prefix: paths below /tmp, a symbolic link to /private/tmp, keep the short form when standardized or
// when their links are resolved, as the documentation of stringByStandardizingPath, stringByResolvingSymlinksInPath
// and URLByResolvingSymlinksInPath describes: a leading /private is dropped when the rest names the same existing
// item, and kept when it does not. Prints "FAIL: ..." for each check that does not hold and exits 1 if any did;
// prints PASS otherwise. Link with -framework Foundation.
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <unistd.h>

static int failures;

static void expectEqual(NSString *what, NSString *actual, NSString *expected)
{
    if (![actual isEqual:expected])
    {
        printf("FAIL: %s is %s, expected %s\n", what.UTF8String, actual.description.UTF8String, expected.UTF8String);
        failures++;
    }
}

int main(void)
{
    @autoreleasepool
    {
        char template[] = "/tmp/path-private-prefix.XXXXXX";
        char real[PATH_MAX];
        if (mkdtemp(template) == NULL || realpath(template, real) == NULL)
            return 2;
        NSString *viaTmp = [NSString stringWithUTF8String:template];
        NSString *viaPrivate = [NSString stringWithUTF8String:real];
        if (![viaPrivate isEqual:[@"/private" stringByAppendingString:viaTmp]])
        {
            printf("SKIP: /tmp is not a link to /private/tmp (%s)\n", real);
            return 0;
        }
        NSString *file = [viaPrivate stringByAppendingPathComponent:@"sample.docx"];
        NSString *shortFile = [viaTmp stringByAppendingPathComponent:@"sample.docx"];
        [@"sample" writeToFile:file atomically:NO encoding:NSUTF8StringEncoding error:NULL];

        expectEqual(@"standardized /private path", file.stringByStandardizingPath, shortFile);
        expectEqual(@"standardized /tmp path", shortFile.stringByStandardizingPath, shortFile);
        expectEqual(@"/private path with links resolved", file.stringByResolvingSymlinksInPath, shortFile);
        expectEqual(@"/tmp path with links resolved", shortFile.stringByResolvingSymlinksInPath, shortFile);
        expectEqual(@"directory with links resolved", viaPrivate.stringByResolvingSymlinksInPath, viaTmp);

        NSURL *privateURL = [NSURL fileURLWithPath:file];
        NSURL *tmpURL = [NSURL fileURLWithPath:shortFile];
        expectEqual(@"URL of /private path with links resolved", privateURL.URLByResolvingSymlinksInPath.path, shortFile);
        expectEqual(@"URL of /tmp path with links resolved", tmpURL.URLByResolvingSymlinksInPath.path, shortFile);

        // Without an existing item at the short path, /private stays.
        NSString *missing = @"/private/path-private-prefix-missing/item";
        expectEqual(@"standardized /private path of nothing", missing.stringByStandardizingPath, missing);
        expectEqual(@"/private path of nothing with links resolved", missing.stringByResolvingSymlinksInPath, missing);

        [[NSFileManager defaultManager] removeItemAtPath:viaPrivate error:NULL];
    }
    if (failures)
        return 1;
    printf("PASS\n");
    return 0;
}
