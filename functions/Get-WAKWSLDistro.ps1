function Get-WAKWSLDistro {
    <#
    .SYNOPSIS
        Returns the names of the WSL distributions registered for the current user

    .DESCRIPTION
        Reads the registry instead of running "wsl --list". On a computer without WSL that command
        took about 60 seconds to return. State 1 is a finished install; other values are
        distributions still being installed or removed.
    #>

    Get-ChildItem "HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss" -ErrorAction SilentlyContinue |
        Get-ItemProperty -ErrorAction SilentlyContinue |
        Where-Object { $_.DistributionName -and $_.State -eq 1 } |
        Select-Object -ExpandProperty DistributionName
}
