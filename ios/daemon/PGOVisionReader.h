#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PGOVisionReader : NSObject
- (nullable NSData *)normalizedGameJPEGFromMCPJPEG:(NSData *)data
                                         screenWidth:(NSInteger)screenWidth
                                        screenHeight:(NSInteger)screenHeight
                                               error:(NSError **)error;
- (NSArray<NSDictionary *> *)recognizeJPEGData:(NSData *)data error:(NSError **)error;
+ (NSString *)classifyScreenFromLines:(NSArray<NSDictionary *> *)lines rawDescription:(NSString *)description;
+ (NSString *)probablePokemonNameFromLines:(NSArray<NSDictionary *> *)lines;
@end

NS_ASSUME_NONNULL_END
