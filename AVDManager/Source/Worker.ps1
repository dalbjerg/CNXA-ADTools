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
    function Invoke-UserPowerShell($target,[bool]$visible) {
        # Task Scheduler binds an interactive token to the selected terminal session.
        # No password, service, SYSTEM task or execution-policy change is used.
        $id=[int]$target.SessionId; $sid=[string]$target.Sid
        $account=[string]$target.User; $logon=[long]$target.LogonToken
        [Cnxa.Avd.SessionHost]::ValidatePowerShell($id,$account,$sid,$logon,$visible)
        $command=[string]$target.Command
        if(-not $visible -and ([string]::IsNullOrWhiteSpace($command) -or $command.Length -gt 2000)){throw 'Invalid command length.'}
        $name='CNXA-AVD-PowerShell-'+[guid]::NewGuid().ToString('N')
        $dir=Join-Path (Join-Path $env:SystemRoot 'Temp') $name
        $outPath=Join-Path $dir 'output.txt'; $statePath=Join-Path $dir 'status.txt'
        $admins=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
        $system=[Security.Principal.SecurityIdentifier]::new('S-1-5-18')
        $user=[Security.Principal.SecurityIdentifier]::new($sid)
        $caller=[Security.Principal.WindowsIdentity]::GetCurrent().User
        $folder=$null; $task=$null; $running=$null; $created=$false; $registered=$false; $ready=$false; $state=''; $result=$null
        $cleanupWarnings=@()
        try {
            # Create an admin-controlled directory atomically. The target user can
            # traverse/read it, but cannot create or replace files in it.
            $acl=[Security.AccessControl.DirectorySecurity]::new()
            $acl.SetAccessRuleProtection($true,$false)
            foreach($principal in @($admins,$system,$caller)){
                $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($principal,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
            }
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user,'ReadAndExecute','None','None','Allow'))
            [void][IO.Directory]::CreateDirectory($dir,$acl); $created=$true
            foreach($path in @($outPath,$statePath)){
                [IO.File]::WriteAllText($path,'')
                $fileAcl=[IO.File]::GetAccessControl($path)
                $fileAcl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user,'Read,Write','Allow'))
                [IO.File]::SetAccessControl($path,$fileAcl)
            }
            # Encoded script text is data, never interpolated into a command line.
            # A second identity check runs inside the actual target process.
            $encoded=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($command))
            $stateLiteral="'"+$statePath.Replace("'","''")+"'"
            $outLiteral="'"+$outPath.Replace("'","''")+"'"
            $bootstrap=@'
