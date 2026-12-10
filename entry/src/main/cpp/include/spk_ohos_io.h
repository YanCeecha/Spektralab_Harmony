#ifndef SPEKTRALAB_OHOS_IO_H
#define SPEKTRALAB_OHOS_IO_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float*   rgb_f32;
    uint32_t width;
    uint32_t height;
    uint32_t original_width;
    uint32_t original_height;
    int32_t  is_raw;
    int32_t  input_is_linear;
    char     input_color_space[32];
    char     raw_decoder_info[64];
    char     exif_summary[192];
    char     exif_date[32];
} spk_ohos_decoded_image;

typedef struct {
    int32_t  available;
    uint32_t api_version_major;
    uint32_t api_version_minor;
    uint32_t api_version_patch;
    uint64_t max_storage_buffer_range;
    uint32_t max_workgroup_count_x;
    uint32_t max_workgroup_count_y;
    uint32_t max_workgroup_invocations;
    uint32_t max_descriptor_set_storage_buffers;
    uint64_t device_local_memory_mb;
    char     device_name[256];
    char     error_message[256];
} spk_ohos_vulkan_info;

/* Probe /system/lib64/libvulkan.so and fill GPU capability diagnostics. */
int32_t spk_ohos_probe_vulkan(spk_ohos_vulkan_info* out_info);

/* Query bundled LibRaw version string (or "disabled" if compiled without LibRaw). */
void spk_ohos_libraw_version(char* out_buf, uint32_t out_cap);

/* Decode JPEG/PNG/HEIF (via OH_ImageSourceNative with color space detection) or
 * camera RAW/DNG/ARW/NEF/CR2/CR3/RAF/ORF/RW2 (via LibRaw 0.22.2 16-bit linear ProPhoto)
 * from fd into tightly packed float32 RGB (3 channels).
 * max_long_edge == 0 decodes at full resolution; otherwise preserves aspect ratio. */
int32_t spk_ohos_decode_fd_to_f32(
    int32_t fd,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_img,
    char* err_buf,
    uint32_t err_cap
);

/* Decode a raw file path (inside app sandbox) into tightly packed float32 RGB. */
int32_t spk_ohos_decode_path_to_f32(
    const char* path,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_img,
    char* err_buf,
    uint32_t err_cap
);

/* Generate a deterministic synthetic 16:10 photographic gradient + color chart for
 * zero-setup testing & first-launch darkroom demo. */
int32_t spk_ohos_generate_sample_f32(
    uint32_t width,
    uint32_t height,
    spk_ohos_decoded_image* out_img
);

/* Free rgb_f32 allocated by decode / generate helpers. */
void spk_ohos_free_decoded(spk_ohos_decoded_image* img);

/* Build an anti-aliased area-averaged <= max_long_edge live proxy from a high-res decoded float32 image.
 * Returns 0 if proxy was built into out_proxy, 1 if source is already <= max_long_edge, <0 on error. */
int32_t spk_ohos_downsample_f32_rgb(
    const spk_ohos_decoded_image* src,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_proxy
);

/* Convert tightly-packed float32 RGB into color-managed RGBA8888 for "Before" preview.
 * Handles linear ProPhoto RGB (from LibRaw), Display P3, Adobe RGB, and sRGB sources,
 * outputting either Display P3 (dst_is_p3 != 0) or sRGB (dst_is_p3 == 0) encoded RGBA8. */
void spk_ohos_f32_rgb_to_display_rgba8(
    const float* rgb_f32,
    uint32_t width,
    uint32_t height,
    const char* input_color_space,
    int32_t input_is_linear,
    int32_t dst_is_p3,
    uint8_t* out_rgba8
);

/* Legacy sRGB convenience wrapper (kept for compatibility). */
void spk_ohos_f32_rgb_to_rgba8(
    const float* rgb_f32,
    uint32_t width,
    uint32_t height,
    uint8_t* out_rgba8
);

