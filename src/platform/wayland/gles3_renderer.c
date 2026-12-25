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
#define ZIUI_MAX_SDF_RECTS 4096
#define ZIUI_ATLAS_DIM 1024
#define ZIUI_ICON_ATLAS_DIM 512

typedef struct {
    float x, y;
    float u, v;
    uint32_t rgba;
} ZiuiGlesVertex;

typedef struct {
    float x, y, w, h;
    uint8_t radii[4];
    float border_w;
    float softness;
    uint32_t fill_rgba;
    uint32_t border_rgba;
} ZiuiGlesSdfRect;

typedef struct {
    uint32_t first_quad;
    uint32_t quad_count;
    int32_t sc_x;
    int32_t sc_y;
    int32_t sc_w;
    int32_t sc_h;
    uint32_t gl_tex_id; /* 0 = default R8 font atlas */
    uint8_t is_rgba;
    uint8_t kind; /* 0 = quad, 1 = sdf_rect */
    uint8_t _pad[2];
} ZiuiGlesBatch;

static struct {
    GLuint program;
    GLuint vao;
    GLuint vbo;
    GLuint ibo;
    GLuint sdf_program;
    GLuint sdf_vao;
    GLuint sdf_unit_vbo;
    GLuint sdf_inst_vbo;
    GLuint atlas_tex;
    GLuint icon_atlas_tex;
    GLint loc_screen;
    GLint loc_fs_mode;
    GLint loc_tex;
    GLint loc_sdf_screen;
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

static const char *k_sdf_vs_src =
    "#version 300 es\n"
    "precision highp float;\n"
    "layout(location=0) in vec2 a_unit_pos;\n"
    "layout(location=1) in vec4 a_rect;\n"
    "layout(location=2) in vec4 a_radii;\n"
    "layout(location=3) in vec2 a_params;\n"
    "layout(location=4) in vec4 a_fill_col;\n"
    "layout(location=5) in vec4 a_border_col;\n"
    "uniform vec4 u_screen;\n"
    "out vec2 v_local_p;\n"
    "out vec2 v_half_size;\n"
    "out vec4 v_radii;\n"
    "out vec3 v_params;\n"
    "out vec4 v_fill_col;\n"
    "out vec4 v_border_col;\n"
    "void main() {\n"
    "    vec2 hs = a_rect.zw * 0.5;\n"
    "    vec2 center = a_rect.xy + hs;\n"
    "    float pad = a_params.y + 1.0;\n"
    "    vec2 p = (a_unit_pos - 0.5) * (a_rect.zw + 2.0 * pad);\n"
    "    vec2 sp = center + p;\n"
    "    gl_Position = vec4(sp.x * u_screen.x * 2.0 - 1.0, 1.0 - sp.y * u_screen.y * 2.0, 0.0, 1.0);\n"
    "    v_local_p = p;\n"
    "    v_half_size = hs;\n"
    "    v_radii = a_radii * 255.0;\n"
    "    v_params = vec3(a_params.x, a_params.y, max(u_screen.z, 0.25));\n"
    "    v_fill_col = a_fill_col;\n"
    "    v_border_col = a_border_col;\n"
    "}\n";

static const char *k_sdf_fs_src =
    "#version 300 es\n"
    "precision highp float;\n"
    "in vec2 v_local_p;\n"
    "in vec2 v_half_size;\n"
    "in vec4 v_radii;\n"
    "in vec3 v_params;\n"
    "in vec4 v_fill_col;\n"
    "in vec4 v_border_col;\n"
    "out vec4 frag_color;\n"
    "void main() {\n"
    "    vec2 p = v_local_p;\n"
    "    vec2 hs = v_half_size;\n"
    "    vec2 r_lr = (p.x > 0.0) ? vec2(v_radii.y, v_radii.z) : vec2(v_radii.x, v_radii.w);\n"
    "    float rad = min((p.y > 0.0) ? r_lr.y : r_lr.x, min(hs.x, hs.y));\n"
    "    vec2 q = abs(p) - hs + rad;\n"
    "    float d = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rad;\n"
    "    float border_w = v_params.x;\n"
    "    float softness = v_params.y;\n"
    "    float aa = v_params.z;\n"
    "    float is_soft = step(0.001, softness);\n"
    "    float edge0 = mix(-aa, -softness * 0.35, is_soft);\n"
    "    float edge1 = mix(aa, softness, is_soft);\n"
    "    float outer_a = 1.0 - smoothstep(edge0, edge1, d);\n"
    "    outer_a = mix(outer_a, outer_a * outer_a, is_soft);\n"
    "    float has_border = step(0.001, border_w);\n"
    "    float border_t = has_border * smoothstep(-border_w - aa, -border_w + aa, d);\n"
    "    float out_a = mix(v_fill_col.a, v_border_col.a, border_t);\n"
    "    vec3 out_rgb = (out_a > 1e-4)\n"
    "        ? mix(v_fill_col.rgb * v_fill_col.a, v_border_col.rgb * v_border_col.a, border_t) / out_a\n"
    "        : v_border_col.rgb;\n"
    "    frag_color = vec4(out_rgb, out_a * outer_a);\n"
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

