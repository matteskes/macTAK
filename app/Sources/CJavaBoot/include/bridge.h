#ifndef MACTAK_SHELL_BRIDGE_H
#define MACTAK_SHELL_BRIDGE_H

/* The JVM bootstrap surface MacTAKCore uses (JavaBoot.swift). The fiddly
 * bits — dlopen path probing for libjli and the JNI_CreateJavaVM call —
 * live in jni_boot.c; everything above this line is Swift. jni.h comes from
 * the repo's pinned copy, dev/g1/jdk-include (app/Package.swift). */

#include <jni.h>
#include <stddef.h>

/* The home of an arm64 JDK whose major version is `major` (digits only, e.g.
 * "21"): $JAVA_HOME when its release file says that version and OS_ARCH
 * "aarch64", else `/usr/libexec/java_home -F -v <major> -a arm64`, checked
 * the same way (java_home answers a version it can't match with the default
 * JDK, unless -F). Returns the home (static storage), or NULL with err
 * filled; *missing is set to 1 when no such JDK is installed, 0 otherwise. */
const char *mactak_java_home(const char *major, int *missing, char *err, size_t errLen);

/* 1 when <home>/release says an arm64 JDK whose major version is `major`
 * (JAVA_VERSION="<major>.…" or "<major>", OS_ARCH="aarch64"), else 0. */
int mactak_jdk_matches(const char *home, const char *major);

/* dlopen libjli.dylib under javaHome (the probe list as before, NOTES §M3,
 * verified 2026-11-05: the JDK 8 layout jre/lib/jli/libjli.dylib, its bundle
 * copy Contents/MacOS/libjli.dylib, and the JDK 9+ layout lib/libjli.dylib)
 * and bind JNI_CreateJavaVM. Returns the path that loaded (static storage),
 * or NULL with err filled. */
const char *mactak_find_libjli(const char *javaHome, char *err, size_t errLen);

/* Create the JVM with the given options (char* strings; copied by
 * JNI_CreateJavaVM, but must stay valid for the duration of the call).
 * Returns JNI_OK (0) on success; on failure the JNI error code, with a
 * message in err. The resulting JavaVM/JNIEnv are kept here — fetch with
 * mactak_vm()/mactak_env(). */
int mactak_create_jvm(char **options, int nOptions, char *err, size_t errLen);

/* JNIEnv is `const struct JNINativeInterface_ *` in this header's C mode, so
 * these return pointer-to-that — the JNIEnv* every JNI function takes as its
 * first argument, whose target is the function table (C: (*env)->FindClass). */
JavaVM *mactak_vm(void);
JNIEnv *mactak_env(void);

#endif /* MACTAK_SHELL_BRIDGE_H */