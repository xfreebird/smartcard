#ifndef CPCSC_H
#define CPCSC_H

// Portable C shims for MoldSignKit. Only fixed-width types cross into Swift; the real platform
// headers (PCSC.framework / pcsc-lite, CommonCrypto / OpenSSL) are included by cpcsc.c alone,
// so DWORD/handle widths always match the platform ABI (macOS: 32-bit DWORD; Linux x64: 64-bit).

#include <stdint.h>
#include <stddef.h>
#include "sac_client.h"

#ifdef __linux__
#include <zlib.h>
// rgba must hold side * side * 4 bytes, png must hold *png_length bytes.
int c_stamp_bitmap(const uint8_t *input, size_t count, int side, uint8_t *rgba,
                   int *width, int *height, uint8_t *png, size_t *png_length);
#endif

// ---- PC/SC (macOS PCSC.framework, Linux pcsc-lite; not available on iOS) ----
// ctx/card are opaque 64-bit slots owned by Swift (pass a pointer to an Int64).
extern int32_t c_scard_establish(uint32_t scope, void *ctx_out);
extern int32_t c_scard_list_readers(void *ctx, char *readers, uint32_t *len);
extern int32_t c_scard_connect(void *ctx, const char *reader, uint32_t share, uint32_t proto, void *card_out, uint32_t *active_proto);
extern int32_t c_scard_reconnect(void *card, uint32_t share, uint32_t proto, uint32_t disposition, uint32_t *active_proto);
extern int32_t c_scard_disconnect(void *card, uint32_t disposition);
/* One program at a time talks to the card between these two (SCardBeginTransaction / SCardEndTransaction). */
extern int32_t c_scard_begin_transaction(void *card);
extern int32_t c_scard_end_transaction(void *card, uint32_t disposition);
extern int32_t c_scard_release(void *ctx);
extern int32_t c_scard_transmit(void *card, uint32_t active_proto, const uint8_t *send, uint32_t send_len, uint8_t *recv, uint32_t *recv_len);
/// Non-blocking reader state (SCardGetStatusChange, timeout 0). *state_out gets SCARD_STATE_* bits
/// (0x10 EMPTY, 0x20 PRESENT, 0x200 MUTE…). Returns the PC/SC status code.
extern int32_t c_scard_reader_state(void *ctx, const char *reader, uint32_t *state_out);
/// ATR of the card in `reader` without connecting (SCardGetStatusChange, timeout 0). On entry *atr_len is the
/// capacity of `atr`; on return the ATR length, 0 when no card is present. Returns the PC/SC status code.
extern int32_t c_scard_reader_atr(void *ctx, const char *reader, uint8_t *atr, uint32_t *atr_len);
/// 1 when the PC/SC stack is usable on this platform build.
extern int32_t c_scard_available(void);

// ICAO 9303 BAC and the ePass2003 challenge response. Fixed zero IV, input already padded to a multiple of 8. Returns zero on success.
extern int32_t c_bac_tdea_cbc(int32_t encrypt, const uint8_t *key, size_t key_len,
                              const uint8_t *input, size_t length, uint8_t *output);

// Fails before EXTERNAL AUTHENTICATE if either legacy primitive is unavailable.
extern int32_t c_epass_answer(const uint8_t *pin, size_t pin_len, const uint8_t challenge[8], uint8_t out[8]);
extern int32_t c_epass_pin_hash(const uint8_t *pin, size_t pin_len, uint8_t out[24]);

// ePass2003 AES-128 CBC with no padding. Caller supplies exactly length bytes of output.
extern int32_t c_epass_aes_cbc(int32_t encrypt, const uint8_t *key, size_t key_len,
                               const uint8_t *iv, const uint8_t *input, size_t length, uint8_t *output);

// ---- AES-256 (CommonCrypto on Apple, OpenSSL libcrypto on Linux or with MOLDSIGN_OPENSSL) ----
extern int32_t c_aes256_ecb_encrypt(const uint8_t *key, uint32_t key_len, const uint8_t *in, uint8_t *out);
extern int32_t c_aes256_cbc_encrypt(const uint8_t *key, uint32_t key_len, const uint8_t *iv, const uint8_t *in, uint32_t in_len, uint8_t *out, uint32_t *out_len);
extern int32_t c_aes256_cbc_decrypt(const uint8_t *key, uint32_t key_len, const uint8_t *iv, const uint8_t *in, uint32_t in_len, uint8_t *out, uint32_t *out_len);
// Checked block primitive permits deterministic failure-path tests without changing live backends.
typedef int32_t (*c_aes_block_encryptor)(const uint8_t *, uint32_t, const uint8_t *, uint8_t *);
extern int32_t c_aes256_cmac_with_block(const uint8_t *key, uint32_t key_len, const uint8_t *msg,
                                      uint32_t msg_len, uint8_t *out, c_aes_block_encryptor encrypt);
