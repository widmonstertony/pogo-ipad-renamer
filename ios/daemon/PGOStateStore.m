#import "PGOStateStore.h"
#import <errno.h>
#import <stdio.h>

@implementation PGOStateStore

- (instancetype)init {
    self = [super init];
    if (self) {
        _supportDirectory = @"/var/mobile/Library/Application Support/PokemonGOOrganizer";
        _statePath = [_supportDirectory stringByAppendingPathComponent:@"state.json"];
        _settingsPath = [_supportDirectory stringByAppendingPathComponent:@"settings.json"];
        _commandPath = [_supportDirectory stringByAppendingPathComponent:@"command.json"];
        _previewPath = [_supportDirectory stringByAppendingPathComponent:@"preview.jpg"];
        NSError *error = nil;
        [[NSFileManager defaultManager] createDirectoryAtPath:_supportDirectory
                                  withIntermediateDirectories:YES
                                                   attributes:@{NSFilePosixPermissions: @0755}
                                                        error:&error];
        if (error) {
            NSLog(@"[pogo-organizerd] create support directory: %@", error);
        }
    }
    return self;
}

- (NSDictionary *)settings {
    NSData *data = [NSData dataWithContentsOfFile:self.settingsPath];
    NSDictionary *loaded = nil;
    if (data) {
        id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([object isKindOfClass:[NSDictionary class]]) loaded = object;
    }
    NSMutableDictionary *result = [@{
        @"mcp_url": @"http://127.0.0.1:8090/mcp",
        @"unlimited": @YES,
        @"batch_limit": @100,
        @"language": @"system",
        @"appearance": @"system",
    } mutableCopy];
    if (loaded) [result addEntriesFromDictionary:loaded];
    return result;
}

- (NSMutableDictionary *)savedState {
    NSData *data = [NSData dataWithContentsOfFile:self.statePath];
    if (!data) return nil;
    id object = [NSJSONSerialization JSONObjectWithData:data
        options:NSJSONReadingMutableContainers error:nil];
    return [object isKindOfClass:NSMutableDictionary.class] ? object : nil;
}

- (NSDictionary *)consumeCommand {
    NSString *claimed = [self.commandPath stringByAppendingString:@".processing"];
    // Claim the complete atomic UI write. A later command can then appear at
    // command.json without being deleted by the worker's cleanup.
    if (rename(self.commandPath.fileSystemRepresentation, claimed.fileSystemRepresentation) != 0) return nil;
    NSData *data = [NSData dataWithContentsOfFile:claimed];
    if (!data) return nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:claimed error:nil];
    return [object isKindOfClass:[NSDictionary class]] ? object : nil;
}

- (BOOL)writeState:(NSDictionary *)state error:(NSError **)error {
    NSData *data = [NSJSONSerialization dataWithJSONObject:state
                                                   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                     error:error];
    if (!data) return NO;
    NSString *temporary = [self.statePath stringByAppendingString:@".new"];
    if (![data writeToFile:temporary options:NSDataWritingAtomic error:error]) return NO;
    if (rename(temporary.fileSystemRepresentation, self.statePath.fileSystemRepresentation) == 0) return YES;
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
    return NO;
}

- (BOOL)writePreviewData:(NSData *)data error:(NSError **)error {
    return [data writeToFile:self.previewPath options:NSDataWritingAtomic error:error];
}

@end
