#import "PGOVisionReader.h"
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <ImageIO/ImageIO.h>
#import "PGOScreenPolicy.h"

@implementation PGOVisionReader

- (NSData *)normalizedGameJPEGFromMCPJPEG:(NSData *)data
                              screenWidth:(NSInteger)screenWidth
                             screenHeight:(NSInteger)screenHeight
                                    error:(NSError **)error {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    NSDictionary *properties = source ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL)) : nil;
    BOOL legacyLandscapeTouchSpace = screenWidth == 1366 && screenHeight == 1024;
    BOOL fixedPortraitTouchSpace = screenWidth == 1024 && screenHeight == 1366;
    if (!source || (!legacyLandscapeTouchSpace && !fixedPortraitTouchSpace) ||
        [properties[(NSString *)kCGImagePropertyPixelWidth] integerValue] != 1024 ||
        [properties[(NSString *)kCGImagePropertyPixelHeight] integerValue] != 1366) {
        if (source) CFRelease(source);
        if (error) *error = [NSError errorWithDomain:@"PGOVision" code:2 userInfo:@{
            NSLocalizedDescriptionKey: @"The iPad screenshot does not match the calibrated iPad7,2 Stage Manager profile. No action is safe.",
        }];
        return nil;
    }
    // ImageIO subsamples during JPEG decode. Never materialize the original
    // 1024x1366 bitmap or a second full-size rotated desktop in this daemon.
    NSDictionary *options = @{(NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                              (NSString *)kCGImageSourceThumbnailMaxPixelSize: @683,
                              (NSString *)kCGImageSourceShouldCacheImmediately: @NO};
    CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!thumbnail || CGImageGetWidth(thumbnail) != 512 || CGImageGetHeight(thumbnail) != 683) {
        if (thumbnail) CGImageRelease(thumbnail);
        if (error) *error = [NSError errorWithDomain:@"PGOVision" code:3 userInfo:@{
            NSLocalizedDescriptionKey: @"Could not subsample the current game screenshot safely",
        }];
        return nil;
    }
    UIImage *landscape = [UIImage imageWithCGImage:thumbnail scale:1 orientation:UIImageOrientationLeft];
    CGImageRelease(thumbnail);
    // The calibrated full-size desktop crop (317,50)-(1050,1002) is half as
    // large here. Draw only that region into a 512x683 upright game frame.
    const CGFloat cropX = 317.0 / 2.0, cropY = 50.0 / 2.0;
    const CGFloat cropW = 733.0 / 2.0, cropH = 952.0 / 2.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(512, 683), YES, 1);
    [landscape drawInRect:CGRectMake(-cropX * 512.0 / cropW,
                                     -cropY * 683.0 / cropH,
                                     683.0 * 512.0 / cropW,
                                     512.0 * 683.0 / cropH)];
    UIImage *normalized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *jpeg = normalized ? UIImageJPEGRepresentation(normalized, 0.97) : nil;
    if (!jpeg && error) *error = [NSError errorWithDomain:@"PGOVision" code:5 userInfo:@{
        NSLocalizedDescriptionKey: @"Could not encode the upright game window",
    }];
    return jpeg;
}

- (NSArray<NSDictionary *> *)recognizeJPEGData:(NSData *)data error:(NSError **)error {
    UIImage *image = [UIImage imageWithData:data];
    if (!image.CGImage) {
        if (error) *error = [NSError errorWithDomain:@"PGOVision" code:1 userInfo:@{NSLocalizedDescriptionKey: @"MCP screenshot is not a valid image"}];
        return @[];
    }
    VNRecognizeTextRequest *request = [[VNRecognizeTextRequest alloc] init];
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection = NO;
    request.recognitionLanguages = @[@"zh-Hant", @"en-US"];
    request.minimumTextHeight = 0.008;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image.CGImage options:@{}];
    if (![handler performRequests:@[request] error:error]) return @[];

    NSMutableArray<NSDictionary *> *lines = [NSMutableArray array];
    for (VNRecognizedTextObservation *observation in request.results ?: @[]) {
        VNRecognizedText *candidate = [[observation topCandidates:1] firstObject];
        if (!candidate.string.length) continue;
        CGRect box = observation.boundingBox;
        [lines addObject:@{
            @"text": candidate.string,
            @"confidence": @(candidate.confidence),
            @"x": @(box.origin.x),
            @"y": @(box.origin.y),
            @"width": @(box.size.width),
            @"height": @(box.size.height),
        }];
    }
    [lines sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double ay = [a[@"y"] doubleValue], by = [b[@"y"] doubleValue];
        if (fabs(ay - by) > 0.015) return ay > by ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"x"] doubleValue] < [b[@"x"] doubleValue] ? NSOrderedAscending : NSOrderedDescending;
    }];
    return lines;
}

