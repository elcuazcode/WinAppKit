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
