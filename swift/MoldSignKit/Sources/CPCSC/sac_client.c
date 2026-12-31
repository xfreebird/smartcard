// Optional installed PKCS#11 clients. Only an explicitly selected device
// family can open its own provider, for one particular PC/SC reader.
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#if defined(__linux__) || (defined(__APPLE__) && TARGET_OS_OSX) || defined(SAC_TESTING)
#if defined(__linux__) && !defined(_XOPEN_SOURCE)
#define _XOPEN_SOURCE 700
#endif
#include "cpcsc.h"
#include <dlfcn.h>
#include <limits.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

// OASIS PKCS #11 v2.40 Unix ABI through C_Sign. The optional provider must not
// require vendor headers or a linked SDK. CK_ULONG is native unsigned long, including
// for all handles, flags, lengths and return values. Tests check offsets against
// the platform p11-kit header when available.
typedef unsigned long Word;
typedef unsigned char Byte;
typedef struct { Byte major, minor; } Version;
typedef struct {
    Byte description[64], manufacturer[32];
    Word flags;
    Version hardware, firmware;
} Slot;
typedef struct {
    Byte label[32], manufacturer[32], model[16], serial[16];
    Word flags, maxSessions, sessions, maxRW, rw, maxPIN, minPIN;
    Word publicTotal, publicFree, privateTotal, privateFree;
    Version hardware, firmware;
    Byte utc[16];
} Token;
typedef struct { Word slot, state, flags, error; } Session;
typedef struct { Word type; void *value; Word length; } Attribute;
typedef struct { Word mechanism; void *parameter; Word length; } Mechanism;
typedef struct { Word minBits, maxBits, flags; } MechanismInfo;
typedef Word (*Notify)(Word, Word, void *);
typedef void (*Unused)(void);
typedef struct {
    Version version;
    Word (*C_Initialize)(void *);
    Word (*C_Finalize)(void *);
    Unused info[2];
    Word (*C_GetSlotList)(Byte, Word *, Word *);
    Word (*C_GetSlotInfo)(Word, Slot *);
    Word (*C_GetTokenInfo)(Word, Token *);
    Unused mechanismList;
    Word (*C_GetMechanismInfo)(Word, Word, MechanismInfo *);
    Unused management[3];
    Word (*C_OpenSession)(Word, Word, void *, Notify, Word *);
    Word (*C_CloseSession)(Word);
    Unused closeAll;
    Word (*C_GetSessionInfo)(Word, Session *);
    Unused operationState[2];
    Word (*C_Login)(Word, Word, Byte *, Word);
    Word (*C_Logout)(Word);
    Unused objects[4];
    Word (*C_GetAttributeValue)(Word, Word, Attribute *, Word);
    Unused setAttribute;
    Word (*C_FindObjectsInit)(Word, Attribute *, Word);
    Word (*C_FindObjects)(Word, Word *, Word, Word *);
    Word (*C_FindObjectsFinal)(Word);
    Unused encryptDecryptDigest[13];
    Word (*C_SignInit)(Word, Mechanism *, Word);
    Word (*C_Sign)(Word, Byte *, Word, Byte *, Word *);
} Functions;
typedef Word (*GetFunctionList)(Functions **);

enum {
    slotPresent = 1, hardwareSlot = 4, loginRequired = 4, userPINInitialized = 8, protectedPath = 0x100,
    tokenInitialized = 0x400, userPINCountLow = 0x10000, finalTry = 0x20000,
    pinLocked = 0x40000, changePIN = 0x80000, errorState = 0x1000000,
    rsaPKCS = 1, canSign = 0x800, serialSession = 4, publicSession = 0, userSession = 1, user = 1,
    attrClass = 0, attrToken = 1, attrPrivate = 2, attrValue = 0x11,
    attrCertType = 0x80, attrKeyType = 0x100, attrID = 0x102, attrSign = 0x108,
    attrModulus = 0x120, attrExponent = 0x122, attrAlwaysAuthenticate = 0x202,
    certificateClass = 1, privateClass = 3, x509 = 0, rsa = 0,
    badAttribute = 0x12, wrongPIN = 0xa0, invalidPIN = 0xa1, badLength = 0xa2,
    expiredPIN = 0xa3, blockedPIN = 0xa4, alreadyLoggedIn = 0x100,
    maxSlots = 64, maxCertificates = 64, maxDER = 8192, maxID = 256
};

