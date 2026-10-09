#import <Foundation/Foundation.h>
#import "../daemon/PGOIVDecoder.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        NSError *error = nil;
        NSDictionary *result = [PGOIVDecoder decodeImageData:data error:&error];
        if (!result) {
            fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
            return 1;
        }
        NSData *json = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
        fwrite(json.bytes, 1, json.length, stdout);
        fputc('\n', stdout);
    }
    return 0;
}
