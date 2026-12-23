using System;
using System.Linq;
using System.Windows.Forms;
using System.Reflection;
[assembly: AssemblyTitle("CNXA AVD Manager")]
[assembly: AssemblyDescription("Windows RDS and AVD administration")]
[assembly: AssemblyCompany("Kenneth Dalbjerg")]
[assembly: AssemblyProduct("CNXA AVD Manager")]
[assembly: AssemblyVersion("2.0.0.0")]
[assembly: AssemblyFileVersion("2.0.0.0")]
namespace Cnxa.Avd.WinForms {
    internal static class Program {
        [STAThread]
        private static int Main(string[] args){
            bool selfTest=args.Any(a=>a.Equals("--self-test",StringComparison.OrdinalIgnoreCase));
            bool demo=selfTest||args.Any(a=>a.Equals("-Demo",StringComparison.OrdinalIgnoreCase)||a.Equals("--demo",StringComparison.OrdinalIgnoreCase));
            try {
                Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
                var config=Settings.Load(demo);
                if(selfTest){
                    if(config.HostsFor("All host groups").Count()!=8||config.HostsFor("Office").Count()!=2||config.UserPowerShellEnabled)throw new InvalidOperationException("Demo configuration validation failed.");
                    using(var form=new MainForm(true,config)){var handle=form.Handle; if(handle==IntPtr.Zero)throw new InvalidOperationException("Could not create demo window handle.");form.ValidateDemo();}
                    return 0;
                }
                using(var form=new MainForm(demo,config))Application.Run(form);return 0;
            } catch(Exception e){if(selfTest){var report=Environment.GetEnvironmentVariable("CNXA_AVD_SELFTEST_REPORT");if(!String.IsNullOrEmpty(report))try{System.IO.File.WriteAllText(report,e.ToString());}catch{}}else MessageBox.Show(e.ToString(),"CNXA AVD Manager",MessageBoxButtons.OK,MessageBoxIcon.Error);return 1;}
        }
    }
}
