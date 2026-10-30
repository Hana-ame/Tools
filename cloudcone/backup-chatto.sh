#!/usr/bin/env bash
# =============================================================================
# backup-chatto.sh —— 一键把 cloudcone 上的 chatto 数据备份到本机（WSL / Linux）
# =============================================================================
# 形态：在本机跑。远端只读——不落盘、不停服、不重启；一条 ssh 把 tar 流直接
#       写成本地 .tar.gz，落地后逐项校验（gzip -t / tar -tzf / 必需成员 / 体积下限
#       / sha256）。隧道瞬断（经 SOCKS 代理的已知毛病）自动重试；重跑幂等。
#
# 备份内容（默认）：
#   /opt/chatto/data          JetStream：消息 / 运行时状态 / 加密密钥（丢了不可再生；
#                             KV_RUNTIME_STATE 与 KV_ENCRYPTION_KEYS 必须一起拿走）
#   /opt/chatto/chatto.toml*  当前配置 + 全部历史备份（8K，域名/S3/SMTP 各次改动都在里面）
# 可选：
#   --with-inline-chat  /root/inline-chat-server/data   inline chat 的 SQLite：另一套聊天记录，200K 级别
#   --with-chatto-bot   /opt/chatto-bot/data            chatto-bot 的数据目录（不存在会自动跳过）
#
# 用法（不带参数即"一键"）：
#   bash ~/script/cloudcone/backup-chatto.sh
#   bash ~/script/cloudcone/backup-chatto.sh --with-inline-chat
#   bash ~/script/cloudcone/backup-chatto.sh --out /mnt/e/chatto-backup --keep 7
#   bash ~/script/cloudcone/backup-chatto.sh --quiet        # 只打印最终包路径（cron）
#   bash ~/script/cloudcone/backup-chatto.sh --dry-run      # 只探活 + 报计划
#   bash ~/script/cloudcone/backup-chatto.sh --help
#
# 环境变量（与参数等价，参数优先）：
#   CHATTO_BACKUP_HOST      默认 root@cloudcone.moonchan.xyz
#   CHATTO_BACKUP_DIR       默认 ~/repo-backup/chatto-backups
#   CHATTO_BACKUP_KEEP      默认 10（本地保留份数）
#   CHATTO_BACKUP_ATTEMPTS  默认 3
#   CHATTO_BACKUP_RETRY_WAIT 默认 15（秒）
#   CHATTO_BACKUP_MIN_MB    默认 5（校验体积下限；真实数据 30M+，小于它一定是坏包）
#   SOCKS_PROXY             不设则从 ~/script/env.source 的 host/socks_port 推出来
#
# cron 示例（每天 05:10 本地时间跑一次）：
#   10 5 * * * /home/lumin/script/cloudcone/backup-chatto.sh --quiet >> /home/lumin/repo-backup/chatto-backups/cron.log 2>&1
#
# 恢复（在 cloudcone 上人工做，别在本地解）：
#   tar -xzf chatto-backup-YYYYmmdd-HHMMSS.tar.gz -C /
#   systemctl restart chatto
#
# 退出码：0 成功 / 2 隧道或远端不可达 / 3 传输或校验失败 / 4 参数错误
# =============================================================================

set -Eeuo pipefail

readonly SCRIPT_NAME=$(basename "$0")
readonly HOST=${CHATTO_BACKUP_HOST:-root@cloudcone.moonchan.xyz}
readonly OUT_DIR_RAW=${CHATTO_BACKUP_DIR:-$HOME/repo-backup/chatto-backups}
KEEP=${CHATTO_BACKUP_KEEP:-10}
ATTEMPTS=${CHATTO_BACKUP_ATTEMPTS:-3}
RETRY_WAIT=${CHATTO_BACKUP_RETRY_WAIT:-15}
MIN_MB=${CHATTO_BACKUP_MIN_MB:-5}
TRANSFER_TIMEOUT=1800
PROBE_TIMEOUT=60

QUIET=0
DRY_RUN=0
WITH_INLINE_CHAT=0
WITH_CHATTO_BOT=0

