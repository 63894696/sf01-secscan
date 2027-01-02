#!/usr/bin/env bash
# 手机安全自检 - PC 侧 adb 修复脚本
# 默认: 只读检查并打印计划执行的修复, 不修改设备.
# --apply: 逐项询问, 输入 y 才执行.
set -uo pipefail

APPLY=0
SERIAL=""
RULES=""
MODE="fix"
RESTORE_FILE=""
CERTS=0
TRACKERS=0
YES=0
LIST_ITEMS=0
FIX_ITEM=""
SNAPSHOT_ONLY=0
PRINT_HASHES=0
ITEM_MATCHED=0
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
RULES_DEFAULT="$ROOT_DIR/rules/rules.json"

usage() {
  cat <<'USAGE'
用法: tools/fix-adb.sh [选项]

默认只读: 检查设备并列出计划修复, 不修改设备.
  --apply          逐项询问确认后执行修复 (输入 y 才执行)
  --restore        回滚模式: 从 backups/ 最新快照恢复监听器, 无障碍, 默认桌面, 输入法 (默认只读)
  --restore-file F 回滚模式并指定快照文件
  --device SERIAL  指定设备 (adb -s SERIAL), 默认用唯一连接的设备
  --rules PATH     指定规则文件, 默认 rules/rules.json
  --certs          深入检查证书指纹和规则签名指纹 (拉取用户区 APK, 可能耗时)
  --trackers       扫描追踪器特征(Exodus Privacy) (推送到设备端扫描, 不拉取 APK)
  --yes            非交互确认: 与 --apply / --restore --apply 配合, 自动确认所有修复项
                   (默认仍逐项询问; 仅在已明确同意后使用)
  -h, --help       显示本帮助

命令模块 (AI/脚本只用这些固定模块, 不自行拼 adb 命令):
  list             只读, 列出当前设备可修复项 id (别名 --list-fixes)
  fix ID           只执行单个修复项 ID (自动保存快照; ID 来自 list; 别名 --fix ID)
  snapshot         只保存当前设置快照到 backups/ (别名 --snapshot)
  hashes           打印脚本/规则/设备端扫描器 sha256 供与仓库核对 (别名 --hashes)
  restore          回滚模式 (等价 --restore)
  check            只读检查 (等价默认)

只读检查项: 通知监听器, 无障碍, 监控软件名单(Echap), 关注应用, 危险权限(麦克风/相机/短信/通讯录/后台位置), 默认桌面, 输入法, 定位开关; 加 --certs 核对签名指纹, 加 --trackers 扫描追踪器特征.
修复项(需 --apply 且逐项确认): 清空通知监听器, 清空无障碍, 禁用关注应用,
撤销关注应用定位权限, 强停进程, 设默认桌面, 设默认输入法并禁用非白名单输入法.
回滚项(需 --restore --apply 且逐项确认): 按快照恢复监听器, 无障碍, 默认桌面, 输入法.
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --certs) CERTS=1 ;;
    --trackers) TRACKERS=1 ;;
    --yes) YES=1 ;;
    --list-fixes|list) LIST_ITEMS=1 ;;
    --fix|fix) FIX_ITEM="${2:-}"; [ -z "$FIX_ITEM" ] && { echo "缺少修复项 id" >&2; exit 2; }; shift ;;
    --snapshot|snapshot) SNAPSHOT_ONLY=1 ;;
    --hashes|hashes) PRINT_HASHES=1 ;;
    --restore|restore) MODE=restore ;;
    check) : ;;
    --restore-file) MODE=restore; RESTORE_FILE="${2:-}"; shift ;;
    --device) SERIAL="${2:-}"; shift ;;
    --rules) RULES="${2:-}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

RULES="${RULES:-$RULES_DEFAULT}"

if [ ! -f "$RULES" ]; then
  echo "规则文件不存在: $RULES" >&2
  exit 1
fi

if [ "$PRINT_HASHES" -eq 1 ]; then
  echo "==== 手机安全自检 - 文件哈希 ===="
  for f in "$SCRIPT_DIR/fix-adb.sh" "$SCRIPT_DIR/device-scanner.dex" "$RULES"; do
    [ -f "$f" ] && sha256sum "$f"
  done
  if command -v git >/dev/null 2>&1 && git -C "$ROOT_DIR" rev-parse --short HEAD >/dev/null 2>&1; then
    echo "git: $(git -C "$ROOT_DIR" rev-parse HEAD)"
  fi
  exit 0
fi