$ErrorActionPreference='Stop'
$state=__STATE__; $out=__OUT__
try {
    if([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne '__SID__' -or (Get-Process -Id $PID).SessionId -ne __ID__){throw 'Unexpected user or session. No command executed.'}
    __BODY__
} catch {
    $message=$_ | Out-String
    [IO.File]::WriteAllText($out,$message.Substring(0,[Math]::Min(65536,$message.Length)))
    [IO.File]::WriteAllText($state,'Failed')
    exit 1
}
'@
            if($visible){
                $body=@'
    [IO.File]::WriteAllText($state,'Ready')
    Write-Host 'CNXA AVD Manager - user PowerShell session'
    Write-Host ('User: '+[Security.Principal.WindowsIdentity]::GetCurrent().Name)
'@
            }else{
                $body=@'
    $cmd=[scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__COMMAND__')))
    $writer=[IO.StreamWriter]::new($out,$false,[Text.Encoding]::UTF8)
    $remaining=65536; $truncated=$false
    try {
        $ErrorActionPreference='Continue'
        & $cmd *>&1 | Out-String -Stream -Width 180 | ForEach-Object {
            if($remaining -gt 0){
                $line=[string]$_; $n=[Math]::Min($line.Length,$remaining)
                $writer.WriteLine($line.Substring(0,$n)); $remaining-=$n+2
                if($n -lt $line.Length){$truncated=$true}
            }else{$truncated=$true}
        }
        if($truncated){$writer.WriteLine('[Output truncated at 64K characters]')}
    } finally {$writer.Dispose()}
    [IO.File]::WriteAllText($state,'Completed')
'@
                $body=$body.Replace('__COMMAND__',$encoded)
            }
            $bootstrap=$bootstrap.Replace('__STATE__',$stateLiteral).Replace('__OUT__',$outLiteral).Replace('__SID__',$sid).Replace('__ID__',[string]$id).Replace('__BODY__',$body)
            $payload=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
            # Task action command line must fit within the Windows process limit.
            $arguments=if($visible){'-NoLogo -NoProfile -NoExit -EncodedCommand '+$payload}else{'-NoLogo -NoProfile -NonInteractive -WindowStyle Minimized -EncodedCommand '+$payload}
            if($arguments.Length -gt 30000){throw 'Command too long after encoding.'}
            $scheduler=New-Object -ComObject 'Schedule.Service'; $scheduler.Connect()
            $folder=$scheduler.GetFolder('\'); $definition=$scheduler.NewTask(0)
            $definition.RegistrationInfo.Description='Temporary CNXA AVD Manager interactive user PowerShell operation.'
            $definition.Principal.UserId=$account; $definition.Principal.LogonType=3; $definition.Principal.RunLevel=0
            $definition.Settings.AllowDemandStart=$true; $definition.Settings.StartWhenAvailable=$false
            $definition.Settings.DisallowStartIfOnBatteries=$false; $definition.Settings.StopIfGoingOnBatteries=$false
            $definition.Settings.ExecutionTimeLimit=if($visible){'PT0S'}else{'PT1M'}
            $action=$definition.Actions.Create(0)
            $action.Path=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'; $action.Arguments=$arguments
            # No triggers; create only, interactive token, least privilege.
            $task=$folder.RegisterTaskDefinition($name,$definition,2,$account,$null,3,$null); $registered=$true
            [Cnxa.Avd.SessionHost]::ValidatePowerShell($id,$account,$sid,$logon,$visible)
            $running=$task.RunEx($null,4,$id,$account)
            $deadline=[datetime]::UtcNow.AddSeconds($(if($visible){15}else{65}))
            do {
                Start-Sleep -Milliseconds 250
                try {
                    $statusReader=[IO.StreamReader]::new($statePath)
                    try {$statusBuffer=New-Object char[] 16; $count=$statusReader.ReadBlock($statusBuffer,0,16); $state=[string]::new($statusBuffer,0,$count)}finally{$statusReader.Dispose()}
                }catch [IO.IOException]{$state=''}
                if($state -in @('Ready','Completed','Failed')){break}
            }while([datetime]::UtcNow -lt $deadline)
            if($visible -and $state -eq 'Ready'){
                $ready=$true; $result="PowerShell started for $account in session $id on $env:COMPUTERNAME. The window may not be surfaced by RemoteApp."
            }elseif($state -in @('Completed','Failed')){
                # Read only a bounded amount of untrusted user-produced output.
                $reader=[IO.StreamReader]::new($outPath)
                try {$buffer=New-Object char[] 67584; $n=$reader.ReadBlock($buffer,0,$buffer.Length); $output=[string]::new($buffer,0,$n)}finally{$reader.Dispose()}
                $result="Host: $env:COMPUTERNAME`r`nUser: $account`r`nSession: $id`r`nStatus: $state (inspect output for command errors)`r`n`r`n$output"
                if($visible){throw $result}
            }else{throw 'No completion marker received within the time limit. The operation may have failed, exited early, or timed out.'}
        }finally{
            if($running -and -not $ready -and $state -notin @('Completed','Failed')){
                try {$running.Refresh(); if($running.State -in @(2,4)){$running.Stop()}}catch{$cleanupWarnings+='Could not verify or stop the temporary task instance.'}
            }
            if($registered){try{$folder.DeleteTask($name,0)}catch{$cleanupWarnings+="Could not remove task $name."}}
            if($created){try{[IO.Directory]::Delete($dir,$true)}catch{$cleanupWarnings+="Could not remove temporary folder $dir."}}
            if($cleanupWarnings.Count){throw ($cleanupWarnings -join ' ')}
        }
        return $result
    }

    if ($Operation -eq 'Snapshot') {
        [pscustomobject]@{ Payload=([Cnxa.Avd.SessionHost]::Capture() | ConvertTo-Json -Depth 10 -Compress) }
    } elseif ($Operation -in @('StartPowerShell','RunPowerShell')) {
        [pscustomobject]@{ Payload=(Invoke-UserPowerShell $Target ($Operation -eq 'StartPowerShell')) }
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

