/* Translation by an OpenAI-compatible chat service.
 *
 * This is the only part of sniplite that sends anything off the computer, and it does
 * nothing at all until an address, a model and a key are given in the preferences. What
 * leaves is the text that was read from the picture, never the picture itself.
 *
 * The key is kept in sniplite.ini as it came out of DPAPI, so it can only be read back by
 * the same Windows user on the same computer. */
#pragma once
#include "common.h"

enum {
    AI_OK,     /* out holds the translation */
    AI_NO_CONF, /* no address, model or key: nothing was sent */
    AI_NET,   /* no connection, or no answer */
    AI_AUTH,  /* 401, 403: the key is wrong or has no access */
    AI_LIMIT, /* 429: too many requests, or out of credit */
    AI_HTTP,  /* another status: why says what the service said */
    AI_REPLY, /* answered, but with no text in it */
};

/* A key as sniplite.ini holds it: hex of the encrypted blob. "" forgets the key. False
 * when the system will not encrypt it, or the buffer is too small. */
bool ai_key_seal(const WCHAR *plain, WCHAR *hex, int cap);
bool ai_key_open(const WCHAR *hex, WCHAR *plain, int cap);

/* The line for a code: what went wrong, for the user. */
const WCHAR *ai_why(int code);

/* Blocking: a language model takes seconds. Call from a worker thread. out gets the
 * translation, in the language this program speaks; why, when the code is not AI_OK,
 * holds a line for the user. */
int ai_translate(const WCHAR *text, Str *out, WCHAR *why, int cap);

/* A line of text to translate. */
typedef struct {
    const WCHAR *text; /* the line's text */
    int len;           /* its length in characters */
} AiLine;

/* Translates several lines in one request: the lines are numbered and sent as they are,
 * the answer is read back line by line. out holds n strings (the caller's): out[i] gets
 * the translation of lines[i], and a line the service did not answer keeps its own text.
 * Blocking: call from a worker thread. */
int ai_translate_lines(const AiLine *lines, int n, Str *out, WCHAR *why, int cap);