ADB=(adb)
[ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")

if [ "$("${ADB[@]}" get-state 2>/dev/null | tr -d '\r')" != "device" ]; then
  echo "设备未连接或未授权 (adb devices). 连接后重试." >&2
  exit 1
fi

sh_() { "${ADB[@]}" shell "$@" </dev/null 2>/dev/null | tr -d '\r'; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

BRAND="$(sh_ getprop ro.product.brand)"
MODEL="$(sh_ getprop ro.product.model)"
REL="$(sh_ getprop ro.build.version.release)"
SDK="$(sh_ getprop ro.build.version.sdk)"

# 解析规则: 输出 homewl / imewl / watch / profile / updated 到临时文件
python3 - "$RULES" "$TMP" "$BRAND" "$MODEL" "$REL" "$SDK" <<'PY'
import json, os, sys
rules_path, out, brand, model, rel, sdk = sys.argv[1:7]
try:
    with open(rules_path, encoding='utf-8') as f:
        rules = json.load(f)
except Exception as e:
    print('规则文件解析失败: %s' % e, file=sys.stderr)
    sys.exit(1)

def match(p):
    m = p.get('match') or {}
    vals = {'brand': brand, 'model': model, 'release': rel, 'sdk': sdk}
    for k, v in vals.items():
        if k in m and str(m[k]).lower() != str(v).lower():
            return False
    return True

profile = None
for p in rules.get('profiles') or []:
    if match(p):
        profile = p
        break

common = rules.get('common') or {}
def collect(obj, key):
    if not isinstance(obj, dict):
        return []
    arr = obj.get(key) or []
    return arr if isinstance(arr, list) else []

home = []
ime = []
for pkg in collect(common, 'homeWhitelist'):
    if isinstance(pkg, dict):
        pkg = pkg.get('pkg', '')
    if pkg and pkg not in home:
        home.append(pkg)
for pkg in collect(common, 'imeWhitelist'):
    if isinstance(pkg, str) and pkg and pkg not in ime:
        ime.append(pkg)
watch = []
if profile:
    for w in collect(profile, 'watch'):
        if not isinstance(w, dict):
            continue
        pkg = w.get('pkg', '')
        if not pkg:
            continue
        watch.append((pkg, w.get('label', pkg), '1' if w.get('locationPerms') else '0', w.get('category', '')))
    for pkg in collect(profile, 'homeWhitelist'):
        if isinstance(pkg, dict):
            pkg = pkg.get('pkg', '')
        if pkg and pkg not in home:
            home.append(pkg)
    for pkg in collect(profile, 'imeWhitelist'):
        if isinstance(pkg, str) and pkg and pkg not in ime:
            ime.append(pkg)

with open(os.path.join(out, 'homewl'), 'w', encoding='utf-8') as f:
    f.write('\n'.join(home) + ('\n' if home else ''))
with open(os.path.join(out, 'imewl'), 'w', encoding='utf-8') as f:
    f.write('\n'.join(ime) + ('\n' if ime else ''))
with open(os.path.join(out, 'watch'), 'w', encoding='utf-8') as f:
    for pkg, label, loc, cat in watch:
        f.write('%s\t%s\t%s\t%s\n' % (pkg, label, loc, cat))

sw = rules.get('stalkerware') or {}
sw_pkgs = sw.get('packages') or {}
sw_certs = sw.get('certificates') or {}
def sw_entry(v):
    if isinstance(v, dict):
        return str(v.get('vendor') or ''), str(v.get('type') or '')
    return str(v or ''), ''
with open(os.path.join(out, 'sw_pkgs'), 'w', encoding='utf-8') as f:
    for pkg, v in sw_pkgs.items():
        vendor, typ = sw_entry(v)
        f.write('%s\t%s\t%s\n' % (pkg, vendor, typ))
with open(os.path.join(out, 'sw_certs'), 'w', encoding='utf-8') as f:
    for cert, v in sw_certs.items():
        vendor, typ = sw_entry(v)
        f.write('%s\t%s\t%s\n' % (str(cert).upper(), vendor, typ))
with open(os.path.join(out, 'repl'), 'w', encoding='utf-8') as f:
    for r in collect(common, 'replacements'):
        if isinstance(r, dict):
            f.write('%s\t%s\t%s\t%s\t%s\n' % (r.get('category',''), r.get('name',''), r.get('pkg',''), r.get('source',''), r.get('url','')))
with open(os.path.join(out, 'guide'), 'w', encoding='utf-8') as f:
    for g in collect(common, 'replacementGuide'):
        if isinstance(g, dict):
            f.write('%s\t%s\t%s\n' % (g.get('name',''), g.get('url',''), g.get('note','')))
with open(os.path.join(out, 'profile'), 'w', encoding='utf-8') as f:
    f.write((profile.get('name') or profile.get('id') or '') if profile else '')
with open(os.path.join(out, 'ruleid'), 'w', encoding='utf-8') as f:
    f.write((profile.get('id') or '') if profile else '')
with open(os.path.join(out, 'updated'), 'w', encoding='utf-8') as f:
    f.write(str(rules.get('updated') or ''))
with open(os.path.join(out, 'schema'), 'w', encoding='utf-8') as f:
    f.write(str(rules.get('schema') or ''))
with open(os.path.join(out, 'pins'), 'w', encoding='utf-8') as f:
    for p in collect(common, 'signerPins'):
        if isinstance(p, dict) and p.get('pkg') and p.get('sha256'):
            f.write('%s\t%s\t%s\n' % (p.get('pkg',''), p.get('name', p.get('pkg','')), str(p.get('sha256','')).upper()))
PY
if [ $? -ne 0 ]; then
  exit 1
fi

PROFILE_NAME="$(cat "$TMP/profile")"
PROFILE_ID="$(cat "$TMP/ruleid")"
UPDATED="$(cat "$TMP/updated")"
mapfile -t HOME_WL < "$TMP/homewl"
mapfile -t IME_WL < "$TMP/imewl"
WATCH_COUNT=0
[ -f "$TMP/watch" ] && WATCH_COUNT="$(grep -c . "$TMP/watch" 2>/dev/null || echo 0)"

if [ "$MODE" = "restore" ]; then
  echo "==== 手机安全自检 - PC 侧 adb 回滚 ===="
else
  echo "==== 手机安全自检 - PC 侧 adb 修复 ===="
fi
echo "设备: $BRAND $MODEL / Android $REL (SDK $SDK)"
echo "规则: $RULES (更新 $UPDATED)"
if [ -n "$PROFILE_NAME" ]; then
  echo "规则匹配: $PROFILE_NAME ($PROFILE_ID), 关注应用 $WATCH_COUNT 个"
else
  echo "规则匹配: 通用模式 (未匹配厂商规则, 只做通用检查, 无关注应用清单)"
fi
if [ "$MODE" = "restore" ]; then
  if [ "$APPLY" -eq 1 ]; then
    if [ "$YES" -eq 1 ]; then
      echo "模式: 回滚 (非交互, --yes 自动确认, 执行前自动保存快照)"
    else
      echo "模式: 回滚 (每项询问, 输入 y 才执行)"
    fi
  else
    echo "模式: 只读 (不修改设备; 加 --apply 并逐项确认后才执行回滚)"
  fi
elif [ "$APPLY" -eq 1 ]; then
  if [ "$YES" -eq 1 ]; then
    echo "模式: 修复 (非交互, --yes 自动确认, 执行前自动保存快照)"
  else
    echo "模式: 修复 (每项询问, 输入 y 才执行)"
  fi
elif [ "$LIST_ITEMS" -eq 1 ] || [ -n "$FIX_ITEM" ]; then
  :
else
  echo "模式: 只读 (不修改设备; 加 --apply 并逐项确认后才执行修复)"
fi
if [ "$LIST_ITEMS" -eq 1 ]; then
  echo "模式: 列出可修复项 (只读)"
elif [ -n "$FIX_ITEM" ]; then
  echo "模式: 单项修复 ($FIX_ITEM; 执行前自动保存快照)"
fi
echo

# ---------- 公共函数 ----------

BACKUP_DONE=0
backup_snapshot() {
  [ "$BACKUP_DONE" -eq 1 ] && return 0
  BACKUP_DONE=1
  mkdir -p "$ROOT_DIR/backups"
  local bk="$ROOT_DIR/backups/$(date +%Y%m%d-%H%M%S)-${SERIAL:-default}.txt"
  {
    echo "# 修复前系统设置快照 $(date '+%Y-%m-%d %H:%M:%S')"
    echo "device=$BRAND $MODEL / Android $REL (SDK $SDK)"
    echo "enabled_notification_listeners=$(sh_ settings get secure enabled_notification_listeners)"
    echo "enabled_accessibility_services=$(sh_ settings get secure enabled_accessibility_services)"
    echo "default_input_method=$(sh_ settings get secure default_input_method)"
    echo "enabled_input_methods=$(sh_ settings get secure enabled_input_methods)"
    echo "location_mode=$(sh_ settings get secure location_mode)"
    echo "default_home=$(sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | grep -oE '[A-Za-z0-9_.]+/[A-Za-z0-9_.$]+' | tail -n 1)"
    for p in $(sh_ pm list packages -d | sed 's/^package://'); do echo "disabled_package=$p"; done
  } > "$bk" 2>/dev/null
  echo "  已保存修复前快照: $bk"
}

# 执行或列出修复: do_fix "项id" "描述" 命令参数...
do_fix() {
  local item="$1" desc="$2"; shift 2
  if [ "$LIST_ITEMS" -eq 1 ]; then
    case "$item" in restore.*) return 0 ;; esac
    echo "  [可修复] $item | $desc"
    return 0
  fi
  if [ -n "$FIX_ITEM" ] && [ "$item" != "$FIX_ITEM" ]; then
    return 0
  fi
  if [ -n "$FIX_ITEM" ]; then
    ITEM_MATCHED=1
  fi
  if [ "$APPLY" -eq 0 ] && [ -z "$FIX_ITEM" ]; then
    echo "  [只读] 计划: $desc"
    return 0
  fi
  if [ "$YES" -eq 1 ] || [ -n "$FIX_ITEM" ]; then
    backup_snapshot
    if sh_ "$@" >/dev/null 2>&1; then
      echo "  [执行] $desc -> 已执行"
    else
      echo "  [执行] $desc -> 执行失败 (命令返回非 0)"
    fi
    return 0
  fi
  printf '  执行 [%s]? [y/N] ' "$desc"
  local ans=""
  if ! read -r ans < /dev/tty 2>/dev/null; then
    echo "     无终端输入, 跳过"
    return 0
  fi
  case "$ans" in
    y|Y|yes|YES)
      backup_snapshot
      if sh_ "$@" >/dev/null 2>&1; then
        echo "     已执行"
      else
        echo "     执行失败 (命令返回非 0)"
      fi
      ;;
    *) echo "     跳过" ;;
  esac
}

