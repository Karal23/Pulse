#pragma once
#ifdef __ANDROID__
int pulse_count(void *env, void *bytes);
void pulse_read(void *env, void *bytes, int count, void *buffer);
void *pulse_write(void *env, const void *buffer, int count);
#endif
