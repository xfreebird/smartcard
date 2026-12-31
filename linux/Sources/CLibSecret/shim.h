#ifndef MOLDSIGN_CLIBSECRET_SHIM_H
#define MOLDSIGN_CLIBSECRET_SHIM_H

// Secret Service client (GNOME Keyring, KWallet, KeePassXC...): PIN vault, LNX-10.
#include <libsecret/secret.h>
#include <string.h>

// Enumerate the public account names only. Never unlock a collection or load
// PINs just to reconstruct the card list after upgrading.
static inline int moldsign_pin_account_valid(const char *account) {
    if (!account) return 0;
    if (strlen(account) == 40 && strspn(account, "0123456789abcdef") == 40) return 1;
    const char *prefixes[] = {"token-v1:epass2003:user:", "token-v1:idprime:user:",
        "token-v1:idprime:signature:", "token-v1:sac-mpass:user:",
        "token-v1:safenet-client:user:", "token-v1:cryptomate-client:user:", NULL};
    for (size_t i = 0; prefixes[i]; i++) {
        size_t length = strlen(prefixes[i]);
        if (!strncmp(account, prefixes[i], length) && strlen(account + length) == 64 &&
            strspn(account + length, "0123456789abcdef") == 64) return 1;
    }
    return 0;
}

static inline char *moldsign_secret_accounts(const SecretSchema *schema) {
    GHashTable *query = g_hash_table_new(g_str_hash, g_str_equal);
    GError *error = NULL;
    GList *items = secret_password_searchv_sync(schema, query, SECRET_SEARCH_ALL, NULL, &error);
    g_hash_table_unref(query);
    if (error) {
        g_error_free(error);
        return NULL;
    }
    GString *ids = g_string_new(NULL);
    for (GList *node = items; node; node = node->next) {
        if (!SECRET_IS_ITEM(node->data)) continue;
        GHashTable *attrs = secret_item_get_attributes(SECRET_ITEM(node->data));
        const char *account = g_hash_table_lookup(attrs, "cert");
        if (moldsign_pin_account_valid(account)) {
            g_string_append(ids, account);
            g_string_append_c(ids, '\n');
        }
        g_hash_table_unref(attrs);
    }
    g_list_free_full(items, g_object_unref);
    return g_string_free(ids, FALSE);
}

#endif