if [ "$SNAPSHOT_ONLY" -eq 1 ]; then
  echo "==== 手机安全自检 - 保存快照 ===="
  backup_snapshot
  exit 0
fi

PKGS_ALL="$(sh_ pm list packages)"
PKGS_DIS="$(sh_ pm list packages -d)"

in_list() { printf '%s\n' "$2" | grep -qx "package:$1"; }
is_installed() { in_list "$1" "$PKGS_ALL"; }
is_disabled() { in_list "$1" "$PKGS_DIS"; }

perm_granted() {
  sh_ "dumpsys package $1" | grep -qE "$2: granted=true"
}

# ---------- 回滚模式: 从快照恢复 ----------
restore_flow() {
  local bk="$RESTORE_FILE"
  if [ -z "$bk" ]; then
    bk="$(ls -1t "$ROOT_DIR/backups"/*.txt 2>/dev/null | head -n 1)"
  fi
  if [ -z "$bk" ] || [ ! -f "$bk" ]; then
    echo "没有可用的快照 (backups/*.txt 不存在或为空)." >&2
    exit 1
  fi
  echo "快照: $bk"
  snap() { grep -m1 "^$1=" "$bk" 2>/dev/null | sed "s/^$1=//"; }

  # 1. 通知监听器
  echo "[1/4] 通知监听器"
  local cur sval
  cur="$(sh_ settings get secure enabled_notification_listeners)"
  sval="$(snap enabled_notification_listeners)"
  if [ "$cur" = "$sval" ]; then
    echo "  [正常] 已是快照值: ${cur:-空}"
  elif [ -z "$sval" ] || [ "$sval" = "null" ]; then
    echo "  [注意] 当前: ${cur:-空}; 快照: 空"
    do_fix "restore.notify" "恢复通知监听器为空: settings delete secure enabled_notification_listeners" \
      settings delete secure enabled_notification_listeners
  else
    echo "  [注意] 当前: ${cur:-空}"
    echo "         快照: $sval"
    do_fix "restore.notify" "恢复通知监听器为快照值: settings put secure enabled_notification_listeners '$sval'" \
      settings put secure enabled_notification_listeners "$sval"
  fi
  echo

  # 2. 无障碍服务
  echo "[2/4] 无障碍服务"
  cur="$(sh_ settings get secure enabled_accessibility_services)"
  sval="$(snap enabled_accessibility_services)"
  if [ "$cur" = "$sval" ]; then
    echo "  [正常] 已是快照值: ${cur:-空}"
  elif [ -z "$sval" ] || [ "$sval" = "null" ]; then
    echo "  [注意] 当前: ${cur:-空}; 快照: 空"
    do_fix "restore.a11y" "恢复无障碍服务为空: settings delete secure enabled_accessibility_services" \
      settings delete secure enabled_accessibility_services
  else
    echo "  [注意] 当前: ${cur:-空}"
    echo "         快照: $sval"
    do_fix "restore.a11y" "恢复无障碍服务为快照值: settings put secure enabled_accessibility_services '$sval'" \
      settings put secure enabled_accessibility_services "$sval"
  fi
  echo

  # 3. 默认桌面
  echo "[3/4] 默认桌面"
  cur="$(sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME \
    | grep -oE '[A-Za-z0-9_.]+/[A-Za-z0-9_.$]+' | tail -n 1)"
  sval="$(snap default_home)"
  if [ -z "$sval" ]; then
    echo "  [说明] 快照未记录默认桌面 (旧版快照), 跳过. 当前: ${cur:-未知}"
  elif [ "$cur" = "$sval" ]; then
    echo "  [正常] 已是快照值: $cur"
  else
    echo "  [注意] 当前: ${cur:-未知}"
    echo "         快照: $sval"
    do_fix "restore.home" "恢复默认桌面为 $sval: cmd package set-home-activity $sval" \
      cmd package set-home-activity "$sval"
  fi
  echo

  # 4. 输入法
  echo "[4/4] 输入法"
  local cur_def snap_def cur_en snap_en id
  cur_def="$(sh_ settings get secure default_input_method)"
  snap_def="$(snap default_input_method)"
  cur_en="$(sh_ settings get secure enabled_input_methods)"
  snap_en="$(snap enabled_input_methods)"
  echo "  当前默认: ${cur_def:-未知}"
  echo "  快照默认: ${snap_def:-未记录}"
  if [ -z "$snap_def" ] && [ -z "$snap_en" ]; then
    echo "  [说明] 快照未记录输入法, 跳过"
  else
    # 4a. 启用快照中的输入法
    if [ -n "$snap_en" ]; then
      while read -r id; do
        [ -z "$id" ] && continue
        if printf '%s\n' "$cur_en" | tr ':' '\n' | grep -qx "$id"; then
          echo "  [正常] 输入法已启用: $id"
        else
          echo "  [注意] 快照中启用但当前未启用: $id"
          do_fix "restore.ime.enable:$id" "启用输入法 $id: ime enable $id" ime enable "$id"
        fi
      done <<< "$(printf '%s\n' "$snap_en" | tr ':' '\n')"
    fi
    # 4b. 恢复默认输入法
    if [ -n "$snap_def" ] && [ "$cur_def" != "$snap_def" ]; then
      echo "  [注意] 默认输入法不是快照值"
      do_fix "restore.ime.set" "恢复默认输入法 $snap_def: ime set $snap_def" ime set "$snap_def"
    elif [ -n "$snap_def" ]; then
      echo "  [正常] 默认输入法已是快照值: $snap_def"
    fi
    # 4c. 禁用快照中未启用的输入法
    if [ -n "$cur_en" ]; then
      while read -r id; do
        [ -z "$id" ] && continue
        if printf '%s\n' "$snap_en" | tr ':' '\n' | grep -qx "$id"; then
          continue
        fi
        echo "  [注意] 快照中未启用但当前启用: $id"
        do_fix "restore.ime.disable:$id" "禁用输入法 $id: ime disable $id" ime disable "$id"
      done <<< "$(printf '%s\n' "$cur_en" | tr ':' '\n')"
    fi
  fi
  echo

  if [ "$APPLY" -eq 0 ]; then
    echo "只读检查结束. 未修改设备. 需要回滚时运行: tools/fix-adb.sh --restore --apply"
  else
    echo "回滚流程结束. 建议重新运行扫描 App 和本脚本只读模式确认结果."
  fi
}

