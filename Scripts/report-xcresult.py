#!/usr/bin/env python3
"""Print per-test timings and exact failure messages from xcodebuild logs / .xcresult."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

TEST_CASE_RE = re.compile(
    r"Test [Cc]ase '-\[([^\]]+)\]' (passed|failed|skipped)(?: on '[^']*')? \(([0-9.]+) seconds\)\.?"
    r"|Test [Cc]ase '([^']+)' (passed|failed|skipped)(?: on '[^']*')? \(([0-9.]+) seconds\)\.?"
)
# Catalyst's buffered stdout can be interrupted mid-case by xcodebuild's
# stderr summary when the streams are combined. Only rejoin a complete case.
OBSERVER_SUMMARY_RE = re.compile(
    r"(?m)^(T.*?)\d{4}-\d\d-\d\d [\d:.]+ xcodebuild\[\d+:\d+\] \[MT\] IDETestOperationsObserverDebug:.*\n"
    r"(?:[^\n]*IDETestOperationsObserverDebug:[^\n]*\n)*"
    r"\nTest session results, code coverage, and logs:\n[^\n]*\.xcresult\n\n"
    r"\*\* TEST EXECUTE SUCCEEDED \*\*\n\n([^\n]*)"
)
ERROR_LINE_RE = re.compile(
    r"(?:: error: |xcodebuild: error:|Testing failed:|Failing tests:|\*\* TEST .*FAILED \*\*|\*\* BUILD FAILED \*\*)"
)
ERROR_HEADING_RE = re.compile(r"(?:Testing failed:|Failing tests:)\s*$")


def run_xcresulttool(subcommand: str, bundle_path: Path) -> dict:
    proc = subprocess.run(
        [
            "xcrun",
            "xcresulttool",
            "get",
            "test-results",
            subcommand,
            "--path",
            str(bundle_path),
            "--compact",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"xcresulttool {subcommand} failed ({proc.returncode}): {proc.stderr.strip()}"
        )
    return json.loads(proc.stdout)


def parse_log_cases(log_text: str) -> list[dict]:
    def rejoin(match: re.Match) -> str:
        line = match[1] + match[2]
        return line if TEST_CASE_RE.fullmatch(line) else match[0]

    log_text = OBSERVER_SUMMARY_RE.sub(rejoin, log_text)
    by_id: dict[str, dict] = {}
    for line in log_text.splitlines():
        match = TEST_CASE_RE.search(line)
        if not match:
            continue
        if match.group(1) is not None:
            raw_id = match.group(1).replace(" ", "/")
            outcome = match.group(2)
            duration = float(match.group(3))
        else:
            raw_id = match.group(4)
            outcome = match.group(5)
            duration = float(match.group(6))
        result = {"passed": "Passed", "failed": "Failed", "skipped": "Skipped"}[outcome]
        existing = by_id.get(raw_id)
        if existing is None:
            by_id[raw_id] = {
                "id": raw_id,
                "name": raw_id.split("/")[-1],
                "result": result,
                "duration": duration,
                "attempts": 1,
            }
        else:
            existing["result"] = result
            existing["duration"] += duration
            existing["attempts"] += 1
    return list(by_id.values())


def extract_log_errors(log_text: str, max_lines: int = 40) -> list[str]:
    lines = log_text.splitlines()
    matched: list[str] = []
    capture_indented = False
    for line in lines:
        if ERROR_LINE_RE.search(line):
            matched.append(line)
            capture_indented = bool(ERROR_HEADING_RE.search(line))
        elif capture_indented and line[:1] in (" ", "\t") and line.strip():
            matched.append(line)
        else:
            capture_indented = False
    if matched:
        return matched[-max_lines:]
    return [line for line in lines if line.strip()][-max_lines:]


def collect_test_cases(nodes: list[dict], suite_prefix: list[str] | None = None) -> list[dict]:
    suite_prefix = suite_prefix or []
    cases: list[dict] = []
    for node in nodes:
        node_type = node.get("nodeType")
        name = node.get("name", "")
        children = node.get("children") or []
        if node_type == "Test Case":
            ident = node.get("nodeIdentifier") or "/".join(suite_prefix + [name])
            duration = node.get("durationInSeconds")
            cases.append(
                {
                    "id": ident,
                    "name": name,
                    "result": node.get("result", "Unknown"),
                    "duration": float(duration) if duration is not None else 0.0,
                }
            )
            continue
        next_prefix = suite_prefix
        if node_type in ("Test Suite", "Unit test bundle", "UI test bundle") and name:
            next_prefix = suite_prefix + [name]
        if children:
            cases.extend(collect_test_cases(children, next_prefix))
    return cases


def format_cases_report(
    cases: list[dict],
    failures: list[dict] | None = None,
    *,
    label: str = "Tests",
    result: str | None = None,
    elapsed: float | None = None,
    total: int | None = None,
    passed: int | None = None,
    failed: int | None = None,
    skipped: int | None = None,
    top_n: int = 12,
) -> tuple[str, str]:
    failures = failures or []
    if passed is None:
        passed = sum(1 for c in cases if c["result"] == "Passed")
    if failed is None:
        failed = sum(1 for c in cases if c["result"] == "Failed")
    if skipped is None:
        skipped = sum(1 for c in cases if c["result"] == "Skipped")
    if total is None:
        total = len(cases)
    if result is None:
        result = "Failed" if failed > 0 or failures else "Passed"
    if elapsed is None and cases:
        elapsed = sum(c["duration"] for c in cases)

    elapsed_str = f" in {elapsed:.1f}s" if elapsed is not None else ""
    headline = f"{label}: {result} ({passed}/{total} passed, {failed} failed, {skipped} skipped{elapsed_str})"

    slowest = sorted(cases, key=lambda c: c["duration"], reverse=True)[:top_n]

    lines = [headline]
    if failures:
        lines.append("Failures:")
        for item in failures:
            target = item.get("targetName", "")
            ident = item.get("testIdentifierString") or item.get("testName", "unknown")
            text = (item.get("failureText") or "").strip()
            prefix = f"{target}/" if target and not ident.startswith(target) else ""
            lines.append(f"  - {prefix}{ident}: {text}")

    if slowest:
        lines.append(f"Slowest {len(slowest)} test(s):")
        for case in slowest:
            attempts = case.get("attempts", 1)
            retry_note = f" ({attempts} attempts)" if attempts > 1 else ""
            lines.append(f"  - {case['duration']:6.2f}s [{case['result']}] {case['id']}{retry_note}")

    md_lines = [f"### {headline}"]
    if failures:
        md_lines.append("")
        md_lines.append("**Failures:**")
        for item in failures:
            ident = item.get("testIdentifierString") or item.get("testName", "unknown")
            text = (item.get("failureText") or "").strip().replace("\n", " ")
            md_lines.append(f"- `{ident}`: {text}")
    if slowest:
        md_lines.append("")
        md_lines.append("| Duration | Result | Test |")
        md_lines.append("| ---: | --- | --- |")
        for case in slowest:
            md_lines.append(f"| {case['duration']:.2f}s | {case['result']} | `{case['id']}` |")
    md_lines.append("")

    return "\n".join(lines), "\n".join(md_lines)


def format_report(summary: dict, tests_payload: dict, label: str = "Tests", top_n: int = 12) -> tuple[str, str]:
    start = summary.get("startTime")
    finish = summary.get("finishTime")
    elapsed = (
        (finish - start)
        if (isinstance(start, (int, float)) and isinstance(finish, (int, float)))
        else None
    )
    cases = collect_test_cases(tests_payload.get("testNodes") or [])
    return format_cases_report(
        cases,
        summary.get("testFailures") or [],
        label=label,
        result=summary.get("result", "Unknown"),
        elapsed=elapsed,
        total=summary.get("totalTestCount", len(cases)),
        passed=summary.get("passedTests"),
        failed=summary.get("failedTests"),
        skipped=summary.get("skippedTests"),
        top_n=top_n,
    )


def append_log_diagnostics(console: str, markdown: str, errors: list[str]) -> tuple[str, str]:
    if not errors:
        return console, markdown
    console_out = console + "\nLog diagnostics:\n" + "\n".join(f"  {line}" for line in errors)
    md_out = markdown.rstrip("\n") + "\n\n**Log diagnostics:**\n```text\n" + "\n".join(errors) + "\n```\n"
    return console_out, md_out


def summarize(
    bundle_path: Path,
    label: str = "Tests",
    log_path: Path | None = None,
    exit_status: int = 0,
    xcresult_runner=run_xcresulttool,
) -> tuple[str, str] | None:
    log_text = ""
    if log_path is not None and log_path.is_file():
        log_text = log_path.read_text(encoding="utf-8", errors="replace")

    # Fast path: on passing runs, parse xcodebuild's Test Case lines directly
    # to avoid the ~10-20s xcresulttool overhead.
    if exit_status == 0 and log_text:
        cases = parse_log_cases(log_text)
        if cases:
            return format_cases_report(cases, label=label, result="Passed")

    # Failure or missing log: query xcresulttool for structured failure messages.
    if bundle_path.exists():
        try:
            summary = xcresult_runner("summary", bundle_path)
            tests_payload = xcresult_runner("tests", bundle_path)
            console, markdown = format_report(summary, tests_payload, label=label)
            if exit_status != 0 and not (summary.get("testFailures") or []) and log_text:
                console, markdown = append_log_diagnostics(console, markdown, extract_log_errors(log_text))
            return console, markdown
        except Exception as exc:  # pylint: disable=broad-except
            sys.stderr.write(f"Warning: could not summarize {bundle_path}: {exc}\n")

    if log_text:
        cases = parse_log_cases(log_text)
        if cases:
            console, markdown = format_cases_report(
                cases,
                label=label,
                result="Failed" if exit_status != 0 else "Passed",
            )
            if exit_status != 0:
                console, markdown = append_log_diagnostics(console, markdown, extract_log_errors(log_text))
            return console, markdown
        if exit_status != 0:
            errors = extract_log_errors(log_text)
            if errors:
                console, markdown = append_log_diagnostics(
                    f"{label}: Failed (no test cases executed)",
                    f"### {label}: Failed (no test cases executed)",
                    errors,
                )
                return console, markdown
    return None


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Summarize xcodebuild test logs and .xcresult bundles.")
    parser.add_argument("--log", type=Path, default=None, help="Path to captured xcodebuild output log")
    parser.add_argument("--status", type=int, default=0, help="Exit status of the xcodebuild command")
    parser.add_argument("bundle", type=Path, help="Path to .xcresult bundle")
    parser.add_argument("label", nargs="?", default="Tests", help="Display label for the test suite")
    args = parser.parse_args(argv[1:])

    report = summarize(
        args.bundle,
        label=args.label,
        log_path=args.log,
        exit_status=args.status,
    )
    if report is None:
        return 0
    console_text, markdown_text = report
    print(console_text)
    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_path:
        with open(summary_path, "a", encoding="utf-8") as handle:
            handle.write(markdown_text + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
