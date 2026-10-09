#import "PGOBatchEngine.h"
#import "PGOFieldVerifier.h"
#import "PGONickname.h"
#import <CommonCrypto/CommonDigest.h>

@interface PGOBatchEngine ()
@property(nonatomic, copy, readwrite) NSString *phase;
@property(nonatomic, readwrite) BOOL active;
@property(nonatomic, strong) NSDictionary *subject;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *identitySamples;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *ivSamples;
@property(nonatomic, strong) NSMutableSet<NSString *> *frameDigests;
@property(nonatomic, copy) NSString *targetName;
@property(nonatomic, copy) NSString *expectedField;
@property(nonatomic, copy) NSString *customField;
@property(nonatomic) NSInteger readRetries;
@property(nonatomic) NSInteger fieldConfirmations;
@property(nonatomic) NSInteger currentIndex;
@property(nonatomic) NSInteger customPencilAttempts;
@property(nonatomic) NSInteger customCancelAttempts;
@property(nonatomic) NSInteger commitAttempts;
@property(nonatomic) NSInteger menuOpenAttempts;
@property(nonatomic) NSInteger fieldFocusAttempts;
@property(nonatomic) NSInteger keyboardCloseAttempts;
@property(nonatomic, strong) NSDictionary *nextCandidate;
@property(nonatomic, strong) NSMutableSet<NSString *> *nextCandidateFrames;
@property(nonatomic, copy) NSString *defaultCandidate;
@property(nonatomic, strong) NSMutableSet<NSString *> *defaultCandidateFrames;
@property(nonatomic) NSInteger navigationSwipeAttempts;
@property(nonatomic, strong) NSDictionary *completedSubject;
@property(nonatomic, copy) NSString *completedName;
- (void)recoverCycleAfterWatchdog:(NSString *)reason state:(NSMutableDictionary *)state;
@end

@implementation PGOBatchEngine

static void PGOAppendActivity(NSMutableDictionary *state, NSString *message) {
    NSMutableArray *items = [state[@"activity"] isKindOfClass:NSArray.class]
        ? [state[@"activity"] mutableCopy] : [NSMutableArray array];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"HH:mm:ss";
    [items addObject:[NSString stringWithFormat:@"[%@] %@", [formatter stringFromDate:[NSDate date]], message]];
    while (items.count > 30) [items removeObjectAtIndex:0];
    state[@"activity"] = items;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _phase = @"idle";
        _identitySamples = [NSMutableArray array];
        _ivSamples = [NSMutableArray array];
        _frameDigests = [NSMutableSet set];
        _nextCandidateFrames = [NSMutableSet set];
        _defaultCandidateFrames = [NSMutableSet set];
    }
    return self;
}

- (void)startWithState:(NSMutableDictionary *)state {
    self.active = YES;
    self.phase = @"verify_detail";
    self.subject = nil;
    self.targetName = nil;
    self.expectedField = nil;
    self.customField = nil;
    self.readRetries = 0;
    self.fieldConfirmations = 0;
    self.currentIndex = 0;
    self.completedSubject = nil;
    self.completedName = nil;
    state[@"continuous_current"] = @0;
    state[@"worker_restarts"] = @0;
    self.customPencilAttempts = 0;
    self.customCancelAttempts = 0;
    self.commitAttempts = 0;
    self.menuOpenAttempts = 0;
    self.fieldFocusAttempts = 0;
    self.keyboardCloseAttempts = 0;
    self.navigationSwipeAttempts = 0;
    self.nextCandidate = nil;
    self.defaultCandidate = nil;
    [self.nextCandidateFrames removeAllObjects];
    [self.defaultCandidateFrames removeAllObjects];
    [self.identitySamples removeAllObjects];
    [self.ivSamples removeAllObjects];
    [self.frameDigests removeAllObjects];
    state[@"progress"] = [@{@"current": @0, @"renamed": @0, @"skipped": @0, @"unreadable": @0} mutableCopy];
    state[@"status"] = @"running";
    state[@"phase"] = @"Verifying the current detail page";
    state[@"detail"] = @"The iPad worker will not reopen Pokémon GO or leave the current detail sequence.";
    state[@"write_ready"] = @YES;
    PGOAppendActivity(state, @"Batch armed; waiting for the current Pokémon GO detail page.");
}

- (NSDictionary *)checkpoint {
    // Never persist screenshots, AX trees, or permission to replay a write.
    return @{@"version": @1, @"active": @(self.active), @"phase": self.phase,
             @"subject": self.subject ?: @{}, @"target_name": self.targetName ?: @"",
             @"read_retries": @(self.readRetries), @"field_confirmations": @(self.fieldConfirmations),
             @"completed_subject": self.completedSubject ?: @{},
             @"completed_name": self.completedName ?: @""};
}

- (BOOL)restoreCheckpoint:(NSDictionary *)checkpoint state:(NSMutableDictionary *)state {
    if (![checkpoint isKindOfClass:NSDictionary.class] ||
        ![checkpoint[@"version"] isEqual:@1] || ![checkpoint[@"active"] boolValue] ||
        ![state[@"progress"] isKindOfClass:NSDictionary.class]) return NO;
    self.active = YES;
    state[@"progress"] = [state[@"progress"] mutableCopy];
    self.currentIndex = [state[@"progress"][@"current"] integerValue];
    self.completedSubject = [checkpoint[@"completed_subject"] isKindOfClass:NSDictionary.class]
        ? checkpoint[@"completed_subject"] : nil;
    self.completedName = [checkpoint[@"completed_name"] isKindOfClass:NSString.class]
        ? checkpoint[@"completed_name"] : nil;
    state[@"continuous_current"] = @0;
    state[@"worker_restarts"] = @([state[@"worker_restarts"] integerValue] + 1);
    [self recoverCycleAfterWatchdog:@"Worker restarted; preserved verified totals, discarded pending write permission"
                            state:state];
    return YES;
}

- (void)stopWithState:(NSMutableDictionary *)state {
    self.active = NO;
    self.phase = @"idle";
    state[@"status"] = @"stopped";
    state[@"phase"] = @"Stopped by user";
    state[@"write_ready"] = @NO;
    PGOAppendActivity(state, @"Stopped by user.");
}

- (void)halt:(NSString *)reason state:(NSMutableDictionary *)state {
    self.active = NO;
    self.phase = @"needs_attention";
    state[@"status"] = @"needs_attention";
    state[@"phase"] = @"Batch paused safely";
    state[@"detail"] = reason;
    state[@"write_ready"] = @NO;
    PGOAppendActivity(state, [@"Stopped safely: " stringByAppendingString:reason]);
}

- (void)suspendWithReason:(NSString *)reason state:(NSMutableDictionary *)state {
    [self recoverCycleAfterWatchdog:reason state:state];
}

- (void)recoverCycleAfterWatchdog:(NSString *)reason state:(NSMutableDictionary *)state {
    // A transient OCR/AX/touch miss must not become a permanent stopped job.
    // Return to the only universal safe checkpoint: inspect the foreground
    // screen without writing. If an edit dialog is open, verify_detail will
    // close and cancel it; if a write already committed, the generated name
    // is preserved and treated as an existing nickname.
    self.phase = @"verify_detail";
    self.subject = nil;
    self.targetName = nil;
    self.expectedField = nil;
    self.customField = nil;
    self.readRetries = 0;
    self.fieldConfirmations = 0;
    self.customPencilAttempts = 0;
    self.customCancelAttempts = 0;
    self.commitAttempts = 0;
    self.menuOpenAttempts = 0;
    self.fieldFocusAttempts = 0;
    self.keyboardCloseAttempts = 0;
    self.navigationSwipeAttempts = 0;
    self.nextCandidate = nil;
    self.defaultCandidate = nil;
    [self.nextCandidateFrames removeAllObjects];
    [self.defaultCandidateFrames removeAllObjects];
    [self.identitySamples removeAllObjects];
    [self.ivSamples removeAllObjects];
    [self.frameDigests removeAllObjects];
    state[@"status"] = @"running";
    state[@"phase"] = @"Watchdog recovery: re-establishing the current detail";
    state[@"detail"] = [NSString stringWithFormat:@"%@; retry budget exhausted, returning to a read-only checkpoint instead of stopping.", reason];
    state[@"write_ready"] = @YES;
    PGOAppendActivity(state, [@"Watchdog recovered without stopping: " stringByAppendingString:reason]);
}

- (BOOL)requiresPixelFrame {
    // Exact text fields come from the accessibility tree.  The first
    // read-only confirmations therefore do not need a multi-megabyte JPEG.
    // The final observation before every tap or keyboard write still carries
    // fresh pixels and passes writeTool's geometry/freshness guard.
    if ([self.phase isEqualToString:@"await_original_field"] ||
        [self.phase isEqualToString:@"await_erased"]) return self.readRetries >= 1;
    if ([self.phase isEqualToString:@"await_target_field"])
        return self.fieldConfirmations >= 1;
    if ([self.phase isEqualToString:@"await_custom_field"])
        return self.fieldConfirmations >= 2 || self.readRetries >= 3;
    if ([self.phase isEqualToString:@"recover_interrupted_field"])
        return self.fieldConfirmations >= 2;
    if ([self.phase isEqualToString:@"recover_default_field"])
        return self.fieldConfirmations >= 2;
    return YES;
}

