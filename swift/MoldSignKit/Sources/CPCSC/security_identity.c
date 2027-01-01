#include "cpcsc.h"

#if defined(__APPLE__) && !defined(MOLDSIGN_OPENSSL)
// SecIdentityCreate is in Security.framework since macOS 10.12 and iOS 11.2, but the headers of older Xcodes (the
// CI's default one on macOS 15) do not declare it. A name of our own keeps this clear of the newer headers.
extern void *ms_SecIdentityCreate(const void *allocator, void *certificate, void *private_key) __asm__("_SecIdentityCreate");

void *c_identity_create(void *certificate, void *private_key) {
    return ms_SecIdentityCreate(NULL, certificate, private_key);
}
#endif
