#include "LAMLiteBridge.h"
#include "llama.h"
#include <pthread.h>
#include <stdio.h>

static pthread_once_t backend_once = PTHREAD_ONCE_INIT;
#include <string.h>

int32_t lam_lite_reply(const char *model_path, const char *question, char *out, int32_t capacity) {
    if (!model_path || !question || !out || capacity < 2) return -1;
    out[0] = 0;
    if (pthread_once(&backend_once, llama_backend_init) != 0) return -1;

    struct llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;
    model_params.use_mmap = true;
    model_params.use_mlock = false;
    struct llama_model *model = llama_model_load_from_file(model_path, model_params);
    if (!model) return -2;

    struct llama_context_params params = llama_context_default_params();
    params.n_ctx = 256;
    params.n_batch = 192;
    params.n_ubatch = 48;
    params.n_threads = 2;
    params.n_threads_batch = 2;
    struct llama_context *ctx = llama_init_from_model(model, params);
    struct llama_sampler *sampler = NULL;
    int32_t result = -3;
    if (!ctx) goto cleanup;

    char prompt[2048];
    const int size = snprintf(prompt, sizeof prompt,
        "<|im_start|>system\nTu es Sarah de LAM Lite. Réponds en français, en deux phrases maximum. "
        "Ne prétends pas avoir effectué des actions.<|im_end|>\n"
        "<|im_start|>user\n%s<|im_end|>\n<|im_start|>assistant\n", question);
    if (size < 0 || size >= (int)sizeof prompt) { result = -4; goto cleanup; }

    const struct llama_vocab *vocab = llama_model_get_vocab(model);
    llama_token tokens[192];
    const int32_t count = llama_tokenize(vocab, prompt, size, tokens, 192, false, true);
    if (count < 1 || count > 192) { result = -4; goto cleanup; }
    if (llama_decode(ctx, llama_batch_get_one(tokens, count)) != 0) goto cleanup;
    sampler = llama_sampler_init_greedy();
    if (!sampler) goto cleanup;

    int32_t written = 0;
    for (int i = 0; i < 48; ++i) {
        llama_token token = llama_sampler_sample(sampler, ctx, -1);
        if (llama_vocab_is_eog(vocab, token)) break;
        char piece[256];
        const int32_t n = llama_token_to_piece(vocab, token, piece, sizeof piece, 0, false);
        if (n < 0 || n >= capacity - written) break;
        memcpy(out + written, piece, (size_t)n);
        written += n;
        if (i + 1 != 48 && llama_decode(ctx, llama_batch_get_one(&token, 1)) != 0) break;
    }
    out[written] = 0;
    result = written > 0 ? written : -5;

cleanup:
    if (sampler) llama_sampler_free(sampler);
    if (ctx) llama_free(ctx);
    llama_model_free(model);
    return result;
}
