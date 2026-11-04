function Install-WAKWSL {
    <#
    .SYNOPSIS
        Installs WSL2 and one distribution, and reports whether a restart is needed

    .DESCRIPTION
        "wsl --install" enables the Virtual Machine Platform feature and installs the WSL package.
        On a computer that never had WSL the feature only becomes active after a restart; the
        distribution is then registered and its first launch asks for a Linux user name.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Distro
    )

    # wsl.exe writes UTF-16 to redirected output, so the NUL padding is stripped before comparing
    $registered = @(& wsl.exe --list --quiet 2>$null | ForEach-Object { ($_ -replace "`0", "").Trim() } | Where-Object { $_ })
    if ($registered -contains $Distro) {
        return [pscustomobject]@{ Outcome = "Skipped"; Detail = "already installed ('$Distro' is registered in WSL)"; ExitCode = 0; Restart = $false }
    }

    $virtualization = Get-WAKVirtualizationState
    if (-not $virtualization.Ready) {
        Write-WAKLog -Level WARN -Message "Virtualization check: $($virtualization.Detail). WSL2 may not start until it is enabled."
    }

    Write-WAKLog -Message "wsl --install -d $Distro --no-launch"
    try {
        $process = Start-Process -FilePath "wsl.exe" -ArgumentList @("--install", "-d", $Distro, "--no-launch") -NoNewWindow -Wait -PassThru -ErrorAction Stop
        $exitCode = $process.ExitCode
    } catch {
        return [pscustomobject]@{ Outcome = "Failed"; Detail = $_.Exception.Message; ExitCode = -1; Restart = $false }
    }

    $feature = Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -ErrorAction SilentlyContinue
    $restart = ($null -ne $feature -and $feature.RestartNeeded) -or ($exitCode -in 1641, 3010)

    if ($exitCode -eq 0 -or $exitCode -in 1641, 3010) {
        $detail = if ($restart) { "installed, restart required. Launch '$Distro' after restarting to create the Linux user" } else { "installed. Launch '$Distro' to create the Linux user" }
        return [pscustomobject]@{ Outcome = "Succeeded"; Detail = $detail; ExitCode = $exitCode; Restart = $restart }
    }

    return [pscustomobject]@{ Outcome = "Failed"; Detail = "wsl --install returned exit code $exitCode"; ExitCode = $exitCode; Restart = $restart }
}
