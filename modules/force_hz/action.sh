#!/system/bin/sh
# 模块「动作」按钮：开 / 关 一键切换，并把结果显示出来
MODDIR=${0%/*}
CONF="$MODDIR/config"

CUR=120
[ -f "$CONF" ] && CUR=$(cat "$CONF" 2>/dev/null)

if [ "$CUR" = "0" ]; then
    HZ=120
    [ -f "$MODDIR/last_hz" ] && HZ=$(cat "$MODDIR/last_hz" 2>/dev/null)
    "$MODDIR/hz.sh" on "$HZ"
else
    echo "$CUR" >"$MODDIR/last_hz" 2>/dev/null
    "$MODDIR/hz.sh" off
fi

echo "----------"
"$MODDIR/hz.sh" status
