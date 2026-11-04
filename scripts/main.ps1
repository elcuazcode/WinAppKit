
# ---------------------------------------------------------------------------------------------
# Window
# ---------------------------------------------------------------------------------------------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$sync.LogQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()

[xml]$xaml = $inputXML
$reader = [System.Xml.XmlNodeReader]::new($xaml)
try {
    $sync.Window = [Windows.Markup.XamlReader]::Load($reader)
} catch {
    Write-Host "Unable to load the interface: $($_.Exception.Message)" -ForegroundColor Red
    return
}

$xaml.SelectNodes("//*[@*[local-name()='Name']]") | ForEach-Object {
    $name = $_.Attributes | Where-Object { $_.LocalName -eq "Name" } | Select-Object -ExpandProperty Value
    $sync[$name] = $sync.Window.FindName($name)
}

$sync.Window.Title = "WinAppKit $($sync.Version)"
$sync.HeaderSubtitle.Text = "Windows app installer  |  v$($sync.Version)"
$sync.HeaderDevice.Text = $env:COMPUTERNAME
$sync.ActionButtons = @($sync.BtnInstallStandard, $sync.BtnInstallSelected, $sync.BtnSelectStandard, $sync.BtnSelectAll, $sync.BtnClear)

Initialize-WAKAppList

# ---------------------------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------------------------
$sync.BtnInstallStandard.Add_Click({
    $preset = $sync.configs.presets.Standard
    Set-WAKSelection -Keys $preset.apps
    Start-WAKInstallJob -Keys @($preset.apps) -Title "Install $($preset.content)"
})

$sync.BtnInstallSelected.Add_Click({
    Start-WAKInstallJob -Keys @(Get-WAKSelectedKeys) -Title "Install selected apps"
})

$sync.BtnSelectStandard.Add_Click({ Set-WAKSelection -Keys $sync.configs.presets.Standard.apps })
$sync.BtnSelectAll.Add_Click({ Set-WAKSelection -All })
$sync.BtnClear.Add_Click({ Set-WAKSelection -None })

$sync.SearchBox.Add_TextChanged({
    $sync.SearchHint.Visibility = if ($sync.SearchBox.Text) { "Collapsed" } else { "Visible" }
    Set-WAKAppFilter -Text $sync.SearchBox.Text
})

$sync.BtnOpenLogs.Add_Click({ Start-Process explorer.exe -ArgumentList "`"$($sync.LogDir)`"" })

$sync.BtnRefreshInfo.Add_Click({ Start-WAKSystemInfo })
$sync.BtnCopyInfo.Add_Click({
    if ($sync.SystemInfo) {
        [System.Windows.Clipboard]::SetText((ConvertTo-WAKSystemInfoText))
        $sync.InfoStatus.Text = "Copied to clipboard."
    }
})
$sync.BtnExportInfo.Add_Click({ Export-WAKSystemInfo })

$sync.Window.Add_Closing({
    param($sender, $e)
    if ($sync.Busy) {
        $answer = [System.Windows.MessageBox]::Show("An installation is still running. Closing now can leave an app half installed. Close anyway?", "WinAppKit", "YesNo", "Warning")
        if ($answer -ne "Yes") { $e.Cancel = $true }
    }
})

$timer = [System.Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(250)
$timer.Add_Tick({ Update-WAKUiTick })
$timer.Start()

$sync.Window.Add_ContentRendered({ Start-WAKSystemInfo })

Write-WAKLog -Message "WinAppKit $($sync.Version) started on $env:COMPUTERNAME as $env:USERDOMAIN\$env:USERNAME."

[void]$sync.Window.ShowDialog()

# ---------------------------------------------------------------------------------------------
# Cleanup
# ---------------------------------------------------------------------------------------------
$timer.Stop()
foreach ($job in @($sync.Runspaces)) {
    if ($job) {
        $job.PowerShell.Stop()
        $job.PowerShell.Runspace.Dispose()
        $job.PowerShell.Dispose()
    }
}
Write-Host "WinAppKit closed. Log: $($sync.LogFile)"
