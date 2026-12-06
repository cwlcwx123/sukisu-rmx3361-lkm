#!/system/bin/sh
# 立即生效版：不做任何等待
MODDIR=${0%/*}
if [ -f "$MODDIR/state" ] && [ "$(cat "$MODDIR/state" 2>/dev/null)" = off ]; then
    echo "state=off, skip"
    exit 0
fi

F=/data/local/tmp/.fake_enforce
printf '1\n' >"$F" 2>/dev/null
chmod 644 "$F" 2>/dev/null

nsenter -t 1 -m -- umount /sys/fs/selinux/enforce 2>/dev/null
umount /sys/fs/selinux/enforce 2>/dev/null
nsenter -t 1 -m -- mount --bind "$F" /sys/fs/selinux/enforce 2>/dev/null \
  || mount --bind "$F" /sys/fs/selinux/enforce 2>/dev/null

echo "enforce=$(cat /sys/fs/selinux/enforce 2>/dev/null)"
echo "$(date '+%m-%d %H:%M:%S') service -> $(cat /sys/fs/selinux/enforce 2>/dev/null)" >>/data/local/tmp/selinux_fake.log

if ! pgrep -f "selinux_fake/watch.sh" >/dev/null 2>&1; then
    nohup sh "$MODDIR/watch.sh" </dev/null >/dev/null 2>&1 &
fi
exit 0
