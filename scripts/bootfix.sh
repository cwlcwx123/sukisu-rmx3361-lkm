#!/system/bin/sh
# 在 exploit 的 root 会话里跑：先把 SELinux 压回 permissive，再设置 sys.boot_completed
#   /data/local/tmp/ghostlock54 -s -c /data/local/tmp/bootfix.sh

echo "=== $(date)"
echo "enforce(before): $(getenforce)"

# 厂商守护会周期性 setenforce 1，这里重新关掉
echo 0 > /sys/fs/selinux/enforce 2>/dev/null
sleep 0.3
echo "enforce(after):  $(getenforce)"

# permissive 下才有权限写 boot_status_prop
setprop sys.boot_completed 1 2>&1
echo "sys.boot_completed = $(getprop sys.boot_completed)"

# 顺便确认一下
echo "dev.bootcomplete  = $(getprop dev.bootcomplete)"
