#!/usr/bin/env python3
"""Run a command under a bounded wall-clock timeout.

Usage:
    python3 Tools/run-with-timeout.py [--label LABEL] [--phase build|test]
        [--timeout SECONDS] [--tier TIER] -- COMMAND [ARGS...]

The command is executed without a shell in its own session/process group so a
timeout can terminate the whole process tree (child and any descendants).  For
convenience the ``--`` separator may be omitted when the command is the first
non-option argument.

Timeout resolution order (first match wins):
  1. Explicit ``--timeout SECONDS``.
  2. Tier environment variable ``KEYKEY_TIMEOUT_<TIER_UPPER_SNAKE>`` when
     ``--tier`` is supplied (for example ``--tier swift-tests`` reads
     ``KEYKEY_TIMEOUT_SWIFT_TESTS``).
  3. Phase environment variable: ``KEYKEY_BUILD_TIMEOUT_SECONDS`` for
     ``--phase build`` or ``KEYKEY_TEST_TIMEOUT_SECONDS`` for ``--phase test``.
  4. Built-in phase defaults: 900s for build, 300s for test.

All values must be finite positive numbers; invalid/zero values fail visibly
(exit 2) instead of silently falling back.

Exit codes:
  * the child's exit code (signals are reported as 128 + signal number);
  * 124 when the timeout expires and the process group is terminated;
  * 127 when the command cannot be found, 126 when it cannot be executed;
  * 2 for usage/configuration errors.
"""

from __future__ import annotations

import math
import os
import re
import signal
import subprocess
import sys
import time
from typing import Mapping, Sequence

DEFAULT_TEST_TIMEOUT = 300.0
DEFAULT_BUILD_TIMEOUT = 900.0
KILL_GRACE_SECONDS = 5.0
TIMEOUT_EXIT_CODE = 124

USAGE = """usage: python3 Tools/run-with-timeout.py [--label LABEL] [--phase build|test]
       [--timeout SECONDS] [--tier TIER] -- COMMAND [ARGS...]
"""


class UsageError(Exception):
    """Raised for invalid command-line usage or timeout configuration."""


class WrapperInterrupted(Exception):
    """Raised from a signal handler when the wrapper itself is interrupted."""

    def __init__(self, signum: int) -> None:
        super().__init__(f"wrapper interrupted by signal {signum}")
        self.signum = signum


def _raise_wrapper_interrupted(signum: int, _frame: object) -> None:
    raise WrapperInterrupted(signum)


class ParsedArgs:
    def __init__(
        self,
        *,
        label: str | None,
        phase: str,
        timeout: str | None,
        tier: str | None,
        command: list[str],
    ) -> None:
        self.label = label
        self.phase = phase
        self.timeout = timeout
        self.tier = tier
        self.command = command


def _parse_positive_number(raw: object, source: str) -> float:
    if isinstance(raw, bool):
        raise UsageError(f"{source} must be a finite positive number, got {raw!r}")
    if isinstance(raw, str):
        text = raw.strip()
        if not text:
            raise UsageError(f"{source} must be a finite positive number, got empty value")
    else:
        text = str(raw)
    try:
        value = float(text)
    except ValueError:
        raise UsageError(
            f"{source} must be a finite positive number, got {raw!r}"
        ) from None
    if not math.isfinite(value) or value <= 0:
        raise UsageError(f"{source} must be a finite positive number, got {raw!r}")
    return value


def _tier_env_name(tier: str) -> str:
    normalized = re.sub(r"[^A-Za-z0-9]+", "_", tier).strip("_").upper()
    return f"KEYKEY_TIMEOUT_{normalized}"


def resolve_timeout(
    explicit: str | None,
    phase: str,
    tier: str | None = None,
    environ: Mapping[str, str] | None = None,
) -> float:
    """Resolve the effective timeout in seconds according to the documented order."""
    if phase not in ("build", "test"):
        raise UsageError(f"--phase must be 'build' or 'test', got {phase!r}")

    if explicit is not None:
        return _parse_positive_number(explicit, "--timeout")

    env: Mapping[str, str] = os.environ if environ is None else environ
    if tier:
        tier_name = _tier_env_name(tier)
        if tier_name in env:
            return _parse_positive_number(env[tier_name], tier_name)

    phase_name = (
        "KEYKEY_BUILD_TIMEOUT_SECONDS"
        if phase == "build"
        else "KEYKEY_TEST_TIMEOUT_SECONDS"
    )
    if phase_name in env:
        return _parse_positive_number(env[phase_name], phase_name)

    return DEFAULT_BUILD_TIMEOUT if phase == "build" else DEFAULT_TEST_TIMEOUT


