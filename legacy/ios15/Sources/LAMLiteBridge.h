#ifndef LAM_LITE_BRIDGE_H
#define LAM_LITE_BRIDGE_H
#include <stdint.h>
int32_t lam_lite_reply(const char *model_path, const char *question, char *out, int32_t capacity);
#endif