if [ "$MODE" = "restore" ]; then
  restore_flow
  exit 0
fi

# ---------- 1. 通知监听器 ----------
echo "[1/9] 通知监听器"
LISTENERS="$(sh_ settings get secure enabled_notification_listeners)"
if [ -z "$LISTENERS" ] || [ "$LISTENERS" = "null" ]; then
  echo "  [正常] 通知监听器为空"
else
  echo "  [注意] 当前通知监听器:"
  printf '%s\n' "$LISTENERS" | tr ':' '\n' | while read -r item; do
    [ -z "$item" ] && continue
    pkg="${item%%/*}"
    if is_disabled "$pkg" && ! is_installed "$pkg"; then
      state="未安装"
    elif is_disabled "$pkg"; then
      state="应用已禁用"
    elif is_installed "$pkg"; then
      state="应用仍启用"
    else
      state="未安装"
    fi
    echo "    - $item ($state)"
  done
  do_fix "notify.clear" "清空通知监听器: settings delete secure enabled_notification_listeners" \
    settings delete secure enabled_notification_listeners
fi
echo

# ---------- 2. 无障碍服务 ----------
echo "[2/9] 无障碍服务"
A11Y="$(sh_ settings get secure enabled_accessibility_services)"
if [ -z "$A11Y" ] || [ "$A11Y" = "null" ]; then
  echo "  [正常] 未启用无障碍服务"
