#!/usr/bin/env python3
"""
Generate android.opengl.GLES20 / GLES30 runtime classes for macOS plus the
JNI C file that forwards them to the real GL ES entry points (ANGLE's
libGLESv2, already linked into libtakenginejni).

Inputs:
  - `javap -s -constants` of android.opengl.GLES20/GLES30 from the android-port
    transplant jar (the Android API surface: constants + method descriptors)
  - src/khronos/OpenGL/api/GLES3/gl3.h prototypes (the C parameter types)

Each Java method is matched to its C prototype by name; Java (array, offset)
pairs and java.nio.Buffers collapse to one C pointer. Where the shapes do not
line up (String-returning queries, glShaderSource, glMapBufferRange, …) the
method is either hand-written in HANDWRITTEN below or emitted as a Java stub
throwing UnsupportedOperationException, so a miss is loud, not silent.

Also emits <stub-out-file>: a no-op libGLESv2 covering every gl3.h entry
point, so the shim links in MACTAK_GLES=stub mode (CI has no ANGLE).

Usage: gen-gles-shim.py <android-port.jar> <gl3.h> <java-out-dir> <c-out-file> <stub-out-file>
"""
import os
import re
import subprocess
import sys
from pathlib import Path

JAR, GL3_H, JAVA_OUT, C_OUT, STUB_OUT = sys.argv[1:6]
# JAVA_HOME (CI: setup-java's JDK 21) else the local JDK 21; any JDK's javap reads these class files.
JAVA_HOME = os.environ.get("JAVA_HOME") or subprocess.run(["/usr/libexec/java_home", "-v", "21"], capture_output=True, text=True).stdout.strip()
JAVAP = JAVA_HOME + "/bin/javap"

# ---------------------------------------------------------------- gl3.h ----
PROTO_RE = re.compile(r"GL_APICALL\s+(.+?)\s*GL_APIENTRY\s+(gl\w+)\s*\((.*?)\);")
c_protos = {}
for ret, name, params in PROTO_RE.findall(Path(GL3_H).read_text()):
    plist = []
    if params.strip() != "void":
        for p in params.split(","):
            p = p.strip()
            # split trailing identifier off the type
            m = re.match(r"(.+?)\s*\**\s*(\w+)$", p)
            typ = p[: p.rfind(m.group(2))].strip()
            plist.append(typ)
    c_protos[name] = (ret.strip(), plist)

# ------------------------------------------------------------- javap -----
def javap(cls):
    out = subprocess.run([JAVAP, "-s", "-constants", "-cp", JAR, cls], capture_output=True, text=True, check=True).stdout
    consts, methods = [], []
    lines = out.splitlines()
    for i, line in enumerate(lines):
        m = re.match(r"\s*public static final int (GL_\w+) = (-?\d+);", line)
        if m:
            consts.append((m.group(1), int(m.group(2))))
            continue
        m = re.match(r"\s*public static (?:native )?(\S+) (gl\w+)\((.*)\);", line)
        if m:
            desc = re.match(r"\s*descriptor: (\S+)", lines[i + 1]).group(1)
            jparams = [t.strip() for t in m.group(3).split(",")] if m.group(3).strip() else []
            methods.append((m.group(1), m.group(2), jparams, desc))
    return consts, methods

BUFFER_ELEM = {"java.nio.ByteBuffer": 1, "java.nio.ShortBuffer": 2, "java.nio.IntBuffer": 4,
               "java.nio.FloatBuffer": 4, "java.nio.LongBuffer": 8, "java.nio.Buffer": 0}
JNI_T = {"int": "jint", "float": "jfloat", "boolean": "jboolean", "long": "jlong", "byte": "jbyte",
         "java.lang.String": "jstring", "int[]": "jintArray", "float[]": "jfloatArray",
         "boolean[]": "jbooleanArray", "byte[]": "jbyteArray", "long[]": "jlongArray",
         "java.lang.String[]": "jobjectArray"}
JNI_T.update({b: "jobject" for b in BUFFER_ELEM})
ARR_ELEM = {"int[]": ("Int", "jint"), "float[]": ("Float", "jfloat"), "boolean[]": ("Boolean", "jboolean"),
            "byte[]": ("Byte", "jbyte"), "long[]": ("Long", "jlong")}
C_RET = {"void": "void", "int": "jint", "boolean": "jboolean", "long": "jlong"}
ATTRIB_INDEX_FUNCS = {"glEnableVertexAttribArray", "glDisableVertexAttribArray", "glVertexAttribPointer",
                      "glVertexAttribIPointer", "glVertexAttribDivisor",
                      "glVertexAttrib1f", "glVertexAttrib2f", "glVertexAttrib3f", "glVertexAttrib4f",
                      "glVertexAttrib1fv", "glVertexAttrib2fv", "glVertexAttrib3fv", "glVertexAttrib4fv",
                      "glVertexAttribI4i", "glVertexAttribI4ui", "glVertexAttribI4iv", "glVertexAttribI4uiv"}

# Entry points whose pointer GL keeps after the call returns (client-side
# vertex arrays). Only a direct Buffer has a stable address, so these take
# bufferDirect, not bufferAcquire, and refuse anything else as Android does.
RETAINED_POINTER_FUNCS = {"glVertexAttribPointer", "glVertexAttribIPointer"}

# Android's bounds check on each Java (array, offset) pair (issue 133): it
# throws IllegalArgumentException when offset < 0 or when length - offset is
# below the count the call reads or writes. Key: entry point -> {index of the
# array among the Java params: C expression of the count, over a0..aN}.
# Arrays not listed need at least 1 element, Android's minimum; that can only
# under-check, so a call Android accepts is never refused here. A null array
# still passes through as NULL, as before (some Android entry points accept
# null), and so does a count GL itself rejects (n < 0).
def _per_count(count_arg, components):
    return "(jlong)a%d * %d" % (count_arg, components)

NEEDED = {}
for _f in ("Buffers", "Framebuffers", "Queries", "Renderbuffers", "Samplers", "Textures",
           "TransformFeedbacks", "VertexArrays"):
    NEEDED["glGen" + _f] = {1: "a0"}
    NEEDED["glDelete" + _f] = {1: "a0"}
