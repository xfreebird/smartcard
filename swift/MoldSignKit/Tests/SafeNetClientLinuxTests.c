// Offline table for the Unix Cryptoki ABI. Never call the dynamic loader or PC/SC.
#define SAC_TESTING
#include "../Sources/CPCSC/sac_client.c"
#include <assert.h>

#if __has_include(<p11-kit-1/p11-kit/pkcs11.h>)
#include <p11-kit-1/p11-kit/pkcs11.h>
#define CHECK_OFFSET(member) _Static_assert(offsetof(Functions, member) == offsetof(CK_FUNCTION_LIST, member), #member)
CHECK_OFFSET(C_GetSlotList);
CHECK_OFFSET(C_GetMechanismInfo);
CHECK_OFFSET(C_OpenSession);
CHECK_OFFSET(C_GetSessionInfo);
CHECK_OFFSET(C_Login);
CHECK_OFFSET(C_GetAttributeValue);
CHECK_OFFSET(C_FindObjectsInit);
CHECK_OFFSET(C_Sign);
_Static_assert(sizeof(Slot) == sizeof(CK_SLOT_INFO), "slot");
_Static_assert(sizeof(Token) == sizeof(CK_TOKEN_INFO), "token");
_Static_assert(sizeof(Session) == sizeof(CK_SESSION_INFO), "session");
_Static_assert(sizeof(Attribute) == sizeof(CK_ATTRIBUTE), "attribute");
_Static_assert(sizeof(Mechanism) == sizeof(CK_MECHANISM), "mechanism");
_Static_assert(sizeof(MechanismInfo) == sizeof(CK_MECHANISM_INFO), "mechanism info");
#endif

#define BASE "SafeNet eToken 5100 [eToken 5110 SC]"
#define READER BASE " 00 00"
#define ACS_BASE "ACS CryptoMate64"
#define ACS_READER ACS_BASE " 00 00"
static const Byte first[] = {0x30, 1, 1}, second[] = {0x30, 1, 2};
static struct {
    const char *name, *reader;
    int32_t client;
    bool acs, wrongMaker, wrongSlot, blankSerial;
    Word maxPIN;
    Word slotFlags, flags, getTokenCount, objects, next;
    Word initError, loginError, logoutError, signError, finalError, signingKey;
    bool loggedIn, secondReader, secondSlot, swapped, replacement, wrongModel;
    bool repeatedDER, repeatedID, missingKey, ambiguous, nonRSA, cannotSign;
    unsigned finished, opened, closed, found, emitted, logins, logouts, signatures;
} sim;

int32_t c_scard_establish(uint32_t scope, void *ctx) {
    assert(scope == 0);
    *(int64_t *)ctx = 1;
    return 0;
}
int32_t c_scard_list_readers(void *ctx, char *names, uint32_t *len) {
    assert(*(int64_t *)ctx == 1);
    const char *firstName = sim.acs ? ACS_READER : READER;
    const char *otherName = !sim.secondReader ? "" : sim.acs ? ACS_BASE " 01 00" : BASE " 01 00";
    size_t n = strlen(firstName)+1;
    size_t size = n + strlen(otherName)+1 + (sim.secondReader ? 1 : 0);
    assert(*len >= size);
    memcpy(names, firstName, n);
    memcpy(names+n, otherName, strlen(otherName)+1);
    names[size-1] = 0;
    *len = (uint32_t)size;
    return 0;
}
int32_t c_scard_release(void *ctx) { assert(*(int64_t *)ctx == 1); return 0; }

