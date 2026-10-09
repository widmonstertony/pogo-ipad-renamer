#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Decodes the three 0...15 appraisal tracks from one upright 1024x1366
/// game frame. Returns nil on disagreement instead of guessing an IV.
@interface PGOIVDecoder : NSObject
+ (nullable NSDictionary<NSString *, NSNumber *> *)decodeImageData:(NSData *)data
                                                                error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
