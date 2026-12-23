#Requires -Version 5.1
param(
    [switch]$Demo,
    [string]$AppRoot,
    [string]$EmbeddedWorker,
    [string]$EmbeddedNative,
    [string]$EmbeddedExample
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# The native launcher supplies the executable directory and embedded resources.
# Running the source script directly still uses the files beside it.
if (-not $AppRoot) { $AppRoot = $PSScriptRoot }
$configPath = Join-Path $AppRoot 'AVDManager.config.json'
$nativeSource = if ($EmbeddedNative) { $EmbeddedNative } else { Get-Content -LiteralPath (Join-Path $AppRoot 'Source\SessionHost.cs') -Raw }
$workerSource = if ($EmbeddedWorker) { $EmbeddedWorker } else { Get-Content -LiteralPath (Join-Path $AppRoot 'Source\Worker.ps1') -Raw }
if (-not (Test-Path -LiteralPath $configPath) -and -not $Demo) {
    $exampleSource = if ($EmbeddedExample) { $EmbeddedExample } else { Get-Content -LiteralPath (Join-Path $AppRoot 'AVDManager.config.example.json') -Raw }
    # The sample hostnames are illustrative, so start with empty host lists.
    $initial = $exampleSource | ConvertFrom-Json
    foreach ($g in $initial.HostGroups) { $g.Hosts = @() }
    $initial | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $configPath -Encoding UTF8
}
function Read-Config {
    if ($Demo) {
        return [pscustomobject]@{ RefreshSeconds=5; LiveDurationMinutes=60; HostGroups=@(
            [pscustomobject]@{Name='Office';Hosts=@('server1','server2')},
            [pscustomobject]@{Name='Finance';Hosts=@('server3','server4')},
            [pscustomobject]@{Name='Engineering';Hosts=@('server5','server6')},
            [pscustomobject]@{Name='Support';Hosts=@('server7','server8')}
        ) }
    }
    $c = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    if ($null -eq $c.RefreshSeconds) { $c | Add-Member -NotePropertyName RefreshSeconds -NotePropertyValue 5 }
    if ($c.RefreshSeconds -isnot [int] -or $c.RefreshSeconds -lt 3 -or $c.RefreshSeconds -gt 300) {
        throw 'RefreshSeconds must be an integer between 3 and 300.'
    }
    if (-not $c.PSObject.Properties['LiveDurationMinutes']) {
        $c | Add-Member -NotePropertyName LiveDurationMinutes -NotePropertyValue 60
    }
    if ($c.LiveDurationMinutes -isnot [int] -or $c.LiveDurationMinutes -lt 1 -or $c.LiveDurationMinutes -gt 1440) {
        throw 'LiveDurationMinutes must be an integer between 1 and 1440.'
    }
    if (-not @($c.HostGroups).Count -or $null -eq $c.HostGroups) { throw 'Configure at least one HostGroups entry.' }
    $names=@{}
    foreach ($g in $c.HostGroups) {
        if ($g.Name -isnot [string] -or [string]::IsNullOrWhiteSpace($g.Name) -or $names.ContainsKey($g.Name)) {
            throw 'Each host group must have a unique nonempty Name.'
        }
        if ($g.Name -eq 'All host groups') { throw 'All host groups is a reserved overview name. Choose a different Name.' }
        $names[$g.Name]=$true
        if ($null -eq $g.Hosts -or $g.Hosts -isnot [array]) { throw "Hosts for $($g.Name) must be a JSON array." }
        $seen=@{}
        foreach ($h in $g.Hosts) {
            if ($h -isnot [string] -or $h -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$' -or $seen.ContainsKey($h)) {
                throw "Invalid or duplicate hostname in $($g.Name): $h"
            }
            $seen[$h]=$true
        }
    }
    return $c
}

function Show-Error([string]$Message) {
    [void][Windows.Forms.MessageBox]::Show($Message,'CNXA AVD Manager',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Error)
}
try { $script:config = Read-Config } catch {
    Show-Error ("Invalid configuration: " + $_.Exception.Message + "`r`n" + $configPath); exit 1
}

$script:live = $false
$script:liveTimedOut = $false
$script:liveDeadline = [datetime]::MinValue
$script:nextRefresh = [datetime]::MinValue
$script:work = $null
$script:closePending = $false
$script:connectionsOpen = $false
$script:lastResults = @()
$script:lastStatus = 'Not refreshed'
$script:runspace = [runspacefactory]::CreateRunspace()
$script:runspace.Open()

$form = New-Object Windows.Forms.Form
$form.Text = if ($Demo) {'CNXA AVD Manager - Connexa A/S [DEMO]'} else {'CNXA AVD Manager - Connexa A/S'}
$form.Size = New-Object Drawing.Size(1250,830)
$form.MinimumSize = New-Object Drawing.Size(1190,670)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI',10)
$form.BackColor = [Drawing.Color]::FromArgb(247,249,252)

function New-Label($text,$x,$y,$width,$height) {
    $l=New-Object Windows.Forms.Label
    $l.Text=$text; $l.Location=New-Object Drawing.Point($x,$y); $l.Size=New-Object Drawing.Size($width,$height)
    return $l
}
function New-Button($text,$x,$y,$width) {
    $b=New-Object Windows.Forms.Button
    $b.Text=$text; $b.Location=New-Object Drawing.Point($x,$y); $b.Size=New-Object Drawing.Size($width,34)
    return $b
}
function New-Grid {
    $g=New-Object Windows.Forms.DataGridView
    $g.Dock='Fill'; $g.ReadOnly=$true; $g.AllowUserToAddRows=$false; $g.AllowUserToDeleteRows=$false
    $g.AllowUserToResizeRows=$false; $g.MultiSelect=$false; $g.SelectionMode='FullRowSelect'
    $g.RowHeadersVisible=$false; $g.BackgroundColor=[Drawing.Color]::White
    $g.BorderStyle='FixedSingle'; $g.AutoSizeColumnsMode='Fill'; $g.AutoSizeRowsMode='None'
    # Keep header sort state outside the rows; clearing the grid must not reset it.
    $g.Tag=[pscustomobject]@{SortColumn='';SortOrder=[Windows.Forms.SortOrder]::None}
    $g.RowTemplate.Height=28
    $g.EnableHeadersVisualStyles=$false
    $g.ColumnHeadersDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(229,236,245)
    $g.ColumnHeadersDefaultCellStyle.ForeColor=[Drawing.Color]::FromArgb(28,45,65)
    $g.AlternatingRowsDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(245,248,252)
    return $g
}
function Add-Column($grid,$name,$header,$weight,[type]$type) {
    $col=New-Object Windows.Forms.DataGridViewTextBoxColumn
    $col.Name=$name; $col.HeaderText=$header; $col.FillWeight=$weight; $col.ValueType=$type
    $col.SortMode='Programmatic'; $col.MinimumWidth=55
    if ($type -eq [double]) { $col.DefaultCellStyle.Format='N1'; $col.DefaultCellStyle.NullValue='-' }
    [void]$grid.Columns.Add($col)
}
function Add-Row($grid,[object[]]$values,$tag) {
    $index=$grid.Rows.Add($values)
    $grid.Rows[$index].Tag=$tag
    return $grid.Rows[$index]
}

$top=New-Object Windows.Forms.Panel
$top.Dock='Top'; $top.Height=100; $top.Padding=New-Object Windows.Forms.Padding(12)
$title=New-Label 'AVD / RDS session manager' 12 8 550 30
$title.Font=New-Object Drawing.Font('Segoe UI',16,[Drawing.FontStyle]::Bold)
$groupLabel=New-Label 'Host group' 12 50 82 30
$group=New-Object Windows.Forms.ComboBox
$group.DropDownStyle='DropDownList'; $group.Location=New-Object Drawing.Point(96,48); $group.Size=New-Object Drawing.Size(175,32)
$refresh=New-Button 'Refresh now' 284 46 120
$liveButton=New-Button 'Start live' 414 46 120
$edit=New-Button 'Edit host groups' 546 46 140
$reload=New-Button 'Reload config' 696 46 130
$modeLabel=New-Label 'PAUSED' 840 50 350 30
$modeLabel.Font=New-Object Drawing.Font('Segoe UI',10,[Drawing.FontStyle]::Bold)
$credit=New-Label 'Connexa A/S  |  cnxa.dk' 840 12 350 28
$credit.ForeColor=[Drawing.Color]::FromArgb(70,86,105)
$credit.TextAlign='MiddleRight'
$top.Controls.AddRange(@($title,$credit,$groupLabel,$group,$refresh,$liveButton,$edit,$reload,$modeLabel))

$bottom=New-Object Windows.Forms.Panel
$bottom.Dock='Bottom'; $bottom.Height=100
$hostStatus=New-Object Windows.Forms.TextBox
$hostStatus.Multiline=$true; $hostStatus.ReadOnly=$true; $hostStatus.ScrollBars='Vertical'; $hostStatus.Dock='Fill'
$hostStatus.BackColor=[Drawing.Color]::White; $hostStatus.Font=New-Object Drawing.Font('Consolas',9)
$bottom.Controls.Add($hostStatus)

$split=New-Object Windows.Forms.SplitContainer
$split.Dock='Fill'; $split.Orientation='Horizontal'; $split.SplitterWidth=7
$split.Size=New-Object Drawing.Size(1100,550); $split.SplitterDistance=280
$split.Panel1MinSize=140; $split.Panel2MinSize=140
$upperBar=New-Object Windows.Forms.Panel; $upperBar.Dock='Top'; $upperBar.Height=44
$summary=New-Label 'Sessions' 12 10 540 30
$summary.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
$disconnect=New-Button 'Disconnect session' 560 5 170
$logoff=New-Button 'Log off session' 740 5 145
$filterLabel=New-Label 'Search' 900 11 55 25
$filter=New-Object Windows.Forms.TextBox; $filter.Location=New-Object Drawing.Point(955,9); $filter.Width=180
$upperBar.Controls.AddRange(@($summary,$disconnect,$logoff,$filterLabel,$filter))
$sessionGrid=New-Grid
Add-Column $sessionGrid User 'User' 145 ([string])
Add-Column $sessionGrid Host 'Session host' 105 ([string])
Add-Column $sessionGrid Id 'ID' 45 ([int])
Add-Column $sessionGrid State 'State' 90 ([string])
Add-Column $sessionGrid Cpu 'CPU %' 65 ([double])
Add-Column $sessionGrid Memory 'Working set MB' 85 ([double])
Add-Column $sessionGrid Logon 'Logon (local)' 120 ([string])
Add-Column $sessionGrid Idle 'Idle d.hh:mm:ss' 100 ([string])
Add-Column $sessionGrid Quality 'Metrics' 70 ([string])
$sessionMenu=New-Object Windows.Forms.ContextMenuStrip
$startPS=$sessionMenu.Items.Add('Start PowerShell in user session...')
$runPS=$sessionMenu.Items.Add('Run PowerShell command as user...')
[void]$sessionMenu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
$menuDisconnect=$sessionMenu.Items.Add('Disconnect session')
$menuLogoff=$sessionMenu.Items.Add('Log off session')
$sessionGrid.ContextMenuStrip=$sessionMenu
$split.Panel1.Controls.Add($sessionGrid); $split.Panel1.Controls.Add($upperBar)

$lowerBar=New-Object Windows.Forms.Panel; $lowerBar.Dock='Top'; $lowerBar.Height=44
$detail=New-Label 'Select a session to see its processes' 12 10 570 30
$detail.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
$end=New-Button 'End process' 590 5 145
$lowerBar.Controls.AddRange(@($detail,$end))
$appGrid=New-Grid
Add-Column $appGrid Name 'Application / process' 210 ([string])
Add-Column $appGrid Pid 'PID' 80 ([int])
Add-Column $appGrid Cpu 'CPU %' 90 ([double])
Add-Column $appGrid Memory 'Working set MB' 125 ([double])
Add-Column $appGrid End 'End allowed' 80 ([string])
$appGrid.Tag.SortColumn='Cpu'
$appGrid.Tag.SortOrder=[Windows.Forms.SortOrder]::Descending
$appGrid.Columns['Cpu'].HeaderCell.SortGlyphDirection=[Windows.Forms.SortOrder]::Descending
$split.Panel2.Controls.Add($appGrid); $split.Panel2.Controls.Add($lowerBar)
# Group administration intentionally uses on-premises AD, not Entra or Azure RBAC.
$tabs=New-Object Windows.Forms.TabControl
$tabs.Dock='Fill'
$sessionTab=New-Object Windows.Forms.TabPage('Sessions')
$adTab=New-Object Windows.Forms.TabPage('AD groups')
$tabs.TabPages.AddRange(@($sessionTab,$adTab))
$sessionTab.Controls.Add($split); $sessionTab.Controls.Add($bottom); $sessionTab.Controls.Add($top)
$form.Controls.Add($tabs)

$adHeader=New-Object Windows.Forms.Panel
$adHeader.Dock='Top'; $adHeader.Height=82
$adTitle=New-Label 'Active Directory group administration' 12 6 650 30
$adTitle.Font=New-Object Drawing.Font('Segoe UI',15,[Drawing.FontStyle]::Bold)
$adRefresh=New-Button 'Load / refresh' 12 42 130
$adNew=New-Button 'New group' 152 42 115
$adEdit=New-Button 'Edit config' 277 42 115
$adReload=New-Button 'Reload config' 402 42 130
$adHeader.Controls.AddRange(@($adTitle,$adRefresh,$adNew,$adEdit,$adReload))
$adStatus=New-Object Windows.Forms.TextBox
$adStatus.Dock='Bottom'; $adStatus.Height=58; $adStatus.Multiline=$true
$adStatus.ReadOnly=$true; $adStatus.ScrollBars='Vertical'; $adStatus.Text='Open this tab to load configured groups.'
$adSplit=New-Object Windows.Forms.SplitContainer
$adSplit.Dock='Fill'; $adSplit.Size=New-Object Drawing.Size(1150,600); $adSplit.SplitterDistance=285
$adSplit.Panel1MinSize=200; $adSplit.Panel2MinSize=650
$adList=New-Object Windows.Forms.ListBox
$adList.Dock='Fill'; $adList.DisplayMember='Name'; $adList.HorizontalScrollbar=$true
$adListLabel=New-Label 'Application security groups' 0 0 240 30
$adListLabel.Dock='Top'
$adSplit.Panel1.Controls.Add($adList); $adSplit.Panel1.Controls.Add($adListLabel)

$adRight=New-Object Windows.Forms.SplitContainer
$adRight.Dock='Fill'; $adRight.Orientation='Horizontal'; $adRight.Size=New-Object Drawing.Size(850,570)
$adRight.SplitterDistance=285; $adRight.Panel1MinSize=160; $adRight.Panel2MinSize=150
$memberBar=New-Object Windows.Forms.Panel; $memberBar.Dock='Top'; $memberBar.Height=73
$memberTitle=New-Label 'Direct members' 8 4 750 24
$memberTitle.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
$adRemove=New-Button 'Remove selected' 8 33 155
$adCopy=New-Button 'Copy selected' 173 33 135
$adCopyAll=New-Button 'Copy all users' 318 33 135
$memberBar.Controls.AddRange(@($memberTitle,$adRemove,$adCopy,$adCopyAll))
$memberGrid=New-Grid; $memberGrid.MultiSelect=$true
Add-Column $memberGrid 'FullName' 'Name' 42 ([string])
Add-Column $memberGrid 'Account' 'Username' 32 ([string])
Add-Column $memberGrid 'Kind' 'Type' 26 ([string])
$memberGrid.Columns | ForEach-Object {$_.SortMode='Automatic'}
$adRight.Panel1.Controls.Add($memberGrid); $adRight.Panel1.Controls.Add($memberBar)
$searchBar=New-Object Windows.Forms.Panel; $searchBar.Dock='Top'; $searchBar.Height=72
$searchLabel=New-Label 'Find users by name or username (at least 2 characters)' 8 4 650 24
$adSearch=New-Object Windows.Forms.TextBox
$adSearch.Location=New-Object Drawing.Point(8,36); $adSearch.Width=320
$adFind=New-Button 'Search' 338 31 100
$adAdd=New-Button 'Add selected' 448 31 150
$searchBar.Controls.AddRange(@($searchLabel,$adSearch,$adFind,$adAdd))
$searchGrid=New-Grid; $searchGrid.MultiSelect=$true
Add-Column $searchGrid 'FullName' 'Name' 55 ([string])
Add-Column $searchGrid 'Account' 'Username' 45 ([string])
$searchGrid.Columns | ForEach-Object {$_.SortMode='Automatic'}
$adRight.Panel2.Controls.Add($searchGrid); $adRight.Panel2.Controls.Add($searchBar)
$adSplit.Panel2.Controls.Add($adRight)
$adTab.Controls.Add($adSplit); $adTab.Controls.Add($adStatus); $adTab.Controls.Add($adHeader)
$script:adLoaded=$false
$script:adContext=$null
$script:adBusy=$false
$script:adGroups=@()

function Test-ManagedName([string]$name) {
    foreach ($prefix in $script:adContext.Prefixes) {
        if ($name.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and $name.Length -gt $prefix.Length) {return $true}
    }
    return $false
}
function Get-ManagedGroups {
    @(Get-ADGroup -Server $script:adContext.Server -SearchBase $script:adContext.OU -SearchScope OneLevel -Filter * |
        Where-Object { $_.GroupCategory -eq 'Security' -and (Test-ManagedName $_.Name) } | Sort-Object Name)
}
function Get-ManagedGroup($id) {
    $matches=@(Get-ManagedGroups | Where-Object { $_.ObjectGUID -eq $id })
    if ($matches.Count -ne 1) {throw 'Group is no longer within the configured security-group scope. Refresh before continuing.'}
    return $matches[0]
}
function Get-SelectedADGroup { return $adList.SelectedItem }
function Update-ADButtons {
    $ready=$script:adLoaded -and -not $script:adBusy -and -not $Demo
    $hasGroup=$ready -and ($null -ne $adList.SelectedItem)
    $adEdit.Enabled=-not $Demo
    $adReload.Enabled=-not $Demo
    $adNew.Enabled=$ready
    $adFind.Enabled=$ready
    $adAdd.Enabled=$hasGroup -and $searchGrid.SelectedRows.Count -gt 0
    $adRemove.Enabled=$hasGroup -and @($memberGrid.SelectedRows | Where-Object {$_.Tag.objectClass -eq 'user'}).Count -gt 0
    $adCopy.Enabled=$adRemove.Enabled -and $script:adGroups.Count -gt 1
    $adCopyAll.Enabled=$hasGroup -and @($memberGrid.Rows | Where-Object {$_.Tag.objectClass -eq 'user'}).Count -gt 0 -and $script:adGroups.Count -gt 1
}
function Invoke-ADUI([scriptblock]$action) {
    if($script:adBusy){return}
    $script:adBusy=$true; $form.UseWaitCursor=$true; Update-ADButtons
    try { & $action } catch { $adStatus.Text=$_.Exception.Message; Show-Error $_.Exception.Message }
    finally {$script:adBusy=$false; $form.UseWaitCursor=$false; Update-ADButtons}
}
function Show-ADMembers {
    $memberGrid.Rows.Clear()
    $g=Get-SelectedADGroup
    $memberTitle.Text='Direct members'
    if(-not $g){return}
    $memberTitle.Text="Direct members: $($g.Name)"
    if($Demo){
        foreach($u in @(@('Alex Example','alex','user'),@('Sam Example','sam','user'))) {
            [void](Add-Row $memberGrid $u ([pscustomobject]@{objectClass='user'}))
        }
        return
    }
    $g=Get-ManagedGroup $g.ObjectGUID
    $members=@(Get-ADGroupMember -Server $script:adContext.Server -Identity $g.ObjectGUID)
    foreach ($m in $members) {
        $name=$m.Name; $account=$m.SamAccountName
        if($m.objectClass -eq 'user'){
            try {
                $u=Get-ADUser -Server $script:adContext.Server -Identity $m.ObjectGUID -Properties DisplayName
                if($u.DisplayName){$name=$u.DisplayName}; $account=$u.SamAccountName
            } catch { $name="$name (lookup unavailable)" }
        }
        [void](Add-Row $memberGrid @($name,$account,$m.objectClass) $m)
    }
    $memberGrid.ClearSelection()
    $adStatus.Text="$($members.Count) direct member(s) | DC: $($script:adContext.Server). Nested memberships are not expanded."
}
function Load-ADGroups {
    $previous=$adList.SelectedItem
    $script:adLoaded=$false; $script:adContext=$null; $script:adGroups=@()
    $memberGrid.Rows.Clear(); $searchGrid.Rows.Clear(); $adList.Items.Clear()
    if($Demo){
        $script:adGroups=@([pscustomobject]@{Name='Office RDS Browser'},[pscustomobject]@{Name='Office RDS Notepad'})
        foreach($g in $script:adGroups){[void]$adList.Items.Add($g)}
        $adList.SelectedIndex=0; Show-ADMembers
        $adStatus.Text='Read-only demo. No directory connections.'; $script:adLoaded=$true; return
    }
    $c=$script:config.GroupManagement
    if(-not $c -or -not $c.Enabled){$adStatus.Text='Group management is disabled. Configure GroupManagement in the JSON file, then reload.'; return}
    if($c.Enabled -ne $true -or $c.Enabled -isnot [bool]){throw 'GroupManagement.Enabled must be a boolean.'}
    if(-not ($c.NamePrefixes -is [array]) -or $c.NamePrefixes.Count -eq 0){throw 'Configure one or more NamePrefixes.'}
    foreach($p in $c.NamePrefixes){if($p -isnot [string] -or $p.Trim().Length -lt 3){throw 'Each group prefix must contain at least three non-space characters.'}}
    if([string]::IsNullOrWhiteSpace($c.TemplateGroup)){throw 'Configure TemplateGroup as the name or identity of an existing security group.'}
    Import-Module ActiveDirectory -ErrorAction Stop
    $server=if($c.Server){[string]$c.Server}else{[string](Get-ADDomainController -Discover -Writable).HostName}
    $template=Get-ADGroup -Server $server -Identity $c.TemplateGroup
    if($template.GroupCategory -ne 'Security'){throw 'TemplateGroup must be a security group.'}
    $ou=$template.DistinguishedName -replace '^CN=(?:\\.|[^,])+,',''
    if($ou -eq $template.DistinguishedName){throw 'Cannot determine parent container of template group.'}
    $script:adContext=[pscustomobject]@{Server=$server;OU=$ou;Prefixes=@($c.NamePrefixes);Scope=$template.GroupScope}
    if(-not (Test-ManagedName $template.Name)){throw 'TemplateGroup name is outside the configured prefixes.'}
    $script:adGroups=@(Get-ManagedGroups)
    foreach($g in $script:adGroups){[void]$adList.Items.Add($g)}
    $script:adLoaded=$true
    if($adList.Items.Count){
        $index=0
        for($i=0;$i -lt $adList.Items.Count;$i++){if($previous -and $adList.Items[$i].ObjectGUID -eq $previous.ObjectGUID){$index=$i}}
        $adList.SelectedIndex=$index; Show-ADMembers
    }else{$adStatus.Text='No matching security groups found.'}
}
function Escape-Ldap([string]$s) {
    return $s.Replace('\','\5c').Replace('*','\2a').Replace('(','\28').Replace(')','\29').Replace([string][char]0,'\00')
}
function Find-ADUsers {
    if($Demo -or -not $script:adLoaded){return}
    $searchGrid.Rows.Clear(); $term=$adSearch.Text.Trim()
    if($term.Length -lt 2){$adStatus.Text='Enter at least two characters.'; return}
    $q=Escape-Ldap $term
    $users=@(Get-ADUser -Server $script:adContext.Server -LDAPFilter "(|(displayName=*$q*)(name=*$q*)(sAMAccountName=*$q*)(userPrincipalName=*$q*))" -Properties DisplayName -ResultSetSize 101 |
        Sort-Object DisplayName,SamAccountName)
    foreach($u in ($users | Select-Object -First 100)){
        $name=if($u.DisplayName){$u.DisplayName}else{$u.Name}
        [void](Add-Row $searchGrid @($name,$u.SamAccountName) $u)
    }
    $searchGrid.ClearSelection()
    $adStatus.Text=if($users.Count -gt 100){'100+ matches; refine the search.'}else{"$($users.Count) matching users."}
}
function Confirm-AD([string]$message) {
    return [Windows.Forms.MessageBox]::Show($message,'Confirm AD change','YesNo','Warning','Button2') -eq 'Yes'
}
function Change-ADUsers($target,[object[]]$users,[bool]$remove) {
    if($Demo -or -not $script:adLoaded -or -not $users.Count){return}
    $target=Get-ManagedGroup $target.ObjectGUID
    $verb=if($remove){'Remove from'}else{'Add to'}
    $preview=($users | Select-Object -First 12 | ForEach-Object {$_.SamAccountName}) -join ', '
    if($users.Count -gt 12){$preview+=' ...'}
    if(-not (Confirm-AD "$verb $($target.Name)?`r`n$($users.Count) user(s): $preview")){return}
    $existing=@(Get-ADGroupMember -Server $script:adContext.Server -Identity $target.ObjectGUID | ForEach-Object {$_.ObjectGUID})
    $ok=0; $skip=0; $errors=@()
    foreach($u in $users){
        try {
            $id=$u.ObjectGUID
            if(($remove -and $id -notin $existing) -or (-not $remove -and $id -in $existing)){$skip++; continue}
            $verified=Get-ADUser -Server $script:adContext.Server -Identity $id
            if($remove){Remove-ADGroupMember -Server $script:adContext.Server -Identity $target.ObjectGUID -Members $verified -Confirm:$false}
            else {Add-ADGroupMember -Server $script:adContext.Server -Identity $target.ObjectGUID -Members $verified}
            $ok++
        }catch{$errors+= "$($u.SamAccountName): $($_.Exception.Message)"}
    }
    try { Show-ADMembers } catch { $errors+= "Refresh failed after changes: $($_.Exception.Message)" }
    $adStatus.Text="Changed: $ok | Already in desired state: $skip | Failed: $($errors.Count). Entra sync is separate."
    if($errors.Count){Show-Error ($adStatus.Text+"`r`n"+($errors -join "`r`n"))}
}
function Select-CopyTarget {
    $source=Get-SelectedADGroup
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='Copy users to another group'; $dialog.Size=New-Object Drawing.Size(510,160)
    $dialog.StartPosition='CenterParent'; $dialog.FormBorderStyle='FixedDialog'; $dialog.MaximizeBox=$false; $dialog.MinimizeBox=$false
    $choice=New-Object Windows.Forms.ComboBox
    $choice.Location=New-Object Drawing.Point(12,12); $choice.Width=465
    $choice.DropDownStyle='DropDownList'; $choice.DisplayMember='Name'
    foreach($g in $script:adGroups){if($g.ObjectGUID -ne $source.ObjectGUID){[void]$choice.Items.Add($g)}}
    if($choice.Items.Count -eq 0){$dialog.Dispose(); return}
    $choice.SelectedIndex=0
    $ok=New-Button 'Continue' 12 50 120; $ok.DialogResult='OK'
    $cancel=New-Button 'Cancel' 142 50 100; $cancel.DialogResult='Cancel'
    $dialog.AcceptButton=$ok; $dialog.CancelButton=$cancel
    $dialog.Controls.AddRange(@($choice,$ok,$cancel))
    try {if($dialog.ShowDialog($form) -eq 'OK'){return $choice.SelectedItem}} finally {$dialog.Dispose()}
}
function Copy-ADUsers([bool]$all) {
    if($Demo -or -not $script:adLoaded){return}
    $rows=if($all){@($memberGrid.Rows)}else{@($memberGrid.SelectedRows)}
    $users=@($rows | Where-Object {$_.Tag.objectClass -eq 'user'} | ForEach-Object {$_.Tag})
    if(-not $users.Count){return}
    $target=Select-CopyTarget
    if($target){Change-ADUsers $target $users $false}
}
function New-ManagedGroup {
    if($Demo -or -not $script:adLoaded){return}
    Add-Type -AssemblyName Microsoft.VisualBasic
    $name=[Microsoft.VisualBasic.Interaction]::InputBox(('Allowed prefixes: '+($script:adContext.Prefixes -join ', ')),'New AD security group',$script:adContext.Prefixes[0])
    if([string]::IsNullOrWhiteSpace($name)){return}
    $name=$name.Trim()
    if(-not (Test-ManagedName $name) -or $name -match '[\\/:*?"<>|,;=+\[\]]' -or $name.Length -gt 64){throw 'Enter a valid unique name starting with an allowed prefix (maximum 64 characters).'}
    if(-not (Confirm-AD "Create empty security group '$name' in $($script:adContext.OU)?")){return}
    $new=New-ADGroup -Server $script:adContext.Server -Name $name -SamAccountName $name -GroupCategory Security -GroupScope $script:adContext.Scope -Path $script:adContext.OU -PassThru
    Load-ADGroups
    for($i=0;$i -lt $adList.Items.Count;$i++){if($adList.Items[$i].ObjectGUID -eq $new.ObjectGUID){$adList.SelectedIndex=$i;break}}
    Show-ADMembers; $adStatus.Text="Created $name. No Azure application or role assignment was created."
}
$adList.Add_SelectedIndexChanged({if(-not $script:adBusy){Invoke-ADUI {Show-ADMembers}}})
$memberGrid.Add_SelectionChanged({Update-ADButtons})
$searchGrid.Add_SelectionChanged({Update-ADButtons})
$adRefresh.Add_Click({Invoke-ADUI {Load-ADGroups}})
$adNew.Add_Click({Invoke-ADUI {New-ManagedGroup}})
$adFind.Add_Click({Invoke-ADUI {Find-ADUsers}})
$adSearch.Add_KeyDown({param($sender,$e) if($e.KeyCode -eq 'Enter'){$e.SuppressKeyPress=$true;Invoke-ADUI {Find-ADUsers}}})
$adAdd.Add_Click({Invoke-ADUI {Change-ADUsers (Get-SelectedADGroup) @($searchGrid.SelectedRows | ForEach-Object {$_.Tag}) $false}})
$adRemove.Add_Click({Invoke-ADUI {Change-ADUsers (Get-SelectedADGroup) @($memberGrid.SelectedRows | Where-Object {$_.Tag.objectClass -eq 'user'} | ForEach-Object {$_.Tag}) $true}})
$adCopy.Add_Click({Invoke-ADUI {Copy-ADUsers $false}})
$adCopyAll.Add_Click({Invoke-ADUI {Copy-ADUsers $true}})
$adEdit.Add_Click({if(-not $Demo){Start-Process -FilePath notepad.exe -ArgumentList ('"'+$configPath+'"')}})
$adReload.Add_Click({Invoke-ADUI {$script:config=Read-Config; Pause-Live; $script:populating=$true; try{Populate-Groups}finally{$script:populating=$false}; $script:lastResults=@(); Render-Results; Refresh-Snapshot; Load-ADGroups}})
$tabs.Add_SelectedIndexChanged({if($tabs.SelectedTab -eq $adTab -and -not $script:adLoaded){Invoke-ADUI {Load-ADGroups}}})
Update-ADButtons

$form.Add_Shown({$split.SplitterDistance=[int]($split.Height * 0.53)})

function Selected-Tag($grid) {
    if ($grid.SelectedRows.Count) { return $grid.SelectedRows[0].Tag }
}
function Session-Key($tag) {
    if ($tag) { return "$($tag.Host)|$($tag.Session.SessionId)|$($tag.Session.LogonToken)|$($tag.Session.User)" }
    return ''
}
# Rows are rebuilt for each snapshot. Save the viewport and chosen sort before
# the rebuild, then reapply them after restoring the selected row.
function Get-GridViewState($grid) {
    return [pscustomobject]@{
        FirstRow = $grid.FirstDisplayedScrollingRowIndex
        HorizontalOffset = $grid.HorizontalScrollingOffset
        SortColumn = $grid.Tag.SortColumn
        SortOrder = $grid.Tag.SortOrder
    }
}
function Restore-GridSort($grid,$view) {
    if ($view.SortColumn -and $view.SortOrder -ne [Windows.Forms.SortOrder]::None -and $grid.Columns.Contains($view.SortColumn)) {
        $direction = if ($view.SortOrder -eq [Windows.Forms.SortOrder]::Descending) {
            [System.ComponentModel.ListSortDirection]::Descending
        } else {
            [System.ComponentModel.ListSortDirection]::Ascending
        }
        if ($grid.Rows.Count -gt 0) { $grid.Sort($grid.Columns[$view.SortColumn],$direction) }
        foreach ($column in $grid.Columns) {
            $column.HeaderCell.SortGlyphDirection = if ($column.Name -eq $view.SortColumn) {
                $view.SortOrder
            } else {
                [Windows.Forms.SortOrder]::None
            }
        }
    }
}
function Compare-GridCells($e) {
    $left=$e.CellValue1; $right=$e.CellValue2
    # Compare numerical columns as numbers even if PowerShell deserialization
    # produced a mixture of integer and floating-point values.
    if ($null -eq $left -or $null -eq $right) {
        $e.SortResult=if ($null -eq $left -and $null -eq $right) {0} elseif ($null -eq $left) {-1} else {1}
    } elseif ($e.Column.ValueType -eq [double] -or $e.Column.ValueType -eq [int]) {
        $e.SortResult=([double]$left).CompareTo([double]$right)
    } elseif ($e.Column.Name -eq 'Idle') {
        $a=[timespan]::Zero; $b=[timespan]::Zero
        $parsedA=[timespan]::TryParseExact([string]$left,'d\.hh\:mm\:ss',[Globalization.CultureInfo]::InvariantCulture,[ref]$a)
        $parsedB=[timespan]::TryParseExact([string]$right,'d\.hh\:mm\:ss',[Globalization.CultureInfo]::InvariantCulture,[ref]$b)
        $e.SortResult=if ($parsedA -and $parsedB) {$a.CompareTo($b)} elseif ($parsedA) {1} elseif ($parsedB) {-1} else {0}
    } else {
        $e.SortResult=[string]::Compare([string]$left,[string]$right,[StringComparison]::CurrentCultureIgnoreCase)
    }
    $e.Handled=$true
}
function Sort-GridByHeader($grid,$e) {
    if ($e.ColumnIndex -lt 0 -or $e.Button -ne [Windows.Forms.MouseButtons]::Left) { return }
    $column=$grid.Columns[$e.ColumnIndex]
    $state=$grid.Tag
    $direction=if ($state.SortColumn -eq $column.Name -and $state.SortOrder -eq [Windows.Forms.SortOrder]::Ascending) {
        [Windows.Forms.SortOrder]::Descending
    } else {
        [Windows.Forms.SortOrder]::Ascending
    }
    $state.SortColumn=$column.Name
    $state.SortOrder=$direction
    $view=Get-GridViewState $grid
    $selected=if ($grid.SelectedRows.Count) {$grid.SelectedRows[0]}else{$null}
    $oldRendering=$script:rendering
    $script:rendering=$true
    try {
        Restore-GridSort $grid $view
        $grid.ClearSelection()
        if ($selected -and $selected.DataGridView -eq $grid) { $selected.Selected=$true }
        Restore-GridScroll $grid $view
    } finally { $script:rendering=$oldRendering }
    if ($grid -eq $sessionGrid) { Show-Apps } else { Update-Buttons }
}
function Restore-GridScroll($grid,$view) {
    if ($grid.Rows.Count -eq 0) { return }
    # Keep the same visual row index, but clamp it if rows disappeared.
    # WinForms may adjust the bottommost index to fill the viewport.
    if ($view.FirstRow -ge 0) {
        $index = [math]::Min([int]$view.FirstRow,$grid.Rows.Count - 1)
        try { $grid.FirstDisplayedScrollingRowIndex = $index } catch {
            # A resize or not-yet-visible grid can temporarily prevent scrolling.
        }
    }
    try { $grid.HorizontalScrollingOffset = [int]$view.HorizontalOffset } catch {
        # The previous horizontal offset may no longer fit after a resize.
    }
}
function Update-Buttons {
    $busy=$null -ne $script:work
    $session=Selected-Tag $sessionGrid; $app=Selected-Tag $appGrid
    $refresh.Enabled=(-not $busy)
    $group.Enabled=(-not $busy)
    $reload.Enabled=(-not $busy -and -not $Demo); $edit.Enabled=(-not $Demo)
    $validSession=(-not $busy -and -not $Demo -and $session -and $session.Session.LogonToken -gt 0 -and $session.Session.Sid)
    $startPS.Enabled=($validSession -and $session.Session.State -in @('Active','Connected'))
    $runPS.Enabled=($validSession -and $session.Session.State -in @('Active','Connected','Disconnected'))
    $menuDisconnect.Enabled=$startPS.Enabled
    $menuLogoff.Enabled=$validSession
    $logoff.Enabled=$validSession
    $disconnect.Enabled=($validSession -and $session.Session.State -in @('Active','Connected'))
    $end.Enabled=(-not $busy -and -not $Demo -and $session -and $app -and $app.CanEnd)
    $liveButton.Enabled=($script:live -or -not $busy)
    $liveButton.Text=if($script:live){'Pause live'}else{'Start live'}
    if ($script:live) {
        $seconds=[math]::Max(0,[math]::Ceiling(($script:liveDeadline-[datetime]::UtcNow).TotalSeconds))
        $remaining='{0:00}:{1:00}:{2:00}' -f [math]::Floor($seconds/3600),[math]::Floor(($seconds % 3600)/60),($seconds % 60)
        $modeLabel.Text="LIVE / stops in $remaining"
        $modeLabel.ForeColor=[Drawing.Color]::DarkGreen
    } else {
        $modeLabel.Text=if($script:liveTimedOut){'PAUSED / live time limit reached'}else{'PAUSED / snapshot only'}
        $modeLabel.ForeColor=[Drawing.Color]::DarkSlateGray
    }
}
$script:detailKey=''
function Show-Apps {
    $session=Selected-Tag $sessionGrid
    $key=Session-Key $session
    $sameSession=($key -ne '' -and $key -eq $script:detailKey)
    $old=if($sameSession){Selected-Tag $appGrid}else{$null}
    $view=Get-GridViewState $appGrid
    $script:detailKey=$key
    $appGrid.Rows.Clear()
    if ($session) {
        $s=$session.Session
        $detail.Text="$($s.User)  |  $($session.Host)  |  session $($s.SessionId)"
        $selected=$null
        foreach ($a in @($s.Apps | Sort-Object Cpu -Descending)) {
            $r=Add-Row $appGrid @($a.Name,[int]$a.Pid,$a.Cpu,$a.MemoryMB,$(if($a.CanEnd){'Yes'}else{'No'})) $a
            if ($old -and $old.Pid -eq $a.Pid -and $old.StartToken -eq $a.StartToken) {$selected=$r}
        }
        Restore-GridSort $appGrid $view
        $appGrid.ClearSelection()
        if ($selected) { $selected.Selected=$true }
        if ($sameSession) {
            Restore-GridScroll $appGrid $view
        } else {
            # Selecting a different session intentionally starts at its first row.
            Restore-GridScroll $appGrid ([pscustomobject]@{FirstRow=0;HorizontalOffset=0})
        }
    } else { $detail.Text='Select a session to see its processes' }
    Update-Buttons
}
$script:rendering=$false
function Render-Results {
    $oldKey=Session-Key (Selected-Tag $sessionGrid)
    $view=Get-GridViewState $sessionGrid
    $script:rendering=$true
    try {
        $sessionGrid.Rows.Clear()
        $total=0; $shown=0; $reachable=0; $lines=@(); $match=$null
        $query=$filter.Text.Trim()
        foreach ($r in $script:lastResults) {
            if (-not $r.Success) { $lines += "$($r.Host)  ERROR: $($r.Error)"; continue }
            $reachable++
            $sessions=@($r.Data.Sessions | Where-Object { $null -ne $_ })
            $total += $sessions.Count
            $lines += "$($r.Host)  OK  |  $($sessions.Count) session(s)  |  $($r.Data.CapturedUtc)"
            foreach ($s in $sessions) {
                if ($query -and "$($s.User) $($r.Host)".IndexOf($query,[StringComparison]::OrdinalIgnoreCase) -lt 0) {continue}
                $shown++
                $local=if($s.LogonUtc){([datetime]::Parse($s.LogonUtc)).ToLocalTime().ToString('yyyy-MM-dd HH:mm')}else{'Unknown'}
                $tag=[pscustomobject]@{Host=$r.Host;Session=$s}
                $row=Add-Row $sessionGrid @($s.User,$r.Host,[int]$s.SessionId,$s.State,$s.Cpu,$s.MemoryMB,$local,$s.Idle,$(if($s.Partial){'Partial'}else{'OK'})) $tag
                if ((Session-Key $tag) -eq $oldKey) { $match=$row }
            }
        }
        Restore-GridSort $sessionGrid $view
        $sessionGrid.ClearSelection()
        if ($match) { $match.Selected=$true }
        Restore-GridScroll $sessionGrid $view
        $summary.Text="$shown / $total sessions   |   $reachable / $($script:lastResults.Count) hosts responded"
        $hostStatus.Lines=@($script:lastStatus)+@($lines)
    } finally { $script:rendering=$false }
    Show-Apps
}
function Get-GroupHosts {
    if ($group.SelectedIndex -lt 0) { return }
    $groups = if ($group.SelectedIndex -eq 0) {
        @($script:config.HostGroups)
    } else {
        @($script:config.HostGroups | Where-Object { $_.Name -eq [string]$group.SelectedItem })
    }
    # Case-insensitive de-duplication preserves first occurrence and avoids duplicate remote queries.
    $seen=@{}
    foreach ($g in $groups) {
        foreach ($hostName in $g.Hosts) {
            if ($hostName -and -not $seen.ContainsKey($hostName)) {
                $seen[$hostName]=$true
                $hostName
            }
        }
    }
}
function Demo-Results([string[]]$hosts) {
    $n=0
    foreach($h in $hosts) {
        $n++
        $apps=@(
            [pscustomobject]@{Name='OUTLOOK.EXE';Pid=4000+$n;Cpu=[math]::Round((Get-Random -Minimum 0 -Maximum 30)/10.0,1);MemoryMB=384.2;StartToken=1;CanEnd=$false},
            [pscustomobject]@{Name='explorer.exe';Pid=4200+$n;Cpu=0.1;MemoryMB=92.5;StartToken=2;CanEnd=$false}
        )
        $s=[pscustomobject]@{User='DEMO\alex';SessionId=4;State=$(if($n -eq 1){'Active'}else{'Disconnected'});Cpu=($apps[0].Cpu+0.1);MemoryMB=476.7;LogonUtc=[datetime]::UtcNow.AddHours(-2).ToString('o');Idle='0.00:12:34';Partial=$false;Apps=$apps;LogonToken=1;Sid=''}
        [pscustomobject]@{Host=$h;Success=$true;Data=[pscustomobject]@{Sessions=@($s);CapturedUtc=[datetime]::UtcNow.ToString('o')};Error=''}
    }
}
function Start-Work([string]$Mode,[string[]]$Hosts,$Target) {
    if ($script:work) { return }
    if ($Mode -eq 'Snapshot' -and -not $Hosts.Count) {
        if ($script:live) { Pause-Live }
        $script:lastResults=@(); $script:lastStatus='No hosts configured in this selection. Use Edit host groups and Reload config.'
        $script:nextRefresh=[datetime]::UtcNow.AddSeconds($script:config.RefreshSeconds)
        Render-Results; return
    }
    if ($Demo) {
        if($Mode -eq 'Snapshot'){
            $script:lastResults=@(Demo-Results $Hosts)
            $script:lastStatus="DEMO / simulated snapshot at $(Get-Date -Format 'HH:mm:ss')"
            $script:nextRefresh=[datetime]::UtcNow.AddSeconds($script:config.RefreshSeconds)
            Render-Results
        }
        return
    }
    $ps=[powershell]::Create()
    $ps.Runspace=$script:runspace
    $keep=$script:live -and $Mode -eq 'Snapshot'
    [void]$ps.AddScript($workerSource).AddArgument($Mode).AddArgument($Hosts).AddArgument($nativeSource).AddArgument($Target).AddArgument($keep)
    try {
        $script:work=[pscustomobject]@{PS=$ps;Async=$ps.BeginInvoke();Mode=$Mode;Hosts=$Hosts;Keep=$keep}
        if ($Mode -ne 'Close') { $hostStatus.Text="Working: $Mode ..."; $script:connectionsOpen=$keep }
    } catch { $ps.Dispose(); Show-Error $_.Exception.Message }
    Update-Buttons
}
function Refresh-Snapshot { Start-Work 'Snapshot' @(Get-GroupHosts) $null }
function Pause-Live {
    $script:live=$false
    $script:closePending=$script:connectionsOpen
    Update-Buttons
}
function Populate-Groups {
    $previous=[string]$group.SelectedItem
    $group.Items.Clear()
    [void]$group.Items.Add('All host groups')
    foreach ($g in $script:config.HostGroups) { [void]$group.Items.Add($g.Name) }
    if ($group.Items.Contains($previous)) { $group.SelectedItem=$previous } else { $group.SelectedIndex=0 }
}

$timer=New-Object Windows.Forms.Timer; $timer.Interval=250
$timer.Add_Tick({
    if ($script:live -and [datetime]::UtcNow -ge $script:liveDeadline) {
        $script:liveTimedOut=$true
        Pause-Live
        $script:lastStatus="Live refresh automatically paused after $($script:config.LiveDurationMinutes) minute(s)."
        if (-not $script:work) { Render-Results }
    }
    if ($script:work -and $script:work.Async.IsCompleted) {
        $w=$script:work; $script:work=$null
        try {
            $results=@($w.PS.EndInvoke($w.Async))
            if ($w.Mode -ne 'Close' -and $results.Count -ne $w.Hosts.Count) {
                throw ('Incomplete worker response. ' + ($w.PS.Streams.Error | Out-String))
            }
            if ($w.Mode -eq 'Snapshot') {
                $script:lastResults=$results
                $script:lastStatus="Snapshot received $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') / CPU sampled over ~0.75 seconds."
                Render-Results
            } elseif ($w.Mode -ne 'Close') {
                $r=$results | Select-Object -First 1
                if (-not $r -or -not $r.Success) { Show-Error "Action failed or outcome unknown. $($r.Error)" }
                elseif ($w.Mode -eq 'RunPowerShell') { Show-CommandResult ([string]$r.Data) }
                else { [void][Windows.Forms.MessageBox]::Show([string]$r.Data,'Action requested') }
            }
        } catch {
            if ($w.Mode -eq 'Snapshot') {
                $msg=$_.Exception.Message
                $script:lastResults=@($w.Hosts | ForEach-Object {[pscustomobject]@{Host=$_;Success=$false;Error=$msg}})
                $script:lastStatus='Snapshot failed'; Render-Results
            } else { Show-Error $_.Exception.Message }
        } finally { $w.PS.Dispose() }
        $script:nextRefresh=[datetime]::UtcNow.AddSeconds($script:config.RefreshSeconds)
        if ($w.Mode -eq 'Close') {$script:connectionsOpen=$false}
        if ($w.Mode -in @('Logoff','Disconnect','EndProcess')) { Refresh-Snapshot }
        Update-Buttons
    }
    if (-not $script:work -and $script:closePending) {
        $script:closePending=$false
        if($script:connectionsOpen) { Start-Work 'Close' @() $null }
    }
    if ($script:live -and -not $script:work -and [datetime]::UtcNow -ge $script:nextRefresh) { Refresh-Snapshot }
    if ($script:live) { Update-Buttons }
})

$sessionGrid.Add_CellMouseDown({param($sender,$e)
    if($e.Button -eq [Windows.Forms.MouseButtons]::Right -and $e.RowIndex -ge 0 -and $e.ColumnIndex -ge 0){
        $sender.ClearSelection(); $sender.CurrentCell=$sender.Rows[$e.RowIndex].Cells[$e.ColumnIndex]
        $sender.Rows[$e.RowIndex].Selected=$true
    }
})
$sessionMenu.Add_Opening({param($sender,$e)
    Update-Buttons
    $point=$sessionGrid.PointToClient([Windows.Forms.Cursor]::Position)
    if($sessionGrid.HitTest($point.X,$point.Y).RowIndex -lt 0){$e.Cancel=$true}
})
$sessionGrid.Add_SortCompare({ param($sender,$e) Compare-GridCells $e })
$appGrid.Add_SortCompare({ param($sender,$e) Compare-GridCells $e })
$sessionGrid.Add_ColumnHeaderMouseClick({ param($sender,$e) Sort-GridByHeader $sender $e })
$appGrid.Add_ColumnHeaderMouseClick({ param($sender,$e) Sort-GridByHeader $sender $e })
$sessionGrid.Add_SelectionChanged({ if(-not $script:rendering){Show-Apps} })
$appGrid.Add_SelectionChanged({ Update-Buttons })
$filter.Add_TextChanged({ Render-Results })
$refresh.Add_Click({ $script:liveTimedOut=$false; Refresh-Snapshot })
$liveButton.Add_Click({
    if($script:live){Pause-Live}
    else {
        if(-not @(Get-GroupHosts).Count){return}
        $script:liveTimedOut=$false
        $script:live=$true; $script:liveDeadline=[datetime]::UtcNow.AddMinutes($script:config.LiveDurationMinutes)
        $script:closePending=$false; $script:nextRefresh=[datetime]::UtcNow
        Update-Buttons; Refresh-Snapshot
    }
})
$edit.Add_Click({ Start-Process -FilePath notepad.exe -ArgumentList ('"'+$configPath+'"') })
$script:populating=$true
$group.Add_SelectedIndexChanged({
    if ($script:populating) {return}
    $script:liveTimedOut=$false
    $script:lastResults=@(); $script:lastStatus='Loading group'; Render-Results; Refresh-Snapshot
})
$reload.Add_Click({
    try {
        $new=Read-Config
        $script:liveTimedOut=$false
        Pause-Live
        $script:config=$new
        $script:adLoaded=$false; $script:adContext=$null; $script:adGroups=@(); $adList.Items.Clear(); $memberGrid.Rows.Clear(); $searchGrid.Rows.Clear(); Update-ADButtons
        $script:populating=$true
        try {Populate-Groups} finally {$script:populating=$false}
        $script:lastResults=@(); Render-Results; Refresh-Snapshot
    } catch {Show-Error $_.Exception.Message}
})

function Prompt-UserCommand([string]$description) {
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='Run PowerShell command as user'; $dialog.Size=New-Object Drawing.Size(720,440)
    $dialog.StartPosition='CenterParent'; $dialog.MinimumSize=New-Object Drawing.Size(600,380)
    $label=New-Object Windows.Forms.Label
    $label.Dock='Top'; $label.Height=100
    $label.Text="$description`r`nEnter a command (max. 2,000 characters, non-interactive, no secrets)."
    $inputBox=New-Object Windows.Forms.TextBox
    $inputBox.Multiline=$true; $inputBox.ScrollBars='Both'; $inputBox.WordWrap=$false; $inputBox.Dock='Fill'
    $inputBox.Font=New-Object Drawing.Font('Consolas',11); $inputBox.MaxLength=2000
    $inputBox.Text='whoami; $env:USERNAME; $env:USERPROFILE; (Get-Process -Id $PID).SessionId'
    $buttons=New-Object Windows.Forms.FlowLayoutPanel; $buttons.Dock='Bottom'; $buttons.Height=45; $buttons.FlowDirection='RightToLeft'
    $cancel=New-Object Windows.Forms.Button; $cancel.Text='Cancel'; $cancel.DialogResult='Cancel'; $cancel.AutoSize=$true
    $ok=New-Object Windows.Forms.Button; $ok.Text='Continue'; $ok.DialogResult='OK'; $ok.AutoSize=$true
    $buttons.Controls.AddRange(@($cancel,$ok)); $dialog.CancelButton=$cancel
    $dialog.Controls.Add($inputBox); $dialog.Controls.Add($buttons); $dialog.Controls.Add($label)
    try { if($dialog.ShowDialog($form) -eq 'OK'){return $inputBox.Text} } finally {$dialog.Dispose()}
}
function Show-CommandResult([string]$result) {
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='User PowerShell - result'; $dialog.Size=New-Object Drawing.Size(880,620); $dialog.StartPosition='CenterParent'
    $box=New-Object Windows.Forms.TextBox; $box.Dock='Fill'; $box.Multiline=$true; $box.ReadOnly=$true
    $box.ScrollBars='Both'; $box.WordWrap=$false; $box.Font=New-Object Drawing.Font('Consolas',10); $box.Text=$result
    $buttons=New-Object Windows.Forms.FlowLayoutPanel; $buttons.Dock='Bottom'; $buttons.Height=44; $buttons.FlowDirection='RightToLeft'
    $close=New-Object Windows.Forms.Button; $close.Text='Close'; $close.DialogResult='OK'; $close.AutoSize=$true
    $copy=New-Object Windows.Forms.Button; $copy.Text='Copy output'; $copy.AutoSize=$true
    $copy.Add_Click({try{[Windows.Forms.Clipboard]::SetText($box.Text)}catch{Show-Error $_.Exception.Message}})
    $buttons.Controls.AddRange(@($close,$copy)); $dialog.Controls.Add($box); $dialog.Controls.Add($buttons)
    $dialog.CancelButton=$close
    try {[void]$dialog.ShowDialog($form)}finally{$dialog.Dispose()}
}

function Start-Action([string]$Action) {
    if ($Demo -or $script:work) {return}
    $row=Selected-Tag $sessionGrid
    if(-not $row -or -not $row.Session.LogonToken -or -not $row.Session.Sid){return}
    $p=Selected-Tag $appGrid; $s=$row.Session
    $target=@{SessionId=$s.SessionId;User=$s.User;Sid=$s.Sid;LogonToken=$s.LogonToken}
    $description="User: $($s.User)`r`nServer: $($row.Host)`r`nSession ID: $($s.SessionId)"
    $notice='Unsaved work may be lost.'
    if($Action -eq 'EndProcess') {
        if(-not $p -or -not $p.CanEnd){return}
        $target.Pid=$p.Pid; $target.StartToken=$p.StartToken
        $description+="`r`nProcess: $($p.Name) (PID $($p.Pid))"
        $verb='Force end this process'
    } elseif ($Action -eq 'Disconnect') {
        if ($s.State -notin @('Active','Connected')) { return }
        $verb='Disconnect this session'
        $notice='This disconnects the user without logging off. Apps remain running, subject to the server session time-limit policy.'
    } elseif ($Action -eq 'StartPowerShell') {
        if($s.State -notin @('Active','Connected')){return}
        $verb='Open Windows PowerShell for this user'
        $notice='A PowerShell window may appear in the user session. It runs with the selected user identity, not your admin identity. Obtain authorization before proceeding.'
    } elseif ($Action -eq 'RunPowerShell') {
        if($s.State -notin @('Active','Connected','Disconnected')){return}
        Pause-Live; $script:closePending=$false
        $command=Prompt-UserCommand $description
        if([string]::IsNullOrWhiteSpace($command)){$script:closePending=$script:connectionsOpen;return}
        $target.Command=$command
        $verb='Run the entered PowerShell command as this user'
        $notice='The command can access or modify the user resources. It runs without a prompt, may take up to 60 seconds, and returns output here. Only run authorized commands. Never enter passwords or secrets.'
    } elseif ($Action -eq 'Logoff') {
        $verb='Log off this session'
    } else { return }
    Pause-Live; $script:closePending=$false
    if([Windows.Forms.MessageBox]::Show("$verb ?`r`n`r`n$description`r`n`r`n$notice",'Confirm administrative action','YesNo','Warning','Button2') -eq 'Yes') {
        $script:closePending=$false
        Start-Work $Action @($row.Host) $target
    } else {$script:closePending=$script:connectionsOpen}
}
$startPS.Add_Click({Start-Action 'StartPowerShell'})
$runPS.Add_Click({Start-Action 'RunPowerShell'})
$menuDisconnect.Add_Click({Start-Action 'Disconnect'})
$menuLogoff.Add_Click({Start-Action 'Logoff'})
$disconnect.Add_Click({Start-Action 'Disconnect'})
$logoff.Add_Click({Start-Action 'Logoff'})
$end.Add_Click({Start-Action 'EndProcess'})
$form.Add_Shown({
    Populate-Groups; $script:populating=$false
    $timer.Start(); Refresh-Snapshot
})
$form.Add_FormClosing({param($sender,$e)
    if($script:work -and $script:work.Mode -in @('StartPowerShell','RunPowerShell')){
        $e.Cancel=$true
        [void][Windows.Forms.MessageBox]::Show('Wait for the user PowerShell operation and its remote cleanup to finish.','Operation in progress')
        return
    }
    $timer.Stop(); $script:live=$false
    if($script:work){
        try {$script:work.PS.Stop()}catch{}
        $script:work.PS.Dispose()
        $script:work=$null
    }
    if(-not $Demo){
        $cleanup=[powershell]::Create(); $cleanup.Runspace=$script:runspace
        try {
            [void]$cleanup.AddScript('Get-PSSession | Remove-PSSession -ErrorAction SilentlyContinue')
            [void]$cleanup.Invoke()
        }catch{}finally{$cleanup.Dispose()}
    }
    $script:runspace.Dispose()
})
Update-Buttons
[void]$form.ShowDialog()
$form.Dispose(); $timer.Dispose()


