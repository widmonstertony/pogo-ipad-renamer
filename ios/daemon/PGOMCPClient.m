#import "PGOMCPClient.h"

static NSString *const PGOProtocolVersion = @"2025-11-25";

@interface PGOMCPClient ()
@property(nonatomic, copy, readwrite, nullable) NSString *sessionID;
@property(nonatomic) NSInteger requestID;
@end

@implementation PGOMCPClient

- (instancetype)initWithURL:(NSString *)url {
    self = [super init];
    if (self) {
        _mcpURL = [url copy];
        _requestID = 0;
    }
    return self;
}

- (void)setMcpURL:(NSString *)mcpURL {
    if (![_mcpURL isEqualToString:mcpURL]) {
        _mcpURL = [mcpURL copy];
        [self resetSession];
    }
}

- (void)resetSession {
    self.sessionID = nil;
    self.requestID = 0;
}

- (NSString *)healthURL {
    if ([self.mcpURL hasSuffix:@"/mcp"]) {
        return [[self.mcpURL substringToIndex:self.mcpURL.length - 4] stringByAppendingString:@"/health"];
    }
    return [self.mcpURL stringByAppendingString:@"/health"];
}

+ (BOOL)isAllowedLocalMCPURL:(NSString *)url {
    NSURLComponents *components = [NSURLComponents componentsWithString:url];
    NSString *host = components.host.lowercaseString;
    return [components.scheme isEqualToString:@"http"] &&
        ([host isEqualToString:@"127.0.0.1"] || [host isEqualToString:@"localhost"] || [host isEqualToString:@"::1"]) &&
        [components.path isEqualToString:@"/mcp"] &&
        components.port.integerValue > 0 && components.port.integerValue <= 65535 &&
        !components.user && !components.password && !components.query && !components.fragment;
}

- (BOOL)validateLocalURL:(NSError **)error {
    if ([[self class] isAllowedLocalMCPURL:self.mcpURL]) return YES;
    if (error) {
        *error = [NSError errorWithDomain:@"PGOMCP" code:1001 userInfo:@{
            NSLocalizedDescriptionKey: @"The iPad worker only accepts a local http://127.0.0.1:<port>/mcp URL",
        }];
    }
    return NO;
}

- (NSDictionary *)health:(NSError **)error {
    if (![self validateLocalURL:error]) return nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[self healthURL]]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:5.0];
    request.HTTPMethod = @"GET";
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSData *data = [self sendRequest:request response:nil error:error];
    if (!data) return nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    return [object isKindOfClass:[NSDictionary class]] ? object : nil;
}

- (NSDictionary *)callTool:(NSString *)name arguments:(NSDictionary *)arguments error:(NSError **)error {
    if (![self validateLocalURL:error]) return nil;
    // ios-mcp accepts independent JSON-RPC tool calls and its stateless path
    // remains healthy even after a long-running initialized session goes
    // stale.  The on-device worker has no subscriptions or server-owned
    // resources, so retaining an MCP session adds failure state without any
    // benefit.  Match the proven external diagnostic path: one self-contained
    // tools/call request, no initialize handshake or persisted session ID.
    self.sessionID = nil;
    NSDictionary *result = [self rpcMethod:@"tools/call"
                    params:@{@"name": name, @"arguments": arguments ?: @{}}
           requiresResult:YES
                     error:error];
    if ([result[@"isError"] boolValue]) {
        NSString *message = [result[@"content"] description];
        if (error) *error = [NSError errorWithDomain:@"PGOMCP" code:1002 userInfo:@{
            NSLocalizedDescriptionKey: message.length ? message : @"MCP tool reported an error",
        }];
        return nil;
    }
    return result;
}

- (BOOL)initialize:(NSError **)error {
    NSDictionary *result = [self rpcMethod:@"initialize"
                                    params:@{
                                        @"protocolVersion": PGOProtocolVersion,
                                        @"capabilities": @{},
                                        @"clientInfo": @{@"name": @"pogo-organizer-ipad", @"version": @"0.2.0-beta83"},
                                    }
                           requiresResult:YES
                                     error:error];
    if (!result || !self.sessionID) return NO;
    [self rpcMethod:@"notifications/initialized" params:@{} requiresResult:NO error:nil];
    return YES;
}

