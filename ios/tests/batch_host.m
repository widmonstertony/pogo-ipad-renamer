#import <Foundation/Foundation.h>
#include <math.h>
#import "../daemon/PGOBatchEngine.h"

@interface FakeClient : NSObject
@property(nonatomic, strong) NSMutableArray<NSString *> *tools;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *calls;
@property(nonatomic, strong) NSDictionary *lastSwipe;
@property(nonatomic, strong) NSDictionary *lastTap;
@end
@implementation FakeClient
- (instancetype)init {
    self = [super init];
    if (self) {
        _tools = [NSMutableArray array];
        _calls = [NSMutableArray array];
    }
    return self;
}
- (NSDictionary *)callTool:(NSString *)name arguments:(NSDictionary *)arguments error:(NSError **)error {
    (void)error;
    [self.tools addObject:name];
    [self.calls addObject:@{@"name": name, @"arguments": arguments ?: @{}}];
    if ([name isEqualToString:@"swipe_screen"]) self.lastSwipe = arguments;
    if ([name isEqualToString:@"tap_screen"]) self.lastTap = arguments;
    return @{@"content": @[]};
}
@end

static BOOL HasTextMutation(FakeClient *client) {
    for (NSDictionary *call in client.calls) {
        NSString *name = call[@"name"];
        if ([name isEqualToString:@"input_text"] || [name isEqualToString:@"type_text"])
            return YES;
        if ([name isEqualToString:@"press_key"] &&
            ![call[@"arguments"][@"key"] isEqualToString:@"enter"])
            return YES;
    }
    return NO;
}

static NSDictionary *Line(NSString *text, double x, double y, double width, double height) {
    return @{@"text": text, @"x": @(x), @"y": @(y), @"width": @(width),
             @"height": @(height), @"confidence": @1};
}

static NSDictionary *HalfConfidenceLine(NSString *text, double x, double y,
                                        double width, double height) {
    NSMutableDictionary *line = [Line(text, x, y, width, height) mutableCopy];
    line[@"confidence"] = @.5;
    return line;
}

static NSArray *DetailLines(NSString *name, NSString *cp, NSString *hp) {
    return @[Line([@"CP " stringByAppendingString:cp], .40, .70, .20, .02),
             Line(name, .41, .49, .19, .02), Line(hp, .43, .41, .15, .02)];
}

static NSArray *Keyboard(NSString *value) {
    NSMutableArray *items = [@[
        @{@"text": @"完成", @"rect": @{@"x": @905, @"y": @943, @"width": @56, @"height": @40}},
        @{@"text": @"取消", @"rect": @{@"x": @959, @"y": @943, @"width": @65, @"height": @40}},
    ] mutableCopy];
    if (value) [items addObject:@{@"text": value,
        @"rect": @{@"x": @20, @"y": @946, @"width": @887, @"height": @34}}];
    return items;
}

static NSArray *RotatedStageKeyboard(NSString *value) {
    NSMutableArray *items = [@[
        @{@"text": @"完成", @"rect": @{@"x": @41, @"y": @907, @"width": @40, @"height": @54}},
        @{@"text": @"取消", @"rect": @{@"x": @41, @"y": @961, @"width": @40, @"height": @63}},
    ] mutableCopy];
    if (value) [items addObject:@{@"text": value,
        @"rect": @{@"x": @44, @"y": @20, @"width": @34, @"height": @887}}];
    return items;
}

static NSDictionary *Snapshot(NSString *screen, NSString *frame, NSString *name,
                              NSString *cp, NSString *hp, NSArray *elements,
                              NSDictionary *appraisal, NSArray *extraLines) {
    NSMutableArray *lines = [DetailLines(name, cp, hp) mutableCopy];
    [lines addObjectsFromArray:extraLines ?: @[]];
    NSDictionary *identity = @{@"name": name, @"hp": hp,
                               @"species": name, @"confidence": @1,
                               @"pencil_x": @.638, @"pencil_y": @.50};
    return @{@"screen": screen, @"frame": [frame dataUsingEncoding:NSUTF8StringEncoding],
             @"frontmost_bundle": @"com.nianticlabs.pokemongo",
             @"screen_info": @{@"locked": @NO, @"screen_on": @YES, @"width": @1366, @"height": @1024},
             @"observed_at": @([NSDate timeIntervalSinceReferenceDate]),
             @"ocr_lines": lines, @"detail_identity": identity,
             @"default_identity": identity, @"mcp_elements": elements ?: @[],
             @"field_is_species": @NO,
             @"appraisal": appraisal ?: @{}};
}

static NSDictionary *CustomSnapshot(NSString *screen, NSString *frame, NSString *name,
                                    NSArray *elements, NSArray *extraLines) {
    NSMutableDictionary *snapshot = [Snapshot(screen, frame, name, @"428", @"86/86 HP",
                                               elements, nil, extraLines) mutableCopy];
    snapshot[@"default_identity"] = @{};
    return snapshot;
}

