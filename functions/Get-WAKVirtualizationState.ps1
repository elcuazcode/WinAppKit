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