NEEDED["glDrawBuffers"] = {1: "a0"}
NEEDED["glShaderBinary"] = {1: "a0"}
NEEDED["glInvalidateFramebuffer"] = {2: "a1"}
NEEDED["glInvalidateSubFramebuffer"] = {2: "a1"}
for _f in ("glClearBufferfv", "glClearBufferiv", "glClearBufferuiv"):
    NEEDED[_f] = {2: "(a0 == GL_COLOR ? 4 : 1)"}
for _n in (1, 2, 3, 4):
    for _t in ("f", "i", "ui"):
        NEEDED["glUniform%d%sv" % (_n, _t)] = {2: _per_count(1, _n)}
    NEEDED["glVertexAttrib%dfv" % _n] = {1: str(_n)}
NEEDED["glVertexAttribI4iv"] = {1: "4"}
NEEDED["glVertexAttribI4uiv"] = {1: "4"}
for _m, _c in (("2", 4), ("3", 9), ("4", 16), ("2x3", 6), ("3x2", 6), ("2x4", 8), ("4x2", 8), ("3x4", 12), ("4x3", 12)):
    NEEDED["glUniformMatrix%sfv" % _m] = {3: _per_count(1, _c)}
for _f in ("glGetBooleanv", "glGetFloatv", "glGetIntegerv", "glGetInteger64v"):
    NEEDED[_f] = {1: "getNeededCount((GLenum)a0)"}
for _f in ("glGetVertexAttribfv", "glGetVertexAttribiv", "glGetVertexAttribIiv", "glGetVertexAttribIuiv"):
    NEEDED[_f] = {2: "(a1 == GL_CURRENT_VERTEX_ATTRIB ? 4 : 1)"}
NEEDED["glGetActiveAttrib"] = {9: "a2"}
NEEDED["glGetActiveUniform"] = {9: "a2"}
NEEDED["glGetTransformFeedbackVarying"] = {9: "a2"}
NEEDED["glGetActiveUniformBlockName"] = {5: "a2"}
NEEDED["glGetActiveUniformsiv"] = {2: "a1", 5: "a1"}
NEEDED["glGetAttachedShaders"] = {4: "a1"}
NEEDED["glGetShaderPrecisionFormat"] = {2: "2"}
NEEDED["glGetShaderSource"] = {4: "a1"}
NEEDED["glGetSynciv"] = {5: "a2"}
NEEDED["glGetInternalformativ"] = {4: "a3"}
for _f in ("glGetUniformfv", "glGetUniformiv", "glGetUniformuiv"):
    NEEDED[_f] = {2: "uniformNeededCount((GLuint)a0, a1)"}
NEEDED["glGetActiveUniformBlockiv"] = {3: "uniformBlockNeededCount((GLuint)a0, (GLuint)a1, (GLenum)a2)"}

# Buffer overloads (issue 351) take the same counts as the array overloads:
# NEEDED's keys and a-names count Java parameters as the (array, offset)
# overload has them, every pointer an (array, offset) pair, and the Buffer
# overload is mapped onto that numbering (canonical_indices). A typed Buffer
# not in the table needs 1 element, as an array does. A plain java.nio.Buffer
# carries bytes, not elements: NEEDED_BYTES gives the bytes the call reads or
# writes through it, and a Buffer missing there goes unchecked (an empty
# Buffer is valid for, say, glBufferData with size 0).
NEEDED_BYTES = {
    "glBufferData": {2: "a1"},
    "glBufferSubData": {3: "a2"},
    "glCompressedTexImage2D": {7: "a6"},
    "glCompressedTexSubImage2D": {8: "a7"},
    "glCompressedTexImage3D": {8: "a7"},
    "glCompressedTexSubImage3D": {10: "a9"},
    "glProgramBinary": {2: "a4"},
    "glShaderBinary": {4: "a6"},
    "glGetProgramBinary": {6: "a1"},
    "glReadPixels": {6: "pixelBytes(1, a2, a3, 0, (GLenum)a4, (GLenum)a5)"},
    "glTexImage2D": {8: "pixelBytes(0, a3, a4, 0, (GLenum)a6, (GLenum)a7)"},
    "glTexSubImage2D": {8: "pixelBytes(0, a4, a5, 0, (GLenum)a6, (GLenum)a7)"},
    "glTexImage3D": {9: "pixelBytes(0, a3, a4, a5, (GLenum)a7, (GLenum)a8)"},
    "glTexSubImage3D": {10: "pixelBytes(0, a5, a6, a7, (GLenum)a8, (GLenum)a9)"},
    "glDrawElements": {3: "indexBytes(a1, (GLenum)a2)"},
    "glDrawElementsInstanced": {3: "indexBytes(a1, (GLenum)a2)"},
    "glDrawRangeElements": {5: "indexBytes(a3, (GLenum)a4)"},
}
NEEDED_BYTES_USED = set()

def canonical_indices(jparams):
    """Each Java parameter's index in the (array, offset) numbering NEEDED uses."""
    canon, c, i = [], 0, 0
    while i < len(jparams):
        if jparams[i] in ARR_ELEM and i + 1 < len(jparams) and jparams[i + 1] == "int":
            canon += [c, c + 1]; c += 2; i += 2; continue
        canon.append(c)
        c += 2 if jparams[i] in BUFFER_ELEM else 1
        i += 1
    return canon

def buffer_needed_bytes(name, jtype, canon_index, canon):
    """C expression for the bytes a Buffer parameter must have remaining."""
    to_java = {c: j for j, c in enumerate(canon)}
    def java_names(expr):
        return re.sub(r"\ba(\d+)\b", lambda m: "a%d" % to_java[int(m.group(1))], expr)
    elem = BUFFER_ELEM[jtype]
    if elem == 0:
        expr = NEEDED_BYTES.get(name, {}).get(canon_index)
        if expr is None:
            return "0"
        NEEDED_BYTES_USED.add((name, canon_index))
        return "(jlong)(%s)" % java_names(expr)
    return "(jlong)(%s) * %d" % (java_names(NEEDED.get(name, {}).get(canon_index, "1")), elem)

def mangle(desc):
    # JNI overload mangling of the parameter descriptor
    sig = desc[1:desc.index(")")]
    out = []
    for ch in sig:
        if ch == "_": out.append("_1")
        elif ch == ";": out.append("_2")
        elif ch == "[": out.append("_3")
        elif ch == "/": out.append("_")
        elif ch.isalnum(): out.append(ch)
        else: out.append("_0%04x" % ord(ch))
    return "".join(out)

