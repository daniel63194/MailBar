#!/bin/bash
# Runs the automated tests. They use made-up mail only and never talk to Mail.
set -euo pipefail
cd "$(dirname "$0")"
# The extra folders keep everything SwiftPM writes inside .build/.
swift test --disable-sandbox --scratch-path .build/spm \
	--cache-path .build/spm-home/cache --config-path .build/spm-home/config --security-path .build/spm-home/security "$@"