static Word initialize(void *args) { assert(!args); return sim.initError; }
static Word finish(void *args) { assert(!args); sim.finished++; return sim.finalError; }
static Word slots(Byte present, Word *values, Word *count) {
    Word available = sim.secondSlot ? 2 : 1;
    assert(present);
    if (values) {
        assert(*count == available);
        values[0] = 5;
        if (sim.secondSlot) values[1] = 9;
    }
    *count = available;
    return 0;
}
static Word slotInfo(Word slot, Slot *value) {
    assert(slot == 5 || slot == 9);
    memset(value->description, ' ', 64);
    memcpy(value->description, sim.name, strlen(sim.name));
    if (sim.acs && !sim.wrongSlot) memcpy(value->manufacturer, "ACS", 3);
    value->flags = sim.slotFlags;
    return 0;
}
static Word tokenInfo(Word slot, Token *token) {
    assert(slot == 5);
    const char *vendor = sim.acs && !sim.wrongMaker ? "Advanced Card Systems Ltd." : "SafeNet, Inc.";
    const char *model = sim.wrongModel ? "Other!" : sim.acs ? "ACOS5-64" : "eToken";
    memcpy(token->manufacturer, vendor, strlen(vendor));
    memcpy(token->model, model, strlen(model));
    // A custom token label cannot substitute for any of the three vendor/model fields.
    memcpy(token->label, ACS_BASE, sizeof(ACS_BASE)-1);
    if (!sim.blankSerial) token->serial[0] = sim.replacement || (sim.swapped && sim.getTokenCount) ? 'B' : 'A';
    token->flags = sim.flags;
    token->minPIN = 4; token->maxPIN = sim.maxPIN;
    sim.getTokenCount++;
    return 0;
}
static Word mechanismInfo(Word slot, Word mechanism, MechanismInfo *value) {
    assert(slot == 5 && mechanism == 1);
    value->flags = 0x800;
    return 0;
}
static Word openSession(Word slot, Word flags, void *data, Notify callback, Word *session) {
    assert(slot == 5 && flags == 4 && !data && !callback);
    *session = 13;
    sim.opened++;
    return 0;
}
static Word closeSession(Word session) { assert(session == 13); sim.closed++; return 0; }
static Word sessionInfo(Word session, Session *status) {
    assert(session == 13);
    *status = (Session){5, sim.loggedIn ? 1 : 0, 4, 0};
    return 0;
}
static Word login(Word session, Word role, Byte *pin, Word length) {
    assert(session == 13 && role == 1 && pin && length == 6 && !sim.loggedIn);
    assert(++sim.logins == 1);
    sim.loggedIn = !sim.loginError;
    return sim.loginError;
}
static Word logout(Word session) {
    assert(session == 13 && sim.loggedIn);
    sim.loggedIn = false;
    sim.logouts++;
    return sim.logoutError;
}

static Word attr(Word session, Word object, Attribute *fields, Word count) {
    assert(session == 13);
    if (object == 41 || object == 42) {
        assert(count == 1 && !sim.loggedIn);
        if (fields->type == attrID) {
            Byte id[] = {0, (Byte)(object == 41 || sim.repeatedID ? 1 : 2)};
            assert(fields->length >= sizeof(id));
            memcpy(fields->value, id, sizeof(id));
            fields->length = sizeof(id);
        } else {
            assert(fields->type == attrValue && fields->length >= sizeof(first));
            memcpy(fields->value, object == 41 || sim.repeatedDER ? first : second, sizeof(first));
            fields->length = sizeof(first);
        }
    } else {
        assert(count == 3 && object == sim.signingKey && sim.loggedIn);
        assert(fields[0].type == attrKeyType && fields[1].type == attrPrivate && fields[2].type == attrSign);
        *(Word *)fields[0].value = sim.nonRSA ? 3 : 0;
        *(Byte *)fields[1].value = 1;
        *(Byte *)fields[2].value = !sim.cannotSign;
    }
    return 0;
}

