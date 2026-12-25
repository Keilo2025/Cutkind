#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
source "$(dirname "$0")/qt-test-env.sh" "$1"
mkdir -p "$2"
exec "$1" --ui-test "$(mktemp -d "$2/run.XXXXXX")" graphics
