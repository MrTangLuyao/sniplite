#pragma once
#include "snip_platform.h"
#include <string.h>

enum {
    SNIP_HTTP_URL_CAP = 512, SNIP_HTTP_BINDING_CAP = 192,
    SNIP_HTTP_KEY_CAP = 1152, SNIP_HTTP_REGION_CAP = 64
};

/* Check the exact destination before unlocking a saved credential. Only
 * chat allows configurable endpoints. Public forms never receive a key. */
static inline bool snip_http_valid_service(const snip_http_request_t *r) {
    if (!r || !r->url || !*r->url || !r->binding || !r->key_hex || !r->region ||
        (r->mode != SNIP_HTTP_AZURE && *r->region)) return false;
    if (strlen(r->url) >= SNIP_HTTP_URL_CAP || strlen(r->binding) >= SNIP_HTTP_BINDING_CAP ||
        strlen(r->key_hex) >= SNIP_HTTP_KEY_CAP || strlen(r->region) >= SNIP_HTTP_REGION_CAP) return false;
    if (r->len > (4u << 20) || (r->mode == SNIP_HTTP_BING_PAGE ? r->len != 0 : !r->body || !r->len)) return false;
    if (strpbrk(r->url, "\r\n\t #\\")) return false;

    const char *endpoint;
    bool query = false, key = false;
    switch (r->mode) {
        case SNIP_HTTP_CHAT:
            return !strcmp(r->url, r->binding);
        case SNIP_HTTP_GOOGLE_WEB:
            endpoint = "https://translate.google.com/translate_a/t";
            query = true;
            break;
        case SNIP_HTTP_GOOGLE:
            endpoint = "https://translation.googleapis.com/language/translate/v2";
            key = true;
            break;
        case SNIP_HTTP_BING_PAGE:
            endpoint = "https://www.bing.com/translator";
            break;
        case SNIP_HTTP_BING_WEB:
            endpoint = "https://www.bing.com/ttranslatev3";
            query = true;
            break;
        case SNIP_HTTP_AZURE:
            endpoint = "https://api.cognitive.microsofttranslator.com/translate";
            key = query = true;
            for (const char *p = r->region; *p; ++p) {
                if (!((*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z') ||
                      (*p >= '0' && *p <= '9') || *p == '-')) return false;
            }
            break;
        case SNIP_HTTP_DEEPL:
            endpoint = "https://api.deepl.com/v2/translate";
            key = true;
            break;
        case SNIP_HTTP_MEMORY:
            endpoint = "https://api.mymemory.translated.net/get";
            break;
        default:
            return false;
    }
    if (key != (*r->key_hex != 0) || (key && strcmp(r->binding, endpoint))) return false;
    size_t n = strlen(endpoint);
    return !strncmp(r->url, endpoint, n) && (query ? r->url[n] == '?' : r->url[n] == 0);
}
