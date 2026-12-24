"""Create local secret files without displaying secret values or replacing keys."""
from __future__ import annotations

import argparse
import base64
import os
import secrets
from pathlib import Path


def initialize(directory: Path):
    names = ("studio_key", "owner_token", "worker_token")
    if any((directory / name).exists() for name in names):
        raise SystemExit("Existing secrets found. Refusing to rotate or overwrite them.")
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    directory.chmod(0o700)
    values = [base64.b64encode(os.urandom(32)).decode(), secrets.token_urlsafe(48), secrets.token_urlsafe(48)]
    for name, value in zip(names, values):
        descriptor = os.open(directory / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o400)
        with os.fdopen(descriptor, "w", encoding="utf-8") as output:
            output.write(value + "\n")
        # Compose bind-mounts the individual file. Parent directory remains 0700;
        # only services explicitly granted this secret can read its mount.
        (directory / name).chmod(0o444)
    print("Created three secret files in the private deployment directory. Values were not printed.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", type=Path, default=Path(__file__).parent / "secrets")
    initialize(parser.parse_args().directory)
