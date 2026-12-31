/*
 * pcsc_hook.c — in-process IAT capture hook for the FEITIAN ePass2003 provider.
 *
 * The JVM's sunmscapi loads the system winscard.dll first (forced system32),
 * so a proxy DLL cannot win the loader search. Instead this DLL is injected
 * into the vendor server process and rewrites eps2003csp11.dll's WinSCard
 * import table to point at logging wrappers that forward to the originals.
 *
 * Build: i686-w64-mingw32-gcc -shared -O2 -o pcsc_hook.dll pcsc_hook.c -lkernel32
 * Inject: inject.exe <pid> C:\Users\user\pcsc_hook.dll
 *
 * PIN SAFETY: same mask as re/pcsc_trace.c — INS 20/21/24/2C/82/DA/DB/D6 data
 * fields are never logged, regardless of CLA (ePass SM wrapper uses 0x0C).
 */
#include <windows.h>
#include <winscard.h>
#include <stdio.h>
#include <stdarg.h>
#include <string.h>

static FILE *logf;
static CRITICAL_SECTION mu;
static LARGE_INTEGER t0, freq;

static void tlog(const char *fmt, ...) {
    if (!logf) return;
    EnterCriticalSection(&mu);
    LARGE_INTEGER n; QueryPerformanceCounter(&n);
    fprintf(logf, "[%10.6f] ", (double)(n.QuadPart - t0.QuadPart) / (double)freq.QuadPart);
    va_list ap; va_start(ap, fmt); vfprintf(logf, fmt, ap); va_end(ap);
    fputc('\n', logf); fflush(logf);
    LeaveCriticalSection(&mu);
}

static void hex_out(FILE *f, const unsigned char *b, size_t n) {
    for (size_t i = 0; i < n; i++) fprintf(f, "%02X", b[i]);
}

static void log_bytes(const char *tag, SCARDHANDLE h, const unsigned char *b, DWORD n) {
    if (!logf) return;
    EnterCriticalSection(&mu);
    LARGE_INTEGER n2; QueryPerformanceCounter(&n2);
    fprintf(logf, "[%10.6f] %s hCard=%p len=%lu bytes=",
            (double)(n2.QuadPart - t0.QuadPart) / (double)freq.QuadPart, tag, (void*)h, (unsigned long)n);
    if (b && n) hex_out(logf, b, n);
    fputc('\n', logf); fflush(logf);
    LeaveCriticalSection(&mu);
}

static void log_apdu_out(SCARDHANDLE h, const unsigned char *b, DWORD n) {
    if (!logf) return;
    EnterCriticalSection(&mu);
    LARGE_INTEGER n2; QueryPerformanceCounter(&n2);
    fprintf(logf, "[%10.6f] TX hCard=%p len=%lu APDU=",
            (double)(n2.QuadPart - t0.QuadPart) / (double)freq.QuadPart, (void*)h, (unsigned long)n);
    if (!b || n == 0) fprintf(logf, "<empty>");
    else {
        size_t hdr = n < 5 ? n : 5;
        hex_out(logf, b, hdr);
        int secret = n >= 2 && (b[1] == 0x20 || b[1] == 0x21 || b[1] == 0x24 || b[1] == 0x2C ||
                                b[1] == 0x82 || b[1] == 0xDA || b[1] == 0xDB || b[1] == 0xD6);
        if (secret) fprintf(logf, "..[PIN-DATA MASKED, %lu bytes]", (unsigned long)(n - hdr));
        else hex_out(logf, b + hdr, n - hdr);
    }
    fputc('\n', logf); fflush(logf);
    LeaveCriticalSection(&mu);
}

/* originals, filled from the provider IAT before patching */
static LONG (WINAPI *o_SCardEstablishContext)(DWORD, LPCVOID, LPCVOID, LPSCARDCONTEXT);
static LONG (WINAPI *o_SCardReleaseContext)(SCARDCONTEXT);
static LONG (WINAPI *o_SCardIsValidContext)(SCARDCONTEXT);
static LONG (WINAPI *o_SCardListReadersA)(SCARDCONTEXT, LPCSTR, LPSTR, LPDWORD);
static LONG (WINAPI *o_SCardConnectW)(SCARDCONTEXT, LPCWSTR, DWORD, DWORD, LPSCARDHANDLE, LPDWORD);
static LONG (WINAPI *o_SCardReconnect)(SCARDHANDLE, DWORD, DWORD, DWORD, LPDWORD);
static LONG (WINAPI *o_SCardDisconnect)(SCARDHANDLE, DWORD);
static LONG (WINAPI *o_SCardBeginTransaction)(SCARDHANDLE);
static LONG (WINAPI *o_SCardEndTransaction)(SCARDHANDLE, DWORD);
static LONG (WINAPI *o_SCardStatusW)(SCARDHANDLE, LPWSTR, LPDWORD, LPDWORD, LPDWORD, LPBYTE, LPDWORD);
static LONG (WINAPI *o_SCardGetStatusChangeW)(SCARDCONTEXT, DWORD, LPSCARD_READERSTATEW, DWORD);
static LONG (WINAPI *o_SCardTransmit)(SCARDHANDLE, const SCARD_IO_REQUEST*, LPCBYTE, DWORD, SCARD_IO_REQUEST*, LPBYTE, LPDWORD);

