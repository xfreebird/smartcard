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
    bool acs, mpass, wrongMaker, wrongSlot, blankSerial;
    Word maxPIN;
    Word slotFlags, flags, getTokenCount, objects, next;
    Word initError, loginError, logoutError, signError, finalError, signingKey;
    bool loggedIn, secondReader, secondSlot, swapped, replacement, wrongModel;
    bool repeatedDER, repeatedID, changedID, missingKey, ambiguous, nonRSA, cannotSign;
    bool alwaysAuthenticate, wrongModulus, wrongExponent, countLowOnRecheck;
    unsigned finished, opened, closed, found, emitted, logins, logouts, signatures;
    unsigned approvals, revokeAt, signStarts;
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
    const char *vendor = sim.mpass && !sim.wrongMaker ? "Gemalto" :
        sim.acs && !sim.wrongMaker ? "Advanced Card Systems Ltd." : "SafeNet, Inc.";
    const char *model = sim.wrongModel ? "Other!" : sim.mpass ? "ID Prime MD" : sim.acs ? "ACOS5-64" : "eToken";
    memcpy(token->manufacturer, vendor, strlen(vendor));
    memcpy(token->model, model, strlen(model));
    // A custom token label cannot substitute for any of the three vendor/model fields.
    memcpy(token->label, ACS_BASE, sizeof(ACS_BASE)-1);
    if (!sim.blankSerial) token->serial[0] = sim.replacement || (sim.swapped && sim.getTokenCount) ? 'B' : 'A';
    token->flags = sim.flags | (sim.countLowOnRecheck && sim.getTokenCount ? userPINCountLow : 0);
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
            Byte id[] = {0, (Byte)(object == 41 && sim.changedID ? 9 : object == 41 || sim.repeatedID ? 1 : 2)};
            assert(fields->length >= sizeof(id));
            memcpy(fields->value, id, sizeof(id));
            fields->length = sizeof(id);
        } else {
            assert(fields->type == attrValue && fields->length >= sizeof(first));
            memcpy(fields->value, object == 41 || sim.repeatedDER ? first : second, sizeof(first));
            fields->length = sizeof(first);
        }
    } else if (fields[0].type == attrAlwaysAuthenticate) {
        assert(sim.mpass && count == 3 && object == sim.signingKey && sim.loggedIn);
        assert(fields[1].type == attrModulus && fields[2].type == attrExponent);
        assert(fields[1].length >= 256 && fields[2].length >= 3);
        *(Byte *)fields[0].value = sim.alwaysAuthenticate;
        memset(fields[1].value, sim.wrongModulus ? 0x56 : 0x55, 256);
        memcpy(fields[2].value, sim.wrongExponent ? (Byte[]){1, 0, 3} : (Byte[]){1, 0, 1}, 3);
        fields[1].length = 256;
        fields[2].length = 3;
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
    sim.signStarts++;
    return 0;
}
static Word signData(Word session, Byte *info, Word size, Byte *output, Word *length) {
    assert(session == 13 && info && size == (sim.mpass ? 35 : 51) && output && *length == 512);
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

static void mpass(void) {
    reset();
    sim.mpass = true;
    sim.client = SAC_IDPRIME_MPASS;
    sim.maxPIN = 16;
}

static int32_t authorized(void *context) {
    assert(context == &sim);
    sim.approvals++;
    return !sim.revokeAt || sim.approvals < sim.revokeAt;
}

static void expectMPass(int result, unsigned logins, unsigned signatures, unsigned signStarts) {
    sac_mpass_binding selected = {0};
    selected.token.serial[0] = 'A';
    selected.key_id_length = 2;
    selected.key_id[1] = 1;
    Byte pin[6] = {0}, info[35] = {0}, signature[512] = {0}, modulus[256];
    memset(modulus, 0x55, sizeof(modulus));
    const Byte exponent[] = {1, 0, 1};
    size_t length = sizeof(signature);
    Operation op = {.client = SAC_IDPRIME_MPASS, .reader = sim.reader, .binding = &selected.token,
                    .expected = &selected, .der = first, .derLength = sizeof(first),
                    .pin = pin, .pinLength = sizeof(pin), .info = info, .infoLength = sizeof(info),
                    .signature = signature, .signatureLength = &length, .modulus = modulus,
                    .modulusLength = sizeof(modulus), .exponent = exponent, .exponentLength = sizeof(exponent),
                    .authorizationContext = &sim, .authorized = authorized};
    assert(operationOutcome(&op, transact(&api, &op)) == result);
    assert(sim.logins == logins && sim.signatures == signatures && sim.signStarts == signStarts);
    assert(sim.logouts == (logins && !sim.loginError));
    assert(sim.closed == sim.opened && sim.finished == !sim.initError);
    if (!result) assert(length == sizeof(modulus));
}

static void checkMPass(void) {
    // Public binding is exact DER + CKA_ID and never authenticates or signs. No loader is called.
    sac_mpass_binding binding = {0};
    mpass();
    Operation capture = {.client = SAC_IDPRIME_MPASS, .reader = sim.reader, .binding = &binding.token,
                         .capture = &binding, .der = first, .derLength = sizeof(first)};
    assert(transact(&api, &capture) == SAC_OK);
    assert(binding.token.serial[0] == 'A' && binding.key_id_length == 2 && binding.key_id[1] == 1);
    assert(!sim.logins && !sim.signatures && sim.closed == 1 && sim.finished == 1);
    c_sac_clear_mpass_binding(&binding);
    for (size_t i = 0; i < sizeof(binding); i++) assert(!((Byte *)&binding)[i]);
    for (bool recheck = false;; recheck = true) {
        mpass();
        if (recheck) sim.countLowOnRecheck = true; else sim.flags |= userPINCountLow;
        assert(transact(&api, &capture) == SAC_PIN_COUNT_LOW);
        assert(sim.getTokenCount == (recheck ? 2 : 1));
        assert(!sim.logins && !sim.signatures && !binding.key_id_length && !binding.token.serial[0]);
        assert(sim.closed == sim.opened && sim.finished == 1);
        if (recheck) break;
    }

    mpass(); expectMPass(SAC_OK, 1, 1, 1);
    mpass(); sim.wrongMaker = true; expectMPass(SAC_UNAVAILABLE, 0, 0, 0);
    mpass(); sim.wrongModel = true; expectMPass(SAC_UNAVAILABLE, 0, 0, 0);
    mpass(); sim.replacement = true; expectMPass(SAC_CHANGED, 0, 0, 0);
    mpass(); sim.swapped = true; expectMPass(SAC_CHANGED, 0, 0, 0);
    mpass(); sim.repeatedDER = true; expectMPass(SAC_CHANGED, 0, 0, 0);
    mpass(); sim.repeatedID = true; expectMPass(SAC_CHANGED, 0, 0, 0);
    mpass(); sim.changedID = true; expectMPass(SAC_CHANGED, 0, 0, 0);
    mpass(); sim.loggedIn = true; expectMPass(SAC_UNAVAILABLE, 0, 0, 0);
    mpass(); sim.flags |= userPINCountLow; expectMPass(SAC_PIN_COUNT_LOW, 0, 0, 0);
    assert(sim.getTokenCount == 1);
    mpass(); sim.countLowOnRecheck = true; expectMPass(SAC_PIN_COUNT_LOW, 0, 0, 0);
    assert(sim.getTokenCount == 2);
    Operation afterPIN = {.client = SAC_IDPRIME_MPASS, .pinDispatched = true};
    assert(operationOutcome(&afterPIN, SAC_PIN_COUNT_LOW) == SAC_PIN_UNKNOWN);
    mpass(); sim.flags |= finalTry; expectMPass(SAC_UNAVAILABLE, 0, 0, 0);
    mpass(); sim.loginError = wrongPIN; expectMPass(SAC_PIN_REJECTED, 1, 0, 0);
    mpass(); sim.loginError = blockedPIN; expectMPass(SAC_PIN_BLOCKED, 1, 0, 0);
    mpass(); sim.loginError = 0x30; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.alwaysAuthenticate = true; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.wrongModulus = true; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.wrongExponent = true; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.ambiguous = true; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.missingKey = true; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.nonRSA = true; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.cannotSign = true; expectMPass(SAC_PIN_UNKNOWN, 1, 0, 0);
    mpass(); sim.signError = 0x30; expectMPass(SAC_PIN_UNKNOWN, 1, 1, 1);
    mpass(); sim.logoutError = 0x30; expectMPass(SAC_PIN_UNKNOWN, 1, 1, 1);
    mpass(); sim.finalError = 0x30; expectMPass(SAC_PIN_UNKNOWN, 1, 1, 1);
    // Revoke before login, after login, before SignInit, and before the one C_Sign.
    for (unsigned step = 1; step <= 4; step++) {
        mpass(); sim.revokeAt = step;
        expectMPass(SAC_CANCELLED, step > 1, 0, step > 3);
    }
    // Legacy generic APIs cannot select this route, and invalid DigestInfo never enters run().
    Byte pin[6] = {1, 2, 3, 4, 5, 6}, signature[512], wrongInfo[51] = {0}, modulus[256] = {0};
    const Byte exponent[] = {1, 0, 1};
    size_t length = sizeof(signature);
    binding.token.serial[0] = 'A'; binding.key_id_length = 2; binding.key_id[1] = 1;
    assert(c_sac_certificates(SAC_IDPRIME_MPASS, READER, &binding.token, NULL, emit) == SAC_UNAVAILABLE);
    assert(c_sac_sign(SAC_IDPRIME_MPASS, READER, &binding.token, first, sizeof(first), pin, sizeof(pin),
                     wrongInfo, sizeof(wrongInfo), signature, &length) == SAC_UNAVAILABLE);
    assert(c_sac_idprime_mpass_sign(READER, &binding, first, sizeof(first), modulus, sizeof(modulus),
        exponent, sizeof(exponent), pin, sizeof(pin), wrongInfo, sizeof(wrongInfo), signature, &length,
        &sim, authorized) == SAC_FAILED);
    for (size_t i = 0; i < sizeof(pin); i++) assert(!pin[i]);
}

int main(void) {
    checkMPass();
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
    reset(); sim.flags |= userPINCountLow; expect(first, SAC_OK, 1, 1);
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
    cryptoMate(); sim.flags |= userPINCountLow; expect(first, SAC_OK, 1, 1);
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
    assert(clientPath(SAC_ETOKEN, "/usr/lib64/libeToken.so.10.9.6885"));
    assert(!clientPath(SAC_ETOKEN, "/tmp/libeToken.so"));
    assert(!clientPath(SAC_ETOKEN, "/usr/lib64/libeTPkcs11.so") && "The alias must resolve to an approved basename");
    assert(!clientPath(SAC_ETOKEN, "/usr/lib64/libeToken.so.other"));
#endif
    assert(clientPath(SAC_CRYPTOMATE64, path));
    assert(!clientPath(SAC_ETOKEN, path));
    assert(!clientPath(SAC_CRYPTOMATE64, "/usr/lib64/libeToken.so"));
    assert(!clientPath(SAC_CRYPTOMATE64, "/tmp/libacospkcs11.so"));
    return 0;
}
