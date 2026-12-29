/*
 * ziui shared Vulkan 2D renderer for Linux Wayland (multi-surface desktop shell & single-window apps).
 * Consumes Renderer2D's 20-byte Vertex2D layout, 40-byte SdfRect instance layout,
 * 1024x1024 R8 FontAtlas dirty rows, and 512x512 RGBA8 IconAtlas/Thumbnail dirty rows.
 */
#define VK_USE_PLATFORM_WAYLAND_KHR
#include <wayland-client.h>
#include <vulkan/vulkan.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "vk_shaders.h"

#define ZIUI_VK_MAX_SURFACES 64
#define ZIUI_VK_MAX_SWAPCHAIN_IMAGES 16
#define ZIUI_VK_MAX_QUADS 16000
#define ZIUI_VK_MAX_VERTICES (ZIUI_VK_MAX_QUADS * 4)
#define ZIUI_VK_MAX_INDICES (ZIUI_VK_MAX_QUADS * 6)
#define ZIUI_VK_MAX_SDF_RECTS 4096
#define ZIUI_VK_ATLAS_DIM 1024
#define ZIUI_VK_ICON_ATLAS_DIM 512
#define ZIUI_VK_STAGING_SIZE (2 * 1024 * 1024)
#define ZIUI_VK_ICON_TEX_ID 2u

typedef struct {
    float x, y;
    float u, v;
    uint32_t rgba;
} ZiuiVkVertex;

typedef struct {
    float x, y, w, h;
    uint8_t radii[4];
    float border_w;
    float softness;
    uint32_t fill_rgba;
    uint32_t border_rgba;
} ZiuiVkSdfRect;

typedef struct {
    uint32_t first_quad;
    uint32_t quad_count;
    int32_t sc_x;
    int32_t sc_y;
    int32_t sc_w;
    int32_t sc_h;
    uint32_t gl_tex_id; /* 0 = font atlas, ZIUI_VK_ICON_TEX_ID = icon/thumb atlas */
    uint8_t is_rgba;
    uint8_t kind; /* 0 = quad, 1 = sdf_rect */
    uint8_t _pad[2];
} ZiuiVkBatch;

typedef struct {
    float u_screen[4];
    float u_fs_mode[4];
} ZiuiVkPush;

typedef struct {
    VkBuffer buf;
    VkDeviceMemory mem;
    void *mapped;
    VkDeviceSize size;
} ZiuiVkBuffer;

typedef struct {
    VkImage img;
    VkDeviceMemory mem;
    VkImageView view;
    uint32_t w;
    uint32_t h;
    VkFormat format;
} ZiuiVkTexture;

typedef struct {
    bool in_use;
    struct wl_surface *wl_surface;
    VkSurfaceKHR vk_surface;
    VkSwapchainKHR swapchain;
    uint32_t width;
    uint32_t height;
    uint32_t target_w;
    uint32_t target_h;
    bool needs_recreate;
    bool premultiplied;
    uint32_t image_count;
    VkImage images[ZIUI_VK_MAX_SWAPCHAIN_IMAGES];
    VkImageView views[ZIUI_VK_MAX_SWAPCHAIN_IMAGES];
    VkFramebuffer fbs[ZIUI_VK_MAX_SWAPCHAIN_IMAGES];
} ZiuiVkSurface;

static struct {
    bool ready;
    struct wl_display *wl_display;

    VkInstance instance;
    VkPhysicalDevice phys_dev;
    VkPhysicalDeviceMemoryProperties mem_props;
    uint32_t queue_family;
    VkDevice device;
    VkQueue queue;

    VkFormat swapchain_format;
    VkRenderPass render_pass;

    VkCommandPool cmd_pool;
    VkCommandBuffer draw_cmd;
    VkCommandBuffer upload_cmd;
    VkFence draw_fence;
    VkFence upload_fence;
    VkSemaphore img_avail_sem;

    VkSampler linear_sampler;
    VkDescriptorSetLayout desc_layout;
    VkDescriptorPool desc_pool;
    VkDescriptorSet font_desc_set;
    VkDescriptorSet icon_desc_set;

    VkPipelineLayout pipe_layout;
    VkPipeline quad_pip;
    VkPipeline sdf_pip;
    VkPipeline fade_pip;

    ZiuiVkBuffer vbo;
    ZiuiVkBuffer ibo;
    ZiuiVkBuffer sdf_unit_vbo;
    ZiuiVkBuffer sdf_inst_vbo;
    ZiuiVkBuffer fade_vbo;
    ZiuiVkBuffer staging_buf;

    ZiuiVkTexture font_atlas;
    ZiuiVkTexture icon_atlas;

    ZiuiVkSurface surfaces[ZIUI_VK_MAX_SURFACES];
    int32_t current_surface_id;
} g_vk;

static uint32_t vk_find_mem_type(uint32_t type_bits, VkMemoryPropertyFlags req) {
    for (uint32_t i = 0; i < g_vk.mem_props.memoryTypeCount; ++i) {
        if ((type_bits & (1u << i)) && (g_vk.mem_props.memoryTypes[i].propertyFlags & req) == req) {
            return i;
        }
    }
    return UINT32_MAX;
}

static bool vk_create_buffer(VkDeviceSize size, VkBufferUsageFlags usage, VkMemoryPropertyFlags mem_flags, bool map_it, ZiuiVkBuffer *out) {
    memset(out, 0, sizeof(*out));
    VkBufferCreateInfo bci = {0};
    bci.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
    bci.size = size;
    bci.usage = usage;
    bci.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    if (vkCreateBuffer(g_vk.device, &bci, NULL, &out->buf) != VK_SUCCESS) return false;

    VkMemoryRequirements req = {0};
    vkGetBufferMemoryRequirements(g_vk.device, out->buf, &req);
    uint32_t mt = vk_find_mem_type(req.memoryTypeBits, mem_flags);
    if (mt == UINT32_MAX) {
        vkDestroyBuffer(g_vk.device, out->buf, NULL);
        out->buf = VK_NULL_HANDLE;
        return false;
    }

    VkMemoryAllocateInfo mai = {0};
    mai.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    mai.allocationSize = req.size;
    mai.memoryTypeIndex = mt;
    if (vkAllocateMemory(g_vk.device, &mai, NULL, &out->mem) != VK_SUCCESS) {
        vkDestroyBuffer(g_vk.device, out->buf, NULL);
        out->buf = VK_NULL_HANDLE;
        return false;
    }

    if (vkBindBufferMemory(g_vk.device, out->buf, out->mem, 0) != VK_SUCCESS) {
        vkFreeMemory(g_vk.device, out->mem, NULL);
        vkDestroyBuffer(g_vk.device, out->buf, NULL);
        memset(out, 0, sizeof(*out));
        return false;
    }

    if (map_it) {
        if (vkMapMemory(g_vk.device, out->mem, 0, size, 0, &out->mapped) != VK_SUCCESS) {
            vkFreeMemory(g_vk.device, out->mem, NULL);
            vkDestroyBuffer(g_vk.device, out->buf, NULL);
            memset(out, 0, sizeof(*out));
            return false;
        }
    }
    out->size = size;
    return true;
}

static void vk_destroy_buffer(ZiuiVkBuffer *b) {
    if (!b) return;
    if (b->mapped && b->mem) {
        vkUnmapMemory(g_vk.device, b->mem);
        b->mapped = NULL;
    }
    if (b->buf) vkDestroyBuffer(g_vk.device, b->buf, NULL);
    if (b->mem) vkFreeMemory(g_vk.device, b->mem, NULL);
    memset(b, 0, sizeof(*b));
}

static bool vk_begin_upload_cmd(void) {
    vkResetFences(g_vk.device, 1, &g_vk.upload_fence);
    vkResetCommandBuffer(g_vk.upload_cmd, 0);
    VkCommandBufferBeginInfo bi = {0};
    bi.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    bi.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    return vkBeginCommandBuffer(g_vk.upload_cmd, &bi) == VK_SUCCESS;
}

static bool vk_end_upload_cmd(void) {
    if (vkEndCommandBuffer(g_vk.upload_cmd) != VK_SUCCESS) return false;
    VkSubmitInfo si = {0};
    si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
    si.commandBufferCount = 1;
    si.pCommandBuffers = &g_vk.upload_cmd;
    if (vkQueueSubmit(g_vk.queue, 1, &si, g_vk.upload_fence) != VK_SUCCESS) return false;
    return vkWaitForFences(g_vk.device, 1, &g_vk.upload_fence, VK_TRUE, UINT64_MAX) == VK_SUCCESS;
}

