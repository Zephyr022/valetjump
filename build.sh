#!/bin/bash
# 在 macOS 上执行：bash build.sh
# 要求：装了 Xcode（App Store 版即可），不需要 theos、不需要越狱环境
set -e

SDK=$(xcrun --sdk iphoneos --show-sdk-path)
echo "iOS SDK: $SDK"

clang -arch arm64 \
      -dynamiclib \
      -fobjc-arc \
      -isysroot "$SDK" \
      -miphoneos-version-min=15.0 \
      -framework Foundation \
      -framework UIKit \
      -o ValetJump.dylib \
      ValetJump.m

echo "编译完成：ValetJump.dylib"
ls -lh ValetJump.dylib

# 可选：做 ad-hoc 签名（TrollFools 注入时会自己重签，这一步一般可以跳过）
if command -v ldid >/dev/null 2>&1; then
    ldid -S ValetJump.dylib
    echo "已用 ldid 签名"
else
    echo "未找到 ldid，跳过签名（TrollFools 注入时会处理）"
fi
