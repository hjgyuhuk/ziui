/*
 * ziui thin GLES 3.0 renderer for Linux multi-surface Wayland/EGL desktop shell.
 * Consumes Renderer2D's 20-byte Vertex2D layout and FontAtlas's 1024x1024 R8 dirty rows
 * directly without going through Sokol's global single-context state machine.
 */
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define ZIUI_MAX_QUADS 16000
#define ZIUI_MAX_VERTICES (ZIUI_MAX_QUADS * 4)
#define ZIUI_MAX_INDICES (ZIUI_MAX_QUADS * 6)
#define ZIUI_ATLAS_DIM 1024

typedef struct {
    float x, y;
    float u, v;
    uint32_t rgba;
} ZiuiGlesVertex;

typedef struct {
    uint32_t first_quad;
    uint32_t quad_count;
    int32_t sc_x;
    int32_t sc_y;
    int32_t sc_w;
    int32_t sc_h;
    uint32_t gl_tex_id; /* 0 = default R8 font atlas */
    uint8_t is_rgba;
    uint8_t _pad[3];
} ZiuiGlesBatch;

static struct {
    GLuint program;
    GLuint vao;
    GLuint vbo;
    GLuint ibo;
    GLuint atlas_tex;
    GLuint icon_atlas_tex;
    GLint loc_screen;
    GLint loc_fs_mode;
    GLint loc_tex;
    bool ready;
} g_gl;

static const char *k_vs_src =
    "#version 300 es\n"
    "precision highp float;\n"
    "layout(location=0) in vec2 a_pos;\n"
    "layout(location=1) in vec2 a_uv;\n"
    "layout(location=2) in vec4 a_color;\n"
    "uniform vec4 u_screen;\n"
    "out vec2 v_uv;\n"
    "out vec4 v_color;\n"
    "void main() {\n"
    "    gl_Position = vec4(a_pos.x * u_screen.x * 2.0 - 1.0, 1.0 - a_pos.y * u_screen.y * 2.0, 0.0, 1.0);\n"
    "    v_uv = a_uv;\n"
    "    v_color = a_color;\n"
    "}\n";

static const char *k_fs_src =
    "#version 300 es\n"
    "precision mediump float;\n"
    "in vec2 v_uv;\n"
    "in vec4 v_color;\n"
    "uniform vec4 u_fs_mode;\n"
    "uniform sampler2D u_font_tex;\n"
    "out vec4 frag_color;\n"
    "void main() {\n"
    "    vec4 s = texture(u_font_tex, v_uv);\n"
    "    float a = step(1e-4, s.r) * pow(max(s.r, 1e-4), u_fs_mode.y);\n"
    "    vec4 mask = mix(vec4(1.0, 1.0, 1.0, a), s, u_fs_mode.x);\n"
    "    frag_color = v_color * mask;\n"
    "}\n";

static GLuint compile_shader(GLenum type, const char *src) {
    GLuint sh = glCreateShader(type);
    glShaderSource(sh, 1, &src, NULL);
    glCompileShader(sh);
    GLint ok = 0;
    glGetShaderiv(sh, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[512];
        glGetShaderInfoLog(sh, sizeof(log), NULL, log);
        fprintf(stderr, "ziui_gles3: shader compile error: %s\n", log);
        glDeleteShader(sh);
        return 0;
    }
    return sh;
}