static Word findStart(Word session, Attribute *fields, Word count) {
    assert(session == 13 && fields->type == attrClass);
    sim.next = 0;
    if (*(Word *)fields->value == certificateClass) {
        assert(count == 4 && !sim.loggedIn && fields[1].type == attrCertType && !*(Word *)fields[1].value);
        assert(fields[2].type == attrToken && *(Byte *)fields[2].value);
        assert(fields[3].type == attrPrivate && !*(Byte *)fields[3].value);
        sim.objects = 2;
    } else {
        assert(count == 3 && sim.loggedIn && *(Word *)fields->value == privateClass);
        assert(fields[1].type == attrToken && *(Byte *)fields[1].value);
        assert(fields[2].type == attrID && fields[2].length == 2);
        const Byte *id = fields[2].value;
        assert(id[0] == 0 && (id[1] == 1 || id[1] == 2));
        sim.signingKey = id[1] == 1 ? 51 : 52;
        sim.objects = sim.missingKey ? 0 : sim.ambiguous ? 2 : 1;
    }
    return 0;
}

static Word find(Word session, Word *object, Word size, Word *count) {
    assert(session == 13 && size == 1);
    *count = sim.next < sim.objects;
    if (*count) *object = (sim.loggedIn ? sim.signingKey : 41) + sim.next++;
    return 0;
}
static Word findDone(Word session) { assert(session == 13); sim.found++; return 0; }
static Word signStart(Word session, Mechanism *mechanism, Word key) {
    assert(session == 13 && mechanism->mechanism == 1 && !mechanism->parameter && !mechanism->length);
    assert(key == sim.signingKey && sim.loggedIn);
    return 0;
}
static Word signData(Word session, Byte *info, Word size, Byte *output, Word *length) {
    assert(session == 13 && info && size == 51 && output && *length == 512);
    assert(sim.loggedIn && ++sim.signatures == 1);
    memset(output, (int)sim.signingKey, 256);
    *length = 256;
    return sim.signError;
}
static void emit(void *context, const Byte *der, size_t count) {
    assert(!context && count == 3 && !memcmp(der, sim.emitted ? second : first, 3));
    sim.emitted++;
}

static Functions api = {
    .version = {2, 40}, .C_Initialize = initialize, .C_Finalize = finish, .C_GetSlotList = slots,
    .C_GetSlotInfo = slotInfo, .C_GetTokenInfo = tokenInfo, .C_GetMechanismInfo = mechanismInfo,
    .C_OpenSession = openSession, .C_CloseSession = closeSession, .C_GetSessionInfo = sessionInfo,
    .C_Login = login, .C_Logout = logout, .C_GetAttributeValue = attr, .C_FindObjectsInit = findStart,
    .C_FindObjects = find, .C_FindObjectsFinal = findDone, .C_SignInit = signStart, .C_Sign = signData
};

static void reset(void) {
    memset(&sim, 0, sizeof(sim));
    sim.reader = sim.name = READER;
    sim.client = SAC_ETOKEN;
    sim.maxPIN = 20;
    sim.slotFlags = 5;
    sim.flags = 0x40c;
}
static void cryptoMate(void) {
    reset();
    sim.reader = sim.name = ACS_READER;
    sim.client = SAC_CRYPTOMATE64;
    sim.acs = true;
    sim.maxPIN = 8;
}
static void expectBound(sac_binding *binding, const Byte *der, int result, unsigned logins, unsigned signatures) {
    Byte pin[6] = {0}, info[51] = {0}, signature[512] = {0};
    size_t length = sizeof(signature);
    Operation op = {.client = sim.client, .reader = sim.reader, .binding = binding,
                    .der = der, .derLength = 3, .pin = pin, .pinLength = sizeof(pin),
                    .info = info, .infoLength = sizeof(info), .signature = signature, .signatureLength = &length};
    if (!der) op.emit = emit;
    assert(transact(&api, &op) == result);
    assert(sim.logins == logins && sim.signatures == signatures);
    assert(sim.logouts == (logins && !sim.loginError));
    assert(sim.closed == sim.opened && sim.finished == !sim.initError);
    if (result == SAC_OK && der) {
        assert(length == 256 && signature[0] == (der == second ? 52 : 51));
        assert(sim.found == 2);
    }
}

