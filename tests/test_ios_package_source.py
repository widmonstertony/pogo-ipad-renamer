from __future__ import annotations

import plistlib
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "ios"


class IOSPackageSourceTests(unittest.TestCase):
    def test_package_build_is_gated_by_the_complete_offline_suite(self) -> None:
        build = (ROOT / "scripts/build-ios-package.sh").read_text()
        self.assertIn("-m unittest discover", build)
        self.assertIn("-s \"$PROJECT_ROOT/tests\"", build)
        self.assertIn("-p 'test*.py'", build)

    def test_control_targets_rootless_arm64_without_substrate_dependency(self) -> None:
        control = (IOS / "control").read_text()
        self.assertIn("Architecture: iphoneos-arm64", control)
        self.assertIn("Recommends: com.witchan.ios-mcp", control)
        self.assertNotIn("mobilesubstrate", control.casefold())

    def test_makefile_uses_rootless_and_legacy_compatible_gzip(self) -> None:
        makefile = (IOS / "Makefile").read_text()
        self.assertIn("THEOS_PACKAGE_SCHEME = rootless", makefile)
        self.assertIn("THEOS_PLATFORM_DEB_COMPRESSION_TYPE = gzip", makefile)
        self.assertIn("ARCHS = arm64", makefile)

    def test_launch_daemon_runs_as_mobile_from_rootless_path(self) -> None:
        path = IOS / "layout/Library/LaunchDaemons/com.tonytan.pogo-organizerd.plist"
        with path.open("rb") as handle:
            value = plistlib.load(handle)
        self.assertEqual(value["UserName"], "mobile")
        self.assertEqual(value["GroupName"], "mobile")
        self.assertEqual(value["ProgramArguments"], ["/var/jb/usr/libexec/pogo-organizerd"])

    def test_postinst_enables_only_the_zero_argument_ax_recovery_helper(self) -> None:
        postinst = (IOS / "layout/DEBIAN/postinst").read_text()
        helper = (IOS / "daemon/pogo_ax_recover.c").read_text()
        self.assertIn('AX_RECOVER="/var/jb/usr/libexec/pogo-ax-recover"', postinst)
        self.assertIn('chmod 4755 "$AX_RECOVER"', postinst)
        self.assertNotIn("chmod 4755 /bin/sh", postinst)
        self.assertIn("argc != 1", helper)
        self.assertIn('execl("/var/jb/usr/bin/launchctl"', helper)
        self.assertIn('user/501/com.apple.AccessibilityUIServer', helper)
        self.assertIn('"launchctl", "start"', helper)
        self.assertNotIn('"kickstart", "-k"', helper)
        self.assertNotIn("system(", helper)
        self.assertNotIn("execvp(", helper)

    def test_launch_daemon_sets_launchd_job_memory_limit(self) -> None:
        with (IOS / "layout/Library/LaunchDaemons/com.tonytan.pogo-organizerd.plist").open("rb") as handle:
            value = plistlib.load(handle)
        self.assertEqual(value["JetsamProperties"]["JetsamMemoryLimit"], 256)
        self.assertEqual(value["JetsamProperties"]["ActiveSoftMemoryLimit"], 256)

    def test_worker_restores_checkpoint_without_replaying_pending_writes(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        store = (IOS / "daemon/PGOStateStore.m").read_text()
        self.assertIn("NSJSONReadingMutableContainers", store)
        self.assertIn("savedState", worker)
        self.assertIn("restoreCheckpoint:state", worker)
        self.assertIn('isEqualToString:@"paused"', worker)
        self.assertIn('state[@"batch_intent"] = @"stopped"', worker)
        self.assertIn('state[@"batch_checkpoint"] = [batch checkpoint]', worker)
        self.assertNotIn('state[@"phase"] = @"Background service exited"', worker)

    def test_memory_helper_is_parent_only_and_has_no_command_execution(self) -> None:
        helper = (IOS / "daemon/pogo_memory_budget.c").read_text()
        worker = (IOS / "daemon/main.m").read_text()
        postinst = (IOS / "layout/DEBIAN/postinst").read_text()
        self.assertIn("argc != 1", helper)
        self.assertIn("getppid()", helper)
        self.assertIn("getuid() != 501", helper)
        self.assertIn("metadata.st_uid != 0", helper)
        self.assertIn("memorystatus_control(7, parent", helper)
        self.assertIn("memorystatus_control(8, parent", helper)
        self.assertIn("observed.active != 256", helper)
        for prohibited in ("system(", "exec", "posix_spawn", "argv[1]"):
            self.assertNotIn(prohibited, helper.replace("/usr/libexec/", "/usr/lib/"))
        self.assertIn('chmod 4755 "$MEMORY_BUDGET"', postinst)
        self.assertIn('state[@"memory_budget_ready"]', worker)
        self.assertIn('!memoryBudgetReady &&', worker)

    def test_detail_crop_does_not_override_appraisal_overlay(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        vision = (IOS / "daemon/PGOVisionReader.m").read_text()
        self.assertIn("PGOResolveScreenOverlay(screen, wholeScreen)", worker)
        self.assertIn("PGOIsAppraisalCatchSummary(text)", vision)
        self.assertIn('!decodeAppraisal && [appraisal[@"confidence"] doubleValue] < 0.90', worker)

    def test_read_wait_preserves_actual_reason_and_identity_diagnostics(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        engine = (IOS / "daemon/PGOBatchEngine.m").read_text()
        self.assertIn('state[@"observation_started_at"]', worker)
        self.assertNotIn('state[@"detail"] = @"Waiting for the next MCP frame', worker)
        self.assertIn('state[@"identity_expected"]', engine)
        self.assertIn('state[@"identity_observed"]', engine)
        self.assertIn('(self.subject ?: fingerprint) mutableCopy', engine)

    def test_app_is_ipad_only_and_has_no_background_entitlement_claim(self) -> None:
        with (IOS / "Resources/Info.plist").open("rb") as handle:
            value = plistlib.load(handle)
        self.assertEqual(value["UIDeviceFamily"], [2])
        self.assertNotIn("UIBackgroundModes", value)

    def test_batch_writes_require_fresh_verified_local_game_observation(self) -> None:
        worker = (IOS / "daemon/PGOBatchEngine.m").read_text()
        self.assertIn("PGOFieldVerifier exactTextFromElements", worker)
        self.assertIn('isEqualToString:@"com.nianticlabs.pokemongo"', worker)
        self.assertIn('age > 20', worker)
        self.assertIn('screen_info', worker)
        self.assertIn('await_saved_field', worker)
        self.assertIn('Saved value differs; preserving the actual nickname', worker)
        self.assertIn('Canceling an inexact typed nickname; OK remains prohibited', worker)
        self.assertNotIn('@"kill_app"', worker)
        self.assertNotIn('@"launch_app"', worker)

    def test_worker_restricts_mcp_to_loopback(self) -> None:
        client = (IOS / "daemon/PGOMCPClient.m").read_text()
        self.assertIn("isAllowedLocalMCPURL", client)
        self.assertIn('isEqualToString:@"127.0.0.1"', client)
        self.assertIn('isEqualToString:@"/mcp"', client)
        self.assertIn("validateLocalURL:error", client)

    def test_tool_calls_are_stateless_to_avoid_expired_sessions(self) -> None:
        client = (IOS / "daemon/PGOMCPClient.m").read_text()
        start = client.index("- (NSDictionary *)callTool:")
        end = client.index("- (BOOL)initialize:", start)
        method = client[start:end]
        self.assertIn('rpcMethod:@"tools/call"', method)
        self.assertIn("self.sessionID = nil", method)
        self.assertNotIn("initialize:error", method)

    def test_waiting_for_game_refreshes_stale_mcp_session(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        waiting = worker.index('isEqualToString:@"OTHER_APP"')
        refresh = worker.index("client = [[PGOMCPClient alloc] initWithURL:", waiting)
        self.assertGreater(refresh, waiting)

    def test_on_device_hot_path_avoids_redundant_pixels_and_ocr(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        engine = (IOS / "daemon/PGOBatchEngine.m").read_text()
        self.assertIn("requiresPixelFrame", worker)
        self.assertIn("suppressWholeOCR", worker)
        self.assertIn('isEqualToString:@"sample_iv"', worker)
        self.assertIn('isEqualToString:@"recover_interrupted_field"', engine)
        self.assertIn("PGOHasGeneratedNicknameMarker(field)", engine)
        self.assertGreaterEqual(engine.count("PGOCalibratedNamePencil(snapshot)"), 3)
        self.assertIn('isEqualToString:@"recover_default_field"', engine)
        self.assertIn('isEqualToString:@"await_default_detail"', engine)
        self.assertIn("persistedFieldProof", engine)
        self.assertIn("commitAttempts == 1", engine)
        self.assertIn("Retrying the already-verified OK once", engine)
        self.assertNotIn("The edit field is a bundled default species but the detail proof was incomplete", engine)

    def test_on_device_worker_supports_both_mcp_touch_spaces(self) -> None:
        engine = (IOS / "daemon/PGOBatchEngine.m").read_text()
        vision = (IOS / "daemon/PGOVisionReader.m").read_text()
        self.assertIn("fixedPortraitTouchSpace", engine)
        self.assertIn("PGOFixedPortraitTouchSpace", engine)
        self.assertIn("22.0 + 952.0 * (1.0 - yRatio)", engine)
        self.assertIn("317.0 + 733.0 * xRatio", engine)
        self.assertIn("PGOLegacyTouch", engine)
        self.assertIn("fixedPortraitTouchSpace", vision)

    def test_on_device_worker_falls_back_to_calibrated_field_hit_test(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        verifier = (IOS / "daemon/PGOFieldVerifier.m").read_text()
        engine = (IOS / "daemon/PGOBatchEngine.m").read_text()
        self.assertIn('callTool:@"get_element_at_point"', worker)
        self.assertIn('@"x": @312, @"y": @353', worker)
        self.assertIn('@"x": @313, @"y": @985', worker)
        self.assertIn('@"x": @649, @"y": @566', worker)
        self.assertIn('@"x": @402, @"y": @945', worker)
        # ios-mcp intentionally omits the editable value from its compact
        # point response.  Only the debug semantic subtree contains the
        # field's user_input_labels, so the exact field probe must request it.
        self.assertIn('? @{@"x": @649, @"y": @566, @"debug": @YES}', worker)
        self.assertIn(': @{@"x": @312, @"y": @353, @"debug": @YES}', worker)
        # The independent keyboard-presence probe stays compact.
        self.assertIn('? @{@"x": @402, @"y": @945, @"debug": @NO}', worker)
        self.assertIn("if (describedField == nil || forceExactFieldProbe) {", worker)
        self.assertNotIn("if (describedField == nil && !describedKeyboard) {", worker)
        self.assertIn("pointField.length && (exactField == nil || forceExactFieldProbe)", worker)
        self.assertIn("acceptEmptyPointField && exactField == nil", worker)
        self.assertIn("pointNeedsAXWarmup", worker)
        self.assertIn('@"debug": @(pointNeedsAXWarmup)', worker)
        self.assertIn('@"limit": @120', worker)
        self.assertIn("The compact crawl can return the inactive-runtime", worker)
        self.assertGreaterEqual(worker.count('callTool:@"get_element_at_point"'), 3)
        self.assertNotIn('callTool:@"list_running_apps"', worker)
        self.assertNotIn('callTool:@"launch_app"', worker)
        self.assertNotIn('callTool:@"run_command"', worker)
        self.assertNotIn("/var/jb/usr/libexec/pogo-ax-recover", worker)
        self.assertIn('@"region": @{@"x": @380, @"y": @350', worker)
        self.assertIn("visualFieldDialog", worker)
        self.assertIn("visualKeyboard", worker)
        self.assertIn("PGOCalibratedFieldFocus", engine)
        self.assertIn("Focusing the verified rename field for exact Unicode read-back", engine)
        self.assertNotIn("system/com.apple.accessibility.AccessibilityUIServer", worker)
        self.assertNotIn('callTool:@"kill_app"', worker)
        self.assertIn("exactTextFromPointHit", verifier)
        self.assertIn("keyboardVisibleFromPointHit", verifier)
        self.assertIn("fixedStageFieldPoint", verifier)
        self.assertIn("PGOCollectPointLabels", verifier)
        self.assertIn('@"exact_field"', engine)
        self.assertIn("field.length", engine)
        self.assertIn('@"verify_detail",', worker)
        self.assertIn("acceptEmptyPointField = preferAXFieldOnly", worker)
        self.assertLess(worker.index('callTool:@"get_element_at_point"'),
                        worker.index('callTool:@"get_ui_elements"'))
        self.assertIn('PGOExactOCRPoint(snapshot, @"OK", 0.30, 0.75, 0.40, 0.78)', engine)
        self.assertNotIn('PGOExactOCRPoint(snapshot, @"OK", 0.30, 0.75, 0.50, 0.78)', engine)
        self.assertNotIn('PGOExactOCRPoint(snapshot, @"取消", 0.22, 0.70, 0.55, 0.78)', engine)
        self.assertIn('Retrying keyboard Done after the verified dialog stayed open', engine)
        self.assertIn('self.keyboardCloseAttempts < 3', engine)
        self.assertIn('Submitting exact nickname with active IME composition', engine)
        self.assertIn('Canceling the untouched nickname field directly', engine)
        self.assertIn('needsPixels || !keyboardVisible || exactField == nil', worker)
        self.assertIn('page never changed. The same-subject guard before rename remains', engine)
        self.assertIn('[field isEqualToString:self.targetName]', engine)
        self.assertIn('@"await_keyboard_closed", @"await_saved_field"', worker)
        self.assertIn("CP+HP already prove that this is the same detail we committed", engine)
        self.assertNotIn('if (!pencil) { [self waitFor:@"Locating the saved name pencil for exact read-back"', engine)
        self.assertIn("!PGOHasGeneratedNicknameMarker(field)", engine)
        self.assertIn("recoverCycleAfterWatchdog", engine)
        self.assertIn("Watchdog recovered without stopping", engine)
        self.assertIn("Recovering an interrupted rename field without changing it", engine)
        self.assertIn("Canceling an unreadable interrupted field directly", engine)
        self.assertNotIn("The edit field and detail title disagree", engine)
        self.assertNotIn('[self halt:@"Fresh unlocked Pokémon GO observation', engine)
        self.assertNotIn('[self halt:@"Independent IV frames disagreed', engine)
        self.assertIn("Canceling after an unexpected backspace result", engine)
        self.assertIn("Saved value differs; preserving the actual nickname", engine)

    def test_post_commit_retry_observes_exact_field_and_whole_dialog(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        engine = (IOS / "daemon/PGOBatchEngine.m").read_text()
        start = worker.index('NSSet<NSString *> *fieldPhases')
        end = worker.index('BOOL needsFieldElements', start)
        self.assertIn('@"await_committed_detail"', worker[start:end])
        self.assertIn('forceExactFieldProbe = preferAXFieldOnly || verifyOverlayCleared', worker)
        self.assertIn('(!fieldDialogProven || verifyOverlayCleared)', worker)
        self.assertIn('readDetailCrop = preferDetailRegion && !fieldDialogProven', worker)
        self.assertIn('dialogLines ?: atomicWholeLines ?: @[]', worker)
        self.assertIn('isEqualToString:@"RENAME_DIALOG"]) observations = wholeLines', worker)
        self.assertIn('state[@"edit_field"] = field ?: NSNull.null', engine)

    def test_on_device_capture_splits_ocr_from_inline_screenshot(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        self.assertIn('@"include_screenshot": @NO', worker)
        self.assertIn('@"include_ocr": @NO', worker)
        self.assertIn('callTool:@"ocr_screen"', worker)
        self.assertIn('callTool:@"screenshot" arguments:@{}', worker)
        self.assertNotIn('@"include_screenshot": @(needsPixels)', worker)

    def test_stage_manager_iv_prefers_the_atomic_fixed_space_frame(self) -> None:
        worker = (IOS / "daemon/main.m").read_text()
        raw = "[PGOIVDecoder decodeImageData:imageData error:nil]"
        normalized = "[PGOIVDecoder decodeImageData:gameFrame error:nil]"
        self.assertIn(raw, worker)
        self.assertIn(normalized, worker)
        self.assertLess(worker.index(raw), worker.index(normalized))


if __name__ == "__main__":
    unittest.main()