bool ziui_gles3_init(void) {
    if (g_gl.ready) return true;

    GLuint vs = compile_shader(GL_VERTEX_SHADER, k_vs_src);
    GLuint fs = compile_shader(GL_FRAGMENT_SHADER, k_fs_src);
    if (!vs || !fs) {
        if (vs) glDeleteShader(vs);
        if (fs) glDeleteShader(fs);
        return false;
    }

    GLuint prog = glCreateProgram();
    glAttachShader(prog, vs);
    glAttachShader(prog, fs);
    glLinkProgram(prog);
    glDeleteShader(vs);
    glDeleteShader(fs);

    GLint linked = 0;
    glGetProgramiv(prog, GL_LINK_STATUS, &linked);
    if (!linked) {
        glDeleteProgram(prog);
        return false;
    }

    g_gl.program = prog;
    g_gl.loc_screen = glGetUniformLocation(prog, "u_screen");
    g_gl.loc_fs_mode = glGetUniformLocation(prog, "u_fs_mode");
    g_gl.loc_tex = glGetUniformLocation(prog, "u_font_tex");

    uint16_t *indices = (uint16_t *)malloc(ZIUI_MAX_INDICES * sizeof(uint16_t));
    if (!indices) {
        glDeleteProgram(prog);
        return false;
    }
    for (uint32_t q = 0; q < ZIUI_MAX_QUADS; ++q) {
        uint16_t vbase = (uint16_t)(q * 4);
        uint32_t ibase = q * 6;
        indices[ibase + 0] = vbase + 0;
        indices[ibase + 1] = vbase + 1;
        indices[ibase + 2] = vbase + 2;
        indices[ibase + 3] = vbase + 2;
        indices[ibase + 4] = vbase + 3;
        indices[ibase + 5] = vbase + 0;
    }

    glGenVertexArrays(1, &g_gl.vao);
    glBindVertexArray(g_gl.vao);

    glGenBuffers(1, &g_gl.vbo);
    glBindBuffer(GL_ARRAY_BUFFER, g_gl.vbo);
    glBufferData(GL_ARRAY_BUFFER, ZIUI_MAX_VERTICES * sizeof(ZiuiGlesVertex), NULL, GL_STREAM_DRAW);

    glGenBuffers(1, &g_gl.ibo);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, g_gl.ibo);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, ZIUI_MAX_INDICES * sizeof(uint16_t), indices, GL_STATIC_DRAW);
    free(indices);

    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(ZiuiGlesVertex), (const void *)offsetof(ZiuiGlesVertex, x));
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(ZiuiGlesVertex), (const void *)offsetof(ZiuiGlesVertex, u));
    glEnableVertexAttribArray(2);
    glVertexAttribPointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(ZiuiGlesVertex), (const void *)offsetof(ZiuiGlesVertex, rgba));
    glBindVertexArray(0);

    glGenTextures(1, &g_gl.atlas_tex);
    glBindTexture(GL_TEXTURE_2D, g_gl.atlas_tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_R8, ZIUI_ATLAS_DIM, ZIUI_ATLAS_DIM, 0, GL_RED, GL_UNSIGNED_BYTE, NULL);

    glGenTextures(1, &g_gl.icon_atlas_tex);
    glBindTexture(GL_TEXTURE_2D, g_gl.icon_atlas_tex);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, ZIUI_ATLAS_DIM, ZIUI_ATLAS_DIM, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glBindTexture(GL_TEXTURE_2D, 0);

    g_gl.ready = true;
    return true;
}

void ziui_gles3_shutdown(void) {
    if (!g_gl.ready) return;
    /* Only issue glDelete* if an EGL context is still bound; otherwise eglDestroyContext reclaims them. */
    if (eglGetCurrentContext() != EGL_NO_CONTEXT) {
        if (g_gl.icon_atlas_tex) glDeleteTextures(1, &g_gl.icon_atlas_tex);
        if (g_gl.atlas_tex) glDeleteTextures(1, &g_gl.atlas_tex);
        if (g_gl.ibo) glDeleteBuffers(1, &g_gl.ibo);
        if (g_gl.vbo) glDeleteBuffers(1, &g_gl.vbo);
        if (g_gl.vao) glDeleteVertexArrays(1, &g_gl.vao);
        if (g_gl.program) glDeleteProgram(g_gl.program);
    }
    g_gl.icon_atlas_tex = 0;
    g_gl.atlas_tex = 0;
    g_gl.ibo = 0;
    g_gl.vbo = 0;
    g_gl.vao = 0;
    g_gl.program = 0;
    g_gl.ready = false;
}

uint32_t ziui_gles3_icon_atlas_tex_id(void) {
    return g_gl.ready ? g_gl.icon_atlas_tex : 0;
}

