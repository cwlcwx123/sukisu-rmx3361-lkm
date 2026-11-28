#!/system/bin/sh
# ============================================================================
#  start.sh —— 一次 exploit 里做完所有事（每次开机跑一遍）
#
#    /data/local/tmp/ghostlock54 -s -c /data/local/tmp/start.sh
#
#  顺序很关键：
#    1) 压回 permissive（厂商守护会周期性 setenforce 1）
#    2) 设 sys.boot_completed=1（否则 ksud 报 "Android is Booting!"）
#    3) 装 ksud 到 /data/local/tmp（世界可执行，su 的落地文件）
#    4) insmod kernelsu.ko
#    5) 用 uid 2000 自测 su
# ============================================================================
D=/data/local/tmp
LOG=$D/start.log

# 自动找模块文件（名字可能不同）
KO=
for c in "$D/kernelsu.ko" "$D/kernelsu_sukisu_54.ko" "$D/kernelsu_lkm.ko"; do
    [ -f "$c" ] && { KO=$c; break; }
done

# ksud 也自动找
KSUD=
for c in "$D/ksud-sukisu-v3.0.0" "$D/ksud-sukisu-aarch64" "$D/ksud"; do
    [ -f "$c" ] && { KSUD=$c; break; }
done

exec >"$LOG" 2>&1

echo "=== $(date)"
echo "id: $(id)"

echo "--- 1) SELinux -> permissive"
echo 0 > /sys/fs/selinux/enforce 2>/dev/null
echo "enforce: $(getenforce)"

echo "--- 2) sys.boot_completed"
setprop sys.boot_completed 1 2>&1
echo "sys.boot_completed = $(getprop sys.boot_completed)"

echo "--- 3) ksud"
if [ -f "$KSUD" ]; then
    cp -f "$KSUD" $D/ksud
    chmod 755 $D/ksud
    echo "ksud ok: $KSUD -> $D/ksud ($(ls -l $D/ksud | awk '{print $5}') bytes)"
else
    echo "!! 找不到 ksud（ksud-sukisu-v3.0.0 / ksud-sukisu-aarch64 / ksud 都没有）"
fi

echo "--- 4) insmod"
if [ ! -f "$KO" ]; then
    echo "!! 找不到 .ko（kernelsu.ko / kernelsu_sukisu_54.ko 都没有）"
else
    dmesg -C 2>/dev/null
    sync
    echo "using: $KO"
    insmod "$KO" allow_shell=1
    echo "insmod rc=$?"
fi

echo "--- 5) 自测（以 uid 2000 调用 su）"
sleep 2
if [ -x "$D/runas" ]; then
    $D/runas 2000 /system/bin/su -c id 2>&1
else
    echo "(没有 runas，跳过 uid2000 自测)"
fi

echo "--- dmesg"
dmesg | grep -iE "ksud present|sucompat|KSUSTEP: init: done" | tail -6
sync
echo "=== done"