static void vk_cmd_image_barrier(
    VkCommandBuffer cmd,
    VkImage img,
    VkImageLayout old_layout,
    VkImageLayout new_layout,
    VkAccessFlags src_access,
    VkAccessFlags dst_access,
    VkPipelineStageFlags src_stage,
    VkPipelineStageFlags dst_stage
) {
    VkImageMemoryBarrier b = {0};
    b.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    b.oldLayout = old_layout;
    b.newLayout = new_layout;
    b.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    b.image = img;
    b.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
    b.subresourceRange.baseMipLevel = 0;
    b.subresourceRange.levelCount = 1;
    b.subresourceRange.baseArrayLayer = 0;
    b.subresourceRange.layerCount = 1;
    b.srcAccessMask = src_access;
    b.dstAccessMask = dst_access;
    vkCmdPipelineBarrier(cmd, src_stage, dst_stage, 0, 0, NULL, 0, NULL, 1, &b);
}

static void vk_destroy_texture(ZiuiVkTexture *t) {
    if (!t) return;
    if (t->view) vkDestroyImageView(g_vk.device, t->view, NULL);
    if (t->img) vkDestroyImage(g_vk.device, t->img, NULL);
    if (t->mem) vkFreeMemory(g_vk.device, t->mem, NULL);
    memset(t, 0, sizeof(*t));
}