/* Convert engine RGBA16 (with row_stride_px) into tightly packed RGBA8888 for PixelMap. */
void spk_ohos_rgba16_to_rgba8(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    uint8_t* out_rgba8
);

/* Compute 64-bin luminance histogram (normalized 0..1000) from engine RGBA16 output. */
void spk_ohos_rgba16_histogram64(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    uint32_t* out_bins_64
);

/* Compute 64-bin Luma + R + G + B histograms (normalized 0..1000 each) in a single pass. */
void spk_ohos_rgba16_histogram_rgb64(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    uint32_t* out_luma_64,
    uint32_t* out_r_64,
    uint32_t* out_g_64,
    uint32_t* out_b_64
);

/* Configure SPEKTRALAB_FONT_DIR using HarmonyOS system fonts so film rebate text works. */
void spk_ohos_setup_edge_fonts(const char* app_files_dir);

/* Trigger a subtle linear-motor mechanical click (duration_ms in 1..40). Safe no-op if unsupported. */
void spk_ohos_haptic_tick(int32_t duration_ms);

/* Reliable POSIX read/write copy from sandbox src_fd into MediaLibrary dst_fd. */
int32_t spk_ohos_copy_fd_to_fd(
    int32_t src_fd,
    int32_t dst_fd,
    char* err_buf,
    uint32_t err_cap
);

/* Stamp Software & optional DateTimeOriginal EXIF properties onto a sandbox JPEG file in-place. */
int32_t spk_ohos_stamp_jpeg_exif(
    const char* jpeg_path,
    const char* software_tag,
    const char* date_time_original
);

/* Pack engine RGBA16 output directly to fd via OH_ImagePackerNative (image/jpeg or image/png),
 * tagging the PixelMap with Display P3 or sRGB color space so ICC metadata is embedded. */
int32_t spk_ohos_pack_rgba16_to_fd(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    int32_t out_fd,
    const char* mime_type,
    uint8_t quality,
    const char* output_color_space,
    char* err_buf,
    uint32_t err_cap
);

/* Pack engine RGBA16 output to a filesystem path (creates/truncates file) with color space tag. */
int32_t spk_ohos_pack_rgba16_to_path(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    const char* out_path,
    const char* mime_type,
    uint8_t quality,
    const char* output_color_space,
    char* err_buf,
    uint32_t err_cap
);

/* Convert NV21/YUV420SP camera preview buffer with sensor rotation & mirror into
 * RGBA8888 applying a real-time film look (style: 0=neutral, 1=Portra, 2=Gold,
 * 3=800T tungsten, 4=Fuji, 5=E-6 slide, 6=B&W). Optional downsample step (1 or 2). */
void spk_ohos_nv21_film_preview_rgba8(
    const uint8_t* nv21,
    uint32_t nv21_len,
    uint32_t src_w,
    uint32_t src_h,
    uint32_t row_stride,
    int32_t rotation_deg,
    int32_t mirror_h,
    int32_t film_style,
    uint32_t step,
    uint8_t* out_rgba8,
    uint32_t* out_w,
    uint32_t* out_h
);

/* Pack an RGBA8888 buffer (e.g. ShareKit thumbnail or camera frame) directly to a sandbox JPEG path. */
int32_t spk_ohos_pack_rgba8_to_jpeg_path(
    const uint8_t* rgba8,
    uint32_t width,
    uint32_t height,
    const char* out_path,
    uint8_t quality,
    int32_t is_display_p3,
    char* err_buf,
    uint32_t err_cap
);

/* Zero-copy OHOS NDK ImageReceiver camera pipeline for the Pure-Cangjie Rangefinder Film Camera.
 * Guarantees immediate OH_ImageNative_Release on every frame (zero SurfaceBuffer leaks, zero GC churn). */
int32_t spk_ohos_cam_start(
    uint32_t width,
    uint32_t height,
    int32_t rotation_deg,
    int32_t mirror_h,
    int32_t film_style,
    char* out_surface_id,
    uint32_t surface_id_cap
);

