<#
.NOTES
    Name         : WinAppKit
    Author       : WinAppKit contributors
    Version      : 26.12.22.1836
    Based on     : ChrisTitusTech/winutil (MIT) - https://github.com/ChrisTitusTech/winutil
    Usage        : irm https://raw.githubusercontent.com/elcuazcode/WinAppKit/main/WinAppKit.ps1 | iex
#>

$script:WAKVersion   = "26.12.22.1836"
$script:WAKSourceUrl = "https://raw.githubusercontent.com/elcuazcode/WinAppKit/main/WinAppKit.ps1"

if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Host "WinAppKit cannot run: PowerShell is in $($ExecutionContext.SessionState.LanguageMode) mode." -ForegroundColor Red
    return
}

# Error messages follow the Windows display language unless the thread is switched to English
[Threading.Thread]::CurrentThread.CurrentUICulture = 'en-US'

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
    $command = "`$env:WAK_LAUNCH = 'elevated by the UAC prompt'; $command"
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

# irm | iex from an already elevated console skips both relaunches above, so the process keeps the
# machine's execution policy. Restricted, the Windows client default, does not stop iex but does
# stop the .ps1 files the Chocolatey installer runs. Process scope changes nothing permanent.
$script:WAKPolicy = "{0} (CurrentUser: {1}, LocalMachine: {2})" -f (Get-ExecutionPolicy), (Get-ExecutionPolicy -Scope CurrentUser), (Get-ExecutionPolicy -Scope LocalMachine)
try {
    Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force -ErrorAction Stop
} catch {
    Write-Host "Execution policy not changed: $($_.Exception.Message)" -ForegroundColor Yellow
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

function Get-WAKSystemInfo {
    <#
    .SYNOPSIS
        Collects the facts a technician needs when preparing a computer, as Section/Property/Value rows
    #>

    $rows = [System.Collections.Generic.List[object]]::new()
    function Add-Row([string]$Section, [string]$Property, $Value) {
        if ($null -eq $Value -or "$Value" -eq "") { $Value = "N/A" }
        $rows.Add([pscustomobject]@{ Section = $Section; Property = $Property; Value = "$Value" })
    }

    $os       = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bios     = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    $cpu      = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $current  = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue

    # Device
    Add-Row "Device" "Computer name" $env:COMPUTERNAME
    $membership = if ($computer.PartOfDomain) { "Domain: $($computer.Domain)" } else { "Workgroup: $($computer.Workgroup)" }
    $aad = (& dsregcmd.exe /status 2>$null | Select-String "AzureAdJoined\s*:\s*YES") -ne $null
    if ($aad) { $membership += " (Entra ID joined)" }
    Add-Row "Device" "Membership" $membership
    Add-Row "Device" "Signed-in user" $computer.UserName
    Add-Row "Device" "Running as" "$env:USERDOMAIN\$env:USERNAME"
    Add-Row "Device" "Manufacturer" $computer.Manufacturer
    Add-Row "Device" "Model" $computer.Model
    Add-Row "Device" "Serial number" $bios.SerialNumber
    Add-Row "Device" "BIOS version" ("{0} ({1})" -f $bios.SMBIOSBIOSVersion, ($bios.ReleaseDate | ForEach-Object { $_.ToString("yyyy-MM-dd") }))

    $vmPattern = "VMware|VirtualBox|Virtual Machine|QEMU|KVM|Xen|Parallels|Amazon EC2|Google Compute Engine|HVM domU|Nutanix|AHV"
    $isVm = ("$($computer.Manufacturer) $($computer.Model) $($bios.SerialNumber)" -match $vmPattern)
    $type = if ($isVm) { "Virtual machine ($($computer.Manufacturer) $($computer.Model))" } else { "Physical" }
    Add-Row "Device" "Type" $type

    # Operating system
    Add-Row "Windows" "Edition" $os.Caption
    Add-Row "Windows" "Version" $current.DisplayVersion
    Add-Row "Windows" "Build" ("{0}.{1}" -f $current.CurrentBuildNumber, $current.UBR)
    # OSArchitecture is translated by Windows ("64 bits"), so the processor code is used instead
    $architecture = switch ($cpu.Architecture) { 0 { "32-bit (x86)" } 9 { "64-bit (x64)" } 12 { "64-bit (ARM64)" } default { $os.OSArchitecture } }
    Add-Row "Windows" "Architecture" $architecture
    Add-Row "Windows" "Installed on" ($os.InstallDate | ForEach-Object { $_.ToString("yyyy-MM-dd") })
    if ($os.LastBootUpTime) {
        $uptime = (Get-Date) - $os.LastBootUpTime
        Add-Row "Windows" "Last boot" ("{0} (up {1}d {2}h {3}m)" -f $os.LastBootUpTime.ToString("yyyy-MM-dd HH:mm"), $uptime.Days, $uptime.Hours, $uptime.Minutes)
    }
    Add-Row "Windows" "Pending restart" $(if (Test-WAKPendingRestart) { "Yes" } else { "No" })

    # Hardware
    Add-Row "Hardware" "CPU" ("{0} ({1} cores / {2} threads)" -f $cpu.Name.Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
    Add-Row "Hardware" "Memory" ("{0:N1} GB" -f ($computer.TotalPhysicalMemory / 1GB))
    Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue | ForEach-Object {
        $percentFree = if ($_.Size) { [math]::Round($_.FreeSpace / $_.Size * 100) } else { 0 }
        Add-Row "Hardware" "Disk $($_.DeviceID)" ("{0:N0} GB total, {1:N0} GB free ({2}%)" -f ($_.Size / 1GB), ($_.FreeSpace / 1GB), $percentFree)
    }
    Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
        Add-Row "Hardware" "Physical disk $($_.DeviceId)" ("{0} - {1} {2} - {3:N0} GB - {4}" -f $_.FriendlyName, $_.MediaType, $_.BusType, ($_.Size / 1GB), $_.HealthStatus)
    }

    # Network. Hyper-V/WSL virtual switches (vEthernet) are host-internal and only add noise.
    Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.NetAdapter.Status -eq "Up" -and $_.IPv4Address -and $_.InterfaceAlias -notlike "vEthernet*" } | ForEach-Object {
        $name = $_.InterfaceAlias
        Add-Row "Network" "$name - IPv4" (($_.IPv4Address.IPAddress) -join ", ")
        Add-Row "Network" "$name - Gateway" (($_.IPv4DefaultGateway.NextHop) -join ", ")
        Add-Row "Network" "$name - DNS" (($_.DNSServer | Where-Object AddressFamily -eq 2).ServerAddresses -join ", ")
        Add-Row "Network" "$name - MAC" $_.NetAdapter.MacAddress
    }

    # Security
    try {
        $tpm = Get-Tpm -ErrorAction Stop
        $tpmVersion = (Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_Tpm -ErrorAction SilentlyContinue).SpecVersion
        $tpmText = if ($tpm.TpmPresent) { "Present, ready: $($tpm.TpmReady), spec: $(($tpmVersion -split ',')[0])" } else { "Not present" }
        Add-Row "Security" "TPM" $tpmText
    } catch {
        Add-Row "Security" "TPM" "Unable to read"
    }
    try {
        $secureBoot = if (Confirm-SecureBootUEFI -ErrorAction Stop) { "On" } else { "Off" }
    } catch [System.PlatformNotSupportedException] {
        $secureBoot = "Not supported (legacy BIOS)"
    } catch {
        $secureBoot = "Unable to read"
    }
    Add-Row "Security" "Secure Boot" $secureBoot
    $bitlocker = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction SilentlyContinue
    $bitlockerText = if ($bitlocker) { "$($bitlocker.ProtectionStatus) ($($bitlocker.VolumeStatus))" } else { "Unable to read" }
    Add-Row "Security" "BitLocker $env:SystemDrive" $bitlockerText
    $virtualization = Get-WAKVirtualizationState
    Add-Row "Security" "Virtualization (WSL2)" $(if ($virtualization.Ready) { "Ready - $($virtualization.Detail)" } else { "Not ready - $($virtualization.Detail)" })

    # Package managers
    $winget = Get-WAKWingetPath
    $wingetVersion = if ($winget) { (& $winget --version 2>$null) } else { "Not installed" }
    Add-Row "Package managers" "winget" $wingetVersion
    $choco = Get-Command choco -ErrorAction SilentlyContinue
    Add-Row "Package managers" "Chocolatey" $(if ($choco) { (& choco --version 2>$null) } else { "Not installed" })
    $scoop = Get-Command scoop -ErrorAction SilentlyContinue
    Add-Row "Package managers" "Scoop" $(if ($scoop) { "Installed" } else { "Not installed" })

    return $rows
}

function Get-WAKVirtualizationState {
    <#
    .SYNOPSIS
        Reports whether hardware virtualization is available for WSL2

    .DESCRIPTION
        Once a hypervisor is running, Windows reports VirtualizationFirmwareEnabled as False even
        though virtualization works, so HypervisorPresent is checked first.
    #>

    $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($computer.HypervisorPresent) {
        return [pscustomobject]@{ Ready = $true; Detail = "Hypervisor running" }
    }

    $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cpu.VirtualizationFirmwareEnabled) {
        return [pscustomobject]@{ Ready = $true; Detail = "Enabled in firmware" }
    }

    return [pscustomobject]@{ Ready = $false; Detail = "Disabled in BIOS/UEFI (or nested virtualization off on this VM)" }
}

