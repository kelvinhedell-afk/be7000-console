# Create (or update) a GitHub Release from VERSION + CHANGELOG.md, and attach the
# unsigned fnOS app package (built via tools\build-fnos.ps1 unless -FnosFpk/-SkipFnos).
# ASCII-only source on purpose: Windows PowerShell 5.1 reads BOM-less UTF-8 .ps1 as GBK.
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 [-Version 1.1.0] [-DryRun]
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -SkipFnos
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -FnosFpk release\fnos\be7000console-1.2.0-nosign.fpk
param(
    [string]$Version = '',
    [switch]$DryRun,
    [string]$Repo = 'kelvinhedell-afk/be7000-console',
    [switch]$SkipFnos,
    [string]$FnosFpk = '',
    [string]$NasHost = '192.168.31.194',
    [string]$NasUser = 'kelvinhe',
    [string]$Key = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$changelogPath = Join-Path $root 'CHANGELOG.md'
$versionPath = Join-Path $root 'VERSION'

if (-not $Version) {
    if (-not (Test-Path $versionPath)) { throw 'VERSION file not found' }
    $Version = (Get-Content -Path $versionPath -Raw -Encoding UTF8).Trim()
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid version: $Version" }

if (-not (Test-Path $changelogPath)) { throw 'CHANGELOG.md not found' }
$lines = [System.IO.File]::ReadAllLines($changelogPath, [System.Text.Encoding]::UTF8)
$start = -1
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match ('^##\s+\[' + [regex]::Escape($Version) + '\]')) { $start = $i; break }
}
if ($start -lt 0) { throw "CHANGELOG.md has no section for [$Version]" }
$end = $lines.Count
for ($i = $start + 1; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^##\s+\[') { $end = $i; break }
}
$body = ($lines[($start + 1)..($end - 1)] -join "`n").Trim()
if (-not $body) { throw "Empty changelog body for [$Version]" }

$tag = "v$Version"
$fpkName = "be7000console-$Version-nosign.fpk"
$fpkPath = ''
if ($SkipFnos) {
    $fpkPath = ''
} elseif ($FnosFpk) {
    $fpkPath = $FnosFpk
} else {
    $fpkPath = Join-Path $root "release\fnos\$fpkName"
}

Write-Output "version=$Version tag=$tag repo=$Repo bodyChars=$($body.Length)"
if ($DryRun) {
    Write-Output '--- release body preview ---'
    Write-Output $body.Substring(0, [Math]::Min(400, $body.Length))
    if ($SkipFnos) {
        Write-Output '--- fnos: skipped (-SkipFnos) ---'
    } else {
        Write-Output "--- fnos fpk: $fpkPath (will be built/uploaded unless -DryRun) ---"
    }
    Write-Output '--- dry run, nothing sent ---'
    exit 0
}

if (-not $SkipFnos) {
    if (-not $FnosFpk) {
        $buildParams = @{ Version = $Version; NasHost = $NasHost; NasUser = $NasUser; SkipFrontend = $true }
        if ($Key) { $buildParams.Key = $Key }
        & (Join-Path $PSScriptRoot 'build-fnos.ps1') @buildParams
        if (-not (Test-Path -LiteralPath $fpkPath)) { throw "expected fpk not found after build: $fpkPath" }
    } elseif (-not (Test-Path -LiteralPath $fpkPath)) {
        throw "FnosFpk not found: $fpkPath"
    }
    $fpkPath = (Resolve-Path -LiteralPath $fpkPath).Path
}

$gh = 'C:\Program Files\GitHub CLI\gh.exe'
if (-not (Test-Path $gh)) { $gh = (Get-Command gh -ErrorAction SilentlyContinue).Source }
if (-not $gh) { throw 'gh CLI not found; install it or set token manually' }
$tok = (& $gh auth token).Trim()
if (-not $tok) { throw 'gh auth token is empty; run: gh auth login' }
$h = @{ Authorization = "Bearer $tok"; 'User-Agent' = 'be7000-console-release'; Accept = 'application/vnd.github+json' }

function Invoke-GhRetry([hashtable]$Params) {
    $proxies = @($null, 'http://192.168.31.1:7890')
    for ($i = 1; $i -le 8; $i++) {
        $px = $proxies[($i - 1) % 2]
        $p = @{} + $Params
        $p.TimeoutSec = 90
        if ($px) { $p.Proxy = $px }
        try { return Invoke-RestMethod @p }
        catch { if ($i -eq 8) { throw }; Start-Sleep -Milliseconds (800 * $i) }
    }
}

