#ifndef MOLDSIGN_SAC_CLIENT_H
#define MOLDSIGN_SAC_CLIENT_H

#include <stddef.h>
#include <stdint.h>

#if defined(__linux__) || defined(SAC_TESTING)
// Only application outcomes cross the boundary. SAC status words do not carry a retry count.
#define SAC_OK 0
#define SAC_UNAVAILABLE 1
#define SAC_CHANGED 2
#define SAC_PIN_REJECTED 3
#define SAC_PIN_BLOCKED 4
#define SAC_PIN_UNKNOWN 5
#define SAC_FAILED 6

// The callback is synchronous. Certificate bytes are valid for the duration of the callback.
typedef void (*sac_emit)(void *context, const uint8_t *der, size_t length);
int32_t c_sac_certificates(const char *reader, void *context, sac_emit emit);

// Reopen and recheck the selection. This consumes and clears the caller's temporary PIN buffer.
int32_t c_sac_sign(const char *reader, const uint8_t *der, size_t der_len,
                   uint8_t *pin, size_t pin_len, const uint8_t *info, size_t info_len,
                   uint8_t *signature, size_t *signature_len);
#endif
#endif
