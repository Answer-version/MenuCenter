# MenuCenter

一个轻量、原生的 **macOS 控制中心风格** 菜单栏管理工具（Objective-C + AppKit，零第三方依赖）。

把杂乱、溢出的顶部菜单栏小图标收纳进一个**毛玻璃圆角 Bento 网格弹窗**里，告别单调的细长横条与刘海屏遮挡，让顶部菜单栏保持极简清爽。

---

## 核心特性

- **控制中心 Bento 网格面板**：原生态 `NSVisualEffectView` 毛玻璃圆角弹窗，普通小图标占 1 格，宽状态条（如进度条/网速/监控类 App）自动横跨 2 格显示。
- **macOS 26 (Tahoe) 深度适配**：基于苹果最新 `ScreenCaptureKit`（`SCScreenshotManager`）实现增量实时抓图与缓存，解决新版 macOS 菜单栏图标托管于控制中心导致的图标识别难题。
- **自动收纳与按需外显**：启动后自动收起左侧多余菜单栏图标；支持右键卡片一键「固定到外面菜单栏 / 收进面板隐藏 / 忽略此图标」。
- **完整交互体验**：
  - 全局快捷键 **`⌥ + M`** 随时呼出面板，**`Esc`** 立即关闭；
  - 支持左键 / 右键触发原菜单栏应用功能，操作完成后智能自动收起；
  - 内置 **开机自动启动** 开关、深浅色模式切换自动刷新缓存、新启动 App 自动补抓图标。
- **极简零依赖**：单文件源码（`MenuCenter.m`），无需 Xcode 项目，系统自带 `clang` 1 秒编译打包。

---

## 快速构建与安装

```bash
git clone https://github.com/Answer-version/MenuCenter.git
cd MenuCenter
chmod +x build.sh
./build.sh
```

运行 `./build.sh` 会自动编译、打包、签名并安装到 `/Applications/MenuCenter.app` 且立即启动。

### 首次使用权限说明
1. **录屏与系统录音权限**：用于通过 `ScreenCaptureKit` 抓取每个菜单栏小图标的真实画面。
2. **辅助功能权限**：用于点击面板里的卡片时自动触发对应的菜单栏图标。

> 提示：如果希望后续重新编译更新时无需重复授权，可在「钥匙串访问」中创建一个名为 `MenuCenter Local Signer` 的本地代码签名证书，`build.sh` 会自动优先使用该证书签名。

---

## 快捷键与操作

| 操作 | 说明 |
| --- | --- |
| `⌥ + M` | 呼出 / 关闭 MenuCenter 面板 |
| `Esc` | 关闭面板 |
| 左键点击卡片 | 触发对应菜单栏图标的左键菜单 |
| 右键点击卡片 | 固定到外面菜单栏 / 收进面板隐藏 / 右键触发 / 忽略此图标 |
| 底部「编辑控制」 | 切换开机自启、恢复已忽略图标、退出应用 |

---

## 系统要求

- macOS 14.0+（已在 macOS 26 Tahoe Apple Silicon 实测通过）
- Xcode Command Line Tools (`clang`)

## License

[MIT](LICENSE)
