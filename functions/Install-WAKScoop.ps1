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
