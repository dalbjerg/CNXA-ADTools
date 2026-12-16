#Requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach($file in Get-ChildItem -LiteralPath $root -Filter '*.ps1' -Recurse){
    $tokens=$null; $errors=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if($errors.Count){throw "$($file.Name): $($errors | Out-String)"}
    Write-Host "PowerShell syntax OK: $($file.Name)"
}
if(-not ('Cnxa.Avd.SessionHost' -as [type])){
    Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'SessionHost.cs') -Raw) -Language CSharp
}
Write-Host 'C# session host source compiled successfully (no sessions queried).'
