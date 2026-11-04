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
