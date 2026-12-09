package mactak.render;

import android.opengl.GLES20;
import android.opengl.GLES30;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;

/**
 * Assertions for the Buffer contract of the generated GLES shim
 * ({@code dev/g2/jni-extra/mactak_gles.c}), run by
 * {@code dev/g2/render/test/gles-shim.sh} on the ANGLE-linked engine.
 *
 * <p>{@code glVertexAttribPointer} and {@code glVertexAttribIPointer} hand GL
 * a pointer it keeps until the draw call. Android therefore accepts only a
 * direct {@code Buffer} there and throws {@code IllegalArgumentException}
 * for anything else. An array-backed buffer has no stable address: the shim
 * can only pass a temporary copy, which is freed when the call returns.
 * Calls that consume their data before returning ({@code glBufferData})
 * take either kind.
 *
 * <p>Entry points that take a Java array and an offset throw
 * {@code IllegalArgumentException} on Android when the offset is negative or
 * the array is too short from the offset for the count the call needs
 * (issue 133). The out-of-bounds cases below are all reads, so a shim
 * without the checks reads past the array rather than writing into the
 * heap, and the canary fails cleanly instead of corrupting the JVM.
 *
 * <p>The Buffer overloads throw the same way when {@code remaining()} is
 * short of what the call reads or writes (issue 351). Those cases use a
 * direct buffer larger than its limit, so a shim without the check reads
 * or writes the slack past the limit, still inside the allocation.
 *
 * <p>Exit: 0 PASS, 1 FAIL, 2 usage, 3 EGL init failed.
 */
public final class GlesShimSelfTest {

    private static int failures = 0;

    private GlesShimSelfTest() { }

    private static void check(boolean cond, String what) {
        System.out.println((cond ? "PASS: " : "FAIL: ") + what);
        if (!cond) failures++;
    }

    /** True when {@code call} throws IllegalArgumentException. */
    private static boolean rejects(Runnable call) {
        try {
            call.run();
            return false;
        } catch (IllegalArgumentException expected) {
            return true;
        }
    }

    /** True when {@code call} throws UnsupportedOperationException. */
    private static boolean unsupported(Runnable call) {
        try {
            call.run();
            return false;
        } catch (UnsupportedOperationException expected) {
            return true;
        }
    }

    /**
     * A direct buffer of {@code capacity} bytes with its limit at
     * {@code limit} bytes: the bytes past the limit are slack, so a shim
     * without the remaining() check reads or writes there instead of past
     * the allocation.
     */
    private static ByteBuffer window(int capacity, int limit) {
        ByteBuffer b = ByteBuffer.allocateDirect(capacity).order(ByteOrder.nativeOrder());
        b.limit(limit);
        return b;
    }

    private static int bufferSize() {
        int[] size = new int[1];
        GLES20.glGetBufferParameteriv(GLES20.GL_ARRAY_BUFFER, GLES20.GL_BUFFER_SIZE, size, 0);
        return size[0];
    }

    private static int program(String vertex, String fragment) {
        int prog = GLES20.glCreateProgram();
        for (int[] s : new int[][] { { GLES20.GL_VERTEX_SHADER, 0 }, { GLES20.GL_FRAGMENT_SHADER, 1 } }) {
            int sh = GLES20.glCreateShader(s[0]);
            GLES20.glShaderSource(sh, s[1] == 0 ? vertex : fragment);
            GLES20.glCompileShader(sh);
            GLES20.glAttachShader(prog, sh);
            GLES20.glDeleteShader(sh);
        }
        GLES20.glLinkProgram(prog);
        return prog;
    }

