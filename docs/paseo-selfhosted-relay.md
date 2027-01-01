# Paseo 自建中转（relay）部署文档

> 部署日期：2026-12-30
> 服务器：LingBuilder灵码服务器（4-1-13 阿里云 ECS）
> 公网 IP：`47.122.109.154`
> 系统：Ubuntu 24.04.2 LTS（x86_64），Docker 29.7.2 / Docker Compose v5.5.0

## 1. 总体架构

```
手机 Paseo App / 桌面 App / 网页版
        │  wss://relay.lingbuilder.com  (443, TLS + E2EE Noise NK)
        ▼
nginx (宿主，宝塔)  ──反代──▶  paseo-relay 容器 (127.0.0.1:4000)
                                      ▲
                                      │  wss 出站连接
                            paseo daemon 容器 (端口 6767)
                                      │
                               /opt/paseo/workspace
```

- 中转服务器只做加密帧转发，端到端加密（Noise NK），中转看不到 Prompt、代码、diff 等内容。
- 域名：`relay.lingbuilder.com`（主域名 `lingbuilder.com` 的 A 记录本来就指向同一台服务器）。
- 服务器上原有的 lingbuilder 业务（nginx 80/443、`app-*` 容器等）未改动。

## 2. 网络延迟实测

| 链路 | 平均 RTT | 说明 |
| --- | --- | --- |
| 电脑 → 服务器（ping 20 次） | **30ms** | 30–32ms，0% 丢包，抖动 ±1–2ms |
| 手机（Wi-Fi）→ 服务器（ping 20 次） | **34.2ms** | 同 Wi-Fi 网络 |
| 手机（移动数据）→ 服务器（ping 20 次） | **69.7ms** | 4G/5G |

结论：手机走移动数据经中转直接连服务器上的 daemon ≈ 70ms，可以控制在 100ms 以内。

## 3. 容器部署

镜像统一使用南京大学 GHCR 镜像源 `ghcr.nju.edu.cn`（服务器直连 `ghcr.io` 拉取会卡住）。

### 3.1 Paseo daemon

- 目录：`/opt/paseo/`
- Compose 文件：`/opt/paseo/docker-compose.yml`

```yaml
services:
  paseo:
    image: ghcr.nju.edu.cn/getpaseo/paseo:latest
    container_name: paseo
    restart: unless-stopped
    ports:
      - "6767:6767"
    environment:
      PASEO_PASSWORD: "Paseo-5fe1a5d925c9"
      PASEO_RELAY_ENABLED: "true"
      PASEO_RELAY_ENDPOINT: "wss://relay.lingbuilder.com"
    volumes:
      - ./home:/home/paseo
      - ./workspace:/workspace
```

- 挂载：`/opt/paseo/home`（`/home/paseo`，daemon 状态、`.paseo/config.json`、agent 凭据）、`/opt/paseo/workspace`（`/workspace`，代码目录）；目录属主 `1000:1000`（容器内 `paseo` 用户）。
- daemon 版本：`0.23.2`，serverId：`srv_o42_IBldrKZj`。
- 容器内置 web UI 与 `/api/health` 健康检查，镜像里**未安装** Claude Code / Codex 等 agent CLI。

### 3.2 paseo-relay（中转）

- 目录：`/opt/paseo-relay/`
- Compose 文件：`/opt/paseo-relay/docker-compose.yml`

```yaml
services:
  paseo-relay:
    image: ghcr.nju.edu.cn/getpaseo/paseo-relay:latest
    container_name: paseo-relay
    restart: unless-stopped
    ports:
      - "127.0.0.1:4000:4000"
```

- 只绑定本机回环 `127.0.0.1:4000`，公网访问全部经 nginx 443 进入。
- 健康检查：`GET /health`（存活）、`GET /ready`（就绪），本地均返回 200。
- 协议入口：`https://relay.lingbuilder.com/ws`（WebSocket，HTTP/1.1 Upgrade）。

## 4. DNS 解析

域名 `lingbuilder.com` 的 NS 为阿里云 `dns11.hichina.com` / `dns12.hichina.com`。

在阿里云「云解析 DNS → 域名解析 → lingbuilder.com → 解析设置」新增一条记录：

| 字段 | 值 |
| --- | --- |
| 记录类型 | `A` |
| 主机记录 | `relay` |
| 解析线路 | 默认 |
| 记录值 | `47.122.109.154` |
| TTL | 10 分钟（600） |

验证：`nslookup relay.lingbuilder.com 8.8.8.8` 应返回 `47.122.109.154`。

## 5. HTTPS 证书

- 工具：`acme.sh`（`~/.acme.sh/acme.sh`，webroot 模式，目录 `/www/wwwroot/lingbuilder.com`）
- 签发命令：
  ```bash
  ~/.acme.sh/acme.sh --issue -d relay.lingbuilder.com \
    -w /www/wwwroot/lingbuilder.com --keylength ec-256 --server letsencrypt
  ```
