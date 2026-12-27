#Requires -Version 5.1
function Get-DevToolsSelection($Labels, $Options) {
    if ($Options.ContainsKey('Components')) { $selected = @($Options.Components) }
    else { $selected = @($Labels.Keys | Where-Object { $_ -ne 'BuildTools' }) }
    if ($Options.InstallBuildTools -and $selected -notcontains 'BuildTools') { $selected += 'BuildTools' }
    if ($Options.SkipExtras) { $selected = @($selected | Where-Object { $_ -notin @('Development', 'Documents', 'AntigravityCLI') }) }
    if ($Options.SkipAgentEnv) { $selected = @($selected | Where-Object { $_ -ne 'AgentEnv' }) }
    if ($Options.SkipAgentInstructions) { $selected = @($selected | Where-Object { $_ -ne 'AgentInstructions' }) }
    if ($Options.SkipDesktopApps) { $selected = @($selected | Where-Object { $_ -notin @('Claude', 'Codex', 'AntigravityApp') }) }
    $selected | Select-Object -Unique
}

function Select-DevToolsComponents([System.Collections.IDictionary]$Labels, [string[]]$Selected) {
    Show-DevToolsSelector -Labels $Labels -Selected $Selected
}

function Select-DevToolsRemoval([System.Collections.IDictionary]$Labels, [string[]]$Selected, [string[]]$Settings, [string[]]$settingFamilies) {
    Show-DevToolsSelector -Labels $Labels -Selected $Selected -Settings $Settings -SettingFamilies $settingFamilies -Removal
}

function Get-DevToolsDisplayRows($Labels) {
    $groups = [ordered]@{
        'System tools' = 'Development','BuildTools','Documents'
        'Shared environment' = 'SharedCore','AgentEnv','AgentInstructions'
        'Antigravity' = 'AntigravityApp','AntigravityCLI'
        'Claude' = 'Claude','ClaudeCLI'
        'Codex' = 'Codex','CodexCLI'
    }
    foreach ($key in $Labels.Keys) {
        if ($key -notin @($groups.Values | ForEach-Object { $_ })) { throw "Missing display group for $key" }
    }
    foreach ($group in $groups.Keys) {
        foreach ($key in $groups[$group]) {
            if ($Labels.Contains($key)) { [pscustomobject]@{ Group = $group; Key = $key } }
        }
    }
}

