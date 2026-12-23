using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace Cnxa.Avd.WinForms {
    internal sealed class MainForm : Form {
        private Settings config;
        private readonly bool demo;
        private readonly RemoteService remote=new RemoteService();
        private readonly DirectoryService directory=new DirectoryService();
        private readonly Timer timer=new Timer{Interval=250};
        private readonly ComboBox group=new ComboBox{DropDownStyle=ComboBoxStyle.DropDownList,Width=180};
        private readonly TextBox filter=new TextBox{Width=175};
        private readonly Label summary=Label("Sessions",520),detail=Label("Select a session",520),mode=Label("PAUSED",285);
        private readonly TextBox hostStatus=Output(85),adStatus=Output(70);
        private readonly DataGridView sessionGrid=Grid(false),appGrid=Grid(false),memberGrid=Grid(true),searchGrid=Grid(true);
        private readonly Button refresh=Button("Refresh now"),liveButton=Button("Start live"),edit=Button("Edit host groups"),reload=Button("Reload config"),disconnect=Button("Disconnect session"),logoff=Button("Log off session"),end=Button("End process");
        private readonly ContextMenuStrip menu=new ContextMenuStrip();
        private ToolStripMenuItem startPS,runPS,menuDis,menuLog;
        private readonly TabControl tabs=new TabControl{Dock=DockStyle.Fill};
        private readonly TabPage sessionsPage=new TabPage("Sessions"),adPage=new TabPage("AD groups");
        private readonly ListBox groupList=new ListBox{Dock=DockStyle.Fill,HorizontalScrollbar=true};
        private readonly Label memberTitle=Label("Direct members",450);
        private readonly TextBox userSearch=new TextBox{Width=275};
        private readonly Button adLoad=Button("Load / refresh"),adNew=Button("New group"),adEdit=Button("Edit config"),adReload=Button("Reload config"),adRemove=Button("Remove selected"),adCopy=Button("Copy selected"),adCopyAll=Button("Copy all users"),adFind=Button("Search"),adAdd=Button("Add selected");
        private bool busy,live,adBusy,adLoaded,rendering,populating,closing;
        private DateTime liveDeadline,nextRefresh;
        private HostResult[] results=new HostResult[0];
        private string detailKey="",status="Not refreshed";
        private DirectoryObject[] adGroups=new DirectoryObject[0];
        private string sessionSort,appSort="CPU %";
        private ListSortDirection sessionDirection=ListSortDirection.Ascending,appDirection=ListSortDirection.Descending;
        internal MainForm(bool demo,Settings config){
            this.demo=demo;this.config=config;
            Text="CNXA AVD Manager"+(demo?" [DEMO]":" [WinForms]");Width=1250;Height=830;MinimumSize=new Size(1190,670);StartPosition=FormStartPosition.CenterScreen;
            Font=new Font("Segoe UI",10f);BackColor=Color.FromArgb(247,249,252);
            BuildSessions();BuildDirectory();Controls.Add(tabs);tabs.TabPages.Add(sessionsPage);tabs.TabPages.Add(adPage);
            PopulateGroups();Wire();UpdateButtons();
        }
        private static Button Button(string text){return new Button{Text=text,AutoSize=true,Height=33,Padding=new Padding(5,2,5,2),Margin=new Padding(3)};}
        private static Label Label(string text,int width){return new Label{Text=text,Width=width,Height=30,TextAlign=ContentAlignment.MiddleLeft,Margin=new Padding(3,5,3,0)};}
        private static TextBox Output(int height){return new TextBox{Dock=DockStyle.Bottom,Height=height,Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical,Font=new Font("Consolas",9)};}
        private static FlowLayoutPanel Bar(int height,params Control[] controls){var p=new FlowLayoutPanel{Dock=DockStyle.Top,Height=height,Padding=new Padding(8,3,4,0),WrapContents=false,AutoScroll=true};p.Controls.AddRange(controls);return p;}
        private static Label Heading(string text){var l=Label(text,700);l.Dock=DockStyle.Top;l.Height=39;l.Font=new Font("Segoe UI",16,FontStyle.Bold);l.Padding=new Padding(9,0,0,0);return l;}
        private static DataGridView Grid(bool multi){var g=new DataGridView{Dock=DockStyle.Fill,ReadOnly=true,AllowUserToAddRows=false,AllowUserToDeleteRows=false,AllowUserToResizeRows=false,RowHeadersVisible=false,MultiSelect=multi,SelectionMode=DataGridViewSelectionMode.FullRowSelect,BackgroundColor=Color.White,AutoSizeColumnsMode=DataGridViewAutoSizeColumnsMode.Fill,EnableHeadersVisualStyles=false};g.ColumnHeadersDefaultCellStyle.BackColor=Color.FromArgb(229,236,245);g.AlternatingRowsDefaultCellStyle.BackColor=Color.FromArgb(245,248,252);g.RowTemplate.Height=28;return g;}
        private static void Col(DataGridView g,string name,float width,Type type){var c=new DataGridViewTextBoxColumn{Name=name,HeaderText=name,FillWeight=width,ValueType=type,SortMode=DataGridViewColumnSortMode.Automatic,MinimumWidth=50};if(type==typeof(double)){c.DefaultCellStyle.Format="N1";c.DefaultCellStyle.NullValue="-";}g.Columns.Add(c);}
        private static DataGridViewRow Add(DataGridView g,object obj,params object[] values){var r=g.Rows[g.Rows.Add(values)];r.Tag=obj;return r;}
        private static T Selected<T>(DataGridView grid) where T:class{return grid.SelectedRows.Count==0?null:grid.SelectedRows[0].Tag as T;}
        // Offline integration check: synthetic data only, no WinRM or directory calls.
        internal void ValidateDemo() {
            if(!demo)throw new InvalidOperationException("Demo validation requires read-only demo mode.");
            results=DemoSnapshot(config.HostsFor("All host groups").ToArray());Render();
            if(sessionGrid.Rows.Count!=8)throw new InvalidOperationException("Expected all eight simulated hosts.");
            sessionGrid.ClearSelection();sessionGrid.Rows[0].Selected=true;ShowApps();
            if(appGrid.Rows.Count!=2)throw new InvalidOperationException("Demo process list did not populate.");
            if(disconnect.Enabled||logoff.Enabled||end.Enabled||startPS.Enabled||runPS.Enabled)throw new InvalidOperationException("Administrative action incorrectly enabled in demo.");
            filter.Text="NoSuchDemoAccount";if(sessionGrid.Rows.Count!=0)throw new InvalidOperationException("Session filter failed.");
            filter.Text="";if(sessionGrid.Rows.Count!=8)throw new InvalidOperationException("Session filter restore failed.");
            TryAd(LoadGroups);
            if(groupList.Items.Count!=2||memberGrid.Rows.Count!=2||adNew.Enabled||adAdd.Enabled||adRemove.Enabled||adCopy.Enabled)throw new InvalidOperationException("Demo AD tab or read-only guards failed.");
        }
        private void BuildSessions(){
            var split=new SplitContainer{Dock=DockStyle.Fill,Orientation=Orientation.Horizontal,Size=new Size(1150,600),SplitterDistance=300,Panel1MinSize=140,Panel2MinSize=140};
            Col(sessionGrid,"User",145,typeof(string));Col(sessionGrid,"Session host",105,typeof(string));Col(sessionGrid,"ID",45,typeof(int));Col(sessionGrid,"State",90,typeof(string));Col(sessionGrid,"CPU %",65,typeof(double));Col(sessionGrid,"Working set MB",85,typeof(double));Col(sessionGrid,"Logon (local)",120,typeof(string));Col(sessionGrid,"Idle d.hh:mm:ss",100,typeof(string));Col(sessionGrid,"Metrics",70,typeof(string));
            Col(appGrid,"Application / process",210,typeof(string));Col(appGrid,"PID",80,typeof(int));Col(appGrid,"CPU %",90,typeof(double));Col(appGrid,"Working set MB",125,typeof(double));Col(appGrid,"End allowed",80,typeof(string));
            split.Panel1.Controls.Add(sessionGrid);split.Panel1.Controls.Add(Bar(46,summary,disconnect,logoff,Label("Search",55),filter));
            split.Panel2.Controls.Add(appGrid);split.Panel2.Controls.Add(Bar(46,detail,end));
            sessionsPage.Controls.Add(split);sessionsPage.Controls.Add(hostStatus);sessionsPage.Controls.Add(Bar(45,Label("Host group",78),group,refresh,liveButton,edit,reload,mode));sessionsPage.Controls.Add(Heading("AVD / RDS session manager"));
            startPS=(ToolStripMenuItem)menu.Items.Add("Start PowerShell in user session…");runPS=(ToolStripMenuItem)menu.Items.Add("Run PowerShell command as user…");menu.Items.Add(new ToolStripSeparator());menuDis=(ToolStripMenuItem)menu.Items.Add("Disconnect session");menuLog=(ToolStripMenuItem)menu.Items.Add("Log off session");sessionGrid.ContextMenuStrip=menu;
        }
        private void BuildDirectory(){
            var split=new SplitContainer{Dock=DockStyle.Fill,Size=new Size(1150,600),SplitterDistance=285,Panel1MinSize=200,Panel2MinSize=600};
            split.Panel1.Controls.Add(groupList);var caption=Label("Application security groups",250);caption.Dock=DockStyle.Top;split.Panel1.Controls.Add(caption);
            var right=new SplitContainer{Dock=DockStyle.Fill,Orientation=Orientation.Horizontal,Size=new Size(850,570),SplitterDistance=285,Panel1MinSize=160,Panel2MinSize=150};
            Col(memberGrid,"Name",42,typeof(string));Col(memberGrid,"Username",32,typeof(string));Col(memberGrid,"Type",26,typeof(string));Col(searchGrid,"Name",55,typeof(string));Col(searchGrid,"Username",45,typeof(string));
            right.Panel1.Controls.Add(memberGrid);right.Panel1.Controls.Add(Bar(44,memberTitle,adRemove,adCopy,adCopyAll));
            right.Panel2.Controls.Add(searchGrid);right.Panel2.Controls.Add(Bar(44,Label("Find users",95),userSearch,adFind,adAdd));split.Panel2.Controls.Add(right);
            adPage.Controls.Add(split);adPage.Controls.Add(adStatus);adPage.Controls.Add(Bar(45,adLoad,adNew,adEdit,adReload));adPage.Controls.Add(Heading("Active Directory group administration"));adStatus.Text="Open this tab to load configured groups.";
        }
        private void Wire(){
            Shown+=async (s,e)=>{timer.Start();await RefreshNow();};timer.Tick+=async(s,e)=>{if(live&&DateTime.UtcNow>=liveDeadline){Pause();status="Live refresh automatically paused.";Render();}if(live&&!busy&&DateTime.UtcNow>=nextRefresh)await RefreshNow();UpdateButtons();};
            refresh.Click+=async(s,e)=>await RefreshNow();liveButton.Click+=async(s,e)=>{if(live)Pause();else{if(!config.HostsFor(Convert.ToString(group.SelectedItem)).Any())return;live=true;liveDeadline=DateTime.UtcNow.AddMinutes(config.LiveDurationMinutes);await RefreshNow();}UpdateButtons();};
            group.SelectedIndexChanged+=async(s,e)=>{if(populating||busy)return;results=new HostResult[0];Render();await RefreshNow();};filter.TextChanged+=(s,e)=>Render();
            sessionGrid.SelectionChanged+=(s,e)=>{if(!rendering)ShowApps();};appGrid.SelectionChanged+=(s,e)=>UpdateButtons();
            sessionGrid.SortCompare+=(s,e)=>{if(e.Column.Name=="Idle d.hh:mm:ss"){TimeSpan a,b;if(TimeSpan.TryParse(Convert.ToString(e.CellValue1),out a)&&TimeSpan.TryParse(Convert.ToString(e.CellValue2),out b)){e.SortResult=a.CompareTo(b);e.Handled=true;}}};
            sessionGrid.Sorted+=(s,e)=>{if(!rendering&&sessionGrid.SortedColumn!=null){sessionSort=sessionGrid.SortedColumn.Name;sessionDirection=Direction(sessionGrid);}};
            appGrid.Sorted+=(s,e)=>{if(!rendering&&appGrid.SortedColumn!=null){appSort=appGrid.SortedColumn.Name;appDirection=Direction(appGrid);}};
            sessionGrid.CellMouseDown+=(s,e)=>{if(e.Button==MouseButtons.Right&&e.RowIndex>=0&&e.ColumnIndex>=0){sessionGrid.ClearSelection();sessionGrid.CurrentCell=sessionGrid[e.ColumnIndex,e.RowIndex];sessionGrid.Rows[e.RowIndex].Selected=true;}};
            menu.Opening+=(s,e)=>{UpdateButtons();var p=sessionGrid.PointToClient(Cursor.Position);if(sessionGrid.HitTest(p.X,p.Y).RowIndex<0)e.Cancel=true;};
            disconnect.Click+=async(s,e)=>await Action("Disconnect");logoff.Click+=async(s,e)=>await Action("Logoff");end.Click+=async(s,e)=>await Action("EndProcess");menuDis.Click+=async(s,e)=>await Action("Disconnect");menuLog.Click+=async(s,e)=>await Action("Logoff");startPS.Click+=async(s,e)=>await Action("StartPowerShell");runPS.Click+=async(s,e)=>await Action("RunPowerShell");
            edit.Click+=(s,e)=>EditConfig();adEdit.Click+=(s,e)=>EditConfig();reload.Click+=async(s,e)=>await ReloadConfig();adReload.Click+=async(s,e)=>await ReloadConfig();
            tabs.SelectedIndexChanged+=(s,e)=>{if(tabs.SelectedTab==adPage&&!adLoaded)TryAd(LoadGroups);};adLoad.Click+=(s,e)=>TryAd(LoadGroups);groupList.SelectedIndexChanged+=(s,e)=>{if(!adBusy)TryAd(ShowMembers);};memberGrid.SelectionChanged+=(s,e)=>UpdateButtons();searchGrid.SelectionChanged+=(s,e)=>UpdateButtons();
            adFind.Click+=(s,e)=>TryAd(FindUsers);userSearch.KeyDown+=(s,e)=>{if(e.KeyCode==Keys.Enter){e.SuppressKeyPress=true;TryAd(FindUsers);}};adAdd.Click+=(s,e)=>TryAd(()=>Change(SelectedGroup(),Users(searchGrid,false),false));adRemove.Click+=(s,e)=>TryAd(()=>Change(SelectedGroup(),Users(memberGrid,false),true));adCopy.Click+=(s,e)=>TryAd(()=>Copy(false));adCopyAll.Click+=(s,e)=>TryAd(()=>Copy(true));adNew.Click+=(s,e)=>TryAd(NewGroup);
            FormClosing+=(s,e)=>{if(busy||adBusy){e.Cancel=true;MessageBox.Show(this,"Wait for the current operation to finish.");return;}closing=true;timer.Stop();remote.Dispose();directory.Dispose();};
        }
        private static ListSortDirection Direction(DataGridView g){return g.SortOrder==SortOrder.Descending?ListSortDirection.Descending:ListSortDirection.Ascending;}
        private static int ScrollIndex(DataGridView g){try{return g.FirstDisplayedScrollingRowIndex;}catch{return 0;}}
        private static void RestoreScroll(DataGridView g,int index,int x){try{if(g.Rows.Count>0)g.FirstDisplayedScrollingRowIndex=Math.Max(0,Math.Min(index,g.Rows.Count-1));g.HorizontalScrollingOffset=x;}catch(InvalidOperationException){}catch(ArgumentOutOfRangeException){}}
        private static void Sort(DataGridView g,string col,ListSortDirection dir){if(col!=null&&g.Columns.Contains(col)&&g.Rows.Count>0)g.Sort(g.Columns[col],dir);}
        private void PopulateGroups(){populating=true;var previous=Convert.ToString(group.SelectedItem);group.Items.Clear();group.Items.Add("All host groups");foreach(var g in config.HostGroups)group.Items.Add(g.Name);group.SelectedItem=group.Items.Contains(previous)?previous:"All host groups";populating=false;}
        private void Pause(){live=false;if(!busy&&!demo)remote.CloseExcept(new string[0]);UpdateButtons();}
        private async Task RefreshNow(){
            if(busy||closing)return;var hosts=config.HostsFor(Convert.ToString(group.SelectedItem)).ToArray();if(hosts.Length==0){Pause();results=new HostResult[0];status="No hosts configured.";Render();return;}
            busy=true;UpdateButtons();hostStatus.Text="Collecting snapshot…";bool keep=live;
            try{results=demo?DemoSnapshot(hosts):await Task.Run(()=>remote.Snapshot(hosts,keep));status=(demo?"DEMO / simulated snapshot":"Snapshot received")+" at "+DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");}catch(Exception e){results=hosts.Select(h=>new HostResult{Host=h,Error=e.Message}).ToArray();status="Snapshot failed.";}
            finally{busy=false;if(!live&&!demo)remote.CloseExcept(new string[0]);nextRefresh=DateTime.UtcNow.AddSeconds(config.RefreshSeconds);Render();UpdateButtons();}
        }
        private static HostResult[] DemoSnapshot(string[] hosts){return hosts.Select((h,i)=>new HostResult{Host=h,Data=new SnapshotData{CapturedUtc=DateTime.UtcNow.ToString("o"),Sessions=new[]{new SessionData{User="DEMO\\alex",SessionId=4,State=i%2==0?"Active":"Disconnected",Cpu=2.3+i,MemoryMB=476.7,LogonUtc=DateTime.UtcNow.AddHours(-2).ToString("o"),Idle="0.00:12:34",LogonToken=1,Apps=new[]{new ProcessData{Name="browser.exe",Pid=3200+i,Cpu=2.2+i,MemoryMB=384.2},new ProcessData{Name="explorer.exe",Pid=4200+i,Cpu=0.1,MemoryMB=92.5}}}}}}).ToArray();}
        private static string LocalTime(string utc){DateTime t;return DateTime.TryParse(utc,null,System.Globalization.DateTimeStyles.RoundtripKind,out t)?t.ToLocalTime().ToString("yyyy-MM-dd HH:mm"):"Unknown";}
        private void Render(){
            if(rendering)return;var selection=Selected<SessionRow>(sessionGrid);string key=selection==null?"":selection.Key;int scroll=ScrollIndex(sessionGrid),x=sessionGrid.HorizontalScrollingOffset;var query=filter.Text.Trim();int total=0,shown=0,reachable=0;var lines=new List<string>{status};rendering=true;
            try{sessionGrid.Rows.Clear();DataGridViewRow selected=null;foreach(var h in results){if(h.Data==null){lines.Add(h.Host+" ERROR: "+h.Error);continue;}reachable++;var list=h.Data.Sessions??new SessionData[0];total+=list.Length;lines.Add(h.Host+" OK | "+list.Length+" session(s) | "+h.Data.CapturedUtc);foreach(var s in list){if((s.User+" "+h.Host).IndexOf(query,StringComparison.OrdinalIgnoreCase)<0)continue;shown++;var tag=new SessionRow{Host=h.Host,Session=s};var r=Add(sessionGrid,tag,s.User,h.Host,s.SessionId,s.State,s.Cpu,s.MemoryMB,LocalTime(s.LogonUtc),s.Idle,s.Partial?"Partial":"OK");if(tag.Key==key)selected=r;}}
                Sort(sessionGrid,sessionSort,sessionDirection);sessionGrid.ClearSelection();if(selected!=null)selected.Selected=true;RestoreScroll(sessionGrid,scroll,x);summary.Text=String.Format("{0} / {1} sessions | {2} / {3} hosts responded",shown,total,reachable,results.Length);hostStatus.Lines=lines.ToArray();
            }finally{rendering=false;}ShowApps();
        }
        private void ShowApps(){if(rendering)return;var row=Selected<SessionRow>(sessionGrid);string key=row==null?"":row.Key;bool same=key==detailKey&&key!="";detailKey=key;var old=same?Selected<ProcessData>(appGrid):null;int scroll=same?ScrollIndex(appGrid):0,x=same?appGrid.HorizontalScrollingOffset:0;rendering=true;try{appGrid.Rows.Clear();DataGridViewRow selected=null;if(row==null)detail.Text="Select a session to see its processes";else{var s=row.Session;detail.Text=s.User+" | "+row.Host+" | session "+s.SessionId;foreach(var a in s.Apps??new ProcessData[0]){var r=Add(appGrid,a,a.Name,a.Pid,a.Cpu,a.MemoryMB,a.CanEnd?"Yes":"No");if(old!=null&&old.Pid==a.Pid&&old.StartToken==a.StartToken)selected=r;}}Sort(appGrid,appSort,appDirection);appGrid.ClearSelection();if(selected!=null)selected.Selected=true;RestoreScroll(appGrid,scroll,x);}finally{rendering=false;}UpdateButtons();}
        private void UpdateButtons(){
            var r=Selected<SessionRow>(sessionGrid);var p=Selected<ProcessData>(appGrid);bool valid=!busy&&!demo&&r!=null&&r.Session.LogonToken>0&&!String.IsNullOrEmpty(r.Session.Sid);bool connected=valid&&(r.Session.State=="Active"||r.Session.State=="Connected");
            refresh.Enabled=group.Enabled=!busy;reload.Enabled=!busy&&!demo;edit.Enabled=!demo;liveButton.Enabled=live||!busy;liveButton.Text=live?"Pause live":"Start live";mode.Text=live?"LIVE / stops in "+(liveDeadline-DateTime.UtcNow>TimeSpan.Zero?liveDeadline-DateTime.UtcNow:TimeSpan.Zero).ToString(@"hh\:mm\:ss"):"PAUSED / snapshot only";mode.ForeColor=live?Color.DarkGreen:Color.DarkSlateGray;
            disconnect.Enabled=menuDis.Enabled=connected;logoff.Enabled=menuLog.Enabled=valid;end.Enabled=valid&&p!=null&&p.CanEnd;startPS.Enabled=config.UserPowerShellEnabled&&connected;runPS.Enabled=config.UserPowerShellEnabled&&valid&&(connected||r.Session.State=="Disconnected");
            string reason=config.UserPowerShellEnabled?"Requires authorized user session":"Disabled pending security review (see README)";startPS.ToolTipText=runPS.ToolTipText=reason;
            bool ready=adLoaded&&!adBusy&&!demo;bool has=ready&&SelectedGroup()!=null;adLoad.Enabled=!adBusy;adEdit.Enabled=!demo;adReload.Enabled=!busy&&!adBusy&&!demo;adNew.Enabled=adFind.Enabled=ready;adRemove.Enabled=has&&Users(memberGrid,false).Length>0;adCopy.Enabled=adRemove.Enabled&&adGroups.Length>1;adCopyAll.Enabled=has&&Users(memberGrid,true).Length>0&&adGroups.Length>1;adAdd.Enabled=has&&Users(searchGrid,false).Length>0;
        }
        private bool Confirm(string message){return MessageBox.Show(this,message,"Confirm administrative action",MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)==DialogResult.Yes;}
        private async Task Action(string operation){
            var row=Selected<SessionRow>(sessionGrid);var proc=Selected<ProcessData>(appGrid);if(demo||busy||row==null||row.Session.LogonToken<=0||String.IsNullOrEmpty(row.Session.Sid))return;
            if(operation=="EndProcess"&&(proc==null||!proc.CanEnd))return;
            if((operation=="StartPowerShell"||operation=="RunPowerShell")&&!config.UserPowerShellEnabled)return;
            Pause();string command=null;string description=row.Session.User+"\r\nHost: "+row.Host+" | Session ID: "+row.Session.SessionId;
            if(operation=="EndProcess")description+="\r\nProcess: "+proc.Name+" | PID: "+proc.Pid;
            if(operation=="RunPowerShell"){command=TextDialog.Prompt(this,"Run PowerShell command as user",description+"\r\nOnly authorized commands; no passwords or secrets. Non-interactive, one-minute limit.","whoami; $env:USERNAME; $env:USERPROFILE; (Get-Process -Id $PID).SessionId",2000,true);if(String.IsNullOrWhiteSpace(command))return;}
            if(!Confirm(operation+"?\r\n\r\n"+description+"\r\n\r\nOnly proceed with authorization. Operations may affect the user's work."))return;
            busy=true;UpdateButtons();hostStatus.Text="Working: "+operation;
            try{var output=await Task.Run(()=>remote.Action(row,operation=="EndProcess"?proc:null,operation,command,config.UserPowerShellEnabled));if(operation=="RunPowerShell")TextDialog.Result(this,output);else MessageBox.Show(this,output,"Action requested");}catch(Exception e){Error("Action failed or outcome unknown: "+e.Message);}finally{busy=false;UpdateButtons();}
            await RefreshNow();
        }
        protected override void Dispose(bool disposing){if(disposing){timer.Dispose();remote.Dispose();directory.Dispose();}base.Dispose(disposing);}
        private void Error(string message){MessageBox.Show(this,message,"CNXA AVD Manager",MessageBoxButtons.OK,MessageBoxIcon.Error);}
        private void EditConfig(){if(!demo)try{Process.Start("notepad.exe","\""+Settings.PathName+"\"");}catch(Exception e){Error(e.Message);}}
        private async Task ReloadConfig(){if(demo||busy||adBusy)return;try{var next=Settings.Load(false);Pause();config=next;PopulateGroups();adLoaded=false;adGroups=new DirectoryObject[0];groupList.Items.Clear();memberGrid.Rows.Clear();searchGrid.Rows.Clear();results=new HostResult[0];Render();if(tabs.SelectedTab==adPage)TryAd(LoadGroups);await RefreshNow();}catch(Exception e){Error(e.Message);}}
        private void TryAd(System.Action action){if(adBusy)return;adBusy=true;UseWaitCursor=true;UpdateButtons();try{action();}catch(Exception e){adStatus.Text=e.Message;Error(e.Message);}finally{adBusy=false;UseWaitCursor=false;UpdateButtons();}}
        private DirectoryObject SelectedGroup(){return groupList.SelectedItem as DirectoryObject;}
        private static DirectoryObject[] Users(DataGridView g,bool all){var rows=all?g.Rows.Cast<DataGridViewRow>():g.SelectedRows.Cast<DataGridViewRow>();return rows.Select(r=>r.Tag as DirectoryObject).Where(x=>x!=null&&x.Kind=="user").ToArray();}
        private void LoadGroups(){
            var previous=SelectedGroup();adLoaded=false;groupList.Items.Clear();memberGrid.Rows.Clear();searchGrid.Rows.Clear();adGroups=new DirectoryObject[0];
            if(demo){adGroups=new[]{new DirectoryObject{Name="Office RDS Browser"},new DirectoryObject{Name="Office RDS Notepad"}};}
            else if(!config.GroupManagement.Enabled){adStatus.Text="Group management is disabled. Configure GroupManagement in JSON, then reload.";return;}
            else adGroups=directory.Load(config.GroupManagement);
            foreach(var g in adGroups)groupList.Items.Add(g);adLoaded=true;if(adGroups.Length!=0){groupList.SelectedItem=adGroups.FirstOrDefault(g=>previous!=null&&g.Id==previous.Id)??adGroups[0];ShowMembers();}else adStatus.Text="No matching security groups.";
        }
        private void ShowMembers(){memberGrid.Rows.Clear();memberTitle.Text="Direct members";var g=SelectedGroup();if(g==null)return;memberTitle.Text+=" : "+g.Name;var list=demo?new[]{new DirectoryObject{Name="Alex Example",Account="alex",Kind="user"},new DirectoryObject{Name="Sam Example",Account="sam",Kind="user"}}:directory.Members(g.Id);foreach(var m in list)Add(memberGrid,m,m.Name,m.Account,m.Kind);memberGrid.ClearSelection();adStatus.Text=demo?"Read-only demo. No directory connections.":list.Length+" direct member(s) | DC: "+directory.Server+". Nested memberships are not expanded.";}
        private void FindUsers(){if(demo||!adLoaded)return;searchGrid.Rows.Clear();var list=directory.Search(userSearch.Text);foreach(var u in list.Take(100))Add(searchGrid,u,u.Name,u.Account);searchGrid.ClearSelection();adStatus.Text=list.Length>100?"100+ matches; refine search.":list.Length+" matching users.";}
        private void Change(DirectoryObject g,DirectoryObject[] users,bool remove){if(demo||!adLoaded||g==null||users.Length==0)return;if(!Confirm((remove?"Remove from ":"Add to ")+g.Name+"?\r\n"+users.Length+" user(s): "+String.Join(", ",users.Take(12).Select(u=>u.Account))+(users.Length>12?" …":"")))return;var msg=directory.Change(g.Id,users,remove);try{ShowMembers();}catch(Exception e){msg+="\r\nRefresh failed: "+e.Message;}adStatus.Text=msg;}
        private void Copy(bool all){var source=SelectedGroup();if(demo||source==null)return;var users=Users(memberGrid,all);if(users.Length==0)return;var target=TextDialog.Select(this,"Copy users to another group",adGroups.Where(g=>g.Id!=source.Id).ToArray());if(target!=null)Change(target,users,false);}
        private void NewGroup(){if(demo||!adLoaded)return;var name=TextDialog.Prompt(this,"New AD security group","Enter name with an allowed prefix",directory.DefaultPrefix,64,false);if(String.IsNullOrWhiteSpace(name))return;name=name.Trim();if(!Confirm("Create empty security group '"+name+"' in "+directory.Parent+"?"))return;var id=directory.NewGroup(name);LoadGroups();groupList.SelectedItem=adGroups.FirstOrDefault(g=>g.Id==id);ShowMembers();adStatus.Text="Created "+name+". No Azure application or role assignment was created.";}
    }
}
