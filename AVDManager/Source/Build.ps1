#Requires -Version 5.1
# Run in a Windows x64 Native Tools Command Prompt (MSVC) with Python 3 installed.
$ErrorActionPreference='Stop'
& (Join-Path $PSScriptRoot 'Test-Source.ps1')
& python (Join-Path $PSScriptRoot 'Build.py') --msvc
if($LASTEXITCODE -ne 0){throw "Build failed: $LASTEXITCODE"}
