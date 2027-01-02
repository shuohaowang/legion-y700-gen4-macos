# 让 Agent 安装语滴

最新源码位于 [shuohaowang/legion-y700-gen4-macos 的 yudi 分支](https://github.com/shuohaowang/legion-y700-gen4-macos/tree/yudi)。语滴 1.0.3 运行于 arm64 架构的 macOS 15 及以上版本，可单独安装在 Mac 或已运行 macOS 的 Y700 上。此分支根目录就是语滴项目。

## 可直接转交的指令

> 请帮我从 https://github.com/shuohaowang/legion-y700-gen4-macos 的 yudi 分支安装独立应用「语滴」。先核对目标设备、版本和架构，再按 INSTALL.md 操作。请保留已有设置，安装到当前用户的 ~/Applications/语滴.app 并打开「试写与权限」。确认应用版本、签名、悬浮窗和 50% 大小，告诉我实际安装路径、源码提交号和需要我手动授权的项目。只安装语滴，不刷机，不改系统键盘、OTA 或隐私设置，不自动触发语音、回车或截图。

## 目标设备有开发工具

用当前桌面用户执行下面的命令。需要 Git、Swift 编译器和 macOS SDK，建议使用带 macOS 26 或更新 SDK 的 Xcode 或相应命令行工具。

```bash
set -e
work="$(mktemp -d)"
git clone --depth 1 --single-branch --branch yudi https://github.com/shuohaowang/legion-y700-gen4-macos.git "$work/Yudi"
cd "$work/Yudi"
git rev-parse HEAD
plutil -extract CFBundleShortVersionString raw Resources/Info.plist
bash Scripts/install.sh
```

如果用户给出了指定提交，先核对完整提交号。若分支已更新，用指定的提交检出该版本，再执行安装。首次启动会显示「试写与权限」。通过 SSH 安装时，可用 `bash Scripts/install.sh --no-open`，随后在目标设备的图形会话中打开应用。

## Y700 没有 Xcode

1. 在装有开发工具的 Mac 上执行上面的克隆、进入目录和版本核对命令，然后运行 `bash Scripts/package.sh`。应用包在 `Releases/语滴-1.0.3-macOS-arm64.zip`，相应校验值在 `Releases/SHA256SUMS.txt`。
2. 通过用户已授权的传输方式把应用 ZIP 送到目标设备，对照构建端的 SHA-256 值。不要把源码包拖进「应用程序」。如果还没有连接设备，只能报告已构建，不能把构建机当成安装目标。
3. 在目标设备解压应用 ZIP。如果目标设备已有相同提交的源码或源码 ZIP 解压目录，从该目录运行 `bash Scripts/install.sh --from-app "/实际解压目录/语滴.app"`，无需本机编译。如果只有应用 ZIP，也可在访达里将解压后的应用放入个人「应用程序」目录。覆盖前先保存试写内容，正常退出旧版并备份。

## 安装后核对

```bash
app="$HOME/Applications/语滴.app"
plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
codesign --verify --strict --deep --verbose=2 "$app"
```

- 应用标识应为 `app.yudi.floating`，当前版本为 `1.0.3`。本地构建默认使用临时签名，未经 Apple 公证。签名检查只验证包的完整性，请从可信来源取得源码和安装包。
- 在图形会话中打开 `open "$HOME/Applications/语滴.app" --args --trial`。如果另一份语滴正在运行，先保存试写内容并正常退出旧副本。可轻点把手验证编辑条，轻点声波验证轮盘。新装默认 50%，收起时为 51 × 28 点，默认闲置 4 秒自动收起。已有自定义设置优先保留。
- 请用户在「系统设置 → 隐私与安全性 → 辅助功能」手动允许这份语滴。豆包输入法需已启用，「按住说话」快捷键与语滴保持一致，默认 Control + Z。语音识别和麦克风授权由豆包负责。
- 从旧版升级后，确认「设置 → 语音 → 微信输入兼容模式」已按用户偏好设置，默认开启。验证微信时可请用户在空搜索框里输入一个数字，用轮盘全选后点删除。不要在聊天窗口测试回车或发送消息。
- 安装脚本不需要 sudo。更新同一目录的旧版时，脚本将旧应用备份到 `~/Library/Application Support/语滴/Backups/`，不会清空偏好。需要恢复时退出语滴，解压备份并换回原应用。
