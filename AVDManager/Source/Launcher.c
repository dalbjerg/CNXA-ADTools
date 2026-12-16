/* CNXA AVD Manager - a personal software project by Kenneth Dalbjerg.
 * Published under the CNXA-ADTools name; see README.md for rights notice.
 * Native Windows x64 launcher for the embedded PowerShell application.
 * Build with Build.py (GNU x64 toolchain) or Build.ps1 (MSVC).
 */
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#else
/* Win32 ABI declarations for the GNU/Linux cross-build. */
#define WINAPI __attribute__((ms_abi))
typedef unsigned short WCHAR;
typedef unsigned int DWORD;
typedef int BOOL;
typedef void *HANDLE;
typedef struct {
    DWORD cb; WCHAR *lpReserved, *lpDesktop, *lpTitle;
    DWORD dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars,
          dwFillAttribute, dwFlags;
    unsigned short wShowWindow, cbReserved2;
    unsigned char *lpReserved2;
    HANDLE hStdInput, hStdOutput, hStdError;
} STARTUPINFOW;
typedef struct { HANDLE hProcess,hThread; DWORD dwProcessId,dwThreadId; } PROCESS_INFORMATION;
extern DWORD WINAPI GetModuleFileNameW(HANDLE,WCHAR*,DWORD);
extern DWORD WINAPI GetSystemDirectoryW(WCHAR*,DWORD);
extern WCHAR * WINAPI GetCommandLineW(void);
extern WCHAR ** WINAPI CommandLineToArgvW(const WCHAR*,int*);
extern HANDLE WINAPI LocalFree(HANDLE);
extern BOOL WINAPI SetEnvironmentVariableW(const WCHAR*,const WCHAR*);
extern BOOL WINAPI CreateProcessW(const WCHAR*,WCHAR*,void*,void*,BOOL,DWORD,void*,const WCHAR*,STARTUPINFOW*,PROCESS_INFORMATION*);
extern DWORD WINAPI WaitForSingleObject(HANDLE,DWORD);
extern BOOL WINAPI GetExitCodeProcess(HANDLE,DWORD*);
extern BOOL WINAPI CloseHandle(HANDLE);
extern int WINAPI MessageBoxW(HANDLE,const WCHAR*,const WCHAR*,unsigned int);
extern void WINAPI ExitProcess(DWORD) __attribute__((noreturn));
#define CREATE_NO_WINDOW 0x08000000
#define INFINITE 0xffffffffu
#define MB_ICONERROR 0x10
#endif

#include "payload.h"
#define CAPACITY 32768u
static WCHAR directory[CAPACITY], powershell[CAPACITY];
static STARTUPINFOW startup;
static PROCESS_INFORMATION process;
static const WCHAR suffix[]=L"\\WindowsPowerShell\\v1.0\\powershell.exe";
static const WCHAR demoArg[]=L"-demo";

static void fail(const WCHAR *message) {
    MessageBoxW(0,message,L"CNXA AVD Manager - Connexa A/S",MB_ICONERROR);
    ExitProcess(1);
}
static unsigned short lower(unsigned short c) {
    return (c>='A' && c<='Z') ? (unsigned short)(c+('a'-'A')) : c;
}
static BOOL is_demo(const WCHAR *s) {
    DWORD i=0;
    while (demoArg[i] && lower(s[i])==demoArg[i]) ++i;
    return demoArg[i]==0 && s[i]==0;
}
void WINAPI entry(void) {
    DWORD n=GetModuleFileNameW(0,directory,CAPACITY), i, status=1;
    int count=0, argc;
    BOOL demo=0;
    WCHAR **argv;
    if(!n || n>=CAPACITY) fail(L"Cannot resolve the executable folder.");
    while(n && directory[n-1]!=L'\\') --n;
    if(!n) fail(L"Cannot resolve the executable folder.");
    directory[n]=0;

    n=GetSystemDirectoryW(powershell,CAPACITY);
    if(!n || n>=CAPACITY || n+sizeof(suffix)/sizeof(suffix[0])>=CAPACITY)
        fail(L"Cannot resolve Windows PowerShell.");
    for(i=0;i<sizeof(suffix)/sizeof(suffix[0]);++i) powershell[n+i]=suffix[i];

    argv=CommandLineToArgvW(GetCommandLineW(),&argc);
    if(argv) {
        for(count=1;count<argc;++count) if(is_demo(argv[count])) demo=1;
        LocalFree(argv);
    }
    if(!SetEnvironmentVariableW(L"CNXA_AVD_DEMO",demo?L"1":L"0"))
        fail(L"Could not initialize the application environment.");

    startup.cb=sizeof(startup);
    /* No execution-policy override, extraction, shell interpretation or
       separate .ps1 files. The embedded application runs in Windows PowerShell. */
    if(!CreateProcessW(powershell,launchCommand,0,0,0,CREATE_NO_WINDOW,0,directory,&startup,&process))
        fail(L"Could not start Windows PowerShell 5.1.");
    CloseHandle(process.hThread);
    WaitForSingleObject(process.hProcess,INFINITE);
    GetExitCodeProcess(process.hProcess,&status);
    CloseHandle(process.hProcess);
    ExitProcess(status);
}
