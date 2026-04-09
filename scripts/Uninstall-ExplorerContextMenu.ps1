Set-StrictMode -Version 3.0
$ErrorActionPreference = "Stop"

$targetClasses = @("*", "Directory")
$removedCount = 0

foreach ($targetClass in $targetClasses) {
    $menuKeyPath = "Software\Classes\$targetClass\shell\SourceOccupation.FileLockInspector"
    $existingKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($menuKeyPath)

    if ($null -eq $existingKey) {
        continue
    }

    $existingKey.Dispose()
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($menuKeyPath, $false)
    $removedCount++
}

if ($removedCount -gt 0) {
    Write-Output "Explorer context menu removed."
}
else {
    Write-Output "Explorer context menu was not installed."
}
