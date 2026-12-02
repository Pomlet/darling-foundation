// NSUserDefaults answers objectIsForcedForKey: and objectIsForcedForKey:inDomain:, for the standard
// defaults and for a suite; Darling has no managed preferences, so nothing is forced. Word asks this
// while it reads its privacy settings at launch.
#import <Foundation/Foundation.h>
#include <stdio.h>

int main(void)
{
    @autoreleasepool
    {
        NSUserDefaults *suite = [[[NSUserDefaults alloc] initWithSuiteName:@"com.example.forced"] autorelease];
        NSUserDefaults *all[] = {[NSUserDefaults standardUserDefaults], suite};
        int failures = 0;
        for (int i = 0; i < 2; i++)
        {
            if (![all[i] respondsToSelector:@selector(objectIsForcedForKey:)] ||
                ![all[i] respondsToSelector:@selector(objectIsForcedForKey:inDomain:)])
            {
                printf("FAIL: defaults %d does not answer objectIsForcedForKey:\n", i);
                failures++;
                continue;
            }
            [all[i] setObject:@"value" forKey:@"PomletForcedKey"];
            if ([all[i] objectIsForcedForKey:@"PomletForcedKey"] ||
                [all[i] objectIsForcedForKey:@"PomletForcedKey" inDomain:@"com.example.forced"])
            {
                printf("FAIL: defaults %d reports a forced value\n", i);
                failures++;
            }
            [all[i] removeObjectForKey:@"PomletForcedKey"];
        }
        if (failures == 0)
            printf("PASS\n");
        return failures != 0;
    }
}
