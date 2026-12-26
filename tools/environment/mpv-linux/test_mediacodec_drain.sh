#!/usr/bin/env bash
# Pass the patched libavcodec/mediacodecdec.c to run its receive loop on the host.
# Without patch 0016 the first case reports the hang.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source=${1:?Pass the path to the patched libavcodec/mediacodecdec.c}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$source" >"$work/drain_functions.inc" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
for name in ('quest_mediacodec_receive', 'quest_mediacodec_drain', 'mediacodec_receive_frame', 'mediacodec_decode_flush'):
    found = re.search(r'^static (?:int|void) ' + name + r'\(.*?^}\n', text, re.M | re.S)
    if found: print(found.group(0))
    elif name != 'quest_mediacodec_drain': sys.exit('missing ' + name)
PY
gcc -std=c11 -D_GNU_SOURCE -Wall -Wextra -Werror -I"$work" "$here/test_mediacodec_drain.c" -o "$work/test"
"$work/test"