static bool vk_create_texture(uint32_t w, uint32_t h, VkFormat fmt, uint32_t bpp, ZiuiVkTexture *out) {
    memset(out, 0, sizeof(*out));
    VkImageCreateInfo ici = {0};
    ici.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    ici.imageType = VK_IMAGE_TYPE_2D;
    ici.format = fmt;
    ici.extent.width = w;
    ici.extent.height = h;
    ici.extent.depth = 1;
    ici.mipLevels = 1;
    ici.arrayLayers = 1;
    ici.samples = VK_SAMPLE_COUNT_1_BIT;
    ici.tiling = VK_IMAGE_TILING_OPTIMAL;
    ici.usage = VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
    ici.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
    ici.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    if (vkCreateImage(g_vk.device, &ici, NULL, &out->img) != VK_SUCCESS) return false;

    VkMemoryRequirements req = {0};
    vkGetImageMemoryRequirements(g_vk.device, out->img, &req);
    uint32_t mt = vk_find_mem_type(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    if (mt == UINT32_MAX) {
        vkDestroyImage(g_vk.device, out->img, NULL);
        out->img = VK_NULL_HANDLE;
        return false;
    }

    VkMemoryAllocateInfo mai = {0};
    mai.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    mai.allocationSize = req.size;
    mai.memoryTypeIndex = mt;
    if (vkAllocateMemory(g_vk.device, &mai, NULL, &out->mem) != VK_SUCCESS) {
        vkDestroyImage(g_vk.device, out->img, NULL);
        out->img = VK_NULL_HANDLE;
        return false;
    }
    if (vkBindImageMemory(g_vk.device, out->img, out->mem, 0) != VK_SUCCESS) {
        vkFreeMemory(g_vk.device, out->mem, NULL);
        vkDestroyImage(g_vk.device, out->img, NULL);
        memset(out, 0, sizeof(*out));
        return false;
    }

    VkImageViewCreateInfo ivci = {0};
    ivci.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    ivci.image = out->img;
    ivci.viewType = VK_IMAGE_VIEW_TYPE_2D;
    ivci.format = fmt;
    ivci.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
    ivci.subresourceRange.levelCount = 1;
    ivci.subresourceRange.layerCount = 1;
    if (vkCreateImageView(g_vk.device, &ivci, NULL, &out->view) != VK_SUCCESS) {
        vkFreeMemory(g_vk.device, out->mem, NULL);
        vkDestroyImage(g_vk.device, out->img, NULL);
        memset(out, 0, sizeof(*out));
        return false;
    }

    out->w = w;
    out->h = h;
    out->format = fmt;

    /* Zero-initialize and transition to SHADER_READ_ONLY_OPTIMAL */
    size_t bytes = (size_t)w * (size_t)h * (size_t)bpp;
    if (bytes > g_vk.staging_buf.size || !g_vk.staging_buf.mapped) {
        vk_destroy_texture(out);
        return false;
    }
    memset(g_vk.staging_buf.mapped, 0, bytes);
    if (!vk_begin_upload_cmd()) {
        vk_destroy_texture(out);
        return false;
    }
    vk_cmd_image_barrier(
        g_vk.upload_cmd, out->img,
        VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        0, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT
    );
    VkBufferImageCopy region = {0};
    region.imageSubresource.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
    region.imageSubresource.layerCount = 1;
    region.imageExtent.width = w;
    region.imageExtent.height = h;
    region.imageExtent.depth = 1;
    vkCmdCopyBufferToImage(
        g_vk.upload_cmd, g_vk.staging_buf.buf, out->img,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region
    );
    vk_cmd_image_barrier(
        g_vk.upload_cmd, out->img,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
    );
    if (!vk_end_upload_cmd()) {
        vk_destroy_texture(out);
        return false;
    }
    return true;
}

static void vk_upload_texture_rows(ZiuiVkTexture *tex, uint32_t bpp, int32_t y0, int32_t rows, const uint8_t *pixels) {
    if (!g_vk.ready || !tex || !tex->img || !pixels || rows <= 0 || y0 < 0) return;
    if ((uint32_t)y0 >= tex->h) return;
    if ((uint32_t)(y0 + rows) > tex->h) rows = (int32_t)tex->h - y0;
    if (rows <= 0) return;

    size_t bytes = (size_t)tex->w * (size_t)rows * (size_t)bpp;
    if (bytes > g_vk.staging_buf.size) return;

    memcpy(g_vk.staging_buf.mapped, pixels, bytes);
    if (!vk_begin_upload_cmd()) return;

    vk_cmd_image_barrier(
        g_vk.upload_cmd, tex->img,
        VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        VK_ACCESS_SHADER_READ_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT
    );

    VkBufferImageCopy region = {0};
    region.imageSubresource.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
    region.imageSubresource.layerCount = 1;
    region.imageOffset.y = y0;
    region.imageExtent.width = tex->w;
    region.imageExtent.height = (uint32_t)rows;
    region.imageExtent.depth = 1;
    vkCmdCopyBufferToImage(
        g_vk.upload_cmd, g_vk.staging_buf.buf, tex->img,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region
    );

    vk_cmd_image_barrier(
        g_vk.upload_cmd, tex->img,
        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
    );

    vk_end_upload_cmd();
}

static VkShaderModule vk_create_shader_module(const uint32_t *code, size_t size_bytes) {
    VkShaderModuleCreateInfo ci = {0};
    ci.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    ci.codeSize = size_bytes;
    ci.pCode = code;
    VkShaderModule mod = VK_NULL_HANDLE;
    if (vkCreateShaderModule(g_vk.device, &ci, NULL, &mod) != VK_SUCCESS) return VK_NULL_HANDLE;
    return mod;
}

static bool vk_create_pipelines(void) {
    VkShaderModule quad_vs = vk_create_shader_module(ziui_vk_quad_vert_spv, sizeof(ziui_vk_quad_vert_spv));
    VkShaderModule quad_fs = vk_create_shader_module(ziui_vk_quad_frag_spv, sizeof(ziui_vk_quad_frag_spv));
    VkShaderModule sdf_vs  = vk_create_shader_module(ziui_vk_sdf_vert_spv, sizeof(ziui_vk_sdf_vert_spv));
    VkShaderModule sdf_fs  = vk_create_shader_module(ziui_vk_sdf_frag_spv, sizeof(ziui_vk_sdf_frag_spv));
    if (!quad_vs || !quad_fs || !sdf_vs || !sdf_fs) {
        if (quad_vs) vkDestroyShaderModule(g_vk.device, quad_vs, NULL);
        if (quad_fs) vkDestroyShaderModule(g_vk.device, quad_fs, NULL);
        if (sdf_vs)  vkDestroyShaderModule(g_vk.device, sdf_vs, NULL);
        if (sdf_fs)  vkDestroyShaderModule(g_vk.device, sdf_fs, NULL);
        return false;
    }

    VkPushConstantRange pcr = {0};
    pcr.stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT;
    pcr.offset = 0;
    pcr.size = sizeof(ZiuiVkPush);

    VkPipelineLayoutCreateInfo plci = {0};
    plci.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    plci.setLayoutCount = 1;
    plci.pSetLayouts = &g_vk.desc_layout;
    plci.pushConstantRangeCount = 1;
    plci.pPushConstantRanges = &pcr;
    if (vkCreatePipelineLayout(g_vk.device, &plci, NULL, &g_vk.pipe_layout) != VK_SUCCESS) {
        vkDestroyShaderModule(g_vk.device, quad_vs, NULL);
        vkDestroyShaderModule(g_vk.device, quad_fs, NULL);
        vkDestroyShaderModule(g_vk.device, sdf_vs, NULL);
        vkDestroyShaderModule(g_vk.device, sdf_fs, NULL);
        return false;
    }

    VkPipelineInputAssemblyStateCreateInfo ia = {0};
    ia.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;

    VkPipelineViewportStateCreateInfo vp = {0};
    vp.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    vp.viewportCount = 1;
    vp.scissorCount = 1;

    VkPipelineRasterizationStateCreateInfo rs = {0};
    rs.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    rs.polygonMode = VK_POLYGON_MODE_FILL;
    rs.cullMode = VK_CULL_MODE_NONE;
    rs.frontFace = VK_FRONT_FACE_CLOCKWISE;
    rs.lineWidth = 1.0f;

    VkPipelineMultisampleStateCreateInfo ms = {0};
    ms.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;

    VkPipelineColorBlendAttachmentState cb_att = {0};
    cb_att.blendEnable = VK_TRUE;
    cb_att.srcColorBlendFactor = VK_BLEND_FACTOR_SRC_ALPHA;
    cb_att.dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    cb_att.colorBlendOp = VK_BLEND_OP_ADD;
    cb_att.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
    cb_att.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    cb_att.alphaBlendOp = VK_BLEND_OP_ADD;
    cb_att.colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT |
                            VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT;

    VkPipelineColorBlendStateCreateInfo cb = {0};
    cb.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    cb.attachmentCount = 1;
    cb.pAttachments = &cb_att;

    VkDynamicState dyn_states[2] = { VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR };
    VkPipelineDynamicStateCreateInfo dyn = {0};
    dyn.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
    dyn.dynamicStateCount = 2;
    dyn.pDynamicStates = dyn_states;

    /* 1. Quad pipeline */
    VkPipelineShaderStageCreateInfo quad_stages[2] = {0};
    quad_stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    quad_stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    quad_stages[0].module = quad_vs;
    quad_stages[0].pName = "main";
    quad_stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    quad_stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
    quad_stages[1].module = quad_fs;
    quad_stages[1].pName = "main";

    VkVertexInputBindingDescription quad_bind = {0};
    quad_bind.binding = 0;
    quad_bind.stride = sizeof(ZiuiVkVertex);
    quad_bind.inputRate = VK_VERTEX_INPUT_RATE_VERTEX;

    VkVertexInputAttributeDescription quad_attrs[3] = {
        { 0, 0, VK_FORMAT_R32G32_SFLOAT, offsetof(ZiuiVkVertex, x) },
        { 1, 0, VK_FORMAT_R32G32_SFLOAT, offsetof(ZiuiVkVertex, u) },
        { 2, 0, VK_FORMAT_R8G8B8A8_UNORM, offsetof(ZiuiVkVertex, rgba) },
    };

    VkPipelineVertexInputStateCreateInfo quad_vi = {0};
    quad_vi.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
    quad_vi.vertexBindingDescriptionCount = 1;
    quad_vi.pVertexBindingDescriptions = &quad_bind;
    quad_vi.vertexAttributeDescriptionCount = 3;
    quad_vi.pVertexAttributeDescriptions = quad_attrs;

    VkGraphicsPipelineCreateInfo pci = {0};
    pci.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    pci.stageCount = 2;
    pci.pStages = quad_stages;
    pci.pVertexInputState = &quad_vi;
    pci.pInputAssemblyState = &ia;
    pci.pViewportState = &vp;
    pci.pRasterizationState = &rs;
    pci.pMultisampleState = &ms;
    pci.pColorBlendState = &cb;
    pci.pDynamicState = &dyn;
    pci.layout = g_vk.pipe_layout;
    pci.renderPass = g_vk.render_pass;
    pci.subpass = 0;

    bool ok = (vkCreateGraphicsPipelines(g_vk.device, VK_NULL_HANDLE, 1, &pci, NULL, &g_vk.quad_pip) == VK_SUCCESS);

    /* 2. Fade pipeline (same quad shaders, ZERO / CONSTANT_ALPHA blend for whole-surface opacity) */
    if (ok) {
        VkPipelineColorBlendAttachmentState fade_att = cb_att;
        fade_att.srcColorBlendFactor = VK_BLEND_FACTOR_ZERO;
        fade_att.dstColorBlendFactor = VK_BLEND_FACTOR_CONSTANT_ALPHA;
        fade_att.srcAlphaBlendFactor = VK_BLEND_FACTOR_ZERO;
        fade_att.dstAlphaBlendFactor = VK_BLEND_FACTOR_CONSTANT_ALPHA;

        VkPipelineColorBlendStateCreateInfo fade_cb = cb;
        fade_cb.pAttachments = &fade_att;

        VkDynamicState fade_dyn_states[3] = {
            VK_DYNAMIC_STATE_VIEWPORT,
            VK_DYNAMIC_STATE_SCISSOR,
            VK_DYNAMIC_STATE_BLEND_CONSTANTS,
        };
        VkPipelineDynamicStateCreateInfo fade_dyn = {0};
        fade_dyn.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
        fade_dyn.dynamicStateCount = 3;
        fade_dyn.pDynamicStates = fade_dyn_states;

        VkGraphicsPipelineCreateInfo fpci = pci;
        fpci.pColorBlendState = &fade_cb;
        fpci.pDynamicState = &fade_dyn;
        ok = (vkCreateGraphicsPipelines(g_vk.device, VK_NULL_HANDLE, 1, &fpci, NULL, &g_vk.fade_pip) == VK_SUCCESS);
    }

    /* 3. SDF instanced rounded-rect pipeline */
    if (ok) {
        VkPipelineShaderStageCreateInfo sdf_stages[2] = {0};
        sdf_stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        sdf_stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
        sdf_stages[0].module = sdf_vs;
        sdf_stages[0].pName = "main";
        sdf_stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        sdf_stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
        sdf_stages[1].module = sdf_fs;
        sdf_stages[1].pName = "main";

        VkVertexInputBindingDescription sdf_binds[2] = {
            { 0, 2 * sizeof(float), VK_VERTEX_INPUT_RATE_VERTEX },
            { 1, sizeof(ZiuiVkSdfRect), VK_VERTEX_INPUT_RATE_INSTANCE },
        };
        VkVertexInputAttributeDescription sdf_attrs[6] = {
            { 0, 0, VK_FORMAT_R32G32_SFLOAT, 0 },
            { 1, 1, VK_FORMAT_R32G32B32A32_SFLOAT, offsetof(ZiuiVkSdfRect, x) },
            { 2, 1, VK_FORMAT_R8G8B8A8_UNORM,      offsetof(ZiuiVkSdfRect, radii) },
            { 3, 1, VK_FORMAT_R32G32_SFLOAT,       offsetof(ZiuiVkSdfRect, border_w) },
            { 4, 1, VK_FORMAT_R8G8B8A8_UNORM,      offsetof(ZiuiVkSdfRect, fill_rgba) },
            { 5, 1, VK_FORMAT_R8G8B8A8_UNORM,      offsetof(ZiuiVkSdfRect, border_rgba) },
        };

        VkPipelineVertexInputStateCreateInfo sdf_vi = {0};
        sdf_vi.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
        sdf_vi.vertexBindingDescriptionCount = 2;
        sdf_vi.pVertexBindingDescriptions = sdf_binds;
        sdf_vi.vertexAttributeDescriptionCount = 6;
        sdf_vi.pVertexAttributeDescriptions = sdf_attrs;

        VkGraphicsPipelineCreateInfo spci = pci;
        spci.pStages = sdf_stages;
        spci.pVertexInputState = &sdf_vi;
        ok = (vkCreateGraphicsPipelines(g_vk.device, VK_NULL_HANDLE, 1, &spci, NULL, &g_vk.sdf_pip) == VK_SUCCESS);
    }

    vkDestroyShaderModule(g_vk.device, quad_vs, NULL);
    vkDestroyShaderModule(g_vk.device, quad_fs, NULL);
    vkDestroyShaderModule(g_vk.device, sdf_vs, NULL);
    vkDestroyShaderModule(g_vk.device, sdf_fs, NULL);
    return ok;
}

static bool vk_device_supports_swapchain(VkPhysicalDevice pd) {
    uint32_t ext_count = 0;
    vkEnumerateDeviceExtensionProperties(pd, NULL, &ext_count, NULL);
    if (ext_count == 0) return false;
    VkExtensionProperties *exts = (VkExtensionProperties *)malloc(ext_count * sizeof(VkExtensionProperties));
    if (!exts) return false;
    vkEnumerateDeviceExtensionProperties(pd, NULL, &ext_count, exts);
    bool found = false;
    for (uint32_t i = 0; i < ext_count; ++i) {
        if (strcmp(exts[i].extensionName, VK_KHR_SWAPCHAIN_EXTENSION_NAME) == 0) {
            found = true;
            break;
        }
    }
    free(exts);
    return found;
}

static int vk_score_device(VkPhysicalDevice pd, struct wl_display *wl_display, uint32_t *out_qfam) {
    if (!vk_device_supports_swapchain(pd)) return -1;

    uint32_t qcount = 0;
    vkGetPhysicalDeviceQueueFamilyProperties(pd, &qcount, NULL);
    if (qcount == 0) return -1;
    VkQueueFamilyProperties *qprops = (VkQueueFamilyProperties *)malloc(qcount * sizeof(VkQueueFamilyProperties));
    if (!qprops) return -1;
    vkGetPhysicalDeviceQueueFamilyProperties(pd, &qcount, qprops);

    uint32_t chosen = UINT32_MAX;
    for (uint32_t i = 0; i < qcount; ++i) {
        if ((qprops[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) &&
            vkGetPhysicalDeviceWaylandPresentationSupportKHR(pd, i, wl_display)) {
            chosen = i;
            break;
        }
    }
    free(qprops);
    if (chosen == UINT32_MAX) return -1;

    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(pd, &props);
    *out_qfam = chosen;
    switch (props.deviceType) {
        case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:   return 1000;
        case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU: return 800;
        case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU:    return 600;
        case VK_PHYSICAL_DEVICE_TYPE_CPU:            return 200;
        default:                                     return 100;
    }
}

static void vk_destroy_swapchain_only(ZiuiVkSurface *s) {
    if (!s) return;
    for (uint32_t i = 0; i < s->image_count; ++i) {
        if (s->fbs[i]) vkDestroyFramebuffer(g_vk.device, s->fbs[i], NULL);
        if (s->views[i]) vkDestroyImageView(g_vk.device, s->views[i], NULL);
        s->fbs[i] = VK_NULL_HANDLE;
        s->views[i] = VK_NULL_HANDLE;
        s->images[i] = VK_NULL_HANDLE;
    }
    s->image_count = 0;
    if (s->swapchain) {
        vkDestroySwapchainKHR(g_vk.device, s->swapchain, NULL);
        s->swapchain = VK_NULL_HANDLE;
    }
}

static bool vk_recreate_swapchain(ZiuiVkSurface *s) {
    if (!g_vk.ready || !s || !s->in_use || !s->vk_surface) return false;
    if (s->target_w == 0 || s->target_h == 0) return false;

    vkDeviceWaitIdle(g_vk.device);

    VkSurfaceCapabilitiesKHR caps;
    if (vkGetPhysicalDeviceSurfaceCapabilitiesKHR(g_vk.phys_dev, s->vk_surface, &caps) != VK_SUCCESS) {
        return false;
    }

    VkExtent2D extent;
    if (caps.currentExtent.width != UINT32_MAX && caps.currentExtent.height != UINT32_MAX &&
        caps.currentExtent.width > 0 && caps.currentExtent.height > 0) {
        extent = caps.currentExtent;
    } else {
        extent.width = s->target_w;
        extent.height = s->target_h;
        if (extent.width < caps.minImageExtent.width) extent.width = caps.minImageExtent.width;
        if (extent.width > caps.maxImageExtent.width) extent.width = caps.maxImageExtent.width;
        if (extent.height < caps.minImageExtent.height) extent.height = caps.minImageExtent.height;
        if (extent.height > caps.maxImageExtent.height) extent.height = caps.maxImageExtent.height;
    }
    if (extent.width == 0 || extent.height == 0) return false;

    uint32_t min_imgs = caps.minImageCount + 1;
    if (min_imgs < 2) min_imgs = 2;
    if (caps.maxImageCount > 0 && min_imgs > caps.maxImageCount) min_imgs = caps.maxImageCount;
    if (min_imgs > ZIUI_VK_MAX_SWAPCHAIN_IMAGES) min_imgs = ZIUI_VK_MAX_SWAPCHAIN_IMAGES;

    /* Validate swapchain format & color space against surface formats */
    VkColorSpaceKHR chosen_cs = VK_COLOR_SPACE_SRGB_NONLINEAR_KHR;
    bool fmt_supported = false;
    uint32_t fmt_count = 0;
    if (vkGetPhysicalDeviceSurfaceFormatsKHR(g_vk.phys_dev, s->vk_surface, &fmt_count, NULL) == VK_SUCCESS && fmt_count > 0) {
        VkSurfaceFormatKHR *fmts = (VkSurfaceFormatKHR *)malloc(fmt_count * sizeof(VkSurfaceFormatKHR));
        if (fmts) {
            if (vkGetPhysicalDeviceSurfaceFormatsKHR(g_vk.phys_dev, s->vk_surface, &fmt_count, fmts) == VK_SUCCESS) {
                for (uint32_t i = 0; i < fmt_count; ++i) {
                    if (fmts[i].format == g_vk.swapchain_format && fmts[i].colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR) {
                        chosen_cs = fmts[i].colorSpace;
                        fmt_supported = true;
                        break;
                    }
                    if (!fmt_supported && fmts[i].format == g_vk.swapchain_format) {
                        chosen_cs = fmts[i].colorSpace;
                        fmt_supported = true;
                    }
                }
            }
            free(fmts);
        }
    }
    if (!fmt_supported) {
        fprintf(stderr, "ziui_vk: surface does not support format %d\n", (int)g_vk.swapchain_format);
        return false;
    }

    /* Pick premultiplied alpha for Wayland transparency */
    VkCompositeAlphaFlagBitsKHR comp_alpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
    if (caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR) {
        comp_alpha = VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR;
    } else if (caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR) {
        comp_alpha = VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR;
    } else if (caps.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR) {
        comp_alpha = VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR;
    }
    s->premultiplied = (comp_alpha == VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR);

    /* Prefer IMMEDIATE (synchronous wl_surface.commit without blocking; Wayland frame_cb paces draws),
     * falling back to FIFO (also synchronous commit). Avoid MAILBOX because Mesa Wayland WSI
     * uses an async present thread that can commit AFTER river_window_manager_v1.update_rendering_finish. */
    VkPresentModeKHR present_mode = VK_PRESENT_MODE_FIFO_KHR;
    uint32_t pm_count = 0;
    if (vkGetPhysicalDeviceSurfacePresentModesKHR(g_vk.phys_dev, s->vk_surface, &pm_count, NULL) == VK_SUCCESS && pm_count > 0) {
        VkPresentModeKHR *pms = (VkPresentModeKHR *)malloc(pm_count * sizeof(VkPresentModeKHR));
        if (pms) {
            if (vkGetPhysicalDeviceSurfacePresentModesKHR(g_vk.phys_dev, s->vk_surface, &pm_count, pms) == VK_SUCCESS) {
                for (uint32_t i = 0; i < pm_count; ++i) {
                    if (pms[i] == VK_PRESENT_MODE_IMMEDIATE_KHR) { present_mode = VK_PRESENT_MODE_IMMEDIATE_KHR; break; }
                }
            }
            free(pms);
        }
    }

    VkSwapchainKHR old_sc = s->swapchain;
    for (uint32_t i = 0; i < s->image_count; ++i) {
        if (s->fbs[i]) vkDestroyFramebuffer(g_vk.device, s->fbs[i], NULL);
        if (s->views[i]) vkDestroyImageView(g_vk.device, s->views[i], NULL);
        s->fbs[i] = VK_NULL_HANDLE;
        s->views[i] = VK_NULL_HANDLE;
    }
    s->image_count = 0;

    VkSwapchainCreateInfoKHR sci = {0};
    sci.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR;
    sci.surface = s->vk_surface;
    sci.minImageCount = min_imgs;
    sci.imageFormat = g_vk.swapchain_format;
    sci.imageColorSpace = chosen_cs;
    sci.imageExtent = extent;
    sci.imageArrayLayers = 1;
    sci.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
    sci.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE;
    sci.preTransform = caps.currentTransform;
    sci.compositeAlpha = comp_alpha;
    sci.presentMode = present_mode;
    sci.clipped = VK_TRUE;
    sci.oldSwapchain = old_sc;

    VkSwapchainKHR new_sc = VK_NULL_HANDLE;
    VkResult res = vkCreateSwapchainKHR(g_vk.device, &sci, NULL, &new_sc);
    if (old_sc) vkDestroySwapchainKHR(g_vk.device, old_sc, NULL);
    if (res != VK_SUCCESS) {
        fprintf(stderr, "ziui_vk: vkCreateSwapchainKHR failed (%d) extent=%ux%u\n", (int)res, extent.width, extent.height);
        s->swapchain = VK_NULL_HANDLE;
        return false;
    }
    s->swapchain = new_sc;

    uint32_t count = 0;
    if (vkGetSwapchainImagesKHR(g_vk.device, s->swapchain, &count, NULL) != VK_SUCCESS ||
        count == 0 || count > ZIUI_VK_MAX_SWAPCHAIN_IMAGES) {
        fprintf(stderr, "ziui_vk: unsupported swapchain image count %u\n", count);
        vk_destroy_swapchain_only(s);
        return false;
    }
    if (vkGetSwapchainImagesKHR(g_vk.device, s->swapchain, &count, s->images) != VK_SUCCESS) {
        vk_destroy_swapchain_only(s);
        return false;
    }
    s->image_count = count;

    for (uint32_t i = 0; i < count; ++i) {
        VkImageViewCreateInfo ivci = {0};
        ivci.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
        ivci.image = s->images[i];
        ivci.viewType = VK_IMAGE_VIEW_TYPE_2D;
        ivci.format = g_vk.swapchain_format;
        ivci.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
        ivci.subresourceRange.levelCount = 1;
        ivci.subresourceRange.layerCount = 1;
        if (vkCreateImageView(g_vk.device, &ivci, NULL, &s->views[i]) != VK_SUCCESS) {
            vk_destroy_swapchain_only(s);
            return false;
        }

        VkFramebufferCreateInfo fbci = {0};
        fbci.sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
        fbci.renderPass = g_vk.render_pass;
        fbci.attachmentCount = 1;
        fbci.pAttachments = &s->views[i];
        fbci.width = extent.width;
        fbci.height = extent.height;
        fbci.layers = 1;
        if (vkCreateFramebuffer(g_vk.device, &fbci, NULL, &s->fbs[i]) != VK_SUCCESS) {
            vk_destroy_swapchain_only(s);
            return false;
        }
    }

    s->width = extent.width;
    s->height = extent.height;
    s->needs_recreate = false;
    return true;
}

bool ziui_vk_init(struct wl_display *wl_display) {
    if (g_vk.ready) return true;
    memset(&g_vk, 0, sizeof(g_vk));
    g_vk.wl_display = wl_display;
    g_vk.current_surface_id = -1;
    g_vk.swapchain_format = VK_FORMAT_B8G8R8A8_UNORM;

    VkApplicationInfo app_info = {0};
    app_info.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
    app_info.pApplicationName = "ziui";
    app_info.applicationVersion = VK_MAKE_VERSION(0, 1, 0);
    app_info.pEngineName = "ziui-vk";
    app_info.engineVersion = VK_MAKE_VERSION(0, 1, 0);
    app_info.apiVersion = VK_API_VERSION_1_1;

    const char *inst_exts[2] = {
        VK_KHR_SURFACE_EXTENSION_NAME,
        VK_KHR_WAYLAND_SURFACE_EXTENSION_NAME,
    };
    VkInstanceCreateInfo ici = {0};
    ici.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    ici.pApplicationInfo = &app_info;
    ici.enabledExtensionCount = 2;
    ici.ppEnabledExtensionNames = inst_exts;

    if (vkCreateInstance(&ici, NULL, &g_vk.instance) != VK_SUCCESS) {
        fprintf(stderr, "ziui_vk: vkCreateInstance failed\n");
        return false;
    }

    uint32_t dev_count = 0;
    vkEnumeratePhysicalDevices(g_vk.instance, &dev_count, NULL);
    if (dev_count == 0) {
        fprintf(stderr, "ziui_vk: no Vulkan physical devices found\n");
        goto fail;
    }
    VkPhysicalDevice *devs = (VkPhysicalDevice *)malloc(dev_count * sizeof(VkPhysicalDevice));
    if (!devs) goto fail;
    vkEnumeratePhysicalDevices(g_vk.instance, &dev_count, devs);

    int best_score = -1;
    uint32_t best_qfam = 0;
    VkPhysicalDevice best_pd = VK_NULL_HANDLE;
    for (uint32_t i = 0; i < dev_count; ++i) {
        uint32_t qf = 0;
        int sc = vk_score_device(devs[i], wl_display, &qf);
        if (sc > best_score) {
            best_score = sc;
            best_qfam = qf;
            best_pd = devs[i];
        }
    }
    free(devs);
    if (!best_pd) {
        fprintf(stderr, "ziui_vk: no suitable Wayland Vulkan GPU found\n");
        goto fail;
    }
    g_vk.phys_dev = best_pd;
    g_vk.queue_family = best_qfam;
    vkGetPhysicalDeviceMemoryProperties(g_vk.phys_dev, &g_vk.mem_props);

    VkPhysicalDeviceProperties pd_props;
    vkGetPhysicalDeviceProperties(g_vk.phys_dev, &pd_props);
    fprintf(stderr, "ziui_vk: using device '%s'\n", pd_props.deviceName);

    float qprio = 1.0f;
    VkDeviceQueueCreateInfo qci = {0};
    qci.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
    qci.queueFamilyIndex = g_vk.queue_family;
    qci.queueCount = 1;
    qci.pQueuePriorities = &qprio;

    const char *dev_exts[1] = { VK_KHR_SWAPCHAIN_EXTENSION_NAME };
    VkDeviceCreateInfo dci = {0};
    dci.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
    dci.queueCreateInfoCount = 1;
    dci.pQueueCreateInfos = &qci;
    dci.enabledExtensionCount = 1;
    dci.ppEnabledExtensionNames = dev_exts;
    if (vkCreateDevice(g_vk.phys_dev, &dci, NULL, &g_vk.device) != VK_SUCCESS) {
        fprintf(stderr, "ziui_vk: vkCreateDevice failed\n");
        goto fail;
    }
    vkGetDeviceQueue(g_vk.device, g_vk.queue_family, 0, &g_vk.queue);

    /* Render pass (single B8G8R8A8_UNORM color attachment) */
    VkAttachmentDescription att = {0};
    att.format = g_vk.swapchain_format;
    att.samples = VK_SAMPLE_COUNT_1_BIT;
    att.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
    att.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
    att.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    att.stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
    att.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    att.finalLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;

    VkAttachmentReference color_ref = { 0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL };
    VkSubpassDescription subpass = {0};
    subpass.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    subpass.colorAttachmentCount = 1;
    subpass.pColorAttachments = &color_ref;

    VkSubpassDependency dep = {0};
    dep.srcSubpass = VK_SUBPASS_EXTERNAL;
    dep.dstSubpass = 0;
    dep.srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dep.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dep.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;

    VkRenderPassCreateInfo rpci = {0};
    rpci.sType = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
    rpci.attachmentCount = 1;
    rpci.pAttachments = &att;
    rpci.subpassCount = 1;
    rpci.pSubpasses = &subpass;
    rpci.dependencyCount = 1;
    rpci.pDependencies = &dep;
    if (vkCreateRenderPass(g_vk.device, &rpci, NULL, &g_vk.render_pass) != VK_SUCCESS) goto fail;

    /* Command pool + command buffers + sync primitives */
    VkCommandPoolCreateInfo cpci = {0};
    cpci.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
    cpci.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
    cpci.queueFamilyIndex = g_vk.queue_family;
    if (vkCreateCommandPool(g_vk.device, &cpci, NULL, &g_vk.cmd_pool) != VK_SUCCESS) goto fail;

    VkCommandBuffer cbs[2];
    VkCommandBufferAllocateInfo cbai = {0};
    cbai.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    cbai.commandPool = g_vk.cmd_pool;
    cbai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    cbai.commandBufferCount = 2;
    if (vkAllocateCommandBuffers(g_vk.device, &cbai, cbs) != VK_SUCCESS) goto fail;
    g_vk.draw_cmd = cbs[0];
    g_vk.upload_cmd = cbs[1];

    VkFenceCreateInfo fci = {0};
    fci.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
    fci.flags = VK_FENCE_CREATE_SIGNALED_BIT;
    if (vkCreateFence(g_vk.device, &fci, NULL, &g_vk.draw_fence) != VK_SUCCESS) goto fail;
    if (vkCreateFence(g_vk.device, &fci, NULL, &g_vk.upload_fence) != VK_SUCCESS) goto fail;

    VkSemaphoreCreateInfo sci = {0};
    sci.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
    if (vkCreateSemaphore(g_vk.device, &sci, NULL, &g_vk.img_avail_sem) != VK_SUCCESS) goto fail;

    /* Sampler + Descriptors */
    VkSamplerCreateInfo smpci = {0};
    smpci.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
    smpci.magFilter = VK_FILTER_LINEAR;
    smpci.minFilter = VK_FILTER_LINEAR;
    smpci.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST;
    smpci.addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    smpci.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    smpci.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    if (vkCreateSampler(g_vk.device, &smpci, NULL, &g_vk.linear_sampler) != VK_SUCCESS) goto fail;

    VkDescriptorSetLayoutBinding dslb = {0};
    dslb.binding = 0;
    dslb.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    dslb.descriptorCount = 1;
    dslb.stageFlags = VK_SHADER_STAGE_FRAGMENT_BIT;

    VkDescriptorSetLayoutCreateInfo dslci = {0};
    dslci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    dslci.bindingCount = 1;
    dslci.pBindings = &dslb;
    if (vkCreateDescriptorSetLayout(g_vk.device, &dslci, NULL, &g_vk.desc_layout) != VK_SUCCESS) goto fail;

    VkDescriptorPoolSize dps = { VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 2 };
    VkDescriptorPoolCreateInfo dpci = {0};
    dpci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    dpci.maxSets = 2;
    dpci.poolSizeCount = 1;
    dpci.pPoolSizes = &dps;
    if (vkCreateDescriptorPool(g_vk.device, &dpci, NULL, &g_vk.desc_pool) != VK_SUCCESS) goto fail;

    VkDescriptorSetLayout layouts[2] = { g_vk.desc_layout, g_vk.desc_layout };
    VkDescriptorSet sets[2];
    VkDescriptorSetAllocateInfo dsai = {0};
    dsai.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    dsai.descriptorPool = g_vk.desc_pool;
    dsai.descriptorSetCount = 2;
    dsai.pSetLayouts = layouts;
    if (vkAllocateDescriptorSets(g_vk.device, &dsai, sets) != VK_SUCCESS) goto fail;
    g_vk.font_desc_set = sets[0];
    g_vk.icon_desc_set = sets[1];

    /* Buffers */
    VkMemoryPropertyFlags host_flags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    if (!vk_create_buffer(ZIUI_VK_STAGING_SIZE, VK_BUFFER_USAGE_TRANSFER_SRC_BIT, host_flags, true, &g_vk.staging_buf)) goto fail;
    if (!vk_create_buffer(ZIUI_VK_MAX_VERTICES * sizeof(ZiuiVkVertex), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, host_flags, true, &g_vk.vbo)) goto fail;
    if (!vk_create_buffer(ZIUI_VK_MAX_INDICES * sizeof(uint16_t), VK_BUFFER_USAGE_INDEX_BUFFER_BIT, host_flags, true, &g_vk.ibo)) goto fail;
    if (!vk_create_buffer(4 * 2 * sizeof(float), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, host_flags, true, &g_vk.sdf_unit_vbo)) goto fail;
    if (!vk_create_buffer(ZIUI_VK_MAX_SDF_RECTS * sizeof(ZiuiVkSdfRect), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, host_flags, true, &g_vk.sdf_inst_vbo)) goto fail;
    if (!vk_create_buffer(4 * sizeof(ZiuiVkVertex), VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, host_flags, true, &g_vk.fade_vbo)) goto fail;

    /* Fill static quad index buffer & SDF unit quad */
    uint16_t *indices = (uint16_t *)g_vk.ibo.mapped;
    for (uint32_t q = 0; q < ZIUI_VK_MAX_QUADS; ++q) {
        uint16_t v = (uint16_t)(q * 4);
        indices[q * 6 + 0] = v + 0;
        indices[q * 6 + 1] = v + 1;
        indices[q * 6 + 2] = v + 2;
        indices[q * 6 + 3] = v + 0;
        indices[q * 6 + 4] = v + 2;
        indices[q * 6 + 5] = v + 3;
    }
    static const float unit_quad[8] = {
        0.0f, 0.0f,
        1.0f, 0.0f,
        1.0f, 1.0f,
        0.0f, 1.0f,
    };
    memcpy(g_vk.sdf_unit_vbo.mapped, unit_quad, sizeof(unit_quad));

    /* Textures (font atlas R8 + icon/thumbnail atlas RGBA8) */
    if (!vk_create_texture(ZIUI_VK_ATLAS_DIM, ZIUI_VK_ATLAS_DIM, VK_FORMAT_R8_UNORM, 1, &g_vk.font_atlas)) goto fail;
    if (!vk_create_texture(ZIUI_VK_ICON_ATLAS_DIM, ZIUI_VK_ICON_ATLAS_DIM, VK_FORMAT_R8G8B8A8_UNORM, 4, &g_vk.icon_atlas)) goto fail;

    VkDescriptorImageInfo font_ii = { g_vk.linear_sampler, g_vk.font_atlas.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    VkDescriptorImageInfo icon_ii = { g_vk.linear_sampler, g_vk.icon_atlas.view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    VkWriteDescriptorSet writes[2] = {0};
    writes[0].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    writes[0].dstSet = g_vk.font_desc_set;
    writes[0].dstBinding = 0;
    writes[0].descriptorCount = 1;
    writes[0].descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    writes[0].pImageInfo = &font_ii;
    writes[1].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    writes[1].dstSet = g_vk.icon_desc_set;
    writes[1].dstBinding = 0;
    writes[1].descriptorCount = 1;
    writes[1].descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    writes[1].pImageInfo = &icon_ii;
    vkUpdateDescriptorSets(g_vk.device, 2, writes, 0, NULL);

    if (!vk_create_pipelines()) goto fail;

    g_vk.ready = true;
    return true;

fail:
    g_vk.ready = true;
    void ziui_vk_shutdown(void);
    ziui_vk_shutdown();
    return false;
}

void ziui_vk_surface_destroy(int32_t id) {
    if (!g_vk.ready || id < 0 || id >= ZIUI_VK_MAX_SURFACES) return;
    ZiuiVkSurface *s = &g_vk.surfaces[id];
    if (!s->in_use) return;
    if (g_vk.device) vkDeviceWaitIdle(g_vk.device);
    vk_destroy_swapchain_only(s);
    if (s->vk_surface && g_vk.instance) {
        vkDestroySurfaceKHR(g_vk.instance, s->vk_surface, NULL);
    }
    memset(s, 0, sizeof(*s));
    if (g_vk.current_surface_id == id) g_vk.current_surface_id = -1;
}

bool ziui_vk_surface_create(int32_t id, struct wl_surface *wl_surface, int32_t fb_w, int32_t fb_h) {
    if (!g_vk.ready || !wl_surface || id < 0 || id >= ZIUI_VK_MAX_SURFACES) return false;
    ZiuiVkSurface *s = &g_vk.surfaces[id];
    if (s->in_use) ziui_vk_surface_destroy(id);

    VkWaylandSurfaceCreateInfoKHR wsci = {0};
    wsci.sType = VK_STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR;
    wsci.display = g_vk.wl_display;
    wsci.surface = wl_surface;
    if (vkCreateWaylandSurfaceKHR(g_vk.instance, &wsci, NULL, &s->vk_surface) != VK_SUCCESS) {
        fprintf(stderr, "ziui_vk: vkCreateWaylandSurfaceKHR failed for surface %d\n", id);
        return false;
    }

    VkBool32 supported = VK_FALSE;
    vkGetPhysicalDeviceSurfaceSupportKHR(g_vk.phys_dev, g_vk.queue_family, s->vk_surface, &supported);
    if (!supported) {
        vkDestroySurfaceKHR(g_vk.instance, s->vk_surface, NULL);
        s->vk_surface = VK_NULL_HANDLE;
        return false;
    }

    s->in_use = true;
    s->wl_surface = wl_surface;
    s->target_w = (uint32_t)(fb_w > 0 ? fb_w : 1);
    s->target_h = (uint32_t)(fb_h > 0 ? fb_h : 1);
    s->needs_recreate = true;
    return true;
}

void ziui_vk_surface_resize(int32_t id, int32_t fb_w, int32_t fb_h) {
    if (!g_vk.ready || id < 0 || id >= ZIUI_VK_MAX_SURFACES) return;
    ZiuiVkSurface *s = &g_vk.surfaces[id];
    if (!s->in_use) return;
    uint32_t w = (uint32_t)(fb_w > 0 ? fb_w : 1);
    uint32_t h = (uint32_t)(fb_h > 0 ? fb_h : 1);
    if (s->target_w != w || s->target_h != h) {
        s->target_w = w;
        s->target_h = h;
        s->needs_recreate = true;
    }
}

bool ziui_vk_set_current_surface(int32_t id) {
    if (!g_vk.ready || id < 0 || id >= ZIUI_VK_MAX_SURFACES) return false;
    if (!g_vk.surfaces[id].in_use) return false;
    g_vk.current_surface_id = id;
    return true;
}

void ziui_vk_shutdown(void) {
    if (!g_vk.ready) return;
    if (g_vk.device) vkDeviceWaitIdle(g_vk.device);

    for (int32_t i = 0; i < ZIUI_VK_MAX_SURFACES; ++i) {
        if (g_vk.surfaces[i].in_use) ziui_vk_surface_destroy(i);
    }

    if (g_vk.device) {
        if (g_vk.quad_pip) vkDestroyPipeline(g_vk.device, g_vk.quad_pip, NULL);
        if (g_vk.sdf_pip)  vkDestroyPipeline(g_vk.device, g_vk.sdf_pip, NULL);
        if (g_vk.fade_pip) vkDestroyPipeline(g_vk.device, g_vk.fade_pip, NULL);
        if (g_vk.pipe_layout) vkDestroyPipelineLayout(g_vk.device, g_vk.pipe_layout, NULL);

        vk_destroy_texture(&g_vk.font_atlas);
        vk_destroy_texture(&g_vk.icon_atlas);

        vk_destroy_buffer(&g_vk.vbo);
        vk_destroy_buffer(&g_vk.ibo);
        vk_destroy_buffer(&g_vk.sdf_unit_vbo);
        vk_destroy_buffer(&g_vk.sdf_inst_vbo);
        vk_destroy_buffer(&g_vk.fade_vbo);
        vk_destroy_buffer(&g_vk.staging_buf);

        if (g_vk.desc_pool) vkDestroyDescriptorPool(g_vk.device, g_vk.desc_pool, NULL);
        if (g_vk.desc_layout) vkDestroyDescriptorSetLayout(g_vk.device, g_vk.desc_layout, NULL);
        if (g_vk.linear_sampler) vkDestroySampler(g_vk.device, g_vk.linear_sampler, NULL);

        if (g_vk.img_avail_sem) vkDestroySemaphore(g_vk.device, g_vk.img_avail_sem, NULL);
        if (g_vk.draw_fence) vkDestroyFence(g_vk.device, g_vk.draw_fence, NULL);
        if (g_vk.upload_fence) vkDestroyFence(g_vk.device, g_vk.upload_fence, NULL);
        if (g_vk.cmd_pool) vkDestroyCommandPool(g_vk.device, g_vk.cmd_pool, NULL);
        if (g_vk.render_pass) vkDestroyRenderPass(g_vk.device, g_vk.render_pass, NULL);
        vkDestroyDevice(g_vk.device, NULL);
    }
    if (g_vk.instance) vkDestroyInstance(g_vk.instance, NULL);
    memset(&g_vk, 0, sizeof(g_vk));
    g_vk.current_surface_id = -1;
}

uint32_t ziui_vk_icon_atlas_tex_id(void) {
    return g_vk.ready ? ZIUI_VK_ICON_TEX_ID : 0u;
}

void ziui_vk_upload_atlas_rows(int32_t y0, int32_t rows, const uint8_t *pixels) {
    vk_upload_texture_rows(&g_vk.font_atlas, 1, y0, rows, pixels);
}

void ziui_vk_upload_icon_rows(int32_t y0, int32_t rows, const uint8_t *rgba_pixels) {
    vk_upload_texture_rows(&g_vk.icon_atlas, 4, y0, rows, rgba_pixels);
}

static void vk_recover_sync_objects(void) {
    if (!g_vk.device) return;
    vkDeviceWaitIdle(g_vk.device);
    if (g_vk.draw_fence) vkDestroyFence(g_vk.device, g_vk.draw_fence, NULL);
    VkFenceCreateInfo fci = {0};
    fci.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
    fci.flags = VK_FENCE_CREATE_SIGNALED_BIT;
    g_vk.draw_fence = VK_NULL_HANDLE;
    vkCreateFence(g_vk.device, &fci, NULL, &g_vk.draw_fence);

    if (g_vk.img_avail_sem) vkDestroySemaphore(g_vk.device, g_vk.img_avail_sem, NULL);
    VkSemaphoreCreateInfo sci = {0};
    sci.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
    g_vk.img_avail_sem = VK_NULL_HANDLE;
    vkCreateSemaphore(g_vk.device, &sci, NULL, &g_vk.img_avail_sem);
}

bool ziui_vk_render(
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
    const ZiuiVkVertex *verts,
    uint32_t vert_count,
    const ZiuiVkSdfRect *sdf_rects,
    uint32_t sdf_rect_count,
    const ZiuiVkBatch *batches,
    uint32_t batch_count
) {
    if (!g_vk.ready) return false;
    int32_t sid = g_vk.current_surface_id;
    if (sid < 0 || sid >= ZIUI_VK_MAX_SURFACES) return false;
    ZiuiVkSurface *s = &g_vk.surfaces[sid];
    if (!s->in_use || !s->vk_surface) return false;

    if (fb_w > 0 && fb_h > 0 && ((uint32_t)fb_w != s->target_w || (uint32_t)fb_h != s->target_h)) {
        s->target_w = (uint32_t)fb_w;
        s->target_h = (uint32_t)fb_h;
        s->needs_recreate = true;
    }
    if (!s->swapchain || s->needs_recreate) {
        if (!vk_recreate_swapchain(s)) return false;
    }

    vkWaitForFences(g_vk.device, 1, &g_vk.draw_fence, VK_TRUE, UINT64_MAX);

    uint32_t img_idx = 0;
    VkResult acq = vkAcquireNextImageKHR(g_vk.device, s->swapchain, UINT64_MAX, g_vk.img_avail_sem, VK_NULL_HANDLE, &img_idx);
    if (acq == VK_ERROR_OUT_OF_DATE_KHR) {
        s->needs_recreate = true;
        if (!vk_recreate_swapchain(s)) return false;
        acq = vkAcquireNextImageKHR(g_vk.device, s->swapchain, UINT64_MAX, g_vk.img_avail_sem, VK_NULL_HANDLE, &img_idx);
    }
    if (acq != VK_SUCCESS && acq != VK_SUBOPTIMAL_KHR) {
        fprintf(stderr, "ziui_vk: vkAcquireNextImageKHR failed (%d)\n", (int)acq);
        return false;
    }
    if (img_idx >= s->image_count) {
        vk_recover_sync_objects();
        s->needs_recreate = true;
        return false;
    }

    /* Upload dynamic vertices & SDF instances */
    if (verts && vert_count > 0) {
        if (vert_count > ZIUI_VK_MAX_VERTICES) vert_count = ZIUI_VK_MAX_VERTICES;
        memcpy(g_vk.vbo.mapped, verts, vert_count * sizeof(ZiuiVkVertex));
    }
    if (sdf_rects && sdf_rect_count > 0) {
        if (sdf_rect_count > ZIUI_VK_MAX_SDF_RECTS) sdf_rect_count = ZIUI_VK_MAX_SDF_RECTS;
        memcpy(g_vk.sdf_inst_vbo.mapped, sdf_rects, sdf_rect_count * sizeof(ZiuiVkSdfRect));
    }

    VkCommandBuffer cmd = g_vk.draw_cmd;
    vkResetCommandBuffer(cmd, 0);
    VkCommandBufferBeginInfo cbbi = {0};
    cbbi.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    cbbi.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    if (vkBeginCommandBuffer(cmd, &cbbi) != VK_SUCCESS) {
        vk_recover_sync_objects();
        s->needs_recreate = true;
        return false;
    }

    VkClearValue clear_val = {0};
    float cm = s->premultiplied ? clear_a : 1.0f;
    clear_val.color.float32[0] = clear_r * cm;
    clear_val.color.float32[1] = clear_g * cm;
    clear_val.color.float32[2] = clear_b * cm;
    clear_val.color.float32[3] = clear_a;

    VkRenderPassBeginInfo rpbi = {0};
    rpbi.sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO;
    rpbi.renderPass = g_vk.render_pass;
    rpbi.framebuffer = s->fbs[img_idx];
    rpbi.renderArea.offset.x = 0;
    rpbi.renderArea.offset.y = 0;
    rpbi.renderArea.extent.width = s->width;
    rpbi.renderArea.extent.height = s->height;
    rpbi.clearValueCount = 1;
    rpbi.pClearValues = &clear_val;
    vkCmdBeginRenderPass(cmd, &rpbi, VK_SUBPASS_CONTENTS_INLINE);

    VkViewport vp = { 0.0f, 0.0f, (float)s->width, (float)s->height, 0.0f, 1.0f };
    vkCmdSetViewport(cmd, 0, 1, &vp);
    vkCmdBindIndexBuffer(cmd, g_vk.ibo.buf, 0, VK_INDEX_TYPE_UINT16);

    float inv_w = 1.0f / (logical_w > 0.0f ? logical_w : 1.0f);
    float inv_h = 1.0f / (logical_h > 0.0f ? logical_h : 1.0f);
    float half_inv_dpi = 0.5f * (logical_w / (float)(s->width > 0 ? s->width : 1));

    int active_kind = -1;
    uint32_t bound_tex = UINT32_MAX;
    int bound_rgba = -1;

    if (batches && batch_count > 0 && ((verts && vert_count > 0) || (sdf_rects && sdf_rect_count > 0))) {
        for (uint32_t i = 0; i < batch_count; ++i) {
            const ZiuiVkBatch *b = &batches[i];
            if (b->quad_count == 0 || b->sc_w <= 0 || b->sc_h <= 0) continue;

            int32_t sx = b->sc_x < 0 ? 0 : b->sc_x;
            int32_t sy = b->sc_y < 0 ? 0 : b->sc_y;
            int32_t sx1 = b->sc_x + b->sc_w;
            int32_t sy1 = b->sc_y + b->sc_h;
            if (sx1 > (int32_t)s->width) sx1 = (int32_t)s->width;
            if (sy1 > (int32_t)s->height) sy1 = (int32_t)s->height;
            if (sx1 <= sx || sy1 <= sy) continue;

            VkRect2D sc = { { sx, sy }, { (uint32_t)(sx1 - sx), (uint32_t)(sy1 - sy) } };
            vkCmdSetScissor(cmd, 0, 1, &sc);

            if (b->kind == 1) {
                if (!sdf_rects || b->first_quad > sdf_rect_count || b->quad_count > sdf_rect_count - b->first_quad) {
                    continue;
                }
                if (active_kind != 1) {
                    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, g_vk.sdf_pip);
                    VkBuffer vbs[2] = { g_vk.sdf_unit_vbo.buf, g_vk.sdf_inst_vbo.buf };
                    VkDeviceSize offs[2] = { 0, 0 };
                    vkCmdBindVertexBuffers(cmd, 0, 2, vbs, offs);
                    ZiuiVkPush pc = { { inv_w, inv_h, half_inv_dpi, 0.0f }, { 0.0f, 1.0f, 0.0f, 0.0f } };
                    vkCmdPushConstants(cmd, g_vk.pipe_layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(pc), &pc);
                    active_kind = 1;
                }
                vkCmdDrawIndexed(cmd, 6, b->quad_count, 0, 0, b->first_quad);
                continue;
            }

            uint32_t max_quads = vert_count / 4;
            if (!verts || b->first_quad > max_quads || b->quad_count > max_quads - b->first_quad) {
                continue;
            }

            if (active_kind != 0) {
                vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, g_vk.quad_pip);
                VkDeviceSize off = 0;
                vkCmdBindVertexBuffers(cmd, 0, 1, &g_vk.vbo.buf, &off);
                active_kind = 0;
                bound_tex = UINT32_MAX;
                bound_rgba = -1;
            }

            uint32_t tex_id = (b->gl_tex_id == ZIUI_VK_ICON_TEX_ID) ? ZIUI_VK_ICON_TEX_ID : 0u;
            if (tex_id != bound_tex) {
                VkDescriptorSet ds = (tex_id == ZIUI_VK_ICON_TEX_ID) ? g_vk.icon_desc_set : g_vk.font_desc_set;
                vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, g_vk.pipe_layout, 0, 1, &ds, 0, NULL);
                bound_tex = tex_id;
            }

            int rgba = b->is_rgba ? 1 : 0;
            if (rgba != bound_rgba) {
                ZiuiVkPush pc = { { inv_w, inv_h, 0.0f, 0.0f }, { rgba ? 1.0f : 0.0f, text_gamma, 0.0f, 0.0f } };
                vkCmdPushConstants(cmd, g_vk.pipe_layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(pc), &pc);
                bound_rgba = rgba;
            }

            vkCmdDrawIndexed(cmd, b->quad_count * 6, 1, b->first_quad * 6, 0, 0);
        }
    }

    if (surface_opacity < 0.999f) {
        float op = surface_opacity < 0.0f ? 0.0f : surface_opacity;
        const ZiuiVkVertex fade_quad[4] = {
            { 0.0f,      0.0f,      0.0f, 0.0f, 0 },
            { logical_w, 0.0f,      0.0f, 0.0f, 0 },
            { logical_w, logical_h, 0.0f, 0.0f, 0 },
            { 0.0f,      logical_h, 0.0f, 0.0f, 0 },
        };
        memcpy(g_vk.fade_vbo.mapped, fade_quad, sizeof(fade_quad));

        VkRect2D full_sc = { { 0, 0 }, { s->width, s->height } };
        vkCmdSetScissor(cmd, 0, 1, &full_sc);
        float bc[4] = { 0.0f, 0.0f, 0.0f, op };
        vkCmdSetBlendConstants(cmd, bc);
        vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, g_vk.fade_pip);
        VkDeviceSize off = 0;
        vkCmdBindVertexBuffers(cmd, 0, 1, &g_vk.fade_vbo.buf, &off);
        vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, g_vk.pipe_layout, 0, 1, &g_vk.font_desc_set, 0, NULL);
        ZiuiVkPush pc = { { inv_w, inv_h, 0.0f, 0.0f }, { 0.0f, 1.0f, 0.0f, 0.0f } };
        vkCmdPushConstants(cmd, g_vk.pipe_layout, VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof(pc), &pc);
        vkCmdDrawIndexed(cmd, 6, 1, 0, 0, 0);
    }

    vkCmdEndRenderPass(cmd);
    if (vkEndCommandBuffer(cmd) != VK_SUCCESS) {
        vk_recover_sync_objects();
        s->needs_recreate = true;
        return false;
    }

    vkResetFences(g_vk.device, 1, &g_vk.draw_fence);

    VkPipelineStageFlags wait_stage = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    VkSubmitInfo si = {0};
    si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
    si.waitSemaphoreCount = 1;
    si.pWaitSemaphores = &g_vk.img_avail_sem;
    si.pWaitDstStageMask = &wait_stage;
    si.commandBufferCount = 1;
    si.pCommandBuffers = &cmd;
    if (vkQueueSubmit(g_vk.queue, 1, &si, g_vk.draw_fence) != VK_SUCCESS) {
        fprintf(stderr, "ziui_vk: vkQueueSubmit failed\n");
        vk_recover_sync_objects();
        s->needs_recreate = true;
        return false;
    }
    vkWaitForFences(g_vk.device, 1, &g_vk.draw_fence, VK_TRUE, UINT64_MAX);

    VkPresentInfoKHR pi = {0};
    pi.sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR;
    pi.swapchainCount = 1;
    pi.pSwapchains = &s->swapchain;
    pi.pImageIndices = &img_idx;
    VkResult pres = vkQueuePresentKHR(g_vk.queue, &pi);
    if (pres == VK_ERROR_OUT_OF_DATE_KHR || pres == VK_SUBOPTIMAL_KHR) {
        s->needs_recreate = true;
        return pres == VK_SUBOPTIMAL_KHR;
    }
    if (pres != VK_SUCCESS) {
        fprintf(stderr, "ziui_vk: vkQueuePresentKHR failed (%d)\n", (int)pres);
        s->needs_recreate = true;
        return false;
    }
    return true;
}
