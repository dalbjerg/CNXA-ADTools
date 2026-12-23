#Requires -Version 5.1
# Build source using the standard .NET Framework compiler and installed Windows PowerShell SDK.
[CmdletBinding()]
param([string]$OutputPath=(Join-Path $PSScriptRoot 'bin\AVDManager.exe'),[switch]$SelfTest)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -ne 'Desktop'){throw 'Use Windows PowerShell 5.1, not PowerShell 7.'}
$reg=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop
if($reg.Release -lt 528040){throw '.NET Framework 4.8 or later is required.'}
$root=Split-Path -Parent $PSScriptRoot
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$sma=[System.Management.Automation.PSObject].Assembly.Location
if(-not (Test-Path -LiteralPath $csc) -or -not(Test-Path -LiteralPath $sma)){throw 'Missing Windows .NET Framework compiler or PowerShell SDK.'}
# Parse remote source without running it. The original source includes the same user-session operations,
# which remain disabled by default pending review; do not lower or bypass execution policy.
$tokens=$null; $errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'RemoteOperations.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors | Out-String)}
& (Join-Path $root 'Source\Test-Source.ps1')
$OutputPath=[IO.Path]::GetFullPath($OutputPath)
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $OutputPath))
$source=@(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.cs' | ForEach-Object {$_.FullName})
$compilerArgs=@('/nologo','/target:winexe','/platform:x64','/optimize+','/warn:4','/langversion:5',"/out:$OutputPath",'/reference:System.dll','/reference:System.Core.dll','/reference:System.Drawing.dll','/reference:System.Windows.Forms.dll','/reference:System.Web.Extensions.dll',"/reference:$sma",('/resource:'+(Join-Path $root 'Source\SessionHost.cs')+',SessionHost.cs'),('/resource:'+(Join-Path $root 'AVDManager.config.example.json')+',Example.json'),('/resource:'+(Join-Path $PSScriptRoot 'RemoteOperations.ps1')+',RemoteOperations.ps1'))
& $csc @compilerArgs @source
if($LASTEXITCODE -ne 0){throw "C# compiler exit code $LASTEXITCODE"}
Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256
if($SelfTest){
    $report=Join-Path ([IO.Path]::GetTempPath()) ('CNXA-AVD-selftest-'+[guid]::NewGuid().ToString('N')+'.txt')
    $previous=$env:CNXA_AVD_SELFTEST_REPORT
    try {
        $env:CNXA_AVD_SELFTEST_REPORT=$report
        $p=Start-Process -FilePath $OutputPath -ArgumentList '--self-test' -PassThru
        if(-not $p.WaitForExit(30000)){throw 'Demo form self-test did not complete within 30 seconds.'}
        if($p.ExitCode -ne 0){$message=if(Test-Path -LiteralPath $report){Get-Content -LiteralPath $report -Raw}else{'No diagnostics returned.'};throw "Demo form self-test failed ($($p.ExitCode)): $message"}
        Write-Host 'Demo configuration, form initialization, simulated sessions/processes, filtering, AD tab and read-only action guards passed, with no remote connections.'
    } finally {
        $env:CNXA_AVD_SELFTEST_REPORT=$previous
        if(Test-Path -LiteralPath $report){Remove-Item -LiteralPath $report -Force}
    }
}
