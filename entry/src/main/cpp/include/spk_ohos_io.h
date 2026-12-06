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

/* Decode JPEG/PNG/HEIF from fd using OH_ImageSourceNative (EXIF auto-oriented)
 * into tightly packed float32 RGB [0, 1] (3 channels).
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

/* Convert tightly-packed float32 RGB [0,1] into RGBA8888 (for showing original "Before" preview). */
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

/* Pack engine RGBA16 output directly to fd via OH_ImagePackerNative (image/jpeg or image/png). */
int32_t spk_ohos_pack_rgba16_to_fd(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    int32_t out_fd,
    const char* mime_type,
    uint8_t quality,
    char* err_buf,
    uint32_t err_cap
);

/* Pack engine RGBA16 output to a filesystem path (creates/truncates file). */
int32_t spk_ohos_pack_rgba16_to_path(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    const char* out_path,
    const char* mime_type,
    uint8_t quality,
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
