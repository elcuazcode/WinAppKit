function Write-WAKLog {
    <#
    .SYNOPSIS
        Writes one line to the log file, the console and, when the window is open, the UI log box
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [ValidateSet("INFO", "WARN", "ERROR", "OK")]
        [string]$Level = "INFO"
    )

    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message

    if ($sync.LogFile) {
        Add-Content -Path $sync.LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    }

    $color = switch ($Level) {
        "ERROR" { "Red" }
        "WARN"  { "Yellow" }
        "OK"    { "Green" }
        default { "Gray" }
    }
    Write-Host $line -ForegroundColor $color

    # Called from the install runspace as well, so the UI is never touched here: the window's
    # timer drains this queue on the UI thread
    if ($sync.LogQueue) {
        $sync.LogQueue.Enqueue($line)
    }
}
