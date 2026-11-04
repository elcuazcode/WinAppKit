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
