#!/usr/bin/env python3
"""Unit tests for Scripts/report-xcresult.py."""

import importlib.util
import tempfile
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).resolve().with_name("report-xcresult.py")
SPEC = importlib.util.spec_from_file_location("report_xcresult", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class ReportXCResultTests(unittest.TestCase):
    def test_format_report_includes_failures_and_slowest_tests(self):
        summary = {
            "result": "Failed",
            "totalTestCount": 3,
            "passedTests": 2,
            "failedTests": 1,
            "skippedTests": 0,
            "startTime": 100.0,
            "finishTime": 112.5,
            "testFailures": [
                {
                    "targetName": "KeyboardUITests",
                    "testName": "testSwipeAlternativesAndDelete()",
                    "testIdentifierString": "KeyboardUITests/testSwipeAlternativesAndDelete()",
                    "failureText": "XCTAssertEqual failed: (\"To\") is not equal to (\"Too\")",
                }
            ],
        }
        tests_payload = {
            "testNodes": [
                {
                    "nodeType": "UI test bundle",
                    "name": "KeyboardUITests",
                    "children": [
                        {
                            "nodeType": "Test Suite",
                            "name": "KeyboardUITests",
                            "children": [
                                {
                                    "nodeType": "Test Case",
                                    "name": "testFast()",
                                    "nodeIdentifier": "KeyboardUITests/testFast()",
                                    "result": "Passed",
                                    "durationInSeconds": 0.4,
                                },
                                {
                                    "nodeType": "Test Case",
                                    "name": "testSlow()",
                                    "nodeIdentifier": "KeyboardUITests/testSlow()",
                                    "result": "Passed",
                                    "durationInSeconds": 9.25,
                                },
                                {
                                    "nodeType": "Test Case",
                                    "name": "testSwipeAlternativesAndDelete()",
                                    "nodeIdentifier": "KeyboardUITests/testSwipeAlternativesAndDelete()",
                                    "result": "Failed",
                                    "durationInSeconds": 3.1,
                                },
                            ],
                        }
                    ],
                }
            ]
        }

        console, markdown = MODULE.format_report(summary, tests_payload, label="UI Tests", top_n=2)
        self.assertIn("UI Tests: Failed (2/3 passed, 1 failed, 0 skipped in 12.5s)", console)
        self.assertIn("XCTAssertEqual failed", console)
        self.assertIn("9.25s [Passed] KeyboardUITests/testSlow()", console)
        self.assertIn("3.10s [Failed] KeyboardUITests/testSwipeAlternativesAndDelete()", console)
        self.assertNotIn("testFast()", console)
        self.assertIn("### UI Tests: Failed", markdown)
        self.assertIn("`KeyboardUITests/testSwipeAlternativesAndDelete()`", markdown)

    def test_passing_log_fast_path_skips_xcresulttool(self):
        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "unit.log"
            log_path.write_text(
                "\n".join(
                    [
                        "Test Suite 'KeyboardTests' started at 2026-12-19 00:51:35.910",
                        "Test Case '-[KeyboardTests.SwipeTests testFast]' passed (0.120 seconds).",
                        "Test Case '-[KeyboardTests.SwipeTests testFlaky]' failed (1.000 seconds).",
                        "Test Case '-[KeyboardTests.SwipeTests testFlaky]' passed (1.500 seconds).",
                    ]
                ),
                encoding="utf-8",
            )
            called = []

            def fail_if_called(subcommand, bundle_path):
                called.append((subcommand, bundle_path))
                raise AssertionError("xcresulttool should not run on passing logs")

            result = MODULE.summarize(
                Path(tmp) / "Missing.xcresult",
                label="Unit Tests",
                log_path=log_path,
                exit_status=0,
                xcresult_runner=fail_if_called,
            )
            self.assertIsNotNone(result)
            console, markdown = result
            self.assertEqual(called, [])
            self.assertIn("Unit Tests: Passed (2/2 passed, 0 failed, 0 skipped in 2.6s)", console)
            self.assertIn("2.50s [Passed] KeyboardTests.SwipeTests/testFlaky (2 attempts)", console)
            self.assertIn("### Unit Tests: Passed", markdown)

    def test_parallel_catalyst_log_lines_parse_cleanly(self):
        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "parallel.log"
            log_path.write_text(
                "\n".join(
                    [
                        "Test case 'SwipeTests.testFast()' passed on 'My Mac (Mac Catalyst)' (0.250 seconds)",
                        "Test case 'CompletionTests.testSlow()' passed on 'My Mac (Mac Catalyst)' (4.100 seconds)",
                    ]
                ),
                encoding="utf-8",
            )
            result = MODULE.summarize(
                Path(tmp) / "Missing.xcresult",
                label="Unit Tests (Mac Catalyst)",
                log_path=log_path,
                exit_status=0,
            )
            self.assertIsNotNone(result)
            console, _ = result
            self.assertIn("Unit Tests (Mac Catalyst): Passed (2/2 passed, 0 failed, 0 skipped in 4.3s)", console)
            self.assertIn("4.10s [Passed] CompletionTests.testSlow()", console)

    def test_parallel_case_split_by_xcodebuild_diagnostics(self):
        first = "Test case 'SwipeTests.testFast()' passed on 'My Mac (123)' (0.250 seconds)"
        last = "Test case 'SwipeTests.testSlow()' passed on 'My Mac (124)' (4.100 seconds)"
        stamp = "2026-12-25 22:07:22.599 xcodebuild[123:456] [MT] IDETestOperationsObserverDebug: "
        diagnostics = (
            stamp + "33.313 elapsed -- Testing started completed.\n"
            + stamp + "0.000 sec, +0.000 sec -- start\n"
            + stamp + "33.313 sec, +33.313 sec -- end\n\n"
            "Test session results, code coverage, and logs:\n\t/tmp/Unit Tests.xcresult\n\n"
            "** TEST EXECUTE SUCCEEDED **\n\n"
        )
        expected = MODULE.parse_log_cases(first + "\n" + last)
        self.assertEqual([case["id"] for case in expected], ["SwipeTests.testFast()", "SwipeTests.testSlow()"])
        self.assertEqual(MODULE.parse_log_cases(first + "\n" + diagnostics + last), expected)
        for split in (1, 23, 44, len(last) - 2):
            with self.subTest(split=split):
                log = first + "\n" + last[:split] + diagnostics + last[split:]
                self.assertEqual(MODULE.parse_log_cases(log), expected)

    def test_failure_without_xcresult_surfaces_build_errors_from_log(self):
        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "fail.log"
            log_path.write_text(
                "Compiling Foo.swift\n/repo/Foo.swift:12:5: error: cannot find 'bar' in scope\n** BUILD FAILED **\n",
                encoding="utf-8",
            )
            result = MODULE.summarize(
                Path(tmp) / "Missing.xcresult",
                label="Unit Tests",
                log_path=log_path,
                exit_status=65,
            )
            self.assertIsNotNone(result)
            console, markdown = result
            self.assertIn("Unit Tests: Failed (no test cases executed)", console)
            self.assertIn("error: cannot find 'bar' in scope", console)
            self.assertIn("**Log diagnostics:**", markdown)
            self.assertIn("error: cannot find 'bar' in scope", markdown)

    def test_xcresult_failure_without_test_failures_includes_log_diagnostics_in_markdown(self):
        with tempfile.TemporaryDirectory() as tmp:
            bundle = Path(tmp) / "Empty.xcresult"
            bundle.mkdir()
            log_path = Path(tmp) / "crash.log"
            log_path.write_text(
                "Testing failed:\n\tKeyboardUITests-Runner encountered an error: Timed out waiting for AX\n",
                encoding="utf-8",
            )

            def fake_xcresult(subcommand, _bundle_path):
                if subcommand == "summary":
                    return {
                        "result": "Failed",
                        "totalTestCount": 0,
                        "passedTests": 0,
                        "failedTests": 0,
                        "skippedTests": 0,
                        "testFailures": [],
                    }
                return {"testNodes": []}

            result = MODULE.summarize(
                bundle,
                label="UI Tests",
                log_path=log_path,
                exit_status=65,
                xcresult_runner=fake_xcresult,
            )
            self.assertIsNotNone(result)
            console, markdown = result
            self.assertIn("Log diagnostics:", console)
            self.assertIn("Testing failed:", console)
            self.assertIn("Timed out waiting for AX", console)
            self.assertIn("**Log diagnostics:**", markdown)
            self.assertIn("Testing failed:", markdown)
            self.assertIn("Timed out waiting for AX", markdown)


if __name__ == "__main__":
    unittest.main()
