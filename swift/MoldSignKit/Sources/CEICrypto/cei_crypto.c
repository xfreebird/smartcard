#include "cei_crypto.h"
#include <limits.h>
#include <string.h>
#if defined(ESB_CEI_APPLE_FRAMEWORK)
#include <OpenSSL/ec.h>
#include <OpenSSL/evp.h>
#include <OpenSSL/core_names.h>
#include <OpenSSL/crypto.h>
#include <OpenSSL/obj_mac.h>
#include <OpenSSL/params.h>
#include <OpenSSL/x509.h>
#else
#include <openssl/ec.h>
#include <openssl/evp.h>
#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/obj_mac.h>
#include <openssl/params.h>
#include <openssl/x509.h>
#endif

struct esb_cei_ec {
    EC_GROUP *group;
    BIGNUM *secret;
    int mapped;
    int consumed;
};

static int fresh_secret(esb_cei_ec *c) {
    const BIGNUM *order = EC_GROUP_get0_order(c->group);
    if (!order) return 0;
    do { if (BN_priv_rand_range(c->secret, order) != 1) return 0; } while (BN_is_zero(c->secret));
    BN_set_flags(c->secret, BN_FLG_CONSTTIME);
    return 1;
}

esb_cei_ec *esb_cei_ec_new(unsigned parameter_id) {
    int nid;
    switch (parameter_id) {
        case 12: nid = NID_X9_62_prime256v1; break;
        case 13: nid = NID_brainpoolP256r1; break;
        case 15: nid = NID_secp384r1; break;
        case 16: nid = NID_brainpoolP384r1; break;
        default: return NULL;
    }
    esb_cei_ec *c = OPENSSL_zalloc(sizeof(*c));
    if (!c) return NULL;
    c->group = EC_GROUP_new_by_curve_name(nid);
    c->secret = BN_secure_new();
    if (!c->group || !c->secret || !fresh_secret(c)) { esb_cei_ec_free(c); return NULL; }
    return c;
}

void esb_cei_ec_free(esb_cei_ec *c) {
    if (!c) return;
    EC_GROUP_free(c->group);
    BN_clear_free(c->secret);
    OPENSSL_clear_free(c, sizeof(*c));
}

static size_t coordinate_length(const esb_cei_ec *c) {
    return (size_t)(EC_GROUP_get_degree(c->group) + 7) / 8;
}

static EC_POINT *read_peer(esb_cei_ec *c, const uint8_t *bytes, size_t length, BN_CTX *bn) {
    if (!bytes || length != 1 + 2 * coordinate_length(c) || bytes[0] != 4) return NULL;
    EC_POINT *p = EC_POINT_new(c->group);
    if (!p) return NULL;
    if (EC_POINT_oct2point(c->group, p, bytes, length, bn) != 1 ||
        EC_POINT_is_on_curve(c->group, p, bn) != 1 || EC_POINT_is_at_infinity(c->group, p)) {
        EC_POINT_free(p); return NULL;
    }
    // These named groups have cofactor one. Reject reflection of our current public key.
    EC_POINT *own = EC_POINT_new(c->group);
    int ok = own && EC_POINT_mul(c->group, own, c->secret, NULL, NULL, bn) == 1 &&
             EC_POINT_cmp(c->group, own, p, bn) == 1;
    EC_POINT_free(own);
    if (!ok) { EC_POINT_free(p); return NULL; }
    return p;
}

int esb_cei_ec_public(esb_cei_ec *c, uint8_t *output, size_t *length) {
    if (!c || c->consumed || !output || !length || *length < 1 + 2 * coordinate_length(c)) return 0;
    BN_CTX *bn = BN_CTX_secure_new();
    EC_POINT *p = EC_POINT_new(c->group);
    int ok = bn && p && EC_POINT_mul(c->group, p, c->secret, NULL, NULL, bn) == 1;
    size_t n = ok ? EC_POINT_point2oct(c->group, p, POINT_CONVERSION_UNCOMPRESSED, output, *length, bn) : 0;
    EC_POINT_clear_free(p); BN_CTX_free(bn);
    if (!n) return 0;
    *length = n; return 1;
}

