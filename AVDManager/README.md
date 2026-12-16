# CNXA AVD Manager

An agentless Windows desktop utility for administering classic RDS and Azure Virtual Desktop session hosts directly. It does not require the Azure portal, an Azure subscription credential, the AVD broker API or a service installed on the session host.

## Features

- Select a configured host group; query only hosts in that group.
- One row per Windows session (including disconnected sessions); duplicate user names on different hosts or session IDs are separate.
- User, server, session ID, state, CPU, working-set memory, logon and idle time.
- Select a row to display user-owned processes, with CPU, memory and PID.
- Log off precisely one session or force-end one selected process after confirmation. The host checks the session's account, SID and original logon timestamp and, for termination, the process start timestamp and owner. Common Windows infrastructure processes are blocked. Existing privileges are required; unsaved data may be lost.
- Startup performs one snapshot, then remains paused. Refresh manually or enable live polling; live polling automatically pauses after one hour and closes its remote sessions. An already-running snapshot may finish after pause. No overlapping collection.
- Failed hosts are identified separately; stale rows from failed hosts are not retained once a new result arrives.
- Search by account or host; sortable session/process columns; edit and reload host groups.

## Start

1. Download this complete directory (including Source) or clone the repository.
2. Run `Start-AVDManager.cmd` from a Windows domain-connected admin workstation. The first run copies the example configuration locally. The initial groups contain no hosts, so no remote connections are made.
3. Click **Edit host groups** and modify `AVDManager.config.json`. Save, then click **Reload config**.

For example, using fictitious server names:

```json
{
  "RefreshSeconds": 5,
  "HostGroups": [
    {"Name": "DK ADM", "Hosts": ["rdsh-adm01.example.com", "rdsh-adm02.example.com"]},
    {"Name": "DK OT", "Hosts": ["rdsh-ot01.example.com", "rdsh-ot02.example.com"]},
    {"Name": "US ADM", "Hosts": ["rdsh-us01.example.com"]},
    {"Name": "US OT", "Hosts": ["rdsh-us02.example.com"]}
  ]
}
```

Add as many groups or servers as needed. Set RefreshSeconds to an integer from 3 to 300. The default is 5 seconds between completed samples and the next scan. Keep the local configuration private (it is ignored by Git).

## Requirements

- Windows PowerShell 5.1, .NET Framework and an interactive Windows desktop.
- Domain connectivity, DNS, a working WinRM endpoint on each session host, and Kerberos authentication using the current Windows identity. Prefer FQDNs; no stored passwords, TrustedHosts changes, or bypass of execution policy. Respect your organization's script-signing policy.
- Sufficient rights to enumerate all users and their processes through the remote endpoint, compile the small native API wrapper with Add-Type, and perform logoff/termination. Typically an authorized Windows server administrator for the first test.
- On the management workstation test `Test-WSMan -ComputerName rdsh.example.com -Authentication Kerberos` and `Invoke-Command -ComputerName rdsh.example.com -Authentication Kerberos -ScriptBlock { whoami }`.

The tool calls the local Windows Terminal Services API on each host over WinRM. It supports domain-connected session hosts; Entra-only joined servers and other domains without Kerberos trust are not included in this initial implementation. No service is installed and no persistent changes are made to the hosts.

## Metrics

CPU is sampled from process CPU time across a short (~750 ms) wall-clock window, normalized by logical processor count of that host. It is not historical CPU time, and can differ from Task Manager. New/inaccessible processes may have missing CPU or memory readings; partial data is marked. Working set is resident physical memory per user-owned process, summed by session (it can count shared pages multiple times and is not private working set). Windows service/SYSTEM processes in the user's session, and processes launched as another account, are excluded. The process list is not limited to published RemoteApps; it includes background processes running as the user.

Live polling maintains WinRM sessions to avoid repeatedly compiling the native API wrapper. Manual refresh and pause close those connections. On slow or unreachable hosts, a cycle can take longer than the configured refresh interval.

## Preview and build

A simulated, read-only demonstration requires no server access:

```powershell
.\AVDManager.ps1 -Demo
```

Optionally build an unsigned Windows GUI launcher executable using Windows PowerShell 5.1:

```powershell
.\Source\Build.ps1
```

The launcher opens the PowerShell WinForms application; keep the script, example config and Source folder alongside the generated AVDManager.exe. It honors the existing PowerShell execution policy. For diagnosis use the command-file launcher, which shows PowerShell errors.

The build first checks PowerShell syntax and compiles the native wrapper locally. You can run those checks independently via `Source\Test-Source.ps1`.

## Validation before production

Initial source version: not compiled or runtime-tested on Windows in the development environment. Test on a dedicated RDS/AVD test server with a disposable user and unsaved data before production use.

1. Open Demo, verify group selection, search, session selection and live/pause. Administrative actions are disabled in Demo.
2. On two test hosts, log on with the same account, disconnect one session, compare the separate rows and resource usage against Task Manager.
3. Include a nonexistent hostname; confirm its error appears without discarding working host results.
4. Force-end a harmless test process and confirm only the chosen PID on the chosen host is affected. Close/restart the process before attempting an old snapshot to verify rejection.
5. Log off only one disposable test session and verify its other session is unaffected.
6. Verify manual refresh remains paused, live refresh stops after an hour, and host requests stop when paused.

Windows WTS APIs: [Microsoft documentation](https://learn.microsoft.com/en-us/windows/win32/termserv/terminal-services-administration). Use only in authorized environments.
