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

## AD replication

By default, ADSync discovers the domains in the current AD forest and uses each domain's PDC emulator to perform two quiet replication passes for the domain naming context: inbound, followed by outbound. Cross-site replication is included. This avoids repeating a forest-wide synchronization on every DC and skips the additional per-DC ADWS failure query. A nonzero repadmin exit code cancels the delta sync. This triggers replication along the existing topology; it does not independently verify every DC has converged.

Set `"ReplicateAD": false` in the JSON file to skip replication and run only Entra Connect delta sync. If the setting is absent, it defaults to true. Use a JSON boolean, not a quoted string.

**Build status:** Windows x64 executable cross-compiled; embedded PowerShell checked. Not runtime-tested against Windows or a live AD forest.


## Install RSAT

When using AD replication (enabled by default), open Windows PowerShell as an administrator on the workstation and install the Active Directory Domain Services tools:

```powershell
Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0
```

Verify the required module and executable are available:

```powershell
Get-Module -ListAvailable ActiveDirectory
Get-Command repadmin.exe
```

RSAT installation requires local administrator privileges. Running ADSync requires sufficient AD replication and remote Entra Connect synchronization permissions, as well as network connectivity to the domain controllers and Entra Connect server. Existing JSON files remain compatible; omitting ReplicateAD enables AD replication. When false, RSAT and AD replication permissions are not required.