- (NSDictionary *)rpcMethod:(NSString *)method
                      params:(NSDictionary *)params
             requiresResult:(BOOL)requiresResult
                       error:(NSError **)error {
    self.requestID += 1;
    NSMutableDictionary *payload = [@{
        @"jsonrpc": @"2.0",
        @"method": method,
        @"params": params ?: @{},
    } mutableCopy];
    if (requiresResult) payload[@"id"] = @(self.requestID);

    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:error];
    if (!body) return nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:self.mcpURL]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:30.0];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json, text/event-stream" forHTTPHeaderField:@"Accept"];
    [request setValue:PGOProtocolVersion forHTTPHeaderField:@"MCP-Protocol-Version"];
    if (self.sessionID) [request setValue:self.sessionID forHTTPHeaderField:@"Mcp-Session-Id"];

    NSHTTPURLResponse *response = nil;
    NSData *data = [self sendRequest:request response:&response error:error];
    NSString *session = response.allHeaderFields[@"Mcp-Session-Id"] ?: response.allHeaderFields[@"mcp-session-id"];
    if ([session isKindOfClass:[NSString class]] && session.length) self.sessionID = session;
    if (!requiresResult) return @{};
    if (!data.length) return nil;

    NSDictionary *envelope = [self parsePayload:data contentType:[response valueForHTTPHeaderField:@"Content-Type"] error:error];
    if (![envelope isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *rpcError = envelope[@"error"];
    if ([rpcError isKindOfClass:[NSDictionary class]]) {
        if (error) {
            *error = [NSError errorWithDomain:@"PGOMCP"
                                         code:[rpcError[@"code"] integerValue]
                                     userInfo:@{NSLocalizedDescriptionKey: rpcError[@"message"] ?: @"MCP returned an error"}];
        }
        return nil;
    }
    id result = envelope[@"result"];
    return [result isKindOfClass:[NSDictionary class]] ? result : nil;
}

- (NSData *)sendRequest:(NSURLRequest *)request response:(NSHTTPURLResponse **)response error:(NSError **)error {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSURLResponse *rawResponse = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:&rawResponse error:error];
#pragma clang diagnostic pop
    if (response) *response = [rawResponse isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)rawResponse : nil;
    if ([rawResponse isKindOfClass:[NSHTTPURLResponse class]]) {
        NSInteger status = ((NSHTTPURLResponse *)rawResponse).statusCode;
        if (status < 200 || status >= 300) {
            if (error) {
                NSString *message = data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"";
                *error = [NSError errorWithDomain:@"PGOMCP"
                                             code:status
                                         userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"HTTP %ld %@", (long)status, message ?: @""]}];
            }
            return nil;
        }
    }
    return data;
}

- (NSDictionary *)parsePayload:(NSData *)data contentType:(NSString *)contentType error:(NSError **)error {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if ([contentType.lowercaseString containsString:@"text/event-stream"] ||
        [text hasPrefix:@"data:"] || [text hasPrefix:@"event:"]) {
        __block NSDictionary *last = nil;
        [text enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
            (void)stop;
            if (![line hasPrefix:@"data:"]) return;
            NSString *json = [[line substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (!json.length || [json isEqualToString:@"[DONE]"]) return;
            NSData *lineData = [json dataUsingEncoding:NSUTF8StringEncoding];
            id value = [NSJSONSerialization JSONObjectWithData:lineData options:0 error:nil];
            if ([value isKindOfClass:[NSDictionary class]]) last = value;
        }];
        return last;
    }
    id value = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

+ (NSString *)firstImageBase64InObject:(id)object {
    if ([object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dictionary = object;
        if ([dictionary[@"screenshot"] isKindOfClass:[NSString class]]) return dictionary[@"screenshot"];
        NSString *structured = [self firstImageBase64InObject:dictionary[@"structuredContent"]];
        if (structured.length) return structured;
        NSArray *content = dictionary[@"content"];
        for (id item in [content isKindOfClass:[NSArray class]] ? content : @[]) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSString *rawText = item[@"text"];
            if (![rawText isKindOfClass:[NSString class]] || !rawText.length) continue;
            NSData *data = [rawText dataUsingEncoding:NSUTF8StringEncoding];
            id embedded = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSString *found = [self firstImageBase64InObject:embedded];
            if (found.length) return found;
        }
        for (id item in [content isKindOfClass:[NSArray class]] ? content : @[]) {
            if ([item isKindOfClass:[NSDictionary class]] && [item[@"type"] isEqual:@"image"] &&
                [item[@"data"] isKindOfClass:[NSString class]]) return item[@"data"];
        }
        for (id value in dictionary.allValues) {
            if ([value isKindOfClass:[NSString class]]) continue;
            NSString *found = [self firstImageBase64InObject:value];
            if (found.length) return found;
        }
    } else if ([object isKindOfClass:[NSArray class]]) {
        for (id value in object) {
            NSString *found = [self firstImageBase64InObject:value];
            if (found.length) return found;
        }
    }
    return nil;
}

@end
