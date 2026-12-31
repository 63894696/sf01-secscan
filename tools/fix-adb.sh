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
  -h, --help       显示本帮助

只读检查项: 通知监听器, 无障碍, 默认桌面, 输入法, 关注应用, 定位开关.
修复项(需 --apply 且逐项确认): 清空通知监听器, 清空无障碍, 禁用关注应用,
撤销关注应用定位权限, 强停进程, 设默认桌面, 设默认输入法并禁用非白名单输入法.
回滚项(需 --restore --apply 且逐项确认): 按快照恢复监听器, 无障碍, 默认桌面, 输入法.
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --restore) MODE=restore ;;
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
        watch.append((pkg, w.get('label', pkg), '1' if w.get('locationPerms') else '0'))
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
    for pkg, label, loc in watch:
        f.write('%s\t%s\t%s\n' % (pkg, label, loc))
with open(os.path.join(out, 'profile'), 'w', encoding='utf-8') as f:
    f.write((profile.get('name') or profile.get('id') or '') if profile else '')
with open(os.path.join(out, 'ruleid'), 'w', encoding='utf-8') as f:
    f.write((profile.get('id') or '') if profile else '')
with open(os.path.join(out, 'updated'), 'w', encoding='utf-8') as f:
    f.write(str(rules.get('updated') or ''))
with open(os.path.join(out, 'schema'), 'w', encoding='utf-8') as f:
    f.write(str(rules.get('schema') or ''))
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
    echo "模式: 回滚 (每项询问, 输入 y 才执行)"
  else
    echo "模式: 只读 (不修改设备; 加 --apply 并逐项确认后才执行回滚)"
  fi
elif [ "$APPLY" -eq 1 ]; then
  echo "模式: 修复 (每项询问, 输入 y 才执行)"
else
  echo "模式: 只读 (不修改设备; 加 --apply 并逐项确认后才执行修复)"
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

# 执行或列出修复: do_fix "描述" 命令参数...
do_fix() {
  local desc="$1"; shift
  if [ "$APPLY" -eq 0 ]; then
    echo "  [只读] 计划: $desc"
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
    do_fix "恢复通知监听器为空: settings delete secure enabled_notification_listeners" \
      settings delete secure enabled_notification_listeners
  else
    echo "  [注意] 当前: ${cur:-空}"
    echo "         快照: $sval"
    do_fix "恢复通知监听器为快照值: settings put secure enabled_notification_listeners '$sval'" \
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
    do_fix "恢复无障碍服务为空: settings delete secure enabled_accessibility_services" \
      settings delete secure enabled_accessibility_services
  else
    echo "  [注意] 当前: ${cur:-空}"
    echo "         快照: $sval"
    do_fix "恢复无障碍服务为快照值: settings put secure enabled_accessibility_services '$sval'" \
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
    do_fix "恢复默认桌面为 $sval: cmd package set-home-activity $sval" \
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
          do_fix "启用输入法 $id: ime enable $id" ime enable "$id"
        fi
      done <<< "$(printf '%s\n' "$snap_en" | tr ':' '\n')"
    fi
    # 4b. 恢复默认输入法
    if [ -n "$snap_def" ] && [ "$cur_def" != "$snap_def" ]; then
      echo "  [注意] 默认输入法不是快照值"
      do_fix "恢复默认输入法 $snap_def: ime set $snap_def" ime set "$snap_def"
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
        do_fix "禁用输入法 $id: ime disable $id" ime disable "$id"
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
echo "[1/6] 通知监听器"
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
  do_fix "清空通知监听器: settings delete secure enabled_notification_listeners" \
    settings delete secure enabled_notification_listeners
fi
echo

# ---------- 2. 无障碍服务 ----------
echo "[2/6] 无障碍服务"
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
  do_fix "清空无障碍服务: settings delete secure enabled_accessibility_services" \
    settings delete secure enabled_accessibility_services
fi
echo

# ---------- 3. 关注应用 (禁用 + 定位权限) ----------
echo "[3/6] 关注应用 (来自规则 watch)"
if [ -z "$PROFILE_NAME" ]; then
  echo "  [说明] 未匹配厂商规则, 无关注应用清单"
elif [ "$WATCH_COUNT" -eq 0 ]; then
  echo "  [说明] 匹配规则未配置关注应用"
else
  while IFS=$'\t' read -r pkg label loc; do
    [ -z "$pkg" ] && continue
    if ! is_installed "$pkg"; then
      echo "  [正常] $label ($pkg): 未安装"
      continue
    fi
    if is_disabled "$pkg"; then
      echo "  [正常] $label ($pkg): 已禁用"
    else
      echo "  [注意] $label ($pkg): 仍启用"
      do_fix "禁用 $label ($pkg): pm disable-user --user 0 $pkg" \
        pm disable-user --user 0 "$pkg"
    fi
    if [ "$loc" = "1" ]; then
      for perm in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION ACCESS_BACKGROUND_LOCATION; do
        full="android.permission.$perm"
        if perm_granted "$pkg" "$full"; then
          echo "  [注意] $label ($pkg): 已授予 $perm"
          do_fix "撤销 $label ($pkg) 权限 $perm: pm revoke $pkg $full" \
            pm revoke "$pkg" "$full"
        fi
      done
    fi
  done < "$TMP/watch"
fi
echo

# ---------- 4. 强停进程 ----------
echo "[4/6] 强停进程 (规则 watch 中已安装的关注应用)"
if [ "$WATCH_COUNT" -eq 0 ] || [ -z "$PROFILE_NAME" ]; then
  echo "  [说明] 无关注应用清单"
else
  while IFS=$'\t' read -r pkg label loc; do
    [ -z "$pkg" ] && continue
    is_installed "$pkg" || continue
    do_fix "强停 $label ($pkg): am force-stop $pkg" am force-stop "$pkg"
  done < "$TMP/watch"
fi
echo

# ---------- 5. 默认桌面 ----------
echo "[5/6] 默认桌面"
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
    do_fix "设默认桌面为 $TARGET_HOME: cmd package set-home-activity $TARGET_HOME" \
      cmd package set-home-activity "$TARGET_HOME"
  fi
fi
echo

# ---------- 6. 输入法 ----------
echo "[6/6] 输入法"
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
      do_fix "启用输入法 $id: ime enable $id" ime enable "$id"
    fi
    if [ "$DEF_IME" != "$id" ]; then
      echo "  [注意] 默认输入法不是白名单输入法"
      do_fix "设默认输入法 $id: ime set $id" ime set "$id"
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
      do_fix "禁用输入法 $id: ime disable $id" ime disable "$id"
    fi
  done <<< "$IME_ALL"
  DEF_IME="$SAVED_DEF"
fi
echo

# ---------- 只读信息: 定位开关 ----------
echo "[信息] 系统定位开关: $(sh_ settings get secure location_mode) (0=关闭, 不自动修改)"
echo

if [ "$APPLY" -eq 0 ]; then
  echo "只读检查结束. 未修改设备. 需要修复时运行: tools/fix-adb.sh --apply"
else
  echo "修复流程结束. 建议重新运行扫描 App 和本脚本只读模式确认结果."
fi
