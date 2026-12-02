# ADSync - Windows x64

# 

# Place ADSync.exe and ADSync.config.json in the same directory.

# Edit Server in ADSync.config.json to match the Entra Connect server (FQDN or hostname).

# Double-click ADSync.exe. It uses the current Windows account and Windows PowerShell Remoting.

# The window shows the remote response and stays open until Enter is pressed.

# Success means the sync cycle was accepted, not that synchronization has completed.

# 

# Prerequisites: Windows PowerShell 5.1, WinRM connectivity, remote session permissions,

# and permission to run Start-ADSyncSyncCycle on the Entra Connect server.

# Source.ps1 is provided for inspection only and is embedded in the executable.

# The executable is unsigned and has not been runtime-tested on Windows.

# 

