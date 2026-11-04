function Update-WAKUiTick {
    <#
    .SYNOPSIS
        Runs on the UI thread every few hundred milliseconds and applies what the workers recorded
    #>

    $line = $null
    $appended = $false
    while ($sync.LogQueue.TryDequeue([ref]$line)) {
        $sync.LogBox.AppendText("$line`r`n")
        $appended = $true
    }
    if ($appended) { $sync.LogBox.ScrollToEnd() }

    if ($sync.Busy) {
        $sync.ProgressBar.Maximum = [math]::Max($sync.ProgressMaximum, 1)
        $sync.ProgressBar.Value = $sync.ProgressValue
        if ($sync.ProgressStatus) { $sync.StatusText.Text = $sync.ProgressStatus }
    }

    if ($sync.InstallDone) {
        $sync.InstallDone = $false
        Complete-WAKInstallJob
    }

    if ($sync.InfoDone) {
        $sync.InfoDone = $false
        Complete-WAKSystemInfo
    }
}
