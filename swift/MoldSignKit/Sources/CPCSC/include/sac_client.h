#ifndef MOLDSIGN_SAC_CLIENT_H
#define MOLDSIGN_SAC_CLIENT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __APPLE__
#include <TargetConditionals.h>
#endif

#if defined(__linux__) || (defined(__APPLE__) && TARGET_OS_OSX) || defined(SAC_TESTING)
// Closed set of optional installed Unix PKCS#11 providers. There is no module-path API.
#define SAC_ETOKEN 1
#define SAC_CRYPTOMATE64 2
#define SAC_IDPRIME_MPASS 3

// Only application outcomes cross the boundary. PKCS#11 status words do not carry a retry count.
#define SAC_OK 0
#define SAC_UNAVAILABLE 1
#define SAC_CHANGED 2
#define SAC_PIN_REJECTED 3
#define SAC_PIN_BLOCKED 4
#define SAC_PIN_UNKNOWN 5
#define SAC_FAILED 6
#define SAC_CANCELLED 7
#define SAC_PIN_COUNT_LOW 8

// One zero-initialized binding per card transaction. Capture on successful
// public discovery only. Never log or persist it. Clear it at transaction end.
typedef struct { uint8_t serial[16]; } sac_binding;
void c_sac_clear_binding(sac_binding *binding);

// Process-local binding for the narrow Linux MD940/user-PIN MPass operation. It is never persisted.
typedef struct {
    uint64_t device, inode, size, modified_seconds, modified_nanoseconds;
    char path[512];
} sac_module_binding;
typedef struct {
    sac_binding token;
    sac_module_binding module;
    uint32_t key_id_length;
    uint8_t key_id[256];
} sac_mpass_binding;
typedef int32_t (*sac_authorized)(void *context);
void c_sac_clear_mpass_binding(sac_mpass_binding *binding);
int32_t c_sac_idprime_mpass_bind(const char *reader, const uint8_t *der, size_t der_len,
                                sac_mpass_binding *binding);
int32_t c_sac_idprime_mpass_sign(const char *reader, const sac_mpass_binding *binding,
                                const uint8_t *der, size_t der_len,
                                const uint8_t *modulus, size_t modulus_len,
                                const uint8_t *exponent, size_t exponent_len,
                                uint8_t *pin, size_t pin_len, const uint8_t *info, size_t info_len,
                                uint8_t *signature, size_t *signature_len,
                                void *context, sac_authorized authorized);

// The callback is synchronous. Certificate bytes are valid for the duration of the callback.
typedef void (*sac_emit)(void *context, const uint8_t *der, size_t length);
int32_t c_sac_certificates(int32_t client, const char *reader, sac_binding *binding, void *context, sac_emit emit);

// Reopen and recheck the selection. This consumes and clears the caller's temporary PIN buffer.
int32_t c_sac_sign(int32_t client, const char *reader, sac_binding *binding, const uint8_t *der, size_t der_len,
                   uint8_t *pin, size_t pin_len, const uint8_t *info, size_t info_len,
                   uint8_t *signature, size_t *signature_len);
#endif
#endif