static NSDictionary *LowConfidenceCustomSnapshot(NSString *screen, NSString *frame,
                                                 NSString *title, NSArray *elements,
                                                 NSArray *extraLines) {
    NSMutableDictionary *snapshot = [Snapshot(screen, frame, title, @"1495", @"178/178 HP",
                                               elements, nil, extraLines) mutableCopy];
    snapshot[@"detail_identity"] = @{@"name": title, @"confidence": @.3,
                                     @"pencil_x": @.738, @"pencil_y": @.50};
    snapshot[@"default_identity"] = @{};
    snapshot[@"navigation_details"] = @{@"weight": @"18.24kg", @"height": @"0.8m"};
    return snapshot;
}

static NSDictionary *LowConfidenceDefaultSnapshot(NSString *frame, NSString *species,
                                                   NSString *cp, NSString *hp) {
    NSMutableDictionary *snapshot = [Snapshot(@"DETAIL", frame, species, cp, hp,
                                               nil, nil, nil) mutableCopy];
    NSDictionary *candidate = @{@"name": species, @"species": species,
                                @"confidence": @.3,
                                @"pencil_x": @.638, @"pencil_y": @.50,
                                @"requires_consensus": @YES};
    snapshot[@"detail_identity"] = candidate;
    snapshot[@"default_identity"] = candidate;
    snapshot[@"navigation_details"] = @{};
    return snapshot;
}

static NSDictionary *BannerObscuredSnapshot(NSString *screen, NSString *frame,
                                            NSString *name, NSArray *elements) {
    NSMutableDictionary *snapshot = [Snapshot(screen, frame, name, @"", @"65/65 HP",
                                               elements, nil, nil) mutableCopy];
    snapshot[@"ocr_lines"] = @[Line(name, .41, .49, .19, .02),
                                Line(@"65/65 HP", .43, .41, .15, .02)];
    snapshot[@"navigation_details"] = @{@"weight": @"8.98kg", @"height": @"0.61m"};
    return snapshot;
}

static NSDictionary *HPOnlyBannerSnapshot(NSString *frame, NSString *name) {
    NSMutableDictionary *snapshot = [Snapshot(@"DETAIL", frame, name, @"", @"105/105H",
                                               nil, nil, nil) mutableCopy];
    snapshot[@"ocr_lines"] = @[Line(name, .41, .49, .19, .02),
                                Line(@"105/105H", .43, .41, .15, .02)];
    snapshot[@"navigation_details"] = @{};
    return snapshot;
}

static void Step(PGOBatchEngine *engine, FakeClient *client, NSMutableDictionary *state,
                 NSDictionary *snapshot) {
    [engine advanceWithSnapshot:snapshot client:(PGOMCPClient *)client
                       settings:@{@"unlimited": @YES} state:state];
    if (!engine.active) {
        fprintf(stderr, "halted at %s: %s\n", engine.phase.UTF8String,
                [state[@"detail"] description].UTF8String);
        exit(7);
    }
}

