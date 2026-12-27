// Test-only, noninteractive Sparkle driver for installation into a disposable fixture.
// Not linked into the shipped application. No relaunch of the product is permitted.
#import <Foundation/Foundation.h>
#import <Sparkle/Sparkle.h>
#include <stdio.h>
#include <stdlib.h>

@interface FixtureDriver : NSObject <SPUUserDriver, SPUUpdaterDelegate>
@property BOOL installed;
@end
@implementation FixtureDriver
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)request reply:(void (^)(SUUpdatePermissionResponse *))reply {
    reply([[SUUpdatePermissionResponse alloc] initWithAutomaticUpdateChecks:NO sendSystemProfile:NO]);
}
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancellation {}
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply {
    fprintf(stderr, "Found fixture update %s\n", item.versionString.UTF8String);
    reply(SPUUserUpdateChoiceInstall);
}
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {}
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))acknowledgement {
    fprintf(stderr, "No fixture update: %s\n", error.localizedDescription.UTF8String); acknowledgement(); exit(2);
}
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))acknowledgement {
    fprintf(stderr, "Fixture update failed: %s\n", error.description.UTF8String); acknowledgement(); exit(3);
}
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancellation {}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)length {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {}
- (void)showDownloadDidStartExtractingUpdate {}
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply { reply(SPUUserUpdateChoiceInstall); }
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {}
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))acknowledgement {
    if (relaunched) { fprintf(stderr, "Unexpected fixture relaunch\n"); exit(4); }
    self.installed = YES;
    acknowledgement();
    fprintf(stderr, "Sparkle installed fixture without relaunch\n");
    exit(0);
}
- (void)dismissUpdateInstallation {}
- (BOOL)updaterShouldRelaunchApplication:(SPUUpdater *)updater { return NO; }
- (BOOL)updaterShouldPromptForPermissionToCheckForUpdates:(SPUUpdater *)updater { return NO; }
- (BOOL)updater:(SPUUpdater *)updater shouldDownloadReleaseNotesForUpdate:(SUAppcastItem *)item { return NO; }
- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check error:(NSError *)error {
    if (error != nil && !self.installed) { fprintf(stderr, "%s\n", error.description.UTF8String); exit(5); }
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 64;
        NSString *path = [NSString stringWithUTF8String:argv[1]];
        // The script passes only the disposable app, never an installed bundle.
        if (![path containsString:@"updater-fixture."] || ![path hasSuffix:@"/install/screen2gif.app"]) return 64;
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        if (!bundle) return 65;
        FixtureDriver *driver = [FixtureDriver new];
        SPUUpdater *updater = [[SPUUpdater alloc] initWithHostBundle:bundle applicationBundle:bundle userDriver:driver delegate:driver];
        NSError *error = nil;
        if (![updater startUpdater:&error]) { fprintf(stderr, "%s\n", error.description.UTF8String); return 6; }
        [updater checkForUpdates];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:120]];
        fprintf(stderr, "Timed out waiting for fixture install\n");
        return 7;
    }
}
