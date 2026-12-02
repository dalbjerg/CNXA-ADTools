$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Entra Connect - Delta Sync'
$server = '(not configured)'
try {
    $config = Get-Content -LiteralPath (Join-Path (Get-Location).Path 'ADSync.config.json') -Raw | ConvertFrom-Json
    $server = [string]$config.Server
    if ($server -notmatch '^[a-zA-Z0-9][a-zA-Z0-9.-]*$') { throw 'Invalid or missing Server in ADSync.config.json.' }
    Write-Host "Connecting to $server using $env:USERDOMAIN\$env:USERNAME ..." -ForegroundColor Cyan
    $replicateAD = $true
    if ($config.PSObject.Properties['ReplicateAD']) {
        if ($config.ReplicateAD -isnot [bool]) { throw 'ReplicateAD must be a JSON boolean (true or false).' }
        $replicateAD = $config.ReplicateAD
    }
    if ($replicateAD) {
        Write-Host '[1/2] Replicating Active Directory ...' -ForegroundColor Cyan
        Import-Module ActiveDirectory -ErrorAction Stop
        $forest = Get-ADForest -ErrorAction Stop
        $repadmin = (Get-Command repadmin.exe -ErrorAction Stop).Source
        foreach ($domain in $forest.Domains) {
            $ad = Get-ADDomain -Identity $domain -Server $domain -ErrorAction Stop
            $pdc = $ad.PDCEmulator
            Write-Host "Replicating $domain via $pdc ..." -ForegroundColor Cyan
            & $repadmin /syncall $pdc $ad.DistinguishedName /e /a /q
            if ($LASTEXITCODE -ne 0) { throw "AD replication failed on $pdc. Delta sync cancelled." }
            & $repadmin /syncall $pdc $ad.DistinguishedName /e /a /q /P
            if ($LASTEXITCODE -ne 0) { throw "AD outbound replication failed on $pdc. Delta sync cancelled." }
        }
    } else {
        Write-Host '[1/2] AD replication skipped (ReplicateAD=false).' -ForegroundColor Yellow
    }
    Write-Host '[2/2] Starting Entra Connect delta sync ...' -ForegroundColor Cyan
    $result = Invoke-Command -ComputerName $server -ErrorAction Stop -ScriptBlock {
        $ErrorActionPreference = 'Stop'
        Import-Module ADSync -ErrorAction Stop
        Start-ADSyncSyncCycle -PolicyType Delta -ErrorAction Stop
    }
    $result | Format-List | Out-Host
    if (@($result | Where-Object { $_.Result -eq 'Success' }).Count -gt 0) {
        Write-Host "SUCCESS: Delta sync request accepted by $server." -ForegroundColor Green
        Write-Host 'This confirms the trigger, not completion of synchronization.'
    } else {
        Write-Host 'WARNING: Sync trigger did not return Success. Review the response above.' -ForegroundColor Yellow
    }
} catch {
    Write-Host "ERROR on ${server}: $($_.Exception.Message)" -ForegroundColor Red
    if ($_.FullyQualifiedErrorId) { Write-Host $_.FullyQualifiedErrorId }
}
Write-Host ''
[void](Read-Host 'Press Enter to close')