+ (NSString *)joinedText:(NSArray<NSDictionary *> *)lines {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSDictionary *line in lines) {
        NSString *text = line[@"text"];
        if (text.length) [parts addObject:text];
    }
    return [parts componentsJoinedByString:@"\n"];
}

+ (NSString *)classifyScreenFromLines:(NSArray<NSDictionary *> *)lines rawDescription:(NSString *)description {
    NSString *text = [[[self joinedText:lines] stringByAppendingString:@"\n"] stringByAppendingString:description ?: @""];
    NSString *lower = text.lowercaseString;
    if ([lower containsString:@"輸入寶可夢的暱稱"] || [lower containsString:@"設定暱稱"] ||
        [lower containsString:@"nickname"] ||
        (([lower containsString:@"確定"] || [lower containsString:@"ok"]) &&
         [lower containsString:@"取消"])) return @"RENAME_DIALOG";
    if (([lower containsString:@"我們來看看"] || [lower containsString:@"我们来看看"] ||
         [lower containsString:@"來看看你的"] || [lower containsString:@"来看看你的"]) &&
        ([lower containsString:@"你好"] || [lower containsString:@"讓我們"])) return @"APPRAISAL_DIALOG";
    if ([lower containsString:@"寶可夢鑑定"] || [lower containsString:@"宝可梦鉴定"] ||
        [lower containsString:@"調查寶可夢"] || [lower containsString:@"调查宝可梦"]) return @"DETAIL_MENU";
    // On the sideways Stage Manager crop the narrow menu labels can be
    // truncated, while the candy-conversion row remains distinctive.
    if (([lower containsString:@"糖果→"] || [lower containsString:@"糖果xl"]) &&
        ([lower containsString:@"寶可"] || [lower containsString:@"道具"] ||
         [lower containsString:@"標籤"])) return @"DETAIL_MENU";
    if ([lower containsString:@"攻擊"] && [lower containsString:@"防禦"] && ([lower containsString:@"hp"] || [lower containsString:@"體力"])) return @"APPRAISAL";
    if (PGOIsAppraisalCatchSummary(text)) return @"APPRAISAL";
    if (([lower containsString:@"cp"] || [lower containsString:@"hp"]) && ([lower containsString:@"強化"] || [lower containsString:@"power up"])) return @"DETAIL";
    if ([lower containsString:@"寶可夢"] && ([lower containsString:@"搜尋"] || [lower containsString:@"search"])) return @"INVENTORY";
    if ([lower containsString:@"道具"] && [lower containsString:@"商店"] && [lower containsString:@"寶可夢"]) return @"MAIN_MENU";
    if ([description.lowercaseString containsString:@"com.nianticlabs.pokemongo"]) return @"POKEMON_GO";
    if ([lower containsString:@"輸入密碼"] || [lower containsString:@"passcode"] || [lower containsString:@"已鎖定"]) return @"LOCKED";
    return @"UNKNOWN";
}

+ (BOOL)looksLikeSpecies:(NSString *)text {
    if (text.length < 2 || text.length > 16) return NO;
    NSCharacterSet *han = [NSCharacterSet characterSetWithRange:NSMakeRange(0x3400, 0x9FFF - 0x3400 + 1)];
    if ([text rangeOfCharacterFromSet:han].location == NSNotFound) return NO;
    NSArray<NSString *> *blocked = @[@"Pokémon", @"寶可夢", @"強化", @"進化", @"攻擊", @"防禦", @"體力", @"星星沙子", @"糖果", @"更多", @"鑑定"];
    for (NSString *word in blocked) if ([text containsString:word]) return NO;
    if ([text containsString:@"/"] || [text containsString:@":"] || [text containsString:@"+"]) return NO;
    return YES;
}

+ (NSString *)probablePokemonNameFromLines:(NSArray<NSDictionary *> *)lines {
    NSDictionary *best = nil;
    for (NSDictionary *line in lines) {
        NSString *text = [line[@"text"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![self looksLikeSpecies:text]) continue;
        double y = [line[@"y"] doubleValue];
        double x = [line[@"x"] doubleValue];
        double width = [line[@"width"] doubleValue];
        // Vision's origin is bottom-left. On the normalized portrait detail
        // page, the name is centered at about 50% of the height. Reading an
        // arbitrary high-confidence Han line (candy, buttons, adjacent card)
        // as the nickname would make default-name checks meaningless.
        if (y < 0.43 || y > 0.57 || x + width < 0.35 || x > 0.65) continue;
        double confidence = [line[@"confidence"] doubleValue];
        double score = confidence - fabs(y + [line[@"height"] doubleValue] / 2.0 - 0.50);
        if (!best || score > [best[@"_score"] doubleValue]) {
            NSMutableDictionary *candidate = [line mutableCopy];
            candidate[@"_score"] = @(score);
            best = candidate;
        }
    }
    return best[@"text"] ?: @"";
}

@end