    /**
     * Issue 351: Android's remaining() checks on the Buffer overloads, and
     * the related shim findings. Element counts come from the call; a Buffer
     * of any type is measured in bytes.
     */
    private static void bufferBounds() {
        check(rejects(() -> GLES20.glUniform4fv(0, 1, window(64, 12).asFloatBuffer())),
                "glUniform4fv rejects a FloatBuffer with 3 floats remaining for count 1");
        check(rejects(() -> GLES20.glDeleteBuffers(2, window(64, 4).asIntBuffer())),
                "glDeleteBuffers rejects an IntBuffer with 1 name remaining for n = 2");
        check(rejects(() -> {
            FloatBuffer f = window(64, 32).asFloatBuffer();
            f.position(5);
            GLES20.glVertexAttrib4fv(0, f);
        }), "glVertexAttrib4fv counts from the position: 3 floats left of 8 is too few");

        final int[] vbo = new int[1];
        GLES20.glGenBuffers(1, vbo, 0);
        GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vbo[0]);
        GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, 4, null, GLES20.GL_STATIC_DRAW);
        check(rejects(() -> GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, 16, window(64, 8), GLES20.GL_STATIC_DRAW)),
                "glBufferData rejects 8 bytes remaining for size 16");
        check(rejects(() -> GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, 16,
                        ByteBuffer.wrap(new byte[16]).asReadOnlyBuffer(), GLES20.GL_STATIC_DRAW))
                        && bufferSize() == 4,
                "glBufferData with a Buffer GL can't reach throws and skips the GL call (size stays 4)");
        check(rejects(() -> GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, 4, window(64, 2).asCharBuffer(), GLES20.GL_STATIC_DRAW)),
                "glBufferData counts a CharBuffer in bytes: 1 char is too few for size 4");
        check(!rejects(() -> GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, 4, window(64, 4).asCharBuffer(), GLES20.GL_STATIC_DRAW))
                        && bufferSize() == 4,
                "glBufferData accepts a direct CharBuffer with 2 chars for size 4");
        GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, 0);
        GLES20.glDeleteBuffers(1, vbo, 0);

        check(rejects(() -> GLES20.glDrawElements(GLES20.GL_POINTS, 6, GLES20.GL_UNSIGNED_SHORT, window(64, 10).asShortBuffer())),
                "glDrawElements rejects 5 indices remaining for count 6");
        check(!rejects(() -> GLES20.glDrawElements(GLES20.GL_POINTS, 6, GLES20.GL_UNSIGNED_SHORT, window(64, 12).asShortBuffer())),
                "glDrawElements accepts exactly 6 indices");

        check(rejects(() -> GLES20.glReadPixels(0, 0, 2, 2, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, window(64, 15))),
                "glReadPixels rejects 15 bytes for 2x2 RGBA (needs 16)");
        check(!rejects(() -> GLES20.glReadPixels(0, 0, 2, 2, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, window(64, 16))),
                "glReadPixels accepts exactly 16 bytes for 2x2 RGBA");

        final int[] tex = new int[1];
        GLES20.glGenTextures(1, tex, 0);
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex[0]);
        check(rejects(() -> GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGB, 1, 2, 0,
                        GLES20.GL_RGB, GLES20.GL_UNSIGNED_BYTE, window(64, 6))),
                "glTexImage2D 1x2 RGB rejects 6 bytes (rows pad to the 4-byte unpack alignment: needs 7)");
        check(!rejects(() -> GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGB, 1, 2, 0,
                        GLES20.GL_RGB, GLES20.GL_UNSIGNED_BYTE, window(64, 7))),
                "glTexImage2D 1x2 RGB accepts 7 bytes");
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0);
        GLES20.glDeleteTextures(1, tex, 0);

        final java.nio.IntBuffer viewport = window(64, 20).asIntBuffer();
        viewport.position(1);
        check(!rejects(() -> GLES20.glGetIntegerv(GLES20.GL_VIEWPORT, viewport)) && viewport.get(4) == 16,
                "glGetIntegerv(GL_VIEWPORT) accepts an IntBuffer with 4 ints left from the position");
        final java.nio.IntBuffer name = java.nio.IntBuffer.allocate(1);
        check(!rejects(() -> GLES20.glGenBuffers(1, name)) && name.get(0) != 0,
                "glGenBuffers accepts an array-backed IntBuffer of 1");
        GLES20.glDeleteBuffers(1, name);

        final int prog = program("#version 300 es\nvoid main() { gl_Position = vec4(0.0); }\n",
                "#version 300 es\nprecision mediump float;\nuniform uvec4 u;\nout vec4 c;\nvoid main() { c = vec4(u); }\n");
        final int loc = GLES20.glGetUniformLocation(prog, "u");
        check(loc >= 0 && rejects(() -> GLES30.glGetUniformuiv(prog, loc, window(64, 4).asIntBuffer())),
                "glGetUniformuiv rejects 1 int remaining for a uvec4 (sized from the uniform's type)");
        check(loc >= 0 && !rejects(() -> GLES30.glGetUniformuiv(prog, loc, window(64, 16).asIntBuffer())),
                "glGetUniformuiv accepts 4 ints for a uvec4");
        GLES20.glDeleteProgram(prog);

        check(rejects(() -> GLES20.glGetActiveUniform(0, 0, new int[1], 1, new int[1], 0)),
                "glGetActiveUniform (String form) rejects a size offset past the array");
        check(unsupported(() -> GLES30.glGetTransformFeedbackVarying(0, 0, 0, null, null, null, (byte) 0)),
                "glGetTransformFeedbackVarying's byte overload throws UnsupportedOperationException");
        // Last: a shim without the null check dereferences NULL here and kills the JVM.
        check(rejects(() -> GLES20.glGetActiveAttrib(0, 0, null, 0, new int[1], 0)),
                "glGetActiveAttrib (String form) rejects a null size array");
    }

    public static void main(String[] args) {
        java.util.List<String> libs = new java.util.ArrayList<>();
        String egl = null, gles = null;
        for (int i = 0; i + 1 < args.length; i += 2) {
            switch (args[i]) {
                case "--lib": libs.add(args[i + 1]); break;
                case "--egl": egl = args[i + 1]; break;
                case "--gles": gles = args[i + 1]; break;
                default: libs.clear();
            }
        }
        if (libs.isEmpty() || egl == null || gles == null || args.length % 2 != 0) {
            System.err.println("usage: GlesShimSelfTest --lib PATH [--lib PATH ...] --egl PATH --gles PATH");
            System.exit(2);
        }
        for (String lib : libs) System.load(lib);
        if (!NativeEgl.init(egl, gles, 16, 16) || !NativeEgl.makeCurrent()) {
            System.err.println("gles-shim-canary: EGL init failed: " + NativeEgl.getString(NativeEgl.STR_LAST_ERROR));
            System.exit(3);
        }

        final FloatBuffer direct = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder()).asFloatBuffer();
        final FloatBuffer heap = FloatBuffer.wrap(new float[4]);

        check(rejects(() -> GLES20.glVertexAttribPointer(0, 2, GLES20.GL_FLOAT, false, 0, heap)),
                "glVertexAttribPointer rejects an array-backed Buffer (GL would keep a dangling pointer)");
        check(rejects(() -> GLES30.glVertexAttribIPointer(0, 2, GLES20.GL_INT, 0, heap)),
                "glVertexAttribIPointer rejects an array-backed Buffer");
        check(!rejects(() -> GLES20.glVertexAttribPointer(0, 2, GLES20.GL_FLOAT, false, 0, direct)),
                "glVertexAttribPointer accepts a direct Buffer");
        check(!rejects(() -> GLES20.glVertexAttribPointer(0, 2, GLES20.GL_FLOAT, false, 0, null)),
                "glVertexAttribPointer accepts a null Buffer");

        final int[] vbo = new int[1];
        GLES20.glGenBuffers(1, vbo, 0);
        GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vbo[0]);
        check(!rejects(() -> GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, 16, heap, GLES20.GL_STATIC_DRAW)),
                "glBufferData still takes an array-backed Buffer (data is copied before the call returns)");
        GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, 0);
        GLES20.glDeleteBuffers(1, vbo, 0);

        // Issue 133: Android's (array, offset) bounds checks
        check(rejects(() -> GLES20.glUniform4fv(0, 1, new float[3], 0)),
                "glUniform4fv rejects 3 floats for count 1 (needs 4)");
        check(rejects(() -> GLES20.glUniformMatrix4fv(0, 2, false, new float[16], 0)),
                "glUniformMatrix4fv rejects 16 floats for count 2 (needs 32)");
        check(rejects(() -> GLES20.glUniform1fv(0, 1, new float[4], 4)),
                "glUniform1fv rejects an offset at the end of the array");
        check(rejects(() -> GLES20.glVertexAttrib4fv(0, new float[4], -1)),
                "glVertexAttrib4fv rejects a negative offset");
        check(rejects(() -> GLES20.glDeleteBuffers(2, new int[] { 0 }, 0)),
                "glDeleteBuffers rejects 1 name for n = 2");
        check(!rejects(() -> GLES20.glVertexAttrib4fv(0, new float[6], 2)),
                "glVertexAttrib4fv accepts exactly 4 floats from the offset");
        final int[] viewport = new int[5];
        check(!rejects(() -> GLES20.glGetIntegerv(GLES20.GL_VIEWPORT, viewport, 1)) && viewport[3] == 16 && viewport[4] == 16,
                "glGetIntegerv(GL_VIEWPORT) accepts 4 ints from the offset and writes them there");
        bufferBounds();
        check(NativeEgl.getGlError() == 0, "no GL error raised");

        NativeEgl.release();
        NativeEgl.destroy();
        System.out.println(failures == 0 ? "gles-shim-canary: PASS" : "gles-shim-canary: FAIL (" + failures + " check(s))");
        System.exit(failures == 0 ? 0 : 1);
    }
}