else
  echo "  [注意] 当前无障碍服务:"
  printf '%s\n' "$A11Y" | tr ':' '\n' | while read -r item; do
    [ -z "$item" ] && continue
    pkg="${item%%/*}"
    if is_disabled "$pkg"; then state="应用已禁用"; else state="应用仍启用"; fi
    echo "    - $item ($state)"
  done
  do_fix "a11y.clear" "清空无障碍服务: settings delete secure enabled_accessibility_services" \
    settings delete secure enabled_accessibility_services
fi
echo

# ---------- 3. 监控软件名单 (Echap stalkerware-indicators) ----------
echo "[3/9] 监控软件名单 (Echap stalkerware-indicators)"
SW_PKGS_COUNT=0
SW_CERTS_COUNT=0
[ -f "$TMP/sw_pkgs" ] && SW_PKGS_COUNT="$(grep -c . "$TMP/sw_pkgs" 2>/dev/null || echo 0)"
[ -f "$TMP/sw_certs" ] && SW_CERTS_COUNT="$(grep -c . "$TMP/sw_certs" 2>/dev/null || echo 0)"
echo "  名单: 包名 $SW_PKGS_COUNT 条, 证书指纹 $SW_CERTS_COUNT 条"
if [ "$SW_PKGS_COUNT" -eq 0 ] && [ "$SW_CERTS_COUNT" -eq 0 ]; then
  echo "  [说明] 规则未包含监控软件名单, 跳过"
else
  declare -A SW_CERT_MAP=()
  if [ -f "$TMP/sw_certs" ]; then
    while IFS=$'\t' read -r h v t; do
      [ -z "$h" ] && continue
      SW_CERT_MAP[$h]="$v|$t"
    done < "$TMP/sw_certs"
  fi
  SW_HITS=0
  SW_ACTIVE=0
  SW_DISABLED=0
  declare -A SW_SEEN=()

  # 包名匹配: 全部已安装应用
  if [ -f "$TMP/sw_pkgs" ]; then
    while IFS=$'\t' read -r spkg svendor stype; do
      [ -z "$spkg" ] && continue
      if is_installed "$spkg"; then
        state="仍启用"
        is_disabled "$spkg" && state="已禁用"
        SW_SEEN[$spkg]=1
        SW_HITS=$((SW_HITS+1))
        [ "$state" = "仍启用" ] && SW_ACTIVE=$((SW_ACTIVE+1)) || SW_DISABLED=$((SW_DISABLED+1))
        echo "  [注意] $spkg: $state; 命中: 包名在名单中; 名单: ${svendor:-未知} (${stype:-监控软件})"
      fi
    done < "$TMP/sw_pkgs"
  fi

  # 证书指纹匹配: 仅用户区应用 (拉取 APK 到临时文件计算 SHA-1)
  SW_CERT_TOOL=""
  APKSIGNER_BIN="$(command -v apksigner 2>/dev/null || true)"
  if [ -z "$APKSIGNER_BIN" ]; then
    for f in "$HOME"/android-sdk/*/apksigner; do
      [ -x "$f" ] && { APKSIGNER_BIN="$f"; break; }
    done
  fi
  if [ -n "$APKSIGNER_BIN" ]; then
    SW_CERT_TOOL="apksigner"
  elif command -v keytool >/dev/null 2>&1; then
    SW_CERT_TOOL="keytool"
  fi
  if [ "$CERTS" -eq 0 ]; then
    echo "  [说明] 证书指纹检查未启用. 加 --certs 深入检查 (拉取用户区 APK, 可能耗时)"
  elif [ -n "$SW_CERT_TOOL" ]; then
    echo "  正在检查用户区应用签名证书 (可能耗时)"
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      path="${line%%=*}"
      path="${path#package:}"
      pkg="${line##*=}"
      [ -z "$pkg" ] && continue
      [ -n "${SW_SEEN[$pkg]:-}" ] && continue
      hashes=""
      if [ "$SW_CERT_TOOL" = "apksigner" ]; then
        hashes="$("${ADB[@]}" exec-out cat "$path" </dev/null 2>/dev/null | "$APKSIGNER_BIN" verify --print-certs /dev/stdin 2>/dev/null | sed -n 's/^.*SHA-1 digest: *//p' | tr -d ' \r' | tr 'a-f' 'A-F')"
      else
        tmpapk="$TMP/sw-cert.apk"
        "${ADB[@]}" exec-out cat "$path" </dev/null 2>/dev/null > "$tmpapk"
        [ -s "$tmpapk" ] || { rm -f "$tmpapk"; continue; }
        hashes="$(keytool -printcert -jarfile "$tmpapk" 2>/dev/null | sed -n 's/.*SHA1: *//p' | tr -d ' \r:' | tr 'a-f' 'A-F')"
        rm -f "$tmpapk"
      fi
      for h in $hashes; do
        info="${SW_CERT_MAP[$h]:-}"
        [ -z "$info" ] && continue
        svendor="${info%%|*}"
        stype="${info#*|}"
        state="仍启用"
        is_disabled "$pkg" && state="已禁用"
        SW_SEEN[$pkg]=1
        SW_HITS=$((SW_HITS+1))
        [ "$state" = "仍启用" ] && SW_ACTIVE=$((SW_ACTIVE+1)) || SW_DISABLED=$((SW_DISABLED+1))
        echo "  [注意] $pkg: $state; 命中: 签名证书指纹; 名单: ${svendor:-未知} (${stype:-监控软件})"
        break
      done
    done < <("${ADB[@]}" shell 'pm list packages -3 -f' </dev/null 2>/dev/null | tr -d '\r')
  else
    echo "  [说明] 未找到 apksigner 或 keytool, 跳过证书指纹检查"
  fi

  if [ "$SW_HITS" -eq 0 ]; then
    echo "  [正常] 未发现已安装应用命中 (包名 $SW_PKGS_COUNT 条, 证书 $SW_CERTS_COUNT 条)"
  else
    if [ "$SW_ACTIVE" -gt 0 ]; then
      echo "  [风险] 命中且仍启用 $SW_ACTIVE 个, 已禁用 $SW_DISABLED 个. 建议在系统设置卸载."
    else
      echo "  [注意] 命中应用均已禁用, 仍建议卸载."
    fi
  fi
  echo "  说明: 名单不完整, 未命中不代表安全."
