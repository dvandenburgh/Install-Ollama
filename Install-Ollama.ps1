<#
.SYNOPSIS
    Fresh-installs Ollama on Windows 11 to a custom drive (not C:) and points the
    model store at a custom directory.

.DESCRIPTION
    Two separate locations are configured:
      1. Application binaries  -> handled by the installer's /DIR flag (Inno Setup).
      2. Model weight files    -> handled by the OLLAMA_MODELS environment variable.
                                  This is the big one; models are multi-GB each.

    Flow:
      - Set OLLAMA_MODELS persistently (registry) AND in this process.
      - Run the installer silently with /DIR.
      - Stop the ollama process the installer auto-launches (it was spawned before
        the env var was visible to it), then relaunch it from this script so it
        inherits OLLAMA_MODELS from the current process environment.
      - Migrate any pre-existing models (no-op on a fresh machine).
      - Wait for the local server, verify, optionally pull a model.

.PARAMETER InstallDir
    Where the Ollama program files go. Default: D:\Ollama

.PARAMETER ModelsDir
    Where model weights are stored. Default: <InstallDir>\models

.PARAMETER Scope
    Environment-variable scope: 'User' (default, no admin needed) or 'Machine'
    (all users, requires running PowerShell as Administrator).

.PARAMETER Model
    Optional model to pull at the end, e.g. 'llama3.1' or 'qwen2.5:14b'.
    Omit to skip.

.EXAMPLE
    .\Install-Ollama.ps1 -InstallDir "D:\Ollama"

.EXAMPLE
    .\Install-Ollama.ps1 -InstallDir "E:\AI\Ollama" -ModelsDir "E:\AI\Models" -Model "llama3.1"
#>

[CmdletBinding()]
param(
    [string]$InstallDir = "D:\Ollama",
    [string]$ModelsDir  = "",
    [ValidateSet('User','Machine')]
    [string]$Scope      = 'User',
    [string]$Model      = ""
)

$ErrorActionPreference = 'Stop'

# Default models dir to a subfolder of the install dir if not specified.
if ([string]::IsNullOrWhiteSpace($ModelsDir)) {
    $ModelsDir = Join-Path $InstallDir "models"
}

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

# --- Admin check (only required for Machine scope) -------------------------
if ($Scope -eq 'Machine') {
    $isAdmin = ([Security.Principal.WindowsPrincipal] `
        [Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        throw "Scope 'Machine' requires an elevated PowerShell session. Re-run as Administrator, or use -Scope User."
    }
}

# --- Prepare directories ---------------------------------------------------
Write-Step "Creating directories"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
New-Item -ItemType Directory -Force -Path $ModelsDir  | Out-Null
Write-Host "    Install dir: $InstallDir"
Write-Host "    Models dir:  $ModelsDir"

# --- Set OLLAMA_MODELS BEFORE launching Ollama -----------------------------
# Persist it (so future shells/boots see it) and set it in THIS process (so the
# ollama instance we launch below inherits it). Rationale: a process reads its
# environment block at launch from its parent, not live from the registry, so
# the persistent value alone won't reach a child unless the parent already has it.
Write-Step "Setting OLLAMA_MODELS ($Scope scope)"
[Environment]::SetEnvironmentVariable("OLLAMA_MODELS", $ModelsDir, $Scope)
$env:OLLAMA_MODELS = $ModelsDir
Write-Host "    OLLAMA_MODELS = $ModelsDir"

# --- Download the installer ------------------------------------------------
Write-Step "Downloading OllamaSetup.exe"
$setup = Join-Path $env:TEMP "OllamaSetup.exe"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'   # huge speedup for Invoke-WebRequest
Invoke-WebRequest -Uri "https://ollama.com/download/OllamaSetup.exe" -OutFile $setup
$ProgressPreference = 'Continue'
Write-Host "    Saved to $setup"

# --- Run the installer with a custom directory -----------------------------
# /DIR sets the program location. /VERYSILENT /SUPPRESSMSGBOXES /NORESTART are
# standard Inno Setup unattended flags. The installer auto-starts Ollama at the end.
Write-Step "Installing Ollama to $InstallDir"
$args = @("/DIR=`"$InstallDir`"", "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART")
Start-Process -FilePath $setup -ArgumentList $args -Wait
Write-Host "    Installer finished."

$ollamaExe = Join-Path $InstallDir "ollama.exe"
$ollamaApp = Join-Path $InstallDir "ollama app.exe"
if (-not (Test-Path $ollamaExe)) {
    throw "ollama.exe not found at $ollamaExe. The /DIR install may have been redirected; check $InstallDir."
}

# --- Restart Ollama so it picks up OLLAMA_MODELS ---------------------------
# The auto-launched instance started before our env var reached it. Kill it,
# then start a fresh one from this script (inherits $env:OLLAMA_MODELS).
Write-Step "Restarting Ollama with the custom model path"
Get-Process -Name "ollama","ollama app" -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2
if (Test-Path $ollamaApp) {
    Start-Process -FilePath $ollamaApp
} else {
    # Fallback: run the server directly if the desktop app exe isn't present.
    Start-Process -FilePath $ollamaExe -ArgumentList "serve"
}

# --- Migrate any pre-existing models (no-op on a fresh machine) ------------
$defaultModels = Join-Path $env:USERPROFILE ".ollama\models"
if ((Test-Path $defaultModels) -and
    ((Resolve-Path $defaultModels).Path -ne (Resolve-Path $ModelsDir).Path) -and
    (Get-ChildItem $defaultModels -Force -ErrorAction SilentlyContinue)) {
    Write-Step "Migrating existing models from $defaultModels"
    Get-Process -Name "ollama","ollama app" -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    robocopy $defaultModels $ModelsDir /E /MOVE | Out-Null
    if (Test-Path $ollamaApp) { Start-Process -FilePath $ollamaApp }
    else { Start-Process -FilePath $ollamaExe -ArgumentList "serve" }
}

# --- Wait for the local server --------------------------------------------
Write-Step "Waiting for the Ollama server (http://127.0.0.1:11434)"
$ready = $false
$deadline = (Get-Date).AddSeconds(30)
while ((Get-Date) -lt $deadline) {
    try {
        $ver = Invoke-RestMethod -Uri "http://127.0.0.1:11434/api/version" -TimeoutSec 2
        $ready = $true
        Write-Host "    Server is up. Version: $($ver.version)"
        break
    } catch { Start-Sleep -Seconds 1 }
}
if (-not $ready) {
    Write-Warning "Server didn't respond within 30s. It may still be starting; check the tray icon."
}

# --- Verify ----------------------------------------------------------------
Write-Step "Verifying installation"
& $ollamaExe --version
Write-Host "Installed models:"
& $ollamaExe list

# --- Optional: pull a model ------------------------------------------------
if (-not [string]::IsNullOrWhiteSpace($Model)) {
    Write-Step "Pulling model: $Model"
    & $ollamaExe pull $Model
    & $ollamaExe list
}

Write-Step "Done."
Write-Host "Program files: $InstallDir"
Write-Host "Models:        $ModelsDir"
Write-Host "Open a NEW terminal to use 'ollama' on PATH (installer added it for new shells)."
