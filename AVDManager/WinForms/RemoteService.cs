using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Threading.Tasks;

namespace Cnxa.Avd.WinForms {
    // C# owns connections, scheduling, errors and disposal. Remote operations are
    // plain source resources because the hosts have Windows PowerShell, not an installed agent.
    internal sealed class RemoteService : IDisposable {
        private readonly string native=Resources.Text("SessionHost.cs"), script=Resources.Text("RemoteOperations.ps1");
        private readonly Dictionary<string,Runspace> sessions=new Dictionary<string,Runspace>(StringComparer.OrdinalIgnoreCase);
        private readonly object gate=new object();
        private bool disposed;
        private Runspace Connection(string host) {
            lock(gate) {
                if(disposed) throw new ObjectDisposedException("RemoteService");
                Runspace r;
                if(sessions.TryGetValue(host,out r)) {
                    if(r.RunspaceStateInfo.State==RunspaceState.Opened) return r;
                    sessions.Remove(host); r.Dispose();
                }
            }
            var info=new WSManConnectionInfo(new Uri("http://"+host+":5985/wsman"),"http://schemas.microsoft.com/powershell/Microsoft.PowerShell",(PSCredential)null) { AuthenticationMechanism=AuthenticationMechanism.Kerberos,OpenTimeout=6000,OperationTimeout=30000,IdleTimeout=120000 };
            var created=RunspaceFactory.CreateRunspace(info);
            try {
                created.Open();
                lock(gate) { if(disposed) throw new ObjectDisposedException("RemoteService"); sessions.Add(host,created); }
                return created;
            } catch { created.Dispose(); throw; }
        }
        private string Invoke(string host,string operation,Hashtable target) {
            var r=Connection(host);
            using(var ps=PowerShell.Create()) {
                ps.Runspace=r;
                ps.AddScript(script).AddArgument(native).AddArgument(operation).AddArgument(target);
                var result=ps.Invoke();
                if(ps.HadErrors||result.Count!=1||result[0].Properties["Payload"]==null) throw new InvalidOperationException(String.Join("; ",ps.Streams.Error.Select(e=>e.ToString()))+" No valid response.");
                return Convert.ToString(result[0].Properties["Payload"].Value);
            }
        }
        internal HostResult[] Snapshot(string[] hosts,bool keep) {
            CloseExcept(hosts);
            var results=new HostResult[hosts.Length];
            Parallel.For(0,hosts.Length,new ParallelOptions{MaxDegreeOfParallelism=8},i=>{
                var host=hosts[i];
                try {results[i]=new HostResult{Host=host,Data=Settings.Json().Deserialize<SnapshotData>(Invoke(host,"Snapshot",null))};}
                catch(Exception e){results[i]=new HostResult{Host=host,Error=e.Message};}
            });
            if(!keep) CloseExcept(new string[0]);
            return results;
        }
        internal string Action(SessionRow row,ProcessData process,string operation,string command,bool userPowerShellEnabled) {
            if((operation=="StartPowerShell"||operation=="RunPowerShell")&&!userPowerShellEnabled) throw new InvalidOperationException("User PowerShell is disabled pending authorized review.");
            if(!new[]{"Logoff","Disconnect","EndProcess","StartPowerShell","RunPowerShell"}.Contains(operation)) throw new InvalidOperationException("Unknown operation.");
            var s=row.Session;var t=new Hashtable{{"SessionId",s.SessionId},{"User",s.User},{"Sid",s.Sid},{"LogonToken",s.LogonToken}};
            if(process!=null){t["Pid"]=process.Pid;t["StartToken"]=process.StartToken;}
            if(command!=null)t["Command"]=command;
            CloseExcept(new[]{row.Host});
            try{return Invoke(row.Host,operation,t);}finally{CloseExcept(new string[0]);}
        }
        internal void CloseExcept(string[] keep) {
            List<Runspace> closing=new List<Runspace>();
            lock(gate){foreach(var k in sessions.Keys.ToArray())if(!keep.Contains(k,StringComparer.OrdinalIgnoreCase)){closing.Add(sessions[k]);sessions.Remove(k);}}
            foreach(var r in closing)try{r.Dispose();}catch{};
        }
        public void Dispose(){lock(gate){disposed=true;}CloseExcept(new string[0]);}
    }
}
