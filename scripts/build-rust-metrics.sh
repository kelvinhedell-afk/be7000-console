#!/bin/sh
set -eu

PROJECT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TARGET=aarch64-unknown-linux-musl
LINKER=${BE7000_RUST_LINKER:-aarch64-linux-musl-gcc}

command -v cargo >/dev/null 2>&1 || { printf 'cargo is required\n' >&2; exit 1; }
command -v rustup >/dev/null 2>&1 || { printf 'rustup is required to check the target\n' >&2; exit 1; }
command -v "$LINKER" >/dev/null 2>&1 || { printf 'cross linker not found: %s\n' "$LINKER" >&2; exit 1; }
rustup target list --installed | grep -qx "$TARGET" || {
  printf 'Rust target %s is not installed; install it with rustup before building\n' "$TARGET" >&2
  exit 1
}

CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER="$LINKER" \
  cargo build --manifest-path "$PROJECT/rust/metrics/Cargo.toml" \
    --target "$TARGET" --target-dir "$PROJECT/.build/rust" --release

BIN="$PROJECT/.build/rust/$TARGET/release/be7000-metrics"
DEST="$PROJECT/device/root/bin/be7000-metrics"
[ -f "$BIN" ] || { printf 'Rust build did not produce %s\n' "$BIN" >&2; exit 1; }
mkdir -p "$(dirname "$DEST")"
cp "$BIN" "$DEST"
chmod 755 "$DEST"
printf 'Built optional Rust CGI handler: %s\n' "$DEST"
