#include "cei_crypto.h"
#if defined(ESB_CEI_APPLE_FRAMEWORK) || defined(__linux__) || defined(_WIN32)
#ifdef _WIN32
#include <winsock2.h>
#endif
#if defined(__linux__) || defined(_WIN32)
#include <openssl/ssl.h>
#include <openssl/ec.h>
#include <openssl/x509v3.h>
#else
#include <OpenSSL/ssl.h>
#include <OpenSSL/ec.h>
#include <OpenSSL/x509v3.h>
#endif
#ifndef _WIN32
#include <netdb.h>
#include <poll.h>
#include <fcntl.h>
#include <unistd.h>
#endif
#include <time.h>
#include <string.h>

static const char host[] = "cei-auth-hub.mai.gov.ro";
static const char request[] = "GET /site/autentificare-cei HTTP/1.1\r\n"
    "Host: cei-auth-hub.mai.gov.ro\r\nConnection: close\r\nAccept: text/html\r\n\r\n";

typedef struct {
    void *context;
    esb_hub_trust trust;
    esb_hub_sign sign;
    X509 *leaf, *issuer;
    EVP_PKEY *key;
    int verified, requested, signed_once;
} hub_session;

#ifdef __linux__
// The card chain has one dedicated root. Never add it to the web trust store.
static X509 *parse_der(const uint8_t *data, size_t length) {
    if (!data || !length || length > 16384) return NULL;
    const uint8_t *cursor = data;
    X509 *cert = d2i_X509(NULL, &cursor, (long)length);
    if (cursor != data + length) { X509_free(cert); return NULL; }
    return cert;
}

int esb_hub_client_trusted(const uint8_t *leaf, size_t leaf_size, const uint8_t *issuer, size_t issuer_size,
                           const uint8_t *root, size_t root_size) {
    X509 *client = parse_der(leaf, leaf_size), *sub = parse_der(issuer, issuer_size), *ca = parse_der(root, root_size);
    X509_STORE *store = X509_STORE_new();
    X509_STORE_CTX *ctx = X509_STORE_CTX_new();
    STACK_OF(X509) *chain = sk_X509_new_null();
    int ok = client && sub && ca && store && ctx && chain &&
             X509_check_ca(client) == 0 && (X509_get_extended_key_usage(client) & XKU_SSL_CLIENT) &&
             X509_get_ext_by_NID(client, NID_ext_key_usage, -1) >= 0 &&
             (X509_get_key_usage(client) & KU_DIGITAL_SIGNATURE) &&
             X509_STORE_add_cert(store, ca) && sk_X509_push(chain, sub) &&
             X509_STORE_CTX_init(ctx, store, client, chain) &&
             X509_STORE_CTX_set_purpose(ctx, X509_PURPOSE_SSL_CLIENT) && X509_verify_cert(ctx) == 1;
    X509_STORE_CTX_free(ctx);
    sk_X509_free(chain);
    X509_STORE_free(store);
    X509_free(client);
    X509_free(sub);
    X509_free(ca);
    return ok;
}
#endif

// Verify the server independently both on initial connection and on renegotiation.
static int verify_server(X509_STORE_CTX *store, void *arg) {
    hub_session *session = arg;
    session->verified = 0;
    X509 *server = X509_STORE_CTX_get0_cert(store);
    STACK_OF(X509) *chain = X509_STORE_CTX_get0_untrusted(store);
    if (!server || X509_check_host(server, host, 0, 0, NULL) != 1 || sk_X509_num(chain) > 10) return 0;
#ifdef __linux__
    session->verified = X509_verify_cert(store) == 1;
#else
    for (int i = -1; i < sk_X509_num(chain); ++i) {
        X509 *cert = i < 0 ? server : sk_X509_value(chain, i);
        if (i >= 0 && X509_cmp(cert, server) == 0) continue;
        unsigned char *der = NULL;
        int count = i2d_X509(cert, &der);
        int ok = count > 0 && count <= 16384 && session->trust(session->context, der, (size_t)count, 0);
        OPENSSL_free(der);
        if (!ok) return 0;
    }
    session->verified = session->trust(session->context, NULL, 0, 1);
#endif
    return session->verified;
}

