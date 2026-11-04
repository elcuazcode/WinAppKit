function Update-WAKPath {
    <#
    .SYNOPSIS
        Adds PATH entries persisted by installers to the current process

    .DESCRIPTION
        Installers such as Chocolatey and Scoop extend PATH for new processes only. Entries are
        appended rather than replaced so nothing this session added earlier is lost.
    #>

    $existing = $env:PATH -split ';' | Where-Object { $_ }
    $persisted = @(
        [Environment]::GetEnvironmentVariable("Path", "Machine")
        [Environment]::GetEnvironmentVariable("Path", "User")
    ) -join ';' -split ';' | Where-Object { $_ }

    $missing = $persisted | Where-Object { $existing -notcontains $_ }
    if ($missing) {
        $env:PATH = (@($existing) + @($missing)) -join ';'
    }
}
