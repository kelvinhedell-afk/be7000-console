#!/bin/sh
# 构建 Rust 设备端二进制（Linux/macOS/WSL 主机）；默认构建全部 crate：metrics ctmon
# 用法：sh scripts/build-rust.sh [metrics [ctmon ...]]
# 链接有以下三种方式，按顺序自动选择：
#   1. 环境变量 BE7000_RUST_LINKER（gcc 风格驱动，如 aarch64-linux-musl-gcc）
#   2. PATH 里的 aarch64-linux-musl-gcc
#   3. rustup 自带的 rust-lld + rust-std 的 self-contained musl libc（无需交叉 gcc）
set -eu

PROJECT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TARGET=aarch64-unknown-linux-musl
CRATES="${*:-metrics ctmon}"

command -v cargo >/dev/null 2>&1 || { printf 'cargo is required\n' >&2; exit 1; }
command -v rustup >/dev/null 2>&1 || { printf 'rustup is required to check the target\n' >&2; exit 1; }
rustup target list --installed | grep -qx "$TARGET" || {
  printf 'Rust target %s is not installed; install it with rustup target add %s\n' "$TARGET" "$TARGET" >&2
  exit 1
}

RUSTFLAGS_EXTRA=""
LINKER=""
if [ -n "${BE7000_RUST_LINKER:-}" ]; then
  command -v "$BE7000_RUST_LINKER" >/dev/null 2>&1 || { printf 'cross linker not found: %s\n' "$BE7000_RUST_LINKER" >&2; exit 1; }
  LINKER=$BE7000_RUST_LINKER
elif command -v aarch64-linux-musl-gcc >/dev/null 2>&1; then
  LINKER=aarch64-linux-musl-gcc
else
  command -v rustc >/dev/null 2>&1 || { printf 'rustc is required\n' >&2; exit 1; }
  SYSROOT=$(rustc --print sysroot)
  HOST=$(rustc -vV | sed -n 's/^host: //p' | head -1)
  LINKER="$SYSROOT/lib/rustlib/$HOST/bin/rust-lld"
  [ -x "$LINKER" ] || { printf 'neither aarch64-linux-musl-gcc nor rust-lld is available\n' >&2; exit 1; }
  RUSTFLAGS_EXTRA="-C linker-flavor=ld.lld -C link-self-contained=yes"
  printf 'Using rust-lld (self-contained musl): %s\n' "$LINKER" >&2
fi

for crate in $CRATES; do
  case "$crate" in
    metrics) BIN=be7000-metrics ;;
    ctmon) BIN=be7000-ctmon ;;
    *) printf 'unknown crate: %s (known: metrics ctmon)\n' "$crate" >&2; exit 1 ;;
  esac
  if [ -n "$RUSTFLAGS_EXTRA" ]; then
    RUSTFLAGS="$RUSTFLAGS_EXTRA" \
    CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER="$LINKER" \
      cargo build --manifest-path "$PROJECT/rust/$crate/Cargo.toml" \
        --target "$TARGET" --target-dir "$PROJECT/.build/rust" --release
  else
    CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER="$LINKER" \
      cargo build --manifest-path "$PROJECT/rust/$crate/Cargo.toml" \
        --target "$TARGET" --target-dir "$PROJECT/.build/rust" --release
  fi
  SRC="$PROJECT/.build/rust/$TARGET/release/$BIN"
  DEST="$PROJECT/device/root/bin/$BIN"
  [ -f "$SRC" ] || { printf 'Rust build did not produce %s\n' "$SRC" >&2; exit 1; }
  mkdir -p "$(dirname "$DEST")"
  cp "$SRC" "$DEST"
  chmod 755 "$DEST"
  printf 'Built %s: %s\n' "$crate" "$DEST"
done
