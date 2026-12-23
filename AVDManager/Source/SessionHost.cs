using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Threading;

namespace Cnxa.Avd {
    // All native calls run locally on the target session host through WinRM.
    public static class SessionHost {
        [StructLayout(LayoutKind.Sequential)]
        private struct SessionEntry {
            public int Id;
            public IntPtr Station;
            public int State;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct ProcessEntry {
            public int SessionId, Pid;
            public IntPtr Name, Sid;
        }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct SessionInfo {
            public int State, Id, IncomingBytes, OutgoingBytes, IncomingFrames,
                OutgoingFrames, IncomingCompressedBytes, OutgoingCompressedBytes;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Station;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 17)] public string Domain;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 21)] public string User;
            public long ConnectTime, DisconnectTime, LastInputTime, LogonTime, CurrentTime;
        }
        [DllImport("wtsapi32.dll", EntryPoint="WTSEnumerateSessionsW", SetLastError=true)]
        private static extern bool EnumerateSessions(IntPtr server, int reserved, int version, out IntPtr buffer, out int count);
        [DllImport("wtsapi32.dll", EntryPoint="WTSEnumerateProcessesW", SetLastError=true)]
        private static extern bool EnumerateProcesses(IntPtr server, int reserved, int version, out IntPtr buffer, out int count);
        [DllImport("wtsapi32.dll", EntryPoint="WTSQuerySessionInformationW", SetLastError=true)]
        private static extern bool Query(IntPtr server, int id, int infoClass, out IntPtr buffer, out int bytes);
        [DllImport("wtsapi32.dll")]
        private static extern void WTSFreeMemory(IntPtr buffer);
        [DllImport("wtsapi32.dll", SetLastError=true)]
        private static extern bool WTSLogoffSession(IntPtr server, int sessionId, bool wait);
        [DllImport("wtsapi32.dll", SetLastError=true)]
        private static extern bool WTSDisconnectSession(IntPtr server, int sessionId, bool wait);

        public class Session {
            public int SessionId { get; set; }
            public string User { get; set; }
            public string Sid { get; set; }
            public string State { get; set; }
            public long LogonToken { get; set; }
            public string LogonUtc { get; set; }
            public string Idle { get; set; }
            public double? Cpu { get; set; }
            public double? MemoryMB { get; set; }
            public bool Partial { get; set; }
            public List<App> Apps { get; set; }
        }
        public class App {
            public int Pid { get; set; }
            public string Name { get; set; }
            public long StartToken { get; set; }
            public double? Cpu { get; set; }
            public double? MemoryMB { get; set; }
            public bool CanEnd { get; set; }
        }
        public class Snapshot {
            public string Computer { get; set; }
            public string CapturedUtc { get; set; }
            public List<Session> Sessions { get; set; }
        }
        private class Sample {
            public long Start, CpuTicks, Counter;
            public double MB;
            public string Name;
        }
        private static string QueryText(int id, int cls) {
            IntPtr p; int bytes;
            if (!Query(IntPtr.Zero,id,cls,out p,out bytes))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            try { return Marshal.PtrToStringUni(p) ?? ""; }
            finally { WTSFreeMemory(p); }
        }
        private static SessionInfo QueryInfo(int id) {
            IntPtr p; int bytes;
            if (!Query(IntPtr.Zero,id,24,out p,out bytes))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            try {
                if (bytes < Marshal.SizeOf(typeof(SessionInfo))) throw new InvalidOperationException("Incomplete WTS session identity.");
                SessionInfo s = (SessionInfo)Marshal.PtrToStructure(p,typeof(SessionInfo));
                if (s.Id != id) throw new InvalidOperationException("Session identity changed.");
                return s;
            } finally { WTSFreeMemory(p); }
        }
        private static string StateName(int i) {
            string[] names={"Active","Connected","ConnectQuery","Shadow","Disconnected","Idle","Listen","Reset","Down","Init"};
            return i >= 0 && i < names.Length ? names[i] : "Unknown";
        }
        private static List<Session> Sessions() {
            IntPtr p; int n;
            if (!EnumerateSessions(IntPtr.Zero,0,1,out p,out n)) throw new Win32Exception(Marshal.GetLastWin32Error());
            var result=new List<Session>();
            try {
                int size=Marshal.SizeOf(typeof(SessionEntry));
                for(int i=0;i<n;i++) {
                    var e=(SessionEntry)Marshal.PtrToStructure(IntPtr.Add(p,i*size),typeof(SessionEntry));
                    if(e.Id <= 0 || e.State == 6) continue;
                    string user, domain;
                    try { user=QueryText(e.Id,5); domain=QueryText(e.Id,7); }
                    catch(Win32Exception) { continue; } // session may disappear
                    if(String.IsNullOrWhiteSpace(user)) continue;
                    var s=new Session { SessionId=e.Id, User=String.IsNullOrWhiteSpace(domain)?user:domain+"\\"+user,
                        State=StateName(e.State), Apps=new List<App>() };
                    try {
                        var info=QueryInfo(e.Id);
                        s.LogonToken=info.LogonTime;
                        if(info.LogonTime>0) s.LogonUtc=DateTime.FromFileTimeUtc(info.LogonTime).ToString("o");
                        if(info.LastInputTime>0 && info.CurrentTime>=info.LastInputTime)
                            s.Idle=TimeSpan.FromTicks(info.CurrentTime-info.LastInputTime).ToString(@"d\.hh\:mm\:ss");
                    } catch(Exception) { s.Partial=true; }
                    try { s.Sid=((SecurityIdentifier)new NTAccount(s.User).Translate(typeof(SecurityIdentifier))).Value; }
                    catch(IdentityNotMappedException) { s.Partial=true; }
                    catch(SystemException) { s.Partial=true; }
                    result.Add(s);
                }
            } finally { WTSFreeMemory(p); }
            return result;
        }
        // Map only processes actually owned by the interactive user; SYSTEM and
        // service processes in the same Windows session are deliberately excluded.
        private static Dictionary<int,string> OwnedPids(Session s) {
            var sessions=new Dictionary<int,string>();
            if(!String.IsNullOrEmpty(s.Sid)) sessions.Add(s.SessionId,s.Sid);
            return OwnedPids(sessions);
        }
        private static Dictionary<int,string> OwnedPids(Dictionary<int,string> sessions) {
            var result=new Dictionary<int,string>();
            if(sessions.Count==0) return result;
            IntPtr p; int n;
            if(!EnumerateProcesses(IntPtr.Zero,0,1,out p,out n)) throw new Win32Exception(Marshal.GetLastWin32Error());
            try {
                int size=Marshal.SizeOf(typeof(ProcessEntry));
                for(int i=0;i<n;i++) {
                    var e=(ProcessEntry)Marshal.PtrToStructure(IntPtr.Add(p,i*size),typeof(ProcessEntry));
                    string sid;
                    if(e.Pid<=0 || e.Sid==IntPtr.Zero || !sessions.TryGetValue(e.SessionId,out sid)) continue;
                    if(String.Equals(new SecurityIdentifier(e.Sid).Value,sid,StringComparison.Ordinal))
                        result[e.Pid]=sid;
                }
            } finally { WTSFreeMemory(p); }
            return result;
        }
        private static Dictionary<int,string> SidMap(List<Session> sessions) {
            var m=new Dictionary<int,string>();
            foreach(var s in sessions) if(!String.IsNullOrEmpty(s.Sid)) m[s.SessionId]=s.Sid;
            return m;
        }
        private static Sample Read(Process p) {
            var start=p.StartTime.ToUniversalTime().Ticks;
            var cpu=p.TotalProcessorTime.Ticks;
            var counter=Stopwatch.GetTimestamp();
            return new Sample { Start=start, CpuTicks=cpu, Counter=counter,
                MB=p.WorkingSet64/1048576.0, Name=p.ProcessName+".exe" };
        }
        private static bool ProtectedName(string name) {
            string[] blocked={"csrss.exe","winlogon.exe","wininit.exe","lsass.exe","services.exe",
                "smss.exe","system.exe","svchost.exe","dwm.exe","fontdrvhost.exe","logonui.exe",
                "userinit.exe","rdpclip.exe","rdpinit.exe","rdpshell.exe"};
            foreach(string item in blocked) if(String.Equals(item,name,StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }
        public static Snapshot Capture() {
            var firstSessions=Sessions();
            var first=new Dictionary<int,Sample>();
            foreach(var pid in OwnedPids(SidMap(firstSessions)).Keys) {
                try { using(var p=Process.GetProcessById(pid)) first[pid]=Read(p); }
                catch(ArgumentException) {} catch(InvalidOperationException) {} catch(Win32Exception) {}
            }
            Thread.Sleep(750);
            var sessions=Sessions();
            var byId=new Dictionary<int,Session>();
            foreach(var s in sessions) byId[s.SessionId]=s;
            var owners=OwnedPids(SidMap(sessions));
            foreach(var entry in owners) {
                try {
                    using(var p=Process.GetProcessById(entry.Key)) {
                        Session s;
                        if(!byId.TryGetValue(p.SessionId,out s) || s.Sid!=entry.Value) continue;
                        var b=Read(p);
                        Sample a; double? cpu=null;
                        if(first.TryGetValue(entry.Key,out a) && a.Start==b.Start && b.Counter>a.Counter && b.CpuTicks>=a.CpuTicks) {
                            double elapsed=(b.Counter-a.Counter)/(double)Stopwatch.Frequency;
                            cpu=Math.Round(100.0*(b.CpuTicks-a.CpuTicks)/TimeSpan.TicksPerSecond/elapsed/Environment.ProcessorCount,2);
                        }
                        s.Apps.Add(new App { Pid=entry.Key, Name=b.Name, StartToken=b.Start, Cpu=cpu,
                            MemoryMB=Math.Round(b.MB,1), CanEnd=s.LogonToken>0 && !ProtectedName(b.Name) });
                        if(!cpu.HasValue) s.Partial=true;
                    }
                } catch(ArgumentException) {} catch(InvalidOperationException) {} catch(Win32Exception) {
                    // Inaccessible process: do not present aggregate as complete.
                    foreach(var s in sessions) if(s.Sid==entry.Value) s.Partial=true;
                }
            }
            foreach(var s in sessions) {
                if(String.IsNullOrEmpty(s.Sid)) continue;
                double cpu=0, mem=0; bool hasCpu=s.Apps.Count==0;
                foreach(var a in s.Apps) {
                    if(a.Cpu.HasValue) {cpu+=a.Cpu.Value; hasCpu=true;}
                    if(a.MemoryMB.HasValue) mem+=a.MemoryMB.Value;
                }
                s.MemoryMB=Math.Round(mem,1);
                if(hasCpu) s.Cpu=Math.Round(cpu,2);
            }
            return new Snapshot { Computer=Environment.MachineName, CapturedUtc=DateTime.UtcNow.ToString("o"), Sessions=sessions };
        }
        private static Session Validate(int id,string user,string sid,long logon) {
            if(id<=0 || logon<=0) throw new InvalidOperationException("No valid session identity; refresh first.");
            foreach(var s in Sessions()) {
                if(s.SessionId==id && s.LogonToken==logon &&
                    String.Equals(s.User,user,StringComparison.OrdinalIgnoreCase) && s.Sid==sid && !String.IsNullOrEmpty(sid))
                    return s;
            }
            throw new InvalidOperationException("The selected session no longer matches. Refresh and retry.");
        }
        public static void ValidatePowerShell(int id,string user,string sid,long logon,bool visible) {
            var s=Validate(id,user,sid,logon);
            if(s.State!="Active" && s.State!="Connected" && (visible || s.State!="Disconnected"))
                throw new InvalidOperationException("The selected session is not available for this operation. Refresh and retry.");
        }
        public static void Logoff(int id,string user,string sid,long logon) {
            Validate(id,user,sid,logon);
            if(!WTSLogoffSession(IntPtr.Zero,id,false)) throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        public static void Disconnect(int id,string user,string sid,long logon) {
            var s=Validate(id,user,sid,logon);
            if(s.State!="Active" && s.State!="Connected")
                throw new InvalidOperationException("The selected session is no longer connected. Refresh and retry.");
            if(!WTSDisconnectSession(IntPtr.Zero,id,true))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        public static void EndProcess(int id,string user,string sid,long logon,int pid,long start) {
            var s=Validate(id,user,sid,logon);
            if(pid<=0 || start<=0 || !OwnedPids(s).ContainsKey(pid))
                throw new InvalidOperationException("Process no longer belongs to the selected user/session.");
            using(var p=Process.GetProcessById(pid)) {
                // Hold an OS process handle while checking identity and terminating.
                IntPtr handle=p.Handle;
                if(p.SessionId!=id || p.StartTime.ToUniversalTime().Ticks!=start || ProtectedName(p.ProcessName+".exe"))
                    throw new InvalidOperationException("Process changed or is protected. Refresh and retry.");
                Validate(id,user,sid,logon);
                p.Kill();
            }
        }
    }
}