def parse_args(argv: Sequence[str]) -> ParsedArgs:
    label: str | None = None
    phase = "test"
    timeout: str | None = None
    tier: str | None = None
    command: list[str] = []

    options_with_values = {"--label", "--phase", "--timeout", "--tier"}
    i = 0
    while i < len(argv):
        token = argv[i]
        if token == "--":
            command = list(argv[i + 1 :])
            break
        if token in ("-h", "--help"):
            print(USAGE, end="", file=sys.stdout)
            raise SystemExit(0)
        if token.startswith("--") and "=" in token:
            name, value = token.split("=", 1)
            if name not in options_with_values:
                raise UsageError(f"unknown option: {name}")
            i += 1
        elif token in options_with_values:
            if i + 1 >= len(argv):
                raise UsageError(f"option {token} requires a value")
            name = token
            value = argv[i + 1]
            i += 2
        elif token.startswith("-") and token != "-":
            raise UsageError(f"unknown option: {token}")
        else:
            # Accept a command without an explicit "--" separator once the
            # options are finished; everything after the command belongs to it.
            command = list(argv[i:])
            break

        if name == "--label":
            label = value
        elif name == "--phase":
            phase = value
        elif name == "--timeout":
            timeout = value
        elif name == "--tier":
            tier = value

        if token == "--":
            break

    if phase not in ("build", "test"):
        raise UsageError(f"--phase must be 'build' or 'test', got {phase!r}")
    if not command:
        raise UsageError("missing command to run (use '-- COMMAND [ARGS...]')")
    return ParsedArgs(
        label=label,
        phase=phase,
        timeout=timeout,
        tier=tier,
        command=command,
    )


def _format_seconds(value: float) -> str:
    if float(value).is_integer():
        return str(int(value))
    return f"{value:g}"


def _killpg(pid: int, sig: int) -> None:
    try:
        os.killpg(pid, sig)
    except (ProcessLookupError, PermissionError):
        pass


def _terminate_process_group(proc: subprocess.Popen[bytes]) -> None:
    pgid = proc.pid
    _killpg(pgid, signal.SIGTERM)
    try:
        proc.wait(timeout=KILL_GRACE_SECONDS)
    except subprocess.TimeoutExpired:
        pass
    # Always clean up any remaining members of the process group (for example
    # grandchildren that outlived a child which exited after SIGTERM).
    _killpg(pgid, signal.SIGKILL)
    try:
        proc.wait(timeout=KILL_GRACE_SECONDS)
    except subprocess.TimeoutExpired:
        try:
            proc.kill()
        except OSError:
            pass
        proc.wait()


def normalize_returncode(returncode: int) -> int:
    if returncode < 0:
        return 128 + (-returncode)
    return returncode


def run_command(args: ParsedArgs) -> int:
    label = args.label or os.path.basename(args.command[0]) or "command"
    try:
        timeout_seconds = resolve_timeout(args.timeout, args.phase, args.tier)
    except UsageError as exc:
        print(f"[ERROR] {exc}", file=sys.stderr)
        return 2

    handled_signals = (signal.SIGINT, signal.SIGTERM)
    previous_handlers: dict[int, object] = {}
    pending_signal: int | None = None
    waiting = False

    def on_signal(signum: int, _frame: object) -> None:
        nonlocal pending_signal
        pending_signal = signum
        if waiting:
            raise WrapperInterrupted(signum)

    def ignore_signals_during_cleanup() -> None:
        for sig in handled_signals:
            try:
                signal.signal(sig, signal.SIG_IGN)
            except (OSError, ValueError):
                pass

    def restore_handlers() -> None:
        for sig, handler in previous_handlers.items():
            try:
                signal.signal(sig, handler)
            except (OSError, ValueError):
                pass

    # Install handlers before starting the child so a signal arriving between Popen and
    # wait() is recorded and handled by the cleanup path once waiting begins.
    for sig in handled_signals:
        previous_handlers[sig] = signal.getsignal(sig)
        signal.signal(sig, on_signal)

    try:
        try:
            proc = subprocess.Popen(args.command, start_new_session=True)
        except FileNotFoundError:
            print(
                f"[ERROR] run-with-timeout: command not found: {args.command[0]}",
                file=sys.stderr,
            )
            return 127
        except PermissionError:
            print(
                f"[ERROR] run-with-timeout: command not executable: {args.command[0]}",
                file=sys.stderr,
            )
            return 126
        except OSError as exc:
            print(
                f"[ERROR] run-with-timeout: failed to start {args.command[0]}: {exc}",
                file=sys.stderr,
            )
            return 126

        try:
            waiting = True
            if pending_signal is not None:
                raise WrapperInterrupted(pending_signal)
            returncode = proc.wait(timeout=timeout_seconds)
        except subprocess.TimeoutExpired:
            ignore_signals_during_cleanup()
            _terminate_process_group(proc)
            print(
                f"[TIMEOUT] {label} exceeded {_format_seconds(timeout_seconds)}s "
                f"(phase={args.phase}); terminated process group {proc.pid}",
                file=sys.stderr,
                flush=True,
            )
            return TIMEOUT_EXIT_CODE
        except WrapperInterrupted as exc:
            ignore_signals_during_cleanup()
            _terminate_process_group(proc)
            return 128 + exc.signum
        except KeyboardInterrupt:
            ignore_signals_during_cleanup()
            _terminate_process_group(proc)
            return 128 + signal.SIGINT
        return normalize_returncode(returncode)
    finally:
        restore_handlers()


def main(argv: Sequence[str] | None = None) -> int:
    if argv is None:
        argv = sys.argv[1:]
    try:
        args = parse_args(argv)
    except UsageError as exc:
        print(f"[ERROR] {exc}", file=sys.stderr)
        print(USAGE, file=sys.stderr, end="")
        return 2
    return run_command(args)


if __name__ == "__main__":
    sys.exit(main())