function Get-WAKWingetPath {
    <#
    .SYNOPSIS
        Returns the full path to winget.exe, or $null when it cannot be found

    .DESCRIPTION
        winget is an App Execution Alias registered per user. When the technician elevates with a
        different admin account (common on client PCs), that account has no alias and
        "winget" is not recognized even though App Installer is present. The executable is then
        resolved directly from the App Installer package folder.
    #>

    $command = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    $packageRoot = Join-Path $env:ProgramFiles "WindowsApps"
    $candidate = Get-ChildItem -Path $packageRoot -Filter "Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe" -Directory -ErrorAction SilentlyContinue |
        Sort-Object { [version](($_.Name -split '_')[1]) } -Descending |
        ForEach-Object { Join-Path $_.FullName "winget.exe" } |
        Where-Object { Test-Path $_ } |
        Select-Object -First 1

    return $candidate
}

function Get-WAKWSLDistro {
    <#
    .SYNOPSIS
        Returns the names of the WSL distributions registered for the current user

    .DESCRIPTION
        Reads the registry instead of running "wsl --list". On a computer without WSL that command
        took about 60 seconds to return. State 1 is a finished install; other values are
        distributions still being installed or removed.
    #>

    Get-ChildItem "HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss" -ErrorAction SilentlyContinue |
        Get-ItemProperty -ErrorAction SilentlyContinue |
        Where-Object { $_.DistributionName -and $_.State -eq 1 } |
        Select-Object -ExpandProperty DistributionName
}

function Initialize-WAKAppList {
    <#
    .SYNOPSIS
        Builds one card per category with a checkbox per app, in catalog order
    #>

    $panel = $sync.AppPanel
    $panel.Children.Clear()
    $sync.CheckBoxes = @{}
    $sync.CategoryCards = @{}

    $standard = @($sync.configs.presets.Standard.apps)
    $converter = [System.Windows.Media.BrushConverter]::new()

    $byCategory = [ordered]@{}
    foreach ($property in $sync.configs.applications.PSObject.Properties) {
        $category = $property.Value.category
        if (-not $byCategory.Contains($category)) { $byCategory[$category] = [System.Collections.Generic.List[object]]::new() }
        $byCategory[$category].Add($property)
    }

    foreach ($category in $byCategory.Keys) {
        $card = [System.Windows.Controls.Border]::new()
        $card.Background = $converter.ConvertFromString("#FF242930")
        $card.BorderBrush = $converter.ConvertFromString("#FF2C323A")
        $card.BorderThickness = 1
        $card.CornerRadius = 8
        $card.Padding = "14,10"
        $card.Margin = "0,0,12,12"
        $card.Width = 256
        $card.VerticalAlignment = "Top"

        $stack = [System.Windows.Controls.StackPanel]::new()
        $header = [System.Windows.Controls.TextBlock]::new()
        $header.Text = $category
        $header.FontWeight = "SemiBold"
        $header.FontSize = 14
        $header.Margin = "0,0,0,6"
        $header.Foreground = $converter.ConvertFromString("#FFC3CAD3")
        [void]$stack.Children.Add($header)

        foreach ($property in $byCategory[$category]) {
            $app = $property.Value

            $label = [System.Windows.Controls.StackPanel]::new()
            $label.Orientation = "Horizontal"
            $name = [System.Windows.Controls.TextBlock]::new()
            $name.Text = $app.content
            [void]$label.Children.Add($name)
            if ($standard -contains $property.Name) {
                $badge = [System.Windows.Controls.TextBlock]::new()
                $badge.Text = "STANDARD"
                $badge.FontSize = 9
                $badge.FontWeight = "Bold"
                $badge.Margin = "8,2,0,0"
                $badge.Foreground = $sync.Window.FindResource("StandardText")
                [void]$label.Children.Add($badge)
            }

            $checkBox = [System.Windows.Controls.CheckBox]::new()
            $checkBox.Content = $label
            $checkBox.Tag = $property.Name
            $source = if ($app.script) { "script" } elseif ($app.winget -ne "na") { "winget: $($app.winget)" } else { "choco: $($app.choco)" }
            $checkBox.ToolTip = "$($app.description)`n`nSource: $source`n$($app.link)"
            $checkBox.Add_Checked({ Update-WAKActionButton })
            $checkBox.Add_Unchecked({ Update-WAKActionButton })
            [void]$stack.Children.Add($checkBox)

            $sync.CheckBoxes[$property.Name] = $checkBox
        }

        $card.Child = $stack
        [void]$panel.Children.Add($card)
        $sync.CategoryCards[$category] = $card
    }

    Update-WAKActionButton
}

function Update-WAKActionButton {
    <#
    .SYNOPSIS
        Sets the text, state and colors that depend on the selection and on a running install
    #>

    $count = 0
    foreach ($checkBox in $sync.CheckBoxes.Values) {
        $checkBox.IsEnabled = -not $sync.Busy
        $name = $checkBox.Content.Children[0]
        if ($checkBox.IsChecked) {
            $count++
            $name.Foreground = $sync.Window.FindResource("AccentText")
        } else {
            $name.ClearValue([System.Windows.Controls.TextBlock]::ForegroundProperty)
        }
    }

    foreach ($button in $sync.ActionButtons) {
        $button.IsEnabled = -not $sync.Busy
    }

    $preset = $sync.configs.presets.Standard
    $sync.BtnSelectStandard.Content = "Select $($preset.content)"
    $sync.BtnInstallStandard.Content = "Install $($preset.content) ($(@($preset.apps).Count))"
    $sync.BtnInstallSelected.Content = "Install Selected Apps ($count)"
    if ($count -eq 0) { $sync.BtnInstallSelected.IsEnabled = $false }
    if ($sync.Busy -and $sync.ActiveButton) { $sync.ActiveButton.Content = "Installing..." }
}

function Get-WAKSelectedKeys {
    # Catalog order, so the confirmation list reads the same way as the screen
    foreach ($property in $sync.configs.applications.PSObject.Properties) {
        if ($sync.CheckBoxes[$property.Name].IsChecked) { $property.Name }
    }
}

function Set-WAKSelection {
    param([string[]]$Keys, [switch]$All, [switch]$None)

    foreach ($entry in $sync.CheckBoxes.GetEnumerator()) {
        $entry.Value.IsChecked = if ($All) { $true } elseif ($None) { $false } else { $Keys -contains $entry.Key }
    }
}

function Set-WAKAppFilter {
    param([string]$Text)

    $Text = $Text.Trim()
    foreach ($category in $sync.CategoryCards.Keys) {
        $card = $sync.CategoryCards[$category]
        $visible = 0
        foreach ($child in $card.Child.Children) {
            if ($child -isnot [System.Windows.Controls.CheckBox]) { continue }
            $app = $sync.configs.applications.($child.Tag)
            $match = [string]::IsNullOrEmpty($Text) -or $app.content -like "*$Text*" -or $app.description -like "*$Text*" -or $category -like "*$Text*"
            $child.Visibility = if ($match) { "Visible" } else { "Collapsed" }
            if ($match) { $visible++ }
        }
        $card.Visibility = if ($visible -gt 0) { "Visible" } else { "Collapsed" }
    }
}

function Install-WAKChoco {
    <#
    .SYNOPSIS
        Installs Chocolatey if it is not already present. Returns $true when choco is usable.
    #>

    if (Get-Command -Name choco -ErrorAction SilentlyContinue) {
        Write-WAKLog -Message "Chocolatey is already installed."
        return $true
    }

    Write-WAKLog -Message "Installing Chocolatey..."
    try {
        $installScript = Invoke-WebRequest -Uri "https://community.chocolatey.org/install.ps1" -UseBasicParsing -TimeoutSec 60
        Invoke-Command -ScriptBlock ([scriptblock]::Create($installScript.Content)) | Out-Null
    } catch {
        Write-WAKLog -Level ERROR -Message "Chocolatey installation failed: $($_.Exception.Message)"
        return $false
    }

    Update-WAKPath
    if (Get-Command -Name choco -ErrorAction SilentlyContinue) {
        Write-WAKLog -Level OK -Message "Chocolatey installed."
        return $true
    }

    Write-WAKLog -Level ERROR -Message "Chocolatey was installed but choco is not on PATH."
    return $false
}