    /* Instanced SDF rounded-rect pipeline */
    GLuint sdf_vs = compile_shader(GL_VERTEX_SHADER, k_sdf_vs_src);
    GLuint sdf_fs = compile_shader(GL_FRAGMENT_SHADER, k_sdf_fs_src);
    if (!sdf_vs || !sdf_fs) {
        if (sdf_vs) glDeleteShader(sdf_vs);
        if (sdf_fs) glDeleteShader(sdf_fs);
        glDeleteBuffers(1, &g_gl.ibo);
        glDeleteBuffers(1, &g_gl.vbo);
        glDeleteVertexArrays(1, &g_gl.vao);
        glDeleteProgram(g_gl.program);
        g_gl.ibo = 0;
        g_gl.vbo = 0;
        g_gl.vao = 0;
        g_gl.program = 0;
        return false;
    }
    GLuint sdf_prog = glCreateProgram();
    glAttachShader(sdf_prog, sdf_vs);
    glAttachShader(sdf_prog, sdf_fs);
    glLinkProgram(sdf_prog);
    glDeleteShader(sdf_vs);
    glDeleteShader(sdf_fs);
    GLint sdf_linked = 0;
    glGetProgramiv(sdf_prog, GL_LINK_STATUS, &sdf_linked);
    if (!sdf_linked) {
        glDeleteProgram(sdf_prog);
        glDeleteBuffers(1, &g_gl.ibo);
        glDeleteBuffers(1, &g_gl.vbo);
        glDeleteVertexArrays(1, &g_gl.vao);
        glDeleteProgram(g_gl.program);
        g_gl.ibo = 0;
        g_gl.vbo = 0;
        g_gl.vao = 0;
        g_gl.program = 0;
        return false;
    }
    g_gl.sdf_program = sdf_prog;
    g_gl.loc_sdf_screen = glGetUniformLocation(sdf_prog, "u_screen");

    static const float k_unit_quad[8] = { 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, 1.0f, 0.0f, 1.0f };
    glGenVertexArrays(1, &g_gl.sdf_vao);
    glBindVertexArray(g_gl.sdf_vao);

    glGenBuffers(1, &g_gl.sdf_unit_vbo);
    glBindBuffer(GL_ARRAY_BUFFER, g_gl.sdf_unit_vbo);
    glBufferData(GL_ARRAY_BUFFER, sizeof(k_unit_quad), k_unit_quad, GL_STATIC_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 2 * sizeof(float), (const void *)0);
    glVertexAttribDivisor(0, 0);