int esb_cei_ec_map(esb_cei_ec *c, const uint8_t *nonce, size_t nonce_length,
                   const uint8_t *peer, size_t peer_length) {
    if (!c || c->mapped || c->consumed || !nonce || !nonce_length || nonce_length > 64) return 0;
    c->consumed = 1; // Any failure consumes this key; never continue a partly mapped context.
    BN_CTX *bn = BN_CTX_secure_new();
    BIGNUM *s = BN_bin2bn(nonce, (int)nonce_length, NULL);
    EC_POINT *y = bn ? read_peer(c, peer, peer_length, bn) : NULL;
    EC_POINT *mapped = EC_POINT_new(c->group), *shared = EC_POINT_new(c->group);
    if (s) BN_set_flags(s, BN_FLG_CONSTTIME);
    int ok = bn && s && !BN_is_zero(s) && y && mapped && shared &&
             EC_POINT_mul(c->group, mapped, s, NULL, NULL, bn) == 1 &&
             EC_POINT_mul(c->group, shared, NULL, y, c->secret, bn) == 1 &&
             EC_POINT_add(c->group, mapped, mapped, shared, bn) == 1 &&
             !EC_POINT_is_at_infinity(c->group, mapped) &&
             EC_GROUP_set_generator(c->group, mapped, EC_GROUP_get0_order(c->group),
                                    EC_GROUP_get0_cofactor(c->group)) == 1 && fresh_secret(c);
    EC_POINT_clear_free(y); EC_POINT_clear_free(mapped); EC_POINT_clear_free(shared); BN_clear_free(s); BN_CTX_free(bn);
    if (!ok) return 0;
    c->mapped = 1; c->consumed = 0; return 1;
}

int esb_cei_ec_shared(esb_cei_ec *c, const uint8_t *peer, size_t peer_length,
                      uint8_t *output, size_t *length) {
    if (!c || !c->mapped || c->consumed || !output || !length || *length < coordinate_length(c)) return 0;
    c->consumed = 1;
    BN_CTX *bn = BN_CTX_secure_new();
    EC_POINT *y = bn ? read_peer(c, peer, peer_length, bn) : NULL;
    EC_POINT *shared = EC_POINT_new(c->group);
    BIGNUM *x = BN_secure_new();
    size_t size = coordinate_length(c);
    int ok = bn && y && shared && x &&
             EC_POINT_mul(c->group, shared, NULL, y, c->secret, bn) == 1 &&
             !EC_POINT_is_at_infinity(c->group, shared) &&
             EC_POINT_get_affine_coordinates(c->group, shared, x, NULL, bn) == 1 &&
             BN_bn2binpad(x, output, (int)size) == (int)size;
    BN_clear(c->secret);
    EC_POINT_clear_free(y); EC_POINT_clear_free(shared); BN_clear_free(x); BN_CTX_free(bn);
    if (!ok) return 0;
    *length = size; return 1;
}

int esb_cei_aes(const uint8_t *key, size_t key_length, const uint8_t *iv,
                const uint8_t *input, size_t length, uint8_t *output, int encrypt) {
    if (!key || !input || !output || !length || length % 16 || length > INT_MAX) return 0;
    const EVP_CIPHER *cipher = NULL;
    if (iv) {
        if (key_length == 16) cipher = EVP_aes_128_cbc();
        if (key_length == 24) cipher = EVP_aes_192_cbc();
        if (key_length == 32) cipher = EVP_aes_256_cbc();
    } else {
        if (length != 16) return 0;
        if (key_length == 16) cipher = EVP_aes_128_ecb();
        if (key_length == 24) cipher = EVP_aes_192_ecb();
        if (key_length == 32) cipher = EVP_aes_256_ecb();
    }
    if (!cipher) return 0;
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int count = 0, tail = 0;
    int ok = ctx && EVP_CipherInit_ex(ctx, cipher, NULL, key, iv, encrypt) == 1 &&
             EVP_CIPHER_CTX_set_padding(ctx, 0) == 1 &&
             EVP_CipherUpdate(ctx, output, &count, input, (int)length) == 1 &&
             EVP_CipherFinal_ex(ctx, output + count, &tail) == 1 && (size_t)(count + tail) == length;
    EVP_CIPHER_CTX_free(ctx); return ok;
}

int esb_cei_cmac(const uint8_t *key, size_t key_length, const uint8_t *input,
                 size_t length, uint8_t output[16]) {
    if (!key || !output || (!input && length)) return 0;
    char *cipher = key_length == 16 ? "AES-128-CBC" : key_length == 24 ? "AES-192-CBC" :
                   key_length == 32 ? "AES-256-CBC" : NULL;
    if (!cipher) return 0;
    EVP_MAC *mac = EVP_MAC_fetch(NULL, "CMAC", NULL);
    EVP_MAC_CTX *ctx = mac ? EVP_MAC_CTX_new(mac) : NULL;
    OSSL_PARAM params[] = { OSSL_PARAM_utf8_string(OSSL_MAC_PARAM_CIPHER, cipher, 0), OSSL_PARAM_END };
    size_t actual = 0;
    int ok = ctx && EVP_MAC_init(ctx, key, key_length, params) == 1 &&
             (!length || EVP_MAC_update(ctx, input, length) == 1) &&
             EVP_MAC_final(ctx, output, &actual, 16) == 1 && actual == 16;
    EVP_MAC_CTX_free(ctx); EVP_MAC_free(mac); return ok;
}