function Install-WAKProgramChoco {
    <#
    .SYNOPSIS
        Installs one package with Chocolatey and returns an outcome object
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Id
    )

    Write-WAKLog -Message "choco install $Id"
    try {
        $process = Start-Process -FilePath "choco" -ArgumentList @("install", $Id, "-y", "--no-progress", "--limit-output") -NoNewWindow -Wait -PassThru -ErrorAction Stop
        $exitCode = $process.ExitCode
    } catch {
        return [pscustomobject]@{ Outcome = "Failed"; Detail = $_.Exception.Message; ExitCode = -1; Restart = $false }
    }

    switch ($exitCode) {
        0       { return [pscustomobject]@{ Outcome = "Succeeded"; Detail = "installed"; ExitCode = 0; Restart = $false } }
        { $_ -in 1641, 3010 } { return [pscustomobject]@{ Outcome = "Succeeded"; Detail = "installed, restart needed to finish"; ExitCode = $exitCode; Restart = $true } }
        default { return [pscustomobject]@{ Outcome = "Failed"; Detail = "choco returned exit code $exitCode"; ExitCode = $exitCode; Restart = $false } }
    }
}

function Install-WAKProgramWinget {
    <#
    .SYNOPSIS
        Installs one package with winget and returns an outcome object

    .DESCRIPTION
        Adapted from WinUtil's Install-WinUtilProgramWinget (MIT). Exit codes are translated so
        "already installed" and "installed, restart needed" are not reported as failures.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$WingetPath,

        [Parameter(Mandatory = $true)]
        [string]$Id
    )

    # APPINSTALLER_CLI_ERROR_ADMIN_CONTEXT_ACTION_PROHIBITED: the package exists in user scope
    # and an elevated winget will not touch it
    $adminContextProhibited = -1978335107
    $nothingToDo = @{
        -1978335135 = "already installed"
        -1978335189 = "already installed, no applicable update"
    }
    $rebootExitCodes = @{
        3010        = "installed, restart needed to finish"
        1641        = "installed, the installer started a restart"
        -1978334967 = "installed, restart needed to finish"
        -1978334965 = "installed, the installer started a restart"
    }

    $arguments = @("install", "--id", $Id, "--exact", "--source", "winget",
        "--accept-package-agreements", "--accept-source-agreements", "--silent", "--disable-interactivity")

    Write-WAKLog -Message "winget install $Id"
    try {
        $process = Start-Process -FilePath $WingetPath -ArgumentList $arguments -NoNewWindow -Wait -PassThru -ErrorAction Stop
        $exitCode = $process.ExitCode
    } catch {
        return [pscustomobject]@{ Outcome = "Failed"; Detail = $_.Exception.Message; ExitCode = -1; Restart = $false }
    }

    if ($exitCode -eq 0) {
        return [pscustomobject]@{ Outcome = "Succeeded"; Detail = "installed"; ExitCode = 0; Restart = $false }
    }
    if ($rebootExitCodes.ContainsKey($exitCode)) {
        return [pscustomobject]@{ Outcome = "Succeeded"; Detail = $rebootExitCodes[$exitCode]; ExitCode = $exitCode; Restart = $true }
    }
    if ($nothingToDo.ContainsKey($exitCode)) {
        return [pscustomobject]@{ Outcome = "Skipped"; Detail = $nothingToDo[$exitCode]; ExitCode = $exitCode; Restart = $false }
    }
    if ($exitCode -eq $adminContextProhibited) {
        return [pscustomobject]@{ Outcome = "Skipped"; Detail = "already installed for the current user"; ExitCode = $exitCode; Restart = $false }
    }

    $detail = "winget returned 0x{0:X8} - see https://learn.microsoft.com/windows/package-manager/winget/returnCodes" -f $exitCode
    return [pscustomobject]@{ Outcome = "Failed"; Detail = $detail; ExitCode = $exitCode; Restart = $false }
}

function Install-WAKScoop {
    <#
    .SYNOPSIS
        Installs Scoop for the current (elevated) user. Returns $true when scoop is usable.

    .DESCRIPTION
        Scoop is a per-user tool and refuses to install from an elevated session unless
        -RunAsAdmin is passed. It lands in the profile of the account that elevated, which may not
        be the account the end user signs in with.

        The installer reads $host.UI.RawUI.ForegroundColor, which is null inside the background
        runspace, so it runs in its own powershell.exe process with a real console host.
    #>

    if (Get-Command -Name scoop -ErrorAction SilentlyContinue) {
        Write-WAKLog -Message "Scoop is already installed."
        return $true
    }

    Write-WAKLog -Message "Installing Scoop for user '$env:USERNAME'..."
    try {
        $installer = Join-Path $env:TEMP "install-scoop.ps1"
        Invoke-WebRequest -Uri "https://get.scoop.sh" -UseBasicParsing -OutFile $installer -TimeoutSec 60
        $arguments = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$installer`"", "-RunAsAdmin")
        $process = Start-Process -FilePath "powershell.exe" -ArgumentList $arguments -NoNewWindow -Wait -PassThru -ErrorAction Stop
        Remove-Item $installer -Force -ErrorAction SilentlyContinue
        if ($process.ExitCode -ne 0) {
            Write-WAKLog -Level ERROR -Message "Scoop installer returned exit code $($process.ExitCode)."
            return $false
        }
    } catch {
        Write-WAKLog -Level ERROR -Message "Scoop installation failed: $($_.Exception.Message)"
        return $false
    }

    Update-WAKPath
    if (Get-Command -Name scoop -ErrorAction SilentlyContinue) {
        Write-WAKLog -Level OK -Message "Scoop installed in $env:USERPROFILE\scoop."
        return $true
    }

    Write-WAKLog -Level ERROR -Message "Scoop was installed but scoop is not on PATH."
    return $false
}

function Install-WAKWinget {
    <#
    .SYNOPSIS
        Makes sure winget is usable and returns its path

    .DESCRIPTION
        Windows 11 and current Windows 10 ship App Installer, so this normally returns at once.
        When winget is missing or broken it is repaired with the Microsoft.WinGet.Client module,
        the same method upstream WinUtil uses.
    #>

    $path = Get-WAKWingetPath
    if ($path) {
        return $path
    }

    Write-WAKLog -Level WARN -Message "winget not found. Installing it with Microsoft.WinGet.Client (this can take a few minutes)..."
    try {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers | Out-Null
        Install-Module -Name Microsoft.WinGet.Client -Force -Scope AllUsers -AllowClobber -Repository PSGallery
        Import-Module Microsoft.WinGet.Client -Force
        Repair-WinGetPackageManager -AllUsers -Latest -Force
    } catch {
        Write-WAKLog -Level ERROR -Message "winget installation failed: $($_.Exception.Message)"
        return $null
    }

    $path = Get-WAKWingetPath
    if ($path) {
        Write-WAKLog -Level OK -Message "winget installed: $path"
    } else {
        Write-WAKLog -Level ERROR -Message "winget was installed but winget.exe could not be located."
    }
    return $path
}

function Install-WAKWSL {
    <#
    .SYNOPSIS
        Installs WSL2 and one distribution, and reports whether a restart is needed

    .DESCRIPTION
        "wsl --install" installs the WSL package and enables the Virtual Machine Platform feature.
        On a computer without WSL it can exit 0 without registering the distribution; the same
        command then works after a restart. So the exit code never proves the install: the
        outcome comes from whether the distribution is registered. "Pending" means run the tool
        again after restarting. The first launch of a distribution asks for a Linux user name.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Distro
    )

    # wsl.exe writes UTF-16 to redirected output unless WSL_UTF8 is set, and the stub that ships
    # with Windows may ignore it, so the NUL padding is stripped either way
    $env:WSL_UTF8 = "1"

    if ((Get-WAKWSLDistro) -contains $Distro) {
        return [pscustomobject]@{ Outcome = "Skipped"; Detail = "already installed ('$Distro' is registered in WSL)"; ExitCode = 0; Restart = $false }
    }

    $virtualization = Get-WAKVirtualizationState
    if (-not $virtualization.Ready) {
        Write-WAKLog -Level WARN -Message "Virtualization check: $($virtualization.Detail). WSL2 may not start until it is enabled."
    }

    Write-WAKLog -Message "wsl --install -d $Distro --no-launch"
    $stdout = [IO.Path]::GetTempFileName()
    $stderr = [IO.Path]::GetTempFileName()
    try {
        $process = Start-Process -FilePath "wsl.exe" -ArgumentList @("--install", "-d", $Distro, "--no-launch") -NoNewWindow -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr -ErrorAction Stop
        $exitCode = $process.ExitCode
    } catch {
        Remove-Item $stdout, $stderr -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ Outcome = "Failed"; Detail = $_.Exception.Message; ExitCode = -1; Restart = $false }
    }

    Get-Content -Path $stdout, $stderr -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object {
        $line = ($_ -replace "`0", "").Trim()
        # DISM redraws its progress bar dozens of times; on file each redraw would be a log line
        if ($line -and $line -notmatch '^\[[=\s]*[\d.,]+%[=\s]*\]$') { Write-WAKLog -Message "wsl: $line" }
    }
    Remove-Item $stdout, $stderr -Force -ErrorAction SilentlyContinue
    Write-WAKLog -Message "wsl --install exit code: $exitCode"

    $feature = Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -ErrorAction SilentlyContinue
    $restart = ("$($feature.State)" -eq "EnablePending") -or ($exitCode -in 1641, 3010)

    if ($exitCode -notin 0, 1641, 3010) {
        return [pscustomobject]@{ Outcome = "Failed"; Detail = "wsl --install returned exit code $exitCode"; ExitCode = $exitCode; Restart = $restart }
    }

    if ((Get-WAKWSLDistro) -contains $Distro) {
        $detail = if ($restart) { "installed, restart required. Launch '$Distro' after restarting to create the Linux user" } else { "installed. Launch '$Distro' to create the Linux user" }
        return [pscustomobject]@{ Outcome = "Succeeded"; Detail = $detail; ExitCode = $exitCode; Restart = $restart }
    }

    return [pscustomobject]@{ Outcome = "Pending"; Detail = "WSL is enabled but '$Distro' is not installed yet. Restart and run WinAppKit again"; ExitCode = $exitCode; Restart = $true }
}

