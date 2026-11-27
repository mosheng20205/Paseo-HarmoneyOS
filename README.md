# Paseo HarmonyOS NEXT 客户端

基于 **HarmonyOS NEXT（ArkTS / Stage 模型 / ArkWeb）** 实现的 [Paseo](https://paseo.sh) 客户端，内置离线 Web 前端资源包，开箱即用，支持直连本地/局域网 Paseo Daemon 及公网中继，完整兼容 Paseo 动态插件生态。

---

## 核心特性

### 1. 离线内置前端 + 虚拟安全域名（模式 A2）
- 内置完整 `@getpaseo/app` Web 静态产物于 `entry/src/main/resources/rawfile/paseo-web/`。
- 通过 `OfflineAssetService` 配合 ArkWeb `onInterceptRequest` 拦截虚拟安全域名 `https://app.paseo.sh/`，显式设置 `application/wasm` 等 MIME 类型与 SPA 路由回退，确保 `crypto.subtle`、WASM 与 Paseo Daemon 默认 `Origin` 校验全部开箱通过。
- 启动阶段在 `EntryAbility.onCreate()` 调用 `WebviewController.initializeWebEngine()` 预热内核，并对 `rawfile` 资源做零拷贝 `ArrayBuffer` 内存缓存，启动直进 Paseo 主界面。
- 内置 `tcp://` `URL` 解析兼容垫片，修复 ArkWeb 内核对非标准协议 `hostname` 解析为空的问题。

### 2. 原生桥接能力（`window.paseoOhos` / `window.paseoOhosAsync`）
- **沉浸式与软键盘避让**：全屏沉浸式布局 + `KeyboardAvoidMode.RESIZE`，实时同步安全区与键盘高度到 CSS 变量（`--ohos-safe-top`、`--ohos-safe-bottom`、`--ohos-keyboard-height`）。
- **原生扫码配对**：接入 `@kit.ScanKit`，支持首页快捷扫码、悬浮球扫码与 Web 侧 `window.paseoOhosAsync.scanPairingQR()`。
- **语音与相机权限**：接管 ArkWeb `onPermissionRequest`，动态申请 `MICROPHONE` / `CAMERA` 权限，支持 Paseo Voice Mode。
- **文件与图库上传**：接管 `onShowFileSelector`，自动区分 `PhotoViewPicker` 与 `DocumentViewPicker`。
- **侧滑返回拦截**：优先在 Web SPA 内回退历史记录，避免误退整个 App。
- **系统通知与实况窗（Live View）**：
  - 垫片接管浏览器标准 `window.Notification`，转发至 `@kit.NotificationKit`。
  - 接入 `@kit.LiveViewKit` 实现 `LiveViewAdapter`，暴露 `updateAgentLiveStatus(taskId, title, detail, progress)` 与 `stopAgentLiveStatus(taskId)`；未在华为 AGC 开通实况窗权限或模拟器不支持时自动优雅降级为系统通知。

### 3. 手机 / 折叠屏 / 平板多端适配
- `module.json5` 声明支持 `phone`、`tablet`、`2in1`。
- `EntryAbility` 监听 `windowSizeChange` 实时计算 `sm`（<600vp）/ `md`（600~839vp）/ `lg`（≥840vp）断点并同步到 `AppStorage` 与 Web `:root`（`--ohos-breakpoint`、`--ohos-window-width`）。
- 原生主机管理页按断点自动切换 1/2/3 列栅格与弹窗形态，悬浮工具球（`⚡`）按断点自适应尺寸与边距。

---

## 目录结构

```text
entry/src/main/
├── module.json5                          # 权限声明（INTERNET / MICROPHONE / CAMERA）与多设备配置
├── ets/
│   ├── entryability/EntryAbility.ets     # 内核预热、全屏沉浸式、键盘避让、安全区与窗口断点监听
│   ├── bridge/PaseoJsBridge.ets          # javaScriptProxy 双向桥接、ScanKit、Notification/tcp URL 垫片
│   ├── model/HostConfig.ets              # 多主机配置模型与 Preferences 持久化
│   ├── pages/
│   │   ├── Index.ets                     # 原生多主机管理页（启动直进内置离线前端，支持响应式多列栅格）
│   │   └── PaseoWebPage.ets              # ArkWeb 容器页、离线资源拦截、侧滑返回与悬浮工具球
│   └── service/
│       ├── OfflineAssetService.ets       # 虚拟 HTTPS 离线资源拦截、WASM MIME 与内存缓存
│       ├── LiveViewService.ets           # @kit.LiveViewKit 实况窗适配器（含自动降级）
│       ├── NotificationService.ets       # @kit.NotificationKit 系统本地通知
│       ├── PermissionService.ets         # 麦克风 / 相机动态权限申请
│       └── FilePickerService.ets         # 图库与文档选择器桥接
└── resources/
    ├── base/element/string.json          # 英文权限说明资源
    ├── zh_CN/element/string.json         # 中文权限说明资源
    └── rawfile/paseo-web/                # 预编译的 Paseo Web 前端静态资源包
```

---

## 环境要求与构建运行

### 环境要求
- **DevEco Studio**（HarmonyOS NEXT SDK `5.0.0(12)` 及以上，当前工程配置为 `6.1.1(24)`）
- **HarmonyOS NEXT 真机** 或 **DevEco Studio 本地模拟器（Local Emulator）**
  > 注意：Previewer 预览器不支持真实 ArkWeb 内核，请使用完整模拟器或真机调试。

### 1. 在 DevEco Studio 中运行
1. 用 DevEco Studio 打开本工程根目录。
2. 顶部菜单 **File -> Project Structure -> Signing Configs**，勾选 **Support HarmonyOS** 与 **Automatically generate signature** 完成自动签名。
3. 选择本地模拟器或已连接的真机，点击 **Run** 安装启动。

### 2. 命令行编译 Debug HAP（Windows PowerShell）
```powershell
$deveco = "C:\Program Files\Huawei\DevEco Studio"
$env:DEVECO_SDK_HOME = "$deveco\sdk"
$env:PATH = "$deveco\tools\node;$deveco\tools\hvigor\bin;$env:PATH"
& "$deveco\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p module=entry@default -p product=default -p buildMode=debug --no-daemon
```

---

## 连接电脑 Paseo Daemon

App 启动后会直接进入内置离线前端：

- **局域网直连（真机 / 模拟器）**：
  1. 确保电脑端 Paseo Daemon 监听 `0.0.0.0:6767`，且 Windows 防火墙放行 TCP `6767` 入站：
     ```powershell
     New-NetFirewallRule -DisplayName "Paseo Daemon 6767" -Direction Inbound -Protocol TCP -LocalPort 6767 -Action Allow
     ```
  2. 在 App 内「直接连接」填写电脑局域网 IP（如 `192.168.x.x`）与端口 `6767`。

- **本地模拟器零防火墙方案（`hdc rport`）**：
  ```powershell
  & "C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" rport tcp:6767 tcp:6767
  ```
  随后在模拟器内的「直接连接」直接填写 Host `127.0.0.1`、端口 `6767` 即可。

- **切换主机 / 扫码配对**：点击右下角悬浮球 `⚡` 可随时扫码配对、刷新页面或切回原生主机管理页。
