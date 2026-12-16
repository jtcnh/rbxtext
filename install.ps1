<#
.SYNOPSIS
    Installs rbxtext: puts the `rbxtext` command on PATH and copies the
    RbxText plugin into Roblox Studio's local Plugins folder.

.PARAMETER SkipCli
    Don't link the `rbxtext` command (only install the plugin).

.PARAMETER SkipPlugin
    Don't install the Studio plugin (only link the command).

.PARAMETER Uninstall
    Remove the `rbxtext` command and the plugin instead.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\install.ps1
#>
[CmdletBinding()]
param(
    [switch]$SkipCli,
    [switch]$SkipPlugin,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$pluginSource = Join-Path $repo 'plugin\RbxText.lua'
$localAppData = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME 'AppData\Local' }
$pluginDir = Join-Path $localAppData 'Roblox\Plugins'
$pluginDest = Join-Path $pluginDir 'RbxText.lua'

function Write-Step([string]$msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Stop-Install([string]$msg) { Write-Host "error: $msg" -ForegroundColor Red; exit 1 }

# --- Uninstall -------------------------------------------------------------
if ($Uninstall) {
    if (Get-Command npm -ErrorAction SilentlyContinue) {
        Write-Step 'Removing the rbxtext command'
        Push-Location $repo
        try { & npm unlink -g rbxtext 2>$null | Out-Null } finally { Pop-Location }
    }
    if (Test-Path $pluginDest) {
        Write-Step "Removing $pluginDest"
        Remove-Item $pluginDest -Force
    }
    Write-Host 'rbxtext uninstalled. (The cache in ~/.rbxtext was left in place.)' -ForegroundColor Green
    exit 0
}

# --- Node.js ---------------------------------------------------------------
if (-not $SkipCli) {
    Write-Step 'Checking Node.js'
    $node = Get-Command node -ErrorAction SilentlyContinue
    if (-not $node) {
        Stop-Install 'Node.js 20 or newer is required. Install it from https://nodejs.org (or: winget install OpenJS.NodeJS.LTS) and re-run this script.'
    }
    $version = (& node --version).Trim()
    $major = [int]($version.TrimStart('v').Split('.')[0])
    if ($major -lt 20) {
        Stop-Install "Node.js $version is too old; rbxtext needs 20 or newer."
    }
    Write-Host "    found Node.js $version"

    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
        Stop-Install 'npm was not found next to Node.js.'
    }

    Write-Step 'Linking the rbxtext command (npm link)'
    Push-Location $repo
    try {
        & npm link --silent
        if ($LASTEXITCODE -ne 0) { Stop-Install "npm link failed (exit $LASTEXITCODE)." }
    } finally {
        Pop-Location
    }

    $prefix = (& npm prefix -g).Trim()
    $onPath = ($env:Path -split ';') | Where-Object { $_.TrimEnd('\') -ieq $prefix.TrimEnd('\') }
    if (-not $onPath) {
        Write-Host "    note: $prefix is not on PATH; add it so 'rbxtext' can be found." -ForegroundColor Yellow
    }
}

# --- Studio plugin ---------------------------------------------------------
if (-not $SkipPlugin) {
    Write-Step "Installing the Studio plugin to $pluginDir"
    if (-not (Test-Path $pluginSource)) { Stop-Install "missing $pluginSource" }
    New-Item -ItemType Directory -Force -Path $pluginDir | Out-Null
    Copy-Item $pluginSource $pluginDest -Force
    Write-Host "    installed $pluginDest"

    if (Get-Process -Name 'RobloxStudioBeta' -ErrorAction SilentlyContinue) {
        Write-Host '    Studio is running: restart it to load the plugin.' -ForegroundColor Yellow
    }
}

# --- Done ------------------------------------------------------------------
Write-Host ''
Write-Host 'Done.' -ForegroundColor Green
Write-Host 'Next: open a place in Studio, allow RbxText to make HTTP requests to 127.0.0.1 when asked, then run:'
Write-Host '    rbxtext get summary game.Workspace'
