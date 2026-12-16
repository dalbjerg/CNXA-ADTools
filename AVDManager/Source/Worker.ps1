param([string]$Mode,[string[]]$Hosts,[string]$NativeSource,$Target,[bool]$KeepOpen)

$ErrorActionPreference = 'Stop'
if (-not $global:CnxaSessions) { $global:CnxaSessions = @{} }
function Close-Connections {
    foreach ($s in @($global:CnxaSessions.Values)) {
        Remove-PSSession -Session $s -ErrorAction SilentlyContinue
    }
    $global:CnxaSessions.Clear()
}
if ($Mode -eq 'Close') { Close-Connections; return }

$remote = {
    param([string]$Source,[string]$Operation,$Target)
    $ErrorActionPreference = 'Stop'
    if (-not ('Cnxa.Avd.SessionHost' -as [type])) {
        Add-Type -TypeDefinition $Source -Language CSharp
    }
    if ($Operation -eq 'Snapshot') {
        [pscustomobject]@{ Payload=([Cnxa.Avd.SessionHost]::Capture() | ConvertTo-Json -Depth 10 -Compress) }
    } elseif ($Operation -eq 'Logoff') {
        [Cnxa.Avd.SessionHost]::Logoff([int]$Target.SessionId,[string]$Target.User,[string]$Target.Sid,[long]$Target.LogonToken)
        [pscustomobject]@{ Payload='Logoff request accepted' }
    } elseif ($Operation -eq 'Disconnect') {
        [Cnxa.Avd.SessionHost]::Disconnect([int]$Target.SessionId,[string]$Target.User,[string]$Target.Sid,[long]$Target.LogonToken)
        [pscustomobject]@{ Payload='Session disconnected' }
    } elseif ($Operation -eq 'EndProcess') {
        [Cnxa.Avd.SessionHost]::EndProcess([int]$Target.SessionId,[string]$Target.User,[string]$Target.Sid,[long]$Target.LogonToken,[int]$Target.Pid,[long]$Target.StartToken)
        [pscustomobject]@{ Payload='Process termination requested' }
    } else { throw 'Unknown operation' }
}

try {
    foreach ($key in @($global:CnxaSessions.Keys)) {
        if ($key -notin $Hosts -or $global:CnxaSessions[$key].State -ne 'Opened') {
            Remove-PSSession -Session $global:CnxaSessions[$key] -ErrorAction SilentlyContinue
            $global:CnxaSessions.Remove($key)
        }
    }
    $missing = @($Hosts | Where-Object { -not $global:CnxaSessions.ContainsKey($_) })
    $connectErrors = @()
    if ($missing.Count) {
        $options = New-PSSessionOption -OpenTimeout 6000 -OperationTimeout 30000 -IdleTimeout 120000
        $opened = @(New-PSSession -ComputerName $missing -Authentication Kerberos -SessionOption $options -ThrottleLimit 8 -ErrorAction SilentlyContinue -ErrorVariable connectErrors)
        foreach ($s in $opened) { $global:CnxaSessions[$s.ComputerName] = $s }
    }
    $available = @($Hosts | Where-Object { $global:CnxaSessions.ContainsKey($_) } | ForEach-Object { $global:CnxaSessions[$_] })
    $remoteErrors = @()
    $output = @()
    if ($available.Count) {
        $output = @(Invoke-Command -Session $available -ThrottleLimit 8 -ScriptBlock $remote -ArgumentList $NativeSource,$Mode,$Target -ErrorAction SilentlyContinue -ErrorVariable remoteErrors)
    }
    foreach ($hostName in $Hosts) {
        $items = @($output | Where-Object { $_.PSComputerName -eq $hostName })
        if ($items.Count -eq 1) {
            $data=if($Mode -eq 'Snapshot'){$items[0].Payload | ConvertFrom-Json}else{$items[0].Payload}
            [pscustomobject]@{ Host=$hostName; Success=$true; Data=$data; Error='' }
        } else {
            $matching = @($connectErrors + $remoteErrors | Where-Object {
                $_.OriginInfo.PSComputerName -eq $hostName -or $_.TargetObject -eq $hostName -or
                $_.ToString().IndexOf($hostName,[StringComparison]::OrdinalIgnoreCase) -ge 0
            })
            $message = if ($matching.Count) { ($matching | ForEach-Object { $_.ToString() }) -join '; ' }
                       else { 'No valid response received. Check DNS, Kerberos, WinRM and permissions.' }
            [pscustomobject]@{ Host=$hostName; Success=$false; Data=$null; Error=$message }
        }
    }
} finally {
    if (-not $KeepOpen -or $Mode -ne 'Snapshot') { Close-Connections }
}
