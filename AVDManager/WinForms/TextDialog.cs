using System;
using System.Drawing;
using System.Windows.Forms;

namespace Cnxa.Avd.WinForms {
    internal static class TextDialog {
        private static Form Dialog(string title,int width,int height){return new Form{Text=title,Width=width,Height=height,StartPosition=FormStartPosition.CenterParent,MinimizeBox=false,ShowInTaskbar=false,MinimumSize=new Size(500,200),Font=new Font("Segoe UI",10)};}
        private static FlowLayoutPanel Buttons(params Button[] buttons){var p=new FlowLayoutPanel{Dock=DockStyle.Bottom,Height=46,FlowDirection=FlowDirection.RightToLeft,Padding=new Padding(5)};p.Controls.AddRange(buttons);return p;}
        private static Button Btn(string text,DialogResult result){return new Button{Text=text,AutoSize=true,DialogResult=result};}
        internal static string Prompt(IWin32Window owner,string title,string instructions,string initial,int max,bool multiline){
            using(var f=Dialog(title,720,multiline?440:230)){
                var label=new Label{Dock=DockStyle.Top,Height=multiline?105:70,Text=instructions,Padding=new Padding(10)};
                var input=new TextBox{Dock=multiline?DockStyle.Fill:DockStyle.Top,Multiline=multiline,MaxLength=max,WordWrap=false,ScrollBars=multiline?ScrollBars.Both:ScrollBars.None,Text=initial,Font=new Font("Consolas",11)};
                var ok=Btn("Continue",DialogResult.OK);var cancel=Btn("Cancel",DialogResult.Cancel);f.CancelButton=cancel;if(!multiline)f.AcceptButton=ok;
                f.Controls.Add(input);f.Controls.Add(Buttons(cancel,ok));f.Controls.Add(label);
                return f.ShowDialog(owner)==DialogResult.OK?input.Text:null;
            }
        }
        internal static void Result(IWin32Window owner,string text){using(var f=Dialog("User PowerShell – result",880,620)){
            var box=new TextBox{Dock=DockStyle.Fill,Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Both,WordWrap=false,Text=text,Font=new Font("Consolas",10)};var close=Btn("Close",DialogResult.OK);var copy=Btn("Copy output",DialogResult.None);copy.Click+=(s,e)=>{try{if(!String.IsNullOrEmpty(box.Text))Clipboard.SetText(box.Text);}catch(Exception ex){MessageBox.Show(f,ex.Message);}};f.CancelButton=close;f.Controls.Add(box);f.Controls.Add(Buttons(close,copy));f.ShowDialog(owner);
        }}
        internal static DirectoryObject Select(IWin32Window owner,string title,DirectoryObject[] choices){if(choices.Length==0)return null;using(var f=Dialog(title,540,200)){
            var choice=new ComboBox{Dock=DockStyle.Top,DropDownStyle=ComboBoxStyle.DropDownList};choice.Items.AddRange(choices);choice.SelectedIndex=0;var ok=Btn("Continue",DialogResult.OK);var cancel=Btn("Cancel",DialogResult.Cancel);f.Controls.Add(choice);f.Controls.Add(Buttons(cancel,ok));f.AcceptButton=ok;f.CancelButton=cancel;return f.ShowDialog(owner)==DialogResult.OK?choice.SelectedItem as DirectoryObject:null;
        }}
    }
}