# Methods whose shapes don't match the C prototype 1:1; hand-written C bodies.
# Key: (name, descriptor). Value: C body using the generated arg names a0..aN.
HANDWRITTEN = {
    ("glShaderSource", "(ILjava/lang/String;)V"): """
    const char *src = (*env)->GetStringUTFChars(env, a1, NULL);
    const GLchar *srcs[1] = { src };
    glShaderSource((GLuint)a0, 1, srcs, NULL);
    (*env)->ReleaseStringUTFChars(env, a1, src);""",
    ("glGetShaderInfoLog", "(I)Ljava/lang/String;"): """
    GLint len = 0; glGetShaderiv((GLuint)a0, GL_INFO_LOG_LENGTH, &len);
    char *buf = (char *)calloc((size_t)len + 1, 1);
    if (len > 0) glGetShaderInfoLog((GLuint)a0, len, NULL, buf);
    jstring s = (*env)->NewStringUTF(env, buf); free(buf); return s;""",
    ("glGetProgramInfoLog", "(I)Ljava/lang/String;"): """
    GLint len = 0; glGetProgramiv((GLuint)a0, GL_INFO_LOG_LENGTH, &len);
    char *buf = (char *)calloc((size_t)len + 1, 1);
    if (len > 0) glGetProgramInfoLog((GLuint)a0, len, NULL, buf);
    jstring s = (*env)->NewStringUTF(env, buf); free(buf); return s;""",
    ("glGetString", "(I)Ljava/lang/String;"): """
    const GLubyte *s = glGetString((GLenum)a0);
    return (*env)->NewStringUTF(env, s ? (const char *)s : "");""",
    ("glGetStringi", "(II)Ljava/lang/String;"): """
    const GLubyte *s = glGetStringi((GLenum)a0, (GLuint)a1);
    return (*env)->NewStringUTF(env, s ? (const char *)s : "");""",
    ("glMapBufferRange", "(IIII)Ljava/nio/Buffer;"): """
    void *p = glMapBufferRange((GLenum)a0, (GLintptr)a1, (GLsizeiptr)a2, (GLbitfield)a3);
    return p ? (*env)->NewDirectByteBuffer(env, p, (jlong)a2) : NULL;""",
    ("glDeleteProgram", "(I)V"): """
    forgetProgram((GLuint)a0);   /* GL reuses program ids; drop cached uniform/attrib types */
    glDeleteProgram((GLuint)a0);""",
}

def _active_variable_query(fn, max_length_pname):
    """glGetActiveUniform/glGetActiveAttrib's String overload, with Android's
    checks: a null size or type array and an offset past either array throw
    IllegalArgumentException (issue 351); nothing is called on a failure."""
    return """
    if (!a2 || !a4) { throwIllegalArgument(env, a2 ? "type == null" : "size == null"); return NULL; }
    if (arrayOutOfBounds(env, a2, a3, 1) || arrayOutOfBounds(env, a4, a5, 1)) return NULL;
    GLint len = 0; glGetProgramiv((GLuint)a0, %(pname)s, &len);
    char *buf = (char *)calloc((size_t)(len > 0 ? len : 0) + 1, 1);
    if (!buf) { (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/OutOfMemoryError"), "%(fn)s"); return NULL; }
    jint *size = (*env)->GetIntArrayElements(env, a2, NULL);
    jint *type = size ? (*env)->GetIntArrayElements(env, a4, NULL) : NULL;
    jstring s = NULL;
    if (type) {
        %(fn)s((GLuint)a0, (GLuint)a1, len, NULL, (GLint *)(size + a3), (GLenum *)(type + a5), buf);
        s = (*env)->NewStringUTF(env, buf);
    }
    if (type) (*env)->ReleaseIntArrayElements(env, a4, type, 0);
    if (size) (*env)->ReleaseIntArrayElements(env, a2, size, 0);
    free(buf); return s;""" % {"fn": fn, "pname": max_length_pname}

HANDWRITTEN[("glGetActiveUniform", "(II[II[II)Ljava/lang/String;")] = \
    _active_variable_query("glGetActiveUniform", "GL_ACTIVE_UNIFORM_MAX_LENGTH")
HANDWRITTEN[("glGetActiveAttrib", "(II[II[II)Ljava/lang/String;")] = \
    _active_variable_query("glGetActiveAttrib", "GL_ACTIVE_ATTRIBUTE_MAX_LENGTH")