function Invoke-WAKInstall {
    <#
    .SYNOPSIS
        Installs the given catalog entries in a safe order and returns one result per entry

    .DESCRIPTION
        Order:
          1. Package managers installed by script (Chocolatey, Scoop)
          2. Apps available in winget
          3. Apps only available in Chocolatey (Chocolatey is installed first if missing)
          4. WSL last, because it is the only item that normally needs a restart
        A winget failure is retried with Chocolatey when the app has a choco ID and choco is present.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Keys
    )

    $catalog = $sync.configs.applications
    $catalogKeys = @($catalog.PSObject.Properties.Name)
    $entries = foreach ($key in ($Keys | Select-Object -Unique)) {
        $app = $catalog.$key
        if (-not $app) {
            Write-WAKLog -Level WARN -Message "Unknown app '$key' skipped."
            continue
        }
        $method = if ($app.script) { "script" } elseif ($app.winget -and $app.winget -ne "na") { "winget" } else { "choco" }
        $rank = switch ($method) {
            "script" { if ($app.script -eq "WSL") { 4 } else { 1 } }
            "winget" { 2 }
            "choco"  { 3 }
        }
        [pscustomobject]@{ Key = $key; App = $app; Method = $method; Rank = $rank; Index = [array]::IndexOf($catalogKeys, $key) }
    }
    # Sort-Object is not stable in Windows PowerShell 5.1, so catalog order is the explicit tiebreaker
    $entries = @($entries | Sort-Object Rank, Index)

    $total = $entries.Count
    $results = [System.Collections.Generic.List[object]]::new()
    $wingetPath = $null
    $startedAt = Get-Date

    Write-WAKLog -Message "Starting installation of $total item(s) on $env:COMPUTERNAME."

    for ($i = 0; $i -lt $total; $i++) {
        $entry = $entries[$i]
        $app = $entry.App
        Set-WAKProgress -Value $i -Maximum $total -Status ("Installing {0} ({1} of {2})..." -f $app.content, ($i + 1), $total)
        Write-WAKLog -Message "---- $($app.content) [$($entry.Method)]"

        $result = $null
        $manager = $entry.Method
        switch ($entry.Method) {
            "script" {
                $result = switch ($app.script) {
                    "Chocolatey" {
                        if (Get-Command choco -ErrorAction SilentlyContinue) {
                            [pscustomobject]@{ Outcome = "Skipped"; Detail = "already installed"; Restart = $false }
                        } else {
                            $ok = Install-WAKChoco
                            [pscustomobject]@{ Outcome = $(if ($ok) { "Succeeded" } else { "Failed" }); Detail = $(if ($ok) { "installed" } else { "see log" }); Restart = $false }
                        }
                    }
                    "Scoop" {
                        if (Get-Command scoop -ErrorAction SilentlyContinue) {
                            [pscustomobject]@{ Outcome = "Skipped"; Detail = "already installed for $env:USERNAME"; Restart = $false }
                        } else {
                            $ok = Install-WAKScoop
                            [pscustomobject]@{ Outcome = $(if ($ok) { "Succeeded" } else { "Failed" }); Detail = $(if ($ok) { "installed for $env:USERNAME" } else { "see log" }); Restart = $false }
                        }
                    }
                    "WSL" { Install-WAKWSL -Distro $app.distro }
                }
            }
            "winget" {
                if (-not $wingetPath) { $wingetPath = Install-WAKWinget }
                if ($wingetPath) {
                    $result = Install-WAKProgramWinget -WingetPath $wingetPath -Id $app.winget
                } else {
                    $result = [pscustomobject]@{ Outcome = "Failed"; Detail = "winget unavailable"; Restart = $false }
                }
                $canFallBack = $app.choco -and $app.choco -ne "na" -and (Get-Command choco -ErrorAction SilentlyContinue)
                if ($result.Outcome -eq "Failed" -and $canFallBack) {
                    Write-WAKLog -Level WARN -Message "winget failed ($($result.Detail)). Retrying with Chocolatey."
                    $result = Install-WAKProgramChoco -Id $app.choco
                    $manager = "choco (fallback)"
                }
            }
            "choco" {
                if (Install-WAKChoco) {
                    $result = Install-WAKProgramChoco -Id $app.choco
                } else {
                    $result = [pscustomobject]@{ Outcome = "Failed"; Detail = "Chocolatey unavailable"; Restart = $false }
                }
            }
        }

        $level = switch ($result.Outcome) { "Succeeded" { "OK" } "Skipped" { "INFO" } "Pending" { "WARN" } default { "ERROR" } }
        Write-WAKLog -Level $level -Message "$($app.content): $($result.Outcome) - $($result.Detail)"

        $results.Add([pscustomobject]@{
            App     = $app.content
            Key     = $entry.Key
            Manager = $manager
            Outcome = $result.Outcome
            Detail  = $result.Detail
            Restart = [bool]$result.Restart
        })
    }

    Set-WAKProgress -Value $total -Maximum ([math]::Max($total, 1)) -Status "Finished."

    $elapsed = (Get-Date) - $startedAt
    $succeeded = @($results | Where-Object Outcome -eq "Succeeded").Count
    $skipped = @($results | Where-Object Outcome -eq "Skipped").Count
    $pending = @($results | Where-Object Outcome -eq "Pending").Count
    $failed = @($results | Where-Object Outcome -eq "Failed")
    Write-WAKLog -Message ("Summary: {0} installed, {1} already present, {2} pending restart, {3} failed. Duration {4:mm\:ss}." -f $succeeded, $skipped, $pending, $failed.Count, $elapsed)
    foreach ($item in $failed) {
        Write-WAKLog -Level ERROR -Message "FAILED: $($item.App) - $($item.Detail)"
    }

    $csv = [IO.Path]::ChangeExtension($sync.LogFile, ".csv")
    $results | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
    Write-WAKLog -Message "Results saved to $csv"

    return $results
}

function Set-WAKProgress {
    <#
    .SYNOPSIS
        Records progress for the window's timer to display. Safe to call from any thread.
    #>
    param(
        [double]$Value,
        [double]$Maximum = 100,
        [string]$Status
    )

    $sync.ProgressMaximum = $Maximum
    $sync.ProgressValue = $Value
    if ($Status) { $sync.ProgressStatus = $Status }
}

function Show-WAKDialog {
    <#
    .SYNOPSIS
        Shows a modal message and returns "Yes", "No" or "OK"

    .DESCRIPTION
        Replaces MessageBox, whose buttons follow the Windows display language. Closing the
        window or pressing Esc counts as "No" (or "OK" when that is the only button).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [string]$Title = "WinAppKit",

        [ValidateSet("OK", "YesNo")]
        [string]$Buttons = "OK",

        [ValidateSet("Information", "Question", "Warning", "Error")]
        [string]$Kind = "Information"
    )

    $converter = [System.Windows.Media.BrushConverter]::new()

    $dialog = [System.Windows.Window]::new()
    $dialog.Title = "WinAppKit"
    $dialog.Resources.MergedDictionaries.Add($sync.Window.Resources)
    $dialog.Background = $sync.Window.FindResource("Panel")
    $dialog.Foreground = $sync.Window.Foreground
    $dialog.FontFamily = $sync.Window.FontFamily
    $dialog.FontSize = $sync.Window.FontSize
    $dialog.Width = 560
    $dialog.SizeToContent = "Height"
    $dialog.MaxHeight = 720
    $dialog.ResizeMode = "NoResize"
    $dialog.ShowInTaskbar = $false
    if ($sync.Window.IsVisible) {
        $dialog.Owner = $sync.Window
        $dialog.WindowStartupLocation = "CenterOwner"
    } else {
        $dialog.WindowStartupLocation = "CenterScreen"
    }

    $panel = [System.Windows.Controls.DockPanel]::new()
    $panel.Margin = "20,16,20,16"

    $heading = [System.Windows.Controls.TextBlock]::new()
    $heading.Text = $Title
    $heading.FontSize = 16
    $heading.FontWeight = "SemiBold"
    $heading.Margin = "0,0,0,10"
    $heading.Foreground = switch ($Kind) {
        "Warning" { $sync.Window.FindResource("StandardText") }
        "Error"   { $converter.ConvertFromString("#FFF07070") }
        default   { $sync.Window.FindResource("AccentText") }
    }
    [System.Windows.Controls.DockPanel]::SetDock($heading, "Top")
    [void]$panel.Children.Add($heading)

    $row = [System.Windows.Controls.StackPanel]::new()
    $row.Orientation = "Horizontal"
    $row.HorizontalAlignment = "Right"
    $row.Margin = "0,16,0,0"
    [System.Windows.Controls.DockPanel]::SetDock($row, "Bottom")
    $labels = if ($Buttons -eq "YesNo") { "Yes", "No" } else { , "OK" }
    foreach ($label in $labels) {
        $button = [System.Windows.Controls.Button]::new()
        $button.Content = $label
        $button.MinWidth = 90
        $button.IsDefault = $label -ne "No"
        $button.IsCancel = $label -ne "Yes"
        if ($label -ne "No") { $button.Style = $sync.Window.FindResource("PrimaryButton") }
        $button.Add_Click({
            param($sender, $e)
            $window = [System.Windows.Window]::GetWindow($sender)
            $window.Tag = $sender.Content
            $window.Close()
        })
        [void]$row.Children.Add($button)
    }
    [void]$panel.Children.Add($row)

    $text = [System.Windows.Controls.TextBlock]::new()
    $text.Text = $Message
    $text.TextWrapping = "Wrap"
    $scroll = [System.Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility = "Auto"
    $scroll.Content = $text
    [void]$panel.Children.Add($scroll)

    $dialog.Content = $panel
    [void]$dialog.ShowDialog()

    if ($dialog.Tag) { return $dialog.Tag }
    if ($Buttons -eq "YesNo") { return "No" }
    return "OK"
}