fi
echo

# ---------- 签名核对 (规则 common.signerPins, 需 --certs) ----------
if [ -s "$TMP/pins" ]; then
  echo "[信息] 签名核对 (规则 common.signerPins)"
  if [ "$CERTS" -eq 0 ]; then
    echo "  [说明] 未启用. 加 --certs 拉取 APK 核对签名证书 SHA-256"
  else
    PIN_SIGNER="$(command -v apksigner 2>/dev/null || true)"
    if [ -z "$PIN_SIGNER" ]; then
      for f in "$HOME"/android-sdk/*/apksigner; do [ -x "$f" ] && { PIN_SIGNER="$f"; break; }; done
    fi
    if [ -z "$PIN_SIGNER" ] && ! command -v keytool >/dev/null 2>&1; then
      echo "  [说明] 未找到 apksigner 或 keytool, 跳过签名核对"
    else
      PIN_OK=0
      PIN_BAD=0
      while IFS=$'\t' read -r pkg name expect; do
        [ -z "$pkg" ] && continue
        if ! is_installed "$pkg"; then
          echo "  [信息] $name ($pkg): 未安装"
          continue
        fi
        path="$(sh_ pm path "$pkg" | sed -n 's/^package://p')"
        [ -z "$path" ] && { echo "  [信息] $name ($pkg): 无法读取 APK 路径"; continue; }
        tmpapk="$TMP/pin.apk"
        "${ADB[@]}" exec-out cat "$path" </dev/null 2>/dev/null > "$tmpapk"
        if [ -n "$PIN_SIGNER" ]; then
          got="$("$PIN_SIGNER" verify --print-certs "$tmpapk" 2>/dev/null | sed -n 's/^.*SHA-256 digest: *//p' | tr -d ' \r' | tr 'a-f' 'A-F')"
        else
          got="$(keytool -printcert -jarfile "$tmpapk" 2>/dev/null | sed -n 's/.*SHA256: *//p' | tr -d ' \r:' | tr 'a-f' 'A-F')"
        fi
        rm -f "$tmpapk"
        if printf '%s\n' "$got" | grep -qx "$expect"; then
          echo "  [正常] $name ($pkg): 签名符合"
          PIN_OK=$((PIN_OK+1))
        else
          echo "  [风险] $name ($pkg): 签名不符! 当前 ${got:-无法读取}, 期望 $expect"
          PIN_BAD=$((PIN_BAD+1))
        fi
      done < "$TMP/pins"
      if [ "$PIN_BAD" -gt 0 ]; then
        echo "  [风险] 有 $PIN_BAD 个应用签名不符, 可能被替换或并非官方版本"
      elif [ "$PIN_OK" -gt 0 ]; then
        echo "  签名核对通过 $PIN_OK 个"
      fi
    fi
  fi
  echo
fi

# ---------- 4. 关注应用 (禁用 + 定位权限) ----------
echo "[4/9] 关注应用 (来自规则 watch)"
if [ -z "$PROFILE_NAME" ]; then
  echo "  [说明] 未匹配厂商规则, 无关注应用清单"
elif [ "$WATCH_COUNT" -eq 0 ]; then
  echo "  [说明] 匹配规则未配置关注应用"
else
  while IFS=$'\t' read -r pkg label loc cat; do
    [ -z "$pkg" ] && continue
    if ! is_installed "$pkg"; then
      echo "  [正常] $label ($pkg): 未安装"
      continue
    fi
    if is_disabled "$pkg"; then
      echo "  [正常] $label ($pkg): 已禁用"
    else
      echo "  [注意] $label ($pkg): 仍启用"
      do_fix "app.disable:$pkg" "禁用 $label ($pkg): pm disable-user --user 0 $pkg" \
        pm disable-user --user 0 "$pkg"
    fi
    if [ -n "$cat" ]; then
      while IFS=$'\t' read -r rcat rname rpkg rsrc rurl; do
        [ "$rcat" = "$cat" ] && echo "  [信息] 替换参考: $rname ($rpkg), 获取: $rsrc $rurl"
      done < "$TMP/repl"
    fi
    if [ "$loc" = "1" ]; then
      for perm in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION ACCESS_BACKGROUND_LOCATION; do
        full="android.permission.$perm"
        if perm_granted "$pkg" "$full"; then
          echo "  [注意] $label ($pkg): 已授予 $perm"
          do_fix "app.revoke:$pkg:$perm" "撤销 $label ($pkg) 权限 $perm: pm revoke $pkg $full" \
            pm revoke "$pkg" "$full"
        fi
      done
    fi
  done < "$TMP/watch"
fi
echo

# ---------- 4. 强停进程 ----------
echo "[5/9] 强停进程 (规则 watch 中已安装的关注应用)"
if [ "$WATCH_COUNT" -eq 0 ] || [ -z "$PROFILE_NAME" ]; then
  echo "  [说明] 无关注应用清单"
else
  while IFS=$'\t' read -r pkg label loc cat; do
    [ -z "$pkg" ] && continue
    is_installed "$pkg" || continue
    do_fix "app.force-stop:$pkg" "强停 $label ($pkg): am force-stop $pkg" am force-stop "$pkg"
  done < "$TMP/watch"
fi
echo