void spk_ohos_cam_update_config(
    int32_t rotation_deg,
    int32_t mirror_h,
    int32_t film_style
);

/* Request full-res shutter capture with physical rangefinder frameline crop:
 * frameline_mode: 0 = 35mm (full frame), 1 = 50mm (center 70%x70% optical crop), 2 = XPAN (65:24 panorama). */
void spk_ohos_cam_request_capture(const char* out_jpeg_path, int32_t frameline_mode);

/* Poll latest preview RGBA8888 frame if frame sequence > last_seq.
 * Returns new frame sequence (>0) when copied, or 0 if no new frame is ready yet. */
uint64_t spk_ohos_cam_poll_preview(
    uint64_t last_seq,
    uint8_t* out_rgba8,
    uint32_t out_cap,
    uint32_t* out_w,
    uint32_t* out_h
);

/* Poll shutter capture state: 0=idle/pending, 1=done (path written to out_msg), -1=failed (error in out_msg). */
int32_t spk_ohos_cam_poll_capture(char* out_msg, uint32_t msg_cap);

void spk_ohos_cam_stop(void);

/* Dynamically scan all bundled film & print JSON profiles under <resources_dir>/profiles/.
 * Writes TSV lines: kind\tid\tname\tcategory\tisSlide\tisBw\tdefaultPrint\n
 * Returns number of profiles written, or <0 on failure. */
int32_t spk_ohos_scan_profiles(
    const char* resources_dir,
    char* out_tsv,
    uint32_t out_cap
);

/* Write true 16-bit/channel uncompressed RGB TIFF archive directly from engine rgba16 buffer.
 * Preserves full 16-bit tonal precision (0..65535) with Software & ColorSpace metadata.
 * Returns 0 on success, <0 on failure. */
int32_t spk_ohos_pack_rgba16_to_tiff_path(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    const char* out_path,
    const char* software_tag,
    const char* output_color_space,
    char* err_buf,
    uint32_t err_cap
);

/* Decode a JPEG/PNG file at path into tightly-packed RGBA8888 (downsampled to max_long_edge).
 * Caller passes preallocated out_rgba8 of capacity out_cap. Writes *out_w, *out_h. Returns 0 on success. */
int32_t spk_ohos_decode_path_to_rgba8(
    const char* path,
    uint32_t max_long_edge,
    uint8_t* out_rgba8,
    uint32_t out_cap,
    uint32_t* out_w,
    uint32_t* out_h
);

/* Render a fast aspect-fill filmstrip thumbnail (dst_w x dst_h RGBA8888) from an RGBA8888 source photo
 * with calibrated real-time film emulsion look (style 0..8). */
void spk_ohos_render_film_thumb_rgba8(
    const uint8_t* src_rgba8,
    uint32_t src_w,
    uint32_t src_h,
    int32_t film_style,
    uint32_t dst_w,
    uint32_t dst_h,
    uint8_t* out_rgba8
);

/* Wrap a rendered photo JPEG/PNG in an archival Gallery Print Frame (frame_style: 1=White Gallery, 2=Darkroom Obsidian)
 * with anti-aliased HarmonyOS Sans typography (Film Stock Name + EXIF metadata + SpektraLab nameplate).
 * Writes Display P3/sRGB ICC-tagged JPEG to out_path. Returns 0 on success, <0 on failure. */
int32_t spk_ohos_compose_gallery_frame_jpeg(
    const char* src_img_path,
    const char* out_path,
    int32_t frame_style,
    const char* film_name,
    const char* exif_text,
    uint8_t quality,
    int32_t is_display_p3,
    char* err_buf,
    uint32_t err_cap
);

/* Stitch 1..9 developed frame image paths (newline-separated) into an authentic 35mm Darkroom Contact Sheet
 * with sprocket holes, amber frame numbering (1A..9A), and film rebate markings. Returns 0 on success, <0 on failure. */
