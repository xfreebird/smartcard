#include "cpcsc.h"
#if !defined(__APPLE__) || defined(MOLDSIGN_OPENSSL)
#include <openssl/evp.h>
#else
#include <CommonCrypto/CommonCryptor.h>
#endif

// ICAO Doc 9303-11 BAC and ePass2003, whose protected messages can exceed one short APDU. The final block on decrypt
// is checked and unpadded by the caller only after authenticating the message.
int32_t c_bac_tdea_cbc(int32_t encrypt, const uint8_t *key, size_t key_len,
                       const uint8_t *input, size_t length, uint8_t *output) {
    if (!key || key_len != 24 || !input || !output || !length || length > 4096 || length % 8) return -1;
    const uint8_t iv[8] = {0};
#if !defined(__APPLE__) || defined(MOLDSIGN_OPENSSL)
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    if (!ctx) return -1;
    int used = 0, last = 0;
    uint8_t final[EVP_MAX_BLOCK_LENGTH];
    int ok = EVP_CipherInit_ex(ctx, EVP_des_ede3_cbc(), NULL, key, iv, encrypt) == 1 // NOSONAR S5547: ICAO BAC and ePass2003 protocols
          && EVP_CIPHER_CTX_set_padding(ctx, 0) == 1
          && EVP_CipherUpdate(ctx, output, &used, input, (int)length) == 1
          && EVP_CipherFinal_ex(ctx, final, &last) == 1
          && used == (int)length && last == 0;
    EVP_CIPHER_CTX_free(ctx);
    return ok ? 0 : -1;
#else
    size_t used = 0;
    CCCryptorStatus status = CCCrypt(encrypt ? kCCEncrypt : kCCDecrypt, kCCAlgorithm3DES, 0, key, key_len,
                                     iv, input, length, output, length, &used);
    return status == kCCSuccess && used == length ? 0 : -1;
#endif
}
