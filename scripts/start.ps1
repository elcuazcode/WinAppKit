<#
.NOTES
    Name         : WinAppKit
    Author       : WinAppKit contributors
    Version      : #{version}
    Based on     : ChrisTitusTech/winutil (MIT) - https://github.com/ChrisTitusTech/winutil
    Usage        : irm #{sourceurl} | iex
#>

$script:WAKVersion   = "#{version}"
$script:WAKSourceUrl = "#{sourceurl}"

if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Host "WinAppKit cannot run: PowerShell is in $($ExecutionContext.SessionState.LanguageMode) mode." -ForegroundColor Red
    return
}

# Elevation. Launched from a file the file is relaunched; launched through irm | iex there is no
# file, so the elevated process downloads the script again from the same URL.
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "WinAppKit needs Administrator rights. Requesting elevation..." -ForegroundColor Yellow
    $command = if ($PSCommandPath) {
        "& '$PSCommandPath'"
    } else {
        "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; irm '$script:WAKSourceUrl' | iex"
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    try {
        Start-Process powershell.exe -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $encoded) -Verb RunAs -ErrorAction Stop
    } catch {
        Write-Host "Elevation was declined or failed: $($_.Exception.Message)" -ForegroundColor Red
    }
    return
}

# WPF requires a single-threaded apartment
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    Write-Host "Restarting in STA mode for the graphical interface..." -ForegroundColor Yellow
    $command = if ($PSCommandPath) { "& '$PSCommandPath'" } else { "irm '$script:WAKSourceUrl' | iex" }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    Start-Process powershell.exe -ArgumentList @("-STA", "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $encoded)
    return
}

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# State shared between the UI thread and the install runspace
$sync = [Hashtable]::Synchronized(@{})
$sync.configs = @{}
$sync.Version = $script:WAKVersion
$sync.Busy = $false

$sync.RootDir = Join-Path $env:ProgramData "WinAppKit"
$sync.LogDir = Join-Path $sync.RootDir "logs"
if (-not (Test-Path $sync.LogDir)) {
    New-Item -ItemType Directory -Path $sync.LogDir -Force | Out-Null
}
$sync.LogFile = Join-Path $sync.LogDir ("WinAppKit_{0}_{1}.log" -f $env:COMPUTERNAME, (Get-Date -Format "yyyy-MM-dd_HH-mm-ss"))

$Host.UI.RawUI.WindowTitle = "WinAppKit $script:WAKVersion"
Write-Host "WinAppKit $script:WAKVersion" -ForegroundColor Cyan
Write-Host "Log: $($sync.LogFile)"