int32_t spk_ohos_compose_contact_sheet_jpeg(
    const char* paths_newline_sep,
    const char* out_path,
    const char* header_title,
    const char* film_rebate,
    uint8_t quality,
    int32_t is_display_p3,
    char* err_buf,
    uint32_t err_cap
);

/* Clean-room linear-light Pre-Emulsion Physical Dodge & Burn kernel (Phase 2.1-B).
 * Applies feathered Sky GND gradient, Subject radial light, and up to 128 hand-painted / M-Pencil
 * pressure brush stamps in linear irradiance space (L_out = L_in * 2^(ev * mask)) BEFORE the
 * 81-nm film emulsion H&D curves, halation, and grain.
 * brush_data layout: 4 floats per stamp [norm_x, norm_y, norm_radius, ev_delta]. */
void spk_ohos_apply_local_exposure_f32(
    const float* src_rgb,
    float* dst_rgb,
    uint32_t width,
    uint32_t height,
    int32_t input_is_linear,
    float sky_ev,
    float sky_horizon,
    float subject_ev,
    float subject_cx,
    float subject_cy,
    const float* brush_data,
    uint32_t brush_count
);

/* V3.5 Clean-Room LumenOptics Engine Bridge (Vulkan 1.3 Compute + 36 Profiles) */
void spk_ohos_lumen_version(char* out_buf, uint32_t out_cap);
int32_t spk_ohos_lumen_list_presets(char* out_tsv, uint32_t out_cap);
int32_t spk_ohos_lumen_benchmark(char* out_report, uint32_t out_cap);

int32_t spk_ohos_lumen_render_rgba8_hist(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const char* preset_id,
    const char* input_cs,
    const char* output_cs,
    int32_t input_is_linear,
    float exposure_ev,
    float gamma,
    float halation_amount,
    int32_t halation_active,
    float diffusion_amount,
    int32_t diffusion_active,
    float grain_amount,
    int32_t grain_active,
    float film_format_mm,
    float y_filter_shift,
    float m_filter_shift,
    float print_exposure,
    const char* camera_filter,
    int32_t overscan_active,
    const char* overscan_format,
    int32_t date_imprint_active,
    const char* date_imprint_text,
    float local_sky_ev,
    float local_sky_horizon,
    float local_subject_ev,
    const float* local_brush_data,
    uint32_t local_brush_count,
    uint8_t* out_rgba8,
    uint32_t* out_luma64,
    uint32_t* out_r64,
    uint32_t* out_g64,
    uint32_t* out_b64,
    double* out_elapsed_ms,
    int32_t* out_used_gpu
);

int32_t spk_ohos_lumen_render_thumb_rgba8(
    const uint8_t* src_rgba8,
    uint32_t src_w,
    uint32_t src_h,
    const char* preset_id,
    uint32_t dst_w,
    uint32_t dst_h,
    uint8_t* out_rgba8
);

int32_t spk_ohos_lumen_export_path(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const char* preset_id,
    const char* input_cs,
    const char* output_cs,
    int32_t input_is_linear,
    float exposure_ev,
    float gamma,
    float halation_amount,
    int32_t halation_active,
    float diffusion_amount,
    int32_t diffusion_active,
    float grain_amount,
    int32_t grain_active,
    float film_format_mm,
    float y_filter_shift,
    float m_filter_shift,
    float print_exposure,
    const char* camera_filter,
    int32_t overscan_active,
    const char* overscan_format,
    int32_t date_imprint_active,
    const char* date_imprint_text,
    const char* out_path,
    const char* mime_type,
    uint8_t quality,
    const char* software_tag,
    double* out_elapsed_ms,
    char* err_buf,
    uint32_t err_cap
);

/* Run end-to-end self-test of upstream SpektraLab engine on this device's Vulkan GPU.
 * Writes human-readable JSON report into out_json. Returns 0 on pass, <0 on failure. */
int32_t spk_ohos_engine_smoke_test(
    const char* resources_dir,
    char* out_json,
    uint32_t out_cap
);

#ifdef __cplusplus
}
#endif

#endif /* SPEKTRALAB_OHOS_IO_H */
