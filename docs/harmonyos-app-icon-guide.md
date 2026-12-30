# 鸿蒙 NEXT 应用图标配置与生效排查指南

> 更新日期：2026-12-30  
> 适用项目：`T:\github\paseo\HarmonyOS`（HarmonyOS NEXT Stage 模型，API 24）

---

## 1. 现象与根因

此前在 `AppScope/resources/phone-*dpi/media/app_icon.png` 放入新图标后，重新打包安装到鸿蒙真机，桌面图标依然显示系统默认蓝底四宫格模板。

根因有三点：

1. **配置实际引用的是分层图标 `$media:layered_image`，而非 `$media:app_icon`**：
   - `AppScope/app.json5` 中 `"icon": "$media:layered_image"`
   - `entry/src/main/module.json5` 中 `EntryAbility.icon` 为 `"$media:layered_image"`
2. **鸿蒙桌面（Launcher）实际渲染的是 `EntryAbility` 的图标**：
   - 仅替换 `AppScope` 下的资源不会覆盖 `entry/src/main/resources/base/media/` 中的同名分层图标；桌面图标仍读取 `entry` 模块的 `layered_image.json`（默认蓝底四宫格 `background.png` + `foreground.png`）。
3. **启动页图标独立配置**：
   - `entry/src/main/module.json5` 的 `EntryAbility.startWindowIcon` 引用 `$media:startIcon`（`entry/src/main/resources/base/media/startIcon.png`），仍为默认蓝底四宫格，未同步替换。

---

## 2. 鸿蒙应用图标全量文件清单

要让桌面图标、应用管理/设置页图标、启动页（Splash）图标以及手机/平板/2in1 全设备形态全部正确生效，需同时维护以下文件：

| 文件路径 | 尺寸与格式 | 生效位置 | 说明 |
| --- | --- | --- | --- |
| `entry/src/main/resources/base/media/layered_image.json` | JSON | 桌面（Launcher）主图标 | 声明 `background` 与 `foreground` 分层引用 |
| `entry/src/main/resources/base/media/background.png` | `1024×1024` 不透明 RGB PNG | 桌面图标背景层 | 必须满画布铺满、**不可带圆角透明边**（由系统裁切） |
| `entry/src/main/resources/base/media/foreground.png` | `1024×1024` 透明 RGBA PNG | 桌面图标前景层 | 主体放在居中安全区内，避免被 1.5× 视口裁切 |
| `entry/src/main/resources/base/media/startIcon.png` | `216×216` RGBA PNG | 冷启动闪屏页图标 | 对应 `module.json5` 的 `startWindowIcon` |
| `AppScope/resources/base/media/layered_image.json` | JSON | 设置 / 应用管理 / 安装器 | 应用级分层图标定义 |
| `AppScope/resources/base/media/background.png` | `1024×1024` 不透明 RGB PNG | 应用级图标背景层 | 与 `entry` 保持一致 |
| `AppScope/resources/base/media/foreground.png` | `1024×1024` 透明 RGBA PNG | 应用级图标前景层 | 与 `entry` 保持一致 |
| `AppScope/resources/base/media/app_icon.png` | `216×216` RGBA PNG | `base` 兜底图标 | 覆盖非 `phone-*dpi` 限定符场景（平板 / 2in1） |
| `AppScope/resources/phone-*dpi/media/app_icon.png` | `41` ~ `216` px PNG | 各密度单层图标 | 保留原有各 DPI 图标源资产 |

---

## 3. 分层图标尺寸与安全区规范（实测验证）

在鸿蒙真机（`6UNBB26324039261`）实测桌面图标显示比例：

- **画布尺寸**：`1024 × 1024` px
- **桌面可视窗口**：鸿蒙桌面会对分层图标执行 **1.5× 居中视口裁切**（保留外围 1/6 边距用于动效视差），实际可见方框为中心约 **`683 × 683` px**
- **前景层放置建议**：将主体图形缩放到约 **`660 × 660` px** 并严格居中置于 `1024 × 1024` 透明画布中，既不会在桌面显示时被边缘裁切，也能在设置页等 1.0× 场景保持良好居中留白
- **背景层放置建议**：使用不透明完整矩形（如深蓝径向底色 `#070D18` ~ `#0D1728` + 细微网格），绝不要预先裁圆角，防止视差位移时四角露出黑边或白缝

---

## 4. 一键重生成分层图标脚本

若后续更换了更高清的源图标（替换 `AppScope/resources/phone-xxxldpi/media/app_icon.png` 后），可在仓库根目录运行以下脚本重新生成全部图标资源：

