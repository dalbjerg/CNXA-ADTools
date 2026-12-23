# CNXA AVD Manager

> **Source review branch:** The previous portable executable was flagged by Microsoft Defender and is intentionally not distributed from this branch. See the [C# WinForms migration](WinForms/README.md) for source, build validation and security-review gates. Do not run or distribute the previously flagged binary pending independent review.

A personal CNXA-ADTools utility developed and maintained by **Kenneth Dalbjerg**.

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

## Download and setup

1. Download [AVDManager.exe](AVDManager.exe?raw=true) (Windows x64) and save it to a writable folder.
2. Double-click the executable. On the first run, it creates `AVDManager.config.json` in the same folder with empty host lists. No servers are contacted until you configure them.
3. Click **Edit host groups** and modify the local configuration file. Save it, then click **Reload config**.

For an existing installation, close the application, replace the EXE and retain your existing `AVDManager.config.json`. All runtime application source is embedded in the EXE, so the CMD, PowerShell and Source files are not needed for normal use. The executable is unsigned; verify the publisher/source and follow your organization's application-control policies.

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

## PowerShell in a user session

Right-click a session row and choose one of the following actions:

- **Start PowerShell in user session** opens Windows PowerShell for the selected connected user. It is an interactive window for the user, not a remote terminal for the administrator. The window may not be surfaced by a RemoteApp-only client. It remains open until the user closes it or logs off.
- **Run PowerShell command as user** opens a command dialog prefilled with a harmless identity check. Enter up to 2,000 characters of PowerShell, confirm the account, host and session, and view/copy the resulting text in AVD Manager. Active and disconnected sessions are supported. Output includes all redirected PowerShell streams (up to approximately 64K characters); inspect the output for non-terminating and native-command errors. It is not a continuous terminal: interactive prompts are not supported and the task has a one-minute execution limit. A script that exits early or spawns independent processes may not return a completion marker; a timeout is not proof that no changes occurred.

Both actions use the current authorized administrator's existing Kerberos WinRM connection and a temporary, triggerless Windows Scheduled Task registered with an interactive token and limited run level. The host validates the account, SID, session ID and original logon timestamp immediately before requesting the launch; the launched PowerShell checks its own account SID and session ID before running the command. No passwords, execution-policy changes, SYSTEM execution or additional service are used. The existing user token's privileges and application-control restrictions still apply. The session can change between checks; do not retry an uncertain outcome without checking the selected session. The administrator must have permission to register and run a task for the target user's interactive session. Demo mode never executes these actions.

The command/output are visible to the selected user and may be recorded by Windows Task Scheduler, PowerShell logs or endpoint security tools. Do not enter credentials or secrets. Output is user-produced and is not tamper-proof; the tool does not store it in the local configuration. The task and ACL-restricted temporary output files are removed after the operation under normal conditions. If cleanup is interrupted, inspect the host for `CNXA-AVD-PowerShell-*` tasks and similarly named folders under `%SystemRoot%\Temp`; do not remove an active operation. A task without triggers does not start on its own. Obtain authorization before executing commands in another user's session.

Microsoft references: [RunEx](https://learn.microsoft.com/en-us/windows/win32/api/taskschd/nf-taskschd-iregisteredtask-runex), [Task Scheduler security contexts](https://learn.microsoft.com/en-us/windows/win32/taskschd/security-contexts-for-running-tasks).

## Active Directory group administration

The **AD groups** tab lists configured on-premises AD security groups and their direct members (name, sAMAccountName and object type). Search for users by partial display name, account name or UPN, select one or several results and add them to the selected group. Select direct user members to remove them or copy them to another listed group. **Copy all users** copies every direct user in the displayed member list; it never removes members from the source group. Existing target members are skipped. Nested groups are displayed but not expanded, copied or removed. Administrative changes require confirmation and use the current Windows identity; failures are reported per user.

Group management is disabled by default, so old configuration files continue to work. Add the following optional property to the existing JSON object (keep the existing HostGroups):

```json
"GroupManagement": {
  "Enabled": true,
  "Server": "",
  "TemplateGroup": "Office RDS Notepad",
  "NamePrefixes": ["Office RDS ", "Engineering RDS "]
}
```

Specify the actual existing template group's sAMAccountName, DN or GUID and an optional writable DC FQDN. Leave Server blank to discover a writable DC in the current domain. The tool lists only security groups in the template group's immediate parent OU/container that start with one of the configured prefixes. New groups are empty security groups in that same container with the template's group scope, and must match a configured prefix. It does not copy ACLs or memberships when creating a group. Keep the actual domain settings in your local ignored JSON file.

Requires the Windows ActiveDirectory PowerShell module (RSAT AD DS tools), domain connectivity including AD Web Services, and delegated rights to read users/groups and change membership or create security groups in that OU. No stored credentials. The configured scope is a UI guard, not an AD authorization boundary; enforce least privilege in AD itself. Directory operations run on demand and may briefly block the UI during slow DC responses. Demo mode is read-only and does not connect to AD.

Group changes are made to on-premises AD. Entra Connect synchronization, Azure Virtual Desktop application registration and Azure RBAC assignment are separate operations; creating a group here does not create a RemoteApp.

## Running the source version and script signing

The portable EXE is the recommended download. To run the source instead, download the complete directory and start `Start-AVDManager.cmd`.


If Windows PowerShell reports that AVDManager.ps1 is not digitally signed, check the effective policy with `Get-ExecutionPolicy -List`. Under RemoteSigned, a reviewed script downloaded from GitHub can be blocked due to the Internet zone marker. After reviewing the source and verifying that it is trusted, open PowerShell in this directory and run:

```powershell
Unblock-File -LiteralPath .\AVDManager.ps1
```

Then run Start-AVDManager.cmd again. No execution policy is changed. If building the optional launcher, also review and unblock the downloaded Source\Build.ps1 and Source\Test-Source.ps1 files individually as needed. If policy requires AllSigned (including through Group Policy), sign the scripts using your organization's trusted code-signing certificate instead; do not lower or bypass that policy.

## Requirements

- Windows x64, Windows PowerShell 5.1, .NET Framework and an interactive Windows desktop. Windows PowerShell is built into supported Windows client and server editions; no extra application installation is required.
- Domain connectivity, DNS, a working WinRM endpoint on each session host, and Kerberos authentication using the current Windows identity. Prefer FQDNs; no stored passwords, TrustedHosts changes, or execution-policy overrides. The executable runs embedded PowerShell code; application-control, language-mode and other endpoint restrictions still apply.
- Sufficient rights to enumerate all users and their processes through the remote endpoint, compile the small native API wrapper with Add-Type, and perform session disconnect, logoff or process termination. Typically an authorized Windows server administrator for the first test.
- On the management workstation test `Test-WSMan -ComputerName server1 -Authentication Kerberos` and `Invoke-Command -ComputerName server1 -Authentication Kerberos -ScriptBlock { whoami }`.

The tool calls the local Windows Terminal Services API on each host over WinRM. It supports domain-connected session hosts; Entra-only joined servers and other domains without Kerberos trust are not included in this initial implementation. No service is installed and no persistent changes are made to the hosts.

## Metrics

CPU is sampled from process CPU time across a short (~750 ms) wall-clock window, normalized by logical processor count of that host. It is not historical CPU time, and can differ from Task Manager. New/inaccessible processes may have missing CPU or memory readings; partial data is marked. Working set is resident physical memory per user-owned process, summed by session (it can count shared pages multiple times and is not private working set). Windows service/SYSTEM processes in the user's session, and processes launched as another account, are excluded. The process list is not limited to published RemoteApps; it includes background processes running as the user.

Live polling maintains WinRM sessions to avoid repeatedly compiling the native API wrapper. Manual refresh and pause close those connections. On slow or unreachable hosts, a cycle can take longer than the configured refresh interval.

## Demo mode and build

The read-only demo uses simulated data and makes no remote connections:

```powershell
.\AVDManager.exe -Demo
```

You can also run the source directly via `AVDManager.ps1 -Demo`.

The portable launcher is a native Windows x64 GUI executable. Its compressed payload embeds the GUI script, the WinRM worker, the native Windows API wrapper and the generic configuration example. The launcher starts Windows PowerShell 5.1 without a visible console, uses the executable directory for the local JSON file and does not change execution policy or extract script files.

Build on Linux with Python 3, x86-64 GCC and GNU binutils (with the i386pep linker target):

```bash
python3 AVDManager/Source/Build.py
```

Or build on Windows in an x64 Visual Studio Native Tools prompt with Python 3 installed:

```powershell
.\Source\Build.ps1
```

The Windows build first validates PowerShell syntax and compiles the session wrapper. Run `Source\Test-Source.ps1` for those checks separately. The cross-build produces the unsigned EXE in the AVDManager directory.

## Troubleshooting

If a host cannot respond, check DNS and WinRM TCP 5985 from the management workstation:

```powershell
Test-NetConnection server1 -Port 5985
Test-WSMan -ComputerName server1 -Authentication Kerberos
```

Verify the WinRM service, the target server's host firewall and any inter-site/network firewalls. Restrict management access to authorized systems. Successful ping alone does not establish that the WinRM port is accessible.

## Validation before production

PowerShell session action update: Linux cross-build and embedded payload verification are available, but Windows runtime testing is required before production. Run the existing Source\Test-Source.ps1 first, then on a disposable RDS/AVD session:

- Verify right-click selects the intended row, that both actions are disabled in Demo, and that cancel does not start a task. Open a shell in an active session and check `whoami`, `$env:USERPROFILE`, `(Get-Process -Id $PID).SessionId` and HKCU. Check whether it surfaces in both desktop and RemoteApp clients.
- Run the default identity probe and `Get-ItemProperty HKCU:\Environment`; verify output and Copy output, including Unicode, error output, multi-line commands and truncation. Test a disconnected session and two sessions for the same account. Verify a stale snapshot after logoff/reconnect is rejected.
- Verify denied Task Scheduler permissions, policy blocks, timeouts and early exits give a clear failure rather than a false success. Verify no temporary files/tasks remain after ordinary completion, failure and timeout; an interactive shell must remain open after its task registration is deleted. Confirm output files cannot be accessed by unrelated ordinary users.

Group tab update: the executable has been cross-built and its embedded payload checked on Linux. Windows PowerShell, WinForms and live AD operations still require validation on Windows:

- Run Source\Test-Source.ps1 and the EXE with -Demo; switch tabs and verify the simulated group members and existing session functions.
- Enable the tab against a test OU with disposable groups. Verify only matching security groups appear, search by name and account, add/remove selected users, copy selected/all users (source unchanged, duplicates skipped), and create an empty group. Test denied permissions and nested groups. Confirm changes on the configured DC.
- Reload an older config without GroupManagement; group administration should be disabled while the session functions continue working.


Build status: the Windows x64 native launcher was cross-compiled; its PE architecture, imports and complete embedded payload were verified. The project maintainer has confirmed that the portable EXE works on Windows. This is a practical runtime check, not an exhaustive test of every administrative operation or Windows version. Test on a dedicated RDS/AVD test server with a disposable user and unsaved data before production use.

1. Open Demo, verify startup shows all eight example hosts; select a group and then return to All host groups. Verify search, session selection and live/pause. Administrative actions are disabled in Demo.
2. On two test hosts, log on with the same account, disconnect one session, compare the separate rows and resource usage against Task Manager.
3. Include a nonexistent hostname; confirm its error appears without discarding working host results.
4. Force-end a harmless test process and confirm only the chosen PID on the chosen host is affected. Close/restart the process before attempting an old snapshot to verify rejection.
5. Disconnect one disposable connected test session and verify it becomes Disconnected, its processes remain running, and the same user can reconnect. Verify the other session is unaffected. Then log off only the selected disposable test session.
6. With enough sessions and processes to scroll, select a session, scroll both lists down, sort a column and enable live refresh. Verify both lists keep their viewport and chosen sort across updates. Click several headers in each table, verify ascending/descending arrows, numeric ordering, and sort retention after temporarily getting an empty result. Changing to another session resets the process viewport.
7. Verify manual refresh remains paused, live refresh stops after the configured duration (try LiveDurationMinutes: 1 on a test configuration), and host requests stop when paused.

Windows WTS APIs: [Microsoft documentation](https://learn.microsoft.com/en-us/windows/win32/termserv/terminal-services-administration). Use only in authorized environments. This project is not affiliated with or endorsed by Microsoft.

[Back to CNXA-ADTools](../)

## Authorship and intellectual property

CNXA-ADTools and its utilities are personal software projects developed and maintained by **Kenneth Dalbjerg** and published under the CNXA-ADTools name.

The use of the CNXA name and references to [Connexa A/S](https://cnxa.dk) identify the branding under which the utilities are made available. Such references and publication do not in themselves establish corporate ownership or constitute an assignment or transfer of intellectual property rights.

Kenneth Dalbjerg reserves all intellectual property rights that he holds in these projects, subject to the applicable software licenses and third-party rights. Nothing in this notice alters existing contractual or statutory rights or obligations.