// Only vendor installation paths are allowed. Canonicalization accommodates
// /lib -> /usr/lib and versioned .so files, never an alternate module name.
static bool clientPath(int32_t client, const char *resolved) {
#if defined(__APPLE__)
    return client == SAC_CRYPTOMATE64 && !strcmp(resolved, "/usr/local/lib/libacos5pkcs11.dylib");
#else
    const char *name, *base;
    if (client == SAC_CRYPTOMATE64) {
        name = strncmp(resolved, "/usr/", 5) ? resolved : resolved+4;
        base = "/lib/libacospkcs11.so";
    } else {
        if (client != SAC_ETOKEN ||
            (strncmp(resolved, "/usr/lib/", 9) && strncmp(resolved, "/usr/lib64/", 11) &&
             strncmp(resolved, "/lib/", 5) && strncmp(resolved, "/lib64/", 7))) return false;
        name = strrchr(resolved, '/') + 1;
        base = "libeToken.so";
    }
    size_t n = strlen(base);
    if (strncmp(name, base, n)) return false;
    name += n;
    while (*name) {
        if (*name++ != '.') return false;
        size_t digits = strspn(name, "0123456789");
        if (!digits) return false;
        name += digits;
    }
    return true;
#endif
}

static bool trustedLibrary(int32_t client, char *resolved) {
    if (!clientPath(client, resolved)) return false;
    struct stat st;
    for (char *p = resolved + 1; *p; p++) {
        if (*p != '/') continue;
        *p = 0;
        bool safe = !lstat(resolved, &st) && S_ISDIR(st.st_mode) && !st.st_uid && !(st.st_mode & 022);
        *p = '/';
        if (!safe) return false;
    }
    return !lstat(resolved, &st) && S_ISREG(st.st_mode) && !st.st_uid && !(st.st_mode & 022);
}

static bool moduleBinding(const char *resolved, sac_module_binding *binding) {
    struct stat st;
    size_t n = strlen(resolved);
    if (n >= sizeof(binding->path) || lstat(resolved, &st)) return false;
    memset(binding, 0, sizeof(*binding));
    binding->device = (uint64_t)st.st_dev;
    binding->inode = (uint64_t)st.st_ino;
    binding->size = (uint64_t)st.st_size;
    binding->modified_seconds = (uint64_t)st.st_mtime;
#if defined(__APPLE__)
    binding->modified_nanoseconds = (uint64_t)st.st_mtimespec.tv_nsec;
#else
    binding->modified_nanoseconds = (uint64_t)st.st_mtim.tv_nsec;
#endif
    memcpy(binding->path, resolved, n + 1);
    return true;
}

static void *openClient(int32_t client, sac_module_binding *actual, const sac_module_binding *expected) {
    // Leave native architecture selection, code signing and hardened runtime
    // validation to the OS. No bundled, translated or general PKCS#11 fallback.
    int flags = RTLD_NOW | RTLD_LOCAL;
#if defined(__APPLE__)
    if (client != SAC_CRYPTOMATE64 || getenv("DYLD_LIBRARY_PATH") || getenv("DYLD_ROOT_PATH")) return NULL;
    flags |= RTLD_FIRST;
    static const char *const paths[] = {"/usr/local/lib/libacos5pkcs11.dylib", NULL};
#else
    static const char *const safeNet[] = {
        "/usr/lib64/libeToken.so", "/usr/lib/pkcs11/libeToken.so",
        "/usr/lib/libeToken.so", "/usr/lib/x86_64-linux-gnu/libeToken.so", NULL
    };
    static const char *const acs[] = {"/lib/libacospkcs11.so", "/usr/lib/libacospkcs11.so", NULL};
    const char *const *paths = client == SAC_CRYPTOMATE64 ? acs : safeNet;
#endif
    for (size_t i = 0; paths[i]; i++) {
        char resolved[PATH_MAX];
        // MD940 uses the existing SafeNet module paths and provenance policy unchanged.
        int32_t pathClient = client == SAC_IDPRIME_MPASS ? SAC_ETOKEN : client;
        if (realpath(paths[i], resolved) && trustedLibrary(pathClient, resolved)) {
            sac_module_binding current = {0};
            if (actual && (!moduleBinding(resolved, &current) ||
                           (expected && memcmp(expected, &current, sizeof(current))))) return NULL;
            void *handle = dlopen(resolved, flags);
            if (handle && actual) {
                sac_module_binding after = {0};
                if (!moduleBinding(resolved, &after) || memcmp(&current, &after, sizeof(current))) {
                    dlclose(handle);
                    return NULL;
                }
                *actual = current;
            }
            return handle;
        }
    }
    return NULL;
}