# ---------------------------------------------------------------- 输出与错误 --
log() { [ "$QUIET" -eq 1 ] || printf '[backup %s] %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
warn() { printf '[backup %s] 警告: %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
die() { local code=$1; shift; printf '[backup] 失败: %s\n' "$*" >&2; exit "$code"; }

usage() {
    awk 'NR>1 && /^set -Eeuo/{exit} NR>1{sub(/^# ?/, ""); print}' "${BASH_SOURCE[0]}"
}

# ~/xxx 从参数传进来时 shell 不展开（带引号场景），这里补展开
expand_path() {
    case $1 in
        '~'/*) printf '%s/%s' "$HOME" "${1#'~/'}" ;;
        *)     printf '%s' "$1" ;;
    esac
}
OUT_DIR=$(expand_path "$OUT_DIR_RAW")

# ------------------------------------------------------------------ 参数解析 --
while [ $# -gt 0 ]; do
    case $1 in
        --out)             OUT_DIR=$(expand_path "${2:?--out 需要一个目录}"); shift 2 ;;
        --keep)            KEEP=${2:?--keep 需要一个数字}; shift 2 ;;
        --attempts)        ATTEMPTS=${2:?--attempts 需要一个数字}; shift 2 ;;
        --retry-wait)      RETRY_WAIT=${2:?--retry-wait 需要一个秒数}; shift 2 ;;
        --min-mb)          MIN_MB=${2:?--min-mb 需要一个数字}; shift 2 ;;
        --with-inline-chat) WITH_INLINE_CHAT=1; shift ;;
        --with-chatto-bot)  WITH_CHATTO_BOT=1; shift ;;
        -q|--quiet)        QUIET=1; shift ;;
        --dry-run)         DRY_RUN=1; shift ;;
        -h|--help)         usage; exit 0 ;;
        *)                 printf '未知参数: %s（--help 看用法）\n' "$1" >&2; exit 4 ;;
    esac
done

for v in KEEP ATTEMPTS RETRY_WAIT MIN_MB; do
    case ${!v} in
        ''|*[!0-9]*) die 4 "$v 必须是正整数，当前='${!v}'" ;;
    esac
done
[ "$KEEP" -ge 1 ] || die 4 "--keep 至少为 1"
[ "$ATTEMPTS" -ge 1 ] || die 4 "--attempts 至少为 1"

# ------------------------------------------------------------------ 代理推导 --
resolve_socks_proxy() {
    [ -n "${SOCKS_PROXY:-}" ] && return 0
    local f=$HOME/script/env.source h p ip
    [ -r "$f" ] || return 1
    h=$(sed -n 's/^[[:space:]]*host=//p' "$f" | head -n1)
    p=$(sed -n 's/^[[:space:]]*socks_port=//p' "$f" | head -n1)
    [ -n "$h" ] && [ -n "$p" ] || return 1
    if command -v nslookup >/dev/null 2>&1; then
        ip=$(nslookup "$h" 2>/dev/null | awk '/^Server:/{print $2; exit}')
    fi
    SOCKS_PROXY="${ip:-$h}:$p"
}
if ! resolve_socks_proxy; then
    die 2 "SOCKS_PROXY 未设置，且无法从 ~/script/env.source 推出来"
fi
command -v nc >/dev/null 2>&1 || die 2 "本机没有 nc（ssh ProxyCommand 需要 openbsd netcat）"

SSH_OPTS=(
    -o "ProxyCommand=nc -X5 -x ${SOCKS_PROXY} %h %p"
    -o ConnectTimeout=20
    -o ServerAliveInterval=15
    -o ServerAliveCountMax=240
    -o TCPKeepAlive=yes
    -o StrictHostKeyChecking=accept-new
    -o BatchMode=yes
    -o LogLevel=ERROR
)

# ------------------------------------------------------------------ 远端探活 --
probe() {
    timeout "$PROBE_TIMEOUT" ssh "${SSH_OPTS[@]}" "$HOST" true </dev/null >/dev/null 2>&1
}

remote_preflight() {
    timeout 90 ssh "${SSH_OPTS[@]}" "$HOST" bash -s 2>/dev/null <<'REMOTE'
set -u
echo "utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "host=$(hostname | tr -d '\n')"
echo "chatto=$(systemctl is-active chatto 2>/dev/null || echo unknown)"
echo "uptime=$(uptime -p 2>/dev/null | tr -d '\n')"
kb=$(du -sk /opt/chatto/data 2>/dev/null | awk '{print $1}')
echo "chatto_data_kb=${kb:-unknown}"
for p in /opt/chatto/data /opt/chatto/chatto.toml /root/inline-chat-server/data; do
    if [ -e "$p" ]; then echo "path=${p} ok"; else echo "path=${p} MISSING"; fi
done
REMOTE
}

# -------------------------------------------------------------- 远端 tar 流 --
# 远端脚本走 bash -s 从 stdin 读；只有一帧错误输出到 stderr，stdout 全是 tar 流。
# 退出码：tar 的 0/1（1 = 读取期间有文件变动，包仍可用）都算成功。
build_remote_stream() {
    local -a args=()
    if [ "$WITH_INLINE_CHAT" -eq 1 ]; then
        args+=(/root/inline-chat-server/data)
    fi
    if [ "$WITH_CHATTO_BOT" -eq 1 ]; then
        args+=(/opt/chatto-bot/data)
    fi

    # stdout 只给 tar 流（落到 $PART）；远端脚本/ssh 的报错单独进 errlog，不能混进包里。
    local errlog="$PART.err"
    : >"$errlog"
    if [ ${#args[@]} -gt 0 ]; then
        timeout "$TRANSFER_TIMEOUT" ssh "${SSH_OPTS[@]}" "$HOST" bash -s -- "${args[@]}" >"$PART" 2>"$errlog" <<'REMOTE'
set -u
shopt -s nullglob
core=(/opt/chatto/data /opt/chatto/chatto.toml*)
[ -d /opt/chatto/data ] || { echo "远端缺少 /opt/chatto/data" >&2; exit 2; }
paths=("${core[@]}")
for p in "$@"; do [ -e "$p" ] && paths+=("$p") || echo "跳过不存在的 $p" >&2; done
tar -czf - --warning=no-file-changed --ignore-failed-read -C / "${paths[@]#/}"
rc=$?
[ "$rc" -le 1 ] || exit "$rc"
REMOTE
    else
        timeout "$TRANSFER_TIMEOUT" ssh "${SSH_OPTS[@]}" "$HOST" bash -s >"$PART" 2>"$errlog" <<'REMOTE'
set -u
shopt -s nullglob
core=(/opt/chatto/data /opt/chatto/chatto.toml*)
[ -d /opt/chatto/data ] || { echo "远端缺少 /opt/chatto/data" >&2; exit 2; }
tar -czf - --warning=no-file-changed --ignore-failed-read -C / "${core[@]#/}"
rc=$?
[ "$rc" -le 1 ] || exit "$rc"
REMOTE
    fi
}

# --------------------------------------------------------------- 落地校验 --
VERIFY_MEMBERS=0
verify_archive() {
    local f=$1 size listing need
    [ -s "$f" ] || { log "校验失败：文件为空"; return 1; }
    size=$(stat -c %s "$f")
    if [ "$size" -lt $((MIN_MB * 1024 * 1024)) ]; then
        log "校验失败：包只有 ${size} B（< ${MIN_MB}MB 下限），中断包不落地"
        return 1
    fi
    gzip -t "$f" 2>/dev/null || { log "校验失败：gzip 头/流损坏"; return 1; }
    listing=$(tar -tzf "$f" 2>/dev/null) || { log "校验失败：tar 读不通"; return 1; }

    for need in \
        'opt/chatto/data/jetstream/$G/streams/KV_RUNTIME_STATE/' \
        'opt/chatto/data/jetstream/$G/streams/KV_ENCRYPTION_KEYS/' \
        'opt/chatto/chatto.toml'
    do
        printf '%s\n' "$listing" | grep -Fq -- "$need" \
            || { log "校验失败：缺少必需成员 $need"; return 1; }
    done
    VERIFY_MEMBERS=$(printf '%s\n' "$listing" | grep -c . || true)
    log "校验通过：$VERIFY_MEMBERS 个成员"
    return 0
}

# ------------------------------------------------------------------- 轮转 --
rotate() {
    local -a files=()
    local i
    mapfile -t files < <(ls -1t "$OUT_DIR"/chatto-backup-*.tar.gz 2>/dev/null || true)
    for ((i = KEEP; i < ${#files[@]}; i++)); do
        log "轮转：删除旧包 $(basename "${files[i]}")"
        rm -f "${files[i]}" "${files[i]}.sha256" "${files[i]}.manifest.txt"
    done
}

# ------------------------------------------------------------------- 主流程 --
TAG=$(date +%Y%m%d-%H%M%S)
FINAL="$OUT_DIR/chatto-backup-$TAG.tar.gz"
PART="$FINAL.part"
mkdir -p "$OUT_DIR"
chmod 700 "$OUT_DIR" 2>/dev/null || true
trap 'rm -f "$PART" "$PART.err"' EXIT

log "host=${HOST}  out=${OUT_DIR}  keep=${KEEP}"
log "代理 SOCKS_PROXY=${SOCKS_PROXY}"

# 0) 先探活（隧道经代理会瞬断，开工前等它）
tunnel_ok=0
for i in $(seq 1 "$ATTEMPTS"); do
    log "探活 ${i}/${ATTEMPTS} …"
    if probe; then tunnel_ok=1; break; fi
    [ "$i" -lt "$ATTEMPTS" ] && { log "隧道未就绪，${RETRY_WAIT}s 后重试"; sleep "$RETRY_WAIT"; }
done
[ "$tunnel_ok" -eq 1 ] || die 2 "SSH 隧道 ${ATTEMPTS} 次都连不上（检查 Windows 侧代理 / SOCKS_PROXY=${SOCKS_PROXY}）"

# 1) 远端盘点：拿体积、服务状态、路径存在性（顺手再验一次隧道）
PREFLIGHT=$(remote_preflight) || die 2 "远端盘点失败（隧道在探活后断掉）"
log "远端：$(printf '%s' "$PREFLIGHT" | tr '\n' ' ')"
printf '%s' "$PREFLIGHT" | grep -q 'chatto=active' || warn "chatto 服务不是 active，仍继续（数据文件静态反而更一致）"
printf '%s' "$PREFLIGHT" | grep -q 'path=/opt/chatto/data ok' || die 3 "远端 /opt/chatto/data 不存在"

remote_kb=$(printf '%s' "$PREFLIGHT" | sed -n 's/^chatto_data_kb=//p')
local_avail_kb=$(df -Pk "$OUT_DIR" | awk 'NR==2{print $4}')
if [ -n "$remote_kb" ] && [ "$remote_kb" != unknown ] && [ -n "$local_avail_kb" ]; then
    if [ "$local_avail_kb" -lt $((remote_kb * 2)) ]; then
        warn "本机剩余 ${local_avail_kb}KB，不足远端数据 ${remote_kb}KB 的两倍（还要留旧备份）"
    fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
    log "dry-run：将把 /opt/chatto/data + /opt/chatto/chatto.toml* 流式取回到 $FINAL"
    [ "$WITH_INLINE_CHAT" -eq 1 ] && log "dry-run：额外带 /root/inline-chat-server/data"
    [ "$WITH_CHATTO_BOT" -eq 1 ] && log "dry-run：额外带 /opt/chatto-bot/data"
    log "dry-run 结束（未搬任何数据）"
    exit 0
fi

# 2) 流式取回 + 落地校验，失败重试
ok=0
for attempt in $(seq 1 "$ATTEMPTS"); do
    log "拉取第 ${attempt}/${ATTEMPTS} 次 …"
    started=$(date +%s)
    if build_remote_stream; then
        log "传输结束（$(( $(date +%s) - started ))s，$(numfmt --to=iec --suffix=B "$(stat -c %s "$PART")" 2>/dev/null || stat -c %s "$PART")），开始校验"
        if verify_archive "$PART"; then ok=1; break; fi
    else
        rc=$?
        log "传输失败（rc=${rc}），本地包丢弃后重试"
        [ -s "$PART.err" ] && log "远端/ssh 报错：$(tail -n 3 "$PART.err" | tr '\n' ' ')"
    fi
    rm -f "$PART" "$PART.err"
    if [ "$attempt" -lt "$ATTEMPTS" ]; then
        log "探活后重试（${RETRY_WAIT}s）…"
        sleep "$RETRY_WAIT"
        probe || { log "重试前隧道仍不通，再等 ${RETRY_WAIT}s"; sleep "$RETRY_WAIT"; }
    fi
done
[ "$ok" -eq 1 ] || die 3 "拉取/校验 ${ATTEMPTS} 次均失败，$OUT_DIR 下未留下半成品"

# 3) 原子落名 + 校验和 + 清单
mv -f "$PART" "$FINAL"
sha=$(sha256sum "$FINAL" | awk '{print $1}')
( cd "$OUT_DIR" && printf '%s  %s\n' "$sha" "$(basename "$FINAL")" >"$(basename "$FINAL").sha256" ) \
    || warn "写 .sha256 失败（备份本身已落盘，不影响）"
{
    echo "# chatto 备份清单"
    echo "created_at=$(date -Is)"
    echo "file=$(basename "$FINAL")"
    echo "size_bytes=$(stat -c %s "$FINAL")"
    echo "sha256=$sha"
    echo "members=$VERIFY_MEMBERS"
    echo "source=ssh://${HOST}"
    echo "-- 远端盘点 --"
    printf '%s\n' "$PREFLIGHT"
} >"$FINAL.manifest.txt" || warn "写 manifest 失败（备份本身已落盘，不影响）"
chmod 600 "$FINAL" 2>/dev/null || true
ln -sfn "$(basename "$FINAL")" "$OUT_DIR/latest.tar.gz" \
    || warn "建 latest.tar.gz 符号链接失败（drvfs/权限），不影响备份"

rotate
log "完成：$(numfmt --to=iec --suffix=B "$(stat -c %s "$FINAL")" 2>/dev/null || stat -c %s "$FINAL")，sha256=${sha:0:16}…，保留最近 ${KEEP} 份"
printf '%s\n' "$FINAL"
