# Paseo HarmonyOS 上游同步、离线包构建与真机推送总结

> 最近更新：2026-12-28（同步 `v0.23.0`）  
> 适用仓库：`T:\github\paseo`（上游主仓） + `T:\github\paseo\HarmonyOS`（鸿蒙 NEXT 客户端）

---

## 1. 本次更新概览

| 项目 | 更新前 | 更新后 |
| --- | --- | --- |
| 鸿蒙内置 Web 前端版本 | `v0.22.4`（`d5ddd33b1`，2026-12-25） | `v0.23.0` + `origin/main` 最新（`290169715`，2026-12-28） |
| 本地主仓 `HEAD` | `d5ddd33b1` | `290169715`（快进合并 267 个提交） |
| 影响前端/协议的提交 | — | 203 个（涉及 `app`/`client`/`protocol`/`plugin`/`relay`/`highlight`） |
| 最终产物 | `entry-default-signed.hap`（26.66 MB） | `entry-default-signed.hap`（28.41 MB） |
| 推送目标真机 | `6UNBB26324039261` | 待推送（本次会话未连接真机） |

### 2026-12-26 同步记录（`v0.22.4`）
- 鸿蒙内置 Web 前端从约 `v0.21.3` 升级到 `v0.22.4` + `origin/main`（`d5ddd33b1`），本地主仓从 `31aa498a5`（`v0.18.0`）快进合并 1558 个提交。
- 驱动因素：鉴权与配对协议重构（`access-decouple` / `single-host-access-ux`）、多账号与 Provider 协议变更（`multi-account` / `settings-providers`）、插件与 Web 渲染升级（`plugin-sdk-parity` / `plugins-ux` / `plugin-approval-hash` / `code-block-renderers` / `prompt-pills` / `markdown-matchers`）。
- 已推送真机 `6UNBB26324039261`（覆盖安装成功）。

---

## 2. 完整流程与关键避坑经验

### 2.1 拉取上游代码（使用本机 Clash 代理）
直连 GitHub 拉取大跨度提交极易超时，推荐通过临时 `-c` 参数走本机 Clash（如 `127.0.0.1:7897`），避免污染全局 Git 配置：

```powershell
git -C T:\github\paseo -c http.proxy=http://127.0.0.1:7897 -c https.proxy=http://127.0.0.1:7897 fetch origin --prune
git -C T:\github\paseo checkout -- package-lock.json packages/cli/bin/paseo
git -C T:\github\paseo merge --ff-only origin/main
```

> **经验**：`HarmonyOS/` 是嵌套在主仓目录下的独立 Git 仓库，主仓执行 `merge --ff-only` 不会影响 `HarmonyOS/` 目录。

---

### 2.2 依赖安装与 `patch-package` 避坑（核心踩坑点）

本次在 Windows + monorepo 下执行 `npm install` 遇到 **3 个典型卡点**：

1. **卡点 1：代理连接官方源偶发卡死 + 下载无用大体积二进制**
   - 构建 Web 离线包不需要 Electron 和 Playwright 浏览器二进制。
   - **解决**：设置 `ELECTRON_SKIP_BINARY_DOWNLOAD=1`、`PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1`，并改用国内镜像 `https://registry.npmmirror.com`。

2. **卡点 2：`react-native-enriched-markdown` 的 `postinstall` 挂起**
   - 该包的 `postinstall.mjs` 会去 GitHub 下载 iOS/Android 原生 tree-sitter 语法源码与 RaTeX XCFramework，在无代理环境下会长时间卡死，而 Web 构建完全不需要这些原生资产。
   - **解决**：安装阶段使用 `--ignore-scripts` 跳过子包原生下载脚本，随后**单独执行根目录 `npm run postinstall`**。

3. **卡点 3：直接运行 `node scripts/postinstall-patches.mjs` 找不到 `patch-package.cmd`**
   - 直接用 `node` 执行时 `node_modules/.bin` 不在 `PATH` 中，会导致脚本误判补丁应用失败并删除对应依赖目录。
   - **解决**：必须通过 `npm run postinstall` 调用（npm 会自动将 `node_modules/.bin` 注入 `PATH`）。

**推荐标准命令（实测 20 秒内完成）：**

```powershell
$env:ELECTRON_SKIP_BINARY_DOWNLOAD = "1"
$env:PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1"
Set-Location T:\github\paseo

# 1) 跳过子包原生下载脚本，快速安装依赖
npm install --registry=https://registry.npmmirror.com --no-audit --no-fund --prefer-offline --ignore-scripts

# 2) 通过 npm 单独执行根目录补丁脚本（确保 patch-package.cmd 在 PATH 中）
npm run postinstall
```

> **卡点 4**：若 `npm run postinstall` 报 `react-native-svg` 补丁不匹配并自动删除 `packages/app/node_modules/react-native-svg`，重新执行一次上面的 `npm install`（`--ignore-scripts`）再跑 `npm run postinstall` 即可（旧版已打过补丁的残留目录会导致首次不匹配）。

