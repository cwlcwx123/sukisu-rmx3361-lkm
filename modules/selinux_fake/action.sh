#!/system/bin/sh
MODDIR=${0%/*}
ST="$MODDIR/state"
CUR=on
[ -f "$ST" ] && CUR=$(cat "$ST" 2>/dev/null)
if [ "$CUR" = on ]; then
    echo off >"$ST"
    nsenter -t 1 -m -- umount /sys/fs/selinux/enforce 2>/dev/null
    umount /sys/fs/selinux/enforce 2>/dev/null
    echo "已关闭伪装"
else
    echo on >"$ST"
    sh "$MODDIR/service.sh"
    sleep 2
    echo "已开启，enforce 现在读到 = $(cat /sys/fs/selinux/enforce 2>/dev/null)"
fi
echo "----------"
echo "真实 getenforce: $(getenforce 2>/dev/null)"