- (BOOL)waitFor:(NSString *)reason state:(NSMutableDictionary *)state {
    self.readRetries++;
    if (self.readRetries > 12) {
        [self recoverCycleAfterWatchdog:reason state:state];
        return NO;
    }
    state[@"status"] = @"waiting_for_frame";
    state[@"phase"] = reason;
    state[@"detail"] = [NSString stringWithFormat:@"Read-only recheck %ld/12; no repeated tap or text input.",
                         (long)self.readRetries];
    if (self.readRetries == 1 || self.readRetries % 4 == 0)
        PGOAppendActivity(state, [NSString stringWithFormat:@"%@ (%ld/12)", reason, (long)self.readRetries]);
    return YES;
}

- (void)transition:(NSString *)phase message:(NSString *)message state:(NSMutableDictionary *)state {
    self.phase = phase;
    self.readRetries = 0;
    state[@"status"] = @"running";
    state[@"phase"] = message;
    state[@"detail"] = @"Waiting for the next independent screen observation.";
    PGOAppendActivity(state, message);
}

static NSString *PGOFrameDigest(NSData *frame) {
    if (!frame.length) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(frame.bytes, (CC_LONG)frame.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static NSString *PGOObservationKey(NSDictionary *snapshot) {
    // A perfectly static detail page can produce byte-for-byte identical JPEGs
    // on every independent MCP request.  Treating the image hash as freshness
    // proof made the three-frame verifier stay at 1/3 forever even though the
    // daemon was receiving new observations.  PGOObserve stamps every completed
    // request after OCR with a monotonic reference-date value; use that request
    // identity for consensus and retain the digest only for older/test callers.
    NSNumber *observedAt = [snapshot[@"observed_at"] isKindOfClass:NSNumber.class]
        ? snapshot[@"observed_at"] : nil;
    if (observedAt)
        return [NSString stringWithFormat:@"observation:%.9f", observedAt.doubleValue];
    NSString *digest = PGOFrameDigest(snapshot[@"frame"]);
    return digest.length ? [@"frame:" stringByAppendingString:digest] : nil;
}

static NSString *PGOCPFromOCR(NSArray<NSDictionary *> *lines) {
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"^(?:CP|cP)\\s*([0-9]{1,5})$"
                                                           options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSMutableSet<NSString *> *values = [NSMutableSet set];
    for (NSDictionary *line in lines) {
        NSString *text = line[@"text"];
        if (![text isKindOfClass:NSString.class]) continue;
        NSTextCheckingResult *match = [pattern firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
        if (!match || match.range.length != text.length) continue;
        [values addObject:[text substringWithRange:[match rangeAtIndex:1]]];
    }
    return values.count == 1 ? values.anyObject : nil;
}

static NSString *PGOHPFromOCR(NSArray<NSDictionary *> *lines) {
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,5}/[0-9]{1,5}H(?:P)?$"
                                                           options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSMutableSet<NSString *> *values = [NSMutableSet set];
    for (NSDictionary *line in lines) {
        NSString *text = line[@"text"];
        if (![text isKindOfClass:NSString.class]) continue;
        NSString *compact = [[[text stringByReplacingOccurrencesOfString:@" " withString:@""]
            stringByReplacingOccurrencesOfString:@"\u00a0" withString:@""] uppercaseString];
        if ([pattern numberOfMatchesInString:compact options:0
                                      range:NSMakeRange(0, compact.length)] == 1) {
            // Vision occasionally drops only the final P from a complete HP
            // row (for example 105/105 HP -> 105/105H). Canonicalize that
            // narrow, fully formatted case so independent frames still agree.
            [values addObject:[compact hasSuffix:@"HP"] ? compact
                                                        : [compact stringByAppendingString:@"P"]];
            continue;
        }
        // Sideways Vision occasionally turns the slash in a full-health row
        // into the digit 1 (for example 97/97 HP -> 97197HP).  Repair only
        // the unambiguous full-health form: odd length, a center separator,
        // and exactly equal non-zero digit strings on both sides.  Arbitrary
        // injured/unequal values remain unreadable rather than guessed.
        if (![compact hasSuffix:@"HP"] || compact.length < 5) continue;
        NSString *body = [compact substringToIndex:compact.length - 2];
        if (body.length % 2 == 0) continue;
        NSUInteger middle = body.length / 2;
        unichar separator = [body characterAtIndex:middle];
        if (separator != '1' && separator != 'I' && separator != 'L') continue;
        NSString *left = [body substringToIndex:middle];
        NSString *right = [body substringFromIndex:middle + 1];
        NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
        if (!left.length || ![left isEqualToString:right] ||
            [left rangeOfCharacterFromSet:nonDigits].location != NSNotFound ||
            ([left hasPrefix:@"0"] && left.length > 1) || left.integerValue <= 0) continue;
        [values addObject:[NSString stringWithFormat:@"%@/%@HP", left, right]];
    }
    return values.count == 1 ? values.anyObject : nil;
}

static NSDictionary *PGODetailFingerprint(NSDictionary *snapshot) {
    NSDictionary *identity = snapshot[@"detail_identity"];
    NSString *name = identity[@"name"], *hp = PGOHPFromOCR(snapshot[@"ocr_lines"]);
    NSString *cp = PGOCPFromOCR(snapshot[@"ocr_lines"]);
    if (!name.length || !hp.length) return nil;
    NSNumber *confidence = identity[@"confidence"] ?: @0;
    NSDictionary *defaultIdentity = snapshot[@"default_identity"];
    NSString *exactSpecies = [defaultIdentity[@"species"] isKindOfClass:NSString.class]
        ? defaultIdentity[@"species"] : nil;
    BOOL hasExactSpeciesCandidate = exactSpecies.length && [exactSpecies isEqualToString:name];
    NSDictionary *navigation = snapshot[@"navigation_details"];
    BOOL hasMeasures = [navigation[@"weight"] length] && [navigation[@"height"] length];
    // Pokémon GO can cover the CP row with its persistent location-error
    // banner. Some Stage Manager crops also omit weight and height, leaving
    // only an exact bundled species plus the complete HP row. Refusing those
    // frames made the watchdog repeat the same 12 reads forever. Three fresh
    // exact-species+HP observations may establish a read-only baseline; the
    // untouched native name field is still required before appraisal/write.
    BOOL hpOnlyExact = !cp.length && hasExactSpeciesCandidate;
    if (!cp.length && !hasMeasures && !hpOnlyExact) return nil;
    // Sideways Vision commonly assigns 0.3/0.5 confidence to an otherwise
    // exact Traditional-Chinese title.  Rejecting that title here made the
    // engine loop forever even after main.m had proved that the complete
    // title is in the bundled species table.  CP+HP are still mandatory and
    // verify_detail still requires three fresh, agreeing observations before
    // any tap.  Low-confidence custom/unlisted titles retain the stricter
    // weight+height requirement and can never gain rename permission here.
    if ([confidence doubleValue] < 0.98 && !hasMeasures &&
        !hasExactSpeciesCandidate) return nil;
    return @{@"name": name, @"hp": hp, @"cp": cp ?: @"",
             @"title_confidence": confidence,
             @"exact_species": @(hasExactSpeciesCandidate),
             @"hp_only_exact": @(hpOnlyExact),
             @"weight": navigation[@"weight"] ?: @"",
             @"height": navigation[@"height"] ?: @""};
}

static BOOL PGOSameIdentity(NSDictionary *a, NSDictionary *b) {
    if (!a || !b || ![a[@"hp"] isEqual:b[@"hp"]]) return NO;
    NSString *aCP = a[@"cp"], *bCP = b[@"cp"];
    if (aCP.length && bCP.length && ![aCP isEqual:bCP]) return NO;
    if (!aCP.length || !bCP.length) {
        // A CP-less comparison is authorized by exact stable measurements or
        // by two independently proved exact species+HP frames. The latter
        // remains read-only until the native edit field is checked.
        BOOL sameMeasures = [a[@"weight"] length] && [a[@"height"] length] &&
            [b[@"weight"] length] && [b[@"height"] length] &&
            [a[@"weight"] isEqual:b[@"weight"]] &&
            [a[@"height"] isEqual:b[@"height"]];
        BOOL sameExactHPOnly = ([a[@"hp_only_exact"] boolValue] ||
            [b[@"hp_only_exact"] boolValue]) &&
            [a[@"exact_species"] boolValue] && [b[@"exact_species"] boolValue] &&
            [a[@"name"] isEqual:b[@"name"]];
        if (!sameMeasures && !sameExactHPOnly) return NO;
    }
    // The same exact bundled species with the same CP and HP remains the same
    // detail even when sideways Vision reports only 0.3/0.5 title confidence.
    // Both frames must independently carry the species-table proof.
    if ([a[@"exact_species"] boolValue] && [b[@"exact_species"] boolValue] &&
        [a[@"name"] isEqual:b[@"name"]]) return YES;
    if ([a[@"title_confidence"] doubleValue] < 0.98 ||
        [b[@"title_confidence"] doubleValue] < 0.98)
        return [a[@"weight"] length] && [a[@"height"] length] &&
            [a[@"weight"] isEqual:b[@"weight"]] &&
            [a[@"height"] isEqual:b[@"height"]];
    return [a[@"name"] isEqual:b[@"name"]];
}

static BOOL PGOSameStableDetail(NSDictionary *a, NSDictionary *b) {
    if (!a || !b || ![a[@"hp"] isEqual:b[@"hp"]]) return NO;
    NSString *aCP = a[@"cp"], *bCP = b[@"cp"];
    if (aCP.length && bCP.length) return [aCP isEqual:bCP];
    BOOL sameMeasures = [a[@"weight"] length] && [a[@"height"] length] &&
        [b[@"weight"] length] && [b[@"height"] length] &&
        [a[@"weight"] isEqual:b[@"weight"]] &&
        [a[@"height"] isEqual:b[@"height"]];
    if (sameMeasures) return YES;
    return ([a[@"hp_only_exact"] boolValue] || [b[@"hp_only_exact"] boolValue]) &&
        [a[@"exact_species"] boolValue] && [b[@"exact_species"] boolValue] &&
        [a[@"name"] isEqual:b[@"name"]];
}

static BOOL PGOSameCPAndHP(NSDictionary *a, NSDictionary *b) {
    return PGOSameStableDetail(a, b);
}

static BOOL PGOSnapshotHasSameCPAndHP(NSDictionary *subject, NSDictionary *snapshot) {
    if ([subject[@"cp"] length]) {
        NSString *cp = PGOCPFromOCR(snapshot[@"ocr_lines"] ?: @[]);
        NSString *hp = PGOHPFromOCR(snapshot[@"ocr_lines"] ?: @[]);
        return cp.length && hp.length && [cp isEqualToString:subject[@"cp"]] &&
            [hp isEqualToString:subject[@"hp"]];
    }
    NSDictionary *current = PGODetailFingerprint(snapshot);
    if (PGOSameStableDetail(subject, current)) return YES;
    // After a verified rename the OCR title is expected to change and may no
    // longer be an exact species candidate. No navigation occurs on the
    // commit/read-back path, so a canonical HP match is sufficient only for a
    // subject whose exact species+HP baseline was independently established.
    if ([subject[@"hp_only_exact"] boolValue]) {
        NSString *hp = PGOHPFromOCR(snapshot[@"ocr_lines"] ?: @[]);
        return hp.length && [hp isEqualToString:subject[@"hp"]];
    }
    return NO;
}

static BOOL PGOScreenHasLine(NSDictionary *snapshot, NSArray<NSString *> *accepted) {
    for (NSDictionary *line in snapshot[@"ocr_lines"] ?: @[]) {
        NSString *text = line[@"text"];
        if ([accepted containsObject:text]) return YES;
    }
    return NO;
}

static NSString *PGORemoveLastCluster(NSString *value) {
    if (!value.length) return @"";
    __block NSRange last = NSMakeRange(NSNotFound, 0);
    [value enumerateSubstringsInRange:NSMakeRange(0, value.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
        (void)part; (void)enclosing; (void)stop; last = range;
    }];
    return last.location == NSNotFound ? @"" : [value substringToIndex:last.location];
}

static BOOL PGOHasGeneratedNicknameMarker(NSString *value) {
    if (!value.length) return NO;
    // These symbols are never part of the bundled default species names.
    // An unlisted regional/form title without one remains uncertain, not a
    // custom-name skip.
    NSCharacterSet *markers = [NSCharacterSet characterSetWithCharactersInString:
        @"⁰¹²³⁴⁵⁶⁷⁸⁹①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⓪❶❷❸❹❺❻❼❽❾❿⓫⓬⓭⓮⓯"];
    return [value rangeOfCharacterFromSet:markers].location != NSNotFound;
}

- (BOOL)writeTool:(NSString *)name
        arguments:(NSDictionary *)arguments
         snapshot:(NSDictionary *)snapshot
           client:(PGOMCPClient *)client
            state:(NSMutableDictionary *)state {
    NSDictionary *info = snapshot[@"screen_info"];
    NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - [snapshot[@"observed_at"] doubleValue];
    BOOL legacyLandscapeTouchSpace = [info[@"width"] integerValue] == 1366 &&
        [info[@"height"] integerValue] == 1024;
    BOOL fixedPortraitTouchSpace = [info[@"width"] integerValue] == 1024 &&
        [info[@"height"] integerValue] == 1366;
    if (![snapshot[@"frontmost_bundle"] isEqualToString:@"com.nianticlabs.pokemongo"] ||
        [info[@"locked"] boolValue] || ![info[@"screen_on"] boolValue] ||
        (!legacyLandscapeTouchSpace && !fixedPortraitTouchSpace) ||
        ![snapshot[@"frame"] isKindOfClass:NSData.class] || age < 0 || age > 20) {
        [self waitFor:@"Waiting for a fresh unlocked Pokémon GO frame and calibrated geometry" state:state];
        return NO;
    }
    NSError *error = nil;
    if (![client callTool:name arguments:arguments error:&error]) {
        [self waitFor:error.localizedDescription ?: @"MCP rejected the action; retrying from a verified frame" state:state];
        return NO;
    }
    PGOAppendActivity(state, [NSString stringWithFormat:@"Sent %@; next screen must verify the result.", name]);
    return YES;
}

static BOOL PGOFixedPortraitTouchSpace(NSDictionary *snapshot) {
    NSDictionary *info = snapshot[@"screen_info"];
    return [info[@"width"] integerValue] == 1024 && [info[@"height"] integerValue] == 1366;
}

static NSDictionary *PGOTouch(NSDictionary *snapshot, double xRatio, double yRatio) {
    if (PGOFixedPortraitTouchSpace(snapshot)) {
        // ios-mcp 1.2.5-axfix1 refreshes into a fixed 1024x1366 digitizer
        // coordinate space after SpringBoard reload.  The screenshot and
        // touch APIs then share coordinates directly: the sideways game crop
        // is (22,317)-(974,1050).
        return @{@"x": @(22.0 + 952.0 * (1.0 - yRatio)),
                 @"y": @(317.0 + 733.0 * xRatio)};
    }
    // Older sessions expose a 1366x1024 landscape API but normalize HID
    // against the same portrait digitizer.  Preserve its proven transform.
    return @{@"x": @(1366.0 * (0.951 - 0.930 * yRatio)),
             @"y": @(1024.0 * (0.232 + 0.536 * xRatio))};
}

static NSDictionary *PGOLegacyTouch(NSDictionary *snapshot, double x, double y) {
    if (PGOFixedPortraitTouchSpace(snapshot)) {
        return @{@"x": @(x * 1024.0 / 1366.0),
                 @"y": @(y * 1366.0 / 1024.0)};
    }
    return @{@"x": @(x), @"y": @(y)};
}

static NSDictionary *PGOCalibratedNamePencil(NSDictionary *snapshot) {
    // Live verification showed that the tiny pencil glyph can accept a touch
    // without opening the editor under Stage Manager. The name row itself is
    // the stable rename hit target. Its fixed-space point is (560,700).
    return PGOTouch(snapshot, 0.5225, 0.4349);
}

static NSDictionary *PGOCalibratedFieldFocus(NSDictionary *snapshot) {
    // Harmlessly focusing this point makes iOS publish the native field's
    // complete Unicode value (including circled digits and superscripts)
    // when the remote-keyboard AX scene starts inactive. No text is changed.
    return PGOTouch(snapshot, 0.3180, 0.3424);
}

static NSDictionary *PGOCalibratedMoreButton(NSDictionary *snapshot) {
    // Live fixed-space center (212,943). This replaces PGOLegacyTouch's
    // proportional scaling, which landed at (96,972) after the Stage Manager
    // window moved and was accepted by MCP without reaching the game.
    return PGOTouch(snapshot, 0.8540, 0.8004);
}

static NSDictionary *PGOCalibratedAppraisalDialogue(NSDictionary *snapshot) {
    // Live fixed-space center (196,680). The same reversible tap advances the
    // trainer dialogue to IV bars and closes the appraisal back to detail.
    return PGOTouch(snapshot, 0.4952, 0.8172);
}

static NSDictionary *PGOKeyboardDonePoint(NSDictionary *snapshot) {
    NSMutableArray<NSDictionary *> *matches = [NSMutableArray array];
    BOOL hasRotatedStageCommand = NO;
    for (NSDictionary *item in snapshot[@"mcp_elements"] ?: @[]) {
        NSString *text = item[@"text"];
        NSDictionary *rect = item[@"rect"];
        if ((!([text isEqualToString:@"完成"] || [text isEqualToString:@"Done"])) ||
            ![rect isKindOfClass:NSDictionary.class]) continue;
        double x = [rect[@"x"] doubleValue], y = [rect[@"y"] doubleValue];
        double width = [rect[@"width"] doubleValue], height = [rect[@"height"] doubleValue];
        // Only accept a keyboard command-bar control.  On the current fixed
        // portrait frame it is vertical at (41,907); older sessions expose
        // the same control on a horizontal bottom bar.
        BOOL rotated = x >= 35 && x <= 90 && y >= 880 && y <= 980 &&
                       width >= 20 && width <= 60 && height >= 20 && height <= 80;
        BOOL horizontal = y >= 900 && y <= 1320 && width >= 20 && width <= 90 &&
                          height >= 20 && height <= 70;
        if (rotated) hasRotatedStageCommand = YES;
        if (rotated || horizontal)
            [matches addObject:@{@"x": @(x + width / 2.0), @"y": @(y + height / 2.0)}];
    }
    if (hasRotatedStageCommand && PGOFixedPortraitTouchSpace(snapshot)) {
        // On iPadOS 17 Stage Manager the accessibility tree is expressed in
        // the app window's rotated coordinate system, while tap_screen uses
        // the fixed 1024x1366 screenshot/digitizer space.  The AX centre
        // (61,934) is therefore a label proof, not a usable touch point.  The
        // same command is visibly at (402,945) in that fixed space.  Express
        // the live-calibrated point through PGOTouch so the transform remains
        // explicit and testable instead of sending the misleading AX centre.
        return PGOTouch(snapshot, 0.85675, 0.60084);
    }
    return matches.count == 1 ? matches.firstObject : nil;
}

- (BOOL)tapX:(double)x y:(double)y snapshot:(NSDictionary *)snapshot
       client:(PGOMCPClient *)client state:(NSMutableDictionary *)state {
    NSDictionary *info = snapshot[@"screen_info"];
    double width = [info[@"width"] doubleValue], height = [info[@"height"] doubleValue];
    if (x < 0 || x > width || y < 0 || y > height) {
        [self waitFor:@"Rechecking calibrated touch geometry" state:state];
        return NO;
    }
    return [self writeTool:@"tap_screen" arguments:@{@"x": @(x), @"y": @(y)}
                 snapshot:snapshot client:client state:state];
}

- (BOOL)tapUprightX:(double)x y:(double)y snapshot:(NSDictionary *)snapshot
              client:(PGOMCPClient *)client state:(NSMutableDictionary *)state {
    NSDictionary *point = PGOTouch(snapshot, x, y);
    return [self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
             snapshot:snapshot client:client state:state];
}

- (BOOL)tapLegacyX:(double)x y:(double)y snapshot:(NSDictionary *)snapshot
             client:(PGOMCPClient *)client state:(NSMutableDictionary *)state {
    NSDictionary *point = PGOLegacyTouch(snapshot, x, y);
    return [self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
             snapshot:snapshot client:client state:state];
}

- (BOOL)tapKeyboardDoneWithSnapshot:(NSDictionary *)snapshot
                              client:(PGOMCPClient *)client
                               state:(NSMutableDictionary *)state {
    // Enter hides the keyboard but can leave an active IME composition behind,
    // making the dialog's visually present OK button ignore later taps.  This
    // helper is retained only for legacy recovery phases; use the calibrated
    // keyboard control and always verify the result on an independent frame.
    NSDictionary *point = PGOKeyboardDonePoint(snapshot);
    BOOL sent = point
        ? [self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
              snapshot:snapshot client:client state:state]
        : [self tapLegacyX:417 y:737 snapshot:snapshot client:client state:state];
    // The following independent frame must still prove that the keyboard
    // actually closed; a successful MCP response never authorizes OK alone.
    if (sent) self.keyboardCloseAttempts++;
    return sent;
}

static NSDictionary *PGOExactOCRPoint(NSDictionary *snapshot, NSString *label,
                                    double minX, double maxX, double minY, double maxY) {
    NSMutableArray *matches = [NSMutableArray array];
    for (NSDictionary *line in snapshot[@"ocr_lines"] ?: @[]) {
        // MCP Vision quantizes some exact Traditional Chinese menu labels and
        // dialog buttons to 0.5 even when their text and calibrated position
        // are correct.  Require the exact full label, bounded row and one
        // unique hit; 0.45 admits that observed 0.5 tier without accepting
        // weak 0.3 guesses.
        if (![line[@"text"] isEqualToString:label] || [line[@"confidence"] doubleValue] < 0.45) continue;
        double x = [line[@"x"] doubleValue] + [line[@"width"] doubleValue] / 2.0;
        double y = 1.0 - ([line[@"y"] doubleValue] + [line[@"height"] doubleValue] / 2.0);
        if (x >= minX && x <= maxX && y >= minY && y <= maxY)
            [matches addObject:PGOTouch(snapshot, x, y)];
    }
    return matches.count == 1 ? matches.firstObject : nil;
}

- (void)advanceWithSnapshot:(NSDictionary *)snapshot
                    client:(PGOMCPClient *)client
                  settings:(NSDictionary *)settings
                     state:(NSMutableDictionary *)state {
    if (!self.active || !snapshot) return;
    NSString *screen = snapshot[@"screen"];
    NSDictionary *fingerprint = PGODetailFingerprint(snapshot);
    state[@"identity_observed"] = fingerprint ?: @{};
    state[@"identity_expected"] = self.subject ?: @{};
    if (![state[@"pokemon"] length] && [self.subject[@"name"] length])
        state[@"pokemon"] = self.subject[@"name"];
    NSArray *elements = snapshot[@"mcp_elements"] ?: @[];
    NSString *field = [snapshot[@"exact_field"] isKindOfClass:NSString.class]
        ? snapshot[@"exact_field"] : [PGOFieldVerifier exactTextFromElements:elements];
    BOOL keyboard = snapshot[@"keyboard_visible"]
        ? [snapshot[@"keyboard_visible"] boolValue]
        : [PGOFieldVerifier keyboardVisibleInElements:elements];
    state[@"edit_field"] = field ?: NSNull.null;
    state[@"keyboard_visible"] = @(keyboard);
    BOOL visuallyProvenField = [snapshot[@"visual_field_dialog"] boolValue] &&
        [snapshot[@"visual_keyboard"] boolValue];
    NSSet<NSString *> *exactFieldPhases = [NSSet setWithArray:@[
        @"verify_detail", @"recover_interrupted_field", @"recover_default_field",
        @"await_custom_field", @"await_original_field", @"erase_field",
        @"await_erased", @"input_target", @"await_target_field",
        @"await_saved_field"]];
    NSSet<NSString *> *keyboardClosedPhases = [NSSet setWithArray:@[
        @"recover_interrupted_dialog", @"await_default_dialog",
        @"await_custom_dialog", @"await_keyboard_closed", @"await_saved_dialog"]];
    if (field != nil) self.fieldFocusAttempts = 0;
    if ([screen isEqualToString:@"RENAME_DIALOG"] && keyboard && field == nil &&
        visuallyProvenField && [exactFieldPhases containsObject:self.phase]) {
        if (self.fieldFocusAttempts < 2 && [snapshot[@"frame"] isKindOfClass:NSData.class]) {
            NSDictionary *focus = PGOCalibratedFieldFocus(snapshot);
            if ([self tapX:[focus[@"x"] doubleValue] y:[focus[@"y"] doubleValue]
                   snapshot:snapshot client:client state:state]) {
                self.fieldFocusAttempts++;
                [self transition:self.phase
                          message:@"Focusing the verified rename field for exact Unicode read-back"
                            state:state];
            }
            return;
        }
        if (self.fieldFocusAttempts < 2) {
            [self waitFor:@"Preparing a fresh frame to focus the exact rename field" state:state];
            return;
        }
    }
    if ([screen isEqualToString:@"RENAME_DIALOG"] && keyboard &&
        [keyboardClosedPhases containsObject:self.phase]) {
        if (self.keyboardCloseAttempts < 3 && self.readRetries >= 1) {
            if ([self tapKeyboardDoneWithSnapshot:snapshot client:client state:state])
                [self transition:self.phase
                          message:@"Retrying keyboard Done after the verified dialog stayed open"
                            state:state];
            return;
        }
        [self waitFor:@"Waiting for the verified rename keyboard to close" state:state];
        return;
    }
    // This is a freshness key, not an image-change key.  Static game pages are
    // expected to have identical pixels across independent verification reads.
    NSString *digest = PGOObservationKey(snapshot);

    BOOL appraisalOverlay = [screen isEqualToString:@"APPRAISAL"] ||
                            [screen isEqualToString:@"APPRAISAL_DIALOG"];
    if (appraisalOverlay && ![@[@"verify_detail", @"await_appraisal_dialog", @"sample_iv",
                               @"await_detail_before_rename"] containsObject:self.phase]) {
        [self recoverCycleAfterWatchdog:@"Unexpected appraisal overlay; no field or page action is permitted"
                                state:state];
        return;
    }

    if ([self.phase isEqualToString:@"verify_detail"]) {
        if ([screen isEqualToString:@"APPRAISAL"] ||
            [screen isEqualToString:@"APPRAISAL_DIALOG"]) {
            NSDictionary *point = PGOCalibratedAppraisalDialogue(snapshot);
            if ([self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
                   snapshot:snapshot client:client state:state])
                [self transition:@"verify_detail"
                          message:@"Closing an unexpected appraisal overlay for recovery"
                            state:state];
            return;
        }
        if ([screen isEqualToString:@"DETAIL_MENU"]) {
            NSDictionary *point = PGOCalibratedMoreButton(snapshot);
            if ([self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
                   snapshot:snapshot client:client state:state])
                [self transition:@"verify_detail"
                          message:@"Closing an unexpected detail menu for recovery"
                            state:state];
            return;
        }
        // A daemon/UI restart can leave the game in the edit field that the
        // previous run opened.  Waiting for DETAIL here used to spend twelve
        // full OCR passes and then stop.  Only recover fields that already
        // contain an unmistakably generated nickname; an arbitrary manual
        // edit is never touched.  Canceling after the exact read is safe both
        // before commit (the normal loop will redo the rename) and during
        // saved-name read-back (the committed nickname is preserved).
        if ([screen isEqualToString:@"RENAME_DIALOG"] && keyboard && field &&
            PGOHasGeneratedNicknameMarker(field)) {
            self.customField = field;
            self.fieldConfirmations = 1;
            [self transition:@"recover_interrupted_field"
                      message:@"Recovering an interrupted generated-nickname field"
                        state:state];
            state[@"detail"] = @"Exact generated nickname read 1/3; no text is changed.";
            return;
        }
        if ([screen isEqualToString:@"RENAME_DIALOG"] && keyboard && field &&
            [snapshot[@"field_is_species"] boolValue]) {
            self.customField = field;
            self.defaultCandidate = field;
            self.fieldConfirmations = 1;
            [self transition:@"recover_default_field"
                      message:@"Recovering an interrupted default-species field"
                        state:state];
            state[@"detail"] = @"Exact bundled species read 1/3; no text is changed.";
            return;
        }
        if ([screen isEqualToString:@"RENAME_DIALOG"] && keyboard && field) {
            // Any other field is still safe to recover: only read it until
            // stable, dismiss the keyboard, then Cancel. This covers manual
            // nicknames, localized defaults, and OCR/AX disagreement without
            // ever committing or erasing text.
            self.customField = field;
            self.fieldConfirmations = 1;
            [self transition:@"recover_interrupted_field"
                      message:@"Recovering an interrupted rename field without changing it"
                        state:state];
            state[@"detail"] = @"Exact field read 1/3; recovery will Cancel without submitting.";
            return;
        }
        if ([screen isEqualToString:@"RENAME_DIALOG"] && keyboard && !field) {
            // The direct AX value can disappear for an isolated MCP frame.
            // Exact visual Cancel is non-committing even while the keyboard
            // is open, so recovery never needs to finalize an unknown IME.
            NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
            if (cancel && [self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
                              snapshot:snapshot client:client state:state])
                [self transition:@"recover_interrupted_detail"
                          message:@"Canceling an unreadable interrupted field directly"
                            state:state];
            return;
        }
        if ([screen isEqualToString:@"RENAME_DIALOG"] && !keyboard) {
            [self transition:@"recover_interrupted_dialog"
                      message:@"Canceling an interrupted rename dialog without submitting"
                        state:state];
            return;
        }
        if (![screen isEqualToString:@"DETAIL"] || !fingerprint) {
            [self waitFor:@"Waiting for a stable detail identity (CP, exact measurements, or exact species plus HP)" state:state];
            return;
        }
        if (!self.subject) self.subject = fingerprint;
        if (!PGOSameCPAndHP(self.subject, fingerprint)) {
            // No write has happened in verify_detail. The MCP screenshot
            // stream can yield one stale frame immediately after the user
            // brings Pokémon GO forward. Adopt the newest candidate and
            // require three fresh, agreeing observations instead of treating
            // startup cache churn as an unauthorized swipe.
            self.subject = fingerprint;
            [self.identitySamples removeAllObjects];
            [self.frameDigests removeAllObjects];
            PGOAppendActivity(state, @"Detail changed during read-only startup; restarting the three-frame baseline.");
        }
        // CP and HP are the stable pager identity while title glyphs and
        // weight/height OCR can fluctuate between otherwise identical frames.
        // Prefer the current exact species proof when available so a stale
        // first title can never become the rename subject.
        if ([snapshot[@"default_identity"] count]) self.subject = fingerprint;
        if (![self.frameDigests containsObject:digest]) {
            [self.frameDigests addObject:digest];
            [self.identitySamples addObject:fingerprint];
            NSString *candidate = snapshot[@"default_identity"][@"species"];
            if (candidate.length) {
                if (self.defaultCandidate.length && ![self.defaultCandidate isEqualToString:candidate]) {
                    self.defaultCandidate = nil;
                    [self.defaultCandidateFrames removeAllObjects];
                }
                if (!self.defaultCandidate.length) self.defaultCandidate = candidate;
                [self.defaultCandidateFrames addObject:digest];
            }
        }
        state[@"pokemon"] = self.subject[@"name"];
        state[@"status"] = @"running";
        state[@"phase"] = [NSString stringWithFormat:@"Verifying Pokémon %ld/3", (long)self.identitySamples.count];
        state[@"detail"] = [NSString stringWithFormat:@"%@ · CP %@ · %@ · %ld independent frames",
                             self.subject[@"name"], self.subject[@"cp"], self.subject[@"hp"],
                             (long)self.identitySamples.count];
        if (self.identitySamples.count < 3) return;
        BOOL defaultConsensus = self.defaultCandidate.length &&
            self.defaultCandidateFrames.count >= 3 &&
            [snapshot[@"default_identity"][@"species"] isEqualToString:self.defaultCandidate];
        if (!defaultConsensus && self.defaultCandidateFrames.count > 0 &&
            self.identitySamples.count < 6) {
            state[@"phase"] = [NSString stringWithFormat:@"Confirming exact species %ld/3",
                                (long)self.defaultCandidateFrames.count];
            state[@"detail"] = @"Low MCP confidence requires three independent exact species frames; no tap is attempted.";
            return;
        }
        if (defaultConsensus && ![self.subject[@"cp"] length]) {
            // The banner-obscured title OCR drops circled/superscript IV
            // symbols and can look exactly like a default species.  Before
            // appraisal, read the untouched native field: generated/custom
            // names are preserved, while an exact bundled species continues
            // through the existing default-field path.
            NSDictionary *pencil = PGOCalibratedNamePencil(snapshot);
            self.fieldFocusAttempts = 0;
            self.keyboardCloseAttempts = 0;
            if ([self tapX:[pencil[@"x"] doubleValue] y:[pencil[@"y"] doubleValue]
                    snapshot:snapshot client:client state:state])
                self.customPencilAttempts = 1;
            if (self.customPencilAttempts == 1)
                [self transition:@"await_custom_field"
                          message:@"Reading the exact nickname because CP is hidden"
                            state:state];
            return;
        }
        if (!defaultConsensus) {
            // An unlisted title may be a regional form or a custom nickname.
            // Read the unchanged edit field before deciding whether it is a
            // clearly generated nickname; never rename it on this path.
            NSDictionary *title = snapshot[@"detail_identity"];
            if (([self.subject[@"title_confidence"] doubleValue] >= 0.98 &&
                 ![title[@"name"] isEqualToString:self.subject[@"name"]]) ||
                !title[@"pencil_x"] || !title[@"pencil_y"]) {
                [self waitFor:@"Rechecking an unlisted title before its read-only field" state:state];
                return;
            }
            // Title OCR is proof that the editable row exists, not a stable
            // control coordinate.  Status badges and low-confidence glyphs
            // can widen the title rectangle enough to move its derived right
            // edge off the pencil.  Use the same live-calibrated fixed pencil
            // anchor as the normal rename/read-back paths.
            NSDictionary *pencil = PGOCalibratedNamePencil(snapshot);
            self.fieldFocusAttempts = 0;
            self.keyboardCloseAttempts = 0;
            if ([self tapX:[pencil[@"x"] doubleValue] y:[pencil[@"y"] doubleValue]
                    snapshot:snapshot client:client state:state])
                self.customPencilAttempts = 1;
            if (self.customPencilAttempts == 1)
                [self transition:@"await_custom_field" message:@"Reading unchanged nickname to distinguish a custom name from an unlisted form" state:state];
            return;
        }
        self.subject = [fingerprint mutableCopy];
        [(NSMutableDictionary *)self.subject setValue:self.defaultCandidate forKey:@"name"];
        NSDictionary *more = PGOCalibratedMoreButton(snapshot);
        if ([self tapX:[more[@"x"] doubleValue] y:[more[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            self.menuOpenAttempts = 1;
        if (self.menuOpenAttempts == 1)
            [self transition:@"await_menu" message:@"Opening the appraisal menu" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"recover_interrupted_field"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard || !field) {
            [self waitFor:@"Waiting for the interrupted rename field" state:state];
            return;
        }
        if (![field isEqualToString:self.customField]) {
            self.customField = field;
            self.fieldConfirmations = 1;
            [self.frameDigests removeAllObjects];
            state[@"status"] = @"running";
            state[@"phase"] = @"Rename field changed during recovery; restarting exact read 1/3";
            state[@"detail"] = @"No text was entered or erased; Cancel remains the only pending action.";
            return;
        }
        self.fieldConfirmations++;
        state[@"status"] = @"running";
        state[@"phase"] = [NSString stringWithFormat:@"Recovering interrupted field %ld/3",
                            (long)self.fieldConfirmations];
        state[@"detail"] = @"Read-only exact-field verification; no characters are changed.";
        if (self.fieldConfirmations < 3) return;
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) { [self waitFor:@"Locating Cancel for interrupted-field recovery" state:state]; return; }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"recover_interrupted_detail"
                      message:@"Canceling the verified interrupted field directly"
                        state:state];
        return;
    }

    if ([self.phase isEqualToString:@"recover_default_field"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard || !field ||
            ![snapshot[@"field_is_species"] boolValue] ||
            ![field isEqualToString:self.defaultCandidate]) {
            [self waitFor:@"Waiting for the interrupted default-species field" state:state];
            return;
        }
        self.fieldConfirmations++;
        state[@"status"] = @"running";
        state[@"phase"] = [NSString stringWithFormat:@"Confirming exact default species %ld/3",
                            (long)self.fieldConfirmations];
        state[@"detail"] = @"Read-only exact-field verification; no characters are changed.";
        if (self.fieldConfirmations < 3) return;
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) { [self waitFor:@"Locating Cancel for verified default species" state:state]; return; }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"await_default_detail"
                      message:@"Canceling the verified default field directly"
                        state:state];
        return;
    }

    if ([self.phase isEqualToString:@"recover_interrupted_dialog"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || keyboard) {
            [self waitFor:@"Waiting for the interrupted rename dialog" state:state];
            return;
        }
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) {
            [self waitFor:@"Locating Cancel for interrupted-field recovery" state:state];
            return;
        }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"recover_interrupted_detail"
                      message:@"Returning safely to the same detail page"
                        state:state];
        return;
    }

    if ([self.phase isEqualToString:@"recover_interrupted_detail"]) {
        if (![screen isEqualToString:@"DETAIL"] || !fingerprint) {
            [self waitFor:@"Waiting for detail after interrupted-field recovery" state:state];
            return;
        }
        self.subject = nil;
        self.customField = nil;
        self.fieldConfirmations = 0;
        [self.identitySamples removeAllObjects];
        [self.ivSamples removeAllObjects];
        [self.frameDigests removeAllObjects];
        self.defaultCandidate = nil;
        [self.defaultCandidateFrames removeAllObjects];
        [self transition:@"verify_detail"
                  message:@"Restarting exact detail verification after safe recovery"
                    state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_custom_field"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard || !field) {
            if ([screen isEqualToString:@"DETAIL"] &&
                (PGOSameCPAndHP(self.subject, fingerprint) ||
                 PGOSnapshotHasSameCPAndHP(self.subject, snapshot)) &&
                self.customPencilAttempts < 2 && self.readRetries >= 3) {
                NSDictionary *title = snapshot[@"detail_identity"];
                NSDictionary *pencil = PGOCalibratedNamePencil(snapshot);
                self.fieldFocusAttempts = 0;
                self.keyboardCloseAttempts = 0;
                if (title[@"pencil_x"] && title[@"pencil_y"] &&
                    [self tapX:[pencil[@"x"] doubleValue] y:[pencil[@"y"] doubleValue]
                         snapshot:snapshot client:client state:state]) {
                    self.customPencilAttempts++;
                    [self transition:@"await_custom_field" message:@"Retrying the unchanged nickname field once" state:state];
                    return;
                }
            }
            [self waitFor:@"Waiting for the untouched nickname field" state:state]; return;
        }
        // The native edit field is exact; title OCR is intentionally lossy
        // (English spacing, status badges and Unicode IV symbols all differ).
        // This path is read-only, so preserve the stable exact field instead
        // of stopping on an OCR string comparison.
        if (!PGOHasGeneratedNicknameMarker(field) && [snapshot[@"field_is_species"] boolValue]) {
            if (self.customField && ![self.customField isEqualToString:field]) {
                self.customField = field;
                self.defaultCandidate = field;
                self.fieldConfirmations = 1;
                [self.frameDigests removeAllObjects];
                state[@"phase"] = @"Default field changed; restarting exact read 1/3";
                return;
            }
            self.customField = field;
            self.defaultCandidate = field;
            self.fieldConfirmations++;
            state[@"status"] = @"running";
            state[@"phase"] = [NSString stringWithFormat:@"Confirming exact default species %ld/3",
                                (long)self.fieldConfirmations];
            state[@"detail"] = @"The exact field matches a bundled species; no characters are changed.";
            if (self.fieldConfirmations < 3) return;
            NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
            if (!cancel) { [self waitFor:@"Locating Cancel for verified default species" state:state]; return; }
            if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
                   snapshot:snapshot client:client state:state])
                [self transition:@"await_default_detail"
                          message:@"Canceling the verified default field directly"
                            state:state];
            return;
        }
        if (self.customField && ![self.customField isEqualToString:field]) {
            self.customField = field;
            self.fieldConfirmations = 1;
            [self.frameDigests removeAllObjects];
            state[@"phase"] = @"Nickname field changed; restarting exact read 1/3";
            state[@"detail"] = @"Read-only stabilization; no characters were changed.";
            return;
        }
        self.customField = field;
        if (!digest.length || ![self.frameDigests containsObject:digest]) {
            if (digest.length) [self.frameDigests addObject:digest];
            self.fieldConfirmations++;
        }
        state[@"phase"] = [NSString stringWithFormat:@"Verifying existing nickname %ld/3", (long)self.fieldConfirmations];
        state[@"detail"] = @"The edit field is read-only; no characters will be changed.";
        if (self.fieldConfirmations < 3) return;
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) { [self waitFor:@"Locating Cancel without modifying the custom name" state:state]; return; }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state]) {
            self.customCancelAttempts = 1;
            [self transition:@"await_custom_detail"
                      message:@"Canceling the untouched nickname field directly"
                        state:state];
        }
        return;
    }

    if ([self.phase isEqualToString:@"await_default_dialog"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || keyboard) {
            [self waitFor:@"Waiting for verified default-species dialog" state:state];
            return;
        }
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) {
            [self waitFor:@"Locating Cancel after default-species verification" state:state];
            return;
        }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"await_default_detail"
                      message:@"Returning to the verified default-species detail"
                        state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_default_detail"]) {
        BOOL samePage = !self.subject || PGOSameCPAndHP(self.subject, fingerprint) ||
            PGOSnapshotHasSameCPAndHP(self.subject, snapshot);
        if (![screen isEqualToString:@"DETAIL"] || !fingerprint || !samePage) {
            [self waitFor:@"Waiting for verified default-species detail after Cancel" state:state];
            return;
        }
        // Preserve the three-frame baseline. A single post-Cancel CP read can
        // omit a digit as the location banner disappears, and measurements
        // may be absent once a confident CP/title crop becomes available.
        // The exact field was proved independently; no pager action occurred.
        self.subject = [(self.subject ?: fingerprint) mutableCopy];
        [(NSMutableDictionary *)self.subject setValue:self.defaultCandidate forKey:@"name"];
        if ([self tapLegacyX:128 y:729 snapshot:snapshot client:client state:state])
            [self transition:@"await_menu" message:@"Opening the appraisal menu" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_custom_dialog"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || keyboard) {
            [self waitFor:@"Waiting for untouched nickname dialog" state:state]; return;
        }
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) { [self waitFor:@"Locating Cancel without modifying the custom name" state:state]; return; }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state]) {
            self.customCancelAttempts = 1;
            [self transition:@"await_custom_detail" message:@"Verifying untouched custom-name detail" state:state];
        }
        return;
    }

    if ([self.phase isEqualToString:@"await_custom_detail"]) {
        // Cancel does not navigate to another Pokémon. Low-confidence custom
        // titles may omit the weight/height values required by the full
        // navigation fingerprint, so prove this unchanged page directly from
        // the independently read CP and HP rows.
        BOOL samePage = PGOSameCPAndHP(self.subject, fingerprint) ||
            PGOSnapshotHasSameCPAndHP(self.subject, snapshot);
        if (![screen isEqualToString:@"DETAIL"] || !samePage) {
            if ([screen isEqualToString:@"RENAME_DIALOG"] && !keyboard &&
                self.customCancelAttempts < 2 && self.readRetries >= 3) {
                NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
                if (cancel && [self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
                                snapshot:snapshot client:client state:state]) {
                    self.customCancelAttempts++;
                    [self transition:@"await_custom_detail" message:@"Retrying Cancel once after verifying the untouched dialog" state:state];
                    return;
                }
            }
            [self waitFor:@"Waiting for the same custom-name detail after Cancel" state:state]; return;
        }
        NSMutableDictionary *progress = state[@"progress"];
        BOOL alreadyCounted = self.completedName.length &&
            [self.customField isEqualToString:self.completedName] &&
            PGOSameStableDetail(self.completedSubject, self.subject);
        if (!alreadyCounted) {
            progress[@"current"] = @([progress[@"current"] integerValue] + 1);
            progress[@"skipped"] = @([progress[@"skipped"] integerValue] + 1);
            state[@"continuous_current"] = @([state[@"continuous_current"] integerValue] + 1);
            self.currentIndex++;
        }
        self.completedSubject = self.subject;
        self.completedName = self.customField;
        state[@"phase"] = [NSString stringWithFormat:@"Preserved existing nickname %ld: %@", (long)self.currentIndex, self.customField];
        PGOAppendActivity(state, state[@"phase"]);
        NSInteger limit = [settings[@"unlimited"] boolValue] ? 0 : [settings[@"batch_limit"] integerValue];
        if (limit > 0 && self.currentIndex >= limit) {
            self.active = NO; self.phase = @"complete";
            state[@"status"] = @"complete"; state[@"write_ready"] = @NO;
            state[@"detail"] = @"Configured batch limit reached after verified custom-name preservation.";
            return;
        }
        [self transition:@"swipe_next" message:@"Moving to next Pokémon after verified custom-name preservation" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_menu"]) {
        if (![screen isEqualToString:@"DETAIL_MENU"] ||
            !PGOScreenHasLine(snapshot, @[@"寶可夢鑑定", @"調查寶可夢", @"鑑定"])) {
            // Stage Manager can acknowledge the More-button tap while the
            // game drops it. After three fresh frames still prove a detail
            // page, retry this non-destructive button at most twice. Do not
            // require the identity signature here: a location banner can hide
            // CP before the first tap and reveal it afterward, even though the
            // page never changed. The same-subject guard before rename remains
            // the write-safety boundary.
            if ([screen isEqualToString:@"DETAIL"] &&
                self.menuOpenAttempts < 3 && self.readRetries >= 3) {
                NSDictionary *more = PGOCalibratedMoreButton(snapshot);
                if ([self tapX:[more[@"x"] doubleValue] y:[more[@"y"] doubleValue]
                       snapshot:snapshot client:client state:state]) {
                    self.menuOpenAttempts++;
                    [self transition:@"await_menu"
                              message:@"Retrying the appraisal menu after three unchanged detail frames"
                                state:state];
                    return;
                }
            }
            [self waitFor:@"Waiting for the verified appraisal menu" state:state]; return;
        }
        NSDictionary *point = PGOExactOCRPoint(snapshot, @"寶可夢鑑定", 0.55, 0.92, 0.58, 0.82);
        if (!point) point = PGOExactOCRPoint(snapshot, @"調查寶可夢", 0.55, 0.92, 0.58, 0.82);
        if (!point) { [self waitFor:@"Locating the exact appraisal row" state:state]; return; }
        if ([self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"await_appraisal_dialog" message:@"Opening appraisal" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_appraisal_dialog"]) {
        if ([screen isEqualToString:@"APPRAISAL"] && [snapshot[@"appraisal"] count]) {
            [self transition:@"sample_iv" message:@"Reading independent IV frames" state:state];
            return;
        }
        if (![screen isEqualToString:@"APPRAISAL_DIALOG"]) {
            [self waitFor:@"Waiting for trainer appraisal dialogue" state:state]; return;
        }
        NSDictionary *point = PGOCalibratedAppraisalDialogue(snapshot);
        if ([self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"sample_iv" message:@"Reading independent IV frames" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"sample_iv"]) {
        NSDictionary *iv = snapshot[@"appraisal"];
        if (![screen isEqualToString:@"APPRAISAL"] || ![iv count] ||
            [iv[@"confidence"] doubleValue] < 0.90) {
            [self waitFor:@"Waiting for clear appraisal bars" state:state]; return;
        }
        NSDictionary *triple = @{@"attack": iv[@"attack"], @"defense": iv[@"defense"],
                                  @"stamina": iv[@"stamina"]};
        if (self.ivSamples.count && ![self.ivSamples.firstObject isEqualToDictionary:triple]) {
            [self.ivSamples removeAllObjects];
            [self.frameDigests removeAllObjects];
            [self.ivSamples addObject:triple];
            if (digest.length) [self.frameDigests addObject:digest];
            state[@"status"] = @"running";
            state[@"phase"] = @"IV frame changed; restarting confirmation 1/3";
            state[@"detail"] = @"No rename has started; using three new agreeing frames.";
            return;
        }
        if (![self.frameDigests containsObject:digest]) {
            [self.frameDigests addObject:digest];
            [self.ivSamples addObject:triple];
        }
        state[@"phase"] = [NSString stringWithFormat:@"Verifying IV bars %ld/3", (long)self.ivSamples.count];
        state[@"status"] = @"running";
        state[@"detail"] = [NSString stringWithFormat:@"A/D/S=%@/%@/%@ · %.0f%% confidence · %ld independent frames",
                             iv[@"attack"], iv[@"defense"], iv[@"stamina"],
                             [iv[@"confidence"] doubleValue] * 100, (long)self.ivSamples.count];
        if (self.ivSamples.count < 3) return;
        NSError *error = nil;
        self.targetName = [PGONickname nicknameForSpecies:self.subject[@"name"]
                                                   attack:[iv[@"attack"] integerValue]
                                                  defense:[iv[@"defense"] integerValue]
                                                  stamina:[iv[@"stamina"] integerValue]
                                               legacyMove:NO error:&error];
        if (!self.targetName) {
            [self recoverCycleAfterWatchdog:error.localizedDescription ?: @"Nickname generation failed" state:state];
            return;
        }
        NSDictionary *point = PGOCalibratedAppraisalDialogue(snapshot);
        if ([self tapX:[point[@"x"] doubleValue] y:[point[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"await_detail_before_rename" message:@"Closing appraisal" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_detail_before_rename"]) {
        if (![screen isEqualToString:@"DETAIL"] ||
            !(PGOSameCPAndHP(self.subject, fingerprint) ||
              PGOSnapshotHasSameCPAndHP(self.subject, snapshot))) {
            [self waitFor:@"Re-verifying the same detail before rename" state:state];
            state[@"detail"] = [NSString stringWithFormat:@"Expected CP %@ / %@; observed CP %@ / %@. Read-only check %ld/12; no rename input.",
                self.subject[@"cp"] ?: @"hidden", self.subject[@"hp"] ?: @"unreadable",
                fingerprint[@"cp"] ?: @"hidden", fingerprint[@"hp"] ?: @"unreadable", (long)self.readRetries];
            return;
        }
        if (![self.subject[@"cp"] length] && [fingerprint[@"cp"] length]) {
            // Promote a newly visible CP only after three agreeing fresh
            // detail observations. This avoids both a single clipped digit
            // poisoning rename validation and an obsolete CP-less baseline
            // being mistaken for the next card after the saved name changes.
            if (!PGOSameStableDetail(self.nextCandidate, fingerprint)) {
                self.nextCandidate = fingerprint;
                [self.nextCandidateFrames removeAllObjects];
            }
            if (digest.length) [self.nextCandidateFrames addObject:digest];
            state[@"status"] = @"running";
            state[@"phase"] = [NSString stringWithFormat:@"Confirming newly visible CP %ld/3", (long)self.nextCandidateFrames.count];
            state[@"detail"] = [NSString stringWithFormat:@"%@ · CP %@ · %@; original name remains unchanged.",
                self.subject[@"name"], fingerprint[@"cp"], fingerprint[@"hp"]];
            if (self.nextCandidateFrames.count < 3) {
                if (++self.readRetries > 12)
                    [self recoverCycleAfterWatchdog:@"Newly visible CP did not reach three-frame consensus"
                                            state:state];
                return;
            }
            NSString *verifiedName = self.subject[@"name"];
            self.subject = [fingerprint mutableCopy];
            [(NSMutableDictionary *)self.subject setValue:verifiedName forKey:@"name"];
            self.nextCandidate = nil;
            [self.nextCandidateFrames removeAllObjects];
        }
        NSDictionary *identity = snapshot[@"default_identity"];
        BOOL persistedFieldProof = self.customField.length && self.defaultCandidate.length &&
            [self.customField isEqualToString:self.defaultCandidate] &&
            [self.defaultCandidate isEqualToString:self.subject[@"name"]];
        if (![identity[@"species"] isEqualToString:self.subject[@"name"]] &&
            !persistedFieldProof) {
            [self waitFor:@"Rechecking default title proof before rename" state:state]; return;
        }
        NSDictionary *pencil = PGOCalibratedNamePencil(snapshot);
        self.fieldFocusAttempts = 0;
        self.keyboardCloseAttempts = 0;
        if ([self tapX:[pencil[@"x"] doubleValue] y:[pencil[@"y"] doubleValue]
                  snapshot:snapshot client:client state:state])
            [self transition:@"await_original_field" message:@"Opening exact rename field" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_original_field"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard || !field) {
            [self waitFor:@"Waiting for the editable name value" state:state]; return;
        }
        if (![field isEqualToString:self.subject[@"name"]]) {
            self.customField = field;
            self.fieldConfirmations = 1;
            [self.frameDigests removeAllObjects];
            [self transition:@"await_custom_field"
                      message:@"Exact field is a custom nickname; preserving it instead of renaming"
                        state:state];
            return;
        }
        self.expectedField = field;
        [self transition:@"erase_field" message:@"Removing original name one character at a time" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"erase_field"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard ||
            ![field isEqualToString:self.expectedField]) {
            [self waitFor:@"Rechecking original field before backspace" state:state]; return;
        }
        self.expectedField = PGORemoveLastCluster(field);
        if ([self writeTool:@"press_key" arguments:@{@"key": @"backspace"}
                   snapshot:snapshot client:client state:state])
            [self transition:@"await_erased" message:@"Verifying the shortened field" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_erased"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard) {
            [self waitFor:@"Waiting for edit keyboard after backspace" state:state]; return;
        }
        if (self.expectedField.length) {
            if (!field) { [self waitFor:@"Waiting for exact field value" state:state]; return; }
            if (![field isEqualToString:self.expectedField]) {
                NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
                if (cancel && [self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
                                  snapshot:snapshot client:client state:state])
                    [self transition:@"recover_interrupted_detail"
                              message:@"Canceling after an unexpected backspace result"
                                state:state];
                return;
            }
            [self transition:@"erase_field" message:@"Continuing verified character removal" state:state];
            return;
        }
        if (field && field.length) {
            NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
            if (cancel && [self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
                              snapshot:snapshot client:client state:state])
                [self transition:@"recover_interrupted_detail"
                          message:@"Canceling because the field did not erase exactly"
                            state:state];
            return;
        }
        self.fieldConfirmations++;
        if (self.fieldConfirmations < 2) {
            state[@"phase"] = @"Confirming empty edit field twice"; return;
        }
        self.fieldConfirmations = 0;
        [self transition:@"input_target" message:@"Entering exact generated nickname" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"input_target"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard || field.length) {
            [self waitFor:@"Waiting for confirmed empty field" state:state]; return;
        }
        if ([self writeTool:@"input_text" arguments:@{@"text": self.targetName}
                   snapshot:snapshot client:client state:state])
            [self transition:@"await_target_field" message:@"Checking every Unicode character before OK" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_target_field"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard || !field) {
            [self waitFor:@"Waiting for exact typed field value" state:state]; return;
        }
        if (![field isEqualToString:self.targetName]) {
            NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
            if (cancel && [self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
                              snapshot:snapshot client:client state:state])
                [self transition:@"recover_interrupted_detail"
                          message:@"Canceling an inexact typed nickname; OK remains prohibited"
                            state:state];
            return;
        }
        self.fieldConfirmations++;
        if (self.fieldConfirmations < 2) { state[@"phase"] = @"Double-checking exact Unicode field"; return; }
        // Live Stage Manager verification showed that the dialog's exact OK
        // button commits the active IME composition and saves atomically.
        // Trying to hide the remote keyboard first leaves composition active:
        // OK stays visible but the game ignores it.  Therefore submit only
        // from the still-open, twice-exact native field.
        NSDictionary *ok = PGOExactOCRPoint(snapshot, @"OK", 0.30, 0.75, 0.40, 0.78);
        if (!ok) { [self waitFor:@"Locating exact OK while the verified field remains open" state:state]; return; }
        if ([self tapX:[ok[@"x"] doubleValue] y:[ok[@"y"] doubleValue]
               snapshot:snapshot client:client state:state]) {
            self.commitAttempts = 1;
            [self transition:@"await_committed_detail"
                      message:@"Submitting exact nickname with active IME composition"
                        state:state];
        }
        return;
    }

    if ([self.phase isEqualToString:@"await_keyboard_closed"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || keyboard ||
            !PGOScreenHasLine(snapshot, @[@"設定暱稱"]) ||
            !PGOScreenHasLine(snapshot, @[@"取消"])) {
            [self waitFor:@"Waiting for rename dialog with keyboard closed" state:state]; return;
        }
        NSDictionary *ok = PGOExactOCRPoint(snapshot, @"OK", 0.30, 0.75, 0.40, 0.78);
        if (!ok) { [self waitFor:@"Locating exact OK button without guessing" state:state]; return; }
        if ([self tapX:[ok[@"x"] doubleValue] y:[ok[@"y"] doubleValue]
               snapshot:snapshot client:client state:state]) {
            self.commitAttempts = 1;
            [self transition:@"await_committed_detail" message:@"Waiting for saved nickname on detail" state:state];
        }
        return;
    }

    if ([self.phase isEqualToString:@"await_committed_detail"]) {
        // No page-navigation gesture occurs between appraisal, rename and
        // saved-name read-back.  CP+HP are the stable identity proof here;
        // sideways Vision may fluctuate on weight/height and the title is
        // expected to change after OK.
        BOOL sameDetailBeforeSwipe = PGOSameCPAndHP(self.subject, fingerprint) ||
            PGOSnapshotHasSameCPAndHP(self.subject, snapshot);
        if (![screen isEqualToString:@"DETAIL"] || !sameDetailBeforeSwipe) {
            // ios-mcp can acknowledge a Stage Manager tap while the game
            // drops that single event. The target field was already read
            // back exactly twice. Retry only while the live native field is
            // still exactly the target; never retry after it changes.
            if ([screen isEqualToString:@"RENAME_DIALOG"] && keyboard &&
                [field isEqualToString:self.targetName] &&
                self.commitAttempts == 1 && self.readRetries >= 3 &&
                PGOScreenHasLine(snapshot, @[@"設定暱稱"]) &&
                PGOScreenHasLine(snapshot, @[@"取消"])) {
                NSDictionary *ok = PGOExactOCRPoint(snapshot, @"OK", 0.30, 0.75, 0.40, 0.78);
                if (ok && [self tapX:[ok[@"x"] doubleValue] y:[ok[@"y"] doubleValue]
                                  snapshot:snapshot client:client state:state]) {
                    self.commitAttempts = 2;
                    [self transition:@"await_committed_detail"
                              message:@"Retrying the already-verified OK once"
                                state:state];
                    return;
                }
            }
            [self waitFor:@"Waiting for the same Pokémon after OK" state:state]; return;
        }
        // CP+HP already prove that this is the same detail we committed. The
        // OCR title row can split the IV percent onto a second line (for
        // example "100"), which made the old candidate counter reject the
        // otherwise stable pencil forever. Use the same calibrated pencil
        // anchor that opened this exact field before the write; the field is
        // still read back exactly before any rename is counted.
        NSDictionary *pencil = PGOCalibratedNamePencil(snapshot);
        self.fieldFocusAttempts = 0;
        self.keyboardCloseAttempts = 0;
        if ([self tapX:[pencil[@"x"] doubleValue] y:[pencil[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"await_saved_field" message:@"Reading saved nickname character for character" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_saved_field"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || !keyboard || !field) {
            [self waitFor:@"Waiting for saved nickname field" state:state]; return;
        }
        if (![field isEqualToString:self.targetName]) {
            self.customField = field;
            NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
            if (cancel && [self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
                              snapshot:snapshot client:client state:state]) {
                self.customCancelAttempts = 1;
                [self transition:@"await_custom_detail"
                          message:@"Saved value differs; preserving the actual nickname and skipping safely"
                            state:state];
            }
            return;
        }
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) { [self waitFor:@"Locating Cancel after exact saved-name read-back" state:state]; return; }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"await_final_detail"
                      message:@"Closing exact saved-name read-back directly"
                        state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_saved_dialog"]) {
        if (![screen isEqualToString:@"RENAME_DIALOG"] || keyboard) {
            [self waitFor:@"Waiting for read-back dialog" state:state]; return;
        }
        NSDictionary *cancel = PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.40, 0.78);
        if (!cancel) { [self waitFor:@"Locating cancel after exact read-back" state:state]; return; }
        if ([self tapX:[cancel[@"x"] doubleValue] y:[cancel[@"y"] doubleValue]
               snapshot:snapshot client:client state:state])
            [self transition:@"await_final_detail" message:@"Finalizing verified rename" state:state];
        return;
    }

    if ([self.phase isEqualToString:@"await_final_detail"]) {
        if (![screen isEqualToString:@"DETAIL"] ||
            !PGOSnapshotHasSameCPAndHP(self.subject, snapshot)) {
            [self waitFor:@"Waiting for detail after read-back" state:state]; return;
        }
        NSMutableDictionary *progress = state[@"progress"];
        progress[@"current"] = @([progress[@"current"] integerValue] + 1);
        progress[@"renamed"] = @([progress[@"renamed"] integerValue] + 1);
        state[@"continuous_current"] = @([state[@"continuous_current"] integerValue] + 1);
        self.currentIndex++;
        self.completedSubject = self.subject;
        self.completedName = self.targetName;
        state[@"phase"] = [NSString stringWithFormat:@"Verified rename %ld: %@", (long)self.currentIndex, self.targetName];
        PGOAppendActivity(state, state[@"phase"]);
        NSInteger limit = [settings[@"unlimited"] boolValue] ? 0 : [settings[@"batch_limit"] integerValue];
        if (limit > 0 && self.currentIndex >= limit) {
            self.active = NO; self.phase = @"complete";
            state[@"status"] = @"complete"; state[@"write_ready"] = @NO;
            state[@"detail"] = @"Configured batch limit reached after exact saved-name verification.";
            return;
        }
        self.phase = @"swipe_next";
        return;
    }

    if ([self.phase isEqualToString:@"swipe_next"]) {
        if (![screen isEqualToString:@"DETAIL"] ||
            !PGOSnapshotHasSameCPAndHP(self.subject, snapshot)) {
            [self waitFor:@"Waiting for current detail before swipe" state:state]; return;
        }
        // Pokémon GO's next storage item is revealed by a visual right-to-left
        // gesture in the upper artwork.  In this sideways Stage Manager touch
        // space that is decreasing screen Y.  The former Y 358->666 gesture
        // walked backward, while X=1070 was below the safe artwork lane and
        // could rotate the model instead of paging.  Derive both endpoints
        // from the same calibrated transform used by every other game tap.
        NSDictionary *from = PGOTouch(snapshot, 0.78, 0.28);
        NSDictionary *to = PGOTouch(snapshot, 0.22, 0.28);
        NSDictionary *args = @{@"fromX": from[@"x"], @"fromY": from[@"y"],
                               @"toX": to[@"x"], @"toY": to[@"y"],
                               @"duration": @320, @"steps": @20};
        if ([self writeTool:@"swipe_screen" arguments:args snapshot:snapshot client:client state:state]) {
            self.navigationSwipeAttempts = 1;
            self.nextCandidate = nil;
            [self.nextCandidateFrames removeAllObjects];
            [self transition:@"await_next" message:@"Verifying the next Pokémon's identity" state:state];
        }
        return;
    }

    if ([self.phase isEqualToString:@"await_next"]) {
        BOOL stillSameDetail = [screen isEqualToString:@"DETAIL"] && fingerprint &&
            PGOSameIdentity(self.subject, fingerprint);
        if (stillSameDetail && self.navigationSwipeAttempts < 4 && self.readRetries >= 3) {
            // The MCP can accept a swipe that the game does not consume. Only
            // retry after four fresh observations still prove the exact same
            // identity; an incomplete or changed identity never authorizes a
            // second gesture, preventing accidental double-page skips.
            NSArray<NSNumber *> *safeLanes = @[@0.28, @0.25, @0.31, @0.34];
            double lane = [safeLanes[self.navigationSwipeAttempts] doubleValue];
            NSDictionary *from = PGOTouch(snapshot, 0.78, lane);
            NSDictionary *to = PGOTouch(snapshot, 0.22, lane);
            NSDictionary *retry = @{@"fromX": from[@"x"], @"fromY": from[@"y"],
                                    @"toX": to[@"x"], @"toY": to[@"y"],
                                    @"duration": @320, @"steps": @20};
            if ([self writeTool:@"swipe_screen" arguments:retry
                       snapshot:snapshot client:client state:state]) {
                self.navigationSwipeAttempts++;
                [self transition:@"await_next" message:@"Retrying the next-page swipe on another safe artwork lane after four unchanged identity frames" state:state];
            }
            return;
        }
        if (![screen isEqualToString:@"DETAIL"] || !fingerprint || PGOSameIdentity(self.subject, fingerprint)) {
            [self waitFor:@"Waiting for a different detail after one swipe" state:state]; return;
        }
        if (!PGOSameIdentity(self.nextCandidate, fingerprint)) {
            self.nextCandidate = fingerprint;
            [self.nextCandidateFrames removeAllObjects];
        }
        if (digest.length) [self.nextCandidateFrames addObject:digest];
        if (self.nextCandidateFrames.count < 2) {
            [self waitFor:@"Confirming the next detail in another fresh frame" state:state]; return;
        }
        self.subject = fingerprint;
        self.completedSubject = nil;
        self.completedName = nil;
        self.nextCandidate = nil;
        [self.nextCandidateFrames removeAllObjects];
        self.targetName = nil;
        self.expectedField = nil;
        self.customField = nil;
        self.navigationSwipeAttempts = 0;
        self.defaultCandidate = nil;
        self.fieldConfirmations = 0;
        [self.defaultCandidateFrames removeAllObjects];
        [self.identitySamples removeAllObjects];
        [self.ivSamples removeAllObjects];
        [self.frameDigests removeAllObjects];
        [self transition:@"verify_detail" message:@"Verifying next detail independently" state:state];
        return;
    }

    [self recoverCycleAfterWatchdog:@"Unknown on-device batch phase" state:state];
}

@end