function Invoke-GhUpload([string]$Uri, [string]$Path, [hashtable]$Headers) {
    $proxies = @($null, 'http://192.168.31.1:7890')
    for ($i = 1; $i -le 3; $i++) {
        $px = $proxies[($i - 1) % 2]
        try {
            $p = @{ Uri = $Uri; Method = 'Post'; Headers = $Headers; InFile = $Path; ContentType = 'application/octet-stream'; TimeoutSec = 180 }
            if ($px) { $p.Proxy = $px }
            return Invoke-RestMethod @p
        } catch {
            if ($i -eq 3) { throw }
            Start-Sleep -Milliseconds (1500 * $i)
        }
    }
}

$api = "https://api.github.com/repos/$Repo"

# Sanity: main exists and report head sha so the release tag lands on it.
$ref = Invoke-GhRetry @{ Uri = "$api/git/ref/heads/main"; Headers = $h }
$head = $ref.object.sha
Write-Output "main=$head"

# Find existing release by tag.
$existing = $null
try {
    $rels = Invoke-GhRetry @{ Uri = "$api/releases?per_page=100"; Headers = $h }
    $existing = $rels | Where-Object { $_.tag_name -eq $tag } | Select-Object -First 1
} catch { }

if ($existing) {
    $payload = @{ name = $tag; body = $body; draft = $false; prerelease = $false } | ConvertTo-Json -Depth 5
    $r = Invoke-GhRetry @{ Uri = "$api/releases/$($existing.id)"; Method = 'Patch'; Headers = $h; Body = ([System.Text.Encoding]::UTF8.GetBytes($payload)); ContentType = 'application/json; charset=utf-8' }
    Write-Output "updated release: $($r.html_url)"
} else {
    $payload = @{ tag_name = $tag; target_commitish = 'main'; name = $tag; body = $body; draft = $false; prerelease = $false } | ConvertTo-Json -Depth 5
    try {
        $r = Invoke-GhRetry @{ Uri = "$api/releases"; Method = 'Post'; Headers = $h; Body = ([System.Text.Encoding]::UTF8.GetBytes($payload)); ContentType = 'application/json; charset=utf-8' }
        Write-Output "created release: $($r.html_url)"
    } catch {
        $rels = Invoke-GhRetry @{ Uri = "$api/releases?per_page=100"; Headers = $h }
        $r = $rels | Where-Object { $_.tag_name -eq $tag } | Select-Object -First 1
        if (-not $r) { throw }
        Write-Output "release create returned an error but the release exists: $($r.html_url)"
    }
}
Write-Output "tag=$($r.tag_name) published=$($r.published_at)"

$relId = $r.id
if (-not $SkipFnos) {
    $relNow = Invoke-GhRetry @{ Uri = "$api/releases/$relId"; Headers = $h }
    $asset = $relNow.assets | Where-Object { $_.name -eq $fpkName } | Select-Object -First 1
    if ($asset) {
        Write-Output "replacing existing asset: $($asset.name)"
        $null = Invoke-GhRetry @{ Uri = "$api/releases/assets/$($asset.id)"; Method = 'Delete'; Headers = $h }
    }
    $size = (Get-Item -LiteralPath $fpkPath).Length
    $md5 = (Get-FileHash -LiteralPath $fpkPath -Algorithm MD5).Hash.ToLower()
    $uploadUri = "https://uploads.github.com/repos/$Repo/releases/$relId/assets?name=$fpkName"
    $asset = Invoke-GhUpload $uploadUri $fpkPath $h
    Write-Output "fnos asset: $($asset.name) size=$size md5=$md5"
    Write-Output "fnos url: $($asset.browser_download_url)"

    $tplPath = Join-Path $root 'fnos\RELEASE_SECTION.md'
    if (-not (Test-Path -LiteralPath $tplPath)) { throw 'fnos/RELEASE_SECTION.md not found' }
    $tpl = [System.IO.File]::ReadAllText($tplPath, [System.Text.Encoding]::UTF8)
    $sizeKb = ([math]::Round($size / 1KB, 1)).ToString()
    $section = $tpl.Replace('{NAME}', $fpkName).Replace('{URL}', $asset.browser_download_url).Replace('{SIZE_KB}', $sizeKb).Replace('{MD5}', $md5).Replace('{REPO}', $Repo)
    $finalBody = $body + "`n`n" + $section.Trim()
    $payload = @{ body = $finalBody } | ConvertTo-Json -Depth 5
    $r2 = Invoke-GhRetry @{ Uri = "$api/releases/$relId"; Method = 'Patch'; Headers = $h; Body = ([System.Text.Encoding]::UTF8.GetBytes($payload)); ContentType = 'application/json; charset=utf-8' }
    Write-Output "release body updated with fnOS download section"
}
