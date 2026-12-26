import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "find_merge_queue_run", Path(__file__).with_name("find-merge-queue-run.py")
)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

REPO = "owner/repo"
SHA = "a" * 40
NAME = f"ios-unsigned-{SHA}.tar.gz"


def run(**overrides):
    return {
        "id": 7,
        "head_sha": SHA,
        "event": "merge_group",
        "status": "completed",
        "conclusion": "success",
        "head_repository": {"full_name": REPO},
        **overrides,
    }


class FindMergeQueueRunTests(unittest.TestCase):
    def resolve(self, polls, artifacts=()):
        polls = list(polls)
        self.sleeps = []

        def fetch(path):
            if "/artifacts" in path:
                self.assertIn("/runs/7/", path)
                return {"artifacts": list(artifacts)}
            self.assertIn("workflows/ci.yml/runs?", path)
            self.assertIn(SHA, path)
            return {"workflow_runs": polls.pop(0) if len(polls) > 1 else polls[0]}

        return module.resolve(REPO, SHA, NAME, fetch, self.sleeps.append)

    def test_reuses_passing_run_and_archive(self):
        self.assertEqual(self.resolve([[run()]], [{"name": NAME, "expired": False}]), ("7", "7"))
        self.assertEqual(self.sleeps, [])

    def test_missing_or_expired_archive_still_skips_ci(self):
        self.assertEqual(self.resolve([[run()]]), ("7", ""))
        self.assertEqual(self.resolve([[run()]], [{"name": NAME, "expired": True}]), ("7", ""))
        self.assertEqual(self.resolve([[run()]], [{"name": "other", "expired": False}]), ("7", ""))

    def test_never_trusts_failed_or_unrelated_runs(self):
        for bad in (
            {"conclusion": "failure"},
            {"conclusion": "cancelled"},
            {"conclusion": "skipped"},
            {"head_sha": "b" * 40},
            {"event": "pull_request"},
            {"head_repository": {"full_name": "fork/repo"}},
        ):
            with self.subTest(bad):
                self.assertEqual(self.resolve([[run(**bad)]]), ("", ""))
                self.assertEqual(self.sleeps, [])

    def test_direct_push_runs_ci_without_waiting(self):
        self.assertEqual(self.resolve([[]]), ("", ""))
        self.assertEqual(self.sleeps, [])

    def test_waits_for_a_finishing_run(self):
        running = run(status="in_progress", conclusion=None)
        self.assertEqual(self.resolve([[running], [run()]]), ("7", ""))
        self.assertEqual(len(self.sleeps), 1)

    def test_gives_up_on_a_run_that_never_finishes(self):
        self.assertEqual(self.resolve([[run(status="in_progress", conclusion=None)]]), ("", ""))
        self.assertEqual(sum(self.sleeps), module.MAX_WAIT_SECONDS)

    def test_api_errors_fall_back_to_ci(self):
        def fetch(_path):
            raise OSError("offline")

        self.assertEqual(module.resolve(REPO, SHA, NAME, fetch), ("", ""))


if __name__ == "__main__":
    unittest.main()
