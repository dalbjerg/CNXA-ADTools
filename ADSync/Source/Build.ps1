$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $script = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ADSync.ps1'))
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    $parts = @('L"-NoLogo -NoProfile -EncodedCommand "')
    for ($i = 0; $i -lt $encoded.Length; $i += 100) {
        $parts += 'L"' + $encoded.Substring($i, [Math]::Min(100, $encoded.Length - $i)) + '"'
    }
    $header = '#define ADSYNC_ARGUMENTS ' + ($parts -join (" " + [char]92 + "`r`n"))
    [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'payload.h'), $header + "`r`n", [Text.Encoding]::ASCII)
    & cl.exe /nologo /Od /GS- /Zl ADSync.c /link /NODEFAULTLIB /ENTRY:entry /SUBSYSTEM:WINDOWS /MACHINE:X64 /OUT:ADSync.exe kernel32.lib shell32.lib user32.lib
    if ($LASTEXITCODE -ne 0) { throw "Build failed: $LASTEXITCODE" }
} finally { Pop-Location }
