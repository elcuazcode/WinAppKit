function Initialize-WAKAppList {
    <#
    .SYNOPSIS
        Builds one card per category with a checkbox per app, in catalog order
    #>

    $panel = $sync.AppPanel
    $panel.Children.Clear()
    $sync.CheckBoxes = @{}
    $sync.CategoryCards = @{}

    $standard = @($sync.configs.presets.Standard.apps)
    $converter = [System.Windows.Media.BrushConverter]::new()

    $byCategory = [ordered]@{}
    foreach ($property in $sync.configs.applications.PSObject.Properties) {
        $category = $property.Value.category
        if (-not $byCategory.Contains($category)) { $byCategory[$category] = [System.Collections.Generic.List[object]]::new() }
        $byCategory[$category].Add($property)
    }

    foreach ($category in $byCategory.Keys) {
        $card = [System.Windows.Controls.Border]::new()
        $card.Background = $converter.ConvertFromString("#FF242930")
        $card.BorderBrush = $converter.ConvertFromString("#FF2C323A")
        $card.BorderThickness = 1
        $card.CornerRadius = 8
        $card.Padding = "14,10"
        $card.Margin = "0,0,12,12"
        $card.Width = 256
        $card.VerticalAlignment = "Top"

        $stack = [System.Windows.Controls.StackPanel]::new()
        $header = [System.Windows.Controls.TextBlock]::new()
        $header.Text = $category
        $header.FontWeight = "SemiBold"
        $header.FontSize = 14
        $header.Margin = "0,0,0,6"
        $header.Foreground = $converter.ConvertFromString("#FFC3CAD3")
        [void]$stack.Children.Add($header)

        foreach ($property in $byCategory[$category]) {
            $app = $property.Value

            $label = [System.Windows.Controls.StackPanel]::new()
            $label.Orientation = "Horizontal"
            $name = [System.Windows.Controls.TextBlock]::new()
            $name.Text = $app.content
            [void]$label.Children.Add($name)
            if ($standard -contains $property.Name) {
                $badge = [System.Windows.Controls.TextBlock]::new()
                $badge.Text = "STANDARD"
                $badge.FontSize = 9
                $badge.FontWeight = "Bold"
                $badge.Margin = "8,2,0,0"
                $badge.Foreground = $sync.Window.FindResource("StandardText")
                [void]$label.Children.Add($badge)
            }

            $checkBox = [System.Windows.Controls.CheckBox]::new()
            $checkBox.Content = $label
            $checkBox.Tag = $property.Name
            $source = if ($app.script) { "script" } elseif ($app.winget -ne "na") { "winget: $($app.winget)" } else { "choco: $($app.choco)" }
            $checkBox.ToolTip = "$($app.description)`n`nSource: $source`n$($app.link)"
            $checkBox.Add_Checked({ Update-WAKActionButton })
            $checkBox.Add_Unchecked({ Update-WAKActionButton })
            [void]$stack.Children.Add($checkBox)

            $sync.CheckBoxes[$property.Name] = $checkBox
        }

        $card.Child = $stack
        [void]$panel.Children.Add($card)
        $sync.CategoryCards[$category] = $card
    }

    Update-WAKActionButton
}

function Update-WAKActionButton {
    <#
    .SYNOPSIS
        Sets the text, state and colors that depend on the selection and on a running install
    #>

    $count = 0
    foreach ($checkBox in $sync.CheckBoxes.Values) {
        $checkBox.IsEnabled = -not $sync.Busy
        $name = $checkBox.Content.Children[0]
        if ($checkBox.IsChecked) {
            $count++
            $name.Foreground = $sync.Window.FindResource("AccentText")
        } else {
            $name.ClearValue([System.Windows.Controls.TextBlock]::ForegroundProperty)
        }
    }

    foreach ($button in $sync.ActionButtons) {
        $button.IsEnabled = -not $sync.Busy
    }

    $preset = $sync.configs.presets.Standard
    $sync.BtnSelectStandard.Content = "Select $($preset.content)"
    $sync.BtnInstallStandard.Content = "Install $($preset.content) ($(@($preset.apps).Count))"
    $sync.BtnInstallSelected.Content = "Install Selected Apps ($count)"
    if ($count -eq 0) { $sync.BtnInstallSelected.IsEnabled = $false }
    if ($sync.Busy -and $sync.ActiveButton) { $sync.ActiveButton.Content = "Installing..." }
}

function Get-WAKSelectedKeys {
    # Catalog order, so the confirmation list reads the same way as the screen
    foreach ($property in $sync.configs.applications.PSObject.Properties) {
        if ($sync.CheckBoxes[$property.Name].IsChecked) { $property.Name }
    }
}

function Set-WAKSelection {
    param([string[]]$Keys, [switch]$All, [switch]$None)

    foreach ($entry in $sync.CheckBoxes.GetEnumerator()) {
        $entry.Value.IsChecked = if ($All) { $true } elseif ($None) { $false } else { $Keys -contains $entry.Key }
    }
}

function Set-WAKAppFilter {
    param([string]$Text)

    $Text = $Text.Trim()
    foreach ($category in $sync.CategoryCards.Keys) {
        $card = $sync.CategoryCards[$category]
        $visible = 0
        foreach ($child in $card.Child.Children) {
            if ($child -isnot [System.Windows.Controls.CheckBox]) { continue }
            $app = $sync.configs.applications.($child.Tag)
            $match = [string]::IsNullOrEmpty($Text) -or $app.content -like "*$Text*" -or $app.description -like "*$Text*" -or $category -like "*$Text*"
            $child.Visibility = if ($match) { "Visible" } else { "Collapsed" }
            if ($match) { $visible++ }
        }
        $card.Visibility = if ($visible -gt 0) { "Visible" } else { "Collapsed" }
    }
}
