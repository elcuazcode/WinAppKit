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
