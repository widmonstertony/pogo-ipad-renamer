#import "PGOFieldVerifier.h"

static void PGOCollectPointLabels(NSDictionary *node,
                                  NSMutableOrderedSet<NSString *> *labels,
                                  NSUInteger depth) {
    if (![node isKindOfClass:NSDictionary.class] || depth > 6) return;
    NSArray *direct = [node[@"user_input_labels"] isKindOfClass:NSArray.class]
        ? node[@"user_input_labels"] : @[];
    for (id item in direct)
        if ([item isKindOfClass:NSString.class]) [labels addObject:item];
    for (id child in [node[@"children"] isKindOfClass:NSArray.class]
             ? node[@"children"] : @[])
        if ([child isKindOfClass:NSDictionary.class])
            PGOCollectPointLabels(child, labels, depth + 1);
}

@implementation PGOFieldVerifier

+ (BOOL)keyboardVisibleInElements:(NSArray<NSDictionary *> *)elements {
    BOOL done = NO, cancel = NO;
    for (id item in elements) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *text = item[@"text"];
        NSDictionary *rect = item[@"rect"];
        if (![text isKindOfClass:NSString.class] || ![rect isKindOfClass:NSDictionary.class]) continue;
        double x = [rect[@"x"] doubleValue], y = [rect[@"y"] doubleValue];
        double width = [rect[@"width"] doubleValue], height = [rect[@"height"] doubleValue];
        // The Stage Manager keyboard can be reported in either the upright
        // game viewport (~943) or the sideways raw display (~1288).  Accept
        // those two calibrated bars only, never arbitrary game OCR text.
        BOOL uprightBar = y >= 900 && y <= 1000;
        BOOL sidewaysBar = y >= 1250 && y <= 1320;
        // A fixed portrait MCP frame can expose the landscape-left keyboard
        // as a narrow vertical strip at the left edge.  Done and Cancel are
        // consecutive, large controls there; this geometry cannot match game
        // OCR labels or the detail page.
        BOOL rotatedStageBar = x >= 35 && x <= 90 && y >= 880 && y <= 1030 &&
                               width >= 20 && width <= 60 && height >= 20 && height <= 80;
        if (!uprightBar && !sidewaysBar && !rotatedStageBar) continue;
        if ([text isEqualToString:@"完成"] || [text isEqualToString:@"Done"]) done = YES;
        if ([text isEqualToString:@"取消"] || [text isEqualToString:@"Cancel"]) cancel = YES;
    }
    return done && cancel;
}

+ (NSString *)exactTextFromElements:(NSArray<NSDictionary *> *)elements {
    if (![self keyboardVisibleInElements:elements]) return nil;
    NSMutableArray<NSString *> *values = [NSMutableArray array];
    for (id item in elements) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *rect = item[@"rect"];
        if (![rect isKindOfClass:NSDictionary.class]) continue;
        // The iPad7,2 Stage Manager keyboard exposes the editable value in
        // its full-width input bar. The game name in OCR occupies a different
        // rectangle; never treat OCR as this exact Unicode value.
        double x = [rect[@"x"] doubleValue], y = [rect[@"y"] doubleValue];
        double width = [rect[@"width"] doubleValue], height = [rect[@"height"] doubleValue];
        BOOL uprightBar = y >= 925 && y <= 970;
        BOOL sidewaysBar = y >= 1250 && y <= 1310;
        BOOL horizontalField = x >= 0 && x <= 45 &&
            (uprightBar || sidewaysBar) && width >= 700 && width <= 960 &&
            height >= 20 && height <= 65;
        BOOL rotatedStageField = x >= 35 && x <= 90 && y >= 0 && y <= 80 &&
            width >= 20 && width <= 65 && height >= 700 && height <= 960;
        if (!horizontalField && !rotatedStageField) continue;
        NSString *value = item[@"value"];
        if (![value isKindOfClass:NSString.class]) value = item[@"text"];
        if ([value isKindOfClass:NSString.class]) [values addObject:value];
    }
    return values.count == 1 ? values.firstObject : nil;
}

