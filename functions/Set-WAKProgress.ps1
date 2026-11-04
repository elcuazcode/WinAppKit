function Set-WAKProgress {
    <#
    .SYNOPSIS
        Records progress for the window's timer to display. Safe to call from any thread.
    #>
    param(
        [double]$Value,
        [double]$Maximum = 100,
        [string]$Status
    )

    $sync.ProgressMaximum = $Maximum
    $sync.ProgressValue = $Value
    if ($Status) { $sync.ProgressStatus = $Status }
}
