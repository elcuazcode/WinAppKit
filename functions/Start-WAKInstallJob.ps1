function Start-WAKInstallJob {
    <#
    .SYNOPSIS
        Confirms the selection with the user and runs the installation in the background
    #>
    param(
        [string[]]$Keys,
        [string]$Title = "Install selected apps",
        $Button
    )

    if ($sync.Busy) { return }
    if (-not $Keys -or $Keys.Count -eq 0) {
        $null = Show-WAKDialog -Message "No apps are selected."
        return
    }

    $names = $Keys | ForEach-Object { " - " + $sync.configs.applications.$_.content }
    $message = "The following $($Keys.Count) item(s) will be installed:`n`n" + ($names -join "`n")
    $kind = "Question"

    # The standard button installs its own list, not the checked apps
    $selected = @(Get-WAKSelectedKeys)
    if ($selected.Count -and (Compare-Object $selected $Keys)) {
        $message = "The $($selected.Count) app(s) you checked will be replaced by this list. To install only what you checked, answer No and click Install Selected Apps.`n`n$message"
        $kind = "Warning"
    }

    $wsl = @($Keys | Where-Object { $sync.configs.applications.$_.restart } | ForEach-Object { $sync.configs.applications.$_.content })
    if ($wsl.Count) {
        $message += "`n`nOn a computer without WSL, $($wsl -join ' and ') need a restart and a second run of WinAppKit. You will be asked before restarting."
    }
    $message += "`n`nKeep the computer on and connected until the summary appears. Continue?"

    if ((Show-WAKDialog -Title $Title -Message $message -Buttons YesNo -Kind $kind) -ne "Yes") { return }

    Set-WAKSelection -Keys $Keys
    $sync.ActiveButton = $Button
    Set-WAKBusy -Busy $true
    $sync.InstallResults = $null
    $sync.InstallDone = $false

    # The worker only writes to $sync; Update-WAKUiTick picks the results up on the UI thread
    Start-WAKRunspace -ArgumentList (, $Keys) -ScriptBlock {
        param($keys)
        try {
            $sync.InstallResults = @(Invoke-WAKInstall -Keys $keys)
        } catch {
            Write-WAKLog -Level ERROR -Message "Installation stopped: $($_.Exception.Message)"
            $sync.InstallResults = @()
        }
        $sync.InstallDone = $true
    }
}

function Complete-WAKInstallJob {
    <#
    .SYNOPSIS
        Shows the summary and offers a restart. Runs on the UI thread.
    #>

    $results = @($sync.InstallResults)
    Set-WAKBusy -Busy $false

    $succeeded = @($results | Where-Object Outcome -eq "Succeeded")
    $skipped = @($results | Where-Object Outcome -eq "Skipped")
    $pending = @($results | Where-Object Outcome -eq "Pending")
    $failed = @($results | Where-Object Outcome -eq "Failed")
    $restart = @($results | Where-Object Restart).Count -gt 0

    $sync.StatusText.Text = "Finished: $($succeeded.Count) installed, $($skipped.Count) already present, $($pending.Count) pending restart, $($failed.Count) failed."

    $summary = "Installed: $($succeeded.Count)`nAlready present: $($skipped.Count)`nPending restart: $($pending.Count)`nFailed: $($failed.Count)"
    if ($pending.Count) {
        $names = @($pending | ForEach-Object { $_.App }) -join " and "
        $sync.StatusText.Text += " After the restart, run WinAppKit again to install $names."
        $summary += "`n`nNOT INSTALLED YET: $names`n 1. Restart the computer.`n 2. Run WinAppKit again.`n 3. Check $names and click Install Selected Apps."
    }
    if ($failed.Count) {
        $summary += "`n`nFailed items:`n" + (($failed | ForEach-Object { " - $($_.App): $($_.Detail)" }) -join "`n")
        $summary += "`n`nSend the logs in $($sync.LogDir) to your IT team."
    }

    if ($restart) {
        $summary += "`n`nA restart is required to finish (WSL or an installer requested it). Restart now?"
        $kind = if ($failed.Count) { "Error" } else { "Warning" }
        if ((Show-WAKDialog -Title "Installation finished" -Message $summary -Buttons YesNo -Kind $kind) -eq "Yes") {
            Write-WAKLog -Message "Restart requested by the user."
            Restart-Computer -Force
        }
    } else {
        $summary += "`n`nRestarting the computer is recommended to finish setting up the installed apps."
        $kind = if ($failed.Count) { "Error" } else { "Information" }
        $null = Show-WAKDialog -Title "Installation finished" -Message $summary -Kind $kind
    }
}

function Set-WAKBusy {
    param([bool]$Busy)

    $sync.Busy = $Busy
    Update-WAKActionButton
}
