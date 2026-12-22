<div align="center">

# MenuCenter

**轻量、原生的 macOS 控制中心风格菜单栏管理器**

[![Build & Release](https://github.com/Answer-version/MenuCenter/actions/workflows/release.yml/badge.svg)](https://github.com/Answer-version/MenuCenter/actions/workflows/release.yml)
[![macOS](https://img.shields.io/badge/macOS-14.0%2B-blue?logo=apple)](https://github.com/Answer-version/MenuCenter/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

![MenuCenter Preview](docs/preview.png)

</div>

---

## 简介

**MenuCenter** 是一个基于 Objective-C + AppKit 编写的零依赖 macOS 菜单栏管理工具。它把杂乱、溢出的顶部菜单栏小图标收纳进一个**高对比度深烟灰毛玻璃圆角 Bento 网格弹窗**里，告别单调的细长横条与刘海屏遮挡，让顶部菜单栏保持极简清爽。

## 核心特性

- **控制中心 Bento 网格面板**：原生态 `NSVisualEffectView` 深烟灰高对比度毛玻璃弹窗，浅色/白色网页背景上同样清晰锐利；常规小图标占 1 格，宽状态条（如 PlanMeter / 网速 / 电池）自动横跨 2 格。
- **macOS 26 (Tahoe) 深度适配**：
  - 结合 **`AXExtrasMenuBar` 后台并发扫描** 与 **`ScreenCaptureKit` 增量抓图** 双引擎，彻底消除重复图标与控制中心默认假图标；
  - 默认优先展示高清**彩色原生应用图标**，宽状态条保留实时画面，并支持在底部一键切换；
  - 精确识别 MacBook 物理刘海遮挡区（`auxiliaryTopLeftArea / auxiliaryTopRightArea`），被刘海挡住的图标直接通过 `AXPress / AXShowMenu` 或应用激活打开；
  - **秒开面板（<5ms）**：启动后追踪真实菜单栏进程 PID 并缓存图标，零主线程阻塞。
- **顺滑交互体验**：
  - 全局快捷键 **`⌥ + M`** 随时呼出面板，**`Esc`** 清空搜索/关闭面板，带柔和淡入淡出与悬停微缩放动画；
  - **即打即搜（兼容中文输入法）**：呼出即输，局部刷新网格不失焦，按回车直接触发；
  - **自由拖拽实时挤位排序 & 置顶**：按住卡片拖动时其他卡片平滑让位，拖入/拖出置顶区自动同步状态并永久保存；
  - **自动收纳与按需外显**：右键卡片可一键「置顶 / 固定到外面菜单栏 / 收进面板隐藏 / 右键触发 / 直接打开应用窗口 / 忽略」；
  - 内置 **开机自动启动**、**鼠标悬停自动呼出（150ms 防抖）**、**检查更新**（GitHub Releases API 状态校验与更新摘要）、外接显示器插拔与休眠唤醒自适应、中英文自动跟随系统。
- **模块化零依赖**：清晰拆分为 `src/` 下 8 个轻量 Objective-C 模块，无需 Xcode 工程，系统自带 `clang` 一秒编译打包。

---

## 目录结构

```text
MenuCenter/
├── VERSION                  # 单一版本号源
├── build.sh                 # 一键编译、校验、签名与安装脚本
├── src/
│   ├── main.m               # 应用入口
│   ├── MCCommon.{h,m}       # 常量、本地化、AX/圆角工具函数
│   ├── MCModels.{h,m}       # 菜单栏项模型、排序与差异比较
│   ├── MCPreferences.{h,m}  # 持久化配置与旧版本键迁移
│   ├── MCIconService.{h,m}  # 应用图标缓存与 ScreenCaptureKit 抓图
│   ├── MCScanner.{h,m}      # 后台并发 AXExtrasMenuBar + CGWindow 混合扫描
│   ├── MCTriggerEngine.{h,m}# 合成点击（光标还原）、Command 拖拽、智能防打断收起
│   ├── MCUpdater.{h,m}      # GitHub Releases 更新检查
│   ├── MCViews.{h,m}        # 毛玻璃卡片、防抖悬停追踪器、无焦点浮窗面板
│   └── MCAppDelegate.{h,m}  # 面板壳层复用、实时挤位拖拽、菜单与快捷键编排
├── Casks/menucenter.rb      # Homebrew Cask（发布时由 CI 自动回填 SHA-256）
└── .github/workflows/       # Universal (arm64 + x86_64) 自动构建与发布流水线
```

---

## 安装方式

### 方式一：直接下载预编译通用包（Apple Silicon + Intel）
前往 [GitHub Releases](https://github.com/Answer-version/MenuCenter/releases) 下载最新的 `MenuCenter-macOS-universal.zip`，解压后将 `MenuCenter.app` 拖入 `/Applications` 即可。

### 方式二：Homebrew Cask 安装
```bash
brew install --cask https://raw.githubusercontent.com/Answer-version/MenuCenter/main/Casks/menucenter.rb
```

### 方式三：本地一键源码编译安装
```bash
git clone https://github.com/Answer-version/MenuCenter.git
cd MenuCenter
chmod +x build.sh
./build.sh
```

运行 `./build.sh` 会自动读取 `VERSION`、以 `-Wall -Wextra -Werror` 编译、校验 `Info.plist` 与签名、安装到 `/Applications/MenuCenter.app` 并立即启动。

### 首次使用权限说明
1. **辅助功能权限**（推荐必开）：用于通过 `AXExtrasMenuBar` 准确识别每个菜单栏图标的真实应用与彩色图标，以及触发被刘海/隐藏区遮挡的功能。
2. **录屏与系统录音权限**（可选）：用于通过 `ScreenCaptureKit` 抓取宽状态条（如 PlanMeter、网速、电量）的实时画面。

> 提示：若希望后续重新编译更新时无需重复授权，可在「钥匙串访问」中创建一个名为 `MenuCenter Local Signer` 的本地代码签名证书，`build.sh` 会自动优先使用该证书签名。

---

## 快捷键与操作

| 操作 | 说明 |
| --- | --- |
| `⌥ + M` | 呼出 / 关闭 MenuCenter 面板 |
| `Esc` | 清空搜索 / 关闭面板 |
| 直接打字 + `Enter` | 实时过滤图标（兼容中文输入法）并回车触发首项 |
| 左键点击卡片 | 触发对应菜单栏图标的功能（可见坐标点击 / 刘海区 `AXPress` / 应用激活兜底） |
| 按住卡片拖动 | 自由排序并实时平滑挤开相邻卡片，跨置顶区自动同步置顶状态 |
| 右键点击卡片 | 置顶 / 固定到外面菜单栏 / 收进面板隐藏 / 右键触发 / 直接打开应用 / 忽略 |
| 底部「编辑控制」 | 开机自启、悬停呼出、彩色图标偏好、重置排序、恢复忽略、检查更新、退出 |

---

## 系统要求

- macOS 14.0+（已在 macOS 26 Tahoe Apple Silicon 实测通过）
- Xcode Command Line Tools（`clang`）

## License

[MIT](LICENSE)
