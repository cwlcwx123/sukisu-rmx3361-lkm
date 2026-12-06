#!/system/bin/sh
# 看门狗：守住 /sys/fs/selinux/enforce 读出来必须是 1
MODDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
ST="$MODDIR/state"
F=/data/local/tmp/.fake_enforce
LOG=/data/local/tmp/selinux_fake.log
say(){ echo "$(date '+%m-%d %H:%M:%S') $*" >>"$LOG"; }

while true; do
    if [ -f "$ST" ] && [ "$(cat "$ST" 2>/dev/null)" = off ]; then
        nsenter -t 1 -m -- umount /sys/fs/selinux/enforce 2>/dev/null
        umount /sys/fs/selinux/enforce 2>/dev/null
        say "state=off, watcher exit"
        exit 0
    fi
    if [ "$(cat /sys/fs/selinux/enforce 2>/dev/null)" != 1 ]; then
        printf '1\n' >"$F" 2>/dev/null
        if [ "$(cat /sys/fs/selinux/enforce 2>/dev/null)" != 1 ]; then
            nsenter -t 1 -m -- umount /sys/fs/selinux/enforce 2>/dev/null
            umount /sys/fs/selinux/enforce 2>/dev/null
            nsenter -t 1 -m -- mount --bind "$F" /sys/fs/selinux/enforce 2>/dev/null \
              || mount --bind "$F" /sys/fs/selinux/enforce 2>/dev/null
            say "remount -> $(cat /sys/fs/selinux/enforce 2>/dev/null)"
        fi
    fi
    sleep 3
done
