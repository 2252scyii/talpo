#pragma once
#include <stdint.h>
const void *talpo_open(const char *model, const char *tokens, const char *language);
char *talpo_decode(const void *handle, const int16_t *audio, int32_t count);
void talpo_close(const void *handle);
