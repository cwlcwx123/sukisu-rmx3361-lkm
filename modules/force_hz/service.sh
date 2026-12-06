#!/system/bin/sh
# 开机自动应用（config 为 0 时什么都不做）
MODDIR=${0%/*}
CONF="$MODDIR/config"

HZ=120
[ -f "$CONF" ] && HZ=$(cat "$CONF" 2>/dev/null)
[ -z "$HZ" ] && HZ=120
[ "$HZ" = "0" ] && exit 0

# 等系统起来（最多 120 秒）
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 60 ]; do
    sleep 2
    i=$((i + 1))
done

/cache 2>/dev/null
"$MODDIR/hz.sh" on "$HZ" >/dev/null 2>&1 || {
    settings put system peak_refresh_rate "$HZ"
    settings put system min_refresh_rate "$HZ"
}