static size_t fieldLength(const Byte *field, size_t length) {
    while (length && (field[length-1] == ' ' || !field[length-1])) length--;
    return length;
}

static bool fieldEquals(const Byte *field, size_t length, const char *text) {
    return fieldLength(field, length) == strlen(text) && !memcmp(field, text, strlen(text));
}

// pcsc-lite appends two hexadecimal indices, e.g. " 00 00". Some client
// descriptions omit them. Two explicitly different indices must never match.
static bool hasSuffix(const Byte *name, size_t n) {
    if (n <= 6 || name[n-6] != ' ' || name[n-3] != ' ') return false;
    for (size_t i = n-5; i < n; i++) {
        if (i == n-3) continue;
        if (!name[i] || !strchr("0123456789abcdefABCDEF", name[i])) return false;
    }
    return true;
}

// ACS also sells T2, Nano and EVO devices. A shared brand or token label
// does not establish that the reader holds the ACOS5-64 profile.
static bool cryptoMateReader(const char *reader) {
    const char base[] = "ACS CryptoMate64";
    size_t n = strlen(reader);
    if (hasSuffix((const Byte *)reader, n)) n -= 6;
    return n == sizeof(base)-1 && !memcmp(reader, base, n);
}

static bool sameReader(const char *reader, const Slot *slot) {
    size_t n = strlen(reader), m = fieldLength(slot->description, sizeof(slot->description));
    if (!n || !m) return false;
    if (n == m) return !memcmp(reader, slot->description, n);
    const Byte *name = (const Byte *)reader;
    if (n == m+6 && hasSuffix(name, n) && !hasSuffix(slot->description, m))
        return !memcmp(reader, slot->description, m);
    return false;
}

// A stripped description must map back to exactly one live PC/SC name as
// well. A second reader of the same model may be absent from the client's slot list.
static bool uniqueReader(const char *reader, const Slot *slot) {
    char names[4096] = {0};
    uint32_t size = sizeof(names);
    int64_t context = 0;
    if (c_scard_establish(0, &context)) return false;
    int32_t rc = c_scard_list_readers(&context, names, &size);
    c_scard_release(&context);
    if (rc || size < 2 || size > sizeof(names) || names[size-1] || names[size-2]) return false;
    unsigned matches = 0;
    for (const char *name = names; *name; name += strlen(name)+1) {
        if (!sameReader(name, slot)) continue;
        if (strcmp(name, reader)) return false;
        matches++;
    }
    return matches == 1;
}

