#!/system/bin/sh
# ============================================================================
#  start.sh —— 一次 exploit 里做完所有事（每次开机跑一遍）
#
#    /data/local/tmp/ghostlock54 -s -c /data/local/tmp/start.sh
#
#  顺序很关键：
#    1) 压回 permissive（late-load 需要；只在 exploit 的 kernel 域里执行）
#    2) 设 sys.boot_completed=1（否则 ksud 报 "Android is Booting!"）
#    3) 装 ksud 到 /data/local/tmp（世界可执行，su 的落地文件）
#    4) insmod kernelsu.ko
#    5) 用 uid 2000 自测 su
# ============================================================================
D=/data/local/tmp
LOG=$D/start.log

# 需要额外"安装"的模块 zip（空格分隔；留空则跳过）
# 例：EXTRA_MODULES="/data/local/tmp/xxx.zip /data/local/tmp/yyy.zip"
#
# !! 注意：这里只是把 zip 解压进 /data/adb/modules，让模块**出现在管理器列表**里。
# !! 它不会真正生效——生效依赖 post-fs-data 阶段的 overlay 挂载，
# !! 而那条路径在这颗 5.4 vendor 内核上会卡死（见 README 第 6 节）。
EXTRA_MODULES=""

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

echo "--- 6) 手动安装模块（绕过 ksud 的 boot_completed 检查）"
for z in $EXTRA_MODULES; do
    if [ ! -f "$z" ]; then
        echo "  !! 找不到 $z"
        continue
    fi
    id=$(unzip -p "$z" module.prop 2>/dev/null | tr -d '\r' | sed -n 's/^id=//p' | head -1)
    if [ -z "$id" ]; then
        echo "  !! $z 里没有 module.prop 的 id="
        continue
    fi
    mkdir -p "/data/adb/modules/$id"
    unzip -o "$z" -d "/data/adb/modules/$id" >/dev/null 2>&1
    chmod 755 "/data/adb/modules/$id"/*.sh "/data/adb/modules/$id"/customize.sh 2>/dev/null
    echo "  installed: $id -> /data/adb/modules/$id"
done
[ -z "$EXTRA_MODULES" ] && echo "  (EXTRA_MODULES 为空，跳过)"

echo "--- dmesg"
dmesg | grep -iE "ksud present|sucompat|KSUSTEP: init: done" | tail -6
sync
echo "=== done"
