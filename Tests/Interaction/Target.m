#import <AppKit/AppKit.h>
#import <unistd.h>

// Deliberately slow first launch. Stay resident for subsequent requests, then exit independently.
int main(void) {
    @autoreleasepool {
        usleep(300000);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSString *root = [[NSBundle mainBundle].bundlePath stringByDeletingLastPathComponent];
        NSString *marker = [root stringByAppendingPathComponent:@"target-started"];
        [[NSString stringWithFormat:@"%d", getpid()] writeToFile:marker atomically:YES
                                                      encoding:NSUTF8StringEncoding error:NULL];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 90 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [NSApp terminate:nil];
        });
        [NSApp run];
    }
}
