$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Entra Connect - Delta Sync'
$server = '(not configured)'
try {
    $config = Get-Content -LiteralPath (Join-Path (Get-Location).Path 'ADSync.config.json') -Raw | ConvertFrom-Json
    $server = [string]$config.Server
    if ($server -notmatch '^[a-zA-Z0-9][a-zA-Z0-9.-]*$') { throw 'Invalid or missing Server in ADSync.config.json.' }
    Write-Host "Connecting to $server using $env:USERDOMAIN\$env:USERNAME ..." -ForegroundColor Cyan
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
