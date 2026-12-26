#include "PulseJNI.h"
#ifdef __ANDROID__
#include <jni.h>

// Use UTF-8 bytes across JNI. NewStringUTF expects modified UTF-8, which
// cannot represent every server name as encoded by Foundation.
int pulse_count(void *env, void *bytes) {
    JNIEnv *jni = (JNIEnv *)env;
    return (*jni)->GetArrayLength(jni, (jbyteArray)bytes);
}

void pulse_read(void *env, void *bytes, int count, void *buffer) {
    JNIEnv *jni = (JNIEnv *)env;
    (*jni)->GetByteArrayRegion(jni, (jbyteArray)bytes, 0, count, buffer);
}

void *pulse_write(void *env, const void *buffer, int count) {
    JNIEnv *jni = (JNIEnv *)env;
    jbyteArray result = (*jni)->NewByteArray(jni, count);
    if (result) (*jni)->SetByteArrayRegion(jni, result, 0, count, buffer);
    return result;
}
#endif