function Start-WAKInstallJob {
    <#
    .SYNOPSIS
        Confirms the selection with the user and runs the installation in the background
    #>
    param(
        [string[]]$Keys,
        [string]$Title = "Install selected apps",
        $Button
    )

    if ($sync.Busy) { return }
    if (-not $Keys -or $Keys.Count -eq 0) {
        $null = Show-WAKDialog -Message "No apps are selected."
        return
    }

    $names = $Keys | ForEach-Object { " - " + $sync.configs.applications.$_.content }
    $message = "The following $($Keys.Count) item(s) will be installed:`n`n" + ($names -join "`n")
    $kind = "Question"

    # The standard button installs its own list, not the checked apps
    $selected = @(Get-WAKSelectedKeys)
    if ($selected.Count -and (Compare-Object $selected $Keys)) {
        $message = "The $($selected.Count) app(s) you checked will be replaced by this list. To install only what you checked, answer No and click Install Selected Apps.`n`n$message"
        $kind = "Warning"
    }

    $wsl = @($Keys | Where-Object { $sync.configs.applications.$_.restart } | ForEach-Object { $sync.configs.applications.$_.content })
    if ($wsl.Count) {
        $message += "`n`nOn a computer without WSL, $($wsl -join ' and ') need a restart and a second run of WinAppKit. You will be asked before restarting."
    }
    $message += "`n`nKeep the computer on and connected until the summary appears. Continue?"

    if ((Show-WAKDialog -Title $Title -Message $message -Buttons YesNo -Kind $kind) -ne "Yes") { return }

    Set-WAKSelection -Keys $Keys
    $sync.ActiveButton = $Button
    Set-WAKBusy -Busy $true
    $sync.InstallResults = $null
    $sync.InstallDone = $false

    # The worker only writes to $sync; Update-WAKUiTick picks the results up on the UI thread
    Start-WAKRunspace -ArgumentList (, $Keys) -ScriptBlock {
        param($keys)
        try {
            $sync.InstallResults = @(Invoke-WAKInstall -Keys $keys)
        } catch {
            Write-WAKLog -Level ERROR -Message "Installation stopped: $($_.Exception.Message)"
            $sync.InstallResults = @()
        }
        $sync.InstallDone = $true
    }
}

function Complete-WAKInstallJob {
    <#
    .SYNOPSIS
        Shows the summary and offers a restart. Runs on the UI thread.
    #>

    $results = @($sync.InstallResults)
    Set-WAKBusy -Busy $false

    $succeeded = @($results | Where-Object Outcome -eq "Succeeded")
    $skipped = @($results | Where-Object Outcome -eq "Skipped")
    $pending = @($results | Where-Object Outcome -eq "Pending")
    $failed = @($results | Where-Object Outcome -eq "Failed")
    $restart = @($results | Where-Object Restart).Count -gt 0

    $sync.StatusText.Text = "Finished: $($succeeded.Count) installed, $($skipped.Count) already present, $($pending.Count) pending restart, $($failed.Count) failed."

    $summary = "Installed: $($succeeded.Count)`nAlready present: $($skipped.Count)`nPending restart: $($pending.Count)`nFailed: $($failed.Count)"
    if ($pending.Count) {
        $names = @($pending | ForEach-Object { $_.App }) -join " and "
        $sync.StatusText.Text += " After the restart, run WinAppKit again to install $names."
        $summary += "`n`nNOT INSTALLED YET: $names`n 1. Restart the computer.`n 2. Run WinAppKit again.`n 3. Check $names and click Install Selected Apps."
    }
    if ($failed.Count) {
        $summary += "`n`nFailed items:`n" + (($failed | ForEach-Object { " - $($_.App): $($_.Detail)" }) -join "`n")
        $summary += "`n`nSend the logs in $($sync.LogDir) to your IT team."
    }

    if ($restart) {
        $summary += "`n`nA restart is required to finish (WSL or an installer requested it). Restart now?"
        $kind = if ($failed.Count) { "Error" } else { "Warning" }
        if ((Show-WAKDialog -Title "Installation finished" -Message $summary -Buttons YesNo -Kind $kind) -eq "Yes") {
            Write-WAKLog -Message "Restart requested by the user."
            Restart-Computer -Force
        }
    } else {
        $summary += "`n`nRestarting the computer is recommended to finish setting up the installed apps."
        $kind = if ($failed.Count) { "Error" } else { "Information" }
        $null = Show-WAKDialog -Title "Installation finished" -Message $summary -Kind $kind
    }
}

function Set-WAKBusy {
    param([bool]$Busy)

    $sync.Busy = $Busy
    Update-WAKActionButton
}

function Start-WAKRunspace {
    <#
    .SYNOPSIS
        Runs a script block in a background runspace so the window stays responsive

    .DESCRIPTION
        The runspace receives every *-WAK* function and the shared $sync table. UI changes from
        inside it must go through $sync.Window.Dispatcher.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock,

        [object[]]$ArgumentList = @()
    )

    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    Get-ChildItem function: | Where-Object { $_.Name -like "*-WAK*" } | ForEach-Object {
        $iss.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new($_.Name, $_.Definition))
    }
    $iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new("sync", $sync, $null))

    $runspace = [runspacefactory]::CreateRunspace($iss)
    $runspace.ApartmentState = "STA"
    $runspace.ThreadOptions = "ReuseThread"
    $runspace.Open()

    $powershell = [powershell]::Create()
    $powershell.Runspace = $runspace
    # The runspace runs in the Windows display language; error messages must stay in English. The
    # language is reset on every call, so it is set in the same script that does the work.
    [void]$powershell.AddScript("[Threading.Thread]::CurrentThread.CurrentUICulture = 'en-US'; & { $ScriptBlock } @args")
    foreach ($argument in $ArgumentList) {
        [void]$powershell.AddArgument($argument)
    }

    if (-not $sync.Runspaces) {
        $sync.Runspaces = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
    }
    [void]$sync.Runspaces.Add([pscustomobject]@{ PowerShell = $powershell; Handle = $powershell.BeginInvoke() })
}

function Start-WAKSystemInfo {
    <#
    .SYNOPSIS
        Collects system information in the background (some queries take several seconds)
    #>

    if ($sync.InfoLoading) { return }
    $sync.InfoLoading = $true
    $sync.InfoStatus.Text = "Collecting system information..."
    $sync.BtnRefreshInfo.IsEnabled = $false

    Start-WAKRunspace -ScriptBlock {
        try {
            $sync.SystemInfo = @(Get-WAKSystemInfo)
        } catch {
            Write-WAKLog -Level ERROR -Message "System information failed: $($_.Exception.Message)"
            $sync.SystemInfo = @()
        }
        $sync.InfoDone = $true
    }
}

function Complete-WAKSystemInfo {
    <#
    .SYNOPSIS
        Shows the collected rows and fills the header. Runs on the UI thread.
    #>

    $sync.InfoLoading = $false
    $sync.BtnRefreshInfo.IsEnabled = $true
    $sync.InfoGrid.ItemsSource = $sync.SystemInfo
    $sync.InfoStatus.Text = "Updated " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss")

    $type = ($sync.SystemInfo | Where-Object Property -eq "Type").Value
    $edition = ($sync.SystemInfo | Where-Object Property -eq "Edition").Value
    $version = ($sync.SystemInfo | Where-Object Property -eq "Version").Value
    $build = ($sync.SystemInfo | Where-Object Property -eq "Build").Value
    $sync.HeaderDevice.Text = "$env:COMPUTERNAME  |  $type`n$edition $version (build $build)"
}

