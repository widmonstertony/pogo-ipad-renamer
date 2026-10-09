#import <Foundation/Foundation.h>
#import "../daemon/PGOScreenPolicy.h"

int main(void) {
    @autoreleasepool {
        for (NSString *overlay in @[@"APPRAISAL", @"APPRAISAL_DIALOG", @"DETAIL_MENU", @"RENAME_DIALOG"])
            if (![PGOResolveScreenOverlay(@"DETAIL", overlay) isEqualToString:overlay]) return 1;
        if (![PGOResolveScreenOverlay(@"DETAIL", @"POKEMON_GO") isEqualToString:@"DETAIL"] ||
            ![PGOResolveScreenOverlay(@"RENAME_DIALOG", @"APPRAISAL") isEqualToString:@"RENAME_DIALOG"]) return 2;
        if (!PGOIsAppraisalCatchSummary(@"月石\n20/20HP\n攻擊\nHP\n這隻月石 是在 2026/10/8 捉到的 美国，CA圣何塞 附近捉\n到的")) return 3;
        for (NSString *detail in @[@"月石 20/20HP 身高 強化", @"攻擊 HP 2026/10/8 捉到的", @"這隻月石 是在盒子裡 攻擊"])
            if (PGOIsAppraisalCatchSummary(detail)) return 4;
        puts("whole-screen overlays outrank detail crops");
        return 0;
    }
}
