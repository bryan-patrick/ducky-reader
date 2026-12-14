#pragma once
#ifdef __cplusplus
extern "C" {
#endif
void *ducky_engine_create(const char *model_directory, char **error);
char *ducky_engine_translate(void *engine, const char *source, char **error);
void ducky_engine_destroy(void *engine);
void ducky_string_free(char *value);
#ifdef __cplusplus
}
#endif
