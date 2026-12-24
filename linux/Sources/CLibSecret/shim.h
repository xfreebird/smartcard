#ifndef MOLDSIGN_CLIBSECRET_SHIM_H
#define MOLDSIGN_CLIBSECRET_SHIM_H

// Secret Service client (GNOME Keyring, KWallet, KeePassXC...): PIN vault, LNX-10.
#include <libsecret/secret.h>
#include <string.h>

// Enumerate the public account names only. Never unlock a collection or load
// PINs just to reconstruct the card list after upgrading.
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
        if (account && strlen(account) == 40 && strspn(account, "0123456789abcdef") == 40) {
            g_string_append(ids, account);
            g_string_append_c(ids, '\n');
        }
        g_hash_table_unref(attrs);
    }
    g_list_free_full(items, g_object_unref);
    return g_string_free(ids, FALSE);
}

#endif