int main(void) {
    @autoreleasepool {
        PGOBatchEngine *engine = [[PGOBatchEngine alloc] init];
        FakeClient *client = [[FakeClient alloc] init];
        NSMutableDictionary *state = [NSMutableDictionary dictionary];
        [engine startWithState:state];
        for (int i = 0; i < 3; i++)
            Step(engine, client, state, Snapshot(@"DETAIL", [NSString stringWithFormat:@"d%d", i],
                @"泥泥鰍", @"428", @"86/86 HP", nil, nil, nil));
        if (![engine.phase isEqualToString:@"await_menu"]) return 1;
        // Acknowledged More taps are occasionally dropped by the game. Four
        // unchanged detail observations must trigger one bounded retry rather
        // than waiting through repeated watchdog cycles.
        NSInteger tapsBeforeMenuRetry = 0;
        for (NSString *tool in client.tools)
            tapsBeforeMenuRetry += [tool isEqualToString:@"tap_screen"];
        for (int i = 0; i < 4; i++)
            Step(engine, client, state, Snapshot(@"DETAIL", [NSString stringWithFormat:@"menu-drop%d", i],
                @"泥泥鰍", @"428", @"86/86 HP", nil, nil, nil));
        NSInteger tapsAfterMenuRetry = 0;
        for (NSString *tool in client.tools)
            tapsAfterMenuRetry += [tool isEqualToString:@"tap_screen"];
        if (![engine.phase isEqualToString:@"await_menu"] ||
            tapsAfterMenuRetry != tapsBeforeMenuRetry + 1) return 27;
        Step(engine, client, state, Snapshot(@"DETAIL_MENU", @"menu", @"泥泥鰍", @"428",
            @"86/86 HP", nil, nil, @[HalfConfidenceLine(@"調查寶可夢", .67, .27, .16, .02)]));
        Step(engine, client, state, Snapshot(@"APPRAISAL_DIALOG", @"trainer", @"泥泥鰍", @"428",
            @"86/86 HP", nil, nil, nil));
        NSDictionary *iv = @{@"attack": @15, @"defense": @10, @"stamina": @12, @"confidence": @.99};
        for (int i = 0; i < 3; i++)
            Step(engine, client, state, Snapshot(@"APPRAISAL", [NSString stringWithFormat:@"iv%d", i],
                @"泥泥鰍", @"428", @"86/86 HP", nil, iv, nil));
        Step(engine, client, state, Snapshot(@"DETAIL", @"back", @"泥泥鰍", @"428", @"86/86 HP", nil, nil, nil));
        Step(engine, client, state, Snapshot(@"RENAME_DIALOG", @"field0", @"泥泥鰍", @"428", @"86/86 HP", Keyboard(@"泥泥鰍"), nil, nil));
        for (NSString *value in @[@"泥泥鰍", @"泥泥", @"泥", @""]) {
            Step(engine, client, state, Snapshot(@"RENAME_DIALOG", [@"erase" stringByAppendingString:value],
                @"泥泥鰍", @"428", @"86/86 HP", Keyboard(value.length ? value : nil), nil, nil));
            if (value.length) Step(engine, client, state, Snapshot(@"RENAME_DIALOG", [@"erased" stringByAppendingString:value],
                @"泥泥鰍", @"428", @"86/86 HP", Keyboard(value.length > 1 ? [value substringToIndex:value.length - 1] : nil), nil, nil));
        }
        if (![engine.phase isEqualToString:@"input_target"]) return 2;
        Step(engine, client, state, Snapshot(@"RENAME_DIALOG", @"blank", @"泥泥鰍", @"428",
            @"86/86 HP", Keyboard(nil), nil, nil));
        NSString *target = @"泥泥鰍⓯❿⓬⁸²";
        NSArray *dialog = @[Line(@"設定暱稱", .43, .60, .15, .02),
                            HalfConfidenceLine(@"取消", .37, .31, .07, .03),
                            HalfConfidenceLine(@"OK", .58, .31, .06, .03)];
        for (int i = 0; i < 2; i++)
            Step(engine, client, state, Snapshot(@"RENAME_DIALOG", [NSString stringWithFormat:@"typed%d", i],
                @"泥泥鰍", @"428", @"86/86 HP", Keyboard(target), nil, dialog));
        // Acknowledged OK can be dropped. The post-commit observer must
        // still provide the native field and whole-dialog button lines.
        // No field, a changed value, or missing buttons cannot authorize a
        // retry. Only one additional OK is allowed; never retype the name.
        NSInteger callsBeforeCommitRetry = client.calls.count;
        Step(engine, client, state, Snapshot(@"RENAME_DIALOG", @"ok-no-value", @"泥泥鰍",
            @"428", @"86/86 HP", Keyboard(nil), nil, dialog));
        Step(engine, client, state, Snapshot(@"RENAME_DIALOG", @"ok-changed-value", @"泥泥鰍",
            @"428", @"86/86 HP", Keyboard(@"不同暱稱"), nil, dialog));
        Step(engine, client, state, Snapshot(@"RENAME_DIALOG", @"ok-no-buttons", @"泥泥鰍",
            @"428", @"86/86 HP", Keyboard(target), nil, nil));
        if (client.calls.count != callsBeforeCommitRetry) return 38;
        Step(engine, client, state, Snapshot(@"RENAME_DIALOG", @"ok-dropped-retry", @"泥泥鰍",
            @"428", @"86/86 HP", Keyboard(target), nil, dialog));
        if (client.calls.count != callsBeforeCommitRetry + 1 ||
            ![client.tools.lastObject isEqualToString:@"tap_screen"] ||
            ![engine.phase isEqualToString:@"await_committed_detail"]) return 39;
        for (int i = 0; i < 4; i++)
            Step(engine, client, state, Snapshot(@"RENAME_DIALOG",
                [NSString stringWithFormat:@"ok-no-third-tap%d", i], @"泥泥鰍", @"428",
                @"86/86 HP", Keyboard(target), nil, dialog));
        if (client.calls.count != callsBeforeCommitRetry + 1 ||
            ![state[@"edit_field"] isEqualToString:target] ||
            ![state[@"keyboard_visible"] boolValue]) return 40;
        // MCP OCR may omit the space before HP on a later frame.  This is
        // the same Pokémon, so the exact read-back must remain possible.
        NSMutableDictionary *saved = [Snapshot(@"DETAIL", @"saved", target, @"428",
            @"86/86HP", nil, nil, nil) mutableCopy];
        // Vision cannot reliably transcribe circled/superscript digits on the
        // detail title.  The exact Unicode value is checked from the edit
        // field after opening the pencil, not inferred from this OCR line.
        saved[@"ocr_lines"] = @[
            Line(@"CP 428", .40, .70, .20, .02),
            HalfConfidenceLine(@"泥泥鰍1⑤", .41, .49, .27, .02),
            Line(@"86/86HP", .43, .41, .15, .02),
        ];
        Step(engine, client, state, saved);
        Step(engine, client, state, Snapshot(@"RENAME_DIALOG", @"saved-field", target, @"428",
            @"86/86 HP", Keyboard(target), nil, dialog));
        Step(engine, client, state, Snapshot(@"DETAIL", @"final", target, @"428", @"86/86HP", nil, nil, nil));
        if ([state[@"progress"][@"renamed"] integerValue] != 1 ||
            ![engine.phase isEqualToString:@"swipe_next"]) return 3;
        Step(engine, client, state, Snapshot(@"DETAIL", @"before-swipe", target, @"428", @"86/86 HP", nil, nil, nil));
        for (int i = 0; i < 4; i++)
            Step(engine, client, state,
                 Snapshot(@"DETAIL", [NSString stringWithFormat:@"same-after-swipe%d", i],
                          @"泥泥鰍", @"428", @"86/86 HP", nil, nil, nil));
        Step(engine, client, state, Snapshot(@"DETAIL", @"next", @"水躍魚", @"611", @"108/108 HP", nil, nil, nil));
        if (![engine.phase isEqualToString:@"await_next"]) return 10;
        Step(engine, client, state, Snapshot(@"DETAIL", @"next-confirm", @"水躍魚", @"611", @"108/108 HP", nil, nil, nil));
        if (![engine.phase isEqualToString:@"verify_detail"]) return 4;
        if ([client.lastSwipe[@"fromX"] doubleValue] < 979.0 ||
            [client.lastSwipe[@"fromX"] doubleValue] > 984.0 ||
            [client.lastSwipe[@"toX"] doubleValue] < 979.0 ||
            [client.lastSwipe[@"toX"] doubleValue] > 984.0 ||
            [client.lastSwipe[@"fromY"] doubleValue] <= [client.lastSwipe[@"toY"] doubleValue])
            return 11;
        NSInteger inputs = 0, swipes = 0;
        for (NSString *tool in client.tools) {
            inputs += [tool isEqualToString:@"input_text"];
            swipes += [tool isEqualToString:@"swipe_screen"];
        }
        if (inputs != 1 || swipes != 2) return 5;

        // A lingering trainer overlay can show title/HP underneath it. It
        // cannot authorize the pencil, a swipe, or input during field recovery.
        PGOBatchEngine *overlayEngine = [[PGOBatchEngine alloc] init];
        FakeClient *overlayClient = [[FakeClient alloc] init];
        NSMutableDictionary *overlayState = [NSMutableDictionary dictionary];
        [overlayEngine startWithState:overlayState];
        for (int i = 0; i < 3; i++)
            Step(overlayEngine, overlayClient, overlayState,
                 CustomSnapshot(@"DETAIL", [NSString stringWithFormat:@"overlay-start%d", i], target, nil, nil));
        NSInteger callsBeforeOverlay = overlayClient.calls.count;
        Step(overlayEngine, overlayClient, overlayState,
             Snapshot(@"APPRAISAL", @"lingering-bars", target, @"428", @"86/86 HP", nil, nil, nil));
        if (![overlayEngine.phase isEqualToString:@"verify_detail"] ||
            overlayClient.calls.count != callsBeforeOverlay) return 35;
        Step(overlayEngine, overlayClient, overlayState,
             Snapshot(@"APPRAISAL_DIALOG", @"lingering-trainer", target, @"428", @"86/86 HP", nil, nil, nil));
        if (![overlayClient.tools.lastObject isEqualToString:@"tap_screen"] ||
            HasTextMutation(overlayClient) || [overlayState[@"progress"][@"current"] integerValue] != 0) return 36;

        // A location-error banner can hide CP while leaving a stable title,
        // HP, weight and height. Three such frames must open the untouched
        // native field instead of waiting forever or opening appraisal from
        // lossy OCR that omitted generated IV symbols.
        PGOBatchEngine *bannerEngine = [[PGOBatchEngine alloc] init];
        FakeClient *bannerClient = [[FakeClient alloc] init];
        NSMutableDictionary *bannerState = [NSMutableDictionary dictionary];
        [bannerEngine startWithState:bannerState];
        for (int i = 0; i < 3; i++)
            Step(bannerEngine, bannerClient, bannerState,
                 BannerObscuredSnapshot(@"DETAIL", [NSString stringWithFormat:@"banner%d", i],
                                        @"大顎蟻", nil));
        if (![bannerEngine.phase isEqualToString:@"await_custom_field"] ||
            ![bannerClient.tools.lastObject isEqualToString:@"tap_screen"])
            return 16;

        // The live location-error banner can hide CP while the Stage Manager
        // crop also omits measurements. Three exact species+HP frames must
        // enter native-field proof instead of looping every 12 reads. A
        // missing final P in the HP suffix is canonicalized, never guessed.
        PGOBatchEngine *hpOnlyEngine = [[PGOBatchEngine alloc] init];
        FakeClient *hpOnlyClient = [[FakeClient alloc] init];
        NSMutableDictionary *hpOnlyState = [NSMutableDictionary dictionary];
        [hpOnlyEngine startWithState:hpOnlyState];
        for (int i = 0; i < 3; i++)
            Step(hpOnlyEngine, hpOnlyClient, hpOnlyState,
                 HPOnlyBannerSnapshot([NSString stringWithFormat:@"hp-only%d", i], @"涼脊龍"));
        if (![hpOnlyEngine.phase isEqualToString:@"await_custom_field"] ||
            ![hpOnlyClient.tools.lastObject isEqualToString:@"tap_screen"])
            return 26;

        // A transient post-Cancel CP cannot overwrite the verified HP/species
        // baseline. CP then becomes visible with a different OCR digit count.
        for (int i = 0; i < 3; i++) {
            NSMutableDictionary *hpField = [Snapshot(@"RENAME_DIALOG",
                [NSString stringWithFormat:@"hp-field%d", i], @"涼脊龍", @"",
                @"105/105HP", Keyboard(@"涼脊龍"), nil, dialog) mutableCopy];
            hpField[@"field_is_species"] = @YES;
            Step(hpOnlyEngine, hpOnlyClient, hpOnlyState, hpField);
        }
        Step(hpOnlyEngine, hpOnlyClient, hpOnlyState,
             Snapshot(@"DETAIL", @"hp-cancel-cp3", @"涼脊龍", @"3", @"105/105 HP", nil, nil, nil));
        if (![[hpOnlyEngine checkpoint][@"subject"][@"cp"] isEqualToString:@""]) return 37;
        Step(hpOnlyEngine, hpOnlyClient, hpOnlyState,
             Snapshot(@"DETAIL_MENU", @"hp-menu", @"涼脊龍", @"31", @"105/105 HP", nil, nil,
                      @[HalfConfidenceLine(@"調查寶可夢", .67, .27, .16, .02)]));
        Step(hpOnlyEngine, hpOnlyClient, hpOnlyState,
             Snapshot(@"APPRAISAL_DIALOG", @"hp-trainer", @"涼脊龍", @"31", @"105/105 HP", nil, nil, nil));
        for (int i = 0; i < 3; i++)
            Step(hpOnlyEngine, hpOnlyClient, hpOnlyState,
                 Snapshot(@"APPRAISAL", [NSString stringWithFormat:@"hp-iv%d", i],
                          @"涼脊龍", @"31", @"105/105 HP", nil, iv, nil));
        NSInteger beforeWrongHP = hpOnlyClient.calls.count;
        Step(hpOnlyEngine, hpOnlyClient, hpOnlyState,
             Snapshot(@"DETAIL", @"hp-wrong-hp", @"涼脊龍", @"31", @"106/106 HP", nil, nil, nil));
        if (hpOnlyClient.calls.count != beforeWrongHP ||
            ![hpOnlyEngine.phase isEqualToString:@"await_detail_before_rename"]) return 38;
        for (int i = 0; i < 3; i++)
            Step(hpOnlyEngine, hpOnlyClient, hpOnlyState,
                 Snapshot(@"DETAIL", [NSString stringWithFormat:@"hp-real-cp31-%d", i],
                          @"涼脊龍", @"31", @"105/105 HP", nil, nil, nil));
        if (![hpOnlyEngine.phase isEqualToString:@"await_original_field"] || HasTextMutation(hpOnlyClient)) return 39;
        if (![[hpOnlyEngine checkpoint][@"subject"][@"cp"] isEqualToString:@"31"]) return 40;

        // Sideways Vision frequently gives an exact Traditional-Chinese
        // species title only 0.3 confidence.  Stable CP+HP plus three fresh
        // exact species-table candidates must advance to appraisal without
        // waiting for weight/height or weakening custom-name protection.
        PGOBatchEngine *lowDefaultEngine = [[PGOBatchEngine alloc] init];
        FakeClient *lowDefaultClient = [[FakeClient alloc] init];
        NSMutableDictionary *lowDefaultState = [NSMutableDictionary dictionary];
        [lowDefaultEngine startWithState:lowDefaultState];
        for (int i = 0; i < 3; i++)
            Step(lowDefaultEngine, lowDefaultClient, lowDefaultState,
                 LowConfidenceDefaultSnapshot([NSString stringWithFormat:@"lcd%d", i],
                                              @"夜巡靈", @"259", @"50/50 HP"));
        if (![lowDefaultEngine.phase isEqualToString:@"await_menu"] ||
            ![lowDefaultClient.tools.lastObject isEqualToString:@"tap_screen"])
            return 22;

        // A motionless page may return the exact same JPEG bytes for every
        // request. Fresh observed_at values, rather than changed pixels, must
        // satisfy the independent-frame consensus and prevent a permanent 1/3.
        PGOBatchEngine *staticEngine = [[PGOBatchEngine alloc] init];
        FakeClient *staticClient = [[FakeClient alloc] init];
        NSMutableDictionary *staticState = [NSMutableDictionary dictionary];
        [staticEngine startWithState:staticState];
        for (int i = 0; i < 3; i++)
            Step(staticEngine, staticClient, staticState,
                 CustomSnapshot(@"DETAIL", @"identical-jpeg", @"大顎蟻❺⓬❾⁵⁸", nil, nil));
        if (![staticEngine.phase isEqualToString:@"await_custom_field"] ||
            ![staticClient.tools.lastObject isEqualToString:@"tap_screen"])
            return 17;

        // A clearly generated existing nickname is read three times, then
        // canceled and swiped. No appraisal, backspace or input is permitted.
        PGOBatchEngine *skipEngine = [[PGOBatchEngine alloc] init];
        FakeClient *skipClient = [[FakeClient alloc] init];
        NSMutableDictionary *skipState = [NSMutableDictionary dictionary];
        [skipEngine startWithState:skipState];
        NSString *existing = @"泥泥鰍⓯❿⓬⁸²";
        for (int i = 0; i < 3; i++)
            Step(skipEngine, skipClient, skipState,
                 CustomSnapshot(@"DETAIL", [NSString stringWithFormat:@"cd%d", i], existing, nil, nil));
        if (![skipEngine.phase isEqualToString:@"await_custom_field"]) return 6;
        for (int i = 0; i < 3; i++)
            Step(skipEngine, skipClient, skipState,
                 CustomSnapshot(@"RENAME_DIALOG", [NSString stringWithFormat:@"cf%d", i],
                                existing, Keyboard(existing), dialog));
        if (![skipEngine.phase isEqualToString:@"await_custom_detail"]) return 7;
        Step(skipEngine, skipClient, skipState,
             CustomSnapshot(@"RENAME_DIALOG", @"custom-no-keyboard", existing, nil,
                            @[Line(@"取消", .37, .31, .07, .03)]));
        NSMutableDictionary *customBack = [CustomSnapshot(@"DETAIL", @"custom-back",
                                                           existing, nil, nil) mutableCopy];
        // Sideways OCR can turn the slash in a full-health row into 1. The
        // equal-sided repair must still prove the unchanged detail safely.
        customBack[@"ocr_lines"] = @[
            Line(@"CP 428", .40, .70, .20, .02),
            Line(existing, .41, .49, .24, .02),
            Line(@"86186HP", .43, .41, .15, .02),
        ];
        Step(skipEngine, skipClient, skipState, customBack);
        if ([skipState[@"progress"][@"skipped"] integerValue] != 1 ||
            ![skipEngine.phase isEqualToString:@"swipe_next"]) return 8;
        if (HasTextMutation(skipClient)) return 9;

        // Recreate a real JSON-decoded state after a daemon kill. The same
        // completed card must be rechecked, not counted or named twice.
        skipState[@"batch_checkpoint"] = [skipEngine checkpoint];
        NSData *encodedCheckpoint = [NSJSONSerialization dataWithJSONObject:skipState options:0 error:nil];
        NSMutableDictionary *restoredState = [NSJSONSerialization JSONObjectWithData:encodedCheckpoint
            options:NSJSONReadingMutableContainers error:nil];
        PGOBatchEngine *restoredEngine = [[PGOBatchEngine alloc] init];
        FakeClient *restoredClient = [[FakeClient alloc] init];
        if (![restoredEngine restoreCheckpoint:restoredState[@"batch_checkpoint"] state:restoredState] ||
            ![restoredEngine.phase isEqualToString:@"verify_detail"] ||
            [restoredState[@"progress"][@"current"] integerValue] != 1 ||
            [restoredState[@"continuous_current"] integerValue] != 0 ||
            [restoredState[@"worker_restarts"] integerValue] != 1) return 30;
        for (int i = 0; i < 3; i++)
            Step(restoredEngine, restoredClient, restoredState,
                 CustomSnapshot(@"DETAIL", [NSString stringWithFormat:@"restored-d%d", i], existing, nil, nil));
        for (int i = 0; i < 3; i++)
            Step(restoredEngine, restoredClient, restoredState,
                 CustomSnapshot(@"RENAME_DIALOG", [NSString stringWithFormat:@"restored-f%d", i],
                                existing, Keyboard(existing), dialog));
        Step(restoredEngine, restoredClient, restoredState,
             CustomSnapshot(@"DETAIL", @"restored-completed", existing, nil, nil));
        if ([restoredState[@"progress"][@"current"] integerValue] != 1 ||
            [restoredState[@"progress"][@"skipped"] integerValue] != 1 ||
            ![restoredEngine.phase isEqualToString:@"swipe_next"] ||
            HasTextMutation(restoredClient)) return 31;
        Step(restoredEngine, restoredClient, restoredState,
             CustomSnapshot(@"DETAIL", @"restored-swipe", existing, nil, nil));
        if (![restoredClient.tools.lastObject isEqualToString:@"swipe_screen"]) return 32;
        [restoredEngine stopWithState:restoredState];
        PGOBatchEngine *stoppedRestore = [[PGOBatchEngine alloc] init];
        if ([stoppedRestore restoreCheckpoint:[restoredEngine checkpoint] state:restoredState]) return 33;

        // A restart before a pending erase/input/OK never restores that phase.
        for (NSString *pending in @[@"erase_field", @"input_target", @"await_target_field", @"await_next"]) {
            PGOBatchEngine *pendingRestore = [[PGOBatchEngine alloc] init];
            if (![pendingRestore restoreCheckpoint:@{@"version": @1, @"active": @YES, @"phase": pending}
                                         state:restoredState] ||
                ![pendingRestore.phase isEqualToString:@"verify_detail"]) return 34;
        }

        // A plain-text custom nickname is also preserved when its exact edit
        // value is not a bundled species. Three independent field reads are
        // required before Cancel; the engine must never type or erase it.
        PGOBatchEngine *plainEngine = [[PGOBatchEngine alloc] init];
        FakeClient *plainClient = [[FakeClient alloc] init];
        NSMutableDictionary *plainState = [NSMutableDictionary dictionary];
        [plainEngine startWithState:plainState];
        NSString *plainCustom = @"完美泥泥鰍";
        for (int i = 0; i < 3; i++)
            Step(plainEngine, plainClient, plainState,
                 CustomSnapshot(@"DETAIL", [NSString stringWithFormat:@"pd%d", i], plainCustom, nil, nil));
        for (int i = 0; i < 3; i++)
            Step(plainEngine, plainClient, plainState,
                 CustomSnapshot(@"RENAME_DIALOG", [NSString stringWithFormat:@"pf%d", i],
                                plainCustom, Keyboard(plainCustom), dialog));
        Step(plainEngine, plainClient, plainState,
             CustomSnapshot(@"RENAME_DIALOG", @"plain-no-keyboard", plainCustom, nil,
                            @[Line(@"取消", .37, .31, .07, .03)]));
        NSMutableDictionary *plainBack = [CustomSnapshot(@"DETAIL", @"plain-back",
                                                         plainCustom, nil, nil) mutableCopy];
        // A low-confidence custom title can lack weight/height after Cancel.
        // CP+HP still prove the unchanged page because no navigation occurred.
        plainBack[@"detail_identity"] = @{@"name": plainCustom, @"confidence": @.3,
                                           @"pencil_x": @.738, @"pencil_y": @.50};
        plainBack[@"navigation_details"] = @{};
        Step(plainEngine, plainClient, plainState, plainBack);
        if ([plainState[@"progress"][@"skipped"] integerValue] != 1 ||
            ![plainEngine.phase isEqualToString:@"swipe_next"]) return 15;
        if (HasTextMutation(plainClient)) return 16;

        // If the untouched edit field is an exact bundled species, the
        // custom-name path must switch to bounded default-field recovery
        // without skipping, erasing, or typing anything.
        PGOBatchEngine *speciesGuard = [[PGOBatchEngine alloc] init];
        FakeClient *speciesClient = [[FakeClient alloc] init];
        NSMutableDictionary *speciesState = [NSMutableDictionary dictionary];
        [speciesGuard startWithState:speciesState];
        for (int i = 0; i < 3; i++)
            Step(speciesGuard, speciesClient, speciesState,
                 CustomSnapshot(@"DETAIL", [NSString stringWithFormat:@"sgd%d", i], @"泥泥鰍", nil, nil));
        NSMutableDictionary *speciesField = [CustomSnapshot(@"RENAME_DIALOG", @"sgf", @"泥泥鰍",
                                                            Keyboard(@"泥泥鰍"), nil) mutableCopy];
        speciesField[@"field_is_species"] = @YES;
        [speciesGuard advanceWithSnapshot:speciesField client:(PGOMCPClient *)speciesClient
                                  settings:@{@"unlimited": @YES} state:speciesState];
        if (!speciesGuard.active ||
            ![speciesGuard.phase isEqualToString:@"await_custom_field"] ||
            [speciesState[@"progress"][@"skipped"] integerValue] != 0)
            return 17;
        if (HasTextMutation(speciesClient)) return 18;

        // The detail OCR may blend extra badge glyphs into an existing
        // generated nickname. The exact, unchanged edit field is authoritative
        // for preservation; the low-confidence title must never authorize a rename.
        PGOBatchEngine *lowEngine = [[PGOBatchEngine alloc] init];
        FakeClient *lowClient = [[FakeClient alloc] init];
        NSMutableDictionary *lowState = [NSMutableDictionary dictionary];
        [lowEngine startWithState:lowState];
        NSString *lowTitle = @"/hiscas⑤1133";
        NSString *exactCustom = @"Whiscas⑤⓭⓯⁷³";
        NSArray *unstableOCR = @[lowTitle, @"Whiscas⑤11”、", @"/hiscas⑤1133"];
        for (int i = 0; i < 3; i++)
            Step(lowEngine, lowClient, lowState,
                 LowConfidenceCustomSnapshot(@"DETAIL", [NSString stringWithFormat:@"ld%d", i],
                                             unstableOCR[i], nil, nil));
        if (![lowEngine.phase isEqualToString:@"await_custom_field"]) return 12;
        for (int i = 0; i < 3; i++)
            Step(lowEngine, lowClient, lowState,
                 LowConfidenceCustomSnapshot(@"RENAME_DIALOG", [NSString stringWithFormat:@"lf%d", i],
                                             lowTitle, Keyboard(exactCustom), dialog));
        Step(lowEngine, lowClient, lowState,
             LowConfidenceCustomSnapshot(@"RENAME_DIALOG", @"low-no-keyboard", lowTitle, nil,
                                         @[Line(@"取消", .37, .31, .07, .03)]));
        Step(lowEngine, lowClient, lowState,
             LowConfidenceCustomSnapshot(@"DETAIL", @"low-back", @"Whiscas⑤", nil, nil));
        if ([lowState[@"progress"][@"skipped"] integerValue] != 1 ||
            ![lowEngine.phase isEqualToString:@"swipe_next"]) return 13;
        if (HasTextMutation(lowClient)) return 14;

        // A stale first frame after foregrounding must restart the read-only
        // baseline rather than aborting before any action is sent.
        PGOBatchEngine *startupEngine = [[PGOBatchEngine alloc] init];
        FakeClient *startupClient = [[FakeClient alloc] init];
        NSMutableDictionary *startupState = [NSMutableDictionary dictionary];
        [startupEngine startWithState:startupState];
        Step(startupEngine, startupClient, startupState,
             Snapshot(@"DETAIL", @"old", @"請假王", @"2683", @"181/181 HP", nil, nil, nil));
        for (int i = 0; i < 3; i++)
            Step(startupEngine, startupClient, startupState,
                 Snapshot(@"DETAIL", [NSString stringWithFormat:@"sun%d", i],
                          @"太陽岩", @"1725", @"150/150 HP", nil, nil, nil));
        if (![startupEngine.phase isEqualToString:@"await_menu"]) return 15;

        // If the daemon restarts while its generated nickname field is still
        // open, recover by reading it three times and canceling safely back to
        // detail. Never type, erase or submit during startup recovery.
        PGOBatchEngine *recoveryEngine = [[PGOBatchEngine alloc] init];
        FakeClient *recoveryClient = [[FakeClient alloc] init];
        NSMutableDictionary *recoveryState = [NSMutableDictionary dictionary];
        [recoveryEngine startWithState:recoveryState];
        NSString *interrupted = @"龍蝦小⓯⓯⓮⁹⁸";
        for (int i = 0; i < 3; i++)
            Step(recoveryEngine, recoveryClient, recoveryState,
                 Snapshot(@"RENAME_DIALOG", [NSString stringWithFormat:@"recover-field%d", i],
                          @"龍蝦小兵", @"91", @"46/46 HP", Keyboard(interrupted), nil, dialog));
        if (![recoveryEngine.phase isEqualToString:@"recover_interrupted_detail"]) return 19;
        Step(recoveryEngine, recoveryClient, recoveryState,
             Snapshot(@"RENAME_DIALOG", @"recover-dialog", @"龍蝦小兵", @"91",
                      @"46/46 HP", nil, nil,
                      @[HalfConfidenceLine(@"取消", .37, .31, .07, .03)]));
        Step(recoveryEngine, recoveryClient, recoveryState,
             Snapshot(@"DETAIL", @"recover-detail", @"龍蝦小兵", @"91",
                      @"46/46 HP", nil, nil, nil));
        if (![recoveryEngine.phase isEqualToString:@"verify_detail"]) return 20;
        if (HasTextMutation(recoveryClient)) return 21;

        // The current iPad7,2 Stage Manager session reports the native
        // keyboard controls in rotated window coordinates. A raw tap at the
        // visually correct fixed point can still be dropped by the remote
        // keyboard scene, so the semantic Enter event must be preferred.
        PGOBatchEngine *rotatedEngine = [[PGOBatchEngine alloc] init];
        FakeClient *rotatedClient = [[FakeClient alloc] init];
        NSMutableDictionary *rotatedState = [NSMutableDictionary dictionary];
        [rotatedEngine startWithState:rotatedState];
        for (int i = 0; i < 3; i++) {
            NSMutableDictionary *rotated = [Snapshot(@"RENAME_DIALOG",
                [NSString stringWithFormat:@"rotated-field%d", i], @"斯魔茶",
                @"637", @"71/71 HP", RotatedStageKeyboard(@"Poltch⓯⓭⓬⁸⁹⑳"),
                nil, dialog) mutableCopy];
            rotated[@"screen_info"] = @{@"locked": @NO, @"screen_on": @YES,
                                         @"width": @1024, @"height": @1366};
            Step(rotatedEngine, rotatedClient, rotatedState, rotated);
        }
        NSDictionary *lastCall = rotatedClient.calls.lastObject;
        if (![rotatedEngine.phase isEqualToString:@"recover_interrupted_detail"] ||
            ![lastCall[@"name"] isEqualToString:@"tap_screen"] ||
            HasTextMutation(rotatedClient))
            return 23;
        puts("full on-device batch transition passed");
        return 0;
    }
}