static int32_t chooseSlot(Functions *f, int32_t client, const char *reader, Word *slot) {
    if (client == SAC_CRYPTOMATE64 && !cryptoMateReader(reader)) return SAC_CHANGED;
    // The null query refreshes the vendor's view of hot-plugged slots.
    Word slots[maxSlots], count = 0;
    if (f->C_GetSlotList(1, NULL, &count) || count > maxSlots) return SAC_UNAVAILABLE;
    Word expected = count;
    if (!count || f->C_GetSlotList(1, slots, &count) || count != expected) return SAC_CHANGED;
    unsigned matches = 0;
    for (Word i = 0; i < count; i++) {
        Slot info = {0};
        if (f->C_GetSlotInfo(slots[i], &info)) return SAC_CHANGED;
        if (sameReader(reader, &info)) {
            if (client == SAC_CRYPTOMATE64 && !fieldEquals(info.manufacturer, 32, "ACS")) return SAC_CHANGED;
            Word required = slotPresent | hardwareSlot;
            if ((info.flags & required) != required) return SAC_CHANGED;
            if (!fieldEquals(info.description, 64, reader) && !uniqueReader(reader, &info)) return SAC_CHANGED;
            *slot = slots[i];
            matches++;
        }
    }
    return matches == 1 ? SAC_OK : SAC_CHANGED;
}

static int32_t checkToken(Functions *f, int32_t client, Word slot, Token *token) {
    if (f->C_GetTokenInfo(slot, token)) return SAC_CHANGED;
    const Byte *vendor = token->manufacturer, *model = token->model;
    if (!fieldLength(token->serial, 16)) return SAC_UNAVAILABLE;
    if (client == SAC_CRYPTOMATE64) {
        if (!fieldEquals(vendor, 32, "Advanced Card Systems Ltd.") ||
            !fieldEquals(model, 16, "ACOS5-64")) return SAC_UNAVAILABLE;
    } else if (client == SAC_IDPRIME_MPASS) {
        // Confirmed public metadata for the separately authorized MD940 user identity.
        // A product label, ATR alone or an original 5110 must not enter this route.
        if (!fieldEquals(vendor, 32, "Gemalto") || !fieldEquals(model, 16, "ID Prime MD"))
            return SAC_UNAVAILABLE;
    } else if (client != SAC_ETOKEN ||
               !(fieldEquals(vendor, 32, "SafeNet, Inc.") || fieldEquals(vendor, 32, "SafeNet") ||
                 fieldEquals(vendor, 32, "Thales") || fieldEquals(vendor, 32, "Gemalto") ||
                 fieldEquals(vendor, 32, "Aladdin Knowledge Systems Ltd.")) ||
               !(fieldEquals(model, 16, "eToken") || fieldEquals(model, 16, "eToken 5110") ||
                 fieldEquals(model, 16, "eToken 5110 SC"))) return SAC_UNAVAILABLE;
    if (token->flags & pinLocked) return SAC_PIN_BLOCKED;
    Word required = loginRequired | userPINInitialized | tokenInitialized;
    Word forbidden = protectedPath | changePIN | finalTry | errorState;
    // MPass must not consume another attempt when SAC warns that the user-PIN counter is low.
    // checkToken runs both before opening the public session and again immediately before login.
    if (client == SAC_IDPRIME_MPASS && (token->flags & userPINCountLow)) return SAC_PIN_COUNT_LOW;
    if ((token->flags & required) != required || (token->flags & forbidden)) return SAC_UNAVAILABLE;
    MechanismInfo mechanism = {0};
    if (f->C_GetMechanismInfo(slot, rsaPKCS, &mechanism) || !(mechanism.flags & canSign)) return SAC_UNAVAILABLE;
    return SAC_OK;
}

// C_FindObjects can return a partial batch. Keep going until zero, with
// one extra handle to distinguish a full result from an ambiguous result.
static bool findObjects(Functions *f, Word session, Attribute *filter, Word fields,
                        Word *objects, Word limit, Word *count) {
    if (f->C_FindObjectsInit(session, filter, fields)) return false;
    bool complete = false;
    *count = 0;
    while (*count <= limit) {
        Word handle = 0, found = 0;
        if (f->C_FindObjects(session, &handle, 1, &found)) break;
        if (!found) { complete = true; break; }
        if (!handle || found != 1 || *count == limit) break;
        objects[(*count)++] = handle;
    }
    return !f->C_FindObjectsFinal(session) && complete;
}

