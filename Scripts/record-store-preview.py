"""Coordinate the preview test and simctl. Never include a launch, relaunch or home screen."""
import os
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def wait_until(ready, process, timeout, description):
    deadline = time.monotonic() + timeout
    while not ready():
        if process.poll() is not None or time.monotonic() >= deadline:
            raise RuntimeError(f"Failed waiting for {description}")
        time.sleep(0.04)


def stop(process, sig):
    if process.poll() is None:
        process.send_signal(sig)
    try:
        return process.wait(timeout=10)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()
        raise


def record(udid, scene, folder, test):
    movie = folder / f"{scene}.mov"
    log = folder / f"{scene}.log"
    with log.open("w") as stream:
        recorder = subprocess.Popen([
            "xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", "--mask=ignored", movie,
        ], stderr=stream)
        try:
            wait_until(lambda: "Recording started" in log.read_text(), recorder, 12, "the first frame")
            time.sleep(0.3)
            (folder / f"{scene}.go").touch()
            wait_until((folder / f"{scene}.done").exists, test, 45, scene)
        finally:
            status = stop(recorder, signal.SIGINT)
        if status or not movie.is_file():
            raise RuntimeError(log.read_text())
        (folder / f"{scene}.stop").touch()


def capture(udid, output, scenes):
    build = Path("build/store-preview").resolve()
    output.mkdir(parents=True, exist_ok=True)
    log = build / f"{output.name}-{scenes[0]}.log"
    with tempfile.TemporaryDirectory(dir=build) as tmp, log.open("w") as stream:
        folder = Path(tmp)
        test = subprocess.Popen([
            "xcodebuild", "test-without-building", "-project", "MonkeyBoard.xcodeproj",
            "-scheme", "KeyboardUITests", "-derivedDataPath", build / "DerivedData",
            "-destination", f"platform=iOS Simulator,id={udid}", "-parallel-testing-enabled", "NO",
            "-collect-test-diagnostics", "never", "-resultBundlePath", folder / "test.xcresult",
            "-only-testing:KeyboardUITests/StoreScreenshots/testPreview",
        ], env=dict(os.environ, TEST_RUNNER_MB_PREVIEW_DIR=tmp, TEST_RUNNER_MB_PREVIEW_SCENES=",".join(scenes)),
            stdout=stream, stderr=subprocess.STDOUT)
        try:
            for scene in scenes:
                wait_until((folder / f"{scene}.ready").exists, test, 120, scene)
                print(f"Recording {output.name} {scene}", flush=True)
                record(udid, scene, folder, test)
            if test.wait(timeout=90):
                raise RuntimeError("XCTest failed")
        except BaseException:
            stop(test, signal.SIGTERM)
            print(f"See {log}", file=sys.stderr)
            raise
        # Keep footage only after every keyboard assertion passed.
        for scene in scenes:
            name = f"{scene}.mov"
            (folder / name).replace(output / name)


if __name__ == "__main__":
    capture(sys.argv[1], Path(sys.argv[2]), sys.argv[3:])
