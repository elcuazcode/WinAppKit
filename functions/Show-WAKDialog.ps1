function Show-WAKDialog {
    <#
    .SYNOPSIS
        Shows a modal message and returns "Yes", "No" or "OK"

    .DESCRIPTION
        Replaces MessageBox, whose buttons follow the Windows display language. Closing the
        window or pressing Esc counts as "No" (or "OK" when that is the only button).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [string]$Title = "WinAppKit",

        [ValidateSet("OK", "YesNo")]
        [string]$Buttons = "OK",

        [ValidateSet("Information", "Question", "Warning", "Error")]
        [string]$Kind = "Information"
    )

    $converter = [System.Windows.Media.BrushConverter]::new()

    $dialog = [System.Windows.Window]::new()
    $dialog.Title = "WinAppKit"
    $dialog.Resources.MergedDictionaries.Add($sync.Window.Resources)
    $dialog.Background = $sync.Window.FindResource("Panel")
    $dialog.Foreground = $sync.Window.Foreground
    $dialog.FontFamily = $sync.Window.FontFamily
    $dialog.FontSize = $sync.Window.FontSize
    $dialog.Width = 560
    $dialog.SizeToContent = "Height"
    $dialog.MaxHeight = 720
    $dialog.ResizeMode = "NoResize"
    $dialog.ShowInTaskbar = $false
    if ($sync.Window.IsVisible) {
        $dialog.Owner = $sync.Window
        $dialog.WindowStartupLocation = "CenterOwner"
    } else {
        $dialog.WindowStartupLocation = "CenterScreen"
    }

    $panel = [System.Windows.Controls.DockPanel]::new()
    $panel.Margin = "20,16,20,16"

    $heading = [System.Windows.Controls.TextBlock]::new()
    $heading.Text = $Title
    $heading.FontSize = 16
    $heading.FontWeight = "SemiBold"
    $heading.Margin = "0,0,0,10"
    $heading.Foreground = switch ($Kind) {
        "Warning" { $sync.Window.FindResource("StandardText") }
        "Error"   { $converter.ConvertFromString("#FFF07070") }
        default   { $sync.Window.FindResource("AccentText") }
    }
    [System.Windows.Controls.DockPanel]::SetDock($heading, "Top")
    [void]$panel.Children.Add($heading)

    $row = [System.Windows.Controls.StackPanel]::new()
    $row.Orientation = "Horizontal"
    $row.HorizontalAlignment = "Right"
    $row.Margin = "0,16,0,0"
    [System.Windows.Controls.DockPanel]::SetDock($row, "Bottom")
    $labels = if ($Buttons -eq "YesNo") { "Yes", "No" } else { , "OK" }
    foreach ($label in $labels) {
        $button = [System.Windows.Controls.Button]::new()
        $button.Content = $label
        $button.MinWidth = 90
        $button.IsDefault = $label -ne "No"
        $button.IsCancel = $label -ne "Yes"
        if ($label -ne "No") { $button.Style = $sync.Window.FindResource("PrimaryButton") }
        $button.Add_Click({
            param($sender, $e)
            $window = [System.Windows.Window]::GetWindow($sender)
            $window.Tag = $sender.Content
            $window.Close()
        })
        [void]$row.Children.Add($button)
    }
    [void]$panel.Children.Add($row)

    $text = [System.Windows.Controls.TextBlock]::new()
    $text.Text = $Message
    $text.TextWrapping = "Wrap"
    $scroll = [System.Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility = "Auto"
    $scroll.Content = $text
    [void]$panel.Children.Add($scroll)

    $dialog.Content = $panel
    [void]$dialog.ShowDialog()

    if ($dialog.Tag) { return $dialog.Tag }
    if ($Buttons -eq "YesNo") { return "No" }
    return "OK"
}
