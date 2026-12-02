#!/usr/bin/env bash
# ============================================================
#  一键 SOCKS5 代理部署脚本
#  内核: gost(主) / dante(备, 走系统包管理器)
#  特性:
#    - 智能自动挑选未占用的高位端口(20000-60000)
#    - 自动生成随机账号密码(字母数字, 免 URL 编码烦恼)
#    - systemd 守护进程, 开机自启 + 崩溃自动重启
#    - 部署后自检(经本地代理实测出口 IP)
#    - 成功后输出 socks5:// 链接 + 终端二维码
#  用法:
#    bash install.sh              # 一键部署
#    bash install.sh --uninstall  # 一键卸载
#  可选环境变量:
#    SOCKS_PORT=23456             # 指定端口(不指定则自动选)
#    SOCKS_USER=abc SOCKS_PASS=xyz123  # 指定账号密码
#    NO_QR=1                      # 不显示二维码
# ============================================================
set -u
export DEBIAN_FRONTEND=noninteractive

APP_NAME="gost-socks5"
INSTALL_BIN="/usr/local/bin/gost"
SERVICE_FILE="/etc/systemd/system/${APP_NAME}.service"
INFO_DIR="/etc/${APP_NAME}"
INFO_FILE="${INFO_DIR}/info.txt"
DANTE_CONF="/etc/danted.conf"
BACKEND=""

red()    { printf '\033[31m%s\033[0m\n' "$*"; }
green()  { printf '\033[32m%s\033[0m\n' "$*"; }
yellow() { printf '\033[33m%s\033[0m\n' "$*"; }
info()   { printf '%s\n' "$*"; }

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  else
    red "错误: 需要 root 权限运行(且未找到 sudo)"; exit 1
  fi
fi

# ---------- 基础工具 ----------
rand_str() { tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c "${1:-16}"; echo; }

port_in_use() {
  local p="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -tuln 2>/dev/null | grep -q ":${p}[[:space:]]" && return 0
    return 1
  fi
  if command -v netstat >/dev/null 2>&1; then
    netstat -tuln 2>/dev/null | grep -q ":${p}[[:space:]]" && return 0
    return 1
  fi
  return 1
}

pick_port() {
  if [ -n "${SOCKS_PORT:-}" ]; then echo "$SOCKS_PORT"; return; fi
  local p tries=0
  while [ "$tries" -lt 60 ]; do
    p=$(( (RANDOM % 40000) + 20000 ))
    if ! port_in_use "$p"; then echo "$p"; return; fi
    tries=$((tries + 1))
  done
  echo 23456
}

get_public_ip() {
  local ip="" url
  for url in "https://api.ipify.org" "https://ip.sb" "https://icanhazip.com" "https://ifconfig.me/ip"; do
    ip=$(curl -fsS --max-time 6 "$url" 2>/dev/null | tr -d ' \r\n') || ip=""
    case "$ip" in
      *.*.*.*) echo "$ip"; return ;;
    esac
  done
  ip=$(ip route get 1.1.1.1 2>/dev/null | grep -o 'src [0-9.]*' | awk '{print $2}' | head -1)
  echo "${ip:-YOUR_SERVER_IP}"
}

open_firewall() {
  local p="$1"
  if command -v ufw >/dev/null 2>&1 && $SUDO ufw status 2>/dev/null | grep -qi "status: active"; then
    $SUDO ufw allow "${p}/tcp" >/dev/null 2>&1 || true
    $SUDO ufw allow "${p}/udp" >/dev/null 2>&1 || true
  fi
  if command -v firewall-cmd >/dev/null 2>&1 && $SUDO firewall-cmd --state >/dev/null 2>&1; then
    $SUDO firewall-cmd --permanent --add-port="${p}/tcp" >/dev/null 2>&1 || true
    $SUDO firewall-cmd --permanent --add-port="${p}/udp" >/dev/null 2>&1 || true
    $SUDO firewall-cmd --reload >/dev/null 2>&1 || true
  fi
}