---

### 2.3 构建 `@getpaseo/app` Web 静态包

```powershell
Set-Location T:\github\paseo
npm run build:web --workspace=@getpaseo/app
```

该命令会自动依次构建内部工作区依赖（`@getpaseo/protocol`、`@getpaseo/relay`、`@getpaseo/client`、`@getpaseo/highlight`、`@getpaseo/expo-two-way-audio`、`@getpaseo/plugin`），然后执行 `expo export --platform web`，产物输出到 `T:\github\paseo\packages\app\dist\`。

---

### 2.4 同步到 `rawfile/paseo-web` 并保留 ArkWeb `tcp://` URL 垫片（极易遗漏）

鸿蒙 ArkWeb 内核解析非标准协议 `tcp://127.0.0.1:6767` 时，`new URL(...)` 的 `hostname` / `port` 可能为空。原 `HarmonyOS/entry/src/main/resources/rawfile/paseo-web/index.html` 在 `</head>` 前注入了 `window.__paseoTcpUrlPatched` 兼容垫片。

**直接覆盖 `dist` 会抹掉该垫片！** 每次覆盖后都必须自动补回：

```powershell
$src = "T:\github\paseo\packages\app\dist"
$dst = "T:\github\paseo\HarmonyOS\entry\src\main\resources\rawfile\paseo-web"

if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
Copy-Item -Recurse -Force $src $dst

$indexPath = Join-Path $dst "index.html"
$html = [System.IO.File]::ReadAllText($indexPath, [System.Text.UTF8Encoding]::new($false))
$shim = @'
<script>
      (function () {
        if (window.__paseoTcpUrlPatched) return;
        window.__paseoTcpUrlPatched = true;
        var NativeURL = window.URL;
        try {
          var probe = new NativeURL('tcp://127.0.0.1:6767');
          if (probe.hostname === '127.0.0.1' && probe.port === '6767') return;
        } catch (e) {}
        function formatTcp(inner) {
          var s = inner.toString().replace(/^http:/i, 'tcp:');
          if (inner.pathname === '/') {
            s = s.replace(/^(tcp:\/\/[^/?#]+)\//i, '$1');
          }
          return s;
        }
        function PatchedURL(input, base) {
          var str = String(input);
          if (base === undefined && /^tcp:\/\//i.test(str)) {
            var inner = new NativeURL('http://' + str.slice(6));
            return {
              protocol: 'tcp:',
              get hostname() { return inner.hostname; },
              set hostname(v) { inner.hostname = v; },
              get host() { return inner.host; },
              set host(v) { inner.host = v; },
              get port() { return inner.port; },
              set port(v) { inner.port = v; },
              get username() { return inner.username; },
              get password() { return inner.password; },
              get pathname() { return inner.pathname === '/' ? '' : inner.pathname; },
              get search() { return inner.search; },
              get searchParams() { return inner.searchParams; },
              get hash() { return inner.hash; },
              get origin() { return 'null'; },
              get href() { return formatTcp(inner); },
              toString: function () { return formatTcp(inner); },
              toJSON: function () { return formatTcp(inner); }
            };
          }
          return base !== undefined ? new NativeURL(input, base) : new NativeURL(input);
        }
        PatchedURL.prototype = NativeURL.prototype;
        if (NativeURL.createObjectURL) PatchedURL.createObjectURL = NativeURL.createObjectURL.bind(NativeURL);
        if (NativeURL.revokeObjectURL) PatchedURL.revokeObjectURL = NativeURL.revokeObjectURL.bind(NativeURL);
        if (NativeURL.canParse) PatchedURL.canParse = NativeURL.canParse.bind(NativeURL);
        window.URL = PatchedURL;
      })();
    </script>
</head>
'@

if ($html -notmatch '__paseoTcpUrlPatched') {
  $html = $html -replace '</head>', $shim
  [System.IO.File]::WriteAllText($indexPath, $html, [System.Text.UTF8Encoding]::new($false))
}
```

---

### 2.5 命令行编译与签名 HAP

使用 DevEco Studio 自带的 Node 与 Hvigor，无需打开 IDE：

```powershell
$deveco = "C:\Program Files\Huawei\DevEco Studio"
$env:DEVECO_SDK_HOME = "$deveco\sdk"
$env:PATH = "$deveco\tools\node;$deveco\tools\hvigor\bin;$env:PATH"

Set-Location T:\github\paseo\HarmonyOS
& "$deveco\tools\hvigor\bin\hvigorw.bat" assembleHap `
  --mode module `
  -p module=entry@default `
  -p product=default `
  -p buildMode=debug `
  --no-daemon
