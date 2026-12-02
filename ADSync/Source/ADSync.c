#include <windows.h>
#include <shellapi.h>
#include "payload.h"

static WCHAR directory[32768];

/* Reconstructed from the native launcher in ADSync.exe. */
void WINAPI entry(void)
{
    DWORD n = GetModuleFileNameW(NULL, directory, 32768);
    if (!n || n >= 32768) ExitProcess(1);
    while (n && directory[n - 1] != L'\\') --n;
    if (!n) ExitProcess(1);
    directory[n] = L'\0';
    INT_PTR result = (INT_PTR)ShellExecuteW(NULL, L"open", L"powershell.exe",
        ADSYNC_ARGUMENTS, directory, SW_SHOWNORMAL);
    if (result <= 32) {
        MessageBoxW(NULL, L"Could not start Windows PowerShell.",
            L"ADSync launcher", MB_ICONERROR);
        ExitProcess(1);
    }
    ExitProcess(0);
}
