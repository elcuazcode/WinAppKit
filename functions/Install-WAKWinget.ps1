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
