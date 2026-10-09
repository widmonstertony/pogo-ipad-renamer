#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PGODetailIdentity : NSObject
/// Positioned title candidate and HP row, even for an uncertain custom name.
/// Only verifiedDefaultFromOCR may authorize treating it as a default species.
+ (nullable NSDictionary *)verifiedTitleFromOCR:(NSArray<NSDictionary *> *)lines;
/// Returns nil unless the entire positioned title is one exact species name,
/// no suffix/fragments appear on its row, and the independent HP row exists.
+ (nullable NSDictionary *)verifiedDefaultFromOCR:(NSArray<NSDictionary *> *)lines
                                          species:(NSSet<NSString *> *)species;
+ (nullable NSDictionary *)positionedSpeciesCandidateFromOCR:(NSArray<NSDictionary *> *)lines
                                                      species:(NSSet<NSString *> *)species;
@end

NS_ASSUME_NONNULL_END
