#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PGONickname : NSObject
+ (nullable NSString *)exactDefaultSpeciesName:(NSString *)displayedName
                                      speciesSet:(NSSet<NSString *> *)speciesSet;
+ (NSSet<NSString *> *)loadTraditionalChineseSpeciesAtPath:(NSString *)path error:(NSError **)error;
+ (NSInteger)ivPercentWithAttack:(NSInteger)attack defense:(NSInteger)defense stamina:(NSInteger)stamina;
+ (nullable NSString *)nicknameForSpecies:(NSString *)species
                                   attack:(NSInteger)attack
                                  defense:(NSInteger)defense
                                  stamina:(NSInteger)stamina
                               legacyMove:(BOOL)legacyMove
                                    error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
