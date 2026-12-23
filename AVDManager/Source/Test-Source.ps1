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


# The two interactive-task bootstrap variants are here-strings in Worker.ps1;
# parse their rendered forms as well (without scheduling or running anything).
$worker=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Worker.ps1') -Raw
$template=[regex]::Match($worker,'(?ms)^\s*\$bootstrap=@''\r?\n(.*?)\r?\n''@').Groups[1].Value
$bodies=[regex]::Matches($worker,'(?ms)^\s*\$body=@''\r?\n(.*?)\r?\n''@')
if(-not $template -or $bodies.Count -ne 2){throw 'Cannot locate both PowerShell task bootstrap variants.'}
foreach($body in $bodies){
    $rendered=$template.Replace('__STATE__',"'C:\Windows\Temp\status.txt'").Replace('__OUT__',"'C:\Windows\Temp\output.txt'").Replace('__SID__','S-1-5-21-1-2-3-1000').Replace('__ID__','7').Replace('__BODY__',$body.Groups[1].Value.Replace('__COMMAND__','d2hvYW1p'))
    $tokens=$null; $errors=$null
    [void][System.Management.Automation.Language.Parser]::ParseInput($rendered,[ref]$tokens,[ref]$errors)
    if($errors.Count){throw "PowerShell task bootstrap: $($errors | Out-String)"}
}
Write-Host 'Both PowerShell task bootstrap variants parse successfully (no tasks launched).'