function ConvertTo-WAKSystemInfoText {
    $lines = @(
        "WinAppKit - System Information"
        "Computer: $env:COMPUTERNAME"
        "Collected: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        ""
    )
    foreach ($group in ($sync.SystemInfo | Group-Object Section)) {
        $lines += "[$($group.Name)]"
        foreach ($row in $group.Group) {
            $lines += "  {0,-30} {1}" -f $row.Property, $row.Value
        }
        $lines += ""
    }
    return ($lines -join "`r`n")
}

function Export-WAKSystemInfo {
    if (-not $sync.SystemInfo) { return }

    $dialog = [Microsoft.Win32.SaveFileDialog]::new()
    $dialog.FileName = "SystemInfo_{0}_{1}.txt" -f $env:COMPUTERNAME, (Get-Date -Format "yyyy-MM-dd")
    $dialog.Filter = "Text file (*.txt)|*.txt|CSV file (*.csv)|*.csv"
    $dialog.InitialDirectory = [Environment]::GetFolderPath("Desktop")
    if (-not $dialog.ShowDialog()) { return }

    if ($dialog.FileName -like "*.csv") {
        $sync.SystemInfo | Export-Csv -Path $dialog.FileName -NoTypeInformation -Encoding UTF8
    } else {
        ConvertTo-WAKSystemInfoText | Set-Content -Path $dialog.FileName -Encoding UTF8
    }
    $sync.InfoStatus.Text = "Saved to $($dialog.FileName)"
}

function Test-WAKPendingRestart {
    <#
    .SYNOPSIS
        Returns $true when Windows is waiting for a restart (servicing, updates or file renames)
    #>

    $keys = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending",
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
    )
    foreach ($key in $keys) {
        if (Test-Path $key) { return $true }
    }

    $renames = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" -Name PendingFileRenameOperations -ErrorAction SilentlyContinue
    return [bool]$renames.PendingFileRenameOperations
}

function Update-WAKPath {
    <#
    .SYNOPSIS
        Adds PATH entries persisted by installers to the current process

    .DESCRIPTION
        Installers such as Chocolatey and Scoop extend PATH for new processes only. Entries are
        appended rather than replaced so nothing this session added earlier is lost.
    #>

    $existing = $env:PATH -split ';' | Where-Object { $_ }
    $persisted = @(
        [Environment]::GetEnvironmentVariable("Path", "Machine")
        [Environment]::GetEnvironmentVariable("Path", "User")
    ) -join ';' -split ';' | Where-Object { $_ }

    $missing = $persisted | Where-Object { $existing -notcontains $_ }
    if ($missing) {
        $env:PATH = (@($existing) + @($missing)) -join ';'
    }
}

function Update-WAKUiTick {
    <#
    .SYNOPSIS
        Runs on the UI thread every few hundred milliseconds and applies what the workers recorded
    #>

    $line = $null
    $appended = $false
    while ($sync.LogQueue.TryDequeue([ref]$line)) {
        $sync.LogBox.AppendText("$line`r`n")
        $appended = $true
    }
    if ($appended) { $sync.LogBox.ScrollToEnd() }

    if ($sync.Busy) {
        $sync.ProgressBar.Maximum = [math]::Max($sync.ProgressMaximum, 1)
        $sync.ProgressBar.Value = $sync.ProgressValue
        if ($sync.ProgressStatus) { $sync.StatusText.Text = $sync.ProgressStatus }
    }

    if ($sync.InstallDone) {
        $sync.InstallDone = $false
        Complete-WAKInstallJob
    }

    if ($sync.InfoDone) {
        $sync.InfoDone = $false
        Complete-WAKSystemInfo
    }
}

function Write-WAKLog {
    <#
    .SYNOPSIS
        Writes one line to the log file, the console and, when the window is open, the UI log box
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [ValidateSet("INFO", "WARN", "ERROR", "OK")]
        [string]$Level = "INFO"
    )

    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message

    if ($sync.LogFile) {
        Add-Content -Path $sync.LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    }

    $color = switch ($Level) {
        "ERROR" { "Red" }
        "WARN"  { "Yellow" }
        "OK"    { "Green" }
        default { "Gray" }
    }
    Write-Host $line -ForegroundColor $color

    # Called from the install runspace as well, so the UI is never touched here: the window's
    # timer drains this queue on the UI thread
    if ($sync.LogQueue) {
        $sync.LogQueue.Enqueue($line)
    }
}