static LONG WINAPI h_SCardEstablishContext(DWORD s, LPCVOID a, LPCVOID b, LPSCARDCONTEXT c) {
    LONG r = o_SCardEstablishContext(s, a, b, c);
    tlog("SCardEstablishContext -> 0x%08lX ctx=%p", (unsigned long)r, c ? (void*)*c : NULL);
    return r;
}
static LONG WINAPI h_SCardReleaseContext(SCARDCONTEXT c) {
    tlog("SCardReleaseContext ctx=%p", (void*)c);
    return o_SCardReleaseContext(c);
}
static LONG WINAPI h_SCardIsValidContext(SCARDCONTEXT c) { return o_SCardIsValidContext(c); }
static LONG WINAPI h_SCardListReadersA(SCARDCONTEXT c, LPCSTR g, LPSTR r, LPDWORD n) {
    LONG rv = o_SCardListReadersA(c, g, r, n);
    tlog("SCardListReadersA -> 0x%08lX", (unsigned long)rv);
    if (rv == SCARD_S_SUCCESS && r && n && *n) tlog("readers: %.*s", (int)(*n - 1), r);
    return rv;
}
static LONG WINAPI h_SCardConnectW(SCARDCONTEXT c, LPCWSTR reader, DWORD share, DWORD proto, LPSCARDHANDLE card, LPDWORD active) {
    LONG r = o_SCardConnectW(c, reader, share, proto, card, active);
    tlog("SCardConnect(reader=\"%ls\", share=%lu, proto=%lu) -> 0x%08lX hCard=%p active=%lu",
         reader ? reader : L"?", (unsigned long)share, (unsigned long)proto, (unsigned long)r,
         card ? (void*)*card : NULL, active ? (unsigned long)*active : 0UL);
    return r;
}
static LONG WINAPI h_SCardReconnect(SCARDHANDLE h, DWORD share, DWORD proto, DWORD disp, LPDWORD po) {
    LONG r = o_SCardReconnect(h, share, proto, disp, po);
    tlog("SCardReconnect(hCard=%p) -> 0x%08lX", (void*)h, (unsigned long)r);
    return r;
}
static LONG WINAPI h_SCardDisconnect(SCARDHANDLE h, DWORD disp) {
    tlog("SCardDisconnect(hCard=%p, disp=%lu)", (void*)h, (unsigned long)disp);
    return o_SCardDisconnect(h, disp);
}
static LONG WINAPI h_SCardBeginTransaction(SCARDHANDLE h) {
    tlog("SCardBeginTransaction(hCard=%p)", (void*)h);
    return o_SCardBeginTransaction(h);
}
static LONG WINAPI h_SCardEndTransaction(SCARDHANDLE h, DWORD disp) {
    tlog("SCardEndTransaction(hCard=%p, disp=%lu)", (void*)h, (unsigned long)disp);
    return o_SCardEndTransaction(h, disp);
}
static LONG WINAPI h_SCardStatusW(SCARDHANDLE h, LPWSTR reader, LPDWORD rl, LPDWORD state, LPDWORD proto, LPBYTE atr, LPDWORD al) {
    LONG r = o_SCardStatusW(h, reader, rl, state, proto, atr, al);
    tlog("SCardStatus(hCard=%p) -> 0x%08lX state=%#lx proto=%#lx", (void*)h, (unsigned long)r,
         state ? (unsigned long)*state : 0UL, proto ? (unsigned long)*proto : 0UL);
    if (r == SCARD_S_SUCCESS && atr && al && *al) log_bytes("ATR", h, atr, *al);
    return r;
}
static LONG WINAPI h_SCardGetStatusChangeW(SCARDCONTEXT c, DWORD t, LPSCARD_READERSTATEW s, DWORD n) {
    return o_SCardGetStatusChangeW(c, t, s, n);
}
static LONG WINAPI h_SCardTransmit(SCARDHANDLE h, const SCARD_IO_REQUEST *spci, LPCBYTE send, DWORD send_len,
                                   SCARD_IO_REQUEST *rpci, LPBYTE recv, LPDWORD recv_len) {
    log_apdu_out(h, send, send_len);
    LONG r = o_SCardTransmit(h, spci, send, send_len, rpci, recv, recv_len);
    if (r == SCARD_S_SUCCESS) log_bytes("RX", h, recv, recv_len ? *recv_len : 0);
    else tlog("SCardTransmit(hCard=%p) FAILED 0x%08lX", (void*)h, (unsigned long)r);
    return r;
}

