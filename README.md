# socks5 一键部署

一条命令在 Linux 服务器上部署带账号密码的 SOCKS5 代理，博采众长：

- **双内核兜底**：优先 [gost](https://github.com/go-gost/gost)（单二进制、多镜像源下载），失败自动改用系统包 dante-server
- **智能选端口**：自动从 20000–60000 里挑一个未占用的高位端口，不用自己想
- **自动生成账号密码**：纯字母数字，免 URL 编码烦恼，链接可直接导入客户端
- **systemd 守护**：开机自启、崩溃自动重启
- **部署后自检**：经本地代理真实访问外网验证可用性
- **链接 + 二维码**：成功后输出 `socks5://` 链接和终端二维码（qrencode / Python / 在线 ASCII 三路兜底），扫码即可导入

## 一键安装

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/x90ppw/socks5/main/install.sh)
```

成功后终端会显示：

```
SOCKS5 链接(复制导入客户端):
socks5://uXXXXXXX:XXXXXXXXXXXXXXXX@你的服务器IP:端口
二维码(用客户端扫码导入):
████ ...
```

连接信息同时保存在服务器 `/etc/gost-socks5/info.txt`。

## 自定义（可选）

```bash
# 指定端口
SOCKS_PORT=23456 bash <(curl -fsSL https://raw.githubusercontent.com/x90ppw/socks5/main/install.sh)

# 指定账号密码
SOCKS_USER=abc SOCKS_PASS=xyz123456 bash <(curl -fsSL https://raw.githubusercontent.com/x90ppw/socks5/main/install.sh)

# 不显示二维码
NO_QR=1 bash <(curl -fsSL https://raw.githubusercontent.com/x90ppw/socks5/main/install.sh)
```

## 管理

```bash
systemctl status gost-socks5     # 查看状态(gost 内核)
journalctl -u gost-socks5 -f     # 实时日志
systemctl restart gost-socks5    # 重启
```

## 卸载

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/x90ppw/socks5/main/install.sh) --uninstall
```

## 注意事项

- 需要 root 或 sudo；支持 Debian/Ubuntu、RHEL 系（dante 兜底路径），架构 x86_64 / arm64 / armv7 / armv6
- **云厂商安全组/防火墙务必放行所选端口（TCP+UDP）**，脚本会尝试放行本机 ufw/firewalld，但控制台安全组只能自己开
- 重复运行脚本会以新的端口/账号密码重新部署
- 自检未通过多半是安全组未放行，请以客户端（小火箭、v2rayN、Clash 等）实测为准

## 免责声明

仅供合法用途（远程办公、开发调试等），使用者自行承担合规责任。