typedef struct {
    int32_t client;
    const char *reader;
    sac_binding *binding;
    sac_emit emit;
    void *context;
    const Byte *der, *info;
    size_t derLength, infoLength;
    Byte *pin, *signature;
    size_t pinLength, *signatureLength;
    sac_mpass_binding *capture;
    const sac_mpass_binding *expected;
    sac_module_binding module;
    const Byte *modulus, *exponent;
    size_t modulusLength, exponentLength;
    void *authorizationContext;
    sac_authorized authorized;
    bool pinDispatched;
} Operation;

typedef struct { Byte value[maxID]; Word length; } KeyID;

static bool permitted(Operation *op) {
    return op->client != SAC_IDPRIME_MPASS || op->capture ||
        (op->authorized && op->authorized(op->authorizationContext));
}

static bool sameInteger(const Byte *a, size_t n, const Byte *b, size_t m) {
    while (n > 1 && *a == 0) { a++; n--; }
    while (m > 1 && *b == 0) { b++; m--; }
    return n && n == m && !memcmp(a, b, n);
}

static int32_t certificates(Functions *f, Word session, Operation *op, KeyID *selected) {
    Word kind = certificateClass, type = x509;
    Byte yes = 1, no = 0;
    Attribute filter[] = {{attrClass, &kind, sizeof(kind)}, {attrCertType, &type, sizeof(type)},
                          {attrToken, &yes, 1}, {attrPrivate, &no, 1}};
    Word handles[maxCertificates], count = 0;
    if (!findObjects(f, session, filter, 4, handles, maxCertificates, &count)) return SAC_FAILED;
    KeyID ids[maxCertificates] = {0};
    for (Word i = 0; i < count; i++) {
        Attribute id = {attrID, ids[i].value, maxID};
        Word rv = f->C_GetAttributeValue(session, handles[i], &id, 1);
        if (rv == badAttribute || (!rv && !id.length)) continue; // e.g. a CA without an associated key
        if (rv || id.length > maxID) return SAC_FAILED;
        ids[i].length = id.length;
        for (Word j = 0; j < i; j++) {
            if (ids[j].length == id.length && !memcmp(ids[j].value, id.value, id.length)) return SAC_CHANGED;
        }
        Byte der[maxDER];
        Attribute cert = {attrValue, der, sizeof(der)};
        if (f->C_GetAttributeValue(session, handles[i], &cert, 1) ||
            !cert.length || cert.length > sizeof(der)) return SAC_FAILED;
        if (op->emit) op->emit(op->context, der, cert.length);
        else if (cert.length == op->derLength && !memcmp(der, op->der, cert.length)) {
            if (selected->length) return SAC_CHANGED;
            *selected = ids[i];
        }
    }
    return op->emit || selected->length ? SAC_OK : SAC_CHANGED;
}

