#!/bin/bash
# vpn-kit 安装脚本（macOS，Intel / Apple Silicon 均可）
#
# 用法:
#   bash install.sh                # 自动准备 mihomo 内核和 GeoIP 数据
#   bash install.sh --kernel <路径> --geo <路径> # 使用本地内核和 geoip.metadb
#
# 做的事:
#   1. 安装命令到 ~/.local/bin（vpn / vpn-root / vpncfg / vpnping）
#   2. 准备配置目录 ~/.config/vpn（没有配置时复制示例 config.yaml）
#   3. 安装 root 助手 /usr/local/bin/vpn-root + /etc/sudoers.d/vpn（免密）
#   4. 安装内核到 /Library/PrivilegedHelperTools/mihomo
#   5. 安装开机自启 LaunchDaemon（com.vpn.mihomo）
#   6. 启动并验证内核，再加载开机自启
set -euo pipefail

KIT="$(cd "$(dirname "$0")" && pwd)"
USER_NAME="$(whoami)"
HOME_DIR="$HOME"
BIN_DIR="$HOME_DIR/.local/bin"
CONF_DIR="$HOME_DIR/.config/vpn"
ARCH="$(uname -m)"

LABEL="com.vpn.mihomo"
PLIST_DST="/Library/LaunchDaemons/$LABEL.plist"
KERNEL_DST="/Library/PrivilegedHelperTools/mihomo"
ROOT_HELPER_DST="/usr/local/bin/vpn-root"
SUDOERS="/etc/sudoers.d/vpn"

. "$KIT/bin/vpn-assets"
KERNEL_SRC="${KERNEL_FILE:-}"
GEO_SRC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --kernel|--geo)
      if [ -z "${2:-}" ] || [[ "$2" == --* ]]; then
        echo "✗ $1 需要文件路径" >&2
        exit 1
      fi
      case "$1" in
        --kernel) KERNEL_SRC="$2" ;;
        --geo) GEO_SRC="$2" ;;
      esac
      shift 2
      ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

OFFLINE=0
if [ -n "$KERNEL_SRC" ] && [ -n "$GEO_SRC" ]; then OFFLINE=1; fi

echo "== vpn-kit 安装（用户: ${USER_NAME}，架构: ${ARCH}）=="

# 临时安装文件在成功和失败时都会清理。
TMP_INSTALL="$(mktemp -d /tmp/vpn-kit-install.XXXXXX)"
trap 'rm -rf "$TMP_INSTALL"' EXIT

# 1. 准备内核二进制
if [ -z "$KERNEL_SRC" ]; then
  case "$ARCH" in
    x86_64) MIHOMO_ARCH="amd64" ;;
    arm64)  MIHOMO_ARCH="arm64" ;;
    *) echo "✗ 不支持的架构: $ARCH" >&2; exit 1 ;;
  esac
  echo "→ 查询最新 mihomo 版本…"
  info=$(vpn_latest_kernel "$MIHOMO_ARCH" '') || {
    echo "✗ 无法查询内核发布信息，请设置 VPN_DOWNLOAD_MIRROR 或使用 --kernel。" >&2
    exit 1
  }
  read -r TAG URL SIZE DIGEST <<< "$info"
  echo "→ 下载 mihomo $TAG ($MIHOMO_ARCH)…"
  vpn_fetch "$URL" "$TMP_INSTALL/mihomo.gz" 180 180 '' vpn_check_kernel_archive "$SIZE" "$DIGEST" || {
    echo "✗ 内核下载失败，请设置 VPN_DOWNLOAD_MIRROR 或使用 --kernel。" >&2
    exit 1
  }
  gunzip -f "$TMP_INSTALL/mihomo.gz"
  chmod 755 "$TMP_INSTALL/mihomo"
  KERNEL_SRC="$TMP_INSTALL/mihomo"
fi
[ -f "$KERNEL_SRC" ] || { echo "✗ 内核文件不存在: $KERNEL_SRC" >&2; exit 1; }
# 在临时目录校验本地文件，避免修改用户提供的文件权限。
if [ "$KERNEL_SRC" != "$TMP_INSTALL/mihomo" ]; then
  install -m 755 -- "$KERNEL_SRC" "$TMP_INSTALL/mihomo"
  KERNEL_SRC="$TMP_INSTALL/mihomo"
fi
"$KERNEL_SRC" -v >/dev/null 2>&1 || { echo "✗ 不是可执行的 mihomo 内核: $KERNEL_SRC" >&2; exit 1; }
echo "→ 内核: $("$KERNEL_SRC" -v | head -1)"

