#ifndef ESEMNBUN_CEI_CRYPTO_H
#define ESEMNBUN_CEI_CRYPTO_H
#include <stddef.h>
#include <stdint.h>

/* Cryptographic primitives only. APDUs, PACE protocol, KDF, SM and card policy live in Swift. */
typedef struct esb_cei_ec esb_cei_ec;
esb_cei_ec *esb_cei_ec_new(unsigned parameter_id);
void esb_cei_ec_free(esb_cei_ec *context);
int esb_cei_ec_public(esb_cei_ec *context, uint8_t *output, size_t *length);
int esb_cei_ec_map(esb_cei_ec *context, const uint8_t *nonce, size_t nonce_length,
                   const uint8_t *peer, size_t peer_length);
int esb_cei_ec_shared(esb_cei_ec *context, const uint8_t *peer, size_t peer_length,
                      uint8_t *output, size_t *length);
int esb_cei_aes(const uint8_t *key, size_t key_length, const uint8_t *iv,
                const uint8_t *input, size_t length, uint8_t *output, int encrypt);
int esb_cei_cmac(const uint8_t *key, size_t key_length, const uint8_t *input,
                 size_t length, uint8_t output[16]);
int esb_cei_hash(const uint8_t *input, size_t length, unsigned bits, uint8_t *output);
int esb_cei_equal(const uint8_t *left, const uint8_t *right, size_t length);
int esb_cei_verify_p384(const uint8_t *certificate, size_t certificate_length,
                       const uint8_t digest[48], const uint8_t *signature, size_t signature_length);
int esb_cei_p384_certificate(const uint8_t *certificate, size_t certificate_length);
int esb_cei_verify_lds_ec(const uint8_t *certificate, size_t certificate_length, const uint8_t *digest,
                          size_t digest_length, const uint8_t *signature, size_t signature_length);

#ifdef __linux__
int esb_hub_client_trusted(const uint8_t *leaf, size_t leaf_size, const uint8_t *issuer, size_t issuer_size,
                           const uint8_t *root, size_t root_size);
#endif

/* The request, host and TLS policy are fixed. A test may supply an already connected socket.
   Ownership transfers to this function. Pass -1 to connect to HUB. */
typedef int (*esb_hub_trust)(void *context, const uint8_t *der, size_t length, int last);
typedef size_t (*esb_hub_sign)(void *context, const uint8_t *digest, size_t length, uint8_t *signature);
size_t esb_hub_login(const uint8_t *leaf, size_t leaf_size, const uint8_t *issuer, size_t issuer_size,
                     void *context, esb_hub_trust trust, esb_hub_sign sign, uint8_t *headers, size_t capacity, int fd,
                     const uint8_t *test_ca, size_t test_ca_size);
#endif
