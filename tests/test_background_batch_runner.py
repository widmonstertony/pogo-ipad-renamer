from __future__ import annotations

import io
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from pogo_iphone_renamer.background_batch_runner import (
    _initial_progress_counts,
    _is_recoverable_mcp_disconnect,
    background_run_is_active,
    request_background_stop,
    run_background_batch,
    worker_command,
)


class _FakeAwake:
    def __init__(self) -> None:
        self.released = False

    def acquire(self) -> str:
        return "测试防睡眠已启用"

    def release(self) -> None:
        self.released = True


class _FakeProcess:
    pid = 4321

    def __init__(self) -> None:
        self.stdout = io.StringIO(
            '{"type":"progress","current":2,"limit":null,"phase":"processing"}\n'
            '{"type":"status","message":"正在处理第 2 只…"}\n'
        )

    def poll(self) -> None:
        return None

    def wait(self) -> int:
        return 0

    def terminate(self) -> None:
        return None


class _DisconnectedProcess:
    pid = 9876

    def __init__(self) -> None:
        self.stdout = io.StringIO(
            "MCP request failed: <urlopen error [Errno 65] No route to host>\n"
        )

    def poll(self) -> None:
        return None

    def wait(self) -> int:
        return 1

    def terminate(self) -> None:
        return None