    glGenBuffers(1, &g_gl.sdf_inst_vbo);
    glBindBuffer(GL_ARRAY_BUFFER, g_gl.sdf_inst_vbo);
    glBufferData(GL_ARRAY_BUFFER, ZIUI_MAX_SDF_RECTS * sizeof(ZiuiGlesSdfRect), NULL, GL_STREAM_DRAW);
    glEnableVertexAttribArray(1);
    glVertexAttribDivisor(1, 1);
    glEnableVertexAttribArray(2);
    glVertexAttribDivisor(2, 1);
    glEnableVertexAttribArray(3);
    glVertexAttribDivisor(3, 1);
    glEnableVertexAttribArray(4);
    glVertexAttribDivisor(4, 1);
    glEnableVertexAttribArray(5);
    glVertexAttribDivisor(5, 1);

    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, g_gl.ibo);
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
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, ZIUI_ICON_ATLAS_DIM, ZIUI_ICON_ATLAS_DIM, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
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
        if (g_gl.sdf_inst_vbo) glDeleteBuffers(1, &g_gl.sdf_inst_vbo);
        if (g_gl.sdf_unit_vbo) glDeleteBuffers(1, &g_gl.sdf_unit_vbo);
        if (g_gl.sdf_vao) glDeleteVertexArrays(1, &g_gl.sdf_vao);
        if (g_gl.sdf_program) glDeleteProgram(g_gl.sdf_program);
        if (g_gl.ibo) glDeleteBuffers(1, &g_gl.ibo);
        if (g_gl.vbo) glDeleteBuffers(1, &g_gl.vbo);
        if (g_gl.vao) glDeleteVertexArrays(1, &g_gl.vao);
        if (g_gl.program) glDeleteProgram(g_gl.program);
    }
    g_gl.icon_atlas_tex = 0;
    g_gl.atlas_tex = 0;
    g_gl.sdf_inst_vbo = 0;
    g_gl.sdf_unit_vbo = 0;
    g_gl.sdf_vao = 0;
    g_gl.sdf_program = 0;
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
    if (!g_gl.ready || !g_gl.icon_atlas_tex || !rgba_pixels || rows <= 0 || y0 < 0 || y0 + rows > ZIUI_ICON_ATLAS_DIM) return;
    glBindTexture(GL_TEXTURE_2D, g_gl.icon_atlas_tex);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, y0, ZIUI_ICON_ATLAS_DIM, rows, GL_RGBA, GL_UNSIGNED_BYTE, rgba_pixels);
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
    float surface_opacity,
    const ZiuiGlesVertex *verts,
    uint32_t vert_count,
    const ZiuiGlesSdfRect *sdf_rects,
    uint32_t sdf_rect_count,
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

    if (!batches || batch_count == 0) return;
    if ((!verts || vert_count == 0) && (!sdf_rects || sdf_rect_count == 0)) return;

    glEnable(GL_BLEND);
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glEnable(GL_SCISSOR_TEST);

    if (verts && vert_count > 0) {
        glBindBuffer(GL_ARRAY_BUFFER, g_gl.vbo);
        /* Orphan the VBO before uploading to avoid pipeline stalls across multi-surface draws in one frame. */
        glBufferData(GL_ARRAY_BUFFER, ZIUI_MAX_VERTICES * sizeof(ZiuiGlesVertex), NULL, GL_STREAM_DRAW);
        glBufferSubData(GL_ARRAY_BUFFER, 0, (GLsizeiptr)(vert_count * sizeof(ZiuiGlesVertex)), verts);
    }
    if (sdf_rects && sdf_rect_count > 0) {
        glBindBuffer(GL_ARRAY_BUFFER, g_gl.sdf_inst_vbo);
        glBufferData(GL_ARRAY_BUFFER, ZIUI_MAX_SDF_RECTS * sizeof(ZiuiGlesSdfRect), NULL, GL_STREAM_DRAW);
        glBufferSubData(GL_ARRAY_BUFFER, 0, (GLsizeiptr)(sdf_rect_count * sizeof(ZiuiGlesSdfRect)), sdf_rects);
    }

    float half_inv_dpi = 0.5f * (logical_w / (float)(fb_w > 0 ? fb_w : 1));
    int active_kind = -1;
    GLuint bound_tex = 0;
    int bound_rgba = -1;

    for (uint32_t i = 0; i < batch_count; ++i) {
        const ZiuiGlesBatch *b = &batches[i];
        if (b->quad_count == 0 || b->sc_w <= 0 || b->sc_h <= 0) continue;

        /* Convert top-left UI scissor to bottom-left OpenGL scissor */
        int32_t gl_y = fb_h - (b->sc_y + b->sc_h);
        glScissor(b->sc_x, gl_y, b->sc_w, b->sc_h);

        if (b->kind == 1) {
            if (!sdf_rects || b->first_quad > sdf_rect_count || b->quad_count > sdf_rect_count - b->first_quad) {
                continue;
            }
            if (active_kind != 1) {
                glUseProgram(g_gl.sdf_program);
                glUniform4f(g_gl.loc_sdf_screen, 1.0f / logical_w, 1.0f / logical_h, half_inv_dpi, 0.0f);
                glBindVertexArray(g_gl.sdf_vao);
                glBindBuffer(GL_ARRAY_BUFFER, g_gl.sdf_inst_vbo);
                active_kind = 1;
            }
            uintptr_t base = (uintptr_t)b->first_quad * sizeof(ZiuiGlesSdfRect);
            glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, sizeof(ZiuiGlesSdfRect), (const void *)(base + offsetof(ZiuiGlesSdfRect, x)));
            glVertexAttribPointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(ZiuiGlesSdfRect), (const void *)(base + offsetof(ZiuiGlesSdfRect, radii)));
            glVertexAttribPointer(3, 2, GL_FLOAT, GL_FALSE, sizeof(ZiuiGlesSdfRect), (const void *)(base + offsetof(ZiuiGlesSdfRect, border_w)));
            glVertexAttribPointer(4, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(ZiuiGlesSdfRect), (const void *)(base + offsetof(ZiuiGlesSdfRect, fill_rgba)));
            glVertexAttribPointer(5, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(ZiuiGlesSdfRect), (const void *)(base + offsetof(ZiuiGlesSdfRect, border_rgba)));
            glDrawElementsInstanced(GL_TRIANGLES, 6, GL_UNSIGNED_SHORT, (const void *)0, (GLsizei)b->quad_count);
            continue;
        }

        uint32_t max_quads = vert_count / 4;
        if (!verts || b->first_quad > max_quads || b->quad_count > max_quads - b->first_quad) {
            continue;
        }

        if (active_kind != 0) {
            glUseProgram(g_gl.program);
            glUniform4f(g_gl.loc_screen, 1.0f / logical_w, 1.0f / logical_h, 0.0f, 0.0f);
            glUniform1i(g_gl.loc_tex, 0);
            glBindVertexArray(g_gl.vao);
            glActiveTexture(GL_TEXTURE0);
            active_kind = 0;
            bound_tex = 0;
            bound_rgba = -1;
        }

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

        glDrawElements(
            GL_TRIANGLES,
            (GLsizei)(b->quad_count * 6),
            GL_UNSIGNED_SHORT,
            (const void *)(uintptr_t)(b->first_quad * 6 * sizeof(uint16_t))
        );
    }

    glDisable(GL_SCISSOR_TEST);

    if (surface_opacity < 0.999f) {
        float op = surface_opacity < 0.0f ? 0.0f : surface_opacity;
        const ZiuiGlesVertex fade_quad[4] = {
            { 0.0f,      0.0f,      0.0f, 0.0f, 0 },
            { logical_w, 0.0f,      0.0f, 0.0f, 0 },
            { logical_w, logical_h, 0.0f, 0.0f, 0 },
            { 0.0f,      logical_h, 0.0f, 0.0f, 0 },
        };
        glEnable(GL_BLEND);
        glBlendColor(0.0f, 0.0f, 0.0f, op);
        glBlendFunc(GL_ZERO, GL_CONSTANT_ALPHA);
        glUseProgram(g_gl.program);
        glUniform4f(g_gl.loc_screen, 1.0f / logical_w, 1.0f / logical_h, 0.0f, 0.0f);
        glUniform4f(g_gl.loc_fs_mode, 0.0f, 1.0f, 0.0f, 0.0f);
        glUniform1i(g_gl.loc_tex, 0);
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, g_gl.atlas_tex);
        glBindVertexArray(g_gl.vao);
        glBindBuffer(GL_ARRAY_BUFFER, g_gl.vbo);
        glBufferData(GL_ARRAY_BUFFER, sizeof(fade_quad), fade_quad, GL_STREAM_DRAW);
        glDrawElements(GL_TRIANGLES, 6, GL_UNSIGNED_SHORT, (const void *)0);
        glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    }

    glBindVertexArray(0);
}