```

编译成功后输出目录为 `T:\github\paseo\HarmonyOS\entry\build\default\outputs\default\`：
- `entry-default-signed.hap`：已签名包（**真机与模拟器安装必须用此文件**）
- `entry-default-unsigned.hap`：未签名包（不能直接安装到真机）

> **注意**：签名配置保存在 `build-profile.json5` 中（含本机自动签名证书与设备 UDID 绑定）。若更换新手机，需在 DevEco Studio 的 **File -> Project Structure -> Signing Configs** 重新触发一次自动签名以将新设备 UDID 写入 profile。

---

## 3. 推送并安装到鸿蒙真机（`hdc` 专项指南）

### 3.1 工具路径
DevEco Studio 内置 `hdc.exe` 位于：
```text
C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe
```

### 3.2 前置准备（手机端）
1. 手机开启 **设置 -> 关于手机 -> 连续点击版本号** 打开开发者选项。
2. 在 **系统 -> 开发者选项** 中开启 **USB 调试**。
3. 使用数据线连接电脑后，在手机弹窗中点击 **始终信任此电脑**。

### 3.3 识别真机与避免误推模拟器
当电脑同时运行 DevEco 本地模拟器与连接真机时，`hdc list targets` 会返回多个目标：
- **本地模拟器**：形如 `127.0.0.1:5555`
- **USB 真机**：形如 `6UNBB26324039261`（硬件序列号）

推荐脚本自动优先选择非 `127.0.0.1:` 的真机设备并覆盖安装（`-r` 保留本地主机配置与缓存）：

```powershell
$hdc = "C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"
$hap = "T:\github\paseo\HarmonyOS\entry\build\default\outputs\default\entry-default-signed.hap"

$targets = @(& $hdc list targets | Where-Object { $_ -and $_ -notmatch 'Empty' -and $_.Trim() -ne '' })
if ($targets.Count -eq 0) {
  throw "未检测到已连接的鸿蒙设备，请检查 USB 调试与信任授权。"
}

# 优先选择真机（排除 127.0.0.1:* 模拟器）
$device = ($targets | Where-Object { $_ -notmatch '^127\.0\.0\.1:' } | Select-Object -First 1)
if (-not $device) { $device = $targets[0] }
$device = $device.Trim()

Write-Host "Installing to device: $device"
& $hdc -t $device install -r $hap
```

看到如下输出即代表安装成功：
```text
[Info]App install path:T:\github\paseo\HarmonyOS\entry\build\default\outputs\default\entry-default-signed.hap msg:install bundle successfully.
AppMod finish
```

### 3.4 常见推送失败排查

| 现象 / 报错关键词 | 原因 | 解决方法 |
| --- | --- | --- |
| `hdc list targets` 返回 `[Empty]` | 未开 USB 调试、数据线仅充电或未信任电脑 | 更换数据线，手机重新插拔并确认信任弹窗；必要时执行 `hdc kill -r` 重启服务 |
| `install failed due to grant request permissions failed` / `verify signature failed` | 误装了 `unsigned.hap`，或签名 profile 不包含当前手机 UDID | 确认路径为 `entry-default-signed.hap`；在 DevEco Studio 重新生成自动签名 |
| `signature inconsistent` / 覆盖安装冲突 | 手机里已有不同证书签名的旧版本 | 先卸载旧版 `hdc -t <target> uninstall <bundleName>` 再执行 `install` |
| Web 页面更新后仍是旧界面或白屏 | ArkWeb 缓存或 `tcp://` 垫片缺失 | 检查 `rawfile/paseo-web/index.html` 是否含 `__paseoTcpUrlPatched`，或通过悬浮球 `⚡` 刷新/重装 |

### 3.5 真机调试高频 `hdc` 命令

```powershell
$hdc = "C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"
$device = "6UNBB26324039261"

# 1) USB 反向端口转发：手机内直接填 127.0.0.1:6767 连接电脑 Daemon（免防火墙/免局域网同段）
& $hdc -t $device rport tcp:6767 tcp:6767

# 2) 查看当前已配置的转发规则
& $hdc -t $device fport ls

# 3) 实时查看离线资源拦截与桥接日志
& $hdc -t $device shell "hilog -T PaseoOfflineAsset"
```

---

## 4. 后续迭代检查清单

每次重新同步上游并推送真机前，按顺序核对：
- [ ] `git fetch` 确认上游是否涉及 `packages/app`、`packages/client`、`packages/protocol`、`packages/plugin` 变更
- [ ] 使用 `--ignore-scripts` + `npm run postinstall` 完成依赖同步与全部 `patch-package` 补丁应用
- [ ] `npm run build:web --workspace=@getpaseo/app` 零报错导出 `dist/`
- [ ] 同步到 `rawfile/paseo-web` 后确认 `index.html` 已包含 `__paseoTcpUrlPatched`
- [ ] `hvigorw.bat assembleHap` 产物时间戳已刷新且 `SignHap` 成功
- [ ] `hdc -t <真机ID> install -r entry-default-signed.hap` 返回 `install bundle successfully.`
