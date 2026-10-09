#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PGOMCPClient : NSObject
@property(nonatomic, copy) NSString *mcpURL;
@property(nonatomic, copy, readonly, nullable) NSString *sessionID;
- (instancetype)initWithURL:(NSString *)url;
- (nullable NSDictionary *)health:(NSError **)error;
- (nullable NSDictionary *)callTool:(NSString *)name arguments:(NSDictionary *)arguments error:(NSError **)error;
- (void)resetSession;
+ (BOOL)isAllowedLocalMCPURL:(NSString *)url;
+ (nullable NSString *)firstImageBase64InObject:(id)object;
@end

NS_ASSUME_NONNULL_END
