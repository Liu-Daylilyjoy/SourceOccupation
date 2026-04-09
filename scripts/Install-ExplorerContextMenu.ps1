Set-StrictMode -Version 3.0
$ErrorActionPreference = "Stop"

$launcherPath = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "Open-FileLockInspector.ps1")).Path
$powershellPath = Join-Path -Path $env:WINDIR -ChildPath "System32\WindowsPowerShell\v1.0\powershell.exe"
$commandValue = '"' + $powershellPath + '" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $launcherPath + '" -TargetPath "%1"'
$targetClasses = @("*", "Directory")

function Set-ContextMenuRegistration {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetClass
    )

    $menuKeyPath = "Software\Classes\$TargetClass\shell\SourceOccupation.FileLockInspector"
    $commandKeyPath = $menuKeyPath + "\command"

    $menuKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($menuKeyPath)
    $commandKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($commandKeyPath)

    try {
        $menuKey.SetValue("", "Show programs using this item", [Microsoft.Win32.RegistryValueKind]::String)
        $menuKey.SetValue("Icon", $powershellPath, [Microsoft.Win32.RegistryValueKind]::String)
        $menuKey.SetValue("MultiSelectModel", "Single", [Microsoft.Win32.RegistryValueKind]::String)
        $commandKey.SetValue("", $commandValue, [Microsoft.Win32.RegistryValueKind]::String)
    }
    finally {
        if ($null -ne $commandKey) {
            $commandKey.Dispose()
        }

        if ($null -ne $menuKey) {
            $menuKey.Dispose()
        }
    }
}

foreach ($targetClass in $targetClasses) {
    Set-ContextMenuRegistration -TargetClass $targetClass
}

Write-Output "Explorer context menu installed."
Write-Output "Menu path: file or folder right click -> Show programs using this item"
