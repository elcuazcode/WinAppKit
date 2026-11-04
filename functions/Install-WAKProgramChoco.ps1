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
