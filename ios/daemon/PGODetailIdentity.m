#import "PGODetailIdentity.h"
#import <math.h>

@implementation PGODetailIdentity

+ (BOOL)isHP:(NSString *)text {
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"^\\d+\\s*/\\s*\\d+\\s*H(?:P)?$"
                                                           options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSString *compact = [[text stringByReplacingOccurrencesOfString:@" " withString:@""]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [pattern numberOfMatchesInString:compact options:0 range:NSMakeRange(0, compact.length)] == 1;
}

+ (BOOL)isStatusLabel:(NSString *)text {
    static NSSet<NSString *> *labels;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        labels = [NSSet setWithArray:@[@"亮晶晶", @"亮晶晶寶可夢", @"Lucky", @"Lucky Pokémon",
                                    @"異色", @"色違", @"Shiny", @"極巨化", @"超極巨化",
                                    @"Dynamax", @"Gigantamax", @"最佳夥伴", @"夥伴緞帶",
                                    @"Best Buddy", @"Best Buddy Ribbon"]];
    });
    return [labels containsObject:text];
}

+ (NSDictionary *)verifiedTitleFromOCR:(NSArray<NSDictionary *> *)lines {
    NSMutableArray<NSDictionary *> *titleCandidates = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *symbolOnlyCandidates = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *hpCandidates = [NSMutableArray array];
    for (NSDictionary *line in lines) {
        NSString *text = [line[@"text"] isKindOfClass:NSString.class]
            ? [line[@"text"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
        double x = [line[@"x"] doubleValue], y = [line[@"y"] doubleValue];
        double width = [line[@"width"] doubleValue], height = [line[@"height"] doubleValue];
        if (!text.length || x < 0 || y < 0 || width <= 0 || height <= 0 ||
            x + width > 1 || y + height > 1) return nil;
        // ios-mcp 1.2.7 returns fixed 1024x1366 rectangles for the sideways
        // Stage Manager window. After rotation, the live iPad7,2 HP row starts
        // near y=0.506 instead of the older 0.42 calibration. Keep both
        // layouts, while still requiring one unique, strictly formatted HP.
        if (y >= 0.38 && y <= 0.54 && x >= 0.25 && x + width <= 0.75 && [self isHP:text]) {
            [hpCandidates addObject:line];
            continue;
        }
        // The same measured geometry puts the title at y=0.547 with its center
        // near 0.567. Unique-title, letter, status-label and pencil checks
        // below still exclude type, candy and button rows.
        if (y < 0.44 || y > 0.60 || x + width < 0.15 || x > 0.85) continue;
        if ([self isStatusLabel:text]) continue;
        // The gender glyph is outside the editable title and below its
        // baseline. A suffix inside the centered title area is never ignored.
        if (([text isEqualToString:@"Q"] || [text isEqualToString:@"♀"] ||
             [text isEqualToString:@"♂"]) && x >= 0.75 && y <= 0.51) continue;
        // Generated circled/superscript IV glyphs can become separate OCR
        // rows such as "129", "58", or "12)（9". Defer every title-band
        // fragment with no Unicode letters. If a real letter-bearing title
        // exists, these are metadata; if the only candidate is a deliberately
        // numeric/symbol custom nickname, keep it so the exact native field
        // path can preserve it instead of guessing.
        if ([text rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound) {
            [symbolOnlyCandidates addObject:line];
            continue;
        }
        [titleCandidates addObject:line];
    }
    if (titleCandidates.count == 0 && symbolOnlyCandidates.count == 1)
        [titleCandidates addObject:symbolOnlyCandidates.firstObject];
    if (titleCandidates.count != 1 || hpCandidates.count != 1) return nil;
    NSDictionary *title = titleCandidates.firstObject;
    NSString *name = [title[@"text"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // A low-confidence title is useful for locating the pencil and tracking
    // the same detail page, but never authorizes treating it as a default name.
    if (!name.length || [title[@"confidence"] doubleValue] < 0.25) return nil;
    // The pencil follows the rendered title. The click itself still requires
    // a fresh frame and a verified rename dialog before any input.
    double pencilX = [title[@"x"] doubleValue] + [title[@"width"] doubleValue] + 0.038;
    double pencilY = 1.0 - ([title[@"y"] doubleValue] + [title[@"height"] doubleValue] / 2.0);
    if (pencilX < 0.32 || pencilX > 0.88 || pencilY < 0.40 || pencilY > 0.60) return nil;
    return @{
        @"name": name,
        @"hp": hpCandidates.firstObject[@"text"],
        @"confidence": title[@"confidence"],
        @"pencil_x": @(pencilX),
        @"pencil_y": @(pencilY),
    };
}

+ (NSDictionary *)verifiedDefaultFromOCR:(NSArray<NSDictionary *> *)lines
                                  species:(NSSet<NSString *> *)species {
    NSDictionary *title = [self verifiedTitleFromOCR:lines];
    NSString *name = title[@"name"];
    if (!name.length || [title[@"confidence"] doubleValue] < 0.98 ||
        ![species containsObject:name]) return nil;
    NSMutableDictionary *result = [title mutableCopy];
    result[@"species"] = name;
    return result;
}

+ (NSDictionary *)positionedSpeciesCandidateFromOCR:(NSArray<NSDictionary *> *)lines
                                              species:(NSSet<NSString *> *)species {
    NSDictionary *title = [self verifiedTitleFromOCR:lines];
    NSString *name = title[@"name"];
    // Vision on the sideways Stage Manager frame quantizes correctly read
    // Traditional-Chinese titles to 0.3 or 0.5.  One such frame must never
    // authorize a rename, but it is a safe candidate for the batch engine's
    // independent three-frame consensus when the complete title is an exact
    // member of the bundled species list and the calibrated title/HP layout
    // has already been proved by verifiedTitleFromOCR:.
    if (!name.length || [title[@"confidence"] doubleValue] < 0.25 ||
        ![species containsObject:name]) return nil;
    NSMutableDictionary *result = [title mutableCopy];
    result[@"species"] = name;
    result[@"requires_consensus"] = @YES;
    return result;
}

@end
