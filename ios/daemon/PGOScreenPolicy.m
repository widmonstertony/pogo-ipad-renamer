#import "PGOScreenPolicy.h"

NSString *PGOResolveScreenOverlay(NSString *cropped, NSString *whole) {
    if ([cropped isEqualToString:@"RENAME_DIALOG"] || [whole isEqualToString:@"RENAME_DIALOG"])
        return @"RENAME_DIALOG";
    if ([whole isEqualToString:@"APPRAISAL"] || [whole isEqualToString:@"APPRAISAL_DIALOG"] ||
        [whole isEqualToString:@"DETAIL_MENU"]) return whole;
    return cropped;
}

BOOL PGOIsAppraisalCatchSummary(NSString *text) {
    // Live Luna appraisal OCR omitted Defense but retained the trainer's
    // distinctive capture verdict. A normal HP/title alone is not sufficient.
    NSString *compact = [[text stringByReplacingOccurrencesOfString:@" " withString:@""]
        stringByReplacingOccurrencesOfString:@"\n" withString:@""];
    return ([compact containsString:@"這隻"] || [compact containsString:@"这只"]) &&
        [compact containsString:@"是在"] &&
        ([compact containsString:@"捉到的"] || [compact containsString:@"抓到的"]) &&
        ([compact containsString:@"攻擊"] || [compact containsString:@"攻击"]);
}