def gen_method(cls, ret, name, jparams, desc):
    """Return (java_decl, c_func or None). None c_func => Java stub throwing."""
    jni_name = "Java_android_opengl_%s_%s__%s" % (cls, name, mangle(desc))
    args = ", ".join("%s a%d" % (JNI_T[t], i) for i, t in enumerate(jparams))
    head = "JNIEXPORT %s JNICALL %s(JNIEnv *env, jclass cls%s)" % (C_RET.get(ret, "jobject"), jni_name, (", " + args) if args else "")
    java_sig = "%s %s(%s)" % (ret, name, ", ".join("%s a%d" % (t, i) for i, t in enumerate(jparams)))

    hw = HANDWRITTEN.get((name, desc))
    if hw is not None:
        return "    public static native %s;" % java_sig, "%s\n{%s\n}\n" % (head, hw)

    proto = c_protos.get(name)
    if proto is None or ret not in C_RET:
        return "    public static %s { throw new UnsupportedOperationException(\"macTAK GLES shim: %s %s\"); }" % (java_sig, name, desc), None
    cret, cparams = proto

    # collapse Java params into C args
    bail = "return;" if ret == "void" else "return 0;"
    canon = canonical_indices(jparams)
    # a pin after an earlier one failed would call JNI with an exception pending
    pending = "!(*env)->ExceptionCheck(env)"
    cargs, checks, pre, post, i = [], [], [], [], 0
    while i < len(jparams):
        t = jparams[i]
        if t in ARR_ELEM and i + 1 < len(jparams) and jparams[i + 1] == "int":
            fn, jt = ARR_ELEM[t]
            needed = NEEDED.get(name, {}).get(canon[i], "1")
            checks.append("    if (arrayOutOfBounds(env, a%d, a%d, %s)) %s" % (i, i + 1, needed, bail))
            pre.append("    %s *p%d = a%d && %s ? (*env)->Get%sArrayElements(env, a%d, NULL) : NULL;" % (jt, i, i, pending, fn, i))
            post.append("    if (p%d) (*env)->Release%sArrayElements(env, a%d, p%d, 0);" % (i, fn, i, i))
            cargs.append("(p%d ? p%d + a%d : NULL)" % (i, i, i + 1)); i += 2; continue
        if t in BUFFER_ELEM and name in RETAINED_POINTER_FUNCS:
            pre.append("    void *p%d = bufferDirect(env, a%d);" % (i, i))
            cargs.append("p%d" % i); i += 1; continue
        if t in BUFFER_ELEM:
            needed = buffer_needed_bytes(name, t, canon[i], canon)
            pre.append("    BufRef b%d; void *p%d = bufferAcquire(env, a%d, %s, &b%d);" % (i, i, i, needed, i))
            post.append("    bufferRelease(env, &b%d);" % i)
            cargs.append("p%d" % i); i += 1; continue
        if t == "java.lang.String":
            pre.append("    const char *p%d = a%d && %s ? (*env)->GetStringUTFChars(env, a%d, NULL) : NULL;" % (i, i, pending, i))
            post.append("    if (p%d) (*env)->ReleaseStringUTFChars(env, a%d, p%d);" % (i, i, i))
            cargs.append("p%d" % i); i += 1; continue
        if t in ("int", "float", "boolean", "long", "byte"):
            cargs.append(("a%d", i)); i += 1; continue
        return "    public static %s { throw new UnsupportedOperationException(\"macTAK GLES shim: %s %s\"); }" % (java_sig, name, desc), None

    if len(cargs) != len(cparams):
        return "    public static %s { throw new UnsupportedOperationException(\"macTAK GLES shim: %s %s (shape)\"); }" % (java_sig, name, desc), None

    # Java int where C wants a pointer = buffer offset (glDrawElements, glVertexAttribPointer, PBO variants)
    final = []
    for a, ct in zip(cargs, cparams):
        if isinstance(a, tuple):
            idx = a[1]
            if "*" in ct and jparams[idx] != "int":
                # Android's `byte name` overloads (glGetTransformFeedbackVarying):
                # a byte is no offset, and Android throws for them too
                return "    public static %s { throw new UnsupportedOperationException(\"macTAK GLES shim: %s %s (deprecated)\"); }" % (java_sig, name, desc), None
            if "*" in ct:
                final.append("(%s)(intptr_t)a%d" % (ct, idx))
            else:
                final.append("(%s)a%d" % (ct.replace("const ", ""), idx))
        else:
            # pointer params: strip const so out-params (char*, void*) accept our void*/const char*
            final.append("(%s)(uintptr_t)%s" % (ct, a) if "*" in ct else "(%s)%s" % (ct, a))
    call = "%s(%s)" % (name, ", ".join(final))
    # every check runs before any array is pinned, so a throw leaks nothing
    body = "\n".join(checks + pre)
    # Attribute-index entry points: Android drivers quietly ignore index -1
    # (an inactive attribute); ANGLE raises GL_INVALID_VALUE. Match Android.
    if name in ATTRIB_INDEX_FUNCS:
        body = "    if (a0 < 0) { attribMinusOne(env, \"%s\"); return; }\n" % name + body
    # Integer-typed shader attributes must be fed with glVertexAttribIPointer;
    # the engine uses glVertexAttribPointer everywhere (Android tolerates it,
    # Metal rejects the pipeline). Redirect when the bound program says so.
    if name == "glVertexAttribPointer":
        call = ("(attribIsInteger((GLuint)a0) ? glVertexAttribIPointer((GLuint)a0, (GLint)a1, signedTwin((GLenum)a2), (GLsizei)a4, %s)"
                " : %s)") % (final[5], call)
    # glUniform1ui on a sampler/int uniform is GL_INVALID_OPERATION in ES 3.0
    # (Android drivers accept it; the engine does it for texture units).
    if name == "glUniform1ui":
        call = "(uniformIsUnsigned((GLint)a0) ? glUniform1ui((GLint)a0, (GLuint)a1) : glUniform1i((GLint)a0, (GLint)a1))"
    # A pin or Buffer that failed leaves an exception pending: skip GL (which
    # would get a NULL or short pointer) and release what was pinned.
    lines = ["    %s r = 0;" % C_RET[ret]] if ret != "void" else []
    if body:
        lines.append(body)
    if pre:
        lines.append("    if ((*env)->ExceptionCheck(env)) goto release;")
    lines.append("    %s;" % call if ret == "void" else "    r = (%s)%s;" % (C_RET[ret], call))
    if pre:
        lines.append("release:" if post else "release: ;")
    lines += post
    if ret != "void":
        lines.append("    return r;")
    return "    public static native %s;" % java_sig, "%s\n{\n%s\n}\n" % (head, "\n".join(lines))

