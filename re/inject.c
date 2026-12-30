/* inject.exe — 32-bit remote LoadLibrary injector for the PC/SC capture hook.
 * Build: i686-w64-mingw32-gcc -O2 -o inject.exe inject.c -lkernel32 -ladvapi32
 * Usage: inject.exe <pid> <full dll path>
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc != 3) { printf("usage: inject <pid> <dll>\n"); return 1; }
    DWORD pid = (DWORD)atoi(argv[1]);

    HANDLE tok;
    if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
        TOKEN_PRIVILEGES tp;
        LookupPrivilegeValueA(NULL, "SeDebugPrivilege", &tp.Privileges[0].Luid);
        tp.PrivilegeCount = 1;
        tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
        AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
        CloseHandle(tok);
    }

    HANDLE p = OpenProcess(PROCESS_ALL_ACCESS, FALSE, pid);
    if (!p) { printf("OpenProcess(%lu) err %lu\n", (unsigned long)pid, (unsigned long)GetLastError()); return 1; }
    size_t len = strlen(argv[2]) + 1;
    void *mem = VirtualAllocEx(p, NULL, len, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!mem) { printf("VirtualAllocEx err %lu\n", (unsigned long)GetLastError()); return 1; }
    if (!WriteProcessMemory(p, mem, argv[2], len, NULL)) { printf("WriteProcessMemory err %lu\n", (unsigned long)GetLastError()); return 1; }
    HANDLE t = CreateRemoteThread(p, NULL, 0, (LPTHREAD_START_ROUTINE)LoadLibraryA, mem, 0, NULL);
    if (!t) { printf("CreateRemoteThread err %lu\n", (unsigned long)GetLastError()); return 1; }
    WaitForSingleObject(t, 15000);
    DWORD code = 0;
    GetExitCodeThread(t, &code);
    printf("remote LoadLibraryA -> %lu (0 = failed)\n", (unsigned long)code);
    CloseHandle(t);
    VirtualFreeEx(p, mem, 0, MEM_RELEASE);
    CloseHandle(p);
    return code ? 0 : 1;
}
