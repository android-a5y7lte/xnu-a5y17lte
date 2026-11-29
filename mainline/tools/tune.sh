#!/bin/bash
# PC side: tune.sh gpu "343000000 449000000 ..." | tune.sh cpu "1586000 1690000 ..."  (phone booted on the m22 test image, USB up)
PH=${PH:-user@172.16.42.1}
case "$1" in
gpu) S=tune-gpu-phone.sh ;; cpu) S=tune-cpu-phone.sh ;; *) echo "usage: $0 gpu|cpu \"freqs\""; exit 2 ;;
esac
cat "$(dirname "$0")/soc-temp.py" | ssh $PH "cat > /tmp/soc-temp.py"
cat "$(dirname "$0")/$S" | ssh $PH "cat > /tmp/$S"
ssh $PH "echo 147147 | sudo -S -p '' sh /tmp/$S $2"
