using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Text.RegularExpressions;

namespace Cnxa.Avd.WinForms {
    // Uses the installed RSAT module with parameter binding, never interpolated commands.
    internal sealed class DirectoryService : IDisposable {
        private Runspace runspace;
        private string server, parent, scope;
        private string[] prefixes;
        internal string Server { get {return server;} }
        internal string Parent { get {return parent;} }
        internal string DefaultPrefix { get {return prefixes[0];} }
        private PSObject[] Call(string command,params object[] parameters) {
            using(var ps=PowerShell.Create()) {
                ps.Runspace=runspace; ps.AddCommand(command);
                for(int i=0;i<parameters.Length;i+=2) ps.AddParameter((string)parameters[i],parameters[i+1]);
                ps.AddParameter("ErrorAction",ActionPreference.Stop);
                var result=ps.Invoke();
                if(ps.HadErrors)throw new InvalidOperationException(String.Join("; ",ps.Streams.Error.Select(e=>e.ToString())));
                return result.ToArray();
            }
        }
        private static string Text(PSObject p,string name) {var prop=p.Properties[name];return prop==null||prop.Value==null?"":Convert.ToString(prop.Value,CultureInfo.InvariantCulture);}
        private static DirectoryObject Map(PSObject p) {return new DirectoryObject{Id=Guid.Parse(Text(p,"ObjectGUID")),Name=Text(p,"DisplayName").Length>0?Text(p,"DisplayName"):Text(p,"Name"),Account=Text(p,"SamAccountName"),Kind=Text(p,"objectClass"),Dn=Text(p,"DistinguishedName"),Scope=Text(p,"GroupScope")};}
        private bool Managed(string name){return prefixes.Any(p=>name.StartsWith(p,StringComparison.OrdinalIgnoreCase)&&name.Length>p.Length);}
        internal DirectoryObject[] Load(GroupSettings c) {
            if(!c.Enabled)throw new InvalidOperationException("Group management is disabled in JSON configuration.");
            if(c.NamePrefixes==null||c.NamePrefixes.Length==0||c.NamePrefixes.Any(x=>String.IsNullOrWhiteSpace(x)||x.Trim().Length<3)||String.IsNullOrWhiteSpace(c.TemplateGroup))throw new InvalidOperationException("Configure TemplateGroup and valid NamePrefixes.");
            Dispose();runspace=RunspaceFactory.CreateRunspace();runspace.Open();Call("Import-Module","Name","ActiveDirectory");
            server=String.IsNullOrWhiteSpace(c.Server)?Text(Call("Get-ADDomainController","Discover",true,"Writable",true).Single(),"HostName"):c.Server;
            var t=Call("Get-ADGroup","Server",server,"Identity",c.TemplateGroup).Single();
            if(Text(t,"GroupCategory")!="Security")throw new InvalidOperationException("TemplateGroup must be a security group.");
            var template=Map(t); parent=Regex.Replace(template.Dn,@"^CN=(?:\\.|[^,])+,","",RegexOptions.IgnoreCase);
            if(parent==template.Dn)throw new InvalidOperationException("Cannot determine template group parent container.");
            scope=template.Scope;prefixes=c.NamePrefixes;
            if(!Managed(template.Name))throw new InvalidOperationException("TemplateGroup is outside the configured prefixes.");
            return Groups();
        }
        internal DirectoryObject[] Groups(){return Call("Get-ADGroup","Server",server,"SearchBase",parent,"SearchScope","OneLevel","Filter","*").Where(x=>Text(x,"GroupCategory")=="Security"&&Managed(Text(x,"Name"))).Select(Map).OrderBy(g=>g.Name,StringComparer.OrdinalIgnoreCase).ToArray();}
        private DirectoryObject Verify(Guid id){var g=Groups().SingleOrDefault(x=>x.Id==id);if(g==null)throw new InvalidOperationException("Group is no longer within configured scope. Refresh first.");return g;}
        internal DirectoryObject[] Members(Guid id){
            var g=Verify(id);return Call("Get-ADGroupMember","Server",server,"Identity",g.Id).Select(x=>{
                var m=Map(x);if(m.Kind=="user")try{m=Map(Call("Get-ADUser","Server",server,"Identity",m.Id,"Properties",new[]{"DisplayName"}).Single());}catch{m.Name+=" (lookup unavailable)";}return m;
            }).OrderBy(x=>x.Name,StringComparer.OrdinalIgnoreCase).ToArray();
        }
        private static string Escape(string str){return str.Replace("\\","\\5c").Replace("*","\\2a").Replace("(","\\28").Replace(")","\\29").Replace("\0","\\00");}
        internal DirectoryObject[] Search(string term){if(term.Trim().Length<2)throw new InvalidOperationException("Enter at least two characters.");string q=Escape(term.Trim());return Call("Get-ADUser","Server",server,"LDAPFilter","(|(displayName=*"+q+"*)(name=*"+q+"*)(sAMAccountName=*"+q+"*)(userPrincipalName=*"+q+"*))","Properties",new[]{"DisplayName"},"ResultSetSize",101).Select(Map).OrderBy(x=>x.Name,StringComparer.OrdinalIgnoreCase).ToArray();}
        internal string Change(Guid target,DirectoryObject[] users,bool remove){
            var g=Verify(target);var existing=new HashSet<Guid>(Members(g.Id).Select(x=>x.Id));int changed=0,skip=0;var errors=new List<string>();
            foreach(var u in users.Where(x=>x.Kind=="user").GroupBy(x=>x.Id).Select(x=>x.First())){
                if(remove?!existing.Contains(u.Id):existing.Contains(u.Id)){skip++;continue;}
                try{
                    var verified=Call("Get-ADUser","Server",server,"Identity",u.Id).Single();
                    if(remove)Call("Remove-ADGroupMember","Server",server,"Identity",g.Id,"Members",verified,"Confirm",false);
                    else Call("Add-ADGroupMember","Server",server,"Identity",g.Id,"Members",verified);
                    changed++;
                }catch(Exception e){errors.Add(u.Account+": "+e.Message);}
            }
            return String.Format("Changed: {0} | Already in desired state: {1} | Failed: {2}. Entra sync is separate.\r\n{3}",changed,skip,errors.Count,String.Join("\r\n",errors));
        }
        internal Guid NewGroup(string name){
            if(!Managed(name)||name.Length>64||Regex.IsMatch(name,"[\\\\/:*?\"<>|,;=+\\[\\]]"))throw new InvalidOperationException("Invalid group name or prefix (max 64 characters).");
            return Map(Call("New-ADGroup","Server",server,"Name",name,"SamAccountName",name,"GroupCategory","Security","GroupScope",scope,"Path",parent,"PassThru",true).Single()).Id;
        }
        public void Dispose(){if(runspace!=null){runspace.Dispose();runspace=null;}}
    }
}
