#!/bin/bash
# Galaxy A5 (2017): try Phosh's compositor on the Mali-T830 for a limited time (EVIDENCE 121). Run on the PC with the phone on m17a, USB up,
# panfrost loaded (gpu-soak.sh start loads it; the fixed module is ~/a5-reflash/panfrost-fixed.ko, edit gpu-soak.sh or insmod by hand).
#   phosh-gpu-test.sh try [seconds]   switch /usr/bin/a5-phosh-session to WLR_RENDERER=gles2 on /dev/dri/renderD128, restart greetd, and after
#                                     [seconds] (default 120) the PHONE ITSELF restores the original script and restarts greetd again (watchdog)
#   phosh-gpu-test.sh restore         restore the original script and restart greetd now
# The original is kept in /home/user/a5-phosh-session.gpu-orig (not /tmp: it must survive a reboot).
set -u
PH=${PH:-user@172.16.42.1}
case "${1:-}" in
try)
	S=${2:-120}
	ssh $PH "echo 147147 | sudo -S -p '' sh -c '
		[ -f /home/user/a5-phosh-session.gpu-orig ] || cp /usr/bin/a5-phosh-session /home/user/a5-phosh-session.gpu-orig
		sed -e \"s/^export WLR_RENDERER=pixman/export WLR_RENDERER=gles2\nexport WLR_RENDER_DRM_DEVICE=\/dev\/dri\/renderD128/\" -e \"/^export GSK_RENDERER=cairo/d\" -e \"/^export MESA_LOADER_DRIVER_OVERRIDE=swrast/d\" -e \"/^export LIBGL_ALWAYS_SOFTWARE=1/d\" /home/user/a5-phosh-session.gpu-orig > /tmp/a5-phosh-session.gpu && install -m 0755 /tmp/a5-phosh-session.gpu /usr/bin/a5-phosh-session
		nohup sh -c \"sleep $S; install -m 0755 /home/user/a5-phosh-session.gpu-orig /usr/bin/a5-phosh-session; rm -f /run/greetd.run; rc-service greetd restart\" > /tmp/gpu-watchdog.log 2>&1 &
		rm -f /run/greetd.run; rc-service greetd restart
	'"
	;;
restore) ssh $PH "echo 147147 | sudo -S -p '' sh -c 'install -m 0755 /home/user/a5-phosh-session.gpu-orig /usr/bin/a5-phosh-session && rm -f /run/greetd.run; rc-service greetd restart'" ;;
*) echo "usage: $0 try [seconds]|restore" >&2; exit 2 ;;
esac