# ---------- 内核一: gost(单二进制下载) ----------
install_gost() {
  local arch tag ver file base url tmp
  case "$(uname -m)" in
    x86_64|amd64)   arch="amd64" ;;
    aarch64|arm64)  arch="arm64" ;;
    armv7l)         arch="armv7" ;;
    armv6l)         arch="armv6" ;;
    *) return 1 ;;
  esac
  tag=$(curl -fsSL --max-time 15 https://api.github.com/repos/go-gost/gost/releases/latest 2>/dev/null \
        | grep -o '"tag_name": *"[^"]*"' | head -1 | sed 's/.*: *"//; s/"$//')
  [ -n "$tag" ] || return 1
  ver="${tag#v}"
  file="gost_${ver}_linux_${arch}.tar.gz"
  tmp=$(mktemp -d) || return 1
  for base in \
    "https://github.com/go-gost/gost/releases/download/${tag}" \
    "https://gh-proxy.com/https://github.com/go-gost/gost/releases/download/${tag}" \
    "https://ghfast.top/https://github.com/go-gost/gost/releases/download/${tag}"
  do
    url="${base}/${file}"
    if curl -fL --max-time 180 -o "${tmp}/${file}" "$url" 2>/dev/null; then
      if tar -xzf "${tmp}/${file}" -C "$tmp" 2>/dev/null && [ -f "${tmp}/gost" ]; then
        $SUDO install -m 0755 "${tmp}/gost" "$INSTALL_BIN" || { rm -rf "$tmp"; return 1; }
        rm -rf "$tmp"
        return 0
      fi
    fi
  done
  rm -rf "$tmp"
  return 1
}

start_gost() {
  local port="$1" user="$2" pass="$3"
  if command -v systemctl >/dev/null 2>&1; then
    $SUDO tee "$SERVICE_FILE" >/dev/null <<EOF
[Unit]
Description=SOCKS5 proxy (gost)
After=network.target

[Service]
Type=simple
ExecStart=${INSTALL_BIN} -L socks5://${user}:${pass}@:${port}
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
    $SUDO systemctl daemon-reload || return 1
    $SUDO systemctl enable --now "$APP_NAME" >/dev/null 2>&1 || return 1
    return 0
  fi
  # 无 systemd 时退化为后台进程
  $SUDO nohup "$INSTALL_BIN" -L "socks5://${user}:${pass}@:${port}" >/var/log/${APP_NAME}.log 2>&1 &
  sleep 1
  return 0
}

# ---------- 内核二: dante(系统包, 兜底) ----------
install_dante() {
  local port="$1" user="$2" pass="$3" iface
  if command -v apt-get >/dev/null 2>&1; then
    $SUDO apt-get update -qq >/dev/null 2>&1 || true
    $SUDO apt-get install -y -qq dante-server >/dev/null 2>&1 || return 1
  elif command -v dnf >/dev/null 2>&1; then
    $SUDO dnf install -y dante-server >/dev/null 2>&1 || return 1
  elif command -v yum >/dev/null 2>&1; then
    $SUDO yum install -y dante-server >/dev/null 2>&1 || return 1
  else
    return 1
  fi
  command -v danted >/dev/null 2>&1 || return 1

  if ! id "$user" >/dev/null 2>&1; then
    $SUDO useradd -M -s /bin/false "$user" 2>/dev/null || $SUDO useradd -s /bin/false "$user" || return 1
  fi
  echo "${user}:${pass}" | $SUDO chpasswd || return 1

  iface=$(ip route 2>/dev/null | awk '/^default/ {print $5; exit}')
  [ -n "$iface" ] || iface="eth0"
  $SUDO tee "$DANTE_CONF" >/dev/null <<EOF
logoutput: stderr
internal: 0.0.0.0 port = ${port}
external: ${iface}
socksmethod: username
user.privileged: root
user.unprivileged: nobody
client pass {
  from: 0.0.0.0/0 to: 0.0.0.0/0
  log: connect disconnect
}
socks pass {
  from: 0.0.0.0/0 to: 0.0.0.0/0
  log: connect disconnect
}
EOF
  if command -v systemctl >/dev/null 2>&1; then
    $SUDO systemctl enable --now danted >/dev/null 2>&1 || return 1
  else
    $SUDO service danted start >/dev/null 2>&1 || return 1
  fi
  return 0
}

