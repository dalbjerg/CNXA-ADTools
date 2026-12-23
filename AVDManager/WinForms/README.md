# AVD Manager – C# WinForms migration (review only)

This is a parallel source implementation of CNXA AVD Manager for Windows. The existing PowerShell-based GUI is not used by this application. The executable is a normal Windows x64 .NET Framework GUI assembly compiled from C#; there is no native launcher or compressed PowerShell command-line payload. Windows PowerShell 5.1's installed managed SDK is used for authorized Kerberos remoting and AD module cmdlets. The target host still needs the ordinary WinRM endpoint; the plain remote operations script and existing C# WTS helper are manifest resources so there is no second executable or installed service. The ordinary remote operation source is available for review. No execution-policy override, additional endpoint privilege, or antivirus exception is part of the build.

## Status and safety

**Review only.** Defender classified the previous `AVDManager.exe` as malicious; that detection has not been resolved. This branch is a maintainability/architecture migration, not an antivirus workaround. Neither the old nor new binary should be distributed or used on a production host pending independent source and security review and Microsoft classification of the flagged file. CI compiles and checks the offline demo without publishing its executable. There is no assurance that any future build is accepted by Defender. Sign a validated release using the organization's trusted code-signing certificate.

The original two user-context PowerShell operations remain available in source without introducing any new execution techniques. They are disabled by default and also disabled in demo. Do not enable them unless the security review has approved the functionality, an authorized administrator has permission for the specific user's session, and Windows integration tests pass. Other administrative actions also require authorization, current account privileges, an exact session identity, and confirmation. Task Scheduler and PowerShell policies continue to apply. No credentials or real customer values are included.

## Build and configuration

Requires Windows x64 with .NET Framework 4.8 or later and Windows PowerShell 5.1. RSAT AD DS tools are required for AD features. Run from a reviewed source checkout in Windows PowerShell 5.1, preserving effective script and application-control policies:

```powershell
.\AVDManager\WinForms\Build.ps1 -SelfTest
```

This compiles `WinForms\bin\AVDManager.exe` and checks offline demo form initialization, sample session/process and AD displays, filtering, and read-only guards. It does not publish the EXE, connect to a session host, or assess antivirus classification. Do not copy the resulting test binary into production. The application requires the installed Windows runtime, but does not require companion DLLs, scripts, installers or an additional service. The eventual approved deployment contains the one executable and the local JSON file.

The EXE accepts `-Demo` for read-only fictitious data. Its `AVDManager.config.json` is located alongside the EXE and uses the existing schema unchanged. Existing configs need no edit for session and group management. New configs start with empty host lists and disabled group management. The optional `UserPowerShellEnabled` boolean defaults to `false` pending review; do not enable it until approval and testing. Real configuration is ignored by Git.

## Feature parity targets

- Sessions tab: all or selected host groups, deduplicated Kerberos WinRM queries with parallel host collection, failure reporting, CPU and working-set snapshots, user/host filter, process list, independent sorting, retained scroll position and selected session/process identifiers, manual and live refresh with automatic stop.
- Administrative actions: confirmed disconnect, logoff and termination of the selected eligible process, native WTS checks for current user SID, session ID and logon token/process start token, never in demo.
- AD groups tab: configured security-group prefix and parent scope, direct members, LDAP-safe search, add/remove select users, copy selected/all direct user members to a group, create empty security group. No nested-group changes, implicit Entra synchronization or Azure app assignments.
- PowerShell menu: previous interactive launch and command/output operations, authorization/confirmation, disabled pending review as above. RemoteApp visibility and Windows operation are unverified.

## Validation gates

1. Windows CI: compile C# against installed .NET Framework/Windows PowerShell SDK, parse PS scripts and compile native WTS source, run offline demo form initialization, sample session/process and AD displays, filtering, and read-only guards. Check the build log and independently review generated binaries.
2. Windows UI: launch read-only demo after approval, verify tabs, labels, layout at 100/125/150% scaling, session/host selection, filtering, sorting, scroll retention, and session/process selection. Verify no remote call in demo.
3. Authorized test host: verify snapshots and metrics against Task Manager, a failed host, domain Kerberos, duplicate/disconnected sessions, live timeout, stale session/process validation, disconnect/logoff and a harmless test process. Verify resource cleanup on pause, refresh and close.
4. Disposable AD OU: configure test security groups, check prefix/parent restrictions, search Unicode and LDAP-special characters, add/remove/copy/repeat and denied access, group creation, no nested changes. Test old config and missing RSAT.
5. Independently security-review user-context operations, existing task script, audit and cleanup, then test on isolated Windows RDS/AVD hosts only after permission. Verify user SID/session, no elevation, errors and timeouts, correct output and ACLs, simultaneous/stale session rejection, RemoteApp visibility, and no residual tasks/files. Confirm Microsoft Defender assessment with security team before release.
6. Review code signing/release provenance and the previous detection with Microsoft Security Intelligence. Do not add Defender exclusions or lower endpoint policies.

The migration is intended as a source-review branch, not yet a replacement production release. The original source remains in the repository for historical comparison; the previous flagged EXE is excluded from this review branch. Do not run the flagged build.