static void expect(const Byte *der, int result, unsigned logins, unsigned signatures) {
    sac_binding binding = {0};
    if (der) binding.serial[0] = 'A';
    expectBound(&binding, der, result, logins, signatures);
}

static void checkContinuity(void (*setup)(void)) {
    sac_binding binding = {0};
    setup(); expectBound(&binding, first, SAC_CHANGED, 0, 0);
    setup(); sim.swapped = true; expectBound(&binding, NULL, SAC_CHANGED, 0, 0);
    setup(); sim.finalError = 0x30; expectBound(&binding, NULL, SAC_FAILED, 0, 0);
    assert(!binding.serial[0]);
    setup(); expectBound(&binding, NULL, SAC_OK, 0, 0);
    assert(binding.serial[0] == 'A');
    setup(); expectBound(&binding, NULL, SAC_OK, 0, 0);
    // Same reader, token profile and exact DER across C_Finalize/C_Initialize.
    // A replacement must neither overwrite the binding nor receive a PIN.
    setup(); sim.replacement = true; expectBound(&binding, NULL, SAC_CHANGED, 0, 0);
    assert(!sim.emitted && binding.serial[0] == 'A');
    setup(); sim.replacement = true; expectBound(&binding, first, SAC_CHANGED, 0, 0);
    setup(); expectBound(&binding, first, SAC_OK, 1, 1);
    c_sac_clear_binding(&binding);
    for (size_t i = 0; i < sizeof(binding.serial); ++i) assert(!binding.serial[i]);
    setup(); expectBound(&binding, first, SAC_CHANGED, 0, 0);
}

