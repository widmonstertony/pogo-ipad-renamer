#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <signal.h>
#import <unistd.h>
#import <spawn.h>
#import <sys/wait.h>
#import <errno.h>
#import "PGOMCPClient.h"
#import "PGONickname.h"
#import "PGODetailIdentity.h"
#import "PGOIVDecoder.h"
#import "PGOBatchEngine.h"
#import "PGOFieldVerifier.h"
#import "PGOStateStore.h"
#import "PGOVisionReader.h"
#import "PGOScreenPolicy.h"

static volatile sig_atomic_t PGOShouldExit = 0;
extern char **environ;
static BOOL PGOEnsureMemoryBudget(void) {
    char *arguments[] = {"/var/jb/usr/libexec/pogo-memory-budget", NULL};
    pid_t child = 0;
    int result = posix_spawn(&child, arguments[0], NULL, NULL, arguments, environ);
    if (result != 0) return NO;
    int status = 0;
    pid_t waited;
    do { waited = waitpid(child, &status, 0); } while (waited < 0 && errno == EINTR);
    return waited == child && WIFEXITED(status) && WEXITSTATUS(status) == 0;
}
static void PGOHandleSignal(int signalNumber) {
    (void)signalNumber;
    PGOShouldExit = 1;
}

static NSString *PGOISODate(void) {
    static NSISO8601DateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ formatter = [[NSISO8601DateFormatter alloc] init]; });
    return [formatter stringFromDate:[NSDate date]];
}

static NSString *PGOJSONString(id object) {
    if (!object) return @"";
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : [object description];
}

static NSString *PGOConfiguredMCPURL(NSDictionary *settings) {
    NSString *candidate = settings[@"mcp_url"];
    return [candidate isKindOfClass:[NSString class]] && candidate.length
        ? candidate : @"http://127.0.0.1:8090/mcp";
}

static NSArray<NSString *> *PGOTextLines(NSArray<NSDictionary *> *observations) {
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (NSDictionary *observation in observations) {
        NSString *text = observation[@"text"];
        if (text.length) [result addObject:text];
    }
    return result;
}

