<#
.SYNOPSIS
    Installs the rbxtext agent skills (rbxtext, rbxtext-setup) into a Claude
    skills folder. Saved place maps (rbxtext/places/*.md) are never overwritten.

.PARAMETER Project
    Install into <Project>\.claude\skills instead of ~/.claude/skills.

.PARAMETER Uninstall
    Remove the skills. Place maps are kept unless -RemoveMaps is also given.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\skill\install-skills.ps1
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\skill\install-skills.ps1 -Project C:\Games\MyGame
#>
[CmdletBinding()]
param(
    [string]$Project,
    [switch]$Uninstall,
    [switch]$RemoveMaps
)

$ErrorActionPreference = 'Stop'
$source = $PSScriptRoot
$skills = @('rbxtext', 'rbxtext-setup')

if ($Project) {
    if (-not (Test-Path $Project -PathType Container)) { Write-Host "error: $Project is not a folder" -ForegroundColor Red; exit 1 }
    $target = Join-Path (Resolve-Path $Project) '.claude\skills'
} else {
    $target = Join-Path $HOME '.claude\skills'
}

function Write-Step([string]$msg) { Write-Host "==> $msg" -ForegroundColor Cyan }

if ($Uninstall) {
    foreach ($name in $skills) {
        $dest = Join-Path $target $name
        if (-not (Test-Path $dest)) { continue }
        $places = Join-Path $dest 'places'
        if ($name -eq 'rbxtext' -and -not $RemoveMaps -and (Get-ChildItem $places -Filter *.md -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'README.md' })) {
            Write-Step "Removing $dest (keeping places\)"
            Get-ChildItem $dest | Where-Object { $_.Name -ne 'places' } | Remove-Item -Recurse -Force
        } else {
            Write-Step "Removing $dest"
            Remove-Item $dest -Recurse -Force
        }
    }
    Write-Host 'Skills removed.' -ForegroundColor Green
    exit 0
}

New-Item -ItemType Directory -Force -Path $target | Out-Null
foreach ($name in $skills) {
    $src = Join-Path $source $name
    $dest = Join-Path $target $name
    Write-Step "Installing $name -> $dest"
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    # Copy everything except saved place maps; places\README.md is refreshed.
    Get-ChildItem $src | ForEach-Object {
        if ($_.Name -eq 'places') {
            $pd = Join-Path $dest 'places'
            New-Item -ItemType Directory -Force -Path $pd | Out-Null
            Copy-Item (Join-Path $_.FullName 'README.md') $pd -Force
        } else {
            Copy-Item $_.FullName $dest -Recurse -Force
        }
    }
}

$maps = @(Get-ChildItem (Join-Path $target 'rbxtext\places') -Filter *.md | Where-Object { $_.Name -ne 'README.md' })
Write-Host ''
Write-Host "Done. Skills in $target ($($maps.Count) saved place map(s) kept)." -ForegroundColor Green
if (-not (Get-Command rbxtext -ErrorAction SilentlyContinue)) {
    Write-Host 'note: rbxtext is not on PATH yet; run install.ps1 from the repo root.' -ForegroundColor Yellow
}
Write-Host 'Start a new Claude session to pick up the skills.'