// AES-256 CMAC (RFC 4493). Returns zero on success; failure never yields a usable tag.
extern int32_t c_aes256_cmac(const uint8_t *key, uint32_t key_len, const uint8_t *msg, uint32_t msg_len, uint8_t *out);

// ---- OpenSSL-only helpers (Linux, or macOS built with MOLDSIGN_OPENSSL for testing) ----
extern void c_sha256(const uint8_t *data, size_t len, uint8_t out[32]);
extern void c_sha1(const uint8_t *data, size_t len, uint8_t out[20]);
/// RSA PKCS#1 v1.5 over a digest (20 bytes = SHA-1, 32 = SHA-256) with the public key of an X.509 certificate (DER). 1 = valid.
extern int32_t c_rsa_verify_digest(const uint8_t *cert_der, size_t cert_len,
                                   const uint8_t *digest, size_t digest_len, const uint8_t *sig, size_t sig_len);
/// TLS server context from a PKCS#12 identity (loads OpenSSL's legacy provider if needed). NULL on failure.
extern void *c_tls_server_new(const uint8_t *p12, size_t p12_len, const char *password);
extern void c_tls_server_free(void *server_ctx);
/// Wraps an accepted socket; NULL when the handshake fails.
extern void *c_tls_accept(void *server_ctx, int fd);
extern int32_t c_tls_read(void *session, uint8_t *buf, int32_t len);
extern int32_t c_tls_write(void *session, const uint8_t *buf, int32_t len);
extern void c_tls_close(void *session);
/// 1 when the OpenSSL helpers above are compiled in.
extern int32_t c_openssl_available(void);

// Phone signer link (spec/phone-signer.md §3), OpenSSL builds only (defined nowhere else); 0 = success. Private keys are 32-byte
// scalars, public keys 33-byte compressed points, the shared secret is the raw 32-byte x coordinate.
extern int32_t c_p256_generate(uint8_t private_out[32], uint8_t public_out[33]);
extern int32_t c_p256_public(const uint8_t private_key[32], uint8_t public_out[33]);
extern int32_t c_p256_valid_point(const uint8_t peer_public[33]);
extern int32_t c_p256_agree(const uint8_t private_key[32], const uint8_t peer_public[33], uint8_t shared_out[32]);
extern int32_t c_hkdf_sha256(const uint8_t *ikm, size_t ikm_len, const uint8_t *salt, size_t salt_len,
                             const uint8_t *info, size_t info_len, uint8_t *out, size_t out_len);
extern int32_t c_hmac_sha256(const uint8_t *key, size_t key_len, const uint8_t *data, size_t len, uint8_t out[32]);
/// `out` receives ciphertext ‖ 16-byte tag (`plain_len + 16` bytes).
extern int32_t c_aes256_gcm_seal(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad, size_t aad_len,
                                 const uint8_t *plain, size_t plain_len, uint8_t *out);
/// `sealed` is ciphertext ‖ tag; `out` receives `sealed_len - 16` bytes. Non-zero when it does not authenticate.
extern int32_t c_aes256_gcm_open(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad, size_t aad_len,
                                 const uint8_t *sealed, size_t sealed_len, uint8_t *out);
extern int32_t c_random_bytes(uint8_t *out, size_t len);


// MoldSign-compatible password file primitives; callers own all buffers.
int32_t c_file_password_key(const uint8_t *password, size_t password_len,
                           const uint8_t salt[16], uint8_t *key, size_t key_len);
int32_t c_file_aes_cbc(int32_t encrypt, const uint8_t *key, size_t key_len,
                     const uint8_t iv[16], const uint8_t *input, size_t input_len,
                     uint8_t *output, size_t *output_len);

int32_t c_file_rsa_wrap(const uint8_t *certificate, size_t certificate_len,
                        const uint8_t *input, size_t input_len, uint8_t *output, size_t *output_len);
int32_t c_file_local_volume(int32_t fd);

int32_t c_file_legacy_decrypt(int32_t algorithm, const uint8_t *password, size_t plen,
    const uint8_t *salt, size_t slen, uint32_t iterations, const uint8_t *input, size_t ilen, uint8_t *output, size_t *olen);

#if defined(__APPLE__) && !defined(MOLDSIGN_OPENSSL)
// A SecIdentityRef (owned by the caller) for a SecCertificateRef and its SecKeyRef, in memory; NULL on failure.
void *c_identity_create(void *certificate, void *private_key);
#endif

#endif // CPCSC_H