int esb_cei_hash(const uint8_t *input, size_t length, unsigned bits, uint8_t *output) {
    if ((!input && length) || !output) return 0;
    const EVP_MD *md = bits == 160 ? EVP_sha1() : bits == 256 ? EVP_sha256() : bits == 384 ? EVP_sha384() : NULL;
    unsigned actual = 0;
    return md && EVP_Digest(input, length, output, &actual, md, NULL) == 1 && actual == bits / 8;
}

int esb_cei_equal(const uint8_t *left, const uint8_t *right, size_t length) {
    return left && right && CRYPTO_memcmp(left, right, length) == 0;
}

static EVP_PKEY *read_p384_certificate(const uint8_t *certificate, size_t certificate_length) {
    if (!certificate || !certificate_length || certificate_length > 4096) return NULL;
    const unsigned char *cursor = certificate;
    X509 *cert = d2i_X509(NULL, &cursor, (long)certificate_length);
    EVP_PKEY *key = cert ? X509_get_pubkey(cert) : NULL;
    char group[64] = {0}; size_t group_length = 0;
    int ok = cert && cursor == certificate + certificate_length && key && EVP_PKEY_is_a(key, "EC") &&
             EVP_PKEY_get_utf8_string_param(key, OSSL_PKEY_PARAM_GROUP_NAME, group, sizeof(group), &group_length) == 1 &&
             (strcmp(group, "secp384r1") == 0 || strcmp(group, "P-384") == 0);
    EVP_PKEY_CTX *ctx = ok ? EVP_PKEY_CTX_new(key, NULL) : NULL;
    ok = ctx && EVP_PKEY_public_check(ctx) == 1;
    EVP_PKEY_CTX_free(ctx); X509_free(cert);
    if (!ok) { EVP_PKEY_free(key); return NULL; }
    return key;
}

int esb_cei_p384_certificate(const uint8_t *certificate, size_t certificate_length) {
    EVP_PKEY *key = read_p384_certificate(certificate, certificate_length);
    if (!key) return 0;
    EVP_PKEY_free(key); return 1;
}

int esb_cei_verify_p384(const uint8_t *certificate, size_t certificate_length,
                       const uint8_t digest[48], const uint8_t *signature, size_t signature_length) {
    if (!digest || !signature || !signature_length || signature_length > 104) return 0;
    EVP_PKEY *key = read_p384_certificate(certificate, certificate_length);
    EVP_PKEY_CTX *ctx = key ? EVP_PKEY_CTX_new(key, NULL) : NULL;
    int ok = ctx && EVP_PKEY_verify_init(ctx) == 1 && EVP_PKEY_CTX_set_signature_md(ctx, EVP_sha384()) == 1 &&
         EVP_PKEY_verify(ctx, signature, signature_length, digest, 48) == 1;
    EVP_PKEY_CTX_free(ctx); EVP_PKEY_free(key); return ok;
}

// A document signer in EF.SOD has its own certificate and digest algorithm.
int esb_cei_verify_lds_ec(const uint8_t *certificate, size_t certificate_length, const uint8_t *digest,
                          size_t digest_length, const uint8_t *signature, size_t signature_length) {
    if (!certificate || !certificate_length || certificate_length > 16384 || !digest ||
        (digest_length != 32 && digest_length != 48) || !signature || !signature_length || signature_length > 144)
        return 0;
    const uint8_t *cursor = certificate;
    X509 *cert = d2i_X509(NULL, &cursor, (long)certificate_length);
    EVP_PKEY *key = cert ? X509_get_pubkey(cert) : NULL;
    EVP_PKEY_CTX *ctx = key && EVP_PKEY_is_a(key, "EC") ? EVP_PKEY_CTX_new(key, NULL) : NULL;
    int ok = ctx && cursor == certificate + certificate_length && EVP_PKEY_public_check(ctx) == 1 &&
        EVP_PKEY_verify_init(ctx) == 1 &&
        EVP_PKEY_CTX_set_signature_md(ctx, digest_length == 32 ? EVP_sha256() : EVP_sha384()) == 1 &&
        EVP_PKEY_verify(ctx, signature, signature_length, digest, digest_length) == 1;
    EVP_PKEY_CTX_free(ctx);
    EVP_PKEY_free(key);
    X509_free(cert);
    return ok;
}