+ (NSString *)exactTextFromPointHit:(NSDictionary *)result
                       fieldObserved:(BOOL *)fieldObserved {
    if (fieldObserved) *fieldObserved = NO;
    NSDictionary *payload = [result[@"structuredContent"] isKindOfClass:NSDictionary.class]
        ? result[@"structuredContent"] : nil;
    if (![payload[@"bundleId"] isEqualToString:@"com.nianticlabs.pokemongo"] ||
        ![payload[@"providerUsed"] isEqualToString:@"direct_ax"] ||
        ![payload[@"queryPoint"] isKindOfClass:NSDictionary.class] ||
        (![payload[@"hittable"] boolValue] && ![payload[@"visible"] boolValue])) return nil;

    // The screenshot-point coordinate is stable across both MCP screen-info
    // profiles. Reject any result that did not come from that narrow field
    // band so a generic game container can never become text proof.
    NSDictionary *point = payload[@"queryPoint"];
    double x = [point[@"x"] doubleValue], y = [point[@"y"] doubleValue];
    BOOL legacyFieldPoint = x >= 285 && x <= 340 && y >= 325 && y <= 380;
    BOOL fixedStageFieldPoint = x >= 620 && x <= 680 && y >= 530 && y <= 600;
    if (!legacyFieldPoint && !fixedStageFieldPoint) return nil;
    if (fieldObserved) *fieldObserved = YES;

    // With AX runtime temporarily inactive, the Stage Manager hit is a
    // container whose first child carries the exact Unicode field value.
    // Walk only the returned hit subtree (not diagnostics) and deduplicate
    // labels; this preserves exact-field semantics without trusting OCR.
    NSMutableOrderedSet<NSString *> *labels = [NSMutableOrderedSet orderedSet];
    PGOCollectPointLabels(payload, labels, 0);
    NSMutableArray<NSString *> *values = [NSMutableArray array];
    NSSet<NSString *> *nonValues = [NSSet setWithArray:@[
        @"清除文本", @"清除文字", @"Clear text", @"文本", @"Text",
        @"完成", @"Done", @"取消", @"Cancel", @"工具栏", @"Toolbar",
        @"設定暱稱", @"设置昵称",
        @"輸入寶可夢的暱稱", @"输入宝可梦的昵称", @"Nickname"
    ]];
    for (id item in labels) {
        if (![item isKindOfClass:NSString.class]) continue;
        NSString *value = [item stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!value.length || [nonValues containsObject:value]) continue;
        [values addObject:value];
    }
    if (values.count > 1) return nil;
    // A successful hit with no value label is a positive empty-field read.
    return values.count == 1 ? values.firstObject : @"";
}

+ (BOOL)keyboardVisibleFromPointHit:(NSDictionary *)result {
    NSDictionary *payload = [result[@"structuredContent"] isKindOfClass:NSDictionary.class]
        ? result[@"structuredContent"] : nil;
    if (![payload[@"bundleId"] isEqualToString:@"com.nianticlabs.pokemongo"] ||
        ![payload[@"providerUsed"] isEqualToString:@"direct_ax"] ||
        ![payload[@"queryPoint"] isKindOfClass:NSDictionary.class] ||
        (![payload[@"hittable"] boolValue] && ![payload[@"visible"] boolValue])) return NO;

    NSDictionary *point = payload[@"queryPoint"];
    double x = [point[@"x"] doubleValue], y = [point[@"y"] doubleValue];
    BOOL legacyDonePoint = x >= 285 && x <= 340 && y >= 955 && y <= 1015;
    BOOL fixedStageDonePoint = x >= 380 && x <= 425 && y >= 920 && y <= 970;
    if (!legacyDonePoint && !fixedStageDonePoint) return NO;
    NSMutableOrderedSet<NSString *> *labels = [NSMutableOrderedSet orderedSet];
    PGOCollectPointLabels(payload, labels, 0);
    for (id item in labels) {
        if ([item isEqualToString:@"完成"] || [item isEqualToString:@"Done"]) return YES;
    }
    return NO;
}

@end
