"""Run two Flutter hosts together, then reopen both stores in fresh processes."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
ENTRIES = [f"test/fixtures/sync_pair/{name}.dart" for name in ("desktop", "phone")]


def main():
    flutter = shutil.which("flutter")
    if not flutter:
        raise SystemExit("Flutter SDK not found")
    with tempfile.TemporaryDirectory(prefix="venera-sync-pair-") as directory:
        env = {**os.environ, "VENERA_REQUIRE_NATIVE_TEST_LIBRARIES": "1",
               "VENERA_PAIR_DIRECTORY": directory}
        if os.name == "nt" and env.get("VENERA_NATIVE_TEST_DIRECTORY"):
            env["PATH"] = env["VENERA_NATIVE_TEST_DIRECTORY"] + os.pathsep + env["PATH"]
        for phase in ("sync", "reopen"):
            env["VENERA_PAIR_PHASE"] = phase
            subprocess.run(
                [flutter, "test", "--no-pub", "--reporter=expanded", "--concurrency=2", *ENTRIES],
                cwd=ROOT, env=env, check=True,
            )
            # A successful command with an excluded or skipped participant is not a pass.
            for device in ("desktop", "phone"):
                if not (Path(directory) / f"{phase}-{device}").is_file():
                    raise SystemExit(f"Missing {phase} result from {device}")


if __name__ == "__main__":
    main()
