function Invoke-WAKInstall {
    <#
    .SYNOPSIS
        Installs the given catalog entries in a safe order and returns one result per entry

    .DESCRIPTION
        Order:
          1. Package managers installed by script (Chocolatey, Scoop)
          2. Apps available in winget
          3. Apps only available in Chocolatey (Chocolatey is installed first if missing)
          4. WSL last, because it is the only item that normally needs a restart
        A winget failure is retried with Chocolatey when the app has a choco ID and choco is present.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Keys
    )

    $catalog = $sync.configs.applications
    $catalogKeys = @($catalog.PSObject.Properties.Name)
    $entries = foreach ($key in ($Keys | Select-Object -Unique)) {
        $app = $catalog.$key
        if (-not $app) {
            Write-WAKLog -Level WARN -Message "Unknown app '$key' skipped."
            continue
        }
        $method = if ($app.script) { "script" } elseif ($app.winget -and $app.winget -ne "na") { "winget" } else { "choco" }
        $rank = switch ($method) {
            "script" { if ($app.script -eq "WSL") { 4 } else { 1 } }
            "winget" { 2 }
            "choco"  { 3 }
        }
        [pscustomobject]@{ Key = $key; App = $app; Method = $method; Rank = $rank; Index = [array]::IndexOf($catalogKeys, $key) }
    }
    # Sort-Object is not stable in Windows PowerShell 5.1, so catalog order is the explicit tiebreaker
    $entries = @($entries | Sort-Object Rank, Index)

    $total = $entries.Count
    $results = [System.Collections.Generic.List[object]]::new()
    $wingetPath = $null
    $startedAt = Get-Date

    Write-WAKLog -Message "Starting installation of $total item(s) on $env:COMPUTERNAME."

    for ($i = 0; $i -lt $total; $i++) {
        $entry = $entries[$i]
        $app = $entry.App
        Set-WAKProgress -Value $i -Maximum $total -Status ("Installing {0} ({1} of {2})..." -f $app.content, ($i + 1), $total)
        Write-WAKLog -Message "---- $($app.content) [$($entry.Method)]"

        $result = $null
        $manager = $entry.Method
        switch ($entry.Method) {
            "script" {
                $result = switch ($app.script) {
                    "Chocolatey" {
                        if (Get-Command choco -ErrorAction SilentlyContinue) {
                            [pscustomobject]@{ Outcome = "Skipped"; Detail = "already installed"; Restart = $false }
                        } else {
                            $ok = Install-WAKChoco
                            [pscustomobject]@{ Outcome = $(if ($ok) { "Succeeded" } else { "Failed" }); Detail = $(if ($ok) { "installed" } else { "see log" }); Restart = $false }
                        }
                    }
                    "Scoop" {
                        if (Get-Command scoop -ErrorAction SilentlyContinue) {
                            [pscustomobject]@{ Outcome = "Skipped"; Detail = "already installed for $env:USERNAME"; Restart = $false }
                        } else {
                            $ok = Install-WAKScoop
                            [pscustomobject]@{ Outcome = $(if ($ok) { "Succeeded" } else { "Failed" }); Detail = $(if ($ok) { "installed for $env:USERNAME" } else { "see log" }); Restart = $false }
                        }
                    }
                    "WSL" { Install-WAKWSL -Distro $app.distro }
                }
            }
            "winget" {
                if (-not $wingetPath) { $wingetPath = Install-WAKWinget }
                if ($wingetPath) {
                    $result = Install-WAKProgramWinget -WingetPath $wingetPath -Id $app.winget
                } else {
                    $result = [pscustomobject]@{ Outcome = "Failed"; Detail = "winget unavailable"; Restart = $false }
                }
                $canFallBack = $app.choco -and $app.choco -ne "na" -and (Get-Command choco -ErrorAction SilentlyContinue)
                if ($result.Outcome -eq "Failed" -and $canFallBack) {
                    Write-WAKLog -Level WARN -Message "winget failed ($($result.Detail)). Retrying with Chocolatey."
                    $result = Install-WAKProgramChoco -Id $app.choco
                    $manager = "choco (fallback)"
                }
            }
            "choco" {
                if (Install-WAKChoco) {
                    $result = Install-WAKProgramChoco -Id $app.choco
                } else {
                    $result = [pscustomobject]@{ Outcome = "Failed"; Detail = "Chocolatey unavailable"; Restart = $false }
                }
            }
        }

        $level = switch ($result.Outcome) { "Succeeded" { "OK" } "Skipped" { "INFO" } "Pending" { "WARN" } default { "ERROR" } }
        Write-WAKLog -Level $level -Message "$($app.content): $($result.Outcome) - $($result.Detail)"

        $results.Add([pscustomobject]@{
            App     = $app.content
            Key     = $entry.Key
            Manager = $manager
            Outcome = $result.Outcome
            Detail  = $result.Detail
            Restart = [bool]$result.Restart
        })
    }

    Set-WAKProgress -Value $total -Maximum ([math]::Max($total, 1)) -Status "Finished."

    $elapsed = (Get-Date) - $startedAt
    $succeeded = @($results | Where-Object Outcome -eq "Succeeded").Count
    $skipped = @($results | Where-Object Outcome -eq "Skipped").Count
    $pending = @($results | Where-Object Outcome -eq "Pending").Count
    $failed = @($results | Where-Object Outcome -eq "Failed")
    Write-WAKLog -Message ("Summary: {0} installed, {1} already present, {2} pending restart, {3} failed. Duration {4:mm\:ss}." -f $succeeded, $skipped, $pending, $failed.Count, $elapsed)
    foreach ($item in $failed) {
        Write-WAKLog -Level ERROR -Message "FAILED: $($item.App) - $($item.Detail)"
    }

    $csv = [IO.Path]::ChangeExtension($sync.LogFile, ".csv")
    $results | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
    Write-WAKLog -Message "Results saved to $csv"

    return $results
}
