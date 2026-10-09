#import <Foundation/Foundation.h>
#import "../daemon/PGONickname.h"

static void Print(NSString *text) {
    puts(text.UTF8String ?: "");
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSError *error = nil;
        NSSet<NSString *> *species = [PGONickname loadTraditionalChineseSpeciesAtPath:
            [NSString stringWithUTF8String:argv[1]] error:&error];
        if (error || species.count < 1000) return 3;
        Print([PGONickname exactDefaultSpeciesName:@"可達鴨" speciesSet:species] ?: @"NONE");
        Print([PGONickname exactDefaultSpeciesName:@"可達鴨⓯" speciesSet:species] ?: @"NONE");
        Print([PGONickname exactDefaultSpeciesName:@"不在資料表中的自訂名稱" speciesSet:species] ?: @"NONE");

        NSArray<NSString *> *names = @[@"偷兒狐", @"火恐龍", @"瑪瑙水母", @"妙蛙種子", @"帕底亞烏波", @"伽勒爾火紅不倒翁"];
        for (NSString *name in names) {
            for (NSInteger attack = 0; attack < 16; ++attack) {
                for (NSInteger defense = 0; defense < 16; ++defense) {
                    for (NSInteger stamina = 0; stamina < 16; ++stamina) {
                        NSString *nickname = [PGONickname nicknameForSpecies:name
                                                                     attack:attack
                                                                    defense:defense
                                                                    stamina:stamina
                                                                 legacyMove:NO
                                                                      error:&error];
                        if (!nickname || error) return 4;
                        Print(nickname);
                    }
                }
            }
        }
        Print([PGONickname nicknameForSpecies:@"火恐龍" attack:15 defense:13 stamina:9 legacyMove:YES error:&error] ?: @"NONE");
        return error ? 5 : 0;
    }
}
