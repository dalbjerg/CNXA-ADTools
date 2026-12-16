#Requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$compiler=Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
if(-not (Test-Path -LiteralPath $compiler)){throw 'Build using Windows PowerShell 5.1 and .NET Framework.'}
& (Join-Path $PSScriptRoot 'Test-Source.ps1')
$output=Join-Path $root 'AVDManager.exe'
& $compiler /nologo /target:winexe /platform:anycpu /reference:System.Windows.Forms.dll "/out:$output" (Join-Path $PSScriptRoot 'Launcher.cs')
if($LASTEXITCODE -ne 0){throw "Compiler failed: $LASTEXITCODE"}
Write-Host "Built $output"
