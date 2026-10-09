#import <Foundation/Foundation.h>
#import "../daemon/PGODetailIdentity.h"

static NSDictionary *Line(NSString *text, double confidence, double x,
                          double y, double width, double height) {
    return @{@"text": text, @"confidence": @(confidence), @"x": @(x),
             @"y": @(y), @"width": @(width), @"height": @(height)};
}

int main(void) {
    @autoreleasepool {
        NSSet *species = [NSSet setWithArray:@[@"泥泥鰍", @"夜巡靈", @"/hiscas⑤1133"]];
        NSArray *low = @[Line(@"/hiscas⑤1133", .3, .34, .47, .36, .04),
                         Line(@"178/ 178HP", .3, .44, .42, .14, .02)];
        NSDictionary *candidate = [PGODetailIdentity verifiedTitleFromOCR:low];
        if (![candidate[@"name"] isEqualToString:@"/hiscas⑤1133"] ||
            [PGODetailIdentity verifiedDefaultFromOCR:low species:species]) return 1;
        if (![[PGODetailIdentity positionedSpeciesCandidateFromOCR:low species:species][@"species"]
              isEqualToString:@"/hiscas⑤1133"]) return 3;
        NSArray *high = @[Line(@"泥泥鰍", .99, .41, .48, .19, .03),
                          Line(@"108/108 HP", .5, .43, .42, .15, .02)];
        if (![[PGODetailIdentity verifiedDefaultFromOCR:high species:species][@"species"]
              isEqualToString:@"泥泥鰍"]) return 2;
        NSArray *generated = @[Line(@"月石151515", .91, .39, .48, .24, .03),
                               Line(@"100", .99, .49, .52, .04, .02),
                               Line(@"129/ 129 HP", .99, .43, .42, .15, .02)];
        if (![[PGODetailIdentity verifiedTitleFromOCR:generated][@"name"]
              isEqualToString:@"月石151515"]) return 4;
        NSArray *splitGenerated = @[Line(@"大顎蟻5", .98, .41, .48, .19, .03),
                                    Line(@"12)（9", .99, .48, .51, .05, .02),
                                    Line(@"58", 1.0, .49, .53, .04, .02),
                                    Line(@"65/ 65 HP", .99, .43, .42, .15, .02)];
        if (![[PGODetailIdentity verifiedTitleFromOCR:splitGenerated][@"name"]
              isEqualToString:@"大顎蟻5"]) return 5;
        // Live ios-mcp 1.2.7 fixed-space sample from iPad7,2 after the raw
        // 1024x1366 rectangles are normalized: title y=0.547, HP y=0.506.
        NSArray *liveFixedSpace = @[Line(@"cP259", .88, .404, .926, .145, .044),
                                    Line(@"夜巡靈", 1.0, .431, .547, .136, .040),
                                    Line(@"50/ 50 HP", .90, .456, .506, .087, .015),
                                    Line(@"幽靈", 1.0, .490, .400, .041, .017)];
        NSDictionary *liveCandidate = [PGODetailIdentity
            positionedSpeciesCandidateFromOCR:liveFixedSpace species:species];
        if (![liveCandidate[@"species"] isEqualToString:@"夜巡靈"]) return 6;
        puts("positioned low-confidence exact species requires batch consensus");
        return 0;
    }
}
