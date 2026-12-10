#ifndef LUMEN_OPTICS_H
#define LUMEN_OPTICS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * LumenOptics V3.6 — Clean-Room Self-Developed 4-Pass Vulkan 1.3 Compute Optical Engine
 *
 * Clean-Room Guarantee:
 *   100% independently authored from public CIE 1931/2006 colorimetry, ACEScg AP1 working
 *   space, least-squares fitted 5-parameter Logistic H&D sensitometry (36 profiles),
 *   100% GPU-resident multi-scale Fresnel/Mie/Anamorphic PSF + shared-memory histogram,
 *   density-weighted stochastic grain, and clean-room 135/120/XPAN film gate + quartz date.
 *   Zero upstream SpektraLab / spektrafilm code, volk, or curve arrays.
 */

typedef struct {
    const char* id;
    const char* name;
    const char* category;
    const char* iso_label;
    uint32_t accent_rgb;
    int32_t is_original; /* 1 = Signature Original, 0 = Public-Datasheet Calibrated */
} LumenPresetInfo;

typedef struct {
    const char* preset_id;        /* e.g. "celadon_mist", "amber_portrait", "lumen_portrait_400" */
    const char* input_color_space;/* "sRGB", "Display P3", "ProPhoto RGB", "Adobe RGB" */
    const char* output_color_space;/* "sRGB" or "Display P3" */
    int32_t input_is_linear;      /* 1 for 16-bit linear LibRaw ProPhoto, 0 for gamma-encoded */
    float exposure_ev;            /* -4.0 .. +4.0 */
    float gamma;                  /* 0.5 .. 2.0 (default 1.0) */
    float halation_amount;        /* 0.0 .. 3.0 (1.0 = preset default) */
    int32_t halation_active;
    float diffusion_amount;       /* 0.0 .. 1.5 */
    int32_t diffusion_active;
    float grain_amount;           /* 0.0 .. 2.0 */
    int32_t grain_active;
    float film_format_mm;         /* 24, 36, 56, 70, 127 */
    float y_filter_shift;         /* -1.0 .. +1.0 (warm/cool enlarger head) */
    float m_filter_shift;         /* -1.0 .. +1.0 (green/magenta enlarger head) */
    float print_exposure;         /* 0.2 .. 4.0 (default 1.0) */
    const char* camera_filter;    /* "", "w8", "w15", "w21", "w25", "w58" */
    uint32_t grain_seed;
    /* V3.5 Clean-Room Film Gate & Quartz Date Back */
    int32_t overscan_active;      /* 1 = draw 135/120/XPAN/Polaroid sprocket film rebate */
    const char* overscan_format;  /* "135", "120", "half", "xpan", "polaroid" */
    int32_t date_imprint_active;  /* 1 = burn 90s glowing amber-red quartz LCD date stamp */
    const char* date_imprint_text;/* e.g. "'26 12 10" */
    int32_t force_cpu;            /* 0 = auto Vulkan Compute GPU, 1 = force CPU SIMD (benchmark) */
    /* V3.8 GPU-Resident Pre-Emulsion Physical Dodge & Burn (zero CPU modBuf, 100% cache hit!) */
    float local_sky_ev;           /* -3.0 .. +3.0 */
    float local_sky_horizon;      /* 0.1 .. 0.9 */
    float local_subject_ev;       /* -3.0 .. +3.0 */
    float local_subject_cx;       /* 0.0 .. 1.0 (default 0.5) */
    float local_subject_cy;       /* 0.0 .. 1.0 (default 0.5) */
    const float* local_brush_data;/* 4 floats/stamp [nx, ny, radius, ev_delta] */
    uint32_t local_brush_count;   /* up to 64 stamps executed 100% on GPU */
} LumenRenderParams;

typedef struct {
    double upload_ms;        /* Source fp16x4 pack & upload (0.0 when fingerprint cache hits) */
    double gpu_exec_ms;      /* Pure vkQueueSubmit + vkWaitForFences GPU compute execution */
    double readback_ms;      /* vkInvalidateMappedMemoryRanges + memcpy dstOut + hist norm */
    uint32_t src_mem_flags;  /* VkMemoryPropertyFlags of srcBuf */
    uint32_t glow_mem_flags; /* VkMemoryPropertyFlags of hal/dif/tmp */
    uint32_t dst_mem_flags;  /* VkMemoryPropertyFlags of dstBuf */
    int32_t cache_hit;       /* 1 if source fp16x4 upload was skipped via fingerprint cache */
} LumenGpuProfile;

/* Engine metadata & Vulkan GPU status */
const char* lumen_version(void);
uint32_t lumen_preset_count(void);
int32_t lumen_get_preset_info(uint32_t index, LumenPresetInfo* out_info);
int32_t lumen_vulkan_ready(void);
const char* lumen_vulkan_gpu_name(void);
int32_t lumen_last_render_used_gpu(void);
void lumen_last_gpu_profile(LumenGpuProfile* out_profile);
void lumen_vulkan_trim_buffers(void);

/* Render clean-room LumenOptics optical pipeline to RGBA16 (0..65535) */
int32_t lumen_render_f32_to_rgba16(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint16_t* dst_rgba16,
    double* out_elapsed_ms
);

/* Fast preview path: renders directly to RGBA8 via 4-Pass Vulkan Compute GPU (or CPU fallback) */
int32_t lumen_render_f32_to_rgba8(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint8_t* dst_rgba8,
    double* out_elapsed_ms
);

/* Fast preview + in-shader GPU 64-bin Luma/R/G/B histogram (256 uints: [0..63]L, [64..127]R, [128..191]G, [192..255]B).
 * When GPU path executes, *out_hist256 is filled on GPU with zero extra CPU frame scan! */
int32_t lumen_render_f32_to_rgba8_hist(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint8_t* dst_rgba8,
    uint32_t* out_hist256,
    double* out_elapsed_ms
);

#ifdef __cplusplus
}
#endif

#endif /* LUMEN_OPTICS_H */