- 已安装到宝塔证书路径（`--install-cert`，`--reloadcmd 'nginx -s reload'`）：
  - 证书：`/www/server/panel/vhost/cert/relay.lingbuilder.com/fullchain.pem`
  - 私钥：`/www/server/panel/vhost/cert/relay.lingbuilder.com/privkey.pem`
- 有效期至：2027-03-30；acme.sh 定时任务（每天 2/8/14/20 点 `--cron`）自动续期。

## 6. nginx 配置

文件：`/www/server/panel/vhost/nginx/relay.lingbuilder.com.conf`（宝塔 vhost 目录，主配置已 include）。

- 80 端口：保留 `/.well-known/acme-challenge/` 给 acme.sh 验证，其余 301 跳 HTTPS。
- 443 端口：HTTP/2 + TLS，`location /` 反代 `http://127.0.0.1:4000`，带 `Upgrade` / `Connection "upgrade"` WebSocket 头，
  `proxy_read_timeout 3600s`、`proxy_buffering off`。
- 日志：`/www/wwwlogs/relay.lingbuilder.com.log`、`/www/wwwlogs/relay.lingbuilder.com.error.log`。

常用检查命令：

```bash
nginx -t && nginx -s reload
curl -s https://relay.lingbuilder.com/health   # {"status":"ok"}
curl -s https://relay.lingbuilder.com/ready    # 200
```

## 7. 防火墙与安全组

- 服务器 ufw：已放行 `6767/tcp`（daemon 直连端口，预留）；`80/443` 原本已放行。
- 阿里云安全组：`443` 原本已开放；**6767 未放行**，所以目前公网直连 `http://47.122.109.154:6767` 不通。
  走中转不需要额外开端口；如要用网页版直连，需在安全组入方向放行 `6767/6767`（建议限制来源 IP）。

## 8. 连接信息（敏感）

| 项目 | 值 |
| --- | --- |
| 中转地址（endpoint） | `wss://relay.lingbuilder.com`（端口 443） |
| daemon 密码 | `Paseo-5fe1a5d925c9` |
| serverId | `srv_o42_IBldrKZj` |
| 直连地址（需开安全组） | `47.122.109.154:6767` |

### 8.1 配对链接（手机扫码/打开，或 App 内「粘贴配对链接」）

```
https://app.paseo.sh/#offer=eyJ2IjoyLCJzZXJ2ZXJJZCI6InNydl9vNDJfSUJsZHJLWmoiLCJkYWVtb25QdWJsaWNLZXlCNjQiOiJwbG5xNmp5K3pDQ0R6ZDFKakdlRE5mRWZld1FmS2dvWWJNVjVETUc5QlY0PSIsInJlbGF5Ijp7ImVuZHBvaW50IjoicmVsYXkubGluZ2J1aWxkZXIuY29tOjQ0MyIsInVzZVRscyI6dHJ1ZX0sIm1pbmltdW1TZWN1cml0eU1vZGUiOiJwcm90ZWN0ZWQifQ
```

### 8.2 Connection URI

```
relay://relay.lingbuilder.com:443/srv_o42_IBldrKZj?key=plnq6jy%2BzCCDzd1JjGeDNfEfewQfKgoYbMV5DMG9BV4%3D&ssl=true&security=protected
```

> 注意：配对链接 / Connection URI 等同密码，泄露后可被用来连接 daemon。泄露后重新生成：

```bash
docker exec -u paseo paseo sh -lc 'HOME=/home/paseo paseo daemon pair --relay'
```

## 9. 常用运维命令

```bash
# 查看容器状态
docker ps --filter name=paseo

# daemon 状态（含 relay 连接状态）
docker exec -u paseo paseo sh -lc 'HOME=/home/paseo paseo daemon status' | grep -E 'relay|endpoint|connectedDaemon'

# 日志
docker logs paseo --tail 100
docker logs paseo-relay --tail 100

# 更新镜像（在对应目录执行）
cd /opt/paseo && docker compose pull && docker compose up -d
cd /opt/paseo-relay && docker compose pull && docker compose up -d

# 重新生成配对链接
docker exec -u paseo paseo sh -lc 'HOME=/home/paseo paseo daemon pair --relay'
```

## 10. 后续待办

- [ ] 容器内安装 agent CLI（如 Claude Code / Codex）：新建子镜像 `FROM ghcr.nju.edu.cn/getpaseo/paseo:latest`，`USER root`，`RUN npm install -g @anthropic-ai/claude-code` 等，然后在 `/opt/paseo/docker-compose.yml` 切换 `image:`。
- [ ] 如需公网直接访问 web UI，在阿里云安全组放行 6767/tcp。
- [ ] 首次手机配对后确认 `relay: connected` 且能正常打开工作区。
