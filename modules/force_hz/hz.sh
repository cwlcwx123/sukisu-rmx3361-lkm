#!/system/bin/sh
# force_hz 核心：所有操作都走这里
#   hz.sh status        看状态
#   hz.sh on [120]      开启（默认 120）
#   hz.sh off           关闭
#   hz.sh list          列面板支持的刷新率
set -u

MODDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
CONF="$MODDIR/config"
LOG="/data/local/tmp/force_hz.log"

log() { echo "$(date '+%m-%d %H:%M:%S') $*" >>"$LOG" 2>/dev/null; }
say() { echo "$*"; log "$*"; }

cur_conf() { [ -f "$CONF" ] && cat "$CONF" 2>/dev/null || echo 120; }
set_conf() { echo "$1" >"$CONF"; }

apply() {
    hz=$1
    settings put system peak_refresh_rate "$hz" 2>/dev/null
    settings put system min_refresh_rate  "$hz" 2>/dev/null
    # 关掉系统"智能切换"，否则会被改回去（不同 ROM 键名不同，失败无所谓）
    for k in smart_refresh_rate oplus_smart_refresh_rate display_refresh_rate_switch; do
        settings put system "$k" 0 2>/dev/null
    done
    say "已锁定 ${hz}Hz"
}

restore() {
    settings delete system peak_refresh_rate 2>/dev/null
    settings delete system min_refresh_rate  2>/dev/null
    say "已关闭，刷新率交回系统调度"
}

status() {
    hz=$(cur_conf)
    pk=$(settings get system peak_refresh_rate 2>/dev/null)
    mn=$(settings get system min_refresh_rate  2>/dev/null)
    say "配置值   : $hz$([ "$hz" = 0 ] && echo '  (关闭)')"
    say "当前 peak: ${pk:-null}"
    say "当前 min : ${mn:-null}"
}

list_modes() {
    say "面板支持的刷新率："
    dumpsys display 2>/dev/null \
      | grep -oE '(refreshRate|[0-9]+\.?[0-9]*)fps|fps=[0-9.]+' \
      | grep -oE '[0-9]+\.?[0-9]*' \
      | sort -un | tr '\n' ' '
    echo
    say "（若为空，说明这个 ROM 的 dumpsys 不暴露，直接试 120/144）"
}

case "${1:-status}" in
    on)
        hz=${2:-$(cur_conf)}
        [ "$hz" = 0 ] && hz=120
        case "$hz" in *[!0-9]*) say "非法数值: $hz"; exit 2 ;; esac
        [ "$hz" -lt 30 ] || [ "$hz" -gt 240 ] && { say "数值超出范围: $hz"; exit 2; }
        set_conf "$hz"
        apply "$hz"
        ;;
    off)
        set_conf 0
        restore
        ;;
    status) status ;;
    list)   list_modes ;;
    *)      say "用法: $0 {status|on [hz]|off|list}"; exit 1 ;;
esac
