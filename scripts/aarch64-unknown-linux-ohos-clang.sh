#!/usr/bin/env bash
set -euo pipefail
# 由脚本名推断 Rust triple，再映射为 clang 的 target triple
TRIPLE="$(basename "$0" -clang.sh)"
LLVM_TARGET="${TRIPLE/unknown-linux-ohos/linux-ohos}"
: "${OHOS_NDK_HOME:?OHOS_NDK_HOME must be set (command-line-tools/sdk/default/openharmony)}"
CLANG="$OHOS_NDK_HOME/native/llvm/bin/clang"
SYSROOT="$OHOS_NDK_HOME/native/sysroot"
if [[ ! -x "$CLANG" ]]; then
  echo "OHOS clang not found: $CLANG" >&2
  exit 1
fi
if [[ ! -d "$SYSROOT" ]]; then
  echo "OHOS sysroot not found: $SYSROOT" >&2
  exit 1
fi
exec "$CLANG" -target "$LLVM_TARGET" --sysroot="$SYSROOT" -D__MUSL__ "$@"
