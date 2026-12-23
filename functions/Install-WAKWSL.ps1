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
