$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Entra Connect - Delta Sync'
$server = '(not configured)'
try {
    $config = Get-Content -LiteralPath (Join-Path (Get-Location).Path 'ADSync.config.json') -Raw | ConvertFrom-Json
    $server = [string]$config.Server
    if ($server -notmatch '^[a-zA-Z0-9][a-zA-Z0-9.-]*$') { throw 'Invalid or missing Server in ADSync.config.json.' }
    Write-Host "Connecting to $server using $env:USERDOMAIN\$env:USERNAME ..." -ForegroundColor Cyan
    Write-Host '[1/2] Replicating Active Directory from this workstation ...' -ForegroundColor Cyan
    Import-Module ActiveDirectory -ErrorAction Stop
    $forest = Get-ADForest -ErrorAction Stop
    $controllers = @(foreach ($domain in $forest.Domains) {
        Get-ADDomainController -Filter * -Server $domain -ErrorAction Stop
    })
    if ($controllers.Count -eq 0) { throw 'No domain controllers found.' }
    $repadmin = (Get-Command repadmin.exe -ErrorAction Stop).Source
    foreach ($dc in ($controllers | Sort-Object HostName -Unique)) {
        Write-Host "Replicating $($dc.HostName) ..." -ForegroundColor Cyan
        $output = & $repadmin /syncall $dc.HostName /A /e /d /a 2>&1
        $exitCode = $LASTEXITCODE
        $output | Out-Host
        if ($exitCode -ne 0) {
            throw "AD replication failed on $($dc.HostName) (exit code $exitCode). Delta sync cancelled."
        }
    }
    foreach ($dc in $controllers) {
        $failures = @(Get-ADReplicationFailure -Target $dc.HostName -Scope Server -ErrorAction Stop)
        if ($failures.Count -gt 0) {
            $failures | Format-Table -AutoSize | Out-Host
            throw "AD replication failures reported on $($dc.HostName). Delta sync cancelled."
        }
    }
    Write-Host '[2/2] AD replication checks passed. Starting Entra Connect delta sync ...' -ForegroundColor Green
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