static int32_t signOnce(Functions *f, Word session, Operation *op, KeyID *id) {
    // First prove that this ID names exactly one private key, even if a
    // second, unsuitable key shares it. Then check the key's capabilities.
    Word kind = privateClass, key = 0, count = 0;
    Byte yes = 1;
    Attribute filter[] = {{attrClass, &kind, sizeof(kind)}, {attrToken, &yes, 1},
                          {attrID, id->value, id->length}};
    if (!findObjects(f, session, filter, 3, &key, 1, &count) || count != 1) return SAC_CHANGED;
    Word type = ULONG_MAX;
    Byte isPrivate = 0, signing = 0;
    Attribute attributes[] = {{attrKeyType, &type, sizeof(type)}, {attrPrivate, &isPrivate, 1},
                              {attrSign, &signing, 1}};
    if (f->C_GetAttributeValue(session, key, attributes, 3) || attributes[0].length != sizeof(type) ||
        attributes[1].length != 1 || attributes[2].length != 1 ||
        type != rsa || isPrivate != 1 || signing != 1) return SAC_CHANGED;
    if (op->client == SAC_IDPRIME_MPASS) {
        Byte always = 1, modulus[513], exponent[8];
        Attribute exact[] = {{attrAlwaysAuthenticate, &always, 1},
                             {attrModulus, modulus, sizeof(modulus)}, {attrExponent, exponent, sizeof(exponent)}};
        if (f->C_GetAttributeValue(session, key, exact, 3) || exact[0].length != 1 || always != 0 ||
            exact[1].length > sizeof(modulus) || exact[2].length > sizeof(exponent) ||
            !sameInteger(modulus, exact[1].length, op->modulus, op->modulusLength) ||
            !sameInteger(exponent, exact[2].length, op->exponent, op->exponentLength)) return SAC_CHANGED;
    }
    if (!permitted(op)) return SAC_CANCELLED;
    Mechanism mechanism = {rsaPKCS, NULL, 0};
    if (f->C_SignInit(session, &mechanism, key)) return SAC_FAILED;
    Word length = *op->signatureLength;
    Byte info[51];
    size_t infoCount = op->client == SAC_IDPRIME_MPASS ? 35 : sizeof(info);
    if (op->infoLength != infoCount) return SAC_FAILED;
    memcpy(info, op->info, infoCount);
    if (!permitted(op)) return SAC_CANCELLED;
    if (f->C_Sign(session, info, infoCount, op->signature, &length) ||
        (length != 256 && length != 384 && length != 512) || length > *op->signatureLength) return SAC_FAILED;
    if (op->client == SAC_IDPRIME_MPASS && length != op->modulusLength) return SAC_FAILED;
    *op->signatureLength = length;
    return SAC_OK;
}

static bool sessionState(Functions *f, Word session, Word slot, Word state) {
    Session status = {0};
    return !f->C_GetSessionInfo(session, &status) && status.slot == slot &&
           status.state == state && status.flags == serialSession;
}

static void clearBytes(void *buffer, size_t length) {
    volatile uint8_t *p = buffer;
    while (length--) *p++ = 0;
}

void c_sac_clear_binding(sac_binding *binding) {
    if (binding) clearBytes(binding, sizeof(*binding));
}

void c_sac_clear_mpass_binding(sac_mpass_binding *binding) {
    if (binding) clearBytes(binding, sizeof(*binding));
}

static int32_t useSession(Functions *f, Word session, Word slot, Token *original, Operation *op) {
    if (!sessionState(f, session, slot, publicSession)) return SAC_UNAVAILABLE;
    KeyID selected = {0};
    int32_t result = certificates(f, session, op, &selected);
    if (result) return result;
    Word current = 0;
    Token live = {0};
    result = chooseSlot(f, op->client, op->reader, &current);
    if (result || current != slot) return SAC_CHANGED;
    result = checkToken(f, op->client, slot, &live);
    bool changed = memcmp(original->serial, live.serial, sizeof(live.serial)) != 0;
    Word minPIN = live.minPIN, maxPIN = live.maxPIN;
    clearBytes(&live, sizeof(live));
    if (result) return result;
    if (changed || !sessionState(f, session, slot, publicSession))
        return SAC_CHANGED;
    if (op->emit) return SAC_OK;
    if (op->client == SAC_IDPRIME_MPASS) {
        if (op->capture) {
            op->capture->key_id_length = (uint32_t)selected.length;
            memcpy(op->capture->key_id, selected.value, selected.length);
            op->capture->module = op->module;
            return SAC_OK;
        }
        if (!op->expected || selected.length != op->expected->key_id_length ||
            memcmp(selected.value, op->expected->key_id, selected.length)) return SAC_CHANGED;
    }
    if (op->pinLength < 4 || op->pinLength > 64 ||
        op->pinLength < minPIN || op->pinLength > maxPIN) return SAC_PIN_REJECTED;

    // One ordinary user login. A refusal, an existing login and transport loss
    // are all terminal. Never close another application's authenticated session.
    if (!permitted(op)) return SAC_CANCELLED;
    op->pinDispatched = true;
    Word rv = f->C_Login(session, user, op->pin, op->pinLength);
    if (rv == blockedPIN) return SAC_PIN_BLOCKED;
    if (rv == wrongPIN || rv == invalidPIN || rv == badLength || rv == expiredPIN) return SAC_PIN_REJECTED;
    if (rv == alreadyLoggedIn) return SAC_UNAVAILABLE;
    if (rv) return SAC_PIN_UNKNOWN;
    result = !permitted(op) ? SAC_CANCELLED :
        sessionState(f, session, slot, userSession) ? signOnce(f, session, op, &selected) : SAC_CHANGED;
    if (f->C_Logout(session) && !result) result = SAC_FAILED;
    return result;
}

