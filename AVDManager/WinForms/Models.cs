using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace Cnxa.Avd.WinForms {
    public sealed class HostGroup { public string Name { get; set; } public string[] Hosts { get; set; } }
    public sealed class GroupSettings { public bool Enabled { get; set; } public string Server { get; set; } public string TemplateGroup { get; set; } public string[] NamePrefixes { get; set; } }
    public sealed class Settings {
        public int RefreshSeconds { get; set; }
        public int LiveDurationMinutes { get; set; }
        public HostGroup[] HostGroups { get; set; }
        public GroupSettings GroupManagement { get; set; }
        // Explicit opt-in; pending security validation. Older JSON remains valid.
        public bool UserPowerShellEnabled { get; set; }
        public Settings() { RefreshSeconds=5; LiveDurationMinutes=60; GroupManagement=new GroupSettings(); }
        public static string PathName { get { return Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"AVDManager.config.json"); } }
        public static Settings Load(bool demo) {
            var json = Json();
            if(demo) return json.Deserialize<Settings>(Resources.Text("Example.json"));
            if(!File.Exists(PathName)) {
                var initial=json.Deserialize<Settings>(Resources.Text("Example.json"));
                foreach(var group in initial.HostGroups) group.Hosts=new string[0];
                File.WriteAllText(PathName,json.Serialize(initial),new System.Text.UTF8Encoding(false));
            }
            var settings=json.Deserialize<Settings>(File.ReadAllText(PathName));
            if(settings==null) throw new InvalidDataException("Configuration must be a JSON object.");
            if(settings.RefreshSeconds<3||settings.RefreshSeconds>300||settings.LiveDurationMinutes<1||settings.LiveDurationMinutes>1440) throw new InvalidDataException("RefreshSeconds must be 3–300 and LiveDurationMinutes 1–1440.");
            if(settings.HostGroups==null||settings.HostGroups.Length==0) throw new InvalidDataException("Configure at least one host group.");
            var names=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach(var group in settings.HostGroups) {
                if(group==null||String.IsNullOrWhiteSpace(group.Name)||group.Name.Equals("All host groups",StringComparison.OrdinalIgnoreCase)||!names.Add(group.Name)||group.Hosts==null) throw new InvalidDataException("Host groups must have unique, nonempty names and a Hosts array.");
                var hosts=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach(var host in group.Hosts) if(host==null||!Regex.IsMatch(host,@"^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$")||!hosts.Add(host)) throw new InvalidDataException("Invalid or duplicate hostname in "+group.Name);
            }
            if(settings.GroupManagement==null) settings.GroupManagement=new GroupSettings();
            return settings;
        }
        public IEnumerable<string> HostsFor(string name) { return HostGroups.Where(g=>name=="All host groups"||g.Name==name).SelectMany(g=>g.Hosts).Distinct(StringComparer.OrdinalIgnoreCase); }
        internal static JavaScriptSerializer Json() { return new JavaScriptSerializer { MaxJsonLength=16*1024*1024, RecursionLimit=64 }; }
    }
    internal static class Resources {
        internal static string Text(string name) { using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) { if(stream==null) throw new InvalidDataException("Missing resource "+name); using(var reader=new StreamReader(stream)) return reader.ReadToEnd(); } }
    }
    public sealed class SessionData { public int SessionId {get;set;} public string User {get;set;} public string Sid {get;set;} public string State {get;set;} public long LogonToken {get;set;} public string LogonUtc {get;set;} public string Idle {get;set;} public double? Cpu {get;set;} public double? MemoryMB {get;set;} public bool Partial {get;set;} public ProcessData[] Apps {get;set;} }
    public sealed class ProcessData { public int Pid {get;set;} public string Name {get;set;} public long StartToken {get;set;} public double? Cpu {get;set;} public double? MemoryMB {get;set;} public bool CanEnd {get;set;} }
    public sealed class SnapshotData { public string Computer {get;set;} public string CapturedUtc {get;set;} public SessionData[] Sessions {get;set;} }
    internal sealed class HostResult { internal string Host, Error; internal SnapshotData Data; }
    internal sealed class SessionRow { internal string Host; internal SessionData Session; internal string Key { get { return Host+"|"+Session.SessionId+"|"+Session.LogonToken+"|"+Session.User; } } }
    internal sealed class DirectoryObject { internal Guid Id; internal string Name, Account, Kind, Dn, Scope; public override string ToString(){return Name;} }
}
