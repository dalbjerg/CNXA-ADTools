# ADSync - Entra Connect Delta Sync

Trigger a delta synchronization on a remote Microsoft Entra Connect server using the current Windows user's credentials and PowerShell Remoting.

## Usage

Place `ADSync.config.json` beside `ADSync.exe`, set `Server` to your Entra Connect server hostname, and launch the executable. The server must support PowerShell Remoting, have the ADSync module installed, and allow the current user to run the synchronization command. A successful response confirms the trigger, not completion of synchronization.

## Build

Install Visual Studio Build Tools with Desktop development with C++ and the Windows SDK. Open an x64 Native Tools Command Prompt, then run:

```powershell
powershell.exe -NoProfile -File .\Build.ps1
```

The build encodes ADSync.ps1 as UTF-16LE Base64, generates payload.h, and compiles the native launcher with no CRT dependency. No PS2EXE or .NET runtime is required by the launcher.

## Source provenance

ADSync.ps1 was extracted verbatim from the supplied ADSync.exe. ADSync.c is a reconstruction from the executable's machine code and imported Windows API calls; the original C source and build settings were not available. Build.ps1 and the example configuration are newly written. The reconstructed launcher has not been compiled or run on Windows in this environment. Binary-identical output is not guaranteed.

## AD replication (updated source)

Before triggering Entra Connect, the updated PowerShell source discovers domain controllers in all domains of the workstation's current AD forest, runs `repadmin /syncall <DC> /A /e /d /a` for each controller, and checks reported replication failures. If discovery, replication or the failure checks fail, the delta sync is cancelled.

The workstation needs RSAT Active Directory Domain Services tools (ActiveDirectory module and repadmin.exe), connectivity to the forest's domain controllers and sufficient permissions for AD replication, in addition to the existing Entra Connect remoting permissions. This assumes the workstation's forest is the forest intended for synchronization; separate forests are not automatically discovered. Forest-wide replication may take time and generate cross-site traffic.

**Build status:** The updated Windows x64 executable is distributed in the ADSync directory. It has been cross-compiled and its embedded script verified, but has not been runtime-tested on Windows or against a live AD forest.

## Install RSAT

Before using ADSync, open Windows PowerShell as an administrator on the workstation and install the Active Directory Domain Services tools:

```powershell
Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0
```

Verify the required module and executable are available:

```powershell
Get-Module -ListAvailable ActiveDirectory
Get-Command repadmin.exe
```

RSAT installation requires local administrator privileges. Running ADSync requires sufficient AD replication and remote Entra Connect synchronization permissions, as well as network connectivity to the domain controllers and Entra Connect server. The existing JSON configuration is unchanged.