static int32_t transact(Functions *f, Operation *op) {
    if (!op->binding) return SAC_CHANGED;
    if (!f || (f->version.major != 2 && f->version.major != 3) ||
        !f->C_Initialize || !f->C_Finalize || !f->C_GetSlotList || !f->C_GetSlotInfo ||
        !f->C_GetTokenInfo || !f->C_GetMechanismInfo || !f->C_OpenSession ||
        !f->C_CloseSession || !f->C_GetSessionInfo || !f->C_GetAttributeValue ||
        !f->C_FindObjectsInit || !f->C_FindObjects || !f->C_FindObjectsFinal ||
        !f->C_Login || !f->C_Logout || !f->C_SignInit || !f->C_Sign) return SAC_UNAVAILABLE;
    // Reject CKR_CRYPTOKI_ALREADY_INITIALIZED. We must own the provider's
    // initialization and all sessions or C_Login could reuse a previous login.
    if (f->C_Initialize(NULL)) return SAC_UNAVAILABLE;
    Word slot = 0, session = 0;
    Token token = {0};
    int32_t result = chooseSlot(f, op->client, op->reader, &slot);
    if (!result) result = checkToken(f, op->client, slot, &token);
    // Blank token serials are rejected by checkToken. The first successful
    // discovery pins the raw CK_TOKEN_INFO serial across provider restarts,
    // even if a replacement exposes the same reader, ATR and certificate.
    bool bound = fieldLength(op->binding->serial, sizeof(op->binding->serial)) != 0;
    if (!result && (bound ? memcmp(op->binding->serial, token.serial, sizeof(token.serial)) : !(op->emit || op->capture)))
        result = SAC_CHANGED;
    if (!result) {
        if (f->C_OpenSession(slot, serialSession, NULL, NULL, &session) || !session) result = SAC_UNAVAILABLE;
        else {
            result = useSession(f, session, slot, &token, op);
            if (f->C_CloseSession(session) && !result) result = SAC_FAILED;
        }
    }
    if (f->C_Finalize(NULL) && !result) result = SAC_FAILED;
    if (!result && !bound && (op->emit || op->capture))
        memcpy(op->binding->serial, token.serial, sizeof(token.serial));
    clearBytes(&token, sizeof(token));
    return result;
}

static int32_t operationOutcome(const Operation *op, int32_t result) {
    if (op->client == SAC_IDPRIME_MPASS && op->pinDispatched && result != SAC_OK &&
        result != SAC_PIN_REJECTED && result != SAC_PIN_BLOCKED && result != SAC_CANCELLED &&
        result != SAC_UNAVAILABLE) return SAC_PIN_UNKNOWN;
    return result;
}

static int32_t run(Operation *op) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    if (!op->reader || !*op->reader ||
        (op->client != SAC_ETOKEN && op->client != SAC_CRYPTOMATE64 && op->client != SAC_IDPRIME_MPASS) ||
        (op->client == SAC_IDPRIME_MPASS && !(op->capture || (op->expected && op->authorized))) ||
        (op->client == SAC_CRYPTOMATE64 && !cryptoMateReader(op->reader)) ||
        pthread_mutex_trylock(&lock)) return SAC_UNAVAILABLE;
    int32_t result = SAC_UNAVAILABLE;
    if (!permitted(op)) { pthread_mutex_unlock(&lock); return SAC_CANCELLED; }
    void *handle = openClient(op->client, op->client == SAC_IDPRIME_MPASS ? &op->module : NULL,
                              op->expected ? &op->expected->module : NULL);
    if (handle) {
        GetFunctionList get = (GetFunctionList)dlsym(handle, "C_GetFunctionList");
        Functions *f = NULL;
        if (get && !get(&f)) result = transact(f, op);
        dlclose(handle);
    }
    pthread_mutex_unlock(&lock);
    return operationOutcome(op, result);
}

