#!/bin/bash
# PC side: copy the test streams (~/a5-reflash/mfc-test, made with ffmpeg testsrc2, not in git) to the phone's /tmp and run the decode regression.
PH=${PH:-user@172.16.42.1}; D=$HOME/a5-reflash/mfc-test
for f in $D/*.mp4 $D/*.webm; do [ -f "$f" ] && cat "$f" | ssh $PH "mkdir -p /tmp/mfc-test; cat > /tmp/mfc-test/$(basename $f)"; done
cat "$(dirname "$0")/mfc-decode-test-phone.sh" | ssh $PH 'cat > /tmp/mfc-decode-test.sh; echo 147147 | sudo -S -p "" bash /tmp/mfc-decode-test.sh'