// The MCP OCR service runs Vision in its own process. Its screenshot is the
// 1024x1366 sideways view of the 1366x1024 Stage Manager desktop. Convert
// its text rectangles into the normalized, bottom-left-origin game viewport
// expected by the existing read-only identity checks. This path never loads
// screenshot pixels into the memory-limited launch daemon.
static NSArray<NSDictionary *> *PGONormalizedTextEntries(NSArray *entries,
                                                         NSInteger rawWidth,
                                                         NSInteger rawHeight) {
    if (rawWidth != 1024 || rawHeight != 1366 || ![entries isKindOfClass:NSArray.class])
        return nil;
    NSMutableArray<NSDictionary *> *lines = [NSMutableArray array];
    for (NSDictionary *entry in entries) {
        if (![entry isKindOfClass:NSDictionary.class] ||
            ![entry[@"text"] isKindOfClass:NSString.class] ||
            ![entry[@"rect"] isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *rect = entry[@"rect"];
        double rawX = [rect[@"x"] doubleValue], rawY = [rect[@"y"] doubleValue];
        double rawW = [rect[@"width"] doubleValue], rawH = [rect[@"height"] doubleValue];
        double x = (rawY - 317.0) / 733.0;
        double y = (rawX - 22.0) / 952.0;
        double width = rawH / 733.0, height = rawW / 952.0;
        if (rawW <= 0 || rawH <= 0 || x < 0 || y < 0 ||
            x + width > 1 || y + height > 1) continue;
        [lines addObject:@{@"text": entry[@"text"],
                           @"confidence": entry[@"confidence"] ?: @0,
                           @"x": @(x), @"y": @(y),
                           @"width": @(width), @"height": @(height)}];
    }
    return lines;
}

static NSArray<NSDictionary *> *PGONormalizedMCPText(NSDictionary *result) {
    NSDictionary *payload = [result[@"structuredContent"] isKindOfClass:NSDictionary.class]
        ? result[@"structuredContent"] : nil;
    NSDictionary *screen = [payload[@"screen"] isKindOfClass:NSDictionary.class]
        ? payload[@"screen"] : nil;
    return PGONormalizedTextEntries(payload[@"texts"],
                                    [screen[@"width"] integerValue],
                                    [screen[@"height"] integerValue]);
}

static NSArray<NSDictionary *> *PGORawMCPText(NSDictionary *result) {
    NSDictionary *payload = [result[@"structuredContent"] isKindOfClass:NSDictionary.class]
        ? result[@"structuredContent"] : nil;
    NSArray *texts = [payload[@"texts"] isKindOfClass:NSArray.class] ? payload[@"texts"] : nil;
    return texts;
}

static BOOL PGORawHasExactText(NSArray<NSDictionary *> *entries,
                               NSString *expected,
                               double minX, double maxX,
                               double minY, double maxY) {
    NSInteger matches = 0;
    for (NSDictionary *entry in entries ?: @[]) {
        if (![entry[@"text"] isEqualToString:expected] ||
            [entry[@"confidence"] doubleValue] < 0.80 ||
            ![entry[@"rect"] isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *rect = entry[@"rect"];
        double x = [rect[@"x"] doubleValue] + [rect[@"width"] doubleValue] / 2.0;
        double y = [rect[@"y"] doubleValue] + [rect[@"height"] doubleValue] / 2.0;
        if (x >= minX && x <= maxX && y >= minY && y <= maxY) matches++;
    }
    return matches == 1;
}

static NSDictionary *PGOUniqueCPObservation(NSArray<NSDictionary *> *lines) {
    static NSRegularExpression *pattern;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"^CP\\s*([0-9]{1,5})$"
                                                            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSMutableDictionary<NSString *, NSDictionary *> *matches = [NSMutableDictionary dictionary];
    for (NSDictionary *line in lines ?: @[]) {
        NSString *text = line[@"text"];
        if (![text isKindOfClass:NSString.class]) continue;
        NSTextCheckingResult *match = [pattern firstMatchInString:text options:0
                                                            range:NSMakeRange(0, text.length)];
        if (!match || match.range.length != text.length) continue;
        NSString *value = [text substringWithRange:[match rangeAtIndex:1]];
        matches[value] = line;
    }
    if (matches.count != 1) return nil;
    NSString *value = matches.allKeys.firstObject;
    return @{@"value": value, @"line": matches[value]};
}

static NSMutableDictionary *PGOBaseState(PGOStateStore *store) {
    return [@{
        @"version": @1,
        @"status": @"idle",
        @"phase": @"On-device worker is ready",
        @"detail": @"",
        @"screen": @"UNKNOWN",
        @"pokemon": @"",
        @"species_candidate": @"",
        @"updated_at": PGOISODate(),
        @"mcp_reachable": @NO,
        @"mcp_version": @"",
        @"write_ready": @NO,
        @"preview_path": store.previewPath,
        @"ocr_lines": @[],
        @"activity": @[],
        @"progress": [@{@"current": @0, @"renamed": @0, @"skipped": @0, @"unreadable": @0} mutableCopy],
    } mutableCopy];
}

static NSDictionary *PGOHealth(PGOMCPClient *client, NSMutableDictionary *state) {
    NSError *error = nil;
    NSDictionary *health = [client health:&error];
    state[@"updated_at"] = PGOISODate();
    if (!health) {
        state[@"mcp_reachable"] = @NO;
        state[@"mcp_version"] = @"";
        state[@"detail"] = error.localizedDescription ?: @"Local MCP is unavailable";
        return nil;
    }
    state[@"mcp_reachable"] = @YES;
    NSString *server = [health[@"server"] isKindOfClass:[NSString class]] ? health[@"server"] : @"iOS MCP";
    NSString *version = [health[@"version"] isKindOfClass:[NSString class]] ? health[@"version"] : @"";
    state[@"mcp_version"] = version.length ? [NSString stringWithFormat:@"%@ %@", server, version] : server;
    return health;
}

static NSDictionary *PGOObserve(PGOMCPClient *client,
                                PGOStateStore *store,
                                PGOVisionReader *vision,
                                NSSet<NSString *> *species,
                                NSMutableDictionary *state,
                                BOOL needsPixels,
                                BOOL preferDetailRegion,
                                BOOL needsFieldElements,
                                BOOL verifyOverlayCleared,
                                BOOL decodeAppraisal,
                                BOOL preferAXFieldOnly,
                                BOOL suppressWholeOCR) {
    NSError *error = nil;
    NSDictionary *screenInfoResult = [client callTool:@"get_screen_info" arguments:@{} error:&error];
    NSDictionary *screenInfo = [screenInfoResult[@"structuredContent"] isKindOfClass:[NSDictionary class]]
        ? screenInfoResult[@"structuredContent"] : nil;
    if (!screenInfo || ![screenInfo[@"locked"] isKindOfClass:[NSNumber class]] ||
        ![screenInfo[@"screen_on"] isKindOfClass:[NSNumber class]]) {
        state[@"status"] = @"waiting_for_mcp";
        state[@"phase"] = @"Waiting for verified iPad screen state";
        state[@"detail"] = error.localizedDescription ?: @"MCP did not provide reliable lock and display state";
        state[@"updated_at"] = PGOISODate();
        [client resetSession];
        return nil;
    }
    if ([screenInfo[@"locked"] boolValue] || ![screenInfo[@"screen_on"] boolValue]) {
        state[@"status"] = @"needs_attention";
        state[@"phase"] = @"Unlock the iPad to continue";
        state[@"detail"] = @"The local MCP blocks game interactions while the screen is locked or off.";
        state[@"screen"] = @"LOCKED";
        state[@"updated_at"] = PGOISODate();
        return nil;
    }
    NSDictionary *result = [client callTool:@"describe_screen"
                                  arguments:@{@"include_screenshot": @NO,
                                              @"include_ocr": @NO,
                                              @"clickable_only": @NO}
                                      error:&error];
    if (!result) {
        state[@"status"] = @"waiting_for_mcp";
        state[@"phase"] = @"Waiting for a fresh local MCP screen";
        state[@"detail"] = error.localizedDescription ?: @"describe_screen failed";
        state[@"updated_at"] = PGOISODate();
        [client resetSession];
        return nil;
    }
    NSDictionary *screenDescription = [result[@"structuredContent"] isKindOfClass:[NSDictionary class]]
        ? result[@"structuredContent"] : nil;
    NSDictionary *frontmost = [screenDescription[@"frontmost"] isKindOfClass:[NSDictionary class]]
        ? screenDescription[@"frontmost"] : nil;
    NSArray<NSDictionary *> *atomicWholeLines = nil;
    if (![frontmost[@"bundleId"] isEqualToString:@"com.nianticlabs.pokemongo"]) {
        state[@"status"] = @"needs_attention";
        state[@"phase"] = @"Open Pokémon GO to continue";
        state[@"detail"] = @"The iPad worker only reads the official Pokémon GO foreground app.";
        state[@"screen"] = @"OTHER_APP";
        state[@"pokemon"] = @"";
        state[@"species_candidate"] = @"";
        state[@"updated_at"] = PGOISODate();
        return nil;
    }

    NSArray *fieldElements = [screenDescription[@"elements"] isKindOfClass:NSArray.class]
        ? screenDescription[@"elements"] : @[];
    NSDictionary *fieldPointResult = nil;
    NSDictionary *keyboardPointResult = nil;
    BOOL pointFieldObserved = NO;
    NSString *pointField = nil;
    BOOL forceExactFieldProbe = preferAXFieldOnly || verifyOverlayCleared;
    if (needsFieldElements) {
        NSString *describedField = [PGOFieldVerifier exactTextFromElements:fieldElements];
        BOOL describedKeyboard = [PGOFieldVerifier keyboardVisibleInElements:fieldElements];
        if (describedField == nil || forceExactFieldProbe) {
            // Unity commonly exposes the focused native edit control only to
            // a direct hit test.  Query it even when the tree contains only
            // Done/Cancel: Stage Manager frequently exposes the keyboard
            // command bar while omitting its sibling text field. During an
            // active edit phase the complete tree can also contain a stale or
            // unrelated candidate, so the calibrated direct hit remains the
            // authoritative exact field value.
            BOOL fixedStage = [screenInfo[@"width"] integerValue] == 1024 &&
                [screenInfo[@"height"] integerValue] == 1366;
            fieldPointResult = [client callTool:@"get_element_at_point"
                arguments:fixedStage
                    ? @{@"x": @649, @"y": @566, @"debug": @YES}
                    : @{@"x": @312, @"y": @353, @"debug": @YES}
                error:&error];
            pointField = [PGOFieldVerifier exactTextFromPointHit:fieldPointResult
                                                   fieldObserved:&pointFieldObserved];
        }
        if (!describedKeyboard && (describedField != nil || pointField != nil || pointFieldObserved)) {
            // A populated native field is still exposed after the keyboard
            // closes. Probe the keyboard toolbar independently so a verified
            // field value can never masquerade as an open keyboard.
            BOOL fixedStage = [screenInfo[@"width"] integerValue] == 1024 &&
                [screenInfo[@"height"] integerValue] == 1366;
            keyboardPointResult = [client callTool:@"get_element_at_point"
                arguments:fixedStage
                    ? @{@"x": @402, @"y": @945, @"debug": @NO}
                    : @{@"x": @313, @"y": @985, @"debug": @NO}
                error:&error];
        }
        BOOL pointNeedsAXWarmup = forceExactFieldProbe && describedField == nil &&
            pointField.length == 0;
        if ((describedField == nil && !describedKeyboard &&
             pointField == nil && !pointFieldObserved) || pointNeedsAXWarmup) {
            // Keep the complete tree as a compatibility fallback for MCP
            // builds whose direct point provider is unavailable. ios-mcp
            // 1.2.7 can also return a hittable but label-less container while
            // its remote-keyboard AX scene is inactive. A debug compact crawl
            // wakes that scene and exposes the exact field plus Done/Cancel;
            // without it the worker would misread the empty label set as a
            // genuinely empty edit field and wait until the watchdog fires.
            NSDictionary *fieldResult = [client callTool:@"get_ui_elements"
                arguments:@{@"visible_only": @NO, @"limit": @120,
                            @"debug": @(pointNeedsAXWarmup)} error:&error];
            NSDictionary *fieldPayload = [fieldResult[@"structuredContent"] isKindOfClass:NSDictionary.class]
                ? fieldResult[@"structuredContent"] : nil;
            if ([fieldPayload[@"bundleId"] isEqualToString:@"com.nianticlabs.pokemongo"] &&
                [fieldPayload[@"elements"] isKindOfClass:NSArray.class])
                fieldElements = fieldPayload[@"elements"];
            if (pointNeedsAXWarmup &&
                [PGOFieldVerifier exactTextFromElements:fieldElements] == nil) {
                // The compact crawl can return the inactive-runtime
                // diagnostic while simultaneously waking the remote keyboard
                // scene. Re-hit the calibrated field in the same observation
                // so the now-live AX labels are consumed immediately instead
                // of burning one watchdog count and another full frame.
                BOOL fixedStage = [screenInfo[@"width"] integerValue] == 1024 &&
                    [screenInfo[@"height"] integerValue] == 1366;
                fieldPointResult = [client callTool:@"get_element_at_point"
                    arguments:fixedStage
                        ? @{@"x": @649, @"y": @566, @"debug": @YES}
                        : @{@"x": @312, @"y": @353, @"debug": @YES}
                    error:&error];
                pointField = [PGOFieldVerifier exactTextFromPointHit:fieldPointResult
                                                       fieldObserved:&pointFieldObserved];
            }
        }
    }
    NSString *exactField = [PGOFieldVerifier exactTextFromElements:fieldElements];
    BOOL keyboardVisible = [PGOFieldVerifier keyboardVisibleInElements:fieldElements];
    keyboardVisible = keyboardVisible ||
        [PGOFieldVerifier keyboardVisibleFromPointHit:keyboardPointResult];
    // During startup recovery, accept only a non-empty direct-hit value. A
    // generic empty game container at the calibrated point must not turn a
    // normal detail page into a rename dialog. Once the engine is already in
    // a field phase, an observed empty value is the expected post-backspace
    // proof and remains safe to propagate.
    BOOL acceptEmptyPointField = preferAXFieldOnly;
    if (pointField.length && (exactField == nil || forceExactFieldProbe)) {
        exactField = pointField;
    } else if (pointField != nil && acceptEmptyPointField && exactField == nil) {
        // Preserve a non-empty exact value recovered by the AX warm-up tree;
        // the earlier label-less point container is not stronger evidence.
        exactField = pointField;
    }
    // An exact value at the calibrated point is not by itself proof of an
    // edit dialog: on the detail page the same hit can resolve to the title.
    // When AX is inactive, use a tightly bounded visual probe to prove the
    // rename title/buttons and keyboard controls. The batch engine may then
    // harmlessly focus the field once, which makes iOS expose its exact
    // Unicode value without restarting or re-launching Pokémon GO.
    NSArray<NSDictionary *> *dialogLines = nil;
    BOOL visualFieldDialog = NO;
    BOOL visualKeyboard = NO;
    // A write-authorizing field frame needs the dialog buttons as well as the
    // exact AX value.  When AX already exposes both the keyboard and field,
    // the old condition skipped this OCR probe; the engine then had fresh
    // pixels but no unique Cancel/OK point and waited forever.  Always collect
    // the tightly bounded dialog labels on the final pixel-bearing frame.
    if (preferAXFieldOnly && (needsPixels || !keyboardVisible || exactField == nil)) {
        NSDictionary *dialogResult = [client callTool:@"ocr_screen"
            arguments:@{@"languages": @[@"zh-Hant", @"en-US"],
                        @"region": @{@"x": @380, @"y": @350,
                                     @"width": @430, @"height": @650}}
                error:&error];
        NSArray<NSDictionary *> *rawDialog = PGORawMCPText(dialogResult);
        dialogLines = dialogResult ? PGONormalizedMCPText(dialogResult) : nil;
        BOOL title = PGORawHasExactText(rawDialog, @"設定暱稱", 710, 780, 600, 760);
        BOOL ok = PGORawHasExactText(rawDialog, @"OK", 485, 555, 625, 750);
        BOOL cancel = PGORawHasExactText(rawDialog, @"取消", 390, 465, 620, 750);
        visualFieldDialog = title && ok && cancel;
        BOOL done = PGORawHasExactText(rawDialog, @"完成", 380, 425, 900, 970);
        BOOL keyboardCancel = PGORawHasExactText(rawDialog, @"取消", 380, 425, 945, 1000);
        visualKeyboard = visualFieldDialog && done && keyboardCancel;
        keyboardVisible = keyboardVisible || visualKeyboard;
    }
    BOOL fieldDialogProven = keyboardVisible || visualFieldDialog;
    BOOL fieldIsSpecies = exactField.length > 0 && [species containsObject:exactField];
    if ((!fieldDialogProven || verifyOverlayCleared) && !preferAXFieldOnly && !suppressWholeOCR) {
        // describe_screen's embedded OCR path can stall when both caller and
        // server live on the same iPad even though the standalone OCR tool is
        // fast.  Keep the foreground/AX observation and OCR as independent,
        // bounded requests; never wait on the combined local code path.
        NSDictionary *wholeResult = [client callTool:@"ocr_screen"
            arguments:@{@"languages": @[@"zh-Hant", @"en-US"]} error:&error];
        atomicWholeLines = wholeResult ? PGONormalizedMCPText(wholeResult) : nil;
    }
    if (preferAXFieldOnly && !fieldDialogProven) {
        // A failed pencil tap exposes neither a keyboard nor a field. Fall
        // back to full OCR so the bounded retry path can prove DETAIL rather
        // than waiting blindly.
        NSDictionary *wholeResult = [client callTool:@"ocr_screen"
            arguments:@{@"languages": @[@"zh-Hant", @"en-US"]} error:&error];
        atomicWholeLines = wholeResult ? PGONormalizedMCPText(wholeResult) : nil;
    }

    if (!needsPixels) {
        NSArray<NSDictionary *> *observations = fieldDialogProven ? (dialogLines ?: @[]) : atomicWholeLines;
        if (!observations) {
            state[@"status"] = @"waiting_for_frame";
            state[@"phase"] = @"Waiting for a calibrated MCP text observation";
            state[@"detail"] = error.localizedDescription ?: @"OCR geometry is not the calibrated game view";
            state[@"screen"] = @"UNKNOWN";
            state[@"updated_at"] = PGOISODate();
            return nil;
        }
        NSString *description = PGOJSONString(screenDescription);
        NSString *screen = fieldDialogProven ? @"RENAME_DIALOG" :
            [PGOVisionReader classifyScreenFromLines:observations rawDescription:description];
        NSString *pokemon = [PGOVisionReader probablePokemonNameFromLines:observations];
        NSDictionary *detailIdentity = [screen isEqualToString:@"DETAIL"]
            ? [PGODetailIdentity verifiedTitleFromOCR:observations] : nil;
        NSDictionary *defaultIdentity = detailIdentity && [species containsObject:detailIdentity[@"name"]]
            ? [PGODetailIdentity positionedSpeciesCandidateFromOCR:observations species:species] : nil;
        state[@"status"] = @"observing";
        state[@"phase"] = @"Reading the current iPad screen via MCP OCR";
        state[@"detail"] = @"Text-only preview; no screenshot decode or game interaction. Low-confidence text is not a verified rename identity.";
        state[@"screen"] = screen;
        state[@"pokemon"] = pokemon;
        state[@"species_candidate"] = defaultIdentity[@"species"] ?: @"";
        state[@"preview_path"] = @"";
        state[@"ocr_lines"] = PGOTextLines(observations);
        state[@"updated_at"] = PGOISODate();
        if (!needsFieldElements) return nil;
        return @{
            @"screen": screen,
            @"pokemon": pokemon ?: @"",
            @"default_identity": defaultIdentity ?: @{},
            @"detail_identity": detailIdentity ?: @{},
            @"navigation_details": @{},
            @"appraisal": @{},
            @"ocr_lines": observations,
            @"mcp_elements": fieldElements,
            @"exact_field": exactField ?: NSNull.null,
            @"keyboard_visible": @(keyboardVisible),
            @"visual_field_dialog": @(visualFieldDialog),
            @"visual_keyboard": @(visualKeyboard),
            @"field_is_species": @(fieldIsSpecies),
            @"frontmost_bundle": frontmost[@"bundleId"] ?: @"",
            @"screen_info": screenInfo,
            @"observed_at": @([NSDate timeIntervalSinceReferenceDate]),
        };
    }

    // Do not ask ios-mcp to build the accessibility tree, OCR, and a large
    // inline JPEG in one response.  Those operations are intentionally split
    // into independent bounded calls; text/foreground verification above is
    // still completed before the fresh pixel frame authorizes any write.
    NSDictionary *pixelResult = [client callTool:@"screenshot" arguments:@{} error:&error];
    NSString *encoded = [PGOMCPClient firstImageBase64InObject:pixelResult];
    NSData *imageData = encoded.length ? [[NSData alloc] initWithBase64EncodedString:encoded options:NSDataBase64DecodingIgnoreUnknownCharacters] : nil;
    if (!imageData.length) {
        state[@"status"] = @"waiting_for_frame";
        state[@"phase"] = @"MCP returned no inline screenshot";
        state[@"detail"] = @"No interaction is attempted without pixels paired to the current observation.";
        state[@"updated_at"] = PGOISODate();
        return nil;
    }
    NSData *gameFrame = [vision normalizedGameJPEGFromMCPJPEG:imageData
                                                screenWidth:[screenInfo[@"width"] integerValue]
                                               screenHeight:[screenInfo[@"height"] integerValue]
                                                      error:&error];
    if (!gameFrame) {
        state[@"status"] = @"waiting_for_frame";
        state[@"phase"] = @"Game-window geometry is unverified";
        state[@"detail"] = error.localizedDescription ?: @"Unsupported screenshot layout";
        state[@"screen"] = @"UNKNOWN";
        state[@"species_candidate"] = @"";
        state[@"updated_at"] = PGOISODate();
        return nil;
    }
    [store writePreviewData:gameFrame error:nil];
    state[@"preview_path"] = store.previewPath;

    NSMutableDictionary *ocrArguments = [@{@"languages": @[@"zh-Hant", @"en-US"]} mutableCopy];
    BOOL readDetailCrop = preferDetailRegion && !fieldDialogProven;
    if (readDetailCrop) {
        // The fixed game title, CP and HP all lie in this sideways MCP crop.
        // Restricting Vision to it avoids unrelated candy/status glyphs and
        // has been verified against three independent live observations.
        ocrArguments[@"region"] = @{@"x": @400, @"y": @570,
                                   @"width": @570, @"height": @260};
    }
    NSArray<NSDictionary *> *observations = fieldDialogProven
        ? (dialogLines ?: atomicWholeLines ?: @[])
        : (suppressWholeOCR ? @[] : atomicWholeLines);
    if (readDetailCrop) {
        NSDictionary *ocr = [client callTool:@"ocr_screen" arguments:ocrArguments error:&error];
        observations = ocr ? PGONormalizedMCPText(ocr) : nil;
    }
    if (!observations) {
        state[@"status"] = @"waiting_for_frame";
        state[@"phase"] = @"Waiting for MCP OCR paired with the game frame";
        state[@"detail"] = error.localizedDescription ?: @"Uncalibrated OCR geometry";
        state[@"screen"] = @"UNKNOWN";
        state[@"updated_at"] = PGOISODate();
        return nil;
    }
    if (readDetailCrop) {
        // A wide title crop occasionally reads CP 611 as CP 6116. A second,
        // tightly bounded read of the CP label prevents a false identity
        // change from stopping the batch before it can navigate onward.
        NSDictionary *cropCP = PGOUniqueCPObservation(observations);
        NSDictionary *wholeCP = PGOUniqueCPObservation(atomicWholeLines);
        NSDictionary *trustedCP = (cropCP && wholeCP &&
                                    [cropCP[@"value"] isEqualToString:wholeCP[@"value"]])
            ? cropCP : nil;
        // The usual path already has two agreeing CP reads: whole-screen OCR
        // from describe_screen and the focused detail crop. Only disagreement
        // or omission pays for a third, tightly bounded OCR request.
        if (!trustedCP) {
            NSDictionary *cpResult = [client callTool:@"ocr_screen"
                arguments:@{@"languages": @[@"zh-Hant", @"en-US"],
                            @"region": @{@"x": @870, @"y": @580,
                                         @"width": @90, @"height": @170}}
                    error:&error];
            NSArray<NSDictionary *> *cpObservations = cpResult ? PGONormalizedMCPText(cpResult) : nil;
            trustedCP = PGOUniqueCPObservation(cpObservations);
        }
        NSMutableArray<NSDictionary *> *resolved = [NSMutableArray array];
        for (NSDictionary *line in observations) {
            NSString *text = line[@"text"];
            if (![text isKindOfClass:NSString.class] ||
                ![text.lowercaseString hasPrefix:@"cp"]) [resolved addObject:line];
        }
        // Do not fall back to the wide crop's occasionally inflated CP. With
        // no unique narrow CP, the engine receives an incomplete observation
        // and uses its bounded read-only retry/stop path.
        if (trustedCP[@"line"]) [resolved addObject:trustedCP[@"line"]];
        observations = resolved;
    }
    NSString *description = PGOJSONString(@{@"frontmost": frontmost});
    NSString *screen = [PGOVisionReader classifyScreenFromLines:observations rawDescription:description];
    if (fieldDialogProven) screen = @"RENAME_DIALOG";
    BOOL detailHasCP = NO;
    NSDictionary *positionedDetailTitle = readDetailCrop
        ? [PGODetailIdentity verifiedTitleFromOCR:observations] : nil;
    if (positionedDetailTitle) {
        for (NSDictionary *line in observations) {
            NSString *text = line[@"text"];
            if ([text isKindOfClass:NSString.class] &&
                [text.lowercaseString hasPrefix:@"cp"] && text.length <= 7) {
                detailHasCP = YES;
                break;
            }
        }
        // The positioned title plus independently positioned HP row already
        // proves a detail page. A location-error banner may cover only CP;
        // the batch engine will require weight+height before any action.
        screen = @"DETAIL";
    }
    NSArray<NSDictionary *> *wholeLines = atomicWholeLines;
    if (verifyOverlayCleared) {
        // Cropped OCR gives reliable CP/HP but cannot see a lingering rename
        // dialog.  A separate whole-screen observation must prove the dialog
        // is gone before saved-name read-back or the next swipe is allowed.
        screen = wholeLines ? [PGOVisionReader classifyScreenFromLines:wholeLines
                                                       rawDescription:description] : @"UNKNOWN";
        // A dropped OK remains a rename dialog, not a detail observation.
        // Preserve the fresh dialog's actual button coordinates for the
        // bounded exact-field retry instead of returning title-crop lines.
        if ([screen isEqualToString:@"RENAME_DIALOG"]) observations = wholeLines;
    }
    // The title and HP remain visible under the trainer/menu overlay. A
    // focused detail crop must never hide the modal seen by whole-screen OCR.
    if (!fieldDialogProven && wholeLines) {
        NSString *wholeScreen = [PGOVisionReader classifyScreenFromLines:wholeLines
                                                          rawDescription:description];
        screen = PGOResolveScreenOverlay(screen, wholeScreen);
    }
    NSString *pokemon = [PGOVisionReader probablePokemonNameFromLines:observations];
    NSDictionary *detailIdentity = [screen isEqualToString:@"DETAIL"]
        ? (positionedDetailTitle ?: [PGODetailIdentity verifiedTitleFromOCR:observations]) : nil;
    NSDictionary *navigationDetails = @{};
    if (detailIdentity && (!detailHasCP || [detailIdentity[@"confidence"] doubleValue] < 0.98)) {
        // Low-confidence nickname glyphs can vary between frames. Read two
        // independent, stable physical traits before treating adjacent frames
        // as the same Pokémon. This never authorizes a rename.
        if (!wholeLines) {
            NSDictionary *wholeResult = [client callTool:@"ocr_screen"
                arguments:@{@"languages": @[@"zh-Hant", @"en-US"]} error:&error];
            wholeLines = wholeResult ? PGONormalizedMCPText(wholeResult) : nil;
        }
        static NSRegularExpression *weightPattern, *heightPattern;
        static dispatch_once_t measuresOnce;
        dispatch_once(&measuresOnce, ^{
            weightPattern = [NSRegularExpression regularExpressionWithPattern:@"^[0-9]+(?:\\.[0-9]+)?kg$"
                options:NSRegularExpressionCaseInsensitive error:nil];
            heightPattern = [NSRegularExpression regularExpressionWithPattern:@"^[0-9]+(?:\\.[0-9]+)?m$"
                options:NSRegularExpressionCaseInsensitive error:nil];
        });
        NSMutableSet<NSString *> *weights = [NSMutableSet set];
        NSMutableSet<NSString *> *heights = [NSMutableSet set];
        for (NSDictionary *line in wholeLines ?: @[]) {
            NSString *text = line[@"text"];
            if (![text isKindOfClass:NSString.class]) continue;
            NSString *compact = [[[text lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""]
                stringByReplacingOccurrencesOfString:@"\u00a0" withString:@""];
            NSRange range = NSMakeRange(0, compact.length);
            if ([weightPattern numberOfMatchesInString:compact options:0 range:range] == 1)
                [weights addObject:compact];
            if ([heightPattern numberOfMatchesInString:compact options:0 range:range] == 1)
                [heights addObject:compact];
        }
        // Leave the signature empty when OCR cannot prove both traits. The
        // batch engine counts that as a bounded read-only retry rather than
        // waiting forever on an unchanging screenshot.
        if (weights.count == 1 && heights.count == 1)
            navigationDetails = @{@"weight": weights.anyObject, @"height": heights.anyObject};
    }
    NSDictionary *defaultIdentity = detailIdentity && [species containsObject:detailIdentity[@"name"]]
        ? [PGODetailIdentity positionedSpeciesCandidateFromOCR:observations species:species] : nil;
    NSString *candidate = defaultIdentity[@"species"];
    NSDictionary *appraisal = nil;
    if (decodeAppraisal || (!fieldDialogProven &&
        (preferDetailRegion || [screen isEqualToString:@"POKEMON_GO"] ||
         [screen isEqualToString:@"APPRAISAL"]))) {
        // A portrait-only Pokémon GO window under Stage Manager remains in
        // MCP's fixed 1024x1366 coordinate space.  Its three appraisal bars
        // are vertical there, and PGOIVDecoder has a strictly calibrated
        // decoder for exactly that representation.  Decoding only the
        // normalized full-screen crop loses the movable-window origin and
        // made visible bars look absent forever on iPad7,2.  Prefer the fresh
        // atomic MCP frame, then retain the upright crop as the full-screen
        // compatibility fallback.
        appraisal = [PGOIVDecoder decodeImageData:imageData error:nil];
        if (!appraisal)
            appraisal = [PGOIVDecoder decodeImageData:gameFrame error:nil];
        if (!decodeAppraisal && [appraisal[@"confidence"] doubleValue] < 0.90)
            appraisal = nil;
    }
    if (appraisal && ![screen isEqualToString:@"RENAME_DIALOG"]) screen = @"APPRAISAL";

    state[@"status"] = @"observing";
    state[@"phase"] = @"Reading the current iPad screen locally";
    if (error) state[@"detail"] = error.localizedDescription;
    else if (candidate.length) state[@"detail"] = @"Exact default species and HP row observed.";
    else if (appraisal) state[@"detail"] = [NSString stringWithFormat:@"Appraisal bars: A/D/S=%@/%@/%@ (%.0f%% confidence).", appraisal[@"attack"], appraisal[@"defense"], appraisal[@"stamina"], [appraisal[@"confidence"] doubleValue] * 100];
    else state[@"detail"] = @"Vision OCR completed; no rename permission was established from this frame.";
    state[@"screen"] = screen;
    state[@"pokemon"] = pokemon;
    state[@"species_candidate"] = candidate ?: @"";
    state[@"ocr_lines"] = PGOTextLines(observations);
    state[@"updated_at"] = PGOISODate();
    // This milestone captures the same page repeatedly. It does not count a
    // fresh capture as another Pokémon or claim a verified rename.
    return @{
        @"frame": gameFrame,
        @"screen": screen,
        @"pokemon": pokemon,
        @"default_identity": defaultIdentity ?: @{},
        @"detail_identity": detailIdentity ?: @{},
        @"navigation_details": navigationDetails,
        @"appraisal": appraisal ?: @{},
        @"ocr_lines": observations,
        @"mcp_elements": needsFieldElements ? fieldElements :
            ([screenDescription[@"elements"] isKindOfClass:NSArray.class]
                ? screenDescription[@"elements"] : @[]),
        @"exact_field": exactField ?: NSNull.null,
        @"keyboard_visible": @(keyboardVisible),
        @"visual_field_dialog": @(visualFieldDialog),
        @"visual_keyboard": @(visualKeyboard),
        @"field_is_species": @(fieldIsSpecies),
        @"frontmost_bundle": frontmost[@"bundleId"] ?: @"",
        @"screen_info": screenInfo,
        @"observed_at": @([NSDate timeIntervalSinceReferenceDate]),
    };
}

int main(int argc, char *argv[]) {
    (void)argc;
    (void)argv;
    signal(SIGTERM, PGOHandleSignal);
    signal(SIGINT, PGOHandleSignal);
    // The jailbreak launchd proxy can override plist limits with 6 MB.
    // Verify the kernel's actual worker budget before decoding any frame.
    BOOL memoryBudgetReady = PGOEnsureMemoryBudget();

    @autoreleasepool {
        PGOStateStore *store = [[PGOStateStore alloc] init];
        NSDictionary *settings = [store settings];
        PGOMCPClient *client = [[PGOMCPClient alloc] initWithURL:PGOConfiguredMCPURL(settings)];
        PGOVisionReader *vision = [[PGOVisionReader alloc] init];
        NSError *speciesError = nil;
        NSSet<NSString *> *species = [PGONickname loadTraditionalChineseSpeciesAtPath:
            @"/var/jb/usr/share/pogo-organizer/species-zh-Hant.txt" error:&speciesError];
        NSMutableDictionary *saved = [store savedState];
        NSMutableDictionary *state = saved ?: PGOBaseState(store);
        PGOBatchEngine *batch = [[PGOBatchEngine alloc] init];
        NSString *intent = [state[@"batch_intent"] isKindOfClass:NSString.class]
            ? state[@"batch_intent"] : @"stopped";
        BOOL restore = ([intent isEqualToString:@"running"] || [intent isEqualToString:@"paused"]) &&
            [batch restoreCheckpoint:state[@"batch_checkpoint"] state:state];
        BOOL running = restore;
        BOOL paused = restore && [intent isEqualToString:@"paused"];
        if (paused) {
            state[@"status"] = @"paused";
            state[@"phase"] = @"Paused task restored; waiting for Resume";
            state[@"write_ready"] = @NO;
        }
        state[@"batch_checkpoint"] = [batch checkpoint];
        state[@"worker_pid"] = @(getpid());
        state[@"memory_budget_ready"] = @(memoryBudgetReady);
        state[@"memory_budget_mb"] = memoryBudgetReady ? @256 : @0;
        if (!memoryBudgetReady) {
            running = NO;
            state[@"status"] = @"needs_attention";
            state[@"phase"] = @"Worker memory budget could not be verified";
            state[@"detail"] = @"Batch will not start under the 6-MB default; check the installed memory helper.";
            state[@"write_ready"] = @NO;
        }
        if (speciesError) state[@"detail"] = speciesError.localizedDescription;
        [store writeState:state error:nil];
        BOOL batchSeenGame = NO;
        BOOL pixelScan = NO;
        NSTimeInterval lastHealth = 0;

        while (!PGOShouldExit) {
            @autoreleasepool {
                NSDictionary *command = [store consumeCommand];
                NSString *action = [command[@"action"] isKindOfClass:[NSString class]] ? command[@"action"] : nil;
                if (!memoryBudgetReady && [@[@"start_scan", @"start_pixel_scan", @"start_batch", @"resume"]
                                           containsObject:action ?: @""]) {
                    state[@"updated_at"] = PGOISODate();
                    [store writeState:state error:nil];
                    [NSThread sleepForTimeInterval:0.5];
                    continue;
                }
                if ([action isEqualToString:@"reload_settings"]) {
                    settings = [store settings];
                    client.mcpURL = PGOConfiguredMCPURL(settings);
                    state[@"phase"] = @"Settings reloaded";
                } else if ([action isEqualToString:@"start_scan"]) {
                    state[@"batch_intent"] = @"stopped";
                    if (batch.active) [batch stopWithState:state];
                    running = YES;
                    paused = NO;
                    pixelScan = NO;
                    state[@"status"] = @"starting";
                    state[@"phase"] = @"Starting on-device read-only scan";
                    state[@"detail"] = @"No game write tools are enabled.";
                } else if ([action isEqualToString:@"start_pixel_scan"]) {
                    state[@"batch_intent"] = @"stopped";
                    if (batch.active) [batch stopWithState:state];
                    running = YES;
                    paused = NO;
                    pixelScan = YES;
                    state[@"status"] = @"starting";
                    state[@"phase"] = @"Testing low-memory game frames";
                    state[@"detail"] = @"Read-only frame and IV test. No game write tools are enabled.";
                } else if ([action isEqualToString:@"start_batch"]) {
                    settings = [store settings];
                    client.mcpURL = PGOConfiguredMCPURL(settings);
                    running = YES;
                    paused = NO;
                    batchSeenGame = NO;
                    [batch startWithState:state];
                    state[@"batch_intent"] = @"running";
                    state[@"batch_checkpoint"] = [batch checkpoint];
                    state[@"phase"] = @"Switch to Pokémon GO's current detail page";
                    state[@"detail"] = @"Waiting six seconds before the first MCP session so Pokémon GO can become frontmost.";
                    [store writeState:state error:nil];
                    [NSThread sleepForTimeInterval:6.0];
                    client = [[PGOMCPClient alloc] initWithURL:PGOConfiguredMCPURL(settings)];
                } else if ([action isEqualToString:@"pause"]) {
                    if (batch.active) state[@"batch_intent"] = @"paused";
                    paused = YES;
                    state[@"status"] = @"paused";
                    state[@"phase"] = @"Paused locally";
                    state[@"detail"] = @"The worker is not requesting new game frames.";
                } else if ([action isEqualToString:@"resume"]) {
                    if (batch.active) state[@"batch_intent"] = @"running";
                    running = YES;
                    paused = NO;
                    state[@"status"] = @"scanning";
                    state[@"phase"] = @"Resuming from a fresh local observation";
                } else if ([action isEqualToString:@"stop"]) {
                    state[@"batch_intent"] = @"stopped";
                    running = NO;
                    paused = NO;
                    pixelScan = NO;
                    if (batch.active) [batch stopWithState:state];
                    state[@"status"] = @"stopped";
                    state[@"phase"] = @"Stopped";
                    state[@"detail"] = @"The background service remains ready for another read-only scan.";
                }

                state[@"batch_checkpoint"] = [batch checkpoint];
                // Persist Pause/Stop before any slow health/frame request.
                if (action) [store writeState:state error:nil];
                NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
                if (now - lastHealth >= 15.0) {
                    PGOHealth(client, state);
                    lastHealth = now;
                }

                if (running && !paused) {
                    if ([state[@"mcp_reachable"] boolValue]) {
                        // Keep the engine's actual retry/identity explanation
                        // visible while a potentially slow observation runs.
                        state[@"observation_started_at"] = PGOISODate();
                        state[@"updated_at"] = PGOISODate();
                        [store writeState:state error:nil];
                        NSSet<NSString *> *detailPhases = [NSSet setWithArray:@[
                            @"verify_detail", @"await_detail_before_rename",
                            @"await_committed_detail", @"await_final_detail",
                            @"swipe_next", @"await_next",
                            @"recover_interrupted_detail", @"await_custom_detail",
                            @"await_default_detail"]];
                        BOOL preferDetailRegion = batch.active && [detailPhases containsObject:batch.phase];
                        NSSet<NSString *> *postCommitPhases = [NSSet setWithArray:@[
                            @"await_committed_detail", @"await_final_detail", @"swipe_next"]];
                        BOOL verifyOverlayCleared = batch.active && [postCommitPhases containsObject:batch.phase];
                        NSSet<NSString *> *fieldPhases = [NSSet setWithArray:@[
                            @"verify_detail",
                            @"await_committed_detail",
                            @"await_custom_field",
                            @"await_original_field", @"erase_field", @"await_erased",
                            @"input_target", @"await_target_field", @"await_keyboard_closed",
                            @"await_saved_field", @"await_saved_dialog",
                            @"await_custom_dialog", @"await_default_dialog",
                            @"recover_interrupted_dialog",
                            @"recover_interrupted_field", @"recover_default_field"]];
                        BOOL needsFieldElements = batch.active && [fieldPhases containsObject:batch.phase];
                        NSSet<NSString *> *axOnlyFieldPhases = [NSSet setWithArray:@[
                            @"await_custom_field", @"await_original_field", @"erase_field",
                            @"await_erased", @"input_target", @"await_target_field",
                            @"await_keyboard_closed", @"await_saved_field",
                            @"await_saved_dialog", @"await_custom_dialog",
                            @"await_default_dialog", @"recover_interrupted_dialog",
                            @"recover_interrupted_field", @"recover_default_field"]];
                        BOOL preferAXFieldOnly = batch.active &&
                            [axOnlyFieldPhases containsObject:batch.phase];
                        NSSet<NSString *> *appraisalPhases = [NSSet setWithArray:@[
                            @"await_appraisal_dialog", @"sample_iv"]];
                        BOOL decodeAppraisal = pixelScan ||
                            (batch.active && [appraisalPhases containsObject:batch.phase]);
                        BOOL suppressWholeOCR = batch.active &&
                            [batch.phase isEqualToString:@"sample_iv"];
                        BOOL needsPixels = pixelScan ||
                            (batch.active && [batch requiresPixelFrame]);
                        NSDictionary *snapshot = PGOObserve(client, store, vision, species, state,
                                                            needsPixels,
                                                            preferDetailRegion,
                                                            needsFieldElements,
                                                            verifyOverlayCleared,
                                                            decodeAppraisal,
                                                            preferAXFieldOnly,
                                                            suppressWholeOCR);
                        if (batch.active && snapshot) {
                            batchSeenGame = YES;
                            [batch advanceWithSnapshot:snapshot client:client settings:settings state:state];
                            if (!batch.active) running = NO;
                        } else if (batch.active && [state[@"screen"] isEqualToString:@"OTHER_APP"] && !batchSeenGame) {
                            state[@"status"] = @"waiting_for_game";
                            state[@"phase"] = @"Switch to the current Pokémon GO detail page";
                            state[@"detail"] = @"Refreshing the MCP session until the already-open game becomes visible; the worker will not launch or restart it.";
                            // A long-lived MCP session can retain the app that
                            // was frontmost when the batch was armed. A new
                            // client session immediately reports Pokémon GO,
                            // so refresh only the read session while waiting;
                            // never launch, tap, or restart the game here.
                            client = [[PGOMCPClient alloc] initWithURL:PGOConfiguredMCPURL(settings)];
                        } else if (batch.active && [state[@"status"] isEqualToString:@"needs_attention"]) {
                            NSString *reason = state[@"detail"];
                            [batch suspendWithReason:reason ?: @"Unexpected device state" state:state];
                            client = [[PGOMCPClient alloc] initWithURL:PGOConfiguredMCPURL(settings)];
                        }
                    } else {
                        state[@"status"] = @"waiting_for_mcp";
                        state[@"phase"] = @"Waiting for local MCP";
                    }
                }
                state[@"batch_checkpoint"] = [batch checkpoint];
                state[@"updated_at"] = PGOISODate();
                NSError *writeError = nil;
                if (![store writeState:state error:&writeError]) {
                    NSLog(@"[pogo-organizerd] write state: %@", writeError);
                }
            }
            [NSThread sleepForTimeInterval:(running && !paused) ? 0.35 : 0.5];
        }
        state[@"batch_checkpoint"] = [batch checkpoint];
        state[@"phase"] = @"Background service exited; task checkpoint preserved";
        state[@"updated_at"] = PGOISODate();
        [store writeState:state error:nil];
    }
    return 0;
}
