# Changelog

本项目遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

> 🤖 本项目完全由 DeepSeek AI 开发：需求拆解、源代码、界面、构建脚本与文档均由 DeepSeek 编写，
> 人类仅负责提出需求、实机测试与发布维护。

## [2.1.0] - 2026-12-09

### 新增

- **内存灯光（DRAM）控制**：面板新增「内存灯光」卡片，可开关内存灯并单独调整亮度缩放（0–100%）。
  内存灯与主板共用同一套灯效参数，通过厂商的 `LEDFactory.CreateLEDDevice(iGameLEDDeviceType.DRAM)`
  单独初始化；主板链路失败时内存灯依然可以独立工作，反之亦然。
- **管理员权限引导**：内存灯走 SMBus 访问，必须提权。新增 `Core/ElevationHelper.cs`，
  检测当前是否已提权，并在未提权时于面板上给出「以管理员身份重启」按钮（`runas` 自重启，保留工作目录）。
- **CI 编译检查**：新增 `.github/workflows/build.yml`，在 GitHub Actions（windows-latest）上跑
  `dotnet build -p:UseVendorStub=true`，保证没有厂商 DLL 的环境也能验证「代码可编译」。
- **API 桩生成器**：新增 `scripts/gen-vendor-stub.ps1`，从真实 `iGameAPI.Contracts.dll` 反射生成
  `tools/vendor-stub/iGameAPI.Contracts.Stub.cs`（189 个公开类型 / 14 个命名空间的形状，
  方法体统一 `throw new NotSupportedException`）。桩是纯 C# 源码，不含厂商二进制，可安全入库。

### 变更

- `iGCRGB.Gui.csproj` 新增 `UseVendorStub` 开关：`true` 时改用 `tools/vendor-stub` 下的桩编译，
  `false`（默认）时仍然要求 `vendor/iGameAPI.Contracts.dll` 存在。
- `settings.json` 版本号 2 → 3，新增 `dramEnabled`、`dramScale` 两个字段（旧配置自动兼容）。
- README / README.en.md 补充内存灯章节、DRAM 权限说明与 CI 说明；「已知限制」同步更新。

## [2.0.0] - 2026-10-22

### 新增

- 全新的 WPF 图形设置面板，双击 `iGCRGB.exe` 即可使用，不再需要命令行或批处理。
- 完整移植 iGC 灯光页的设置项：18 种灯效、颜色、亮度、速度、方向、灵敏度、温度显示与灯光总开关。
- 每种灯效独立保存自己的参数，切换灯效不会互相覆盖。
- 首次启动自动读取 iGC 已保存的整套灯光预设，并支持手动「从 iGC 导入预设」。
- 参数调整自动生效（约 0.4 秒防抖），也可关闭后手动应用。
- 托盘常驻、单实例唤起、关闭窗口最小化到托盘。
- 面板内一键开启/关闭开机自启（`--tray` 静默启动）。
- 睡眠/休眠唤醒后自动重新初始化灯效。
- 隐藏到托盘后自动回收工作集内存。

### 变更

- 构建拆分：源码仓库不再包含任何七彩虹闭源组件，改为由 `scripts/prepare-vendor-libs.ps1` 从本机 iGC 复制到 `vendor/`。
- 提供 `scripts/build.ps1` 一键构建并组装 `dist/iGCRGB` 运行目录。

### 移除

- 旧版命令行程序与其配套的 `.bat` 启动脚本（由图形界面版本取代）。

## [1.0.0] - 2026-10-18

### 新增

- 首个可运行版本：提取 iGC.Lite 的灯光控制链路，通过命令行应用预设灯效。
- 支持 `--stop` / `--reapply` / `--install-startup` 等参数。