$sync.configs.applications = @'
{
    "chocolatey": {
        "category": "Package Managers",
        "content": "Chocolatey",
        "description": "Windows package manager. Required for apps installed through it (e.g. Cmder).",
        "link": "https://chocolatey.org/",
        "winget": "na",
        "choco": "na",
        "script": "Chocolatey"
    },
    "scoop": {
        "category": "Package Managers",
        "content": "Scoop",
        "description": "Command-line installer for portable tools. Installs for the current (elevated) user profile.",
        "link": "https://scoop.sh/",
        "winget": "na",
        "choco": "na",
        "script": "Scoop"
    },
    "unigetui": {
        "category": "Package Managers",
        "content": "UniGetUI",
        "description": "Graphical front end for winget, Chocolatey and Scoop. Lets you update and manage installed apps.",
        "link": "https://www.marticliment.com/unigetui/",
        "winget": "Devolutions.UniGetUI",
        "choco": "wingetui"
    },
    "firefox": {
        "category": "Browsers",
        "content": "Firefox",
        "description": "Mozilla Firefox web browser.",
        "link": "https://www.mozilla.org/firefox/",
        "winget": "Mozilla.Firefox",
        "choco": "firefox"
    },
    "brave": {
        "category": "Browsers",
        "content": "Brave",
        "description": "Chromium-based browser with built-in ad and tracker blocking.",
        "link": "https://brave.com/",
        "winget": "Brave.Brave",
        "choco": "brave"
    },
    "ungoogledchromium": {
        "category": "Browsers",
        "content": "Ungoogled Chromium",
        "description": "Chromium without Google integration or telemetry.",
        "link": "https://github.com/ungoogled-software/ungoogled-chromium",
        "winget": "eloston.ungoogled-chromium",
        "choco": "na"
    },
    "terminal": {
        "category": "Terminals & Remote Access",
        "content": "Windows Terminal",
        "description": "Microsoft's modern tabbed terminal for PowerShell, CMD and WSL.",
        "link": "https://github.com/microsoft/terminal",
        "winget": "Microsoft.WindowsTerminal",
        "choco": "microsoft-windows-terminal"
    },
    "powershell": {
        "category": "Terminals & Remote Access",
        "content": "PowerShell 7",
        "description": "Current cross-platform PowerShell, installed side by side with Windows PowerShell 5.1.",
        "link": "https://github.com/PowerShell/PowerShell",
        "winget": "Microsoft.PowerShell",
        "choco": "powershell-core"
    },
    "conemu": {
        "category": "Terminals & Remote Access",
        "content": "ConEmu",
        "description": "Tabbed console emulator for Windows.",
        "link": "https://conemu.github.io/",
        "winget": "Maximus5.ConEmu",
        "choco": "conemu"
    },
    "cmder": {
        "category": "Terminals & Remote Access",
        "content": "Cmder",
        "description": "Portable console emulator built on ConEmu. Not in winget: installed with Chocolatey.",
        "link": "https://cmder.app/",
        "winget": "na",
        "choco": "cmder"
    },
    "bitvise": {
        "category": "Terminals & Remote Access",
        "content": "Bitvise SSH Client",
        "description": "SSH, SFTP and tunneling client.",
        "link": "https://www.bitvise.com/ssh-client",
        "winget": "Bitvise.SSH.Client",
        "choco": "bitvise-ssh-client"
    },
    "bitviseserver": {
        "category": "Terminals & Remote Access",
        "content": "Bitvise SSH Server",
        "description": "SSH and SFTP server for Windows. Listens on port 22 when started. The free Personal Edition is for personal, non-commercial use.",
        "link": "https://www.bitvise.com/ssh-server",
        "winget": "Bitvise.SSH.Server",
        "choco": "bitvise-ssh-server"
    },
    "putty": {
        "category": "Terminals & Remote Access",
        "content": "PuTTY",
        "description": "Lightweight SSH and serial client. Useful for switch and firewall consoles.",
        "link": "https://www.chiark.greenend.org.uk/~sgtatham/putty/",
        "winget": "PuTTY.PuTTY",
        "choco": "putty"
    },
    "winscp": {
        "category": "Terminals & Remote Access",
        "content": "WinSCP",
        "description": "SFTP, SCP and FTP client for file transfer.",
        "link": "https://winscp.net/",
        "winget": "WinSCP.WinSCP",
        "choco": "winscp"
    },
    "tailscale": {
        "category": "Terminals & Remote Access",
        "content": "Tailscale",
        "description": "WireGuard-based mesh VPN. Installs the client only; joining the tailnet is a separate step.",
        "link": "https://tailscale.com/",
        "winget": "Tailscale.Tailscale",
        "choco": "tailscale"
    },
    "rdm": {
        "category": "Terminals & Remote Access",
        "content": "Remote Desktop Manager",
        "description": "Central manager for RDP, SSH and VPN connections. The Free edition needs a free Devolutions account.",
        "link": "https://devolutions.net/remote-desktop-manager/",
        "winget": "Devolutions.RemoteDesktopManager",
        "choco": "rdm"
    },
    "everything": {
        "category": "Utilities",
        "content": "Everything",
        "description": "Instant file and folder search by name.",
        "link": "https://www.voidtools.com/",
        "winget": "voidtools.Everything",
        "choco": "everything"
    },
    "7zip": {
        "category": "Utilities",
        "content": "7-Zip",
        "description": "File archiver supporting zip, 7z, rar, tar and more.",
        "link": "https://www.7-zip.org/",
        "winget": "7zip.7zip",
        "choco": "7zip"
    },
    "notepadplusplus": {
        "category": "Utilities",
        "content": "Notepad++",
        "description": "Text and code editor for logs, configs and scripts.",
        "link": "https://notepad-plus-plus.org/",
        "winget": "Notepad++.Notepad++",
        "choco": "notepadplusplus"
    },
    "powertoys": {
        "category": "Utilities",
        "content": "PowerToys",
        "description": "Microsoft utilities: hosts file editor, file locksmith, environment variables, and more.",
        "link": "https://github.com/microsoft/PowerToys",
        "winget": "Microsoft.PowerToys",
        "choco": "powertoys"
    },
    "treesize": {
        "category": "Utilities",
        "content": "TreeSize Free",
        "description": "Shows which folders use the most disk space.",
        "link": "https://www.jam-software.com/treesize_free",
        "winget": "JAMSoftware.TreeSize.Free",
        "choco": "treesizefree"
    },
    "sysinternals": {
        "category": "Diagnostics & Network",
        "content": "Sysinternals Suite",
        "description": "Process Explorer, Autoruns, TCPView, PsExec and the rest of the Sysinternals tools.",
        "link": "https://learn.microsoft.com/sysinternals/",
        "winget": "Microsoft.Sysinternals.Suite",
        "choco": "sysinternals"
    },
    "hwinfo": {
        "category": "Diagnostics & Network",
        "content": "HWiNFO",
        "description": "Detailed hardware inventory and sensor monitoring.",
        "link": "https://www.hwinfo.com/",
        "winget": "REALiX.HWiNFO",
        "choco": "hwinfo"
    },
    "crystaldiskinfo": {
        "category": "Diagnostics & Network",
        "content": "CrystalDiskInfo",
        "description": "Disk health (S.M.A.R.T.) and temperature.",
        "link": "https://crystalmark.info/",
        "winget": "CrystalDewWorld.CrystalDiskInfo",
        "choco": "crystaldiskinfo"
    },
    "advancedipscanner": {
        "category": "Diagnostics & Network",
        "content": "Advanced IP Scanner",
        "description": "LAN scanner that lists devices, open shares and RDP/HTTP services.",
        "link": "https://www.advanced-ip-scanner.com/",
        "winget": "Famatech.AdvancedIPScanner",
        "choco": "advanced-ip-scanner"
    },
    "winmtr": {
        "category": "Diagnostics & Network",
        "content": "WinMTR",
        "description": "Combines ping and traceroute to locate packet loss along a route.",
        "link": "https://github.com/leeter/WinMTR-refresh",
        "winget": "leeter.WinMTR",
        "choco": "na"
    },
    "git": {
        "category": "Development",
        "content": "Git",
        "description": "Distributed version control.",
        "link": "https://git-scm.com/",
        "winget": "Git.Git",
        "choco": "git"
    },
    "vscode": {
        "category": "Development",
        "content": "Visual Studio Code",
        "description": "Code editor from Microsoft.",
        "link": "https://code.visualstudio.com/",
        "winget": "Microsoft.VisualStudioCode",
        "choco": "vscode"
    },
    "wsldebian": {
        "category": "WSL (restart required)",
        "content": "WSL2 + Debian",
        "description": "Enables WSL2 and installs Debian. Requires hardware virtualization (nested virtualization on VMs). On a computer without WSL it needs a restart and a second run of WinAppKit.",
        "link": "https://learn.microsoft.com/windows/wsl/",
        "winget": "na",
        "choco": "na",
        "script": "WSL",
        "distro": "Debian",
        "restart": true
    },
    "wslarch": {
        "category": "WSL (restart required)",
        "content": "WSL2 + Arch Linux",
        "description": "Enables WSL2 and installs Arch Linux. Requires hardware virtualization (nested virtualization on VMs). On a computer without WSL it needs a restart and a second run of WinAppKit.",
        "link": "https://wiki.archlinux.org/title/Install_Arch_Linux_on_WSL",
        "winget": "na",
        "choco": "na",
        "script": "WSL",
        "distro": "archlinux",
        "restart": true
    }
}

'@ | ConvertFrom-Json
$sync.configs.presets = @'
{
    "Standard": {
        "content": "Mgmt Standard Tools",
        "description": "Base toolset for every new computer.",
        "apps": [
            "chocolatey",
            "scoop",
            "unigetui",
            "firefox",
            "brave",
            "conemu",
            "bitvise",
            "putty",
            "tailscale",
            "rdm",
            "everything",
            "7zip",
            "powertoys",
            "vscode",
            "wsldebian",
            "wslarch"
        ]
    }
}

