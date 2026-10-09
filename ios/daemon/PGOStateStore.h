#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PGOStateStore : NSObject
@property(nonatomic, readonly) NSString *supportDirectory;
@property(nonatomic, readonly) NSString *statePath;
@property(nonatomic, readonly) NSString *settingsPath;
@property(nonatomic, readonly) NSString *commandPath;
@property(nonatomic, readonly) NSString *previewPath;
- (NSDictionary *)settings;
- (nullable NSMutableDictionary *)savedState;
- (nullable NSDictionary *)consumeCommand;
- (BOOL)writeState:(NSDictionary *)state error:(NSError **)error;
- (BOOL)writePreviewData:(NSData *)data error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
