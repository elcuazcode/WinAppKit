function Start-WAKInstallJob {
    <#
    .SYNOPSIS
        Confirms the selection with the user and runs the installation in the background
    #>
    param(
        [string[]]$Keys,
        [string]$Title = "Install selected apps"
    )

    if ($sync.Busy) { return }
    if (-not $Keys -or $Keys.Count -eq 0) {
        [System.Windows.MessageBox]::Show("No apps are selected.", "WinAppKit", "OK", "Information") | Out-Null
        return
    }

    $names = $Keys | ForEach-Object { " - " + $sync.configs.applications.$_.content }
    $message = "$Title`n`nThe following $($Keys.Count) item(s) will be installed:`n`n" + ($names -join "`n")
    if ($Keys | Where-Object { $sync.configs.applications.$_.restart }) {
        $message += "`n`nWSL is installed last and normally requires a restart. You will be asked before restarting."
    }
    $message += "`n`nKeep the computer on and connected until the summary appears. Continue?"

    $answer = [System.Windows.MessageBox]::Show($message, "WinAppKit", "YesNo", "Question")
    if ($answer -ne "Yes") { return }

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
        $summary += "`n`nPending restart:`n" + (($pending | ForEach-Object { " - $($_.App): $($_.Detail)" }) -join "`n")
    }
    if ($failed.Count) {
        $summary += "`n`nFailed items:`n" + (($failed | ForEach-Object { " - $($_.App): $($_.Detail)" }) -join "`n")
        $summary += "`n`nSend the logs in $($sync.LogDir) to your IT team."
    }

    if ($restart) {
        $summary += "`n`nA restart is required to finish (WSL or an installer requested it). Restart now?"
        $answer = [System.Windows.MessageBox]::Show($summary, "Installation finished", "YesNo", "Warning")
        if ($answer -eq "Yes") {
            Write-WAKLog -Message "Restart requested by the user."
            Restart-Computer -Force
        }
    } else {
        $summary += "`n`nRestarting the computer is recommended to finish setting up the installed apps."
        $icon = if ($failed.Count) { "Warning" } else { "Information" }
        [System.Windows.MessageBox]::Show($summary, "Installation finished", "OK", $icon) | Out-Null
    }
}

function Set-WAKBusy {
    param([bool]$Busy)

    $sync.Busy = $Busy
    foreach ($button in $sync.ActionButtons) {
        $button.IsEnabled = -not $Busy
    }
    foreach ($checkBox in $sync.CheckBoxes.Values) {
        $checkBox.IsEnabled = -not $Busy
    }
}
