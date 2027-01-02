#include "HUBTestPeer.h"
#ifdef __linux__
#include <openssl/ssl.h>
#include <openssl/x509v3.h>
#else
#include <OpenSSL/ssl.h>
#include <OpenSSL/x509v3.h>
#endif
#include <poll.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include <string.h>

struct hub_peer {
    SSL_CTX *context;
    X509 *client;
};

static int extension(X509 *cert, int nid, const char *value) {
    X509_EXTENSION *ext = X509V3_EXT_conf_nid(NULL, NULL, nid, value);
    int ok = ext && X509_add_ext(cert, ext, -1);
    X509_EXTENSION_free(ext);
    return ok;
}

static X509 *issue(EVP_PKEY *key, X509 *issuer, EVP_PKEY *signer, int serial, const char *name) {
    X509 *cert = X509_new();
    if (!cert || !key || !signer) goto fail;
    X509_NAME *subject = X509_get_subject_name(cert);
    if (!X509_set_version(cert, 2) || !ASN1_INTEGER_set(X509_get_serialNumber(cert), serial) ||
        !X509_NAME_add_entry_by_txt(subject, "CN", MBSTRING_ASC, (const unsigned char *)name, -1, -1, 0) ||
        !X509_set_issuer_name(cert, issuer ? X509_get_subject_name(issuer) : subject) ||
        !X509_gmtime_adj(X509_getm_notBefore(cert), -60) || !X509_gmtime_adj(X509_getm_notAfter(cert), 3600) ||
        !X509_set_pubkey(cert, key)) goto fail;
    if (!issuer) {
        if (!extension(cert, NID_basic_constraints, "critical,CA:TRUE") ||
            !extension(cert, NID_key_usage, "critical,keyCertSign")) goto fail;
    } else {
        if (!extension(cert, NID_basic_constraints, "CA:FALSE") ||
            !extension(cert, NID_key_usage, "digitalSignature") ||
            !extension(cert, NID_ext_key_usage, serial == 2 ? "serverAuth" : "clientAuth")) goto fail;
        if (serial == 2 && !extension(cert, NID_subject_alt_name, "DNS:cei-auth-hub.mai.gov.ro")) goto fail;
    }
    if (X509_sign(cert, signer, EVP_sha384()) > 0) return cert;
fail:
    X509_free(cert);
    return NULL;
}

static int encode(X509 *cert, uint8_t *bytes, size_t *size) {
    int count = i2d_X509(cert, NULL);
    if (count <= 0 || (size_t)count > *size || i2d_X509(cert, &bytes) != count) return 0;
    *size = (size_t)count;
    return 1;
}

hub_peer *hub_peer_create(const uint8_t *card, size_t length, uint8_t *leaf, size_t *leaf_size,
                          uint8_t *ca, size_t *ca_size) {
    X509 *identity = d2i_X509(NULL, &card, (long)length);
    EVP_PKEY *ca_key = EVP_EC_gen("secp384r1"), *server_key = EVP_EC_gen("secp384r1");
    X509 *root = issue(ca_key, NULL, ca_key, 1, "CEI test CA");
    X509 *server = root ? issue(server_key, root, ca_key, 2, "CEI test server") : NULL;
    X509 *client = root && identity ? issue(X509_get0_pubkey(identity), root, ca_key, 3, "CEI test client") : NULL;
    SSL_CTX *ctx = SSL_CTX_new(TLS_server_method());
    hub_peer *peer = NULL;
    if (ctx && server && client && encode(root, ca, ca_size) && encode(client, leaf, leaf_size) &&
        SSL_CTX_set_max_proto_version(ctx, TLS1_2_VERSION) &&
        SSL_CTX_use_certificate(ctx, server) && SSL_CTX_use_PrivateKey(ctx, server_key) &&
        SSL_CTX_add_client_CA(ctx, root) && X509_STORE_add_cert(SSL_CTX_get_cert_store(ctx), root) &&
        SSL_CTX_set_session_id_context(ctx, (const unsigned char *)"CEI", 3) &&
        SSL_CTX_set1_client_sigalgs_list(ctx, "ecdsa_secp384r1_sha384")) {
        SSL_CTX_set_options(ctx, SSL_OP_NO_SESSION_RESUMPTION_ON_RENEGOTIATION);
        peer = OPENSSL_zalloc(sizeof(*peer));
        if (peer) {
            peer->context = ctx;
            peer->client = client;
            ctx = NULL;
            client = NULL;
        }
    }
    SSL_CTX_free(ctx);
    X509_free(identity);
    X509_free(root);
    X509_free(server);
    X509_free(client);
    EVP_PKEY_free(ca_key);
    EVP_PKEY_free(server_key);
    return peer;
}

int hub_peer_serve(hub_peer *peer, int fd) {
    SSL *ssl = SSL_new(peer->context);
    int success = 0;
    char request[1024] = {0};
    struct timeval limit = {.tv_sec = 5};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof(limit));
    const char reply[] = "HTTP/1.1 302 Found\r\nLocation: https://hub.mai.gov.ro/fixture\r\n\r\n";
    if (!ssl || !SSL_set_fd(ssl, fd) || SSL_accept(ssl) != 1 || SSL_get0_peer_certificate(ssl) ||
        SSL_read(ssl, request, sizeof(request) - 1) <= 0 ||
        !strstr(request, "GET /site/autentificare-cei HTTP/1.1")) goto done;
    // The portal requests the client identity only after receiving the GET.
    SSL_set_verify(ssl, SSL_VERIFY_PEER | SSL_VERIFY_FAIL_IF_NO_PEER_CERT, NULL);
    if (!SSL_renegotiate(ssl) || SSL_do_handshake(ssl) != 1) goto done;
    if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0) goto done;
    for (int i = 0; i < 20 && SSL_renegotiate_pending(ssl); ++i) {
        struct pollfd item = {fd, POLLIN, 0};
        if (poll(&item, 1, 500) <= 0) goto done;
        int result = SSL_read(ssl, request, sizeof(request));
        if (result > 0 || SSL_get_error(ssl, result) != SSL_ERROR_WANT_READ) goto done;
    }
    X509 *verified = SSL_get0_peer_certificate(ssl);
    if (verified && SSL_get_verify_result(ssl) == X509_V_OK && X509_cmp(verified, peer->client) == 0)
        success = SSL_write(ssl, reply, sizeof(reply) - 1) == (int)sizeof(reply) - 1;
done:
    SSL_free(ssl);
    close(fd);
    SSL_CTX_free(peer->context);
    X509_free(peer->client);
    OPENSSL_free(peer);
    return success;
}
