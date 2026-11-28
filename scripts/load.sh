#!/system/bin/sh
# ============================================================================
#  load.sh  --  加载 SukiSU LKM（RMX3361 / 5.4.254-qgki）
#
#  必须由 root 运行（ghostlock 的 root 子进程）：
#      /data/local/tmp/ghostlock54 -s -c /data/local/tmp/load.sh
#
#  依赖同目录文件：
#      kernelsu.ko   模块
#      ksud          SukiSU 的 ksud（su 的落地文件）
# ============================================================================
D=$(cd "$(dirname "$0")" && pwd)
KO=$D/kernelsu.ko
KSUD=$D/ksud
LOG=/data/local/tmp/ksu_load.log

exec >"$LOG" 2>&1

echo "=== $(date)"
echo "id: $(id)"

# ksud 必须放在 uid 2000 也能执行的位置（/data/adb 是 0700 root）
if [ -f "$KSUD" ]; then
    cp -f "$KSUD" /data/local/tmp/ksud
    chmod 755 /data/local/tmp/ksud
    echo "ksud: $(ls -l /data/local/tmp/ksud | awk '{print $5}') bytes"
else
    echo "!! ksud 不存在，su 将不可用"
fi

dmesg -C 2>/dev/null
sync
echo "--- insmod ---"
insmod "$KO" allow_shell=1
echo "insmod rc=$?"

sleep 2
echo "--- 自检 ---"
echo "su: $(/system/bin/su -c id 2>&1)"
dmesg | grep -iE "sucompat: ksud present|KSUSTEP: init: done" | tail -3
sync
echo "=== done"