int main(void) {
    checkContinuity(reset);
    checkContinuity(cryptoMate);
    reset(); expect(NULL, SAC_OK, 0, 0); assert(sim.emitted == 2 && sim.found == 1);
    reset(); expect(first, SAC_OK, 1, 1);
    reset(); sim.name = BASE; expect(second, SAC_OK, 1, 1);
    reset(); sim.name = BASE; sim.secondReader = true; expect(first, SAC_CHANGED, 0, 0);
    reset(); sim.name = BASE " 01 00"; expect(first, SAC_CHANGED, 0, 0);
    reset(); sim.secondSlot = true; expect(first, SAC_CHANGED, 0, 0);
    reset(); sim.slotFlags = 1; expect(first, SAC_CHANGED, 0, 0);
    reset(); sim.wrongModel = true; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.repeatedDER = true; expect(first, SAC_CHANGED, 0, 0);
    reset(); sim.repeatedID = true; expect(first, SAC_CHANGED, 0, 0);
    reset(); sim.swapped = true; expect(first, SAC_CHANGED, 0, 0);
    reset(); expect((Byte[]){0x30, 1, 3}, SAC_CHANGED, 0, 0);
    reset(); sim.initError = 0x191; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.loggedIn = true; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.flags |= 0x100; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.flags |= 0x20000; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.flags |= 0x40000; expect(first, SAC_PIN_BLOCKED, 0, 0);
    reset(); sim.flags |= 0x80000; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.flags |= 0x1000000; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.loginError = 0x100; expect(first, SAC_UNAVAILABLE, 1, 0);
    reset(); sim.loginError = 0xa0; expect(first, SAC_PIN_REJECTED, 1, 0);
    reset(); sim.loginError = 0xa4; expect(first, SAC_PIN_BLOCKED, 1, 0);
    reset(); sim.loginError = 0x30; expect(first, SAC_PIN_UNKNOWN, 1, 0);
    reset(); sim.ambiguous = true; expect(first, SAC_CHANGED, 1, 0);
    reset(); sim.missingKey = true; expect(first, SAC_CHANGED, 1, 0);
    reset(); sim.nonRSA = true; expect(first, SAC_CHANGED, 1, 0);
    reset(); sim.cannotSign = true; expect(first, SAC_CHANGED, 1, 0);
    reset(); sim.signError = 0x30; expect(first, SAC_FAILED, 1, 1);
    reset(); sim.logoutError = 0x30; expect(first, SAC_FAILED, 1, 1);
    reset(); sim.finalError = 0x30; expect(first, SAC_FAILED, 1, 1);

    // Both families share signing mechanics, never their hardware or module selection.
    cryptoMate(); expect(NULL, SAC_OK, 0, 0); assert(sim.emitted == 2);
    cryptoMate(); expect(second, SAC_OK, 1, 1);
    cryptoMate(); sim.name = sim.reader = ACS_BASE; expect(first, SAC_OK, 1, 1);
    cryptoMate(); sim.name = ACS_BASE; expect(second, SAC_OK, 1, 1);
    cryptoMate(); sim.name = ACS_BASE; sim.secondReader = true; expect(first, SAC_CHANGED, 0, 0);
    cryptoMate(); sim.name = sim.reader = "ACS CryptoMate EVO"; expect(first, SAC_CHANGED, 0, 0);
    cryptoMate(); sim.name = sim.reader = "ACS CryptoMate64 extra"; expect(first, SAC_CHANGED, 0, 0);
    cryptoMate(); sim.name = ACS_BASE " 01 00"; expect(first, SAC_CHANGED, 0, 0);
    cryptoMate(); sim.wrongSlot = true; expect(first, SAC_CHANGED, 0, 0);
    cryptoMate(); sim.wrongMaker = true; expect(first, SAC_UNAVAILABLE, 0, 0);
    cryptoMate(); sim.wrongModel = true; expect(first, SAC_UNAVAILABLE, 0, 0);
    cryptoMate(); sim.blankSerial = true; expect(first, SAC_UNAVAILABLE, 0, 0);
    cryptoMate(); sim.swapped = true; expect(first, SAC_CHANGED, 0, 0);
    cryptoMate(); sim.client = SAC_ETOKEN; expect(first, SAC_UNAVAILABLE, 0, 0);
    reset(); sim.client = SAC_CRYPTOMATE64; expect(first, SAC_CHANGED, 0, 0);
    cryptoMate(); sim.flags |= 0x20000; expect(first, SAC_UNAVAILABLE, 0, 0);
    cryptoMate(); sim.maxPIN = 5; expect(first, SAC_PIN_REJECTED, 0, 0);
    cryptoMate(); sim.loginError = 0x30; expect(first, SAC_PIN_UNKNOWN, 1, 0);
    cryptoMate(); sim.ambiguous = true; expect(first, SAC_CHANGED, 1, 0);
    cryptoMate(); sim.repeatedDER = true; expect(first, SAC_CHANGED, 0, 0);
#if defined(__APPLE__)
    const char *path = "/usr/local/lib/libacos5pkcs11.dylib";
    assert(!clientPath(SAC_CRYPTOMATE64, "/usr/local/lib/libacos5pkcs11.dylib.other"));
#else
    const char *path = "/lib/libacospkcs11.so";
    assert(clientPath(SAC_CRYPTOMATE64, "/usr/lib/libacospkcs11.so.2.1"));
    assert(!clientPath(SAC_CRYPTOMATE64, "/lib/libacospkcs11.so.other"));
    assert(!clientPath(SAC_CRYPTOMATE64, "/lib/libacospkcs11.so.other/libacospkcs11.so"));
    assert(clientPath(SAC_ETOKEN, "/usr/lib64/libeToken.so.10.7.77"));
#endif
    assert(clientPath(SAC_CRYPTOMATE64, path));
    assert(!clientPath(SAC_ETOKEN, path));
    assert(!clientPath(SAC_CRYPTOMATE64, "/usr/lib64/libeToken.so"));
    assert(!clientPath(SAC_CRYPTOMATE64, "/tmp/libacospkcs11.so"));
    return 0;
}
