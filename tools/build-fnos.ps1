# Build the fnOS app package (unsigned) for BE7000 Console and store it locally.
# ASCII-only source on purpose: Windows PowerShell 5.1 reads BOM-less UTF-8 .ps1 as GBK.
# The fnOS device needs fnpack (bundled with fnOS) and SSH key auth.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-fnos.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-fnos.ps1 -SkipFrontend
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-fnos.ps1 -NasHost 192.168.31.194 -NasUser kelvinhe -Key C:\path\id_rsa
#
# Output: <repo>\release\fnos\be7000console-<version>-nosign.fpk (gitignored)
param(
    [string]$Version = '',
    [string]$NasHost = '192.168.31.194',
    [string]$NasUser = 'kelvinhe',
    [string]$Key = '',
    [switch]$SkipFrontend,
    [string]$OutDir = '',
    [string]$Node = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

if (-not $Version) {
    $versionPath = Join-Path $root 'VERSION'
    if (-not (Test-Path -LiteralPath $versionPath)) { throw 'VERSION file not found' }
    $Version = [IO.File]::ReadAllText($versionPath, [Text.Encoding]::UTF8).Trim()
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid version: $Version" }

$manifestPath = Join-Path $root 'fnos\manifest'
if (-not (Test-Path -LiteralPath $manifestPath)) { throw 'fnos/manifest not found' }
$manifestText = [IO.File]::ReadAllText($manifestPath, [Text.Encoding]::UTF8)
$m = [regex]::Match($manifestText, '(?m)^\s*version\s*=\s*(\S+)\s*$')
if (-not $m.Success) { throw 'fnos/manifest has no version field' }
if ($m.Groups[1].Value -ne $Version) {
    throw "fnos/manifest version ($($m.Groups[1].Value)) != VERSION ($Version); sync them first"
}

if (-not $OutDir) { $OutDir = Join-Path $root 'release\fnos' }
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

function Quote-Arg([string]$a) {
    if ($a -match '[\s"]') { return '"' + ($a -replace '"', '\"') + '"' }
    return $a
}

function Read-Shared([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    try {
        $fs = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs, [Text.Encoding]::UTF8)
        $t = $sr.ReadToEnd(); $sr.Close(); $fs.Close(); return $t
    } catch { return '' }
}

$sshExe = (Get-Command ssh.exe -ErrorAction SilentlyContinue).Source
if (-not $sshExe) { $sshExe = Join-Path $env:WINDIR 'System32\OpenSSH\ssh.exe' }
$scpExe = (Get-Command scp.exe -ErrorAction SilentlyContinue).Source
if (-not $scpExe) { $scpExe = Join-Path $env:WINDIR 'System32\OpenSSH\scp.exe' }

# Local Windows OpenSSH may hang after the remote command exits. The remote
# script prints a sentinel as its last line; we stop the client once we see it.
function Invoke-Remote([string]$remoteCommand, [int]$timeoutSec, [string]$marker = '') {
    $enc = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($remoteCommand))
    $remote = "echo $enc | base64 -d | bash -s 2>&1; echo __BE7000_DONE__=`$?"
    $out = [IO.Path]::GetTempFileName()
    $err = [IO.Path]::GetTempFileName()
    $argList = @('-n', '-T', '-i', (Quote-Arg $Key), '-o', 'IdentitiesOnly=yes', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'ServerAliveInterval=5', '-o', 'ServerAliveCountMax=3', "$NasUser@$NasHost", (Quote-Arg $remote))
    $p = Start-Process -FilePath $sshExe -ArgumentList $argList -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    $done = $false
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $t = Read-Shared $out
        if ($t -match '__BE7000_DONE__=(\d+)') { $done = $true; break }
        if ($marker -and $t.Contains($marker)) { $done = $true; break }
        if ($p.HasExited) {
            # local ssh sometimes exits before the redirected file's tail is flushed
            Start-Sleep -Milliseconds 800
            $t = Read-Shared $out
            if ($t -match '__BE7000_DONE__=(\d+)') { $done = $true }
            break
        }
    }
    $exited = $p.HasExited
    try { if (-not $exited) { $p.Kill() } } catch {}
    Start-Sleep -Milliseconds 300
    $t = Read-Shared $out
    $e = Read-Shared $err
    Remove-Item -LiteralPath $out, $err -ErrorAction SilentlyContinue
    $code = 1
    if ($t -match '__BE7000_DONE__=(\d+)') { $code = [int]$Matches[1]; $done = $true }
    elseif ($exited -or ($done -and $marker -and $t.Contains($marker))) { $code = 0 }
    $clean = ($t -replace '(?s)__BE7000_DONE__=\d+\s*$', '').TrimEnd()
    return @{ Exit = $code; Done = $done; Output = $clean; Error = $e }
}

