# ADSync – Remote Microsoft Entra Connect Delta Sync

A personal CNXA-ADTools utility developed and maintained by **Kenneth Dalbjerg**.

ADSync is a lightweight Windows x64 utility that triggers a delta synchronization on a remote Microsoft Entra Connect (formerly Azure AD Connect) server. It is designed for administrators who want to synchronize recent Active Directory changes without opening a Remote Desktop session on the synchronization server.

## Features

- Trigger a delta sync from a Windows workstation.
- Uses the current Windows account via PowerShell Remoting.
- No credentials stored in the configuration file.
- Displays the remote response, success, warnings and errors.
- Keeps the console open until Enter is pressed.
- Native executable launcher; no separate PowerShell script is required at runtime.

> [!IMPORTANT]
> **RSAT Active Directory Domain Services Tools must be installed on the Windows workstation when AD replication is enabled (the default). Set ReplicateAD to false to skip this requirement.** See the installation command below.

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

## Download and setup

1. Download [ADSync.exe](ADSync.exe?raw=true) and [ADSync.config.json](ADSync.config.json?raw=true).
2. Place both files in the same folder.
3. Edit the JSON file and replace the example server name with your Entra Connect server hostname or FQDN.

```json
{
  "Server": "adconnect.example.com",
  "ReplicateAD": true
}
```

4. Save the configuration and double-click `ADSync.exe`.
5. Review the result and press Enter to close the window.

A successful response means the synchronization request was accepted, not that synchronization has completed.

## Requirements

- Windows x64 workstation with Windows PowerShell 5.1.
- **RSAT Active Directory Domain Services Tools (required when ReplicateAD is true or omitted):** ActiveDirectory PowerShell module and `repadmin.exe`.
- Network access to the domain controllers and sufficient AD replication permissions.
- Microsoft Entra Connect Sync server with the ADSync PowerShell module installed.
- Network connectivity and PowerShell Remoting (WinRM) configured on the server.
- The current Windows user must be authorized to establish a remote PowerShell session and run the synchronization command.

The tool does not grant additional privileges. Use delegated permissions where possible.

## How it works

The executable launches Windows PowerShell with an embedded script. The script reads the JSON configuration and runs the following commands on the remote server using `Invoke-Command`:

```powershell
Import-Module ADSync
Start-ADSyncSyncCycle -PolicyType Delta
```

Only delta synchronization is triggered; the tool does not perform a full synchronization or verify completion.

## Troubleshooting

From Windows PowerShell on the workstation, test connectivity to your server:

```powershell
Test-WSMan -ComputerName adconnect.example.com
```

If the connection fails, check DNS, firewall rules and WinRM configuration. If access is denied, verify remote session and ADSync permissions. If the synchronization request fails, check the returned error and the synchronization scheduler on the server.

## Source code and building

The [Source](Source/) directory contains:

| File | Purpose |
| --- | --- |
| [ADSync.ps1](Source/ADSync.ps1) | Embedded PowerShell logic |
| [ADSync.c](Source/ADSync.c) | Native Windows launcher |
| [Build.ps1](Source/Build.ps1) | Build script |
| [ADSync.config.json](Source/ADSync.config.json) | Example configuration |

Install Visual Studio Build Tools with Desktop development with C++ and the Windows SDK. Open an x64 Native Tools Command Prompt, navigate to the Source directory and run:

```powershell
powershell.exe -NoProfile -File .\Build.ps1
```

The build produces `ADSync.exe` in the Source directory. See the [source documentation](Source/README.md) for additional build and provenance details.

The PowerShell code was extracted from the original executable; the C launcher was reconstructed. The reconstructed build has not been validated on Windows, and binary-identical output is not guaranteed. The distributed executable is unsigned.

## License and contributions

See [LICENSE](LICENSE). Bug reports and improvements are welcome through [GitHub Issues](https://github.com/dalbjerg/CNXA-ADTools/issues) and pull requests.

Use only in authorized environments. Test before production deployment.

[Back to CNXA-ADTools](../)

## AD replication

By default, ADSync discovers the domains in the current AD forest and uses each domain's PDC emulator to perform two quiet replication passes for the domain naming context: inbound, followed by outbound. Cross-site replication is included. This avoids repeating a forest-wide synchronization on every DC and skips the additional per-DC ADWS failure query. A nonzero repadmin exit code cancels the delta sync. This triggers replication along the existing topology; it does not independently verify every DC has converged.

Set `"ReplicateAD": false` in the JSON file to skip replication and run only Entra Connect delta sync. If the setting is absent, it defaults to true. Use a JSON boolean, not a quoted string.

**Build status:** Windows x64 executable cross-compiled; embedded PowerShell checked. Not runtime-tested against Windows or a live AD forest.

## Authorship and intellectual property

CNXA-ADTools and its utilities are personal software projects developed and maintained by **Kenneth Dalbjerg** and published under the CNXA-ADTools name.

The use of the CNXA name and references to [Connexa A/S](https://cnxa.dk) identify the branding under which the utilities are made available. Such references and publication do not in themselves establish corporate ownership or constitute an assignment or transfer of intellectual property rights.

Kenneth Dalbjerg reserves all intellectual property rights that he holds in these projects, subject to the applicable software licenses and third-party rights. Nothing in this notice alters existing contractual or statutory rights or obligations.
