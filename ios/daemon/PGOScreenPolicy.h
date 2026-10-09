#import <Foundation/Foundation.h>

// Whole-screen modal evidence takes precedence over a title/HP crop beneath it.
NSString *PGOResolveScreenOverlay(NSString *cropped, NSString *whole);
BOOL PGOIsAppraisalCatchSummary(NSString *text);
