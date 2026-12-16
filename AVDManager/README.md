# CNXA AVD Manager

An agentless Windows desktop utility for administering classic RDS and Azure Virtual Desktop session hosts directly. It does not require the Azure portal, an Azure subscription credential, the AVD broker API or a service installed on the session host.

## Features

- Startup defaults to **All host groups**. Select a specific host group to query only its hosts, or select All host groups again to return to the combined overview. Hostnames shared by several groups are queried once per snapshot.
- One row per Windows session (including disconnected sessions); duplicate user names on different hosts or session IDs are separate.
- User, server, session ID, state, CPU, working-set memory, logon and idle time.
- Select a row to display user-owned processes, with CPU, memory and PID.
- Disconnect precisely one active/connected session without logging off, log off a session, or force-end one selected process after confirmation. Disconnect leaves applications running, subject to the server's disconnected-session time-limit policy. The host checks the session's account, SID and original logon timestamp and, for termination, the process start timestamp and owner. Common Windows infrastructure processes are blocked. Existing privileges are required; unsaved data may be lost.
- Startup performs one snapshot, then remains paused. Refresh manually or enable live polling; live polling automatically pauses after the configured live duration (60 minutes by default) and closes its remote sessions. An already-running snapshot may finish after pause. No overlapping collection.
- Failed hosts are identified separately; stale rows from failed hosts are not retained once a new result arrives.
- Search by account or host; sortable session/process columns; edit and reload host groups. Click any column header to sort; click it again to reverse the arrow and sort direction. CPU, memory, PID, session ID and idle duration are compared numerically rather than alphabetically. Both lists remember their independent column sort and direction even across empty snapshots, group changes and refreshes; scroll position and selected row are also retained where possible. Processes initially sort by CPU descending.

## Start

1. Download this complete directory (including Source) or clone the repository.
2. Run `Start-AVDManager.cmd` from a Windows domain-connected admin workstation. The first run creates a local configuration using the example group names, but with empty host lists, so no remote connections are made. The example file contains illustrative server names only. Do not copy placeholder hostnames into a live configuration.
3. Click **Edit host groups** and modify `AVDManager.config.json`. Save, then click **Reload config**.

For example, using fictitious server names:

```json
{
  "RefreshSeconds": 5,
  "LiveDurationMinutes": 60,
  "HostGroups": [
    {"Name":"Office","Hosts":["server1","server2"]},
    {"Name":"Finance","Hosts":["server3","server4"]},
    {"Name":"Engineering","Hosts":["server5","server6"]},
    {"Name":"Support","Hosts":["server7","server8"]}
  ]
}
```

Add as many groups or servers as needed. Set RefreshSeconds to an integer from 3 to 300. The default is 5 seconds between completed samples and the next scan. Set LiveDurationMinutes to an integer from 1 to 1440 (default 60, also used when omitted in older configuration files). The timer starts when Start live is clicked and is not reset when switching host groups. Reload config pauses live polling; start live again to apply the updated duration. All host groups is a reserved group name. Keep the local configuration private (it is ignored by Git).

## Downloaded script blocked by Windows

If Windows PowerShell reports that AVDManager.ps1 is not digitally signed, check the effective policy with `Get-ExecutionPolicy -List`. Under RemoteSigned, a reviewed script downloaded from GitHub can be blocked due to the Internet zone marker. After reviewing the source and verifying that it is trusted, open PowerShell in this directory and run:

```powershell
Unblock-File -LiteralPath .\AVDManager.ps1
```

Then run Start-AVDManager.cmd again. No execution policy is changed. If building the optional launcher, also review and unblock the downloaded Source\Build.ps1 and Source\Test-Source.ps1 files individually as needed. If policy requires AllSigned (including through Group Policy), sign the scripts using your organization's trusted code-signing certificate instead; do not lower or bypass that policy.

## Requirements

- Windows PowerShell 5.1, .NET Framework and an interactive Windows desktop.
- Domain connectivity, DNS, a working WinRM endpoint on each session host, and Kerberos authentication using the current Windows identity. Prefer FQDNs; no stored passwords, TrustedHosts changes, or bypass of execution policy. Respect your organization's script-signing policy.
- Sufficient rights to enumerate all users and their processes through the remote endpoint, compile the small native API wrapper with Add-Type, and perform logoff/termination. Typically an authorized Windows server administrator for the first test.
- On the management workstation test `Test-WSMan -ComputerName server1 -Authentication Kerberos` and `Invoke-Command -ComputerName server1 -Authentication Kerberos -ScriptBlock { whoami }`.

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

1. Open Demo, verify startup shows all eight example hosts; select a group and then return to All host groups. Verify search, session selection and live/pause. Administrative actions are disabled in Demo.
2. On two test hosts, log on with the same account, disconnect one session, compare the separate rows and resource usage against Task Manager.
3. Include a nonexistent hostname; confirm its error appears without discarding working host results.
4. Force-end a harmless test process and confirm only the chosen PID on the chosen host is affected. Close/restart the process before attempting an old snapshot to verify rejection.
5. Disconnect one disposable connected test session and verify it becomes Disconnected, its processes remain running, and the same user can reconnect. Verify the other session is unaffected. Then log off only the selected disposable test session.
6. With enough sessions and processes to scroll, select a session, scroll both lists down, sort a column and enable live refresh. Verify both lists keep their viewport and chosen sort across updates. Click several headers in each table, verify ascending/descending arrows, numeric ordering, and sort retention after temporarily getting an empty result. Changing to another session resets the process viewport.
7. Verify manual refresh remains paused, live refresh stops after the configured duration (try LiveDurationMinutes: 1 on a test configuration), and host requests stop when paused.

Windows WTS APIs: [Microsoft documentation](https://learn.microsoft.com/en-us/windows/win32/termserv/terminal-services-administration). Use only in authorized environments.