vpn_prepare_geo "$CONF_DIR" "$KERNEL_SRC" "$GEO_SRC"

# 提权后检查端口，允许本项目已启动的内核（重装时会安全重启）。
echo "→ 检查代理端口（需要管理员权限）"
sudo -v
sudo /bin/bash "$KIT/bin/vpn-root" check-ports

# 2. 安装命令脚本
echo "→ 安装命令到 $BIN_DIR"
mkdir -p "$BIN_DIR"
install -m 755 "$KIT/bin/vpn" "$KIT/bin/vpn-root" "$KIT/bin/vpncfg" "$KIT/bin/vpnping" "$BIN_DIR/"
install -m 644 "$KIT/bin/vpn-assets" "$KIT/bin/vpn_ui.py" "$KIT/bin/vpn_update.py" "$BIN_DIR/"

# 3. 配置目录（没有配置就放示例）
echo "→ 准备配置目录 $CONF_DIR"
mkdir -p "$CONF_DIR/logs"
NEW_CONFIG=0
if [ ! -f "$CONF_DIR/config.yaml" ]; then
  cp "$KIT/examples/config.yaml" "$CONF_DIR/config.yaml"
  NEW_CONFIG=1
  echo "  已放置示例配置 config.yaml —— 请填入你自己的节点（proxies / proxy-groups / rules）"
else
  echo "  已有配置，保持不变"
fi

# 4. PATH
if ! grep -q 'HOME/.local/bin' "$HOME_DIR/.zshrc" 2>/dev/null; then
  printf '\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$HOME_DIR/.zshrc"
  echo "→ 已把 ~/.local/bin 加入 PATH（~/.zshrc）"
fi

# 5. root 助手 + sudoers
echo "→ 安装 root 助手"
sudo install -o root -g wheel -m 755 "$BIN_DIR/vpn-root" "$ROOT_HELPER_DST"

echo "→ 写入 sudoers（仅允许 ${USER_NAME} 免密调用 ${ROOT_HELPER_DST}）"
printf '%s ALL=(root) NOPASSWD: %s\n' "$USER_NAME" "$ROOT_HELPER_DST" > "$TMP_INSTALL/sudoers"
sudo visudo -c -f "$TMP_INSTALL/sudoers" >/dev/null
sudo install -o root -g wheel -m 440 "$TMP_INSTALL/sudoers" "$SUDOERS"

# 6. 内核
echo "→ 安装内核到 $KERNEL_DST"
sudo mkdir -p "$(dirname "$KERNEL_DST")"
sudo install -S -o root -g wheel -m 755 "$KERNEL_SRC" "$KERNEL_DST"

# 7. 验证内核启动，再加载开机自启
echo "→ 准备开机自启 LaunchDaemon"
python3 - "$KIT/launchd/$LABEL.plist" "$TMP_INSTALL/$LABEL.plist" "$CONF_DIR" <<'PYEOF'
import plistlib, sys
source, destination, conf_dir = sys.argv[1:4]
with open(source, "rb") as f:
    plist = plistlib.load(f)
plist["EnvironmentVariables"]["VPN_HOME"] = conf_dir
with open(destination, "wb") as f:
    plistlib.dump(plist, f)
PYEOF
if sudo launchctl print "system/$LABEL" >/dev/null 2>&1; then
  sudo launchctl bootout "system/$LABEL"
fi
echo "→ 启动并验证内核…"
if [ "$OFFLINE" -eq 1 ]; then
  sudo "$ROOT_HELPER_DST" start --skip-connectivity-check
else
  sudo "$ROOT_HELPER_DST" start
fi
sudo install -o root -g wheel -m 644 "$TMP_INSTALL/$LABEL.plist" "$PLIST_DST"
sudo launchctl bootstrap system "$PLIST_DST"
sudo -n "$ROOT_HELPER_DST" status >/dev/null
if [ "$OFFLINE" -eq 0 ]; then "$BIN_DIR/vpn" status; fi

echo
echo "✓ 安装完成"
if [ "$NEW_CONFIG" -eq 1 ]; then
  echo "  示例配置未包含代理节点，当前按 MATCH,DIRECT 直连。"
  echo "  导入订阅到 ~/.config/vpn/config.yaml 后，运行 vpn restart 加载。"
fi
echo "  日常命令: vpn on | off | status | node 28 | ping 香港 | check-update | upgrade"
echo "  若提示 command not found: 先执行 source ~/.zshrc"