class BackgroundBatchRunnerTests(unittest.TestCase):
    def test_worker_uses_its_own_interpreter(self) -> None:
        command = worker_command("rename")
        self.assertEqual(command[0], os.sys.executable)
        self.assertEqual(command[-2:], ["--mode", "rename"])

    def test_runner_writes_durable_log_and_finished_state(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            awake = _FakeAwake()
            calls: list[tuple[object, object]] = []

            def popen(command, **kwargs):  # type: ignore[no-untyped-def]
                calls.append((command, kwargs))
                return _FakeProcess()

            code = run_background_batch(
                "rename",
                root=root,
                environment={
                    "POGO_BACKGROUND_LOG": str(root / "worker.log"),
                    "POGO_BATCH_STATE": str(root / "state.json"),
                },
                popen=popen,
                awake_factory=lambda: awake,  # type: ignore[arg-type]
            )

            self.assertEqual(code, 0)
            self.assertTrue(awake.released)
            self.assertEqual(calls[0][0], worker_command("rename"))
            state = json.loads((root / "state.json").read_text(encoding="utf-8"))
            self.assertEqual(state["status"], "finished")
            self.assertEqual(state["exit_code"], 0)
            self.assertEqual(state["progress"]["current"], 2)
            self.assertEqual(state["progress"]["verification"]["completed"], 0)
            log = (root / "worker.log").read_text(encoding="utf-8")
            self.assertIn("后台批量工作进程已启动", log)
            self.assertIn("后台任务正常结束", log)

    def test_explicit_same_device_handoff_keeps_display_counts(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            code = run_background_batch(
                "rename",
                root=root,
                environment={
                    "POGO_BACKGROUND_LOG": str(root / "worker.log"),
                    "POGO_BATCH_STATE": str(root / "state.json"),
                    "POGO_LIVE_ACTIVITY_PATH": str(root / "activity.json"),
                    "POGO_INITIAL_PROGRESS": json.dumps(
                        {"renamed": 120, "skipped": 122, "scanned": 0, "unreadable": 0}
                    ),
                },
                popen=lambda *_args, **_kwargs: _FakeProcess(),
                awake_factory=_FakeAwake,
            )

            self.assertEqual(code, 0)
            state = json.loads((root / "state.json").read_text(encoding="utf-8"))
            activity = json.loads((root / "activity.json").read_text(encoding="utf-8"))
            self.assertEqual(state["progress"]["current"], 244)
            self.assertEqual(state["progress"]["renamed"], 120)
            self.assertEqual(state["progress"]["skipped"], 122)
            self.assertTrue(state["progress"]["verification"]["passed"])
            self.assertEqual(activity["progress"]["current"], 244)
            self.assertEqual(activity["progress"]["renamed"], 120)

    def test_handoff_counts_reject_invalid_values(self) -> None:
        with self.assertRaises(ValueError):
            _initial_progress_counts({"POGO_INITIAL_PROGRESS": '{"renamed": -1}'})
        with self.assertRaises(ValueError):
            _initial_progress_counts({"POGO_INITIAL_PROGRESS": '{"renamed": true}'})

    def test_active_state_requires_a_live_runner(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "state.json"
            path.write_text(
                json.dumps({"status": "running", "pid": os.getpid()}),
                encoding="utf-8",
            )
            self.assertTrue(background_run_is_active(path))
            path.write_text(
                json.dumps({"status": "finished", "pid": os.getpid()}),
                encoding="utf-8",
            )
            self.assertFalse(background_run_is_active(path))

    def test_waiting_for_mcp_is_an_active_detached_task(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "state.json"
            path.write_text(
                json.dumps({"status": "waiting_for_mcp", "pid": os.getpid()}),
                encoding="utf-8",
            )
            self.assertTrue(background_run_is_active(path))

    def test_runner_waits_for_mcp_before_starting_worker(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            awake = _FakeAwake()
            calls: list[tuple[object, object]] = []
            checks = iter((False, True))

            def popen(command, **kwargs):  # type: ignore[no-untyped-def]
                calls.append((command, kwargs))
                return _FakeProcess()

            code = run_background_batch(
                "rename",
                root=root,
                environment={
                    "POGO_BACKGROUND_LOG": str(root / "worker.log"),
                    "POGO_BATCH_STATE": str(root / "state.json"),
                    "IPHONE_MCP_HEALTH_URL": "http://device/health",
                },
                popen=popen,
                awake_factory=lambda: awake,  # type: ignore[arg-type]
                health_check=lambda _url: next(checks),
                sleep=lambda _seconds: None,
            )

            self.assertEqual(code, 0)
            self.assertEqual(len(calls), 1)
            log = (root / "worker.log").read_text(encoding="utf-8")
            self.assertIn("暂时不可连接", log)
            self.assertIn("连接已恢复", log)

    def test_only_transport_errors_are_reconnectable(self) -> None:
        self.assertTrue(_is_recoverable_mcp_disconnect(["URLError: Connection refused"]))
        self.assertTrue(
            _is_recoverable_mcp_disconnect(
                ["MCP request failed: <urlopen error [Errno 65] No route to host>"]
            )
        )
        self.assertFalse(_is_recoverable_mcp_disconnect(["当前不是详情页"] ))

    def test_transport_disconnect_waits_before_restarting_worker(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            awake = _FakeAwake()
            sleeps: list[float] = []
            processes = iter((_DisconnectedProcess(), _FakeProcess()))

            code = run_background_batch(
                "rename",
                root=root,
                environment={
                    "POGO_BACKGROUND_LOG": str(root / "worker.log"),
                    "POGO_BATCH_STATE": str(root / "state.json"),
                    "IPHONE_MCP_HEALTH_URL": "http://device/health",
                },
                popen=lambda *_args, **_kwargs: next(processes),
                awake_factory=lambda: awake,  # type: ignore[arg-type]
                health_check=lambda _url: True,
                sleep=sleeps.append,
            )

            self.assertEqual(code, 0)
            self.assertEqual(sleeps, [5.0])
            log = (root / "worker.log").read_text(encoding="utf-8")
            self.assertIn("传输恢复前等待 5 秒", log)

    def test_stop_request_signals_live_runner(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "state.json"
            path.write_text(
                json.dumps({"status": "running", "pid": os.getpid()}),
                encoding="utf-8",
            )
            with patch(
                "pogo_iphone_renamer.background_batch_runner.os.kill"
            ) as kill:
                # The active check uses signal 0 first, then the safe stop signal.
                kill.side_effect = [None, None]
                self.assertTrue(request_background_stop(path))
            self.assertEqual(kill.call_args_list[-1].args[0], os.getpid())


if __name__ == "__main__":
    unittest.main()