# ---------- 6. 危险权限审计 (只读) ----------
echo "[6/9] 危险权限审计 (只读)"
# 仅用户区应用 (pm list packages -3), 已禁用应用跳过
AUDIT_PERMS=(
  "麦克风:android.permission.RECORD_AUDIO"
  "相机:android.permission.CAMERA"
  "短信:android.permission.READ_SMS:android.permission.RECEIVE_SMS:android.permission.SEND_SMS:android.permission.RECEIVE_MMS"
  "通讯录:android.permission.READ_CONTACTS:android.permission.WRITE_CONTACTS"
  "后台位置:android.permission.ACCESS_BACKGROUND_LOCATION"
)
AUDIT_APPS="$(sh_ pm list packages -3 | sed 's/^package://')"
AUDIT_HITS=0
AUDIT_TOTAL=0
if [ -z "$AUDIT_APPS" ]; then
  echo "  [正常] 无用户区应用"
else
  while IFS= read -r pkg; do
    [ -z "$pkg" ] && continue
    is_disabled "$pkg" && continue
    AUDIT_TOTAL=$((AUDIT_TOTAL+1))
    dump="$(sh_ dumpsys package "$pkg")"
    items=""
    for spec in "${AUDIT_PERMS[@]}"; do
      name="${spec%%:*}"
      IFS=':' read -ra plist <<< "${spec#*:}"
      hit=0
      for p in "${plist[@]}"; do
        if printf '%s\n' "$dump" | grep -qE "${p}: granted=true"; then hit=1; break; fi
      done
      [ "$hit" -eq 1 ] && items="${items:+$items, }$name"
    done
    if [ -n "$items" ]; then
      AUDIT_HITS=$((AUDIT_HITS+1))
      echo "  [注意] $pkg: $items"
    fi
  done <<< "$AUDIT_APPS"
  if [ "$AUDIT_HITS" -eq 0 ]; then
    echo "  [正常] 已检查用户区启用应用 $AUDIT_TOTAL 个, 未发现已授予上述权限"
  else
    echo "  已检查用户区启用应用 $AUDIT_TOTAL 个, 其中 $AUDIT_HITS 个已获上述敏感权限(需逐个确认是否必要; 本项只读, 不自动撤销)"
  fi
  echo "  说明: 只列用户区应用(不含系统分区预装); 短信=读/收/发短信/收彩信, 通讯录=读/写联系人, 后台位置=退到后台仍能定位"
fi
echo

# ---------- 7. 默认桌面 ----------
echo "[7/9] 默认桌面"
HOME_COMPS="$(sh_ cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME \
  | grep -oE '[A-Za-z0-9_.]+/[A-Za-z0-9_.$]+' | sort -u)"
CUR_HOME="$(sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME \
  | grep -oE '[A-Za-z0-9_.]+/[A-Za-z0-9_.$]+' | tail -n 1)"
