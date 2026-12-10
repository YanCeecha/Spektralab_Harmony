#ifndef LUMEN_OPTICS_H
#define LUMEN_OPTICS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * LumenOptics V3.0 — Clean-Room Self-Developed Computational Optics & Spectral Film Engine
 *
 * Clean-Room Guarantee:
 *   100% independently authored from public CIE 1931/2006 colorimetry, Planckian SPDs,
 *   Beer-Lambert dye absorption, 5-parameter Logistic H&D sensitometry, multi-scale
 *   Fresnel/Mie PSF diffusion, stochastic density-weighted grain, and perceptual
 *   hue-preserving gamut compression. Zero upstream SpektraLab / spektrafilm code or curves.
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
} LumenRenderParams;

/* Engine metadata */
const char* lumen_version(void);
uint32_t lumen_preset_count(void);
int32_t lumen_get_preset_info(uint32_t index, LumenPresetInfo* out_info);

/*
 * Render clean-room LumenOptics optical pipeline from float32 RGB source to RGBA16 (0..65535).
 * Supports multi-threaded SIMD-friendly execution across mobile big.LITTLE cores.
 * Returns 0 on success, <0 on error. Writes render duration in ms to out_elapsed_ms if non-null.
 */
int32_t lumen_render_f32_to_rgba16(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint16_t* dst_rgba16,
    double* out_elapsed_ms
);

/*
 * Fast preview path: renders directly to RGBA8 (for interactive live viewport & thumbnails).
 */
int32_t lumen_render_f32_to_rgba8(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint8_t* dst_rgba8,
    double* out_elapsed_ms
);

#ifdef __cplusplus
}
#endif

#endif /* LUMEN_OPTICS_H */