function Show-DevToolsSelector($Labels, $Selected, $Settings, $SettingFamilies, [switch]$Removal) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $form = New-Object System.Windows.Forms.Form
    $form.Text = if ($Removal) { 'DevTools Uninstall' } else { 'DevTools Setup' }
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.AutoScaleMode = 'Font'
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $form.ClientSize = New-Object System.Drawing.Size(980, 550)
    $layout = New-Object System.Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'
    $layout.Padding = New-Object System.Windows.Forms.Padding(18)
    $layout.ColumnCount = 1
    $layout.RowCount = 4
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
    [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    $form.Controls.Add($layout)
    $title = New-Object System.Windows.Forms.Label
    $title.Text = if ($Removal) { 'Choose tool families to remove' } else { 'Choose tool families to install or update' }
    $title.Font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
    $title.AutoSize = $true
    $layout.Controls.Add($title, 0, 0)
    $description = New-Object System.Windows.Forms.Label
    $description.Text = "Select Remove settings only for families whose personal configuration should be deleted.`r`nClaude Code CLI and Codex CLI affect only your account. Other user removals apply to all existing accounts."
    if (!$Removal) {
        $description.Text = "Shared uv/Python and cache configuration are always maintained.`r`nClearing a checkbox skips that family for this run."
    }
    $description.AutoSize = $true
    $description.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 12)
    $layout.Controls.Add($description, 0, 1)
    $grid = New-Object System.Windows.Forms.DataGridView
    $grid.Dock = 'Fill'
    $grid.AllowUserToAddRows = $false
    $grid.AllowUserToDeleteRows = $false
    $grid.AllowUserToResizeRows = $false
    $grid.RowHeadersVisible = $false
    $grid.SelectionMode = 'CellSelect'
    $grid.AutoSizeRowsMode = 'AllCells'
    $actionColumn = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
    $actionColumn.HeaderText = if ($Removal) { 'Remove' } else { 'Install' }
    $actionColumn.Width = 82
    $settingsColumn = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
    $settingsColumn.HeaderText = 'Remove settings'
    $settingsColumn.Width = 132
    $familyColumn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $familyColumn.HeaderText = 'Tool family'
    $familyColumn.AutoSizeMode = 'Fill'
    $familyColumn.ReadOnly = $true
    $familyColumn.DefaultCellStyle.WrapMode = 'True'
    $groupColumn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $groupColumn.HeaderText = 'Group'
    $groupColumn.AutoSizeMode = 'AllCells'
    $groupColumn.ReadOnly = $true
    $groupColumn.DefaultCellStyle.Font = New-Object System.Drawing.Font($form.Font, [System.Drawing.FontStyle]::Bold)
    foreach ($column in @($actionColumn, $settingsColumn, $familyColumn, $groupColumn)) {
        $column.SortMode = 'NotSortable'
        [void]$grid.Columns.Add($column)
    }
    $groupColumn.DisplayIndex = 0
    $settingsColumn.Visible = [bool]$Removal
    $lastGroup = $null
    $shade = $false
    foreach ($entry in Get-DevToolsDisplayRows $Labels) {
        $key = $entry.Key
        $heading = ''
        if ($entry.Group -ne $lastGroup) {
            $heading = $lastGroup = $entry.Group
            $shade = !$shade
        }
        $index = $grid.Rows.Add(($Selected -contains $key), ($Settings -contains $key), $Labels[$key], $heading)
        $grid.Rows[$index].Tag = $key
        if ($shade) { $grid.Rows[$index].DefaultCellStyle.BackColor = [Drawing.SystemColors]::ControlLightLight }
        else { $grid.Rows[$index].DefaultCellStyle.BackColor = [Drawing.SystemColors]::ControlLight }
        if ($key -notin $settingFamilies) {
            $grid.Rows[$index].Cells[1].ReadOnly = $true
            $grid.Rows[$index].Cells[1].Style.BackColor = [Drawing.SystemColors]::Control
        }
    }
    $grid.Add_CurrentCellDirtyStateChanged({ if ($grid.IsCurrentCellDirty) { [void]$grid.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit) } })
    $grid.Add_CellValueChanged({
        param($sourceGrid, $change)
        if ($change.RowIndex -lt 0) { return }
        $row = $sourceGrid.Rows[$change.RowIndex]
        if ($change.ColumnIndex -eq 1 -and $row.Cells[1].Value) { $row.Cells[0].Value = $true }
        elseif ($change.ColumnIndex -eq 0 -and !$row.Cells[0].Value) { $row.Cells[1].Value = $false }
    })
    $layout.Controls.Add($grid, 0, 2)
    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.AutoSize = $true
    $buttons.Dock = 'Fill'
    $buttons.FlowDirection = 'RightToLeft'
    $buttons.WrapContents = $false
    $buttons.Padding = New-Object System.Windows.Forms.Padding(0, 10, 0, 0)
    $action = New-Object System.Windows.Forms.Button
    $action.Text = if ($Removal) { 'Uninstall selected' } else { 'Install selected' }
    $action.AutoSize = $true
    $action.DialogResult = 'OK'
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.AutoSize = $true
    $cancel.DialogResult = 'Cancel'
    $all = New-Object System.Windows.Forms.Button
    $all.Text = if ($Removal) { 'Select managed tools' } else { 'Select all' }
    $all.AutoSize = $true
    $all.Add_Click({
        foreach ($row in $grid.Rows) {
            if ($row.Tag -notin @('ClaudeCLI','CodexCLI')) { $row.Cells[0].Value = $true }
        }
    })
    $none = New-Object System.Windows.Forms.Button
    $none.Text = 'Clear all'
    $none.AutoSize = $true
    $none.Add_Click({ foreach ($row in $grid.Rows) { $row.Cells[0].Value = $false; $row.Cells[1].Value = $false } })
    $buttons.Controls.AddRange(@($action, $cancel, $none, $all))
    $layout.Controls.Add($buttons, 0, 3)
    $form.AcceptButton = $action
    $form.CancelButton = $cancel
    try {
        if ($form.ShowDialog() -ne 'OK') { return [pscustomobject]@{ Accepted = $false; Components = @(); Settings = @() } }
        [void]$grid.EndEdit()
        $chosen = @($grid.Rows | Where-Object { $_.Cells[0].Value -or $_.Cells[1].Value } | ForEach-Object Tag)
        $clean = @($grid.Rows | Where-Object { $_.Cells[1].Value } | ForEach-Object Tag)
        # Presentation order must not change execution or recovery order.
        [pscustomobject]@{
            Accepted = $true
            Components = @($Labels.Keys | Where-Object { $_ -in $chosen })
            Settings = @($Labels.Keys | Where-Object { $_ -in $clean })
        }
    } finally { $form.Dispose() }
}
