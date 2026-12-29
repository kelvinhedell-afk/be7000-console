# Create (or update) a GitHub Release from VERSION + CHANGELOG.md.
# ASCII-only source on purpose: Windows PowerShell 5.1 reads BOM-less UTF-8 .ps1 as GBK.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 [-Version 1.1.0] [-DryRun]
param([string]$Version = '', [switch]$DryRun, [string]$Repo = 'kelvinhedell-afk/be7000-console')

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
Write-Output "version=$Version tag=$tag repo=$Repo bodyChars=$($body.Length)"
if ($DryRun) {
    Write-Output '--- release body preview ---'
    Write-Output $body.Substring(0, [Math]::Min(400, $body.Length))
    Write-Output '--- dry run, nothing sent ---'
    exit 0
}

$gh = 'C:\Program Files\GitHub CLI\gh.exe'
if (-not (Test-Path $gh)) { $gh = (Get-Command gh -ErrorAction SilentlyContinue).Source }
if (-not $gh) { throw 'gh CLI not found; install it or set token manually' }
$tok = (& $gh auth token).Trim()
if (-not $tok) { throw 'gh auth token is empty; run: gh auth login' }
$h = @{ Authorization = "Bearer $tok"; 'User-Agent' = 'be7000-console-release'; Accept = 'application/vnd.github+json' }

$api = "https://api.github.com/repos/$Repo"

# Sanity: main exists and report head sha so the release tag lands on it.
$ref = Invoke-RestMethod -Uri "$api/git/ref/heads/main" -Headers $h -TimeoutSec 30
$head = $ref.object.sha
Write-Output "main=$head"

# Find existing release by tag.
$existing = $null
try {
    $rels = Invoke-RestMethod -Uri "$api/releases?per_page=100" -Headers $h -TimeoutSec 30
    $existing = $rels | Where-Object { $_.tag_name -eq $tag } | Select-Object -First 1
} catch { }

if ($existing) {
    $payload = @{ name = $tag; body = $body; draft = $false; prerelease = $false } | ConvertTo-Json -Depth 5
    $r = Invoke-RestMethod -Uri "$api/releases/$($existing.id)" -Method Patch -Headers $h -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 60
    Write-Output "updated release: $($r.html_url)"
} else {
    $payload = @{ tag_name = $tag; target_commitish = 'main'; name = $tag; body = $body; draft = $false; prerelease = $false } | ConvertTo-Json -Depth 5
    $r = Invoke-RestMethod -Uri "$api/releases" -Method Post -Headers $h -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 60
    Write-Output "created release: $($r.html_url)"
}
Write-Output "tag=$($r.tag_name) published=$($r.published_at)"