static int choose_identity(SSL *ssl, X509 **certificate, EVP_PKEY **key) {
    hub_session *session = SSL_get_app_data(ssl);
    if (!session->verified || session->requested || !SSL_get_secure_renegotiation_support(ssl)) return 0;
    const STACK_OF(X509_NAME) *cas = SSL_get0_peer_CA_list(ssl);
    for (int i = 0; i < sk_X509_NAME_num(cas); ++i) {
        if (X509_NAME_cmp(sk_X509_NAME_value(cas, i), X509_get_issuer_name(session->leaf)) != 0) continue;
        // Select the EC slot before attaching its chain. The client certificate callback
        // runs after SSL_new, when the default slot may still be the RSA slot.
        if (!SSL_use_certificate(ssl, session->leaf) || !SSL_add1_chain_cert(ssl, session->issuer)) return 0;
        if (!X509_up_ref(session->leaf)) return 0;
        if (!EVP_PKEY_up_ref(session->key)) { X509_free(session->leaf); return 0; }
        session->requested = 1;
        *certificate = session->leaf;
        *key = session->key;
        return 1;
    }
    return 0;
}

// OpenSSL's legacy EC method keeps this callback local to this one public key.
// The TLS stack owns the transcript and chooses the hash. Never export a private scalar.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static CRYPTO_ONCE session_index_once = CRYPTO_ONCE_STATIC_INIT;
static int session_index = -1;

static void allocate_session_index(void) {
    session_index = EC_KEY_get_ex_new_index(0, NULL, NULL, NULL, NULL);
}

static int sign_transcript(int type, const unsigned char *digest, int length, unsigned char *out,
                           unsigned int *written, const BIGNUM *k, const BIGNUM *r, EC_KEY *key) {
    (void)type; (void)k; (void)r;
    hub_session *session = EC_KEY_get_ex_data(key, session_index);
    if (!session || !session->verified || !session->requested || session->signed_once || length != 48) return 0;
    session->signed_once = 1;
    size_t count = session->sign(session->context, digest, (size_t)length, out);
    if (!count || count > 104) return 0;
    *written = (unsigned int)count;
    return 1;
}

static EVP_PKEY *card_key(hub_session *session, EC_KEY_METHOD *method) {
    if (!CRYPTO_THREAD_run_once(&session_index_once, allocate_session_index) || session_index < 0) return NULL;
    const EC_KEY *public_key = EVP_PKEY_get0_EC_KEY(X509_get0_pubkey(session->leaf));
    EC_KEY *key = public_key ? EC_KEY_dup(public_key) : NULL;
    EVP_PKEY *result = EVP_PKEY_new();
    EC_KEY_METHOD_set_sign(method, sign_transcript, NULL, NULL);
    if (!key || !result || !EC_KEY_set_method(key, method) || !EC_KEY_set_ex_data(key, session_index, session) ||
        !EVP_PKEY_assign_EC_KEY(result, key)) {
        EVP_PKEY_free(result);
        EC_KEY_free(key);
        return NULL;
    }
    return result;
}
#pragma clang diagnostic pop

#ifdef _WIN32
// .NET owns the connected socket and bounds the blocking I/O. Never retry a timeout.
static int connect_hub(time_t deadline) { (void)deadline; return -1; }
static int wait_tls(SSL *ssl, int result, time_t deadline) {
    (void)ssl; (void)result; (void)deadline;
    return 0;
}
static void close(int fd) { (void)fd; }
#else
static int wait_fd(int fd, short events, time_t deadline) {
    struct pollfd item = {fd, events, 0};
    time_t remaining = deadline - time(NULL);
    return remaining > 0 && remaining <= 45 && poll(&item, 1, (int)remaining * 1000) > 0 &&
           (item.revents & events);
}

static int connect_hub(time_t deadline) {
    struct addrinfo hints = {0}, *addresses = NULL;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host, "443", &hints, &addresses)) return -1;
    int fd = -1;
    for (struct addrinfo *a = addresses; a; a = a->ai_next) {
        fd = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
        if (fd < 0) continue;
        int option = 1;
#ifdef SO_NOSIGPIPE
        if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &option, sizeof(option)) != 0) {
            close(fd);
            fd = -1;
            continue;
        }
#endif
        if (fcntl(fd, F_SETFL, O_NONBLOCK) == 0 &&
            (connect(fd, a->ai_addr, a->ai_addrlen) == 0 ||
             (wait_fd(fd, POLLOUT, deadline) && getsockopt(fd, SOL_SOCKET, SO_ERROR, &option,
             &(socklen_t){sizeof(option)}) == 0 && option == 0))) break;
        close(fd);
        fd = -1;
    }
    freeaddrinfo(addresses);
    return fd;
}

