using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

internal static class Launcher {
    [STAThread]
    private static void Main(string[] args) {
        try {
            string root=AppDomain.CurrentDomain.BaseDirectory;
            string script=Path.Combine(root,"AVDManager.ps1");
            if(!File.Exists(script)) throw new FileNotFoundException("Keep AVDManager.ps1 beside the executable.",script);
            string powershell=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
            string demo=Array.Exists(args,a=>String.Equals(a,"-Demo",StringComparison.OrdinalIgnoreCase))?" -Demo":"";
            // Do not change execution policy or store credentials.
            var p=Process.Start(new ProcessStartInfo(powershell,
                "-NoLogo -NoProfile -STA -File \""+script+"\""+demo) {
                    WorkingDirectory=root, UseShellExecute=false, CreateNoWindow=true, RedirectStandardError=true
                });
            if(p==null) throw new InvalidOperationException("PowerShell could not be started.");
            using(p) {
                string error=p.StandardError.ReadToEnd();
                p.WaitForExit();
                if(p.ExitCode!=0)
                    MessageBox.Show("PowerShell exited with code "+p.ExitCode+".\r\n"+error+
                        "\r\nSee README.md for execution-policy troubleshooting.",
                        "CNXA AVD Manager",MessageBoxButtons.OK,MessageBoxIcon.Error);
            }
        } catch(Exception e) {
            MessageBox.Show(e.Message,"CNXA AVD Manager",MessageBoxButtons.OK,MessageBoxIcon.Error);
        }
    }
}