# ---------- 二维码(多路兜底) ----------
print_qr() {
  local text="$1" enc=""
  [ "${NO_QR:-}" = "1" ] && return 0
  if ! command -v qrencode >/dev/null 2>&1 && command -v apt-get >/dev/null 2>&1; then
    $SUDO apt-get install -y -qq qrencode >/dev/null 2>&1 || true
  fi
  if command -v qrencode >/dev/null 2>&1; then
    qrencode -t ANSIUTF8 "$text" && return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    if python3 - "$text" <<'PYEOF'
import sys
try:
    import qrcode
    qr = qrcode.QRCode(border=1)
    qr.add_data(sys.argv[1])
    qr.make()
    qr.print_ascii(invert=True)
except Exception:
    sys.exit(1)
PYEOF
    then
      return 0
    fi
    enc=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "$text" 2>/dev/null) || enc=""
  fi
  if [ -n "$enc" ]; then
    curl -fsS --max-time 10 "https://qrenco.de/${enc}" 2>/dev/null && return 0
  fi
  yellow "(二维码生成失败, 直接复制上面的链接即可)"
}

# ---------- 卸载 ----------
uninstall() {
  if command -v systemctl >/dev/null 2>&1; then
    $SUDO systemctl disable --now "$APP_NAME" >/dev/null 2>&1 || true
    $SUDO systemctl disable --now danted >/dev/null 2>&1 || true
    $SUDO systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  $SUDO rm -f "$SERVICE_FILE" "$INSTALL_BIN" "$DANTE_CONF"
  $SUDO rm -rf "$INFO_DIR"
  pkill -f "gost -L socks5" >/dev/null 2>&1 || true
  green "已卸载 SOCKS5 服务(若用过 dante 兜底, 系统用户与软件包保留, 可自行清理)。"
  exit 0
}

# ---------- 主流程 ----------
[ "${1:-}" = "--uninstall" ] && uninstall

S_USER="${SOCKS_USER:-u$(rand_str 7)}"
S_PASS="${SOCKS_PASS:-$(rand_str 16)}"
PORT="$(pick_port)"
[ -n "$PORT" ] || { red "端口选择失败"; exit 1; }

info "==> 部署 SOCKS5 代理"
info "    端口: ${PORT}(自动挑选/指定)"
info "    正在下载 gost 内核..."

if install_gost; then
  BACKEND="gost"
  start_gost "$PORT" "$S_USER" "$S_PASS" || { red "gost 启动失败"; exit 1; }
else
  yellow "gost 下载失败, 改用系统包 dante 兜底..."
  if install_dante "$PORT" "$S_USER" "$S_PASS"; then
    BACKEND="dante"
  else
    red "部署失败: gost 与 dante 均不可用, 请检查网络后重试。"
    exit 1
  fi
fi

open_firewall "$PORT"
sleep 2

IP="$(get_public_ip)"
LINK="socks5://${S_USER}:${S_PASS}@${IP}:${PORT}"

$SUDO mkdir -p "$INFO_DIR" 2>/dev/null || true
$SUDO tee "$INFO_FILE" >/dev/null 2>&1 <<EOF || true
backend=${BACKEND}
link=${LINK}
port=${PORT}
user=${S_USER}
pass=${S_PASS}
ip=${IP}
EOF

# 自检: 经本地代理真实访问外网
TEST_IP=$(curl -fsS --max-time 12 -x "socks5h://${S_USER}:${S_PASS}@127.0.0.1:${PORT}" https://api.ipify.org 2>/dev/null | tr -d ' \r\n') || TEST_IP=""

echo
green "================ 部署成功 ================"
info "内核: ${BACKEND}"
if [ -n "$TEST_IP" ]; then
  green "自检: 通过(经代理出口 IP: ${TEST_IP})"
else
  yellow "自检: 未通过(可能云厂商安全组未放行或服务尚在启动), 请以客户端实测为准"
fi
echo
info "SOCKS5 链接(复制导入客户端):"
green "${LINK}"
echo
info "二维码(用客户端扫码导入):"
print_qr "$LINK"
echo
info "连接信息已保存: ${INFO_FILE}"
info "管理: systemctl status ${APP_NAME}  |  日志: journalctl -u ${APP_NAME} -f"
info "卸载: 重新运行本脚本加 --uninstall"
yellow "提醒: 云厂商控制台的安全组/防火墙需放行 ${PORT} 端口(TCP+UDP), 否则外网连不上。"
