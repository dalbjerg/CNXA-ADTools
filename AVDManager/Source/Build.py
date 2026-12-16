"""Build the portable Windows x64 launcher on Linux or in an x64 MSVC prompt.

Personal software project by Kenneth Dalbjerg; see README.md for rights notice.
"""
import argparse
import base64
import gzip
import json
import pathlib
import subprocess
import tempfile

SOURCE = pathlib.Path(__file__).resolve().parent
ROOT = SOURCE.parent


def payload():
    files = {
        "Ui": ROOT / "AVDManager.ps1",
        "Worker": SOURCE / "Worker.ps1",
        "Native": SOURCE / "SessionHost.cs",
        "Example": ROOT / "AVDManager.config.example.json",
    }
    return {key: path.read_text(encoding="utf-8-sig") for key, path in files.items()}


def build_command():
    packed = gzip.compress(json.dumps(payload(), ensure_ascii=True, separators=(",", ":")).encode("utf-8"), mtime=0)
    encoded = base64.b64encode(packed).decode("ascii")
    # Keep one literal command; the source, paths and config are never interpolated
    # into the PowerShell expression. The working directory is set by CreateProcess.
    script = (
        "& { $ErrorActionPreference='Stop'; try { "
        "$bytes=[Convert]::FromBase64String('" + encoded + "'); "
        "$ms=[IO.MemoryStream]::new($bytes); "
        "$gz=[IO.Compression.GZipStream]::new($ms,[IO.Compression.CompressionMode]::Decompress); "
        "$reader=[IO.StreamReader]::new($gz,[Text.Encoding]::UTF8); "
        "try { $data=$reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }; "
        "$root=[Environment]::CurrentDirectory; $demo=$env:CNXA_AVD_DEMO -eq '1'; "
        "& ([scriptblock]::Create([string]$data.Ui)) -Demo:$demo -AppRoot $root "
        "-EmbeddedWorker ([string]$data.Worker) -EmbeddedNative ([string]$data.Native) "
        "-EmbeddedExample ([string]$data.Example); "
        "} catch { Add-Type -AssemblyName System.Windows.Forms; "
        "[void][Windows.Forms.MessageBox]::Show(($_ | Out-String),'CNXA AVD Manager - Connexa A/S',"
        "[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Error); exit 1 } }"
    )
    command = 'powershell.exe -NoLogo -NoProfile -STA -Command "' + script + '"'
    if len(command) + 1 >= 32767:
        raise ValueError(f"Launcher command exceeds Windows limit: {len(command)} characters")
    return command


def header(command):
    # Adjacent wide literals avoid per-literal MSVC length limits.
    chunks = [command[i:i+100] for i in range(0, len(command), 100)]
    escaped = [json.dumps(chunk, ensure_ascii=True) for chunk in chunks]
    return "static WCHAR launchCommand[] =\n" + "\n".join("L" + x for x in escaped) + ";\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--msvc", action="store_true", help="Use cl.exe in an x64 Native Tools prompt.")
    parser.add_argument("--output", type=pathlib.Path, default=ROOT / "AVDManager.exe")
    args = parser.parse_args()
    output = args.output.resolve()
    cmd = build_command()
    with tempfile.TemporaryDirectory() as work:
        work = pathlib.Path(work)
        (work / "payload.h").write_text(header(cmd), encoding="ascii")
        if args.msvc:
            subprocess.run(["cl.exe", "/nologo", "/Od", "/GS-", "/Zl", f"/I{work}",
                            str(SOURCE / "Launcher.c"), f"/Fo{work / 'launcher.obj'}", "/link",
                            "/NODEFAULTLIB", "/ENTRY:entry", "/SUBSYSTEM:WINDOWS", "/MACHINE:X64",
                            "/DYNAMICBASE", "/NXCOMPAT", f"/OUT:{output}",
                            "kernel32.lib", "shell32.lib", "user32.lib"], cwd=work, check=True)
        else:
            obj = work / "launcher.o"
            subprocess.run(["gcc", "-c", "-Os", "-ffreestanding", "-fshort-wchar", "-fpie",
                            "-fno-stack-protector", "-fno-asynchronous-unwind-tables",
                            "-fno-unwind-tables", "-fno-ident", "-mno-red-zone", "-I", str(work),
                            str(SOURCE / "Launcher.c"), "-o", str(obj)], check=True)
            subprocess.run(["ld", "-mi386pep", "--subsystem", "windows", "--entry", "entry",
                            "--dynamicbase", "--nxcompat", "--no-insert-timestamp", "--strip-all",
                            "-o", str(output), str(obj), str(SOURCE / "Launcher.def")], check=True)
    print(f"Built {output} ({output.stat().st_size} bytes, embedded command: {len(cmd)} UTF-16 characters)")


if __name__ == "__main__":
    main()