static int wait_tls(SSL *ssl, int result, time_t deadline) {
    int error = SSL_get_error(ssl, result);
    if (error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) return 0;
    return wait_fd(SSL_get_fd(ssl), error == SSL_ERROR_WANT_READ ? POLLIN : POLLOUT, deadline);
}

#endif

size_t esb_hub_login(const uint8_t *leaf, size_t leaf_size, const uint8_t *issuer, size_t issuer_size,
                     void *context, esb_hub_trust trust, esb_hub_sign sign, uint8_t *headers, size_t capacity, int fd,
                     const uint8_t *test_ca, size_t test_ca_size) {
    if (!leaf || !issuer || !trust || (fd < 0 && test_ca_size != 0) || !sign || !headers || leaf_size > 4096 || issuer_size > 4096 ||
        capacity > 32768 || !esb_cei_p384_certificate(leaf, leaf_size)) {
        if (fd >= 0) close(fd);
        return 0;
    }
    hub_session session = {.context = context, .trust = trust, .sign = sign};
    session.leaf = d2i_X509(NULL, &leaf, (long)leaf_size);
    session.issuer = d2i_X509(NULL, &issuer, (long)issuer_size);
    SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
    SSL *ssl = NULL;
    int result;
    size_t used = 0, answer = 0;
    time_t deadline = time(NULL) + 45;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    EC_KEY_METHOD *method = EC_KEY_METHOD_new(EC_KEY_OpenSSL());
    if (!ctx || !session.leaf || !session.issuer || !method || !(session.key = card_key(&session, method))) goto cleanup;
    if (X509_get_ext_by_NID(session.leaf, NID_ext_key_usage, -1) < 0 ||
        !(X509_get_extended_key_usage(session.leaf) & XKU_SSL_CLIENT) ||
        !(X509_get_key_usage(session.leaf) & KU_DIGITAL_SIGNATURE) ||
        X509_check_ca(session.leaf) != 0) goto cleanup;
#ifdef __linux__
    if (fd >= 0) {
        X509 *anchor = parse_der(test_ca, test_ca_size);
        int loaded = anchor && X509_STORE_add_cert(SSL_CTX_get_cert_store(ctx), anchor);
        X509_free(anchor);
        if (!loaded) goto cleanup;
    } else if (!SSL_CTX_set_default_verify_paths(ctx)) goto cleanup;
#else
    (void)test_ca;
#endif
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, NULL);
    SSL_CTX_set_cert_verify_callback(ctx, verify_server, &session);
    SSL_CTX_set_client_cert_cb(ctx, choose_identity);
    SSL_CTX_set_options(ctx, SSL_OP_NO_TICKET | SSL_OP_NO_COMPRESSION);
    if (!SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION) || !SSL_CTX_set_max_proto_version(ctx, TLS1_2_VERSION) ||
        !SSL_CTX_set1_client_sigalgs_list(ctx, "ecdsa_secp384r1_sha384")) goto cleanup;
    ssl = SSL_new(ctx);
    if (!ssl || !SSL_set_app_data(ssl, &session) || !SSL_set_tlsext_host_name(ssl, host)) goto cleanup;
    if (fd < 0) fd = connect_hub(deadline);
    if (fd < 0 || !SSL_set_fd(ssl, fd)) goto cleanup;
    while ((result = SSL_connect(ssl)) != 1) if (!wait_tls(ssl, result, deadline)) goto cleanup;
    if (!session.verified || !SSL_get_secure_renegotiation_support(ssl)) goto cleanup;
    while ((result = SSL_write(ssl, request, sizeof(request) - 1)) <= 0)
        if (!wait_tls(ssl, result, deadline)) goto cleanup;
    if (result != sizeof(request) - 1) goto cleanup;
    while (used < capacity && time(NULL) < deadline) {
        result = SSL_read(ssl, headers + used, (int)(capacity - used));
        if (result <= 0) {
            if (!wait_tls(ssl, result, deadline)) break;
            continue;
        }
        size_t start = used > 3 ? used - 3 : 0;
        used += (size_t)result;
        for (size_t i = start; i + 4 <= used; ++i) {
            if (memcmp(headers + i, "\r\n\r\n", 4) == 0) {
                if (session.verified && session.signed_once) answer = i + 4;
                goto cleanup;
            }
        }
    }
cleanup:
    SSL_free(ssl);
    if (fd >= 0) close(fd);
    SSL_CTX_free(ctx);
    EVP_PKEY_free(session.key);
    EC_KEY_METHOD_free(method);
#pragma clang diagnostic pop
    X509_free(session.leaf);
    X509_free(session.issuer);
    return answer;
}
#endif