'@ | ConvertFrom-Json
$inputXML = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinAppKit" Width="1180" Height="960" MinWidth="900" MinHeight="600"
        WindowStartupLocation="CenterScreen" Background="#FF15181D" Foreground="#FFE6E8EB"
        FontFamily="Segoe UI" FontSize="13">
    <Window.Resources>
        <SolidColorBrush x:Key="Accent" Color="#FF2A6FCC"/>
        <SolidColorBrush x:Key="AccentText" Color="#FF6FAAF5"/>
        <SolidColorBrush x:Key="Standard" Color="#FFB9501A"/>
        <SolidColorBrush x:Key="StandardText" Color="#FFF0923E"/>
        <SolidColorBrush x:Key="Panel" Color="#FF1E2228"/>
        <SolidColorBrush x:Key="PanelBorder" Color="#FF2C323A"/>
        <SolidColorBrush x:Key="Muted" Color="#FF98A2AE"/>

        <Style TargetType="Button">
            <Setter Property="Foreground" Value="#FFE6E8EB"/>
            <Setter Property="Background" Value="#FF2A3038"/>
            <Setter Property="BorderBrush" Value="#FF3A424C"/>
            <Setter Property="Padding" Value="14,7"/>
            <Setter Property="Margin" Value="0,0,8,0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#FF353C46"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Blue: installs what the user checked -->
        <Style x:Key="PrimaryButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="Background" Value="{StaticResource Accent}"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderThickness="0"
                                CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.85"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Background" Value="#FF2A3038"/>
                                <Setter TargetName="bd" Property="Opacity" Value="0.6"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Orange: installs the preset, whatever is checked. Red stays free for failures -->
        <Style x:Key="StandardButton" TargetType="Button" BasedOn="{StaticResource PrimaryButton}">
            <Setter Property="Background" Value="{StaticResource Standard}"/>
        </Style>

        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#FFE6E8EB"/>
            <Setter Property="Margin" Value="0,4"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>

        <Style TargetType="TabItem">
            <Setter Property="Foreground" Value="#FFE6E8EB"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TabItem">
                        <Border x:Name="bd" Padding="18,9" Margin="0,0,4,0" CornerRadius="6,6,0,0" Background="Transparent">
                            <ContentPresenter ContentSource="Header" HorizontalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{StaticResource Panel}"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#FF242930"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <DockPanel Grid.Row="0" Margin="0,0,0,12">
            <StackPanel DockPanel.Dock="Left">
                <TextBlock Text="WinAppKit" FontSize="22" FontWeight="SemiBold"/>
                <TextBlock x:Name="HeaderSubtitle" Text="Windows app installer" Foreground="{StaticResource Muted}"/>
            </StackPanel>
            <TextBlock x:Name="HeaderDevice" DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Center"
                       TextAlignment="Right" Foreground="{StaticResource Muted}"/>
        </DockPanel>

        <TabControl Grid.Row="1" Background="{StaticResource Panel}" BorderThickness="0" Padding="0">
            <!-- Install tab -->
            <TabItem Header="Install Apps">
                <Grid Margin="14">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="130"/>
                    </Grid.RowDefinitions>

                    <!-- Buttons that install. Text and enabled state are set by Update-WAKActionButton -->
                    <WrapPanel Grid.Row="0" Margin="0,0,0,12">
                        <StackPanel Margin="0,0,28,0">
                            <Button x:Name="BtnInstallSelected" Style="{StaticResource PrimaryButton}" Content="Install Selected Apps (0)"
                                    HorizontalAlignment="Left" ToolTip="Installs only the apps you checked"/>
                            <TextBlock Text="Installs only the apps you check below." FontSize="12" Margin="2,5,0,0"
                                       Foreground="{StaticResource AccentText}"/>
                        </StackPanel>
                        <StackPanel>
                            <Button x:Name="BtnInstallStandard" Style="{StaticResource StandardButton}" Content="Install Mgmt Standard Tools"
                                    HorizontalAlignment="Left" ToolTip="Installs the full standard set and ignores the apps you checked"/>
                            <TextBlock Text="Installs every app marked STANDARD. WSL needs a restart and a second run." FontSize="12" Margin="2,5,0,0"
                                       Foreground="{StaticResource StandardText}"/>
                        </StackPanel>
                    </WrapPanel>

                    <!-- Buttons that only change the checkboxes -->
                    <DockPanel Grid.Row="1" Margin="0,0,0,12" LastChildFill="False">
                        <Button x:Name="BtnSelectStandard" Content="Select Mgmt Standard Tools"
                                ToolTip="Check the standard apps so you can review or add more before installing"/>
                        <Button x:Name="BtnSelectAll" Content="Select All Apps"/>
                        <Button x:Name="BtnClear" Content="Clear Selection"/>
                        <Grid DockPanel.Dock="Right" Width="240">
                            <TextBox x:Name="SearchBox" Padding="8,6" Background="#FF15181D" Foreground="#FFE6E8EB"
                                     BorderBrush="#FF3A424C" CaretBrush="#FFE6E8EB" VerticalContentAlignment="Center"/>
                            <TextBlock x:Name="SearchHint" Text="Search apps..." Margin="10,0,0,0" VerticalAlignment="Center"
                                       Foreground="{StaticResource Muted}" IsHitTestVisible="False"/>
                        </Grid>
                    </DockPanel>

                    <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
                        <WrapPanel x:Name="AppPanel" Orientation="Horizontal"/>
                    </ScrollViewer>

                    <Grid Grid.Row="3" Margin="0,12,0,6">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <StackPanel>
                            <TextBlock x:Name="StatusText" Text="Ready. Check the apps you want, or install the standard set." Margin="0,0,0,6"/>
                            <ProgressBar x:Name="ProgressBar" Height="8" Minimum="0" Maximum="100" Value="0"
                                         Background="#FF2A3038" Foreground="{StaticResource Accent}" BorderThickness="0"/>
                        </StackPanel>
                        <Button x:Name="BtnOpenLogs" Grid.Column="1" Content="Open Logs Folder" Margin="12,0,0,0" VerticalAlignment="Bottom"/>
                    </Grid>

                    <TextBox x:Name="LogBox" Grid.Row="4" IsReadOnly="True" TextWrapping="NoWrap"
                             VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                             FontFamily="Consolas" FontSize="12" Background="#FF101216" Foreground="#FFB8C0CA"
                             BorderBrush="{StaticResource PanelBorder}" Padding="6"/>
                </Grid>
            </TabItem>

            <!-- System info tab -->
            <TabItem Header="System Info">
                <Grid Margin="14">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <StackPanel Grid.Row="0" Orientation="Horizontal" Margin="0,0,0,12">
                        <Button x:Name="BtnRefreshInfo" Content="Refresh"/>
                        <Button x:Name="BtnCopyInfo" Content="Copy to Clipboard"/>
                        <Button x:Name="BtnExportInfo" Content="Export to File"/>
                        <TextBlock x:Name="InfoStatus" VerticalAlignment="Center" Foreground="{StaticResource Muted}" Margin="8,0,0,0"/>
                    </StackPanel>
                    <DataGrid x:Name="InfoGrid" Grid.Row="1" AutoGenerateColumns="False" IsReadOnly="True"
                              HeadersVisibility="Column" GridLinesVisibility="Horizontal" CanUserAddRows="False"
                              Background="#FF15181D" RowBackground="#FF1A1E23" AlternatingRowBackground="#FF1E2228"
                              Foreground="#FFE6E8EB" BorderBrush="{StaticResource PanelBorder}"
                              HorizontalGridLinesBrush="#FF2C323A" SelectionUnit="FullRow">
                        <DataGrid.ColumnHeaderStyle>
                            <Style TargetType="DataGridColumnHeader">
                                <Setter Property="Background" Value="#FF242930"/>
                                <Setter Property="Foreground" Value="#FFE6E8EB"/>
                                <Setter Property="Padding" Value="8,6"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Style>
                        </DataGrid.ColumnHeaderStyle>
                        <DataGrid.Columns>
                            <DataGridTextColumn Header="Section" Binding="{Binding Section}" Width="150"/>
                            <DataGridTextColumn Header="Property" Binding="{Binding Property}" Width="260"/>
                            <DataGridTextColumn Header="Value" Binding="{Binding Value}" Width="*"/>
                        </DataGrid.Columns>
                    </DataGrid>
                </Grid>
            </TabItem>
        </TabControl>
    </Grid>
</Window>

'@

# ---------------------------------------------------------------------------------------------
# Window
# ---------------------------------------------------------------------------------------------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$sync.LogQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()

[xml]$xaml = $inputXML
$reader = [System.Xml.XmlNodeReader]::new($xaml)
try {
    $sync.Window = [Windows.Markup.XamlReader]::Load($reader)
} catch {
    Write-Host "Unable to load the interface: $($_.Exception.Message)" -ForegroundColor Red
    return
}

$xaml.SelectNodes("//*[@*[local-name()='Name']]") | ForEach-Object {
    $name = $_.Attributes | Where-Object { $_.LocalName -eq "Name" } | Select-Object -ExpandProperty Value
    $sync[$name] = $sync.Window.FindName($name)
}

# Tall enough to show every category, but never taller than the screen
$sync.Window.Height = [math]::Min($sync.Window.Height, [System.Windows.SystemParameters]::WorkArea.Height)
$sync.Window.Title = "WinAppKit $($sync.Version)"
$sync.HeaderSubtitle.Text = "Windows app installer  |  v$($sync.Version)"
$sync.HeaderDevice.Text = $env:COMPUTERNAME
$sync.ActionButtons = @($sync.BtnInstallStandard, $sync.BtnInstallSelected, $sync.BtnSelectStandard, $sync.BtnSelectAll, $sync.BtnClear)

Initialize-WAKAppList

# ---------------------------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------------------------
$sync.BtnInstallStandard.Add_Click({
    $preset = $sync.configs.presets.Standard
    Start-WAKInstallJob -Keys @($preset.apps) -Title "Install $($preset.content)" -Button $sync.BtnInstallStandard
})

$sync.BtnInstallSelected.Add_Click({
    Start-WAKInstallJob -Keys @(Get-WAKSelectedKeys) -Title "Install selected apps" -Button $sync.BtnInstallSelected
})

$sync.BtnSelectStandard.Add_Click({ Set-WAKSelection -Keys $sync.configs.presets.Standard.apps })
$sync.BtnSelectAll.Add_Click({ Set-WAKSelection -All })
$sync.BtnClear.Add_Click({ Set-WAKSelection -None })

$sync.SearchBox.Add_TextChanged({
    $sync.SearchHint.Visibility = if ($sync.SearchBox.Text) { "Collapsed" } else { "Visible" }
    Set-WAKAppFilter -Text $sync.SearchBox.Text
})

$sync.BtnOpenLogs.Add_Click({ Start-Process explorer.exe -ArgumentList "`"$($sync.LogDir)`"" })

$sync.BtnRefreshInfo.Add_Click({ Start-WAKSystemInfo })
$sync.BtnCopyInfo.Add_Click({
    if ($sync.SystemInfo) {
        [System.Windows.Clipboard]::SetText((ConvertTo-WAKSystemInfoText))
        $sync.InfoStatus.Text = "Copied to clipboard."
    }
})
$sync.BtnExportInfo.Add_Click({ Export-WAKSystemInfo })

$sync.Window.Add_Closing({
    param($sender, $e)
    if ($sync.Busy) {
        $answer = Show-WAKDialog -Title "Installation in progress" -Message "An installation is still running. Closing now can leave an app half installed. Close anyway?" -Buttons YesNo -Kind Warning
        if ($answer -ne "Yes") { $e.Cancel = $true }
    }
})

$timer = [System.Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(250)
$timer.Add_Tick({ Update-WAKUiTick })
$timer.Start()

$sync.Window.Add_ContentRendered({ Start-WAKSystemInfo })

Write-WAKLog -Message "WinAppKit $($sync.Version) started on $env:COMPUTERNAME as $env:USERDOMAIN\$env:USERNAME."
Write-WAKLog -Message "Launch: $(if ($env:WAK_LAUNCH) { $env:WAK_LAUNCH } else { 'console already elevated' }). Execution policy: $script:WAKPolicy."

[void]$sync.Window.ShowDialog()

# ---------------------------------------------------------------------------------------------
# Cleanup
# ---------------------------------------------------------------------------------------------
$timer.Stop()
foreach ($job in @($sync.Runspaces)) {
    if ($job) {
        $job.PowerShell.Stop()
        $job.PowerShell.Runspace.Dispose()
        $job.PowerShell.Dispose()
    }
}
Write-Host "WinAppKit closed. Log: $($sync.LogFile)"
