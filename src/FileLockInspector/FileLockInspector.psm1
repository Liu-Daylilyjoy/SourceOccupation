Set-StrictMode -Version 3.0

function Import-RestartManagerInterop {
    [CmdletBinding()]
    param()

    if ("SourceOccupation.FileLockInspector.RestartManagerInterop" -as [type]) {
        return
    }

    $interopPath = Join-Path -Path $PSScriptRoot -ChildPath "RestartManagerInterop.cs"

    if (-not (Test-Path -LiteralPath $interopPath)) {
        throw "Restart Manager interop source file was not found: $interopPath"
    }

    Add-Type -Path $interopPath
}

function Get-ProcessSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int]$ProcessId
    )

    $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue

    if ($null -eq $process) {
        return [pscustomobject]@{
            ProcessName    = ""
            WindowTitle    = ""
            ExecutablePath = ""
            StartTime      = $null
        }
    }

    $windowTitle = ""
    $executablePath = ""
    $startTime = $null

    try {
        $windowTitle = $process.MainWindowTitle
    }
    catch {
    }

    try {
        if ($process.Path) {
            $executablePath = $process.Path
        }
        elseif ($process.MainModule) {
            $executablePath = $process.MainModule.FileName
        }
    }
    catch {
    }

    try {
        $startTime = $process.StartTime
    }
    catch {
    }

    return [pscustomobject]@{
        ProcessName    = $process.ProcessName
        WindowTitle    = $windowTitle
        ExecutablePath = $executablePath
        StartTime      = $startTime
    }
}

function Write-QueryProgressState {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$ProgressStatePath,

        [Parameter(Mandatory = $true)]
        [string]$Phase,

        [Parameter()]
        [int]$CompletedCount = 0,

        [Parameter()]
        [int]$TotalCount = 0,

        [Parameter()]
        [string]$CurrentPath = ""
    )

    if ([string]::IsNullOrWhiteSpace($ProgressStatePath)) {
        return
    }

    $payload = [pscustomobject]@{
        Phase          = $Phase
        CompletedCount = $CompletedCount
        TotalCount     = $TotalCount
        CurrentPath    = $CurrentPath
        UpdatedAt      = (Get-Date).ToString("o")
    }

    try {
        [System.IO.File]::WriteAllText(
            $ProgressStatePath,
            ($payload | ConvertTo-Json -Compress),
            [System.Text.Encoding]::UTF8)
    }
    catch {
    }
}

