function Start-WAKRunspace {
    <#
    .SYNOPSIS
        Runs a script block in a background runspace so the window stays responsive

    .DESCRIPTION
        The runspace receives every *-WAK* function and the shared $sync table. UI changes from
        inside it must go through $sync.Window.Dispatcher.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock,

        [object[]]$ArgumentList = @()
    )

    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    Get-ChildItem function: | Where-Object { $_.Name -like "*-WAK*" } | ForEach-Object {
        $iss.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new($_.Name, $_.Definition))
    }
    $iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new("sync", $sync, $null))

    $runspace = [runspacefactory]::CreateRunspace($iss)
    $runspace.ApartmentState = "STA"
    $runspace.ThreadOptions = "ReuseThread"
    $runspace.Open()

    $powershell = [powershell]::Create()
    $powershell.Runspace = $runspace
    # The runspace runs in the Windows display language; error messages must stay in English. The
    # language is reset on every call, so it is set in the same script that does the work.
    [void]$powershell.AddScript("[Threading.Thread]::CurrentThread.CurrentUICulture = 'en-US'; & { $ScriptBlock } @args")
    foreach ($argument in $ArgumentList) {
        [void]$powershell.AddArgument($argument)
    }

    if (-not $sync.Runspaces) {
        $sync.Runspaces = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
    }
    [void]$sync.Runspaces.Add([pscustomobject]@{ PowerShell = $powershell; Handle = $powershell.BeginInvoke() })
}
