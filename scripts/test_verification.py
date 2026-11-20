#!/usr/bin/env python3
"""Run the verification-checker failure tests without executing the complete campaign."""
from pathlib import Path
import subprocess
import sys

from sw_common import ROOT, dispatch_wsl


def main():
    dispatched = dispatch_wsl(Path(__file__).resolve())
    if dispatched is not None:
        return dispatched
    result = subprocess.run([sys.executable, "-B", "-m", "unittest", "discover", "-s", "sim/tb",
                             "-p", "test_verification_tools.py", "-v"], cwd=ROOT, timeout=120)
    return result.returncode


if __name__ == "__main__":
    sys.exit(main())
