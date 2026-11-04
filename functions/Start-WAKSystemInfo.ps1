function Start-WAKSystemInfo {
    <#
    .SYNOPSIS
        Collects system information in the background (some queries take several seconds)
    #>

    if ($sync.InfoLoading) { return }
    $sync.InfoLoading = $true
    $sync.InfoStatus.Text = "Collecting system information..."
    $sync.BtnRefreshInfo.IsEnabled = $false

    Start-WAKRunspace -ScriptBlock {
        try {
            $sync.SystemInfo = @(Get-WAKSystemInfo)
        } catch {
            Write-WAKLog -Level ERROR -Message "System information failed: $($_.Exception.Message)"
            $sync.SystemInfo = @()
        }
        $sync.InfoDone = $true
    }
}

function Complete-WAKSystemInfo {
    <#
    .SYNOPSIS
        Shows the collected rows and fills the header. Runs on the UI thread.
    #>

    $sync.InfoLoading = $false
    $sync.BtnRefreshInfo.IsEnabled = $true
    $sync.InfoGrid.ItemsSource = $sync.SystemInfo
    $sync.InfoStatus.Text = "Updated " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss")

    $type = ($sync.SystemInfo | Where-Object Property -eq "Type").Value
    $edition = ($sync.SystemInfo | Where-Object Property -eq "Edition").Value
    $version = ($sync.SystemInfo | Where-Object Property -eq "Version").Value
    $build = ($sync.SystemInfo | Where-Object Property -eq "Build").Value
    $sync.HeaderDevice.Text = "$env:COMPUTERNAME  |  $type`n$edition $version (build $build)"
}

function ConvertTo-WAKSystemInfoText {
    $lines = @(
        "WinAppKit - System Information"
        "Computer: $env:COMPUTERNAME"
        "Collected: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        ""
    )
    foreach ($group in ($sync.SystemInfo | Group-Object Section)) {
        $lines += "[$($group.Name)]"
        foreach ($row in $group.Group) {
            $lines += "  {0,-30} {1}" -f $row.Property, $row.Value
        }
        $lines += ""
    }
    return ($lines -join "`r`n")
}

function Export-WAKSystemInfo {
    if (-not $sync.SystemInfo) { return }

    $dialog = [Microsoft.Win32.SaveFileDialog]::new()
    $dialog.FileName = "SystemInfo_{0}_{1}.txt" -f $env:COMPUTERNAME, (Get-Date -Format "yyyy-MM-dd")
    $dialog.Filter = "Text file (*.txt)|*.txt|CSV file (*.csv)|*.csv"
    $dialog.InitialDirectory = [Environment]::GetFolderPath("Desktop")
    if (-not $dialog.ShowDialog()) { return }

    if ($dialog.FileName -like "*.csv") {
        $sync.SystemInfo | Export-Csv -Path $dialog.FileName -NoTypeInformation -Encoding UTF8
    } else {
        ConvertTo-WAKSystemInfoText | Set-Content -Path $dialog.FileName -Encoding UTF8
    }
    $sync.InfoStatus.Text = "Saved to $($dialog.FileName)"
}
