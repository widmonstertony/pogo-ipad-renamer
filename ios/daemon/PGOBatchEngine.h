#import <Foundation/Foundation.h>
#import "PGOMCPClient.h"

NS_ASSUME_NONNULL_BEGIN

@interface PGOBatchEngine : NSObject
@property(nonatomic, copy, readonly) NSString *phase;
@property(nonatomic, readonly) BOOL active;
- (BOOL)requiresPixelFrame;
- (void)startWithState:(NSMutableDictionary *)state;
- (NSDictionary *)checkpoint;
- (BOOL)restoreCheckpoint:(NSDictionary *)checkpoint state:(NSMutableDictionary *)state;
- (void)stopWithState:(NSMutableDictionary *)state;
- (void)suspendWithReason:(NSString *)reason state:(NSMutableDictionary *)state;
- (void)advanceWithSnapshot:(NSDictionary *)snapshot
                    client:(PGOMCPClient *)client
                  settings:(NSDictionary *)settings
                     state:(NSMutableDictionary *)state;
@end

NS_ASSUME_NONNULL_END
