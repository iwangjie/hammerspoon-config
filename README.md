# Hammerspoon 配置

## 使用方法

1. 安装 [Hammerspoon](http://www.hammerspoon.org/)
2. 克隆配置：

```
git clone git@github.com:iwangjie/hammerspoon-config.git ~/.hammerspoon
```

主要配置在 `config.lua` 文件中，当前配置按这台 MacBook Pro 的已安装应用、输入法和音频设备整理。

> 注：修改 `.lua` 文件会自动加载。

### 窗口管理

* <kbd>Control</kbd><kbd>Command</kbd> + <kbd>Return</kbd> `最大化窗口`
* <kbd>Control</kbd><kbd>Command</kbd> + <kbd>→</kbd> `把窗口移动到右边显示器`
* <kbd>Control</kbd><kbd>Command</kbd> + <kbd>←</kbd> `把窗口移动到左边显示器`
* <kbd>Control</kbd><kbd>Command</kbd> + <kbd>F</kbd> `全屏或者退出全屏`

### 快速启动

* <kbd>Option</kbd> + <kbd>G</kbd> `Google Chrome`
* <kbd>Option</kbd> + <kbd>E</kbd> `Microsoft Edge`
* <kbd>Option</kbd> + <kbd>A</kbd> `Antigravity`
* <kbd>Option</kbd> + <kbd>T</kbd> `Ghostty`
* <kbd>Option</kbd> + <kbd>X</kbd> `Xcode`
* <kbd>Option</kbd> + <kbd>W</kbd> `WeChat`
* <kbd>Option</kbd> + <kbd>Y</kbd> `企业微信`
* <kbd>Option</kbd> + <kbd>N</kbd> `网易云音乐`
* <kbd>Option</kbd> + <kbd>M</kbd> `Microsoft To Do`
* <kbd>Option</kbd> + <kbd>S</kbd> `System Settings`

### 自动切换输入法

具体看 `config.lua` 文件里面的 `appInputMethod` 值。当前英文输入法为 `com.apple.keylayout.ABC`，中文输入法为 `app.msime.inputmethod.MetasequoiaIME.Shuangpin`。

PS：目前配置的中文输入法是水杉输入法（双拼）。可用 `plutil -p "/Library/Input Methods/水杉输入法.app/Contents/Info.plist" | grep TISInputSourceID` 查看各模式的 SourceID，然后配置 `config.lua` 里的 `chineseInputSourceID`。

### 自动开关蓝牙

锁屏自动关闭蓝牙，解锁自动开启蓝牙。使用这个功能之前先要安装 `blueutil`。Apple Silicon 默认路径为 `/opt/homebrew/bin/blueutil`，Intel Homebrew 路径为 `/usr/local/bin/blueutil`；如果未安装，模块会跳过蓝牙切换。

```sh
brew install blueutil
```

### 连接公司 Wi-Fi 自动静音

修改配置文件中的 `workWifis` 为公司 Wi-Fi 名称列表。如果为空，则不会启用自动静音。当前配置为 `jishufuwuqi` 和 `SBY`，并且只会在当前输出设备为 `MacBook Pro扬声器` 时静音。SSID 变化后会等待一秒，确保 macOS 已更新当前网络状态再执行静音。

macOS 将 Wi-Fi SSID 视为位置数据。首次启用时，Hammerspoon 会请求“定位服务”权限；请选择“允许”。若此前拒绝过，请在“系统设置 → 隐私与安全性 → 定位服务”中重新启用 Hammerspoon。

### Wi-Fi 断网自动认证

Wi-Fi 中断重连后如果网关弹出认证页（Captive Portal），自动检测并完成认证。仅对 `captiveWifis` 中的 Wi-Fi 生效（当前为 `SBY`），`workWifis` 里的其它网络（如 `jishufuwuqi`）只用于静音，不会触发认证。离开 `captiveWifis` 时会立即终止进行中的探测/重试，避免在其它网络上继续认证或弹窗。

检测原理：直接向公司网关 `http://10.10.10.1:8081/logout_info` 发请求，已认证时返回 `UserName:王杰`，退出认证后则不再返回该字段。请求固定绑定 Wi-Fi 接口（`curl --interface en0`），否则 FlClash 等 TUN VPN 会把 `10.10.10.1` 路由到虚拟网卡并返回空响应，被误判为“需要认证”。触发时机：

* Wi-Fi SSID 变化（断开重连）后 2 秒开始探测，先每 5 秒一次共 6 次，仍未恢复则转为每 60 秒慢速轮询
* 休眠唤醒后检查一次
* 兜底每 1 分钟检查一次（仅 `captiveWifis`；覆盖退出认证但 SSID 未变的情况——这是最关键的一条路径）

检测到需要认证后，如果配置了门户凭据（`private/captive.lua`，按锐捷 ePortal 抓包格式：GET `/?userip=…&usermac=…` 后 POST `/login.html`），会直接复刻该请求完成自动认证，成功后发通知；凭据未配置或自动认证 5 次未成功时，退回打开系统自带登录窗口，之后每 15 秒复查一次是否已放行，认证成功自动关闭窗口。也可以在 Hammerspoon 控制台执行 `wifiCaptive.checkNow()` 手动检查。

`private/` 目录已被 git 忽略，凭据不会提交到仓库；换密码或换网络时修改该文件即可。

### 企业微信会议屏幕共享检测

检测器仅在企业微信会议运行时扫描一次辅助功能树，并通过辅助功能事件更新状态，不进行定时轮询。`meetingScreenShare.isSharing` 表示是否正在共享；状态变化时会发送通知，并保存到 Hammerspoon 设置的 `meetingScreenSharing` 键中。

### 微信隐私保护

以下任一情况会立即强制退出微信（`com.tencent.xinWeChat` 及其辅助进程），并拦截再次打开（Dock、Spotlight、Option+W 都会被拦住）：

* 企业微信 · 会议（`com.tencent.wwmapp`）有可见会议窗口
* 腾讯会议（`com.tencent.meeting`）有可见会议窗口
* 连接了任意第二块显示器（投屏、屏幕镜像和扩展桌面）

企业微信会把 `wwmapp` 作为无界面后台进程常驻，关会议窗口后进程往往还在，所以只按进程是否存在判断会误拦微信。检测靠应用启动/退出、会议窗口显示/隐藏和显示器布局变化，不轮询。会议窗口关掉且只剩一块屏幕后，微信可正常打开；不会自动把微信重新拉起来。

### 远程期望状态（GitHub）

电脑周期性读取私有仓库 [`iwangjie/mac-remote-state`](https://github.com/iwangjie/mac-remote-state) 里的 `desired.json`，当作期望状态，把本机拉齐。未写的字段不管。真正改过的动作会追加到同仓库的 `log.md`。

手机控制页：<https://iwangjie.github.io/mac-remote/>（公开页面，不含密钥；第一次要在浏览器里填一个只对这个仓库有 Contents 读写权限的 fine-grained PAT）。

也可以直接改仓库里的 JSON：

```json
{
    "enabled": true,
    "app": {
        "uuremote": "running",
        "zcode": "running"
    },
    "sys": {
        "brightness": 20,
        "caffeinate": "running"
    }
}
```

目前支持：

* `enabled`：总开关。`false` 时电脑不再解析、对齐 `app` / `sys`，轮询降到约 120 秒只看这个字段。缺省视为 `true`。

* `app.uuremote`：`running` 或 `stopped`。只看界面进程 `UURemote`，已经符合期望则不动，也不改 launchd。关掉时对除 `UURemoteDaemon` 以外的 UU 进程发 `SIGKILL`（普通退出会被拦成确认框）。UU 卡住时先写成 `stopped`，等日志确认后再改回 `running`。
* `app.zcode`：`running` 或 `stopped`。只看 `/Applications/ZCode.app` 主进程。关掉时 SIGKILL 应用本体和 Computer Use helper，不碰 launchd。
* `sys.brightness`：0–100 的整数。
* `sys.caffeinate`：`running` 或 `stopped`。开启后挂一个 `caffeinate -dims` 进程，并加上 Hammerspoon 的防休眠 assertion。盖上盖子后系统仍可能睡；接电源时被唤醒后会尽量保持不休眠。`hs.reload()` 会丢掉 assertion，但会认已经在跑的 `caffeinate` 进程，对齐了不会再开一份。

电脑读 GitHub 用的 token：优先 `private/github.lua`（把 `github.lua.example` 复制过去），没有则用本机已登录的 `gh auth token`。默认每 20 秒检查一次，可在 `config.lua` 里改 `remoteStateOwner` / `remoteStateRepo` / `remoteStateInterval`。Hammerspoon 控制台可执行 `remoteState.reconcileNow()` 立即对齐，或 `remoteState.status()` 看本机当前值。

这会覆盖定时开关 UU（每天 06:00 打开、10:00 关掉）：只要远程还写着 `running`，10:00 杀掉之后最多 20 秒又会被拉起来。想让定时任务说了算，就把远程里的 `uuremote` 删掉。