C_HEADER = """/* GENERATED by dev/g2/gen-gles-shim.py — do not edit.
 * android.opengl.GLES20/GLES30 for macOS: JNI forwards to the GL ES entry
 * points of the libGLESv2 linked into libtakenginejni (ANGLE). Android's
 * Buffer convention: pointer = direct address + position * element size. */
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <GLES3/gl3.h>

static jclass    cls_Buffer, cls_ByteBuffer, cls_ShortBuffer, cls_CharBuffer, cls_IntBuffer, cls_FloatBuffer,
                 cls_LongBuffer;
static jmethodID mid_position, mid_remaining, mid_isDirect, mid_hasArray, mid_array, mid_arrayOffset;

static void initBuffer(JNIEnv *env)
{
    if (cls_Buffer) return;
#define GC(var, name) var = (*env)->NewGlobalRef(env, (*env)->FindClass(env, name))
    GC(cls_Buffer, "java/nio/Buffer"); GC(cls_ByteBuffer, "java/nio/ByteBuffer");
    GC(cls_ShortBuffer, "java/nio/ShortBuffer"); GC(cls_CharBuffer, "java/nio/CharBuffer");
    GC(cls_IntBuffer, "java/nio/IntBuffer"); GC(cls_FloatBuffer, "java/nio/FloatBuffer");
    GC(cls_LongBuffer, "java/nio/LongBuffer");
#undef GC
    mid_position = (*env)->GetMethodID(env, cls_Buffer, "position", "()I");
    mid_remaining = (*env)->GetMethodID(env, cls_Buffer, "remaining", "()I");
    mid_isDirect = (*env)->GetMethodID(env, cls_Buffer, "isDirect", "()Z");
    mid_hasArray = (*env)->GetMethodID(env, cls_Buffer, "hasArray", "()Z");
    mid_array = (*env)->GetMethodID(env, cls_Buffer, "array", "()Ljava/lang/Object;");
    mid_arrayOffset = (*env)->GetMethodID(env, cls_Buffer, "arrayOffset", "()I");
}

static void throwIllegalArgument(JNIEnv *env, const char *msg)
{
    (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/IllegalArgumentException"), msg);
}

/* The element type of a Buffer: its size, and which JNI calls pin its
 * backing array. java.nio has seven Buffer types; DoubleBuffer is the one
 * left when the others don't match. */
typedef enum { BUF_BYTE, BUF_SHORT, BUF_CHAR, BUF_INT, BUF_FLOAT, BUF_LONG, BUF_DOUBLE } BufKind;
static const size_t bufKindSize[] = { 1, 2, 2, 4, 4, 8, 8 };

static BufKind bufferKind(JNIEnv *env, jobject buf)
{
    if ((*env)->IsInstanceOf(env, buf, cls_ByteBuffer)) return BUF_BYTE;
    if ((*env)->IsInstanceOf(env, buf, cls_ShortBuffer)) return BUF_SHORT;
    if ((*env)->IsInstanceOf(env, buf, cls_CharBuffer)) return BUF_CHAR;
    if ((*env)->IsInstanceOf(env, buf, cls_IntBuffer)) return BUF_INT;
    if ((*env)->IsInstanceOf(env, buf, cls_FloatBuffer)) return BUF_FLOAT;
    if ((*env)->IsInstanceOf(env, buf, cls_LongBuffer)) return BUF_LONG;
    return BUF_DOUBLE;
}

/* A Buffer argument: direct => its address; array-backed => pinned backing
 * array (copied back on release, so out-params work). Android semantics:
 * pointer = base + position * element size. */
typedef struct { jarray arr; void *elems; BufKind kind; } BufRef;

/* Android's check on a Buffer argument (issue 351): throw
 * IllegalArgumentException when fewer bytes remain from the position than
 * the call reads or writes. remaining() counts elements; neededBytes is the
 * call's count times the element size, so a Buffer of any type compares in
 * the same unit. */
static int bufferTooShort(JNIEnv *env, jobject buf, BufKind kind, jlong neededBytes)
{
    jlong remainingBytes = (jlong)(*env)->CallIntMethod(env, buf, mid_remaining) * (jlong)bufKindSize[kind];
    if (remainingBytes >= neededBytes) return 0;
    throwIllegalArgument(env, "remaining() < needed");
    return 1;
}

/* NULL with an exception pending when the Buffer is too short or has no
 * memory GL can reach; the wrapper then skips the GL call. */
static void *bufferAcquire(JNIEnv *env, jobject buf, jlong neededBytes, BufRef *ref)
{
    ref->arr = NULL; ref->elems = NULL; ref->kind = BUF_BYTE;
    if (!buf || (*env)->ExceptionCheck(env)) return NULL;
    initBuffer(env);
    BufKind kind = bufferKind(env, buf);
    if (bufferTooShort(env, buf, kind, neededBytes)) return NULL;
    size_t pos = (size_t)(*env)->CallIntMethod(env, buf, mid_position);
    if ((*env)->CallBooleanMethod(env, buf, mid_isDirect)) {
        char *base = (char *)(*env)->GetDirectBufferAddress(env, buf);
        return base ? base + pos * bufKindSize[kind] : NULL;
    }
    if (!(*env)->CallBooleanMethod(env, buf, mid_hasArray)) {
        throwIllegalArgument(env, "macTAK GLES shim: Buffer is neither direct nor array-backed");
        return NULL;
    }
    size_t off = (size_t)(*env)->CallIntMethod(env, buf, mid_arrayOffset);
    ref->arr = (jarray)(*env)->CallObjectMethod(env, buf, mid_array);
    ref->kind = kind;
    switch (kind) {
        case BUF_BYTE: ref->elems = (*env)->GetByteArrayElements(env, (jbyteArray)ref->arr, NULL); break;
        case BUF_SHORT: ref->elems = (*env)->GetShortArrayElements(env, (jshortArray)ref->arr, NULL); break;
        case BUF_CHAR: ref->elems = (*env)->GetCharArrayElements(env, (jcharArray)ref->arr, NULL); break;
        case BUF_INT: ref->elems = (*env)->GetIntArrayElements(env, (jintArray)ref->arr, NULL); break;
        case BUF_FLOAT: ref->elems = (*env)->GetFloatArrayElements(env, (jfloatArray)ref->arr, NULL); break;
        case BUF_LONG: ref->elems = (*env)->GetLongArrayElements(env, (jlongArray)ref->arr, NULL); break;
        case BUF_DOUBLE: ref->elems = (*env)->GetDoubleArrayElements(env, (jdoubleArray)ref->arr, NULL); break;
    }
    return ref->elems ? (char *)ref->elems + (off + pos) * bufKindSize[kind] : NULL;
}

/* A Buffer whose pointer GL keeps after the call returns (vertex attribute
 * arrays). Only a direct Buffer has a stable address: bufferAcquire's copy
 * of a backing array is freed by bufferRelease, which would leave GL a
 * dangling pointer at draw time. Android throws IllegalArgumentException
 * for a non-direct Buffer here; so does this. */
static void *bufferDirect(JNIEnv *env, jobject buf)
{
    if (!buf) return NULL;
    initBuffer(env);
    if (!(*env)->CallBooleanMethod(env, buf, mid_isDirect)) {
        throwIllegalArgument(env, "Must use a native order direct Buffer");
        return NULL;
    }
    size_t pos = (size_t)(*env)->CallIntMethod(env, buf, mid_position);
    char *base = (char *)(*env)->GetDirectBufferAddress(env, buf);
    return base ? base + pos * bufKindSize[bufferKind(env, buf)] : NULL;
}

static void bufferRelease(JNIEnv *env, BufRef *ref)
{
    if (!ref->arr || !ref->elems) return;
    switch (ref->kind) {
        case BUF_BYTE: (*env)->ReleaseByteArrayElements(env, (jbyteArray)ref->arr, (jbyte *)ref->elems, 0); break;
        case BUF_SHORT: (*env)->ReleaseShortArrayElements(env, (jshortArray)ref->arr, (jshort *)ref->elems, 0); break;
        case BUF_CHAR: (*env)->ReleaseCharArrayElements(env, (jcharArray)ref->arr, (jchar *)ref->elems, 0); break;
        case BUF_INT: (*env)->ReleaseIntArrayElements(env, (jintArray)ref->arr, (jint *)ref->elems, 0); break;
        case BUF_FLOAT: (*env)->ReleaseFloatArrayElements(env, (jfloatArray)ref->arr, (jfloat *)ref->elems, 0); break;
        case BUF_LONG: (*env)->ReleaseLongArrayElements(env, (jlongArray)ref->arr, (jlong *)ref->elems, 0); break;
        case BUF_DOUBLE: (*env)->ReleaseDoubleArrayElements(env, (jdoubleArray)ref->arr, (jdouble *)ref->elems, 0); break;
    }
    (*env)->DeleteLocalRef(env, ref->arr);
    ref->arr = NULL; ref->elems = NULL;
}

/* Android's check on a Java (array, offset) pair (issue 133): throw
 * IllegalArgumentException, with Android's messages, when offset < 0 or
 * length - offset < needed. A null array is left to the call, as before. */
static int arrayOutOfBounds(JNIEnv *env, jarray arr, jint offset, jlong needed)
{
    const char *msg = NULL;
    if (!arr) return 0;
    if (offset < 0) msg = "offset < 0";
    else if ((jlong)(*env)->GetArrayLength(env, arr) - offset < needed) msg = "length - offset < needed";
    if (!msg) return 0;
    throwIllegalArgument(env, msg);
    return 1;
}

/* How many values glGetUniform*v writes for `location` of `program`: the
 * component count of the uniform's type (16 for a mat4, 4 for a uvec4).
 * Array elements are taken as consecutive locations from the array's
 * base. 1 when nothing matches: GL then raises an error and writes nothing. */
static jlong uniformComponents(GLenum type)
{
    switch (type) {
        case GL_FLOAT_VEC2: case GL_INT_VEC2: case GL_UNSIGNED_INT_VEC2: case GL_BOOL_VEC2: return 2;
        case GL_FLOAT_VEC3: case GL_INT_VEC3: case GL_UNSIGNED_INT_VEC3: case GL_BOOL_VEC3: return 3;
        case GL_FLOAT_VEC4: case GL_INT_VEC4: case GL_UNSIGNED_INT_VEC4: case GL_BOOL_VEC4: case GL_FLOAT_MAT2: return 4;
        case GL_FLOAT_MAT2x3: case GL_FLOAT_MAT3x2: return 6;
        case GL_FLOAT_MAT2x4: case GL_FLOAT_MAT4x2: return 8;
        case GL_FLOAT_MAT3: return 9;
        case GL_FLOAT_MAT3x4: case GL_FLOAT_MAT4x3: return 12;
        case GL_FLOAT_MAT4: return 16;
        default: return 1;   /* scalars and samplers */
    }
}

static jlong uniformNeededCount(GLuint program, GLint location)
{
    GLint count = 0;
    if (location < 0 || !glIsProgram(program)) return 1;
    glGetProgramiv(program, GL_ACTIVE_UNIFORMS, &count);
    for (GLint u = 0; u < count; u++) {
        char name[256]; GLint size = 0; GLenum type = 0;
        glGetActiveUniform(program, (GLuint)u, sizeof name, NULL, &size, &type, name);
        char *br = strchr(name, '[');          /* arrays report "name[0]" */
        if (br) *br = '\\0';
        GLint base = glGetUniformLocation(program, name);
        if (base >= 0 && location >= base && location < base + (size > 0 ? size : 1)) return uniformComponents(type);
    }
    return 1;
}

/* glGetActiveUniformBlockiv writes one value, or for
 * GL_UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES one per active uniform in the block. */
static jlong uniformBlockNeededCount(GLuint program, GLuint block, GLenum pname)
{
    GLint n = 0;
    if (pname != GL_UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES) return 1;
    glGetActiveUniformBlockiv(program, block, GL_UNIFORM_BLOCK_ACTIVE_UNIFORMS, &n);
    return n;
}

/* The major version of the current context: GL_VERSION reads "OpenGL ES N.M ...". */
static int glesMajorVersion(void)
{
    const char *v = (const char *)glGetString(GL_VERSION);
    return (v && !strncmp(v, "OpenGL ES ", 10)) ? v[10] - '0' : 0;
}

static jlong pixelStore(GLenum pname)
{
    GLint v = 0;
    glGetIntegerv(pname, &v);
    return v;
}

/* Bytes per pixel of a client-side (format, type); 0 for a pair the shim
 * doesn't know, which then goes unchecked. */
static jlong pixelSize(GLenum format, GLenum type)
{
    jlong components, size;
    switch (type) {
        case GL_UNSIGNED_SHORT_5_6_5: case GL_UNSIGNED_SHORT_4_4_4_4: case GL_UNSIGNED_SHORT_5_5_5_1: return 2;
        case GL_UNSIGNED_INT_2_10_10_10_REV: case GL_UNSIGNED_INT_10F_11F_11F_REV:
        case GL_UNSIGNED_INT_5_9_9_9_REV: case GL_UNSIGNED_INT_24_8: return 4;
        case GL_FLOAT_32_UNSIGNED_INT_24_8_REV: return 8;
        case GL_UNSIGNED_BYTE: case GL_BYTE: size = 1; break;
        case GL_UNSIGNED_SHORT: case GL_SHORT: case GL_HALF_FLOAT: size = 2; break;
        case GL_UNSIGNED_INT: case GL_INT: case GL_FLOAT: size = 4; break;
        default: return 0;
    }
    switch (format) {
        case GL_RED: case GL_RED_INTEGER: case GL_ALPHA: case GL_LUMINANCE: case GL_DEPTH_COMPONENT: components = 1; break;
        case GL_RG: case GL_RG_INTEGER: case GL_LUMINANCE_ALPHA: components = 2; break;
        case GL_RGB: case GL_RGB_INTEGER: components = 3; break;
        case GL_RGBA: case GL_RGBA_INTEGER: components = 4; break;
        default: return 0;
    }
    return components * size;
}

/* Bytes a pixel transfer reads (unpack: glTex*Image*) or writes (pack:
 * glReadPixels) in client memory, by ES 3.0 §3.7.1 and §4.3.2: each row
 * padded to the alignment, the row length, image height and skips from the
 * pixel store state, the last row unpadded. depth 0 is a 2D transfer, which
 * ignores the image parameters. 0 (no check) when a pixel buffer object is
 * bound, because the pointer is then an offset into it, or when the
 * (format, type) pair is unknown. */
static jlong pixelBytes(int pack, GLsizei width, GLsizei height, GLsizei depth, GLenum format, GLenum type)
{
    jlong bpp = pixelSize(format, type);
    if (bpp == 0 || width <= 0 || height <= 0 || depth < 0) return 0;
    int es3 = glesMajorVersion() >= 3;
    if (es3 && pixelStore(pack ? GL_PIXEL_PACK_BUFFER_BINDING : GL_PIXEL_UNPACK_BUFFER_BINDING) != 0) return 0;
    jlong align = pixelStore(pack ? GL_PACK_ALIGNMENT : GL_UNPACK_ALIGNMENT);
    jlong rowLength = es3 ? pixelStore(pack ? GL_PACK_ROW_LENGTH : GL_UNPACK_ROW_LENGTH) : 0;
    jlong skipPixels = es3 ? pixelStore(pack ? GL_PACK_SKIP_PIXELS : GL_UNPACK_SKIP_PIXELS) : 0;
    jlong skipRows = es3 ? pixelStore(pack ? GL_PACK_SKIP_ROWS : GL_UNPACK_SKIP_ROWS) : 0;
    jlong imageHeight = es3 && depth > 0 ? pixelStore(GL_UNPACK_IMAGE_HEIGHT) : 0;
    jlong skipImages = es3 && depth > 0 ? pixelStore(GL_UNPACK_SKIP_IMAGES) : 0;
    if (align < 1) align = 1;
    jlong rowStride = ((rowLength > 0 ? rowLength : width) * bpp + align - 1) / align * align;
    jlong imageStride = rowStride * (imageHeight > 0 ? imageHeight : height);
    jlong images = depth > 0 ? depth : 1;
    return skipImages * imageStride + skipRows * rowStride + skipPixels * bpp
         + (images - 1) * imageStride + (jlong)(height - 1) * rowStride + (jlong)width * bpp;
}

/* Bytes glDrawElements* reads from client memory for `count` indices; 0 (no
 * check) when an element array buffer is bound, because the pointer is then
 * an offset into it. */
static jlong indexBytes(GLsizei count, GLenum type)
{
    if (count <= 0 || pixelStore(GL_ELEMENT_ARRAY_BUFFER_BINDING) != 0) return 0;
    switch (type) {
        case GL_UNSIGNED_BYTE: return count;
        case GL_UNSIGNED_SHORT: return (jlong)count * 2;
        case GL_UNSIGNED_INT: return (jlong)count * 4;
        default: return 0;
    }
}

/* How many values a glGet*v query writes, as Android's getNeededCount has
 * it for the multi-valued ES 2.0/3.0 pnames; every other pname writes one. */
static jlong getNeededCount(GLenum pname)
{
    GLint n = 0;
    switch (pname) {
        case GL_ALIASED_LINE_WIDTH_RANGE: case GL_ALIASED_POINT_SIZE_RANGE:
        case GL_DEPTH_RANGE: case GL_MAX_VIEWPORT_DIMS:
            return 2;
        case GL_BLEND_COLOR: case GL_COLOR_CLEAR_VALUE: case GL_COLOR_WRITEMASK:
        case GL_SCISSOR_BOX: case GL_VIEWPORT:
            return 4;
        case GL_COMPRESSED_TEXTURE_FORMATS:
            glGetIntegerv(GL_NUM_COMPRESSED_TEXTURE_FORMATS, &n); return n;
        case GL_SHADER_BINARY_FORMATS:
            glGetIntegerv(GL_NUM_SHADER_BINARY_FORMATS, &n); return n;
        case GL_PROGRAM_BINARY_FORMATS:
            glGetIntegerv(GL_NUM_PROGRAM_BINARY_FORMATS, &n); return n;
        default:
            return 1;
    }
}

/* MACTAK_GL_DEBUG set: name the Java call site that used attribute -1 (once per entry point). */
static void attribMinusOne(JNIEnv *env, const char *fn)
{
    static const char *seen[32]; static int nseen;
    const char *dbg = getenv("MACTAK_GL_DEBUG");
    if (!dbg || !*dbg || !strcmp(dbg, "0")) return;
    for (int i = 0; i < nseen; i++) if (!strcmp(seen[i], fn)) return;
    if (nseen < 32) seen[nseen++] = fn;
    fprintf(stderr, "mactak_gles: %s(-1) ignored (inactive attribute); Java call site:\\n", fn);
    jclass thread = (*env)->FindClass(env, "java/lang/Thread");
    jmethodID dump = thread ? (*env)->GetStaticMethodID(env, thread, "dumpStack", "()V") : NULL;
    if (dump) (*env)->CallStaticVoidMethod(env, thread, dump);
    else (*env)->ExceptionClear(env);   /* debug aid must not leave an exception pending */
}

/* ANGLE's Metal backend refuses unsigned vertex formats for signed `int`
 * attributes (Metal signedness rule; GLES allows it). The engine feeds
 * `in int` attributes with GL_UNSIGNED_BYTE/INT data, so hand Metal the
 * signed twin — correct for values below the sign bit (stipple factors,
 * pattern bitmasks that are already GL_INT). */
static GLenum signedTwin(GLenum type)
{
    switch (type) {
        case GL_UNSIGNED_BYTE: return GL_BYTE;
        case GL_UNSIGNED_SHORT: return GL_SHORT;
        case GL_UNSIGNED_INT: return GL_INT;
        default: return type;
    }
}

/* Per-program type caches for the two redirects below. Keyed on GL program
 * ids, which GL reuses after glDeleteProgram — so that entry point evicts. */
static struct { GLuint prog; GLint loc; int isuint; } uniformCache[256];
static int nUniformCache;
static struct { GLuint prog, idx; int isint; } attribCache[256];
static int nAttribCache;

static void forgetProgram(GLuint prog)
{
    int j = 0;
    for (int i = 0; i < nUniformCache; i++) if (uniformCache[i].prog != prog) uniformCache[j++] = uniformCache[i];
    nUniformCache = j;
    j = 0;
    for (int i = 0; i < nAttribCache; i++) if (attribCache[i].prog != prog) attribCache[j++] = attribCache[i];
    nAttribCache = j;
}

/* Is uniform `location` of the current program a uint/uvec? (cached per program/location) */
static int uniformIsUnsigned(GLint location)
{
    GLint prog = 0;
    glGetIntegerv(GL_CURRENT_PROGRAM, &prog);
    if (prog <= 0 || location < 0) return 0;
    for (int i = 0; i < nUniformCache; i++)
        if (uniformCache[i].prog == (GLuint)prog && uniformCache[i].loc == location) return uniformCache[i].isuint;
    int isuint = 0;
    GLint count = 0;
    glGetProgramiv((GLuint)prog, GL_ACTIVE_UNIFORMS, &count);
    for (GLint u = 0; u < count; u++) {
        char name[256]; GLint size = 0; GLenum type = 0;
        glGetActiveUniform((GLuint)prog, (GLuint)u, sizeof name, NULL, &size, &type, name);
        char *br = strchr(name, '[');          /* arrays report "name[0]" */
        if (br) *br = '\\0';
        if (glGetUniformLocation((GLuint)prog, name) != location) continue;
        isuint = (type == GL_UNSIGNED_INT || type == GL_UNSIGNED_INT_VEC2 || type == GL_UNSIGNED_INT_VEC3 || type == GL_UNSIGNED_INT_VEC4);
        break;
    }
    if (nUniformCache < 256) { uniformCache[nUniformCache].prog = (GLuint)prog; uniformCache[nUniformCache].loc = location; uniformCache[nUniformCache].isuint = isuint; nUniformCache++; }
    return isuint;
}

/* Is attribute `index` of the current program integer-typed? (cached per program/index) */
static int attribIsInteger(GLuint index)
{
    GLint prog = 0;
    glGetIntegerv(GL_CURRENT_PROGRAM, &prog);
    if (prog <= 0) return 0;
    for (int i = 0; i < nAttribCache; i++)
        if (attribCache[i].prog == (GLuint)prog && attribCache[i].idx == index) return attribCache[i].isint;
    int isint = 0;
    GLint count = 0;
    glGetProgramiv((GLuint)prog, GL_ACTIVE_ATTRIBUTES, &count);
    for (GLint a = 0; a < count; a++) {
        char name[256]; GLint size = 0; GLenum type = 0;
        glGetActiveAttrib((GLuint)prog, (GLuint)a, sizeof name, NULL, &size, &type, name);
        if (glGetAttribLocation((GLuint)prog, name) != (GLint)index) continue;
        isint = (type == GL_INT || type == GL_INT_VEC2 || type == GL_INT_VEC3 || type == GL_INT_VEC4 ||
                 type == GL_UNSIGNED_INT || type == GL_UNSIGNED_INT_VEC2 || type == GL_UNSIGNED_INT_VEC3 || type == GL_UNSIGNED_INT_VEC4);
        break;
    }
    if (nAttribCache < 256) { attribCache[nAttribCache].prog = (GLuint)prog; attribCache[nAttribCache].idx = index; attribCache[nAttribCache].isint = isint; nAttribCache++; }
    const char *dbg = getenv("MACTAK_GL_DEBUG");
    if (dbg && atoi(dbg) >= 2)
        fprintf(stderr, "mactak_gles: program %d attrib %u integer=%d (active=%d)\\n", prog, index, isint, count);
    return isint;
}

"""

