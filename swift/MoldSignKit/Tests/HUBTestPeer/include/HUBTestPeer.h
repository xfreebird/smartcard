#include <stdint.h>
#include <stddef.h>

// Create a short-lived test CA, server and client certificate for the simulated card key.
// The caller owns the server descriptor and releases the peer by calling serve.
typedef struct hub_peer hub_peer;
hub_peer *hub_peer_create(const uint8_t *card, size_t length, uint8_t *leaf, size_t *leaf_size,
                          uint8_t *ca, size_t *ca_size);
int hub_peer_serve(hub_peer *peer, int fd);
