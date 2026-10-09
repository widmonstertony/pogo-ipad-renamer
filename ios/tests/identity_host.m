#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <Vision/Vision.h>
#import "../daemon/PGODetailIdentity.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
        CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
        if (source) CFRelease(source);
        if (!image) return 2;
        VNRecognizeTextRequest *request = [[VNRecognizeTextRequest alloc] init];
        request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        request.usesLanguageCorrection = NO;
        request.recognitionLanguages = @[@"zh-Hant", @"en-US"];
        NSError *error = nil;
        BOOL success = [[[VNImageRequestHandler alloc] initWithCGImage:image options:@{}]
            performRequests:@[request] error:&error];
        CGImageRelease(image);
        if (!success) { fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 2; }
        NSMutableArray *lines = [NSMutableArray array];
        for (VNRecognizedTextObservation *observation in request.results ?: @[]) {
            VNRecognizedText *text = [observation topCandidates:1].firstObject;
            if (!text.string.length) continue;
            CGRect box = observation.boundingBox;
            [lines addObject:@{@"text": text.string, @"confidence": @(text.confidence),
                               @"x": @(box.origin.x), @"y": @(box.origin.y),
                               @"width": @(box.size.width), @"height": @(box.size.height)}];
        }
        NSString *names = [NSString stringWithContentsOfFile:@(argv[2])
                                                    encoding:NSUTF8StringEncoding error:nil];
        NSSet *species = [NSSet setWithArray:[names componentsSeparatedByCharactersInSet:
            NSCharacterSet.newlineCharacterSet]];
        NSDictionary *result = [PGODetailIdentity verifiedDefaultFromOCR:lines species:species];
        NSData *json = [NSJSONSerialization dataWithJSONObject:result ?: @{ @"rejected": @YES }
                                                       options:0 error:nil];
        fwrite(json.bytes, 1, json.length, stdout);
        fputc('\n', stdout);
    }
    return 0;
}