function Invoke-Scp([string[]]$srcDst, [int]$timeoutSec) {
    $argList = @('-i', (Quote-Arg $Key), '-o', 'IdentitiesOnly=yes', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10')
    foreach ($a in $srcDst) { $argList += (Quote-Arg $a) }
    $p = Start-Process -FilePath $scpExe -ArgumentList $argList -NoNewWindow -PassThru
    $null = $p.Handle   # Windows PowerShell 5.1: keep the process handle so ExitCode is available after exit
    $exited = $p.WaitForExit($timeoutSec * 1000)
    if (-not $exited) {
        try { $p.Kill() } catch {}
        throw "scp timed out after $timeoutSec s"
    }
    if ($p.ExitCode -ne 0) { throw "scp failed with exit code $($p.ExitCode)" }
}

function Resolve-Node {
    if ($Node) {
        if (Test-Path -LiteralPath $Node) { return $Node }
        throw "Node not found: $Node"
    }
    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $cands = @(
        $env:BE7000_NODE,
        (Join-Path $env:USERPROFILE '.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\node\bin\node.exe')
    )
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    throw 'node not found; pass -Node <path to node.exe>'
}

function Sync-Frontend {
    $nodeExe = Resolve-Node
    $webui = Join-Path $root 'webui'
    $vite = Join-Path $webui 'node_modules\vite\bin\vite.js'
    if (-not (Test-Path -LiteralPath $vite)) { throw 'webui/node_modules/vite not found; run npm/pnpm install in webui first' }
    Push-Location $webui
    try {
        & $nodeExe $vite build
        $code = $LASTEXITCODE
    } finally { Pop-Location }
    $dist = Join-Path $webui 'dist'
    if (-not (Test-Path -LiteralPath (Join-Path $dist 'index.html'))) {
        throw "frontend build failed (exit $code): webui/dist/index.html missing"
    }
    if ($code -ne 0) { Write-Output "WARN frontend build exited $code but dist/index.html exists" }
    $targets = @(
        @{ Dest = (Join-Path $root 'device\v2'); DropConfig = $false },
        @{ Dest = (Join-Path $root 'fnos\app\docker\html'); DropConfig = $true }
    )
    foreach ($t in $targets) {
        $dest = $t.Dest
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
        Copy-Item -Path (Join-Path $dist '*') -Destination $dest -Recurse -Force
        if ($t.DropConfig) {
            $cfg = Join-Path $dest 'config.js'
            if (Test-Path -LiteralPath $cfg) { Remove-Item -LiteralPath $cfg -Force }
        }
    }
    Write-Output 'frontend synced: device/v2 and fnos/app/docker/html'
}

if ($SkipFrontend) {
    Write-Output 'frontend build skipped (-SkipFrontend)'
} else {
    Sync-Frontend
}

$htmlIndex = Join-Path $root 'fnos\app\docker\html\index.html'
if (-not (Test-Path -LiteralPath $htmlIndex)) {
    throw 'fnos/app/docker/html/index.html missing; run without -SkipFrontend'
}

if (-not $Key) {
    $cands = @(
        (Join-Path (Split-Path -Parent $root) '_fnos_docs\nas_key'),
        (Join-Path $env:USERPROFILE '.ssh\id_rsa'),
        (Join-Path $env:USERPROFILE '.ssh\id_ed25519')
    )
    $found = $cands | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $found) { throw 'SSH key not found; pass -Key <private key path>' }
    $Key = $found
}

Write-Output "version=$Version nas=$NasUser@$NasHost"
$remoteDir = "/tmp/be7000-fnos-$Version-" + (Get-Random -Minimum 10000 -Maximum 99999)
$tgz = Join-Path ([IO.Path]::GetTempPath()) ("be7000-fnos-$Version.tgz")
if (Test-Path -LiteralPath $tgz) { Remove-Item -LiteralPath $tgz -Force }

Push-Location $root
try {
    & tar.exe -czf $tgz --exclude=*.fpk fnos
    $tarExit = $LASTEXITCODE
} finally { Pop-Location }
if ($tarExit -ne 0) { throw "tar failed (exit $tarExit)" }
Write-Output ("archive=" + $tgz + " size=" + (Get-Item -LiteralPath $tgz).Length)

$r = Invoke-Remote "set -e; rm -rf '$remoteDir'; mkdir -p '$remoteDir'" 60
if ($r.Exit -ne 0) { throw "remote mkdir failed: $($r.Output) $($r.Error)" }

try {
    Invoke-Scp @($tgz, "${NasUser}@${NasHost}:$remoteDir/src.tgz") 180
    $buildCmd = @"
set -e
cd '$remoteDir'
tar -xzf src.tgz
cd fnos
test -f app/docker/html/index.html
sh build.sh
test -f be7000console.fpk
ls -l be7000console.fpk
md5sum be7000console.fpk
echo __FPK_BUILT__
"@
    $r = Invoke-Remote $buildCmd 600 '__FPK_BUILT__'
    if ($r.Exit -ne 0 -or $r.Output -notmatch '__FPK_BUILT__') {
        throw "remote fnpack build failed (exit $($r.Exit)): $($r.Output) $($r.Error)"
    }
    Write-Output $r.Output
    $remoteMd5 = ''
    if ($r.Output -match '(?m)^([0-9a-f]{32})\s+be7000console\.fpk') { $remoteMd5 = $Matches[1] }

    $outName = "be7000console-$Version-nosign.fpk"
    $outPath = Join-Path $OutDir $outName
    if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }
    Invoke-Scp @("${NasUser}@${NasHost}:$remoteDir/fnos/be7000console.fpk", $outPath) 180
    if (-not (Test-Path -LiteralPath $outPath)) { throw 'fpk download failed' }

    $localMd5 = (Get-FileHash -LiteralPath $outPath -Algorithm MD5).Hash.ToLower()
    if ($remoteMd5 -and $localMd5 -ne $remoteMd5) {
        throw "md5 mismatch: remote=$remoteMd5 local=$localMd5"
    }
    $sha = (Get-FileHash -LiteralPath $outPath -Algorithm SHA256).Hash.ToLower()
    $sz = (Get-Item -LiteralPath $outPath).Length
    Write-Output "fpk=$outPath"
    Write-Output "size=$sz"
    Write-Output "md5=$localMd5"
    Write-Output "sha256=$sha"
} finally {
    try { $null = Invoke-Remote "rm -rf '$remoteDir'" 30 } catch {}
    Remove-Item -LiteralPath $tgz -ErrorAction SilentlyContinue
}