int32_t c_sac_idprime_mpass_bind(const char *reader, const uint8_t *der, size_t der_len,
                                sac_mpass_binding *binding) {
    if (!binding) return SAC_FAILED;
    c_sac_clear_mpass_binding(binding);
    if (!reader || !der || !der_len || der_len > maxDER) return SAC_FAILED;
    Operation op = {.client = SAC_IDPRIME_MPASS, .reader = reader, .binding = &binding->token,
                    .capture = binding, .der = der, .derLength = der_len};
    int32_t result = run(&op);
    if (result) c_sac_clear_mpass_binding(binding);
    return result;
}

int32_t c_sac_idprime_mpass_sign(const char *reader, const sac_mpass_binding *binding,
                                const uint8_t *der, size_t der_len,
                                const uint8_t *modulus, size_t modulus_len,
                                const uint8_t *exponent, size_t exponent_len,
                                uint8_t *pin, size_t pin_len, const uint8_t *info, size_t info_len,
                                uint8_t *signature, size_t *signature_len,
                                void *context, sac_authorized authorized) {
    if (!pin) return SAC_FAILED;
    static const Byte sha1[] = {0x30,0x21,0x30,0x09,0x06,0x05,0x2b,0x0e,0x03,0x02,0x1a,0x05,0x00,0x04,0x14};
    int32_t result = SAC_FAILED;
    if (reader && binding && binding->key_id_length && binding->key_id_length <= maxID &&
        fieldLength(binding->token.serial, sizeof(binding->token.serial)) &&
        der && der_len && der_len <= maxDER && modulus &&
        (modulus_len == 256 || modulus_len == 384 || modulus_len == 512) &&
        exponent && exponent_len && exponent_len <= 8 && pin_len >= 4 && pin_len <= 16 &&
        info && info_len == 35 && !memcmp(info, sha1, sizeof(sha1)) && signature && signature_len &&
        *signature_len >= modulus_len && authorized) {
        sac_binding token = binding->token;
        Operation op = {.client = SAC_IDPRIME_MPASS, .reader = reader, .binding = &token,
                        .expected = binding, .der = der, .derLength = der_len,
                        .modulus = modulus, .modulusLength = modulus_len, .exponent = exponent,
                        .exponentLength = exponent_len, .pin = pin, .pinLength = pin_len,
                        .info = info, .infoLength = info_len, .signature = signature, .signatureLength = signature_len,
                        .authorizationContext = context, .authorized = authorized};
        result = run(&op);
        c_sac_clear_binding(&token);
    }
    clearBytes(pin, pin_len);
    return result;
}

int32_t c_sac_certificates(int32_t client, const char *reader, sac_binding *binding, void *context, sac_emit emit) {
    if (!emit) return SAC_FAILED;
    Operation op = {.client = client, .reader = reader, .binding = binding, .context = context, .emit = emit};
    return run(&op);
}

int32_t c_sac_sign(int32_t client, const char *reader, sac_binding *binding, const uint8_t *der, size_t der_len,
                   uint8_t *pin, size_t pin_len, const uint8_t *info, size_t info_len,
                   uint8_t *signature, size_t *signature_len) {
    if (!pin) return SAC_FAILED;
    int32_t result = SAC_FAILED;
    if (pin_len && der && der_len && der_len <= maxDER && info && info_len == 51 &&
        signature && signature_len && *signature_len) {
        Operation op = {.client = client, .reader = reader, .binding = binding, .der = der, .derLength = der_len,
                        .info = info, .infoLength = info_len, .pin = pin, .pinLength = pin_len,
                        .signature = signature, .signatureLength = signature_len};
        result = run(&op);
    }
    clearBytes(pin, pin_len);
    return result;
}
#endif
