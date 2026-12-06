/* Translation with a large language model, through an OpenAI-compatible chat API. */
#pragma once
#include "common.h"

#define LLM_URL_DEFAULT L"https://api.deepseek.com/chat/completions"
#define LLM_MODEL_DEFAULT L"deepseek-flash"

/* The settings of the LLM page (config.h keeps them in sniplite.ini). */
typedef struct {
    WCHAR url[256];  /* the chat completions address: https://host/path */
    WCHAR key[128];  /* the API key, sent as "Bearer"; empty: nothing is sent */
    WCHAR model[64];
    int target;      /* what to translate into: a lang.h LG_*, LG_AUTO = the one in use */
} LlmCfg;

/* Translate `text` with the chat API of `cfg`; the translation goes to `out`.
 * False, and `err` (errcap characters) with the reason, when the request did not
 * go through or the answer held no translation. Blocking, seconds at worst:
 * call from a worker thread. */
bool llm_translate(const LlmCfg *cfg, const WCHAR *text, Str *out, WCHAR *err, int errcap);
