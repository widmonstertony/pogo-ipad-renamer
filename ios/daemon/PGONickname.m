#import "PGONickname.h"

static NSString *PGONormalize(NSString *value) {
    return [[value precomposedStringWithCanonicalMapping]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSError *PGONicknameError(NSString *message) {
    return [NSError errorWithDomain:@"PGONickname" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSArray<NSString *> *PGOClusters(NSString *value) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [value enumerateSubstringsInRange:NSMakeRange(0, value.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
        (void)substringRange;
        (void)enclosingRange;
        (void)stop;
        if (substring) [parts addObject:substring];
    }];
    return parts;
}

@implementation PGONickname

+ (NSSet<NSString *> *)loadTraditionalChineseSpeciesAtPath:(NSString *)path error:(NSError **)error {
    NSString *data = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:error];
    if (!data) return [NSSet set];
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    [data enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        (void)stop;
        NSString *name = PGONormalize(line);
        if (name.length) [names addObject:name];
    }];
    if (names.count < 1000) {
        if (error) *error = PGONicknameError(@"The bundled Traditional Chinese species table is incomplete");
        return [NSSet set];
    }
    return names;
}

+ (NSString *)exactDefaultSpeciesName:(NSString *)displayedName speciesSet:(NSSet<NSString *> *)speciesSet {
    NSString *name = PGONormalize(displayedName);
    return [speciesSet containsObject:name] ? name : nil;
}

+ (NSInteger)ivPercentWithAttack:(NSInteger)attack defense:(NSInteger)defense stamina:(NSInteger)stamina {
    if (attack < 0 || attack > 15 || defense < 0 || defense > 15 || stamina < 0 || stamina > 15) {
        return NSNotFound;
    }
    NSInteger total = attack + defense + stamina;
    return (total * 100 + 22) / 45;
}

+ (NSString *)nicknameForSpecies:(NSString *)species
                           attack:(NSInteger)attack
                          defense:(NSInteger)defense
                          stamina:(NSInteger)stamina
                       legacyMove:(BOOL)legacyMove
                            error:(NSError **)error {
    NSInteger percent = [self ivPercentWithAttack:attack defense:defense stamina:stamina];
    if (percent == NSNotFound) {
        if (error) *error = PGONicknameError(@"IV values must be integers between 0 and 15");
        return nil;
    }
    NSString *name = PGONormalize(species);
    if (!name.length) {
        if (error) *error = PGONicknameError(@"Species name must not be empty");
        return nil;
    }

    NSArray<NSString *> *circled = @[@"⓿", @"❶", @"❷", @"❸", @"❹", @"❺", @"❻", @"❼", @"❽", @"❾", @"❿", @"⓫", @"⓬", @"⓭", @"⓮", @"⓯"];
    NSArray<NSString *> *superscript = @[@"⁰", @"¹", @"²", @"³", @"⁴", @"⁵", @"⁶", @"⁷", @"⁸", @"⁹"];
    NSMutableString *suffix = [NSMutableString stringWithFormat:@"%@%@%@", circled[attack], circled[defense], circled[stamina]];
    NSString *digits = [NSString stringWithFormat:@"%ld", (long)percent];
    for (NSUInteger index = 0; index < digits.length; ++index) {
        unichar digit = [digits characterAtIndex:index];
        [suffix appendString:superscript[digit - '0']];
    }
    if (legacyMove) [suffix appendString:@"(+)"];

    NSArray<NSString *> *speciesClusters = PGOClusters(name);
    NSUInteger suffixClusters = PGOClusters(suffix).count;
    NSMutableString *prefix = [NSMutableString string];
    NSUInteger count = 0;
    for (NSString *cluster in speciesClusters) {
        NSString *candidate = [NSString stringWithFormat:@"%@%@%@", prefix, cluster, suffix];
        if (count + 1 + suffixClusters > 12 || [candidate lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 24) break;
        [prefix appendString:cluster];
        count += 1;
    }
    if (count < MIN((NSUInteger)2, speciesClusters.count)) {
        if (error) *error = PGONicknameError(@"Nickname capacity cannot preserve the species prefix");
        return nil;
    }
    return [prefix stringByAppendingString:suffix];
}

@end
