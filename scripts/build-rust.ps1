# 构建所有 Rust 设备端二进制（Windows 主机，无需 MSVC / 交叉 gcc）
# 依赖：rustup + stable 工具链 + `rustup target add aarch64-unknown-linux-musl`
# 链接：用 rustup 自带的 rust-lld + rust-std 的 self-contained musl libc 静态链接，产物为 aarch64 ELF。
# 用法：powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-rust.ps1 [-Crates metrics,ctmon] [-Target aarch64-unknown-linux-musl]
param([string]$Crates = 'metrics,ctmon', [string]$Target = 'aarch64-unknown-linux-musl')
$ErrorActionPreference = 'Stop'
$Project = Split-Path -Parent $PSScriptRoot

$bins = @{ metrics = 'be7000-metrics'; ctmon = 'be7000-ctmon' }
$cargo = (Get-Command cargo -ErrorAction SilentlyContinue).Source
$rustc = (Get-Command rustc -ErrorAction SilentlyContinue).Source
if (-not $cargo -or -not $rustc) { throw 'cargo/rustc not in PATH (install rustup stable first)' }
& rustup target list --installed | Select-String -SimpleMatch $Target | Out-Null
if ($LASTEXITCODE -ne 0 -or -not ((& rustup target list --installed) -contains $Target)) {
    throw "Rust target $Target is not installed; run: rustup target add $Target"
}
$sysroot = (& rustc --print sysroot).Trim()
$hostLine = (& rustc -vV) | Where-Object { $_ -like 'host: *' } | Select-Object -First 1
$hostTriple = ($hostLine -replace '^host:\s*', '').Trim()
$rustLld = Join-Path $sysroot "lib\rustlib\$hostTriple\bin\rust-lld.exe"
if (-not (Test-Path $rustLld)) { throw "rust-lld not found: $rustLld" }

$env:CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER = $rustLld
$env:RUSTFLAGS = '-C linker-flavor=ld.lld -C link-self-contained=yes'

foreach ($crate in $Crates.Split(',')) {
    $crate = $crate.Trim()
    if (-not $crate) { continue }
    if (-not $bins.ContainsKey($crate)) { throw "unknown crate: $crate (known: $($bins.Keys -join ', '))" }
    $binName = $bins[$crate]
    & cargo build --manifest-path "$Project\rust\$crate\Cargo.toml" --target $Target --target-dir "$Project\.build\rust" --release
    if ($LASTEXITCODE -ne 0) { throw "cargo build failed: $crate" }
    $bin = "$Project\.build\rust\$Target\release\$binName"
    $dest = "$Project\device\root\bin\$binName"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
    Copy-Item -Force $bin $dest
    Write-Output ("Built {0}: {1} ({2} bytes)" -f $crate, $dest, (Get-Item $dest).Length)
}