```python
import shutil
import numpy as np
from PIL import Image, ImageFilter

src_path = r"AppScope\resources\phone-xxxldpi\media\app_icon.png"
src = Image.open(src_path).convert("RGBA")
arr = np.array(src, dtype=np.float32)

# 1) 生成 1024x1024 不透明深蓝背景层（带细微网格）
H = W = 1024
yy, xx = np.mgrid[0:H, 0:W]
dist = np.clip(np.sqrt((xx - W / 2.0) ** 2 + (yy - H / 2.0) ** 2) / (W * 0.65), 0.0, 1.0)

bg = np.zeros((H, W, 3), dtype=np.float32)
bg[:, :, 0] = 13.0 * (1 - dist) + 7.0 * dist
bg[:, :, 1] = 23.0 * (1 - dist) + 12.0 * dist
bg[:, :, 2] = 40.0 * (1 - dist) + 24.0 * dist

grid_mask = ((xx % 48) == 0) | ((yy % 48) == 0)
grid_strength = np.clip(1.0 - dist * 1.15, 0.0, 1.0) * 6.5
bg[grid_mask, 0] += grid_strength[grid_mask] * 0.5
bg[grid_mask, 1] += grid_strength[grid_mask] * 0.85
bg[grid_mask, 2] += grid_strength[grid_mask] * 1.25
bg_img = Image.fromarray(np.clip(bg, 0, 255).astype(np.uint8), "RGB")

# 2) 提取 3D 发光前景层，剔除外圈 6px 圆角高光边，缩放至 660x660 居中
h0, w0 = arr.shape[:2]
y0, x0 = np.mgrid[0:h0, 0:w0]
margin = 6
valid = (
    (arr[:, :, 3] > 250)
    & (x0 >= margin) & (x0 < w0 - margin)
    & (y0 >= margin) & (y0 < h0 - margin)
)
valid_pil = Image.fromarray(valid.astype(np.uint8) * 255, "L").filter(ImageFilter.MinFilter(5)).filter(ImageFilter.GaussianBlur(2))
inner_valid = np.array(valid_pil, dtype=np.float32) / 255.0

glow_mag = np.sqrt(
    np.maximum(0.0, arr[:, :, 0] - 13.0) ** 2
    + np.maximum(0.0, arr[:, :, 1] - 24.0) ** 2
    + np.maximum(0.0, arr[:, :, 2] - 42.0) ** 2
)
alpha = np.power(np.clip((glow_mag - 16.0) / 48.0, 0.0, 1.0), 0.85) * inner_valid

fg_rgb = np.zeros((h0, w0, 3), dtype=np.float32)
safe_a = np.maximum(alpha, 0.08)
for c, bg_c in enumerate([10.0, 18.0, 32.0]):
    fg_rgb[:, :, c] = (arr[:, :, c] - bg_c * (1.0 - alpha)) / safe_a
fg_small = Image.fromarray(np.dstack([np.clip(fg_rgb, 0, 255), alpha * 255.0]).astype(np.uint8), "RGBA")

target_sz = 660
fg_canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
offset = (W - target_sz) // 2
fg_canvas.paste(fg_small.resize((target_sz, target_sz), Image.Resampling.LANCZOS), (offset, offset))

# 3) 写入 AppScope 与 entry 资源目录
for p in [r"AppScope\resources\base\media\background.png", r"entry\src\main\resources\base\media\background.png"]:
    bg_img.save(p, optimize=True)
for p in [r"AppScope\resources\base\media\foreground.png", r"entry\src\main\resources\base\media\foreground.png"]:
    fg_canvas.save(p, optimize=True)

shutil.copyfile(src_path, r"entry\src\main\resources\base\media\startIcon.png")
shutil.copyfile(src_path, r"AppScope\resources\base\media\app_icon.png")
```

---

## 5. 编译校验与真机推送验证

### 5.1 命令行重新编译签名 HAP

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

### 5.2 检查 HAP 包内实际打入的图标资源

```powershell
python -c "
import zipfile
with zipfile.ZipFile(r'entry\build\default\outputs\default\entry-default-signed.hap') as z:
    for info in z.infolist():
        if any(k in info.filename.lower() for k in ['background', 'foreground', 'layered_image', 'starticon', 'app_icon']):
            print(f'{info.filename}: {info.file_size} bytes')
"
```

### 5.3 安装到鸿蒙真机并确认生效

```powershell
$hdc = "C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe"
$hap = "T:\github\paseo\HarmonyOS\entry\build\default\outputs\default\entry-default-signed.hap"
& $hdc -t 6UNBB26324039261 install -r $hap
```

实测结果：
- 覆盖安装后返回 `install bundle successfully.`
- 鸿蒙手机桌面图标、启动闪屏图标均已正常刷新生效（若个别系统版本存在桌面图标缓存，卸载重装或切换桌面页即可强制刷新）。