void ziui_gles3_upload_icon_rows(int32_t y0, int32_t rows, const uint8_t *rgba_pixels) {
    if (!g_gl.ready || !g_gl.icon_atlas_tex || !rgba_pixels || rows <= 0) return;
    glBindTexture(GL_TEXTURE_2D, g_gl.icon_atlas_tex);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, y0, ZIUI_ATLAS_DIM, rows, GL_RGBA, GL_UNSIGNED_BYTE, rgba_pixels);
    glBindTexture(GL_TEXTURE_2D, 0);
}

void ziui_gles3_upload_atlas_rows(int32_t y0, int32_t rows, const uint8_t *pixels) {
    if (!g_gl.ready || !pixels || rows <= 0) return;
    glBindTexture(GL_TEXTURE_2D, g_gl.atlas_tex);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, y0, ZIUI_ATLAS_DIM, rows, GL_RED, GL_UNSIGNED_BYTE, pixels);
    glBindTexture(GL_TEXTURE_2D, 0);
}

void ziui_gles3_render(
    int32_t fb_w,
    int32_t fb_h,
    float logical_w,
    float logical_h,
    float clear_r,
    float clear_g,
    float clear_b,
    float clear_a,
    float text_gamma,
    const ZiuiGlesVertex *verts,
    uint32_t vert_count,
    const ZiuiGlesBatch *batches,
    uint32_t batch_count
) {
    if (!g_gl.ready) return;

    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_CULL_FACE);
    glViewport(0, 0, fb_w, fb_h);
    /* Wayland compositors expect premultiplied alpha. */
    glClearColor(clear_r * clear_a, clear_g * clear_a, clear_b * clear_a, clear_a);
    glClear(GL_COLOR_BUFFER_BIT);

    if (!verts || vert_count == 0 || !batches || batch_count == 0) return;

    glEnable(GL_BLEND);
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glEnable(GL_SCISSOR_TEST);

    glUseProgram(g_gl.program);
    glUniform4f(g_gl.loc_screen, 1.0f / logical_w, 1.0f / logical_h, 0.0f, 0.0f);
    glUniform1i(g_gl.loc_tex, 0);

    glBindVertexArray(g_gl.vao);
    glBindBuffer(GL_ARRAY_BUFFER, g_gl.vbo);
    /* Orphan the VBO before uploading to avoid pipeline stalls across multi-surface draws in one frame. */
    glBufferData(GL_ARRAY_BUFFER, ZIUI_MAX_VERTICES * sizeof(ZiuiGlesVertex), NULL, GL_STREAM_DRAW);
    glBufferSubData(GL_ARRAY_BUFFER, 0, (GLsizeiptr)(vert_count * sizeof(ZiuiGlesVertex)), verts);

    glActiveTexture(GL_TEXTURE0);
    GLuint bound_tex = 0;
    int bound_rgba = -1;

    for (uint32_t i = 0; i < batch_count; ++i) {
        const ZiuiGlesBatch *b = &batches[i];
        if (b->quad_count == 0 || b->sc_w <= 0 || b->sc_h <= 0) continue;

        GLuint tex = b->gl_tex_id ? b->gl_tex_id : g_gl.atlas_tex;
        if (tex != bound_tex) {
            glBindTexture(GL_TEXTURE_2D, tex);
            bound_tex = tex;
        }
        int rgba = b->is_rgba ? 1 : 0;
        if (rgba != bound_rgba) {
            glUniform4f(g_gl.loc_fs_mode, rgba ? 1.0f : 0.0f, text_gamma, 0.0f, 0.0f);
            bound_rgba = rgba;
        }

        /* Convert top-left UI scissor to bottom-left OpenGL scissor */
        int32_t gl_y = fb_h - (b->sc_y + b->sc_h);
        glScissor(b->sc_x, gl_y, b->sc_w, b->sc_h);
        glDrawElements(
            GL_TRIANGLES,
            (GLsizei)(b->quad_count * 6),
            GL_UNSIGNED_SHORT,
            (const void *)(uintptr_t)(b->first_quad * 6 * sizeof(uint16_t))
        );
    }

    glDisable(GL_SCISSOR_TEST);
    glBindVertexArray(0);
}
