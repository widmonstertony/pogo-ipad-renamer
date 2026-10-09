#import <Foundation/Foundation.h>
#import "../daemon/PGOFieldVerifier.h"

static NSDictionary *Node(NSString *text, int x, int y, int width, int height) {
    return @{ @"text": text, @"type": @"control",
              @"rect": @{ @"x": @(x), @"y": @(y), @"width": @(width), @"height": @(height) } };
}

int main(void) {
    @autoreleasepool {
        NSArray *keyboard = @[
            Node(@"完成", 905, 943, 56, 40), Node(@"取消", 959, 943, 65, 40),
            Node(@"泥泥鰍⓯❿⓬⁸²", 20, 946, 887, 34),
            Node(@"泥泥鰍⓯❿⓬⁸²", 577, 436, 38, 100),
        ];
        NSString *value = [PGOFieldVerifier exactTextFromElements:keyboard];
        if (![value isEqualToString:@"泥泥鰍⓯❿⓬⁸²"]) return 1;
        if ([PGOFieldVerifier exactTextFromElements:@[Node(@"泥泥鰍⓯❿⓬⁸²", 20, 946, 887, 34)]]) return 2;
        if ([PGOFieldVerifier exactTextFromElements:@[
            Node(@"完成", 905, 943, 56, 40), Node(@"取消", 959, 943, 65, 40),
            Node(@"泥泥鰍", 20, 946, 887, 34), Node(@"泥泥鰍⓯", 20, 946, 887, 34),
        ]]) return 3;
        if ([PGOFieldVerifier exactTextFromElements:@[
            Node(@"完成", 905, 943, 56, 40), Node(@"取消", 959, 943, 65, 40),
        ]]) return 4;
        NSArray *sidewaysKeyboard = @[
            Node(@"完成", 905, 1268, 56, 40), Node(@"取消", 959, 1268, 65, 40),
            Node(@"泥泥鰍⓯❿⓬⁸²", 20, 1272, 887, 34),
        ];
        if (![[PGOFieldVerifier exactTextFromElements:sidewaysKeyboard]
              isEqualToString:@"泥泥鰍⓯❿⓬⁸²"]) return 5;
        NSArray *rotatedStageKeyboard = @[
            Node(@"完成", 41, 907, 40, 54), Node(@"取消", 41, 961, 40, 63),
            Node(@"Poltch⓯⓭⓬⁸⁹⑳", 44, 20, 34, 887),
            Node(@"Poltch⓯⓭⓬⁸⁹⑳", 550, 640, 100, 38),
        ];
        if (![[PGOFieldVerifier exactTextFromElements:rotatedStageKeyboard]
              isEqualToString:@"Poltch⓯⓭⓬⁸⁹⑳"]) return 12;
        NSDictionary *pointHit = @{
            @"structuredContent": @{
                @"bundleId": @"com.nianticlabs.pokemongo",
                @"providerUsed": @"direct_ax", @"hittable": @YES,
                @"queryPoint": @{@"x": @312, @"y": @353},
                @"user_input_labels": @[@"泥泥鰍⓯❿⓬⁸²"],
            }
        };
        BOOL observed = NO;
        if (![[PGOFieldVerifier exactTextFromPointHit:pointHit fieldObserved:&observed]
              isEqualToString:@"泥泥鰍⓯❿⓬⁸²"] || !observed) return 6;
        NSDictionary *emptyHit = @{
            @"structuredContent": @{
                @"bundleId": @"com.nianticlabs.pokemongo",
                @"providerUsed": @"direct_ax", @"visible": @YES,
                @"queryPoint": @{@"x": @312, @"y": @353},
                @"user_input_labels": @[@"清除文本"],
            }
        };
        observed = NO;
        NSString *empty = [PGOFieldVerifier exactTextFromPointHit:emptyHit fieldObserved:&observed];
        if (!observed || empty == nil || empty.length) return 7;
        NSMutableDictionary *placeholderHit = [emptyHit mutableCopy];
        NSMutableDictionary *placeholderPayload = [emptyHit[@"structuredContent"] mutableCopy];
        placeholderPayload[@"user_input_labels"] = @[@"文本"];
        placeholderHit[@"structuredContent"] = placeholderPayload;
        observed = NO;
        empty = [PGOFieldVerifier exactTextFromPointHit:placeholderHit fieldObserved:&observed];
        if (!observed || empty == nil || empty.length) return 9;
        NSDictionary *wrongPoint = @{
            @"structuredContent": @{
                @"bundleId": @"com.nianticlabs.pokemongo",
                @"providerUsed": @"direct_ax", @"hittable": @YES,
                @"queryPoint": @{@"x": @600, @"y": @470},
                @"user_input_labels": @[@"泥泥鰍⓯❿⓬⁸²"],
            }
        };
        observed = YES;
        if ([PGOFieldVerifier exactTextFromPointHit:wrongPoint fieldObserved:&observed] || observed) return 8;
        NSDictionary *keyboardHit = @{
            @"structuredContent": @{
                @"bundleId": @"com.nianticlabs.pokemongo",
                @"providerUsed": @"direct_ax", @"hittable": @YES,
                @"queryPoint": @{@"x": @313, @"y": @985},
                @"user_input_labels": @[@"完成"],
            }
        };
        if (![PGOFieldVerifier keyboardVisibleFromPointHit:keyboardHit]) return 10;
        NSMutableDictionary *closedHit = [keyboardHit mutableCopy];
        NSMutableDictionary *closedPayload = [keyboardHit[@"structuredContent"] mutableCopy];
        closedPayload[@"user_input_labels"] = @[];
        closedHit[@"structuredContent"] = closedPayload;
        if ([PGOFieldVerifier keyboardVisibleFromPointHit:closedHit]) return 11;
        NSDictionary *rotatedPoint = @{
            @"structuredContent": @{
                @"bundleId": @"com.nianticlabs.pokemongo",
                @"providerUsed": @"direct_ax", @"hittable": @YES,
                @"queryPoint": @{@"x": @649, @"y": @566},
                @"user_input_labels": @[],
                @"children": @[
                    @{@"user_input_labels": @[@"Poltch⓯⓭⓬⁸⁹⑳"]},
                    @{@"user_input_labels": @[@"清除文本"]},
                    @{@"user_input_labels": @[@"完成"]},
                    @{@"user_input_labels": @[@"取消"]},
                ],
            }
        };
        observed = NO;
        if (![[PGOFieldVerifier exactTextFromPointHit:rotatedPoint fieldObserved:&observed]
              isEqualToString:@"Poltch⓯⓭⓬⁸⁹⑳"] || !observed) return 13;
        NSDictionary *rotatedDone = @{
            @"structuredContent": @{
                @"bundleId": @"com.nianticlabs.pokemongo",
                @"providerUsed": @"direct_ax", @"hittable": @YES,
                @"queryPoint": @{@"x": @402, @"y": @945},
                @"user_input_labels": @[@"完成"],
            }
        };
        if (![PGOFieldVerifier keyboardVisibleFromPointHit:rotatedDone]) return 14;
        puts(value.UTF8String);
        return 0;
    }
}
