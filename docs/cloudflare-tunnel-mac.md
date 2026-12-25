# Mac 上 Paseo daemon 配置自有 Cloudflare 隧道（paseo.msimgimg.xyz）

> 记录时间：2026-12-26  
> 适用场景：macOS 上运行 Paseo daemon，通过自有域名 `paseo.msimgimg.xyz` 的公网入口访问；鸿蒙 NEXT 客户端内置的「CF 隧道」通道即直连 `paseo.msimgimg.xyz:443`（`directTcp` + TLS）。

---

## 0. 原理与前提

```
Paseo App / 浏览器 / 鸿蒙客户端
        │  HTTPS / WSS  (443)
        ▼
Cloudflare 边缘（paseo.msimgimg.xyz）
        │  命名隧道（cloudflared 主动出站，无需公网 IP / 端口转发）
        ▼
Mac 上的 cloudflared ──► http://127.0.0.1:6767（Paseo daemon）
```

- Paseo 内置的 Cloudflare Tunnel 插件 / 主机卡片**只支持临时 quick tunnel**（随机 `*.trycloudflare.com`），不支持命名隧道和自定义域名（见上游 `docs/plugins.md:130`）。自定义域名必须由本机用 `cloudflared` 手动创建命名隧道。
- 前提：`msimgimg.xyz` 的 DNS 托管在 Cloudflare。
- daemon 保持默认监听 `127.0.0.1:6767`，不要改成 `0.0.0.0`，公网入口只走 cloudflared。

---

## 1. 确认 Mac 上的 daemon 正常

```bash
# Desktop 自带 daemon 时，paseo 可能不在 PATH，用应用内 CLI：
/Applications/Paseo.app/Contents/Resources/bin/paseo daemon status --json
curl http://127.0.0.1:6767/api/health
```

如果安装过 CLI 也可以直接用 `paseo` 命令。下文命令中的 `paseo` 均可替换为上面的完整路径。

---

## 2. 配置 Paseo daemon（密码 + 域名白名单）

隧道入口公网可达，必须先设密码；同时把域名加入 DNS 重绑定白名单，否则返回 `403 Host not allowed`：

```bash
paseo daemon set-password
paseo daemon config set daemon.hostnames '[".msimgimg.xyz"]'
paseo daemon reload
```

- `[".msimgimg.xyz"]` 匹配该域名及其全部子域；也可写精确值 `["paseo.msimgimg.xyz"]`。
- `daemon.hostnames` 支持热重载；`daemon set-password` 立即生效。

如需浏览器直接打开 `https://paseo.msimgimg.xyz`，再启用内置 Web UI（需重启 daemon）：

```bash
paseo daemon config set features.webUi.enabled true
paseo daemon restart
```

只用 Paseo App 的「直接连接」可以不启用 Web UI。

---

## 3. 在 Mac 上创建并运行 Cloudflare 命名隧道

```bash
brew install cloudflared
cloudflared tunnel login          # 浏览器中选择 msimgimg.xyz 授权，生成 ~/.cloudflared/cert.pem
cloudflared tunnel create paseo   # 记下输出的 Tunnel UUID
cloudflared tunnel route dns paseo paseo.msimgimg.xyz
```

创建 `~/.cloudflared/config.yml`：

```yaml
tunnel: paseo
credentials-file: /Users/<你的用户名>/.cloudflared/<TUNNEL-UUID>.json
ingress:
  - hostname: paseo.msimgimg.xyz
    service: http://127.0.0.1:6767
  - service: http_status:404
```

先在前台测试：

```bash
cloudflared tunnel run paseo
```

另开终端验证：

```bash
curl -i https://paseo.msimgimg.xyz/api/health
```

返回 200 即通。

配置要点：

- `service` 必须是 `http://`，TLS 由 Cloudflare 边缘终止。
- cloudflared 会自动保留 `Host: paseo.msimgimg.xyz`、附带 `X-Forwarded-Proto: https`，并支持 `/ws` 的 WebSocket 升级。
- cloudflared 从回环地址连 daemon，daemon 默认 `trustedProxies: ["loopback"]` 已可信，无需额外配置。

---

## 4. 让隧道常驻

```bash
sudo cloudflared service install
```

若未自动读取配置，可执行：

```bash
sudo cloudflared --config ~/.cloudflared/config.yml service install
```

确认服务状态：

```bash
sudo launchctl list | grep cloudflared
cloudflared tunnel info paseo
```

### 备选：Zero Trust 面板托管

在 Cloudflare Zero Trust 面板创建隧道，Public Hostname 填：

- 子域：`paseo`，域：`msimgimg.xyz`
- 服务类型：`HTTP`，URL：`localhost:6767`

然后在 Mac 上执行：

```bash
sudo cloudflared service install <TUNNEL_TOKEN>
```

第 2 步的 daemon 配置仍然必须完成。

---

## 5. 用 Paseo 客户端连接

在另一台设备的 Paseo 中：**设置 → 添加主机 → 直接连接**

| 字段 | 值 |
| --- | --- |
| Host | `paseo.msimgimg.xyz` |
| 端口 | `443` |
| 使用 SSL | 开启 |
| 守护进程密码 | 第 2 步设置的密码 |

等价于直连端点 `paseo.msimgimg.xyz:443`（`wss://`），与鸿蒙客户端内置的 `BUILTIN_CF_TUNNEL_ENDPOINT = 'paseo.msimgimg.xyz:443'` 一致。

- Mac 本机的 Paseo 客户端直接连本地 daemon 即可，不需要绕隧道。
- 浏览器访问：`https://paseo.msimgimg.xyz`（需启用 Web UI）。

---

## 6. 常见报错排查

| 现象 | 原因 / 处理 |
| --- | --- |
| `403 Host not allowed` | 未配置 `daemon.hostnames` 或未 `paseo daemon reload` |
| 页面能打开但一直连不上 | WebSocket 未升级，或 `X-Forwarded-Proto` 未传；确认走的是 cloudflared 内置 HTTP 路由 |
| 502 / Cloudflare 1033 | daemon 未监听 `127.0.0.1:6767`，或隧道未运行 / DNS 记录未创建 |
| App 提示需要密码 / 密码错误 | daemon 已设密码但直连配置未填或填错 |
| 浏览器被 Cloudflare Access 拦住但 App 连不上 | App 直连无法完成交互式 Access 登录；给 App 用的主机名不要挂交互式 Access，靠 daemon 密码保护即可 |

---

## 7. 参考文档

- [自托管 Web UI](https://paseo.sh/docs/server/web-ui)
- [访问与权限](https://paseo.sh/docs/server/access-and-permissions)
- [安全概览（DNS 重绑定防护）](https://paseo.sh/docs/security)
- [Cloudflare 命名隧道文档](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/)