java_files = {}
c_parts = [C_HEADER]
for cls, parent in (("GLES20", None), ("GLES30", "GLES20")):
    consts, methods = javap("android.opengl." + cls)
    lines = ["package android.opengl;", "",
             "/** GENERATED by dev/g2/gen-gles-shim.py from the Android API surface; bodies in dev/g2/jni-extra/mactak_gles.c (JNI → ANGLE). */",
             "public class %s%s {" % (cls, (" extends " + parent) if parent else ""),
             "    protected %s() { }" % cls, ""]
    for n, v in consts:
        lines.append("    public static final int %s = %d;" % (n, v))
    lines.append("")
    for ret, name, jparams, desc in methods:
        jdecl, cfunc = gen_method(cls, ret, name, jparams, desc)
        lines.append(jdecl)
        if cfunc:
            c_parts.append(cfunc)
    lines.append("}")
    java_files[cls] = "\n".join(lines) + "\n"

out = Path(JAVA_OUT)
out.mkdir(parents=True, exist_ok=True)
for cls, text in java_files.items():
    (out / (cls + ".java")).write_text(text)
Path(C_OUT).write_text("\n".join(c_parts))

stub = ["/* GENERATED by dev/g2/gen-gles-shim.py from GLES3/gl3.h: no-op libGLESv2 for",
        " * MACTAK_GLES=stub builds. Every entry point the engine or the JNI shim can",
        " * reference resolves here; nothing renders. ANGLE replaces it at runtime. */",
        "#include <stddef.h>", "#include <GLES3/gl3.h>", ""]
for name in sorted(c_protos):
    ret, cparams = c_protos[name]
    params = ", ".join("%s a%d" % (t, i) for i, t in enumerate(cparams)) or "void"
    body = "{ }" if ret == "void" else "{ return (%s)0; }" % ret
    stub.append("%s GL_APIENTRY %s(%s) %s" % (ret, name, params, body))
Path(STUB_OUT).write_text("\n".join(stub) + "\n")

unused = sorted(set((f, k) for f, ks in NEEDED_BYTES.items() for k in ks) - NEEDED_BYTES_USED)
if unused:
    sys.exit("gen-gles-shim: NEEDED_BYTES entries on no java.nio.Buffer parameter: %s" % unused)

n_native = sum(p.startswith("JNIEXPORT") for p in c_parts)
n_stub = sum(t.count("UnsupportedOperationException") for t in java_files.values())
print("gen-gles-shim: %d native, %d unsupported stubs, %d no-op GLES entry points" % (n_native, n_stub, len(c_protos)))
