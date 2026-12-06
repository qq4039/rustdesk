#!/usr/bin/env python3
"""Real type check for the RustDesk Flutter sources.

The original `dart_syntax_check.py` only tokenised the files, which catches
neither type errors nor null-safety violations.  Those only surfaced in CI,
costing a full ~40 minute Android build per attempt.

This script runs the real Dart analyser against the given paths.  It needs a
Flutter SDK (the Dart SDK alone cannot resolve `package:flutter/...`).

Usage:
    python flutter_analyze.py <path> [<path> ...]

Environment:
    FLUTTER_BIN   path to the `flutter` executable (default: `flutter` on PATH)
    PUB_HOSTED_URL / FLUTTER_STORAGE_BASE_URL
                  optional mirrors, e.g. https://pub.flutter-io.cn
"""

import os
import subprocess
import sys
from pathlib import Path


def find_flutter() -> str:
    env = os.environ.get('FLUTTER_BIN')
    if env and Path(env).exists():
        return env
    # A Flutter SDK unpacked next to the repo, e.g. /tmp/flutter/bin/flutter
    for cand in (
        Path('/tmp/flutter/bin/flutter'),
        Path('/tmp/flutter/bin/flutter.bat'),
        Path('C:/flutter/bin/flutter.bat'),
    ):
        if cand.exists():
            return str(cand)
    return 'flutter'


def main() -> int:
    targets = sys.argv[1:]
    if not targets:
        print(__doc__)
        return 2

    flutter = find_flutter()
    # The Windows SDK ships flutter.bat; POSIX systems ship the shell script.
    if os.name == 'nt' and not flutter.endswith('.bat'):
        flutter += '.bat'

    cmd = [flutter, 'analyze', '--no-fatal-infos'] + targets
    print('[analyze] ' + ' '.join(cmd), flush=True)
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True,
                              encoding='utf-8', errors='replace')
    except FileNotFoundError:
        print('ERROR: flutter not found. Set FLUTTER_BIN to the SDK path.',
              file=sys.stderr)
        return 3

    out = (proc.stdout or '') + (proc.stderr or '')
    print(out.strip())

    # flutter analyze exits 0 even with errors when --no-fatal-infos is used
    # for infos only; errors still set a non-zero code.  Additionally scan the
    # output for error lines so we fail loudly either way.
    has_error = any('error -' in line or ' error - ' in line
                     for line in out.splitlines())
    if proc.returncode != 0 or has_error:
        print('\nRESULT: FAILED (errors present)', file=sys.stderr)
        return 1
    print('\nRESULT: OK (no errors)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