function Get-LockingProcessInfo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$LiteralPath,

        [Parameter()]
        [string]$ProgressStatePath
    )

    Import-RestartManagerInterop

    $item = Get-Item -LiteralPath $LiteralPath -ErrorAction Stop
    $resolvedPath = $item.FullName
    $candidatePaths = @($resolvedPath)
    $rawRecords = @()

    Write-QueryProgressState -ProgressStatePath $ProgressStatePath -Phase "Preparing" -CurrentPath $resolvedPath

    if ($item.PSIsContainer) {
        $candidatePaths = @(Get-ChildItem -LiteralPath $resolvedPath -File -Recurse -Force -ErrorAction SilentlyContinue |
            Select-Object -First 2000 -ExpandProperty FullName)
    }

    if ($candidatePaths.Count -gt 0) {
        Write-QueryProgressState -ProgressStatePath $ProgressStatePath -Phase "Scanning" -TotalCount $candidatePaths.Count -CurrentPath $resolvedPath

        $rawRecords += @(for ($index = 0; $index -lt $candidatePaths.Count; $index++) {
            $candidatePath = $candidatePaths[$index]

            try {
                foreach ($record in [SourceOccupation.FileLockInspector.RestartManagerInterop]::GetLockingProcesses($candidatePath)) {
                    [pscustomobject]@{
                        MatchPath   = $candidatePath
                        MatchSource = "File"
                        Record      = $record
                    }
                }
            }
            catch {
                continue
            }
            finally {
                Write-QueryProgressState `
                    -ProgressStatePath $ProgressStatePath `
                    -Phase "Scanning" `
                    -CompletedCount ($index + 1) `
                    -TotalCount $candidatePaths.Count `
                    -CurrentPath $candidatePath
            }
        })
    }

    if ($item.PSIsContainer) {
        Write-QueryProgressState -ProgressStatePath $ProgressStatePath -Phase "CheckingDirectoryHandles" -CompletedCount $candidatePaths.Count -TotalCount $candidatePaths.Count -CurrentPath $resolvedPath

        try {
            $rawRecords += @([SourceOccupation.FileLockInspector.RestartManagerInterop]::GetDirectoryHandleProcesses($resolvedPath) | ForEach-Object {
                [pscustomobject]@{
                    MatchPath   = $resolvedPath
                    MatchSource = "DirectoryHandle"
                    Record      = $_
                }
            })
        }
        catch {
        }
    }

    Write-QueryProgressState -ProgressStatePath $ProgressStatePath -Phase "Completed" -CompletedCount $candidatePaths.Count -TotalCount $candidatePaths.Count -CurrentPath $resolvedPath

    foreach ($group in ($rawRecords | Group-Object -Property { $_.Record.ProcessId })) {
        $record = $group.Group[0].Record
        $snapshot = Get-ProcessSnapshot -ProcessId $record.ProcessId
        $displayName = $record.ApplicationName

        if ([string]::IsNullOrWhiteSpace($displayName)) {
            $displayName = $snapshot.ProcessName
        }

        $matchedPaths = @($group.Group | Select-Object -ExpandProperty MatchPath -Unique)
        $matchSources = @($group.Group | Select-Object -ExpandProperty MatchSource -Unique)

        [pscustomobject]@{
            TargetPath        = $resolvedPath
            MatchedPath       = ($matchedPaths -join "; ")
            MatchCount        = $matchedPaths.Count
            MatchSource      = ($matchSources -join ", ")
            ProcessId         = $record.ProcessId
            ProcessName       = $snapshot.ProcessName
            ApplicationName   = $displayName
            ApplicationType   = $record.ApplicationType
            ServiceShortName  = $record.ServiceShortName
            WindowTitle       = $snapshot.WindowTitle
            ExecutablePath    = $snapshot.ExecutablePath
            StartTime         = $snapshot.StartTime
            IsRestartable     = $record.IsRestartable
            TerminalSessionId = $record.TerminalSessionId
        }
    }
}

function Convert-LockingProcessInfoToClipboardText {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowEmptyCollection()]
        [object[]]$InputObject
    )

    if ($InputObject.Count -eq 0) {
        return "No locking process was found."
    }

    return ($InputObject |
        Select-Object ProcessId, ProcessName, ApplicationName, ApplicationType, MatchSource, MatchCount, MatchedPath, ServiceShortName, ExecutablePath, WindowTitle |
        Format-Table -AutoSize |
        Out-String).Trim()
}

function Convert-LockingProcessInfoToDataTable {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowEmptyCollection()]
        [object[]]$InputObject
    )

    Add-Type -AssemblyName System.Data

    $table = New-Object System.Data.DataTable "LockingProcesses"

    foreach ($columnDefinition in @(
        @{ Name = "ProcessName"; Type = [string] },
        @{ Name = "ProcessId"; Type = [int] },
        @{ Name = "ApplicationType"; Type = [string] },
        @{ Name = "MatchSource"; Type = [string] },
        @{ Name = "MatchCount"; Type = [int] },
        @{ Name = "ApplicationName"; Type = [string] },
        @{ Name = "MatchedPath"; Type = [string] },
        @{ Name = "ServiceShortName"; Type = [string] },
        @{ Name = "ExecutablePath"; Type = [string] },
        @{ Name = "WindowTitle"; Type = [string] }
    )) {
        $column = New-Object System.Data.DataColumn $columnDefinition.Name, $columnDefinition.Type
        $null = $table.Columns.Add($column)
    }

    foreach ($item in $InputObject) {
        $row = $table.NewRow()
        $row["ProcessName"] = [string]$item.ProcessName
        $row["ProcessId"] = [int]$item.ProcessId
        $row["ApplicationType"] = [string]$item.ApplicationType
        $row["MatchSource"] = if ($null -ne $item.PSObject.Properties["MatchSource"]) { [string]$item.MatchSource } else { "" }
        $row["MatchCount"] = [int]$item.MatchCount
        $row["ApplicationName"] = [string]$item.ApplicationName
        $row["MatchedPath"] = [string]$item.MatchedPath
        $row["ServiceShortName"] = [string]$item.ServiceShortName
        $row["ExecutablePath"] = [string]$item.ExecutablePath
        $row["WindowTitle"] = [string]$item.WindowTitle
        $null = $table.Rows.Add($row)
    }

    return ,$table
}

function Show-FileLockInspectorWindow {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetPath
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Data

    $targetItem = Get-Item -LiteralPath $TargetPath -ErrorAction Stop
    $resolvedPath = $targetItem.FullName
    $modulePath = Join-Path -Path $PSScriptRoot -ChildPath "FileLockInspector.psm1"
    $isDirectory = $targetItem.PSIsContainer

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "File Lock Inspector"
    $form.StartPosition = "CenterScreen"
    $form.Size = New-Object System.Drawing.Size(1180, 640)
    $form.MinimumSize = New-Object System.Drawing.Size(960, 520)
    $form.Font = New-Object System.Drawing.Font("Segoe UI", 9)

    $layout = New-Object System.Windows.Forms.TableLayoutPanel
    $layout.Dock = "Fill"
    $layout.Padding = New-Object System.Windows.Forms.Padding(12)
    $layout.RowCount = 5
    $layout.ColumnCount = 1
    $layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    $layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $form.Controls.Add($layout)

    $titleLabel = New-Object System.Windows.Forms.Label
    $titleLabel.Text = "Processes currently using this item"
    $titleLabel.AutoSize = $true
    $titleLabel.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
    $titleLabel.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
    $layout.Controls.Add($titleLabel, 0, 0)

    $pathPanel = New-Object System.Windows.Forms.TableLayoutPanel
    $pathPanel.Dock = "Fill"
    $pathPanel.AutoSize = $true
    $pathPanel.ColumnCount = 2
    $pathPanel.RowCount = 1
    $pathPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $pathPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    $pathPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $pathPanel.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)
    $layout.Controls.Add($pathPanel, 0, 1)

    $pathLabel = New-Object System.Windows.Forms.Label
    $pathLabel.Text = "Target path:"
    $pathLabel.AutoSize = $false
    $pathLabel.Width = 96
    $pathLabel.Dock = "Fill"
    $pathLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $pathLabel.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 0)
    $pathPanel.Controls.Add($pathLabel, 0, 0)

    $pathTextBox = New-Object System.Windows.Forms.TextBox
    $pathTextBox.ReadOnly = $true
    $pathTextBox.Anchor = "Left, Right"
    $pathTextBox.Margin = New-Object System.Windows.Forms.Padding(0)
    $pathTextBox.MinimumSize = New-Object System.Drawing.Size(0, 24)
    $pathTextBox.Text = $resolvedPath
    $pathPanel.Controls.Add($pathTextBox, 1, 0)

    $queryPanel = New-Object System.Windows.Forms.TableLayoutPanel
    $queryPanel.Dock = "Fill"
    $queryPanel.ColumnCount = 1
    $queryPanel.RowCount = 4
    $queryPanel.Padding = New-Object System.Windows.Forms.Padding(12, 10, 12, 10)
    $queryPanel.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)
    $queryPanel.BackColor = [System.Drawing.Color]::FromArgb(255, 247, 222)
    $queryPanel.Visible = $false
    $layout.Controls.Add($queryPanel, 0, 2)

    $queryTitleLabel = New-Object System.Windows.Forms.Label
    $queryTitleLabel.AutoSize = $true
    $queryTitleLabel.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
    $queryTitleLabel.Text = "Query in progress. Please wait..."
    $queryPanel.Controls.Add($queryTitleLabel, 0, 0)

    $queryProgressBar = New-Object System.Windows.Forms.ProgressBar
    $queryProgressBar.Dock = "Fill"
    $queryProgressBar.Style = "Continuous"
    $queryProgressBar.Minimum = 0
    $queryProgressBar.Maximum = 100
    $queryProgressBar.Value = 0
    $queryProgressBar.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)
    $queryPanel.Controls.Add($queryProgressBar, 0, 1)

    $queryProgressLabel = New-Object System.Windows.Forms.Label
    $queryProgressLabel.AutoSize = $true
    $queryProgressLabel.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)
    $queryProgressLabel.Text = "Preparing file list..."
    $queryPanel.Controls.Add($queryProgressLabel, 0, 2)

    $queryHintLabel = New-Object System.Windows.Forms.Label
    $queryHintLabel.AutoEllipsis = $true
    $queryHintLabel.AutoSize = $false
    $queryHintLabel.Dock = "Fill"
    $queryHintLabel.Height = 32
    $queryHintLabel.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 0)
    $queryHintLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $queryHintLabel.Text = $resolvedPath
    $queryPanel.Controls.Add($queryHintLabel, 0, 3)

    $grid = New-Object System.Windows.Forms.DataGridView
    $grid.Dock = "Fill"
    $grid.ReadOnly = $true
    $grid.AllowUserToAddRows = $false
    $grid.AllowUserToDeleteRows = $false
    $grid.AllowUserToResizeRows = $false
    $grid.AutoGenerateColumns = $false
    $grid.AutoSizeColumnsMode = "Fill"
    $grid.SelectionMode = "FullRowSelect"
    $grid.MultiSelect = $false
    $grid.RowHeadersVisible = $false
    $grid.BackgroundColor = [System.Drawing.Color]::White
    $layout.Controls.Add($grid, 0, 3)

    foreach ($columnDefinition in @(
        @{ Name = "ProcessName"; Header = "Process"; Weight = 16 },
        @{ Name = "ProcessId"; Header = "PID"; Weight = 8 },
        @{ Name = "ApplicationType"; Header = "Type"; Weight = 10 },
        @{ Name = "MatchSource"; Header = "Match source"; Weight = 12 },
        @{ Name = "MatchCount"; Header = "Matches"; Weight = 8 },
        @{ Name = "ApplicationName"; Header = "Application"; Weight = 18 },
        @{ Name = "MatchedPath"; Header = "Matched path"; Weight = 24 },
        @{ Name = "ServiceShortName"; Header = "Service"; Weight = 12 },
        @{ Name = "ExecutablePath"; Header = "Executable"; Weight = 20 },
        @{ Name = "WindowTitle"; Header = "Window title"; Weight = 18 }
    )) {
        $column = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
        $column.DataPropertyName = $columnDefinition.Name
        $column.Name = $columnDefinition.Name
        $column.HeaderText = $columnDefinition.Header
        $column.FillWeight = $columnDefinition.Weight
        $grid.Columns.Add($column) | Out-Null
    }

    $footerPanel = New-Object System.Windows.Forms.FlowLayoutPanel
    $footerPanel.Dock = "Fill"
    $footerPanel.FlowDirection = "LeftToRight"
    $footerPanel.WrapContents = $false
    $footerPanel.AutoSize = $true
    $footerPanel.Margin = New-Object System.Windows.Forms.Padding(0, 12, 0, 0)
    $layout.Controls.Add($footerPanel, 0, 4)

    $refreshButton = New-Object System.Windows.Forms.Button
    $refreshButton.Text = "Refresh"
    $refreshButton.AutoSize = $true
    $footerPanel.Controls.Add($refreshButton)

    $copyButton = New-Object System.Windows.Forms.Button
    $copyButton.Text = "Copy"
    $copyButton.AutoSize = $true
    $footerPanel.Controls.Add($copyButton)

    $stopProcessButton = New-Object System.Windows.Forms.Button
    $stopProcessButton.Text = "Force stop"
    $stopProcessButton.AutoSize = $true
    $stopProcessButton.Enabled = $false
    $footerPanel.Controls.Add($stopProcessButton)

    $showExecutableButton = New-Object System.Windows.Forms.Button
    $showExecutableButton.Text = "Show executable"
    $showExecutableButton.AutoSize = $true
    $showExecutableButton.Enabled = $false
    $footerPanel.Controls.Add($showExecutableButton)

    $closeButton = New-Object System.Windows.Forms.Button
    $closeButton.Text = "Close"
    $closeButton.AutoSize = $true
    $footerPanel.Controls.Add($closeButton)

    $statusLabel = New-Object System.Windows.Forms.Label
    $statusLabel.AutoSize = $true
    $statusLabel.Margin = New-Object System.Windows.Forms.Padding(18, 8, 0, 0)
    $footerPanel.Controls.Add($statusLabel)

    $bindingSource = New-Object System.Windows.Forms.BindingSource
    $state = [pscustomobject]@{
        CurrentJob = $null
        LatestRows = @()
        ProgressStatePath = ""
    }
    $bindingSource.DataSource = (Convert-LockingProcessInfoToDataTable -InputObject @())
    $grid.DataSource = $bindingSource

    $pollTimer = New-Object System.Windows.Forms.Timer
    $pollTimer.Interval = 350

    $getSelectedProcessRow = {
        if ($null -eq $grid.CurrentRow) {
            return $null
        }

        $rowView = $grid.CurrentRow.DataBoundItem -as [System.Data.DataRowView]

        if ($null -eq $rowView) {
            return $null
        }

        return [pscustomobject]@{
            ProcessId       = [int]$rowView.Row["ProcessId"]
            ProcessName     = [string]$rowView.Row["ProcessName"]
            ApplicationName = [string]$rowView.Row["ApplicationName"]
            ExecutablePath  = [string]$rowView.Row["ExecutablePath"]
        }
    }

    $updateActionButtons = {
        $selectedRow = & $getSelectedProcessRow
        $hasSelection = $null -ne $selectedRow

        $stopProcessButton.Enabled = $hasSelection
        $showExecutableButton.Enabled = $hasSelection -and
            -not [string]::IsNullOrWhiteSpace($selectedRow.ExecutablePath) -and
            (Test-Path -LiteralPath $selectedRow.ExecutablePath)
    }

    $setGridRows = {
        param(
            [Parameter()]
            [AllowEmptyCollection()]
            [object[]]$Rows,

            [Parameter()]
            [int]$PreferredRowIndex = 0
        )

        $bindingSource.DataSource = (Convert-LockingProcessInfoToDataTable -InputObject $Rows)
        $grid.ClearSelection()

        if ($grid.Rows.Count -gt 0 -and $grid.Columns.Count -gt 0) {
            if ($PreferredRowIndex -lt 0) {
                $PreferredRowIndex = 0
            }

            if ($PreferredRowIndex -ge $grid.Rows.Count) {
                $PreferredRowIndex = $grid.Rows.Count - 1
            }

            $grid.CurrentCell = $grid.Rows[$PreferredRowIndex].Cells[0]
            $grid.Rows[$PreferredRowIndex].Selected = $true
        }

        & $updateActionButtons
    }

    $removeDeadProcessesFromCurrentRows = {
        param(
            [Parameter()]
            [int]$PreferredRowIndex = 0
        )

        $beforeCount = $state.LatestRows.Count

        $state.LatestRows = @($state.LatestRows | Where-Object {
            $processId = [int]$_.ProcessId

            if ($processId -le 0) {
                return $false
            }

            return $null -ne (Get-Process -Id $processId -ErrorAction SilentlyContinue)
        })

        & $setGridRows -Rows $state.LatestRows -PreferredRowIndex $PreferredRowIndex
        return ($beforeCount - $state.LatestRows.Count)
    }

    $cleanupProgressState = {
        if (-not [string]::IsNullOrWhiteSpace($state.ProgressStatePath) -and (Test-Path -LiteralPath $state.ProgressStatePath)) {
            Remove-Item -LiteralPath $state.ProgressStatePath -Force -ErrorAction SilentlyContinue
        }

        $state.ProgressStatePath = ""
    }

    $updateProgressUi = {
        if ([string]::IsNullOrWhiteSpace($state.ProgressStatePath) -or -not (Test-Path -LiteralPath $state.ProgressStatePath)) {
            return
        }

        try {
            $progressState = [System.IO.File]::ReadAllText($state.ProgressStatePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        }
        catch {
            return
        }

        $totalCount = [int]$progressState.TotalCount
        $completedCount = [int]$progressState.CompletedCount
        $percentage = 0

        if ($totalCount -gt 0) {
            $percentage = [int][Math]::Round(($completedCount * 100.0) / $totalCount)
        }

        if ($percentage -lt 0) {
            $percentage = 0
        }

        if ($percentage -gt 100) {
            $percentage = 100
        }

        $queryProgressBar.Value = $percentage

        if ($progressState.Phase -eq "Preparing") {
            $queryProgressLabel.Text = "Preparing file list..."
            $queryHintLabel.Text = $resolvedPath
            return
        }

        if ($progressState.Phase -eq "CheckingDirectoryHandles") {
            $queryProgressBar.Value = 100
            $queryProgressLabel.Text = "Checking direct directory handles..."
            $queryHintLabel.Text = $resolvedPath
            return
        }

        if ($totalCount -gt 0) {
            $queryProgressLabel.Text = "Scanned $completedCount / $totalCount files ($percentage%)"
        }
        else {
            $queryProgressLabel.Text = "Preparing file list..."
        }

        if (-not [string]::IsNullOrWhiteSpace($progressState.CurrentPath)) {
            $queryHintLabel.Text = $progressState.CurrentPath
        }
        else {
            $queryHintLabel.Text = $resolvedPath
        }
    }

    $cleanupJob = {
        if ($null -eq $state.CurrentJob) {
            return
        }

        try {
            if ($state.CurrentJob.State -eq "Running" -or $state.CurrentJob.State -eq "NotStarted") {
                Stop-Job -Job $state.CurrentJob -ErrorAction SilentlyContinue | Out-Null
            }
        }
        finally {
            Remove-Job -Job $state.CurrentJob -Force -ErrorAction SilentlyContinue | Out-Null
            $state.CurrentJob = $null
        }
    }

    $setIdleState = {
        $form.UseWaitCursor = $false
        $queryPanel.Visible = $false
        $grid.Enabled = $true
        $refreshButton.Enabled = $true
        $copyButton.Enabled = $state.LatestRows.Count -gt 0
        & $updateActionButtons
        $closeButton.Enabled = $true
    }

    $pollTimer.Add_Tick({
        if ($null -eq $state.CurrentJob) {
            $pollTimer.Stop()
            return
        }

        if ($state.CurrentJob.State -eq "Running" -or $state.CurrentJob.State -eq "NotStarted") {
            & $updateProgressUi
            return
        }

        & $updateProgressUi
        $pollTimer.Stop()

        try {
            $rows = @(Receive-Job -Job $state.CurrentJob -ErrorAction Stop)
            $state.LatestRows = $rows
            & $setGridRows -Rows $rows -PreferredRowIndex 0

            if ($state.LatestRows.Count -eq 0) {
                $statusLabel.Text = "No locking process was found."
            }
            else {
                $statusLabel.Text = "$($state.LatestRows.Count) locking process(es) found. Details loaded into the table."
            }
        }
        catch {
            $state.LatestRows = @()
            $bindingSource.DataSource = (Convert-LockingProcessInfoToDataTable -InputObject @())
            $statusLabel.Text = "Query failed."
            [System.Windows.Forms.MessageBox]::Show(
                "Query failed: $($_.Exception.Message)",
                "File Lock Inspector",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        }
        finally {
            & $cleanupJob
            & $cleanupProgressState
            & $setIdleState
        }
    })

    $refreshGrid = {
        try {
            & $cleanupJob
            & $cleanupProgressState

            $state.LatestRows = @()
            & $setGridRows -Rows @() -PreferredRowIndex 0

            $state.ProgressStatePath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("sourceoccupation-progress-" + [Guid]::NewGuid().ToString("N") + ".json")
            $queryProgressBar.Value = 0
            $queryProgressLabel.Text = "Preparing file list..."
            $queryHintLabel.Text = $resolvedPath

            $form.UseWaitCursor = $true
            $queryPanel.Visible = $true
            $grid.Enabled = $false
            $refreshButton.Enabled = $false
            $copyButton.Enabled = $false
            $stopProcessButton.Enabled = $false
            $showExecutableButton.Enabled = $false
            $closeButton.Enabled = $false
            $statusLabel.Text = "Querying..."
            [System.Windows.Forms.Application]::DoEvents()

            $state.CurrentJob = Start-Job -ScriptBlock {
                param($importModulePath, $queryPath, $progressPath)

                Import-Module $importModulePath -Force

                @(Get-LockingProcessInfo -LiteralPath $queryPath -ProgressStatePath $progressPath) |
                    Select-Object `
                        TargetPath, `
                        MatchedPath, `
                        MatchCount, `
                        MatchSource, `
                        ProcessId, `
                        ProcessName, `
                        ApplicationName, `
                        ApplicationType, `
                        ServiceShortName, `
                        WindowTitle, `
                        ExecutablePath, `
                        StartTime, `
                        IsRestartable, `
                        TerminalSessionId
            } -ArgumentList $modulePath, $resolvedPath, $state.ProgressStatePath

            $pollTimer.Start()
        }
        catch {
            & $cleanupJob
            & $cleanupProgressState
            & $setIdleState
            & $setGridRows -Rows @() -PreferredRowIndex 0
            $statusLabel.Text = "Query failed."
            [System.Windows.Forms.MessageBox]::Show(
                "Query failed: $($_.Exception.Message)",
                "File Lock Inspector",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        }
    }

    $refreshButton.Add_Click($refreshGrid)
    $grid.Add_SelectionChanged({
        if (-not $grid.Enabled) {
            return
        }

        & $updateActionButtons
    })
    $copyButton.Add_Click({
        [System.Windows.Forms.Clipboard]::SetText((Convert-LockingProcessInfoToClipboardText -InputObject $state.LatestRows))
        $statusLabel.Text = "Results copied to clipboard."
    })
    $stopProcessButton.Add_Click({
        $selectedRow = & $getSelectedProcessRow

        if ($null -eq $selectedRow) {
            return
        }

        $displayName = $selectedRow.ProcessName

        if ([string]::IsNullOrWhiteSpace($displayName)) {
            $displayName = $selectedRow.ApplicationName
        }

        if ([string]::IsNullOrWhiteSpace($displayName)) {
            $displayName = "PID $($selectedRow.ProcessId)"
        }

        $confirmation = [System.Windows.Forms.MessageBox]::Show(
            "Force stop $displayName (PID $($selectedRow.ProcessId))?`r`n`r`nUnsaved work in that process may be lost.",
            "Confirm force stop",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )

        if ($confirmation -ne [System.Windows.Forms.DialogResult]::Yes) {
            return
        }

        try {
            $selectedIndex = if ($null -ne $grid.CurrentRow) { $grid.CurrentRow.Index } else { 0 }
            Stop-Process -Id $selectedRow.ProcessId -Force -ErrorAction Stop
            $removedCount = & $removeDeadProcessesFromCurrentRows -PreferredRowIndex $selectedIndex

            if ($state.LatestRows.Count -eq 0) {
                $statusLabel.Text = "$displayName was stopped. All exited processes were removed from the current list."
            }
            else {
                $statusLabel.Text = "$displayName was stopped. Removed $removedCount exited process(es). $($state.LatestRows.Count) process(es) remain."
            }
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show(
                "Unable to stop the selected process.`r`n`r`n$($_.Exception.Message)",
                "Force stop failed",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        }
    })
    $showExecutableButton.Add_Click({
        $selectedRow = & $getSelectedProcessRow

        if ($null -eq $selectedRow) {
            return
        }

        if ([string]::IsNullOrWhiteSpace($selectedRow.ExecutablePath) -or -not (Test-Path -LiteralPath $selectedRow.ExecutablePath)) {
            [System.Windows.Forms.MessageBox]::Show(
                "The executable path is unavailable for the selected process.",
                "Executable path unavailable",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
            return
        }

        Start-Process -FilePath "explorer.exe" -ArgumentList "/select,`"$($selectedRow.ExecutablePath)`""
        $statusLabel.Text = "Executable location opened in File Explorer."
    })
    $form.Add_FormClosing({
        $pollTimer.Stop()
        & $cleanupJob
    })
    $closeButton.Add_Click({ $form.Close() })
    $form.Add_Shown($refreshGrid)

    [void]$form.ShowDialog()
}

Export-ModuleMember -Function Get-LockingProcessInfo, Show-FileLockInspectorWindow
