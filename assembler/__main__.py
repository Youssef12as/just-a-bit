"""CLI entry point for `python -m assembler`."""

import sys

from .assembler import main

if __name__ == "__main__":
    sys.exit(main())
