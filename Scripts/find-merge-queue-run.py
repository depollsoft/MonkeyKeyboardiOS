#!/usr/bin/env python3
"""Find the merge queue CI run that already tested the commit now on main.

The merge queue tests the exact commit it later pushes to main, so a passing
run for that SHA means delivery can skip repeating CI and reuse its archive.
Writes `merge-queue-run-id` and `archive-run-id` to GITHUB_OUTPUT. Either is
empty when nothing can be reused, which makes the caller run CI or build the
archive itself, so every failure here is safe.
"""

import json
import os
import sys
import time
import urllib.parse
import urllib.request

WORKFLOW = "ci.yml"
POLL_SECONDS = 5
MAX_WAIT_SECONDS = 60


def get_json(path, token, urlopen=urllib.request.urlopen):
    request = urllib.request.Request(
        f"https://api.github.com/{path}",
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
        },
    )
    with urlopen(request, timeout=15) as response:
        return json.loads(response.read())


def matching_runs(repo, sha, fetch):
    query = urllib.parse.urlencode({"head_sha": sha, "event": "merge_group", "per_page": 100})
    data = fetch(f"repos/{repo}/actions/workflows/{WORKFLOW}/runs?{query}")
    # Recheck the filters: skipping tests must not depend on the query alone.
    return [
        run
        for run in data["workflow_runs"]
        if run["head_sha"] == sha
        and run["event"] == "merge_group"
        and run["head_repository"]["full_name"] == repo
    ]


def find_passing_run(repo, sha, fetch, sleep=time.sleep):
    """Return the run ID, waiting briefly for a run that is still finishing.

    The queue merges when the CI check passes, moments before the run closes.
    """
    for attempt in range(MAX_WAIT_SECONDS // POLL_SECONDS + 1):
        if attempt:
            sleep(POLL_SECONDS)
        runs = matching_runs(repo, sha, fetch)
        for run in runs:
            if run["status"] == "completed" and run["conclusion"] == "success":
                return str(run["id"])
        if all(run["status"] == "completed" for run in runs):
            return ""
    return ""


def has_archive(repo, run_id, name, fetch):
    data = fetch(f"repos/{repo}/actions/runs/{run_id}/artifacts?per_page=100")
    return any(a["name"] == name and not a["expired"] for a in data["artifacts"])


def resolve(repo, sha, artifact_name, fetch, sleep=time.sleep):
    run_id = archive_run_id = ""
    try:
        run_id = find_passing_run(repo, sha, fetch, sleep)
        if run_id and has_archive(repo, run_id, artifact_name, fetch):
            archive_run_id = run_id
    except Exception as error:  # pylint: disable=broad-except
        print(f"::warning::Merge queue lookup failed: {error}", file=sys.stderr)
    return run_id, archive_run_id


def main():
    token = os.environ["GH_TOKEN"]
    run_id, archive_run_id = resolve(
        os.environ["GITHUB_REPOSITORY"],
        os.environ["GITHUB_SHA"],
        os.environ["ARTIFACT_NAME"],
        lambda path: get_json(path, token),
    )
    print(f"Passing merge queue run: {run_id or 'none, running CI'}")
    print(f"Reusable archive: {'yes' if archive_run_id else 'no, building one'}")
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.write(f"merge-queue-run-id={run_id}\narchive-run-id={archive_run_id}\n")


if __name__ == "__main__":
    main()
