#!/bin/bash
# Install Yudi for the current user. No sudo, privacy changes or device updates.
set -euo pipefail

show_help() {
  cat <<'HELP'
用法  bash Scripts/install.sh [--from-app 路径] [--destination 目录] [--no-open]

默认从源码构建，安装到 ~/Applications/语滴.app 并打开试写窗口。
  --from-app 路径   使用由可信来源构建的同版本语滴.app，无需本机编译
  --destination 目录   指定安装目录
  --no-open         只安装和验证，不启动应用
HELP
}

fail() { printf '语滴安装失败，%s\n' "$*" >&2; exit 1; }

root="$(cd "$(dirname "$0")/.." && pwd -P)"
source_app=""
directory="$HOME/Applications"
launch=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-app) [[ $# -ge 2 && -n "$2" ]] || fail "请指定应用路径"; source_app="$2"; shift 2 ;;
    --destination) [[ $# -ge 2 && -n "$2" ]] || fail "请指定安装目录"; directory="$2"; shift 2 ;;
    --no-open) launch=0; shift ;;
    -h|--help) show_help; exit 0 ;;
    *) show_help >&2; fail "未知选项 $1" ;;
  esac
done

[[ "$(uname -s)" == Darwin ]] || fail "需要 macOS"
major="$(sw_vers -productVersion | cut -d. -f1)"
[[ "$major" -ge 15 ]] || fail "需要 macOS 15 或更高版本"
[[ "$(uname -m)" == arm64* || "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] || fail "需要 arm64 设备"
[[ "$EUID" -ne 0 ]] || fail "请用当前桌面用户运行，无需 sudo"

read_plist() { plutil -extract "$2" raw "$1/Contents/Info.plist"; }
verify_app() {
  local app="$1"
  [[ -d "$app" && ! -L "$app" && -x "$app/Contents/MacOS/Yudi" ]] || return 1
  [[ "$(read_plist "$app" CFBundleIdentifier)" == app.yudi.floating ]] || return 1
  [[ "$(read_plist "$app" CFBundleExecutable)" == Yudi ]] || return 1
  [[ "$(file -b "$app/Contents/MacOS/Yudi")" == *arm64* ]] || return 1
  codesign --verify --strict --deep "$app"
}

if [[ -z "$source_app" ]]; then
  xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1 ||
    fail "本机没有 Swift 工具链。请在有 Xcode 的 Mac 上打包，再用 --from-app 安装"
  bash "$root/Scripts/build.sh"
  source_app="$root/Releases/语滴.app"
fi
expected="$(plutil -extract CFBundleShortVersionString raw "$root/Resources/Info.plist")"
verify_app "$source_app" || fail "应用标识、签名或架构不符合要求"
[[ "$(read_plist "$source_app" CFBundleShortVersionString)" == "$expected" ]] || fail "需要语滴 $expected"

mkdir -p "$directory"
directory="$(cd "$directory" && pwd -P)"
target="$directory/语滴.app"
[[ ! -L "$target" ]] || fail "目标是符号链接，请检查 $target"
if [[ -e "$target" ]]; then
  verify_app "$target" || fail "目标不是可验证的语滴应用，已保留原文件"
fi

install_copy() {
  stage="$(mktemp -d "$directory/.yudi-install.XXXXXX")"
  trap cleanup EXIT
  ditto "$source_app" "$stage/语滴.app"
  verify_app "$stage/语滴.app" || fail "暂存副本校验失败"
  if [[ -e "$target" ]]; then
    if ps -axo comm= | grep -Fx "$target/Contents/MacOS/Yudi" >/dev/null; then
      fail "请先从菜单栏退出正在使用的语滴，再更新"
    fi
    backup_root="$HOME/Library/Application Support/语滴/Backups"
    mkdir -p "$backup_root"
    backup="$(mktemp -d "$backup_root/$(date '+%Y%m%d-%H%M%S').XXXXXX")/语滴.app.zip"
    ditto -c -k --norsrc --keepParent "$target" "$backup"
    unzip -tq "$backup" >/dev/null || fail "备份未通过校验，旧版未改动"
    printf '旧版备份  %s\n' "$backup"
    mv "$target" "$stage/previous.app"
  fi
  mv "$stage/语滴.app" "$target"
  if ! verify_app "$target"; then
    mv "$target" "$stage/failed.app"
    fail "安装后的签名检查失败"
  fi
}
cleanup() {
  [[ -d "$stage" && "$stage" == "$directory"/.yudi-install.?????? ]] || return 0
  if [[ -e "$stage/previous.app" && ! -e "$target" ]]; then
    mv "$stage/previous.app" "$target" || return 1
  fi
  rm -r "$stage"
}

if [[ ! -d "$target" ]] || ! diff -qr "$source_app" "$target" >/dev/null; then
  install_copy
fi
printf '已验证语滴 %s  %s\n' "$expected" "$target"
if [[ "$launch" == 1 ]]; then
  open "$target" --args --trial
  printf '%s\n' '已请求打开试写窗口。若提示缺少辅助功能，请由用户在系统设置中授权。'
fi
