// Linked only into the simulator training build. iOS can terminate the app without running atexit.
#import <UIKit/UIKit.h>

extern void __llvm_profile_set_filename(const char *);
extern int __llvm_profile_dump(void);

__attribute__((constructor))
static void prepareLaunchCapture(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification *note) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"launch.profraw"];
                __llvm_profile_set_filename(path.fileSystemRepresentation);
                if (__llvm_profile_dump() == 0) {
                    // Publish only after the runtime has finished writing the profile.
                    NSString *ready = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ready.profraw"];
                    [NSFileManager.defaultManager moveItemAtPath:path toPath:ready error:nil];
                }

                // Open the tab from inside the browser during setup. simctl openurl prompts for confirmation.
                NSString *page = [NSUserDefaults.standardUserDefaults stringForKey:@"orderFileSetupURL"];
                if (page) {
                    NSURL *link = [NSURL URLWithString:[@"ddgQuickLink://" stringByAppendingString:page]];
                    [UIApplication.sharedApplication openURL:link options:@{} completionHandler:nil];
                }
            });
        });
    }];
}
