param(
    [Parameter()]
    [string]$TargetPath,

    [Parameter()]
    [switch]$NoUi,

    [Parameter()]
    [ValidateSet("Table", "Json")]
    [string]$OutputFormat = "Table"
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = "Stop"

try {
    $modulePath = Join-Path -Path $PSScriptRoot -ChildPath "..\src\FileLockInspector\FileLockInspector.psm1"
    Import-Module $modulePath -Force

    if ([string]::IsNullOrWhiteSpace($TargetPath)) {
        throw "Please pass the file path with -TargetPath."
    }

    if ($NoUi) {
        $rows = @(Get-LockingProcessInfo -LiteralPath $TargetPath)

        if ($OutputFormat -eq "Json") {
            $rows | ConvertTo-Json -Depth 4
            return
        }

        if ($rows.Count -eq 0) {
            Write-Output "No locking process was found."
            return
        }

        $rows |
            Select-Object ProcessId, ProcessName, ApplicationName, ApplicationType, MatchSource, MatchCount, MatchedPath, ServiceShortName, ExecutablePath, WindowTitle |
            Format-Table -AutoSize

        return
    }

    Show-FileLockInspectorWindow -TargetPath $TargetPath
}
catch {
    $message = $_.Exception.Message

    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            "File Lock Inspector failed to start.`r`n`r`n$message",
            "File Lock Inspector",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    }
    catch {
    }

    throw
}
