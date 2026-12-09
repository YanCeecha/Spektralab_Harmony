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

void spk_ohos_cam_request_capture(const char* out_jpeg_path);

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