CUR_HOME_PKG="${CUR_HOME%%/*}"
echo "  当前默认桌面: ${CUR_HOME:-未知}"
if [ ${#HOME_WL[@]} -eq 0 ]; then
  echo "  [说明] 规则未配置桌面白名单, 不处理"
else
  TARGET_HOME=""
  for pkg in "${HOME_WL[@]}"; do
    comp="$(printf '%s\n' "$HOME_COMPS" | grep -m1 "^${pkg}/" || true)"
    if [ -n "$comp" ]; then
      TARGET_HOME="$comp"
      break
    fi
  done
  in_wl=0
  for pkg in "${HOME_WL[@]}"; do
    [ "$pkg" = "$CUR_HOME_PKG" ] && in_wl=1
  done
  if [ "$in_wl" -eq 1 ]; then
    echo "  [正常] 默认桌面在白名单中"
  elif [ -z "$TARGET_HOME" ]; then
    echo "  [注意] 白名单中的桌面未安装: ${HOME_WL[*]}"
  else
    echo "  [注意] 默认桌面不在白名单: ${CUR_HOME:-未知}"
    do_fix "home.set:$TARGET_HOME" "设默认桌面为 $TARGET_HOME: cmd package set-home-activity $TARGET_HOME" \
      cmd package set-home-activity "$TARGET_HOME"
  fi
fi
echo

# ---------- 8. 输入法 ----------
echo "[8/9] 输入法"
IME_ALL="$(sh_ ime list -a -s)"
IME_ENABLED="$(sh_ ime list -s)"
DEF_IME="$(sh_ settings get secure default_input_method)"
echo "  当前默认输入法: ${DEF_IME:-未知}"
if [ ${#IME_WL[@]} -eq 0 ]; then
  echo "  [说明] 规则未配置输入法白名单, 不做判断"
else
  TARGET_IME=""
  SAVED_DEF="$DEF_IME"
  for pkg in "${IME_WL[@]}"; do
    id="$(printf '%s\n' "$IME_ALL" | grep -m1 "^${pkg}/" || true)"
    [ -z "$id" ] && continue
    TARGET_IME="$id"
    echo "  [正常] 白名单输入法可用: $id"
    if ! printf '%s\n' "$IME_ENABLED" | grep -qx "$id"; then
      do_fix "ime.enable:$id" "启用输入法 $id: ime enable $id" ime enable "$id"
    fi
    if [ "$DEF_IME" != "$id" ]; then
      echo "  [注意] 默认输入法不是白名单输入法"
      do_fix "ime.set:$id" "设默认输入法 $id: ime set $id" ime set "$id"
    else
      echo "  [正常] 默认输入法在白名单中"
    fi
    break
  done
  if [ -z "$TARGET_IME" ]; then
    echo "  [注意] 白名单中的输入法未安装: ${IME_WL[*]}"
  fi
  while read -r id; do
    [ -z "$id" ] && continue
    pkg="${id%%/*}"
    keep=0
    for w in "${IME_WL[@]}"; do [ "$w" = "$pkg" ] && keep=1; done
    [ "$keep" -eq 1 ] && continue
    if printf '%s\n' "$IME_ENABLED" | grep -qx "$id"; then
      echo "  [注意] 启用中的非白名单输入法: $id"
      do_fix "ime.disable:$id" "禁用输入法 $id: ime disable $id" ime disable "$id"
    fi
  done <<< "$IME_ALL"
  DEF_IME="$SAVED_DEF"
fi
echo

# ---------- 9. 追踪器特征 (Exodus Privacy, 需 --trackers) ----------
echo "[9/9] 追踪器特征 (Exodus Privacy)"
SCANNER_DEX="$SCRIPT_DIR/device-scanner.dex"
if [ "$TRACKERS" -eq 0 ]; then
  echo "  [说明] 未启用. 加 --trackers 在设备端扫描用户区应用 (不拉取 APK)"
elif [ ! -f "$SCANNER_DEX" ]; then
  echo "  [说明] 缺少 $SCANNER_DEX, 先运行 tools/build-device-scanner.sh"
else
  echo "  正在设备端扫描用户区应用 APK (不拉取 APK, 约 20 秒)"
  # 特征文件: name<TAB>label<TAB>code
  python3 - "$RULES" "$TMP/sigs.tsv" <<'PY'
import json, sys
rules = json.load(open(sys.argv[1], encoding='utf-8'))
with open(sys.argv[2], 'w', encoding='utf-8') as f:
    for name, o in ((rules.get('trackers') or {}).get('signatures') or {}).items():
        cats = ', '.join(o.get('categories') or [])
        label = name + (' (' + cats + ')' if cats else '')
        f.write('%s\t%s\t%s\n' % (name, label, o.get('code', '')))
PY
  # 应用列表: pkg<TAB>apk (只含用户区且未禁用)
  sh_ pm list packages -3 -f > "$TMP/pkgs_f.txt"
  sh_ pm list packages -d > "$TMP/pkgs_d.txt"
  python3 - "$TMP/apps.tsv" "$TMP/pkgs_f.txt" "$TMP/pkgs_d.txt" <<'PY'
import sys
out_path, all_path, disabled_path = sys.argv[1], sys.argv[2], sys.argv[3]
disabled = set()
for l in open(disabled_path, encoding='utf-8').read().splitlines():
    l = l.strip()
    if l.startswith('package:'):
        disabled.add(l[8:])
with open(out_path, 'w', encoding='utf-8') as f:
    for l in open(all_path, encoding='utf-8').read().splitlines():
        l = l.strip()
        if l.startswith('package:'):
            l = l[8:]
        if '=' not in l:
            continue
        path, pkg = l.rsplit('=', 1)
        if not path or not pkg or pkg in disabled:
            continue
        f.write('%s\t%s\n' % (pkg, path))
PY
  TRK_TOTAL="$(wc -l < "$TMP/apps.tsv" | tr -d ' ')"
  "${ADB[@]}" push "$SCANNER_DEX" /data/local/tmp/sf01-scanner.dex >/dev/null 2>&1
  "${ADB[@]}" push "$TMP/sigs.tsv" /data/local/tmp/sf01-sigs.tsv >/dev/null 2>&1
  "${ADB[@]}" shell "CLASSPATH=/data/local/tmp/sf01-scanner.dex app_process /system/bin org.sf01.scan.DeviceScanner /data/local/tmp/sf01-sigs.tsv" < "$TMP/apps.tsv" 2>/dev/null | tr -d '\r' > "$TMP/trk_hits.txt"
  sh_ rm -f /data/local/tmp/sf01-scanner.dex /data/local/tmp/sf01-sigs.tsv
  TRK_HITS=0
  while IFS=$'\t' read -r pkg names; do
    [ -z "$pkg" ] && continue
    TRK_HITS=$((TRK_HITS+1))
    echo "  [注意] $pkg: $names"
  done < "$TMP/trk_hits.txt"
  if [ "$TRK_HITS" -eq 0 ]; then
    echo "  [正常] 已扫描用户区启用应用 $TRK_TOTAL 个, 未发现追踪器特征"
  else
    echo "  已扫描用户区启用应用 $TRK_TOTAL 个, 其中 $TRK_HITS 个命中追踪器特征(不等于恶意, 自行确认)"
  fi
  echo "  说明: 特征来自 Exodus Privacy 规则 trackers; 命中表示内嵌对应统计/广告/崩溃上报 SDK"
fi
echo

# ---------- 替换参考 ----------
if [ -s "$TMP/repl" ]; then
  echo "[信息] 替换参考与获取渠道 (rules common.replacements)"
  while IFS=$'\t' read -r rcat rname rpkg rsrc rurl; do
    [ -z "$rcat" ] && continue
    echo "  $rcat: $rname ($rpkg) - $rsrc $rurl"
  done < "$TMP/repl"
fi
if [ -s "$TMP/guide" ]; then
  echo "  获取渠道:"
  while IFS=$'\t' read -r gname gurl gnote; do
    [ -z "$gname" ] && continue
    echo "    - $gname: $gurl${gnote:+ - $gnote}"
  done < "$TMP/guide"
fi
echo

# ---------- 只读信息: 定位开关 ----------
echo "[信息] 系统定位开关: $(sh_ settings get secure location_mode) (0=关闭, 不自动修改)"
echo

if [ "$LIST_ITEMS" -eq 1 ]; then
  echo "可修复项列出结束. 用 tools/fix-adb.sh fix <id> 单项执行 (先得到用户确认)."
elif [ -n "$FIX_ITEM" ]; then
  if [ "$ITEM_MATCHED" -eq 0 ]; then
    echo "未找到可执行的修复项: $FIX_ITEM (运行 list 查看当前设备可修复项)." >&2
    exit 2
  fi
  echo "单项修复结束. 建议重新运行只读检查确认结果."
elif [ "$APPLY" -eq 0 ]; then
  echo "只读检查结束. 未修改设备. 需要修复时运行: tools/fix-adb.sh --apply"
else
  echo "修复流程结束. 建议重新运行扫描 App 和本脚本只读模式确认结果."
fi
