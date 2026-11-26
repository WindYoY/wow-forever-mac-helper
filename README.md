# WoW Forever macOS 智能建角助手

[中文说明](#中文说明) | [English](#english)

---

## 中文说明

一个轻量、零第三方依赖的 **macOS 原生 Swift** 辅助小工具，基于系统自带的 **Apple Vision 本地识屏（OCR）** 与 **CoreGraphics**，用于协助《魔兽世界：无限》（*World of Warcraft: Forever*）macOS 客户端在阵营锁定期间低频自动重试创建角色。

### 功能特性

* **原生 Swift，零外部依赖**：仅调用 macOS 自带的 `CoreGraphics`、`AppKit` 和 `Vision` 框架，无需安装 Python 或其他运行库。
* **自动识别游戏窗口**：实时检测「魔兽世界」窗口位置，无需手动录制鼠标坐标，拖动窗口也能自动跟上。
* **按 OCR 文字实时定位按钮**：自动识别画面上 `完成`、`确定`、`重新连接`、`取消`、`选择`、`创建角色`、`自定外观` 等按钮的文字中心坐标，兼容单按钮/双按钮弹窗及不同窗口缩放比例。
* **断线与卡加载自动恢复**：支持识别 `已从服务器断开`、`你已断开连接`、`WOW519` 等断线弹窗，自动点确定 → 重新连接 → 选规则集 → 选种族/性别/职业 → 自动填名并恢复重试；登录加载超过 45 秒自动点取消重连。
* **智能停机与提示音**：
  * 检测到角色创建成功并回到角色列表页时，播放提示音并**自动退出**。
  * 检测到「此类角色的创建暂时受到限制」（官方频控）或「名称不可用」时，立刻提示并停止。
* **纯终端控制停止**：运行期间移动鼠标不会误停，随时切回终端按 **回车（Enter）** 或 **`Ctrl+C`** 立即停止。
* **本地配置隔离**：你的角色名与偏好仅保存在本地 `config.json`（已在 `.gitignore` 中排除，不会被提交）。

---

### 环境要求与权限配置

1. **编译环境**：macOS（已安装 Xcode 或 Xcode Command Line Tools，终端可执行 `swiftc`）。
2. **开启两项系统权限**（只需配置一次）：
   * **辅助功能**（用于模拟鼠标与粘贴）：
     `系统设置 → 隐私与安全性 → 辅助功能` → 勾选 **终端（Terminal）**
   * **录屏与系统录音**（用于 Apple Vision 本地识屏）：
     `系统设置 → 隐私与安全性 → 录屏与系统录音` → 勾选 **终端（Terminal）**
   * 勾选完成后请**完全退出终端（`Cmd + Q`）**再重新打开。

---

### 快速使用

#### 方式一：双击运行（推荐）
```bash
git clone https://github.com/WindYoY/wow-forever-mac-helper.git
cd wow-forever-mac-helper
chmod +x start.command
```
在访达（Finder）中直接双击 `start.command`，首次运行会自动编译 `clicker.swift` 并启动。

#### 方式二：命令行编译运行
```bash
swiftc clicker.swift -o clicker
./clicker
```

运行后按提示输入一次角色信息即可自动保存到本地 `config.json`，下次启动直接回车复用。

---

### 配置文件说明（`config.json`）

你可以直接通过首次运行的交互向导生成 `config.json`，也可以复制模板文件 [`config.example.json`](./config.example.json) 为 `config.json` 后手动编辑：

```bash
cp config.example.json config.json
```

字段说明：

| 字段 | 类型 | 说明 | 可选值 / 示例 |
| :--- | :--- | :--- | :--- |
| `ruleset` | String | 游戏规则集 | `"普通"` / `"PvP"` / `"角色扮演"` / `"角色扮演PvP"` |
| `faction` | String | 阵营 | `"部落"` / `"联盟"` |
| `raceIndex` | Int | 种族图标序号（对应阵营旗帜从上到下） | `1`～`5`（例如 `5` 为天裔精灵） |
| `gender` | String | 性别 | `"男"` / `"女"` |
| `classIndex` | Int | 职业图标序号（底部技能栏从左到右） | `1` 战士、`2` 猎人、`3` 法师、`4` 潜行者、`5` 牧师、`6` 术士、`7` 圣骑士、`8` 德鲁伊、`9` 萨满祭司 |
| `firstName` | String | 角色名左框（名，必填） | 例如 `"示例名"` |
| `lastName` | String | 角色名右框（姓，可选，不用可留空 `""`） | 例如 `"示例姓"` 或 `""` |
| `retryInterval` | Double | 每轮点击「完成 → 确定」后等待的秒数 | 建议 `20`～`30`（最小 `5`，过短易触发官方频控） |

---

### 远程挂机小贴士（macOS Screen Sharing）

如果通过另一台 Mac 的自带「屏幕共享（Screen Sharing）」远程操作，退出共享后本机锁屏会导致识屏和点击失效，可按以下设置避免锁屏：

1. **在被控端 Mac 关闭「断开共享后恢复锁屏」**：
   ```bash
   sudo defaults write /Library/Preferences/com.apple.RemoteManagement RestoreMachineState -bool NO
   ```
2. **连接时使用「标准（Standard）」模式**，不要选「高性能（High Performance）」。
3. **防止显示器息屏**：另开一个终端窗口保持运行：
   ```bash
   caffeinate -d
   ```

---

### 免责声明

本项目仅用于 macOS 原生 Swift / Vision OCR 桌面自动化技术学习与个人辅助操作，不读取或修改任何游戏内存、不注入进程、不绕过服务端限制。使用第三方自动化工具操作游戏客户端可能违反游戏用户协议，请自行评估风险并承担相应后果。

---

## English

A lightweight, zero-dependency **native macOS Swift** helper using Apple's built-in **Vision OCR** and **CoreGraphics** to assist with character creation retries on macOS.

### Features

- **Native Swift (Zero Dependencies)**: Uses macOS built-in `CoreGraphics`, `AppKit`, and `Vision`.
- **Automatic Window Detection**: Automatically detects the game window bounds without manual coordinate recording.
- **Live OCR Button Targeting**: Dynamically locates buttons (`完成`, `确定`, `重新连接`, `取消`, `选择`, `创建角色`, `自定外观`) via Vision text bounding boxes.
- **Disconnect & Loading Recovery**: Handles single-button and two-button disconnect dialogs, reconnect flows, and stuck loading overlays.
- **Auto-Stop & Terminal Control**: Plays a chime and exits on success; stops immediately on rate-limit or name-conflict dialogs; press `Enter` or `Ctrl+C` in Terminal anytime to stop (mouse movement will not stop it).
- **Local-Only Config**: Personal character settings are stored only in local `config.json` (gitignored). See [`config.example.json`](./config.example.json).

### Requirements & Usage

1. Install Xcode Command Line Tools (`swiftc`).
2. Grant **Accessibility** and **Screen & System Audio Recording** permissions to Terminal in System Settings, then restart Terminal.
3. Run:
   ```bash
   cp config.example.json config.json   # optional: edit config.json directly, or use interactive setup
   swiftc clicker.swift -o clicker
   ./clicker
   ```
   Or double-click `start.command` in Finder.

### Disclaimer

Provided strictly for educational and personal macOS UI automation purposes. Does not read or modify game memory, hook processes, or bypass server-side restrictions. Please review applicable game Terms of Service and use at your own discretion.