struct entry { const char *name; void *wrapper; void **orig; };
static struct entry entries[] = {
    { "SCardEstablishContext",   (void*)h_SCardEstablishContext,   (void**)&o_SCardEstablishContext },
    { "SCardReleaseContext",     (void*)h_SCardReleaseContext,     (void**)&o_SCardReleaseContext },
    { "SCardIsValidContext",     (void*)h_SCardIsValidContext,     (void**)&o_SCardIsValidContext },
    { "SCardListReadersA",       (void*)h_SCardListReadersA,       (void**)&o_SCardListReadersA },
    { "SCardConnectW",           (void*)h_SCardConnectW,           (void**)&o_SCardConnectW },
    { "SCardReconnect",          (void*)h_SCardReconnect,          (void**)&o_SCardReconnect },
    { "SCardDisconnect",         (void*)h_SCardDisconnect,         (void**)&o_SCardDisconnect },
    { "SCardBeginTransaction",   (void*)h_SCardBeginTransaction,   (void**)&o_SCardBeginTransaction },
    { "SCardEndTransaction",     (void*)h_SCardEndTransaction,     (void**)&o_SCardEndTransaction },
    { "SCardStatusW",            (void*)h_SCardStatusW,            (void**)&o_SCardStatusW },
    { "SCardGetStatusChangeW",   (void*)h_SCardGetStatusChangeW,   (void**)&o_SCardGetStatusChangeW },
    { "SCardTransmit",           (void*)h_SCardTransmit,           (void**)&o_SCardTransmit },
};

static int patch_provider(const char *module) {
    HMODULE mod = GetModuleHandleA(module);
    if (!mod) { tlog("provider %s not loaded", module); return 0; }
    unsigned char *base = (unsigned char*)mod;
    IMAGE_DOS_HEADER *dos = (IMAGE_DOS_HEADER*)base;
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS*)(base + dos->e_lfanew);
    IMAGE_DATA_DIRECTORY *dir = &nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dir->VirtualAddress) return 0;
    IMAGE_IMPORT_DESCRIPTOR *imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir->VirtualAddress);
    int patched = 0;
    for (; imp->Name; imp++) {
        const char *dll = (const char*)(base + imp->Name);
        if (_stricmp(dll, "winscard.dll") != 0) continue;
        IMAGE_THUNK_DATA *oft = imp->OriginalFirstThunk ?
            (IMAGE_THUNK_DATA*)(base + imp->OriginalFirstThunk) : (IMAGE_THUNK_DATA*)(base + imp->FirstThunk);
        IMAGE_THUNK_DATA *iat = (IMAGE_THUNK_DATA*)(base + imp->FirstThunk);
        for (; oft->u1.AddressOfData; oft++, iat++) {
            if (IMAGE_SNAP_BY_ORDINAL(oft->u1.Ordinal)) continue;
            IMAGE_IMPORT_BY_NAME *byname = (IMAGE_IMPORT_BY_NAME*)(base + oft->u1.AddressOfData);
            for (size_t e = 0; e < sizeof(entries)/sizeof(entries[0]); e++) {
                if (strcmp((const char*)byname->Name, entries[e].name) != 0) continue;
                DWORD old;
                if (!VirtualProtect(&iat->u1.Function, sizeof(void*), PAGE_READWRITE, &old)) break;
                *entries[e].orig = (void*)iat->u1.Function;
                iat->u1.Function = (ULONG_PTR)entries[e].wrapper;
                VirtualProtect(&iat->u1.Function, sizeof(void*), old, &old);
                patched++;
                break;
            }
        }
    }
    return patched;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(inst);
        InitializeCriticalSection(&mu);
        QueryPerformanceFrequency(&freq);
        QueryPerformanceCounter(&t0);
        const char *path = getenv("PCSC_TRACE_FILE");
        if (!path || !path[0] || path[1] != ':') path = "C:\\Users\\user\\captures\\epass-pin-change.log";
        logf = fopen(path, "a");
        tlog("=== pcsc_hook loaded pid=%lu ===", (unsigned long)GetCurrentProcessId());
        int n = patch_provider("eps2003csp11.dll");
        tlog("patched %d WinSCard imports in eps2003csp11.dll", n);
    } else if (reason == DLL_PROCESS_DETACH) {
        if (logf) { fclose(logf); logf = NULL; }
    }
    return TRUE;
}
