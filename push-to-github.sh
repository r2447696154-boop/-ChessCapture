#!/usr/bin/env bash
# 一键把本工程推到 GitHub（需要先装 gh 并登录：gh auth login）
#
# 用法：
#   chmod +x push-to-github.sh
#   ./push-to-github.sh 你的GitHub用户名/仓库名
#
# 例：./push-to-github.sh oniyy/ChessCapture
#
# 默认建私有仓库（自己在手机上装、不公开），要公开把 --private 改成 --public。

set -euo pipefail

REPO="${1:-}"
if [ -z "$REPO" ]; then
  echo "用法：./push-to-github.sh 用户名/仓库名"; exit 1
fi

cd "$(dirname "$0")"

git init
git add .
git commit -m "feat: iOS 屏幕采集（ScreenCaptureKit + SCContentSharingPicker）+ 棋盘识别 AI 接口，支持象棋/五子棋" || true
git branch -M main

if ! gh repo view "$REPO" >/dev/null 2>&1; then
  gh repo create "$REPO" --private --source=. --remote=origin --push
else
  git remote remove origin 2>/dev/null || true
  git remote add origin "https://github.com/$REPO.git"
  git push -u origin main
fi

echo "完成：https://github.com/$REPO"
