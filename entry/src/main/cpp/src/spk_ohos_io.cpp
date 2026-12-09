#include "spk_ohos_io.h"
#include "spektralab/spk_engine.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <dlfcn.h>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

#include <hilog/log.h>
#include <multimedia/image_framework/image/image_common.h>
#include <multimedia/image_framework/image/image_native.h>
#include <multimedia/image_framework/image/image_packer_native.h>
#include <multimedia/image_framework/image/image_receiver_native.h>
#include <multimedia/image_framework/image/image_source_native.h>
#include <multimedia/image_framework/image/pixelmap_native.h>
#include <native_buffer/native_buffer.h>
#include <native_color_space_manager/native_color_space_manager.h>
#include <sensors/vibrator_type.h>
#include <vulkan/vulkan_core.h>

#ifdef SPK_OHOS_HAS_LIBRAW
#include <libraw/libraw.h>
#endif

namespace {

constexpr unsigned int kLogDomain = 0xD0059E0;
constexpr const char* kLogTag = "SpektraLabIO";

void write_err(char* buf, uint32_t cap, const char* msg) {
    if (!buf || cap == 0) return;
    if (!msg) {
        buf[0] = '\0';
        return;
    }
    std::snprintf(buf, cap, "%s", msg);
}

inline float srgb_to_linear(float v) {
    if (v <= 0.0f) return 0.0f;
    if (v >= 1.0f) return 1.0f;
    return (v <= 0.040449936f) ? (v / 12.92f) : std::pow((v + 0.055f) / 1.055f, 2.4f);
}

inline float linear_to_srgb(float v) {
    if (v <= 0.0f) return 0.0f;
    if (v >= 1.0f) return 1.0f;
    return (v <= 0.0031308f) ? (v * 12.92f) : (1.055f * std::pow(v, 1.0f / 2.4f) - 0.055f);
}

inline float adobe_to_linear(float v) {
    if (v <= 0.0f) return 0.0f;
    if (v >= 1.0f) return 1.0f;
    return std::pow(v, 563.0f / 256.0f);
}

inline float prophoto_to_linear(float v) {
    if (v <= 0.0f) return 0.0f;
    if (v >= 1.0f) return 1.0f;
    return (v < 16.0f / 512.0f) ? (v / 16.0f) : std::pow(v, 1.8f);
}

void detect_pixelmap_colorspace(
    OH_PixelmapNative* pixelmap,
    char* out_cs,
    size_t cs_cap,
    int32_t* out_is_linear
) {
    if (out_cs && cs_cap > 0) std::snprintf(out_cs, cs_cap, "sRGB");
    if (out_is_linear) *out_is_linear = 0;
    if (!pixelmap) return;

    OH_NativeColorSpaceManager* cs = nullptr;
    Image_ErrorCode rc = OH_PixelmapNative_GetColorSpaceNative(pixelmap, &cs);
    if (rc != IMAGE_SUCCESS || !cs) return;

    int cs_name = OH_NativeColorSpaceManager_GetColorSpaceName(cs);
    OH_NativeColorSpaceManager_Destroy(cs);

    const char* spk_name = "sRGB";
    int32_t is_lin = 0;
    switch (cs_name) {
        case DISPLAY_P3:
        case DCI_P3:
        case DISPLAY_P3_LIMIT:
        case P3_HLG:
        case P3_PQ:
        case P3_HLG_LIMIT:
        case P3_PQ_LIMIT:
            spk_name = "Display P3";
            is_lin = 0;
            break;
        case LINEAR_P3:
            spk_name = "Display P3";
            is_lin = 1;
            break;
        case ADOBE_RGB:
        case ADOBE_RGB_LIMIT:
            spk_name = "Adobe RGB (1998)";
            is_lin = 0;
            break;
        case BT709:
        case BT709_LIMIT:
            spk_name = "ITU-R BT.709";
            is_lin = 0;
            break;
        case BT2020_HLG:
        case BT2020_PQ:
        case BT2020_HLG_LIMIT:
        case BT2020_PQ_LIMIT:
            spk_name = "ITU-R BT.2020";
            is_lin = 0;
            break;
        case LINEAR_BT2020:
            spk_name = "ITU-R BT.2020";
            is_lin = 1;
            break;
        case LINEAR_SRGB:
            spk_name = "sRGB";
            is_lin = 1;
            break;
        case SRGB:
        case SRGB_LIMIT:
        case NONE:
        default:
            spk_name = "sRGB";
            is_lin = 0;
            break;
    }

    if (out_cs && cs_cap > 0) std::snprintf(out_cs, cs_cap, "%s", spk_name);
    if (out_is_linear) *out_is_linear = is_lin;
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Detected PixelMap colorspace enum=%{public}d -> spk='%{public}s' linear=%{public}d",
                 cs_name, spk_name, is_lin);
}

bool is_standard_raster_magic(const uint8_t* hdr, ssize_t n) {
    if (!hdr || n < 4) return false;
    // JPEG: FF D8 FF
    if (hdr[0] == 0xFF && hdr[1] == 0xD8 && hdr[2] == 0xFF) return true;
    // PNG: 89 50 4E 47
    if (hdr[0] == 0x89 && hdr[1] == 0x50 && hdr[2] == 0x4E && hdr[3] == 0x47) return true;
    // GIF: GIF8
    if (hdr[0] == 'G' && hdr[1] == 'I' && hdr[2] == 'F' && hdr[3] == '8') return true;
    // BMP: BM
    if (hdr[0] == 'B' && hdr[1] == 'M') return true;
    // WebP: RIFF....WEBP
    if (n >= 12 && std::memcmp(hdr, "RIFF", 4) == 0 && std::memcmp(hdr + 8, "WEBP", 4) == 0) return true;
    // HEIF / AVIF ISO-BMFF (explicitly excluding Canon CR3 "crx ")
    if (n >= 12 && std::memcmp(hdr + 4, "ftyp", 4) == 0) {
        const char* brand = reinterpret_cast<const char*>(hdr + 8);
        if (std::memcmp(brand, "heic", 4) == 0 ||
            std::memcmp(brand, "heix", 4) == 0 ||
            std::memcmp(brand, "hevc", 4) == 0 ||
            std::memcmp(brand, "hevx", 4) == 0 ||
            std::memcmp(brand, "mif1", 4) == 0 ||
            std::memcmp(brand, "msf1", 4) == 0 ||
            std::memcmp(brand, "avif", 4) == 0 ||
            std::memcmp(brand, "avis", 4) == 0) {
            return true;
        }
    }
    return false;
}

#ifdef SPK_OHOS_HAS_LIBRAW
bool read_entire_fd(int32_t fd, std::vector<uint8_t>& out, char* err_buf, uint32_t err_cap) {
    out.clear();
    struct stat st{};
    size_t hint = 0;
    if (fstat(fd, &st) == 0 && st.st_size > 0) {
        // Guard against absurdly huge non-image files (> 300 MB) on mobile
        if (st.st_size > 300ll * 1024ll * 1024ll) {
            write_err(err_buf, err_cap, "RAW file exceeds 300 MB mobile memory limit");
            return false;
        }
        hint = static_cast<size_t>(st.st_size);
        out.reserve(hint);
    }
    if (lseek(fd, 0, SEEK_SET) < 0) {
        // Fallback: proceed from current offset if unseekable
    }
    uint8_t chunk[65536];
    while (true) {
        ssize_t n = read(fd, chunk, sizeof(chunk));
        if (n == 0) break;
        if (n < 0) {
            if (errno == EINTR) continue;
            write_err(err_buf, err_cap, "Failed reading RAW file descriptor");
            return false;
        }
        if (out.size() + static_cast<size_t>(n) > 300ull * 1024ull * 1024ull) {
            write_err(err_buf, err_cap, "RAW stream exceeds 300 MB mobile memory limit");
            return false;
        }
        out.insert(out.end(), chunk, chunk + n);
    }
    lseek(fd, 0, SEEK_SET);
    if (out.empty()) {
        write_err(err_buf, err_cap, "RAW file is empty");
        return false;
    }
    return true;
}

std::string trim_cstr(const char* s, size_t max_len) {
    if (!s) return "";
    size_t n = strnlen(s, max_len);
    std::string out(s, n);
    while (!out.empty() && (out.back() == ' ' || out.back() == '\t' || out.back() == '\r' || out.back() == '\n')) {
        out.pop_back();
    }
    size_t start = 0;
    while (start < out.size() && (out[start] == ' ' || out[start] == '\t')) {
        ++start;
    }
    return start > 0 ? out.substr(start) : out;
}

void format_libraw_exif(
    const LibRaw& raw,
    char* out_summary,
    size_t summary_cap,
    char* out_date,
    size_t date_cap
) {
    if (out_summary && summary_cap > 0) out_summary[0] = '\0';
    if (out_date && date_cap > 0) out_date[0] = '\0';

    const auto& idata = raw.imgdata.idata;
    const auto& other = raw.imgdata.other;

    std::string model = trim_cstr(idata.model, sizeof(idata.model));
    std::string make = trim_cstr(idata.make, sizeof(idata.make));
    if (model.empty()) model = make;

    std::string summary;
    auto append_part = [&](const std::string& p) {
        if (p.empty()) return;
        if (!summary.empty()) summary += " · ";
        summary += p;
    };

    if (!model.empty()) append_part(model);
    append_part("16-bit RAW");

    if (std::isfinite(other.focal_len) && other.focal_len > 0.5f && other.focal_len < 5000.0f) {
        char buf[32];
        if (std::fabs(other.focal_len - std::round(other.focal_len)) < 0.05f) {
            std::snprintf(buf, sizeof(buf), "%.0fmm", other.focal_len);
        } else {
            std::snprintf(buf, sizeof(buf), "%.1fmm", other.focal_len);
        }
        append_part(buf);
    }
    if (std::isfinite(other.aperture) && other.aperture > 0.5f && other.aperture < 128.0f) {
        char buf[32];
        std::snprintf(buf, sizeof(buf), "f/%.1f", other.aperture);
        append_part(buf);
    }
    if (std::isfinite(other.shutter) && other.shutter > 0.0f && other.shutter < 3600.0f) {
        char buf[32];
        if (other.shutter < 0.5f) {
            int denom = std::max(1, static_cast<int>(std::llround(1.0 / static_cast<double>(other.shutter))));
            std::snprintf(buf, sizeof(buf), "1/%ds", denom);
        } else if (other.shutter < 10.0f) {
            std::snprintf(buf, sizeof(buf), "%.1fs", other.shutter);
        } else {
            std::snprintf(buf, sizeof(buf), "%.0fs", other.shutter);
        }
        append_part(buf);
    }
    if (std::isfinite(other.iso_speed) && other.iso_speed >= 1.0f && other.iso_speed < 2000000.0f) {
        char buf[32];
        std::snprintf(buf, sizeof(buf), "ISO %.0f", other.iso_speed);
        append_part(buf);
    }

    if (out_summary && summary_cap > 0) {
        std::snprintf(out_summary, summary_cap, "%s", summary.c_str());
    }

    if (out_date && date_cap > 0 && other.timestamp > 0) {
        time_t ts = other.timestamp;
        struct tm tm_val{};
        if (localtime_r(&ts, &tm_val) != nullptr) {
            std::snprintf(
                out_date, date_cap, "%04d:%02d:%02d %02d:%02d:%02d",
                tm_val.tm_year + 1900, tm_val.tm_mon + 1, tm_val.tm_mday,
                tm_val.tm_hour, tm_val.tm_min, tm_val.tm_sec
            );
        }
    }
}

void downsample_linear_rgb_f32(
    const float* src,
    uint32_t src_w,
    uint32_t src_h,
    uint32_t dst_w,
    uint32_t dst_h,
    float* dst
) {
    const float scale_x = static_cast<float>(src_w) / static_cast<float>(dst_w);
    const float scale_y = static_cast<float>(src_h) / static_cast<float>(dst_h);
    for (uint32_t y = 0; y < dst_h; ++y) {
        float sy = (static_cast<float>(y) + 0.5f) * scale_y - 0.5f;
        int32_t y0 = std::clamp(static_cast<int32_t>(std::floor(sy)), 0, static_cast<int32_t>(src_h) - 1);
        int32_t y1 = std::min(y0 + 1, static_cast<int32_t>(src_h) - 1);
        float wy = std::clamp(sy - static_cast<float>(y0), 0.0f, 1.0f);
        const float* row0 = src + static_cast<size_t>(y0) * src_w * 3u;
        const float* row1 = src + static_cast<size_t>(y1) * src_w * 3u;
        float* out_row = dst + static_cast<size_t>(y) * dst_w * 3u;
        for (uint32_t x = 0; x < dst_w; ++x) {
            float sx = (static_cast<float>(x) + 0.5f) * scale_x - 0.5f;
            int32_t x0 = std::clamp(static_cast<int32_t>(std::floor(sx)), 0, static_cast<int32_t>(src_w) - 1);
            int32_t x1 = std::min(x0 + 1, static_cast<int32_t>(src_w) - 1);
            float wx = std::clamp(sx - static_cast<float>(x0), 0.0f, 1.0f);
            const float w00 = (1.0f - wx) * (1.0f - wy);
            const float w10 = wx * (1.0f - wy);
            const float w01 = (1.0f - wx) * wy;
            const float w11 = wx * wy;
            for (uint32_t c = 0; c < 3u; ++c) {
                out_row[3u * x + c] =
                    row0[3u * x0 + c] * w00 +
                    row0[3u * x1 + c] * w10 +
                    row1[3u * x0 + c] * w01 +
                    row1[3u * x1 + c] * w11;
            }
        }
    }
}

// Returns: 0 on success, -10 if not a supported RAW file (caller may fall back to ImageSource),
//          other negative values on genuine RAW decode failure.
int32_t decode_raw_fd_to_f32(
    int32_t fd,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_img,
    char* err_buf,
    uint32_t err_cap
) {
    if (fd < 0 || !out_img) {
        write_err(err_buf, err_cap, "invalid RAW decode arguments");
        return -1;
    }
    std::memset(out_img, 0, sizeof(*out_img));

    std::vector<uint8_t> file_bytes;
    if (!read_entire_fd(fd, file_bytes, err_buf, err_cap)) {
        return -2;
    }

    auto raw = std::make_unique<LibRaw>(LIBRAW_OPTIONS_NO_DATAERR_CALLBACK);
    auto& p = raw->imgdata.params;
    // Match upstream engine/src/io/raw_decoder.cpp compatible 16-bit linear ProPhoto policy
    p.user_qual = 3;  // AHD demosaic (LibRaw automatically handles X-Trans)
    p.half_size = 0;
    p.four_color_rgb = 0;
    p.output_color = 4;  // ProPhoto RGB
    p.output_bps = 16;   // 16-bit linear precision
    p.gamm[0] = 1.0;
    p.gamm[1] = 1.0;     // Linear light (gamma = 1.0, input_cctf_decoding = false)
    p.no_auto_bright = 1;
    p.no_auto_scale = 0;
    p.adjust_maximum_thr = 0.0f;
    p.bright = 1.0f;
    p.use_camera_wb = 1;
    p.use_auto_wb = 0;
    p.use_camera_matrix = 1;
    p.user_flip = -1;    // Respect EXIF/RAW orientation automatically
    p.highlight = 0;
    p.exp_correc = 0;
    p.exp_shift = 1.0f;
    p.exp_preser = 0.0f;
    p.threshold = 0.0f;
    p.med_passes = 0;
    p.fbdd_noiserd = 0;

    int rc = raw->open_buffer(file_bytes.data(), file_bytes.size());
    if (rc == LIBRAW_FILE_UNSUPPORTED) {
        write_err(err_buf, err_cap, "Not a camera RAW file");
        return -10;
    }
    if (rc != LIBRAW_SUCCESS) {
        char msg[192];
        std::snprintf(msg, sizeof(msg), "LibRaw open failed: %s (%d)", LibRaw::strerror(rc), rc);
        write_err(err_buf, err_cap, msg);
        return -3;
    }

    const char* decoder_name = raw->unpack_function_name();
    if (decoder_name && std::strstr(decoder_name, "nikon_he_load_raw") != nullptr) {
        write_err(err_buf, err_cap,
                  "Nikon HE/HE* high-efficiency NEF compression is unsupported by LibRaw 0.22.2; please use lossless NEF or DNG");
        return -4;
    }

    // Record true sensor dimensions (accounting for 90/270-deg flip)
    uint32_t sensor_w = raw->imgdata.sizes.width;
    uint32_t sensor_h = raw->imgdata.sizes.height;
    if (raw->imgdata.sizes.flip == 5 || raw->imgdata.sizes.flip == 6) {
        std::swap(sensor_w, sensor_h);
    }

    // For ultra-high-megapixel RAWs (48MP/50MP/61MP), use LibRaw's clean 2x2 half-size superpixel
    // when it still exceeds max_long_edge, saving 4x RAM and ~4x decode time on mobile.
    if (max_long_edge > 0) {
        uint32_t sensor_long = std::max(sensor_w, sensor_h);
        if (sensor_long >= max_long_edge * 2u - 512u) {
            p.half_size = 1;
        }
    }

    rc = raw->unpack();
    // Free compressed RAW file buffer immediately after unpack to keep mobile RAM low
    file_bytes.clear();
    file_bytes.shrink_to_fit();
    if (rc != LIBRAW_SUCCESS) {
        char msg[192];
        std::snprintf(msg, sizeof(msg), "LibRaw unpack failed: %s (%d)", LibRaw::strerror(rc), rc);
        write_err(err_buf, err_cap, msg);
        return -5;
    }

    // Check if camera/as-shot WB is valid; some mobile DNGs omit cam_mul, so fall back cleanly to auto WB
    const float* cam_mul = raw->imgdata.rawdata.color.cam_mul;
    bool valid_cam_wb = std::isfinite(cam_mul[0]) && cam_mul[0] > 1e-5f &&
                        std::isfinite(cam_mul[1]) && cam_mul[1] > 1e-5f &&
                        std::isfinite(cam_mul[2]) && cam_mul[2] > 1e-5f;
    if (!valid_cam_wb) {
        p.use_camera_wb = 0;
        p.use_auto_wb = 1;
    }

    rc = raw->dcraw_process();
    if (rc != LIBRAW_SUCCESS) {
        char msg[192];
        std::snprintf(msg, sizeof(msg), "LibRaw process failed: %s (%d)", LibRaw::strerror(rc), rc);
        write_err(err_buf, err_cap, msg);
        return -6;
    }

    int mem_status = LIBRAW_SUCCESS;
    using ProcessedPtr = std::unique_ptr<libraw_processed_image_t, decltype(&LibRaw::dcraw_clear_mem)>;
    ProcessedPtr img(raw->dcraw_make_mem_image(&mem_status), &LibRaw::dcraw_clear_mem);
    if (mem_status != LIBRAW_SUCCESS || !img ||
        img->type != LIBRAW_IMAGE_BITMAP || img->bits != 16 || img->colors != 3 ||
        img->width == 0 || img->height == 0) {
        char msg[192];
        std::snprintf(msg, sizeof(msg), "LibRaw output failed: %s (%d)", LibRaw::strerror(mem_status), mem_status);
        write_err(err_buf, err_cap, msg);
        return -7;
    }

    const uint32_t dec_w = img->width;
    const uint32_t dec_h = img->height;
    const size_t dec_samples = static_cast<size_t>(dec_w) * static_cast<size_t>(dec_h) * 3u;
    if (dec_samples * sizeof(uint16_t) != img->data_size) {
        write_err(err_buf, err_cap, "LibRaw image buffer size mismatch");
        return -8;
    }

    std::vector<float> linear_rgb(dec_samples);
    constexpr float kInv65535 = 1.0f / 65535.0f;
    for (size_t i = 0; i < dec_samples; ++i) {
        uint16_t sample = 0;
        std::memcpy(&sample, img->data + i * sizeof(uint16_t), sizeof(uint16_t));
        linear_rgb[i] = static_cast<float>(sample) * kInv65535;
    }
    img.reset();

    uint32_t out_w = dec_w;
    uint32_t out_h = dec_h;
    float* out_buf = nullptr;

    if (max_long_edge > 0 && std::max(dec_w, dec_h) > max_long_edge) {
        double scale = static_cast<double>(max_long_edge) / static_cast<double>(std::max(dec_w, dec_h));
        out_w = std::max<uint32_t>(1u, static_cast<uint32_t>(std::llround(dec_w * scale)));
        out_h = std::max<uint32_t>(1u, static_cast<uint32_t>(std::llround(dec_h * scale)));
        out_buf = static_cast<float*>(std::malloc(static_cast<size_t>(out_w) * out_h * 3u * sizeof(float)));
        if (!out_buf) {
            write_err(err_buf, err_cap, "Out of memory allocating downsampled RAW buffer");
            return -9;
        }
        downsample_linear_rgb_f32(linear_rgb.data(), dec_w, dec_h, out_w, out_h, out_buf);
    } else {
        out_buf = static_cast<float*>(std::malloc(dec_samples * sizeof(float)));
        if (!out_buf) {
            write_err(err_buf, err_cap, "Out of memory allocating RAW RGB buffer");
            return -9;
        }
        std::memcpy(out_buf, linear_rgb.data(), dec_samples * sizeof(float));
    }

    out_img->rgb_f32 = out_buf;
    out_img->width = out_w;
    out_img->height = out_h;
    out_img->original_width = sensor_w > 0 ? sensor_w : dec_w;
    out_img->original_height = sensor_h > 0 ? sensor_h : dec_h;
    out_img->is_raw = 1;
    out_img->input_is_linear = 1;
    std::snprintf(out_img->input_color_space, sizeof(out_img->input_color_space), "ProPhoto RGB");
    std::snprintf(out_img->raw_decoder_info, sizeof(out_img->raw_decoder_info),
                  "LibRaw %s · 16-bit Linear%s",
                  LibRaw::version(), p.half_size ? " (Half)" : "");
    format_libraw_exif(
        *raw,
        out_img->exif_summary,
        sizeof(out_img->exif_summary),
        out_img->exif_date,
        sizeof(out_img->exif_date)
    );

    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Decoded 16-bit linear RAW %{public}ux%{public}u (sensor %{public}ux%{public}u, half=%{public}d) cs='%{public}s' exif='%{public}s'",
                 out_w, out_h, out_img->original_width, out_img->original_height,
                 p.half_size, out_img->input_color_space, out_img->exif_summary);
    return 0;
}
#endif

std::string read_exif_prop(OH_ImageSourceNative* source, const char* prop_key) {
    if (!source || !prop_key) return "";
    Image_String key{};
    key.data = const_cast<char*>(prop_key);
    key.size = std::strlen(prop_key);
    Image_String val{};
    val.data = nullptr;
    val.size = 0;
    Image_ErrorCode rc = OH_ImageSourceNative_GetImageProperty(source, &key, &val);
    if (rc != IMAGE_SUCCESS || !val.data || val.size == 0) {
        if (val.data) std::free(val.data);
        return "";
    }
    std::string out(val.data, val.size);
    std::free(val.data);
    while (!out.empty() && (out.back() == '\0' || out.back() == ' ' || out.back() == '\r' || out.back() == '\n')) {
        out.pop_back();
    }
    if (out == "default_exif_value" || out == "Unknown" || out == "0" || out == "0/1") {
        return "";
    }
    return out;
}

void extract_exif_metadata(
    OH_ImageSourceNative* source,
    char* out_summary,
    size_t summary_cap,
    char* out_date,
    size_t date_cap
) {
    if (out_summary && summary_cap > 0) out_summary[0] = '\0';
    if (out_date && date_cap > 0) out_date[0] = '\0';
    if (!source) return;

    std::string model = read_exif_prop(source, "Model");
    if (model.empty()) {
        model = read_exif_prop(source, "Make");
    }
    std::string focal35 = read_exif_prop(source, "FocalLengthIn35mmFilm");
    std::string focal = !focal35.empty() ? focal35 : read_exif_prop(source, "FocalLength");
    std::string fnum = read_exif_prop(source, "FNumber");
    std::string shutter = read_exif_prop(source, "ExposureTime");
    std::string iso = read_exif_prop(source, "ISOSpeedRatings");
    std::string dt = read_exif_prop(source, "DateTimeOriginal");
    if (dt.empty()) {
        dt = read_exif_prop(source, "DateTime");
    }

    if (out_date && date_cap > 0 && !dt.empty()) {
        std::snprintf(out_date, date_cap, "%s", dt.c_str());
    }

    std::string summary;
    auto append_part = [&](const std::string& s) {
        if (s.empty()) return;
        if (!summary.empty()) summary += " · ";
        summary += s;
    };
    if (!model.empty()) append_part(model);
    if (!focal.empty()) {
        if (focal.find("mm") == std::string::npos) {
            append_part(focal + "mm");
        } else {
            append_part(focal);
        }
    }
    if (!fnum.empty()) {
        if (fnum[0] == 'f' || fnum[0] == 'F') {
            append_part(fnum);
        } else {
            append_part("f/" + fnum);
        }
    }
    if (!shutter.empty()) {
        if (shutter.find('s') == std::string::npos && shutter.find("sec") == std::string::npos) {
            append_part(shutter + "s");
        } else {
            append_part(shutter);
        }
    }
    if (!iso.empty()) {
        if (iso.find("ISO") == std::string::npos) {
            append_part("ISO " + iso);
        } else {
            append_part(iso);
        }
    }

    if (out_summary && summary_cap > 0 && !summary.empty()) {
        std::snprintf(out_summary, summary_cap, "%s", summary.c_str());
    }
}

int32_t decode_image_source_to_f32(
    OH_ImageSourceNative* source,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_img,
    char* err_buf,
    uint32_t err_cap
) {
    if (!source || !out_img) {
        write_err(err_buf, err_cap, "null source or out_img");
        return -1;
    }
    std::memset(out_img, 0, sizeof(*out_img));

    OH_ImageSource_Info* src_info = nullptr;
    Image_ErrorCode rc = OH_ImageSourceInfo_Create(&src_info);
    if (rc != IMAGE_SUCCESS || !src_info) {
        write_err(err_buf, err_cap, "OH_ImageSourceInfo_Create failed");
        return -2;
    }
    rc = OH_ImageSourceNative_GetImageInfo(source, 0, src_info);
    uint32_t orig_w = 0, orig_h = 0;
    if (rc == IMAGE_SUCCESS) {
        OH_ImageSourceInfo_GetWidth(src_info, &orig_w);
        OH_ImageSourceInfo_GetHeight(src_info, &orig_h);
    }
    OH_ImageSourceInfo_Release(src_info);

    OH_DecodingOptions* opts = nullptr;
    rc = OH_DecodingOptions_Create(&opts);
    if (rc != IMAGE_SUCCESS || !opts) {
        write_err(err_buf, err_cap, "OH_DecodingOptions_Create failed");
        return -3;
    }
    OH_DecodingOptions_SetPixelFormat(opts, PIXEL_FORMAT_RGBA_8888);

    if (max_long_edge > 0 && orig_w > 0 && orig_h > 0) {
        uint32_t long_edge = std::max(orig_w, orig_h);
        if (long_edge > max_long_edge) {
            double scale = static_cast<double>(max_long_edge) / static_cast<double>(long_edge);
            Image_Size desired{};
            desired.width = std::max<uint32_t>(1u, static_cast<uint32_t>(std::llround(orig_w * scale)));
            desired.height = std::max<uint32_t>(1u, static_cast<uint32_t>(std::llround(orig_h * scale)));
            OH_DecodingOptions_SetDesiredSize(opts, &desired);
        }
    }

    OH_PixelmapNative* pixelmap = nullptr;
    rc = OH_ImageSourceNative_CreatePixelmap(source, opts, &pixelmap);
    OH_DecodingOptions_Release(opts);
    if (rc != IMAGE_SUCCESS || !pixelmap) {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_ImageSourceNative_CreatePixelmap failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
        return -4;
    }

    // Detect source ICC color space (e.g. Display P3 on Huawei/iPhone HEIF & JPEG photos)
    detect_pixelmap_colorspace(
        pixelmap,
        out_img->input_color_space,
        sizeof(out_img->input_color_space),
        &out_img->input_is_linear
    );

    OH_Pixelmap_ImageInfo* pm_info = nullptr;
    rc = OH_PixelmapImageInfo_Create(&pm_info);
    if (rc != IMAGE_SUCCESS || !pm_info) {
        OH_PixelmapNative_Release(pixelmap);
        write_err(err_buf, err_cap, "OH_PixelmapImageInfo_Create failed");
        return -5;
    }
    rc = OH_PixelmapNative_GetImageInfo(pixelmap, pm_info);
    uint32_t w = 0, h = 0, row_stride = 0;
    if (rc == IMAGE_SUCCESS) {
        OH_PixelmapImageInfo_GetWidth(pm_info, &w);
        OH_PixelmapImageInfo_GetHeight(pm_info, &h);
        OH_PixelmapImageInfo_GetRowStride(pm_info, &row_stride);
    }
    OH_PixelmapImageInfo_Release(pm_info);

    if (w == 0 || h == 0) {
        OH_PixelmapNative_Release(pixelmap);
        write_err(err_buf, err_cap, "decoded image has zero dimensions");
        return -6;
    }
    if (row_stride < w * 4u) {
        row_stride = w * 4u;
    }

    size_t rgba_bytes = static_cast<size_t>(row_stride) * static_cast<size_t>(h);
    std::vector<uint8_t> rgba(rgba_bytes);
    size_t read_size = rgba_bytes;
    rc = OH_PixelmapNative_ReadPixels(pixelmap, rgba.data(), &read_size);
    OH_PixelmapNative_Release(pixelmap);
    if (rc != IMAGE_SUCCESS) {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_PixelmapNative_ReadPixels failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
        return -7;
    }

    size_t pixel_count = static_cast<size_t>(w) * static_cast<size_t>(h);
    float* rgb = static_cast<float*>(std::malloc(pixel_count * 3u * sizeof(float)));
    if (!rgb) {
        write_err(err_buf, err_cap, "out of memory allocating float32 RGB buffer");
        return -8;
    }

    constexpr float kInv255 = 1.0f / 255.0f;
    for (uint32_t y = 0; y < h; ++y) {
        const uint8_t* src_row = rgba.data() + static_cast<size_t>(y) * row_stride;
        float* dst_row = rgb + static_cast<size_t>(y) * w * 3u;
        for (uint32_t x = 0; x < w; ++x) {
            dst_row[3u * x + 0u] = static_cast<float>(src_row[4u * x + 0u]) * kInv255;
            dst_row[3u * x + 1u] = static_cast<float>(src_row[4u * x + 1u]) * kInv255;
            dst_row[3u * x + 2u] = static_cast<float>(src_row[4u * x + 2u]) * kInv255;
        }
    }

    out_img->rgb_f32 = rgb;
    out_img->width = w;
    out_img->height = h;
    out_img->original_width = orig_w > 0 ? orig_w : w;
    out_img->original_height = orig_h > 0 ? orig_h : h;
    out_img->is_raw = 0;
    extract_exif_metadata(
        source,
        out_img->exif_summary,
        sizeof(out_img->exif_summary),
        out_img->exif_date,
        sizeof(out_img->exif_date)
    );

    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Decoded image %{public}ux%{public}u (orig %{public}ux%{public}u) cs='%{public}s' exif='%{public}s'",
                 w, h, out_img->original_width, out_img->original_height,
                 out_img->input_color_space, out_img->exif_summary);
    return 0;
}

} // namespace

extern "C" {

void spk_ohos_libraw_version(char* out_buf, uint32_t out_cap) {
    if (!out_buf || out_cap == 0) return;
#ifdef SPK_OHOS_HAS_LIBRAW
    std::snprintf(out_buf, out_cap, "LibRaw %s (16-bit Linear ProPhoto)", LibRaw::version());
#else
    std::snprintf(out_buf, out_cap, "disabled");
#endif
}

int32_t spk_ohos_probe_vulkan(spk_ohos_vulkan_info* out_info) {
    if (!out_info) return -1;
    std::memset(out_info, 0, sizeof(*out_info));

    void* lib = dlopen("libvulkan.so", RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
    }
    if (!lib) {
        std::snprintf(out_info->error_message, sizeof(out_info->error_message),
                      "dlopen(libvulkan.so) failed: %s", dlerror() ? dlerror() : "unknown");
        return -2;
    }

    auto pGetInstanceProcAddr =
        reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(lib, "vkGetInstanceProcAddr"));
    if (!pGetInstanceProcAddr) {
        std::snprintf(out_info->error_message, sizeof(out_info->error_message),
                      "vkGetInstanceProcAddr symbol not found");
        dlclose(lib);
        return -3;
    }

    auto pCreateInstance =
        reinterpret_cast<PFN_vkCreateInstance>(pGetInstanceProcAddr(VK_NULL_HANDLE, "vkCreateInstance"));
    if (!pCreateInstance) {
        std::snprintf(out_info->error_message, sizeof(out_info->error_message),
                      "vkCreateInstance not available");
        dlclose(lib);
        return -4;
    }

    VkApplicationInfo app{};
    app.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
    app.pApplicationName = "SpektraLab Probe";
    app.apiVersion = VK_API_VERSION_1_0;
    VkInstanceCreateInfo ci{};
    ci.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    ci.pApplicationInfo = &app;

    VkInstance instance = VK_NULL_HANDLE;
    VkResult vr = pCreateInstance(&ci, nullptr, &instance);
    if (vr != VK_SUCCESS || instance == VK_NULL_HANDLE) {
        std::snprintf(out_info->error_message, sizeof(out_info->error_message),
                      "vkCreateInstance failed (VkResult %d)", int(vr));
        dlclose(lib);
        return -5;
    }

    auto pDestroyInstance =
        reinterpret_cast<PFN_vkDestroyInstance>(pGetInstanceProcAddr(instance, "vkDestroyInstance"));
    auto pEnumPhys =
        reinterpret_cast<PFN_vkEnumeratePhysicalDevices>(pGetInstanceProcAddr(instance, "vkEnumeratePhysicalDevices"));
    auto pGetProps =
        reinterpret_cast<PFN_vkGetPhysicalDeviceProperties>(pGetInstanceProcAddr(instance, "vkGetPhysicalDeviceProperties"));
    auto pGetMemProps =
        reinterpret_cast<PFN_vkGetPhysicalDeviceMemoryProperties>(pGetInstanceProcAddr(instance, "vkGetPhysicalDeviceMemoryProperties"));

    uint32_t count = 0;
    if (!pEnumPhys || pEnumPhys(instance, &count, nullptr) != VK_SUCCESS || count == 0) {
        std::snprintf(out_info->error_message, sizeof(out_info->error_message),
                      "No Vulkan physical device found");
        if (pDestroyInstance) pDestroyInstance(instance, nullptr);
        dlclose(lib);
        return -6;
    }

    std::vector<VkPhysicalDevice> devs(count);
    pEnumPhys(instance, &count, devs.data());
    VkPhysicalDeviceProperties props{};
    pGetProps(devs[0], &props);

    VkPhysicalDeviceMemoryProperties mem{};
    if (pGetMemProps) pGetMemProps(devs[0], &mem);
    uint64_t dev_local_bytes = 0;
    for (uint32_t i = 0; i < mem.memoryHeapCount; ++i) {
        if (mem.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) {
            dev_local_bytes += mem.memoryHeaps[i].size;
        }
    }

    out_info->available = 1;
    out_info->api_version_major = VK_VERSION_MAJOR(props.apiVersion);
    out_info->api_version_minor = VK_VERSION_MINOR(props.apiVersion);
    out_info->api_version_patch = VK_VERSION_PATCH(props.apiVersion);
    out_info->max_storage_buffer_range = props.limits.maxStorageBufferRange;
    out_info->max_workgroup_count_x = props.limits.maxComputeWorkGroupCount[0];
    out_info->max_workgroup_count_y = props.limits.maxComputeWorkGroupCount[1];
    out_info->max_workgroup_invocations = props.limits.maxComputeWorkGroupInvocations;
    out_info->max_descriptor_set_storage_buffers = props.limits.maxDescriptorSetStorageBuffers;
    out_info->device_local_memory_mb = dev_local_bytes / (1024ull * 1024ull);
    std::snprintf(out_info->device_name, sizeof(out_info->device_name), "%s", props.deviceName);

    if (pDestroyInstance) pDestroyInstance(instance, nullptr);
    dlclose(lib);

    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Vulkan GPU: %{public}s API %{public}u.%{public}u maxStorage=%{public}llu MiB",
                 out_info->device_name, out_info->api_version_major, out_info->api_version_minor,
                 static_cast<unsigned long long>(out_info->max_storage_buffer_range / (1024ull * 1024ull)));
    return 0;
}

int32_t spk_ohos_decode_fd_to_f32(
    int32_t fd,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_img,
    char* err_buf,
    uint32_t err_cap
) {
    if (fd < 0) {
        write_err(err_buf, err_cap, "invalid file descriptor");
        return -1;
    }

    uint8_t hdr[16] = {0};
    ssize_t hdr_n = pread(fd, hdr, sizeof(hdr), 0);
    bool likely_raster = is_standard_raster_magic(hdr, hdr_n);

#ifdef SPK_OHOS_HAS_LIBRAW
    if (!likely_raster) {
        char raw_err[256] = {0};
        int32_t raw_rc = decode_raw_fd_to_f32(fd, max_long_edge, out_img, raw_err, sizeof(raw_err));
        if (raw_rc == 0) {
            return 0;
        }
        // If it was recognized as a real RAW file (not LIBRAW_FILE_UNSUPPORTED), report the RAW error directly
        // unless it's a TIFF/container that OH_ImageSourceNative might still decode.
        if (raw_rc != -10) {
            OH_LOG_Print(LOG_APP, LOG_WARN, kLogDomain, kLogTag,
                         "LibRaw decode returned %{public}d: %{public}s; attempting ImageSource fallback",
                         raw_rc, raw_err);
            lseek(fd, 0, SEEK_SET);
            OH_ImageSourceNative* fallback_src = nullptr;
            if (OH_ImageSourceNative_CreateFromFd(fd, &fallback_src) == IMAGE_SUCCESS && fallback_src) {
                char fb_err[128] = {0};
                int32_t fb_rc = decode_image_source_to_f32(fallback_src, max_long_edge, out_img, fb_err, sizeof(fb_err));
                OH_ImageSourceNative_Release(fallback_src);
                if (fb_rc == 0) return 0;
            }
            write_err(err_buf, err_cap, raw_err);
            return raw_rc;
        }
        lseek(fd, 0, SEEK_SET);
    }
#endif

    OH_ImageSourceNative* source = nullptr;
    Image_ErrorCode rc = OH_ImageSourceNative_CreateFromFd(fd, &source);
    if (rc == IMAGE_SUCCESS && source) {
        int32_t status = decode_image_source_to_f32(source, max_long_edge, out_img, err_buf, err_cap);
        OH_ImageSourceNative_Release(source);
        if (status == 0) {
            return 0;
        }
    } else {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_ImageSourceNative_CreateFromFd failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
    }

#ifdef SPK_OHOS_HAS_LIBRAW
    if (likely_raster) {
        lseek(fd, 0, SEEK_SET);
        char raw_err[256] = {0};
        int32_t raw_rc = decode_raw_fd_to_f32(fd, max_long_edge, out_img, raw_err, sizeof(raw_err));
        if (raw_rc == 0) {
            return 0;
        }
    }
#endif
    return -2;
}

int32_t spk_ohos_decode_path_to_f32(
    const char* path,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_img,
    char* err_buf,
    uint32_t err_cap
) {
    if (!path || !*path) {
        write_err(err_buf, err_cap, "empty path");
        return -1;
    }
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        write_err(err_buf, err_cap, "open(path, O_RDONLY) failed");
        return -2;
    }
    int32_t status = spk_ohos_decode_fd_to_f32(fd, max_long_edge, out_img, err_buf, err_cap);
    close(fd);
    return status;
}

int32_t spk_ohos_generate_sample_f32(
    uint32_t width,
    uint32_t height,
    spk_ohos_decoded_image* out_img
) {
    if (!out_img || width == 0 || height == 0) return -1;
    std::memset(out_img, 0, sizeof(*out_img));

    size_t count = static_cast<size_t>(width) * static_cast<size_t>(height);
    float* rgb = static_cast<float*>(std::malloc(count * 3u * sizeof(float)));
    if (!rgb) return -2;

    // Generate a rich golden-hour landscape + studio color checker strip
    // so the user immediately sees sky highlight roll-off, halation sun disc, skin & foliage tones.
    for (uint32_t y = 0; y < height; ++y) {
        float v = static_cast<float>(y) / static_cast<float>(height - 1u);
        for (uint32_t x = 0; x < width; ++x) {
            float u = static_cast<float>(x) / static_cast<float>(width - 1u);
            float r = 0.0f, g = 0.0f, b = 0.0f;

            if (v < 0.58f) {
                // Sunset sky gradient + glowing sun near (0.68, 0.34)
                float t = v / 0.58f;
                r = 0.14f + 0.72f * std::pow(t, 1.35f);
                g = 0.24f + 0.44f * std::pow(t, 1.45f);
                b = 0.56f - 0.18f * t;

                float dx = (u - 0.68f) * (static_cast<float>(width) / static_cast<float>(height));
                float dy = v - 0.34f;
                float dist = std::sqrt(dx * dx + dy * dy);
                float sun_core = std::exp(-(dist * dist) / (0.045f * 0.045f));
                float sun_halo = std::exp(-(dist * dist) / (0.19f * 0.19f));
                r += 0.95f * sun_core + 0.32f * sun_halo;
                g += 0.85f * sun_core + 0.18f * sun_halo;
                b += 0.55f * sun_core + 0.06f * sun_halo;
            } else if (v < 0.84f) {
                // Rolling hills & warm twilight reflection
                float h_line = 0.58f + 0.045f * std::sin(u * 6.28318f * 1.4f + 0.6f) +
                               0.02f * std::cos(u * 6.28318f * 3.1f);
                if (v < h_line) {
                    r = 0.11f + 0.09f * u;
                    g = 0.16f + 0.08f * (1.0f - u);
                    b = 0.13f;
                } else {
                    float w_t = (v - 0.58f) / 0.26f;
                    float ripple = 0.025f * std::sin(v * 140.0f + u * 18.0f);
                    float sun_col = std::exp(-((u - 0.68f) * (u - 0.68f)) / 0.022f);
                    r = 0.10f + 0.18f * (1.0f - w_t) + 0.52f * sun_col + ripple;
                    g = 0.14f + 0.15f * (1.0f - w_t) + 0.36f * sun_col + ripple;
                    b = 0.22f + 0.12f * (1.0f - w_t) + 0.16f * sun_col;
                }
            } else {
                // Classic 8-patch darkroom color & greyscale reference strip along bottom
                static constexpr float kPatches[8][3] = {
                    {0.08f, 0.08f, 0.08f}, // Deep shadow
                    {0.22f, 0.22f, 0.22f}, // Dark grey
                    {0.46f, 0.46f, 0.46f}, // Mid grey (18% linear ~ 0.46 sRGB)
                    {0.84f, 0.84f, 0.84f}, // Highlight
                    {0.78f, 0.24f, 0.22f}, // Red
                    {0.82f, 0.64f, 0.52f}, // Skin tone
                    {0.26f, 0.56f, 0.30f}, // Foliage green
                    {0.20f, 0.40f, 0.76f}, // Sky blue
                };
                int idx = std::min(7, static_cast<int>(u * 8.0f));
                r = kPatches[idx][0];
                g = kPatches[idx][1];
                b = kPatches[idx][2];
            }

            size_t off = (static_cast<size_t>(y) * width + x) * 3u;
            rgb[off + 0u] = std::clamp(r, 0.0f, 1.0f);
            rgb[off + 1u] = std::clamp(g, 0.0f, 1.0f);
            rgb[off + 2u] = std::clamp(b, 0.0f, 1.0f);
        }
    }

    out_img->rgb_f32 = rgb;
    out_img->width = width;
    out_img->height = height;
    out_img->original_width = width;
    out_img->original_height = height;
    out_img->is_raw = 0;
    out_img->input_is_linear = 0;
    std::snprintf(out_img->input_color_space, sizeof(out_img->input_color_space), "sRGB");
    std::snprintf(out_img->exif_summary, sizeof(out_img->exif_summary), "Darkroom Demo · 50mm · f/2.0 · 1/250s · ISO 400");
    std::snprintf(out_img->exif_date, sizeof(out_img->exif_date), "2026:12:07 17:45:00");
    return 0;
}

void spk_ohos_free_decoded(spk_ohos_decoded_image* img) {
    if (!img) return;
    if (img->rgb_f32) {
        std::free(img->rgb_f32);
        img->rgb_f32 = nullptr;
    }
    img->width = 0;
    img->height = 0;
}

void spk_ohos_f32_rgb_to_display_rgba8(
    const float* rgb_f32,
    uint32_t width,
    uint32_t height,
    const char* input_color_space,
    int32_t input_is_linear,
    int32_t dst_is_p3,
    uint8_t* out_rgba8
) {
    if (!rgb_f32 || !out_rgba8 || width == 0 || height == 0) return;
    const size_t n = static_cast<size_t>(width) * static_cast<size_t>(height);

    const bool src_prophoto = input_color_space && std::strcmp(input_color_space, "ProPhoto RGB") == 0;
    const bool src_p3 = input_color_space && std::strcmp(input_color_space, "Display P3") == 0;
    const bool src_adobe = input_color_space && std::strcmp(input_color_space, "Adobe RGB (1998)") == 0;
    const bool dst_p3 = (dst_is_p3 != 0);

    // Zero-cost fast path: source and destination match & already sRGB/P3-OETF encoded
    if (!input_is_linear && ((src_p3 && dst_p3) || (!src_prophoto && !src_p3 && !src_adobe && !dst_p3))) {
        for (size_t i = 0; i < n; ++i) {
            float r = std::clamp(rgb_f32[3u * i + 0u], 0.0f, 1.0f);
            float g = std::clamp(rgb_f32[3u * i + 1u], 0.0f, 1.0f);
            float b = std::clamp(rgb_f32[3u * i + 2u], 0.0f, 1.0f);
            out_rgba8[4u * i + 0u] = static_cast<uint8_t>(r * 255.0f + 0.5f);
            out_rgba8[4u * i + 1u] = static_cast<uint8_t>(g * 255.0f + 0.5f);
            out_rgba8[4u * i + 2u] = static_cast<uint8_t>(b * 255.0f + 0.5f);
            out_rgba8[4u * i + 3u] = 255u;
        }
        return;
    }

    // 3x3 linear matrix from source primaries to destination primaries (Bradford D50->D65 for ProPhoto)
    float m[9] = {
        1.0f, 0.0f, 0.0f,
        0.0f, 1.0f, 0.0f,
        0.0f, 0.0f, 1.0f
    };
    if (src_prophoto && dst_p3) {
        // ProPhoto RGB (D50) Linear -> Display P3 (D65) Linear
        const float pm[9] = {
             1.632419f, -0.379592f, -0.252822f,
            -0.153708f,  1.166721f, -0.013008f,
             0.010384f, -0.062805f,  1.052426f
        };
        std::memcpy(m, pm, sizeof(m));
    } else if (src_prophoto && !dst_p3) {
        // ProPhoto RGB (D50) Linear -> sRGB (D65) Linear
        const float pm[9] = {
             2.034193f, -0.727420f, -0.306766f,
            -0.228828f,  1.231754f, -0.002922f,
            -0.008565f, -0.153269f,  1.161839f
        };
        std::memcpy(m, pm, sizeof(m));
    } else if (src_p3 && !dst_p3) {
        // Display P3 (D65) Linear -> sRGB (D65) Linear
        const float pm[9] = {
             1.224940f, -0.224940f,  0.000000f,
            -0.042057f,  1.042057f,  0.000000f,
            -0.019638f, -0.078636f,  1.098274f
        };
        std::memcpy(m, pm, sizeof(m));
    } else if (!src_p3 && !src_adobe && dst_p3) {
        // sRGB (D65) Linear -> Display P3 (D65) Linear
        const float pm[9] = {
             0.822462f,  0.177538f,  0.000000f,
             0.033194f,  0.966806f,  0.000000f,
             0.017083f,  0.072397f,  0.910520f
        };
        std::memcpy(m, pm, sizeof(m));
    } else if (src_adobe && !dst_p3) {
        // Adobe RGB (1998) Linear -> sRGB Linear
        const float pm[9] = {
             1.398355f, -0.398355f,  0.000000f,
             0.000000f,  1.000000f,  0.000000f,
             0.000000f, -0.042929f,  1.042929f
        };
        std::memcpy(m, pm, sizeof(m));
    } else if (src_adobe && dst_p3) {
        // Adobe RGB (1998) Linear -> Display P3 Linear
        const float pm[9] = {
             1.150094f, -0.150094f,  0.000000f,
             0.046417f,  0.953583f,  0.000000f,
             0.023888f,  0.026502f,  0.949610f
        };
        std::memcpy(m, pm, sizeof(m));
    }

    for (size_t i = 0; i < n; ++i) {
        float r = rgb_f32[3u * i + 0u];
        float g = rgb_f32[3u * i + 1u];
        float b = rgb_f32[3u * i + 2u];
        if (!input_is_linear) {
            if (src_prophoto) {
                r = prophoto_to_linear(r);
                g = prophoto_to_linear(g);
                b = prophoto_to_linear(b);
            } else if (src_adobe) {
                r = adobe_to_linear(r);
                g = adobe_to_linear(g);
                b = adobe_to_linear(b);
            } else {
                r = srgb_to_linear(r);
                g = srgb_to_linear(g);
                b = srgb_to_linear(b);
            }
        }
        float dr = m[0] * r + m[1] * g + m[2] * b;
        float dg = m[3] * r + m[4] * g + m[5] * b;
        float db = m[6] * r + m[7] * g + m[8] * b;

        out_rgba8[4u * i + 0u] = static_cast<uint8_t>(linear_to_srgb(dr) * 255.0f + 0.5f);
        out_rgba8[4u * i + 1u] = static_cast<uint8_t>(linear_to_srgb(dg) * 255.0f + 0.5f);
        out_rgba8[4u * i + 2u] = static_cast<uint8_t>(linear_to_srgb(db) * 255.0f + 0.5f);
        out_rgba8[4u * i + 3u] = 255u;
    }
}

void spk_ohos_f32_rgb_to_rgba8(
    const float* rgb_f32,
    uint32_t width,
    uint32_t height,
    uint8_t* out_rgba8
) {
    spk_ohos_f32_rgb_to_display_rgba8(rgb_f32, width, height, "sRGB", 0, 0, out_rgba8);
}

void spk_ohos_rgba16_to_rgba8(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    uint8_t* out_rgba8
) {
    if (!rgba16 || !out_rgba8 || width == 0 || height == 0) return;
    uint32_t stride = row_stride_px >= width ? row_stride_px : width;
    for (uint32_t y = 0; y < height; ++y) {
        const uint16_t* src = rgba16 + static_cast<size_t>(y) * stride * 4u;
        uint8_t* dst = out_rgba8 + static_cast<size_t>(y) * width * 4u;
        for (uint32_t x = 0; x < width; ++x) {
            dst[4u * x + 0u] = static_cast<uint8_t>((static_cast<uint32_t>(src[4u * x + 0u]) * 255u + 32768u) >> 16);
            dst[4u * x + 1u] = static_cast<uint8_t>((static_cast<uint32_t>(src[4u * x + 1u]) * 255u + 32768u) >> 16);
            dst[4u * x + 2u] = static_cast<uint8_t>((static_cast<uint32_t>(src[4u * x + 2u]) * 255u + 32768u) >> 16);
            dst[4u * x + 3u] = 255u;
        }
    }
}

void spk_ohos_rgba16_histogram64(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    uint32_t* out_bins_64
) {
    if (!out_bins_64) return;
    std::memset(out_bins_64, 0, 64u * sizeof(uint32_t));
    if (!rgba16 || width == 0 || height == 0) return;

    uint32_t stride = row_stride_px >= width ? row_stride_px : width;
    uint32_t step = (width * height > 250000u) ? 2u : 1u;
    uint32_t raw_bins[64] = {0};
    uint32_t max_bin = 1u;

    for (uint32_t y = 0; y < height; y += step) {
        const uint16_t* src = rgba16 + static_cast<size_t>(y) * stride * 4u;
        for (uint32_t x = 0; x < width; x += step) {
            uint32_t r = src[4u * x + 0u];
            uint32_t g = src[4u * x + 1u];
            uint32_t b = src[4u * x + 2u];
            uint32_t luma = (r * 54u + g * 183u + b * 19u) >> 8;
            uint32_t bin = luma >> 10;
            if (bin > 63u) bin = 63u;
            uint32_t v = ++raw_bins[bin];
            if (v > max_bin) max_bin = v;
        }
    }
    for (int i = 0; i < 64; ++i) {
        out_bins_64[i] = static_cast<uint32_t>((static_cast<uint64_t>(raw_bins[i]) * 1000ull) / max_bin);
    }
}

void spk_ohos_rgba16_histogram_rgb64(
    const uint16_t* rgba16,
    uint32_t width,
    uint32_t height,
    uint32_t row_stride_px,
    uint32_t* out_luma_64,
    uint32_t* out_r_64,
    uint32_t* out_g_64,
    uint32_t* out_b_64
) {
    if (out_luma_64) std::memset(out_luma_64, 0, 64u * sizeof(uint32_t));
    if (out_r_64) std::memset(out_r_64, 0, 64u * sizeof(uint32_t));
    if (out_g_64) std::memset(out_g_64, 0, 64u * sizeof(uint32_t));
    if (out_b_64) std::memset(out_b_64, 0, 64u * sizeof(uint32_t));
    if (!rgba16 || width == 0 || height == 0) return;

    uint32_t stride = row_stride_px >= width ? row_stride_px : width;
    uint32_t step = (width * height > 250000u) ? 2u : 1u;
    uint32_t raw_l[64] = {0};
    uint32_t raw_r[64] = {0};
    uint32_t raw_g[64] = {0};
    uint32_t raw_b[64] = {0};
    uint32_t max_l = 1u;
    uint32_t max_rgb = 1u;

    for (uint32_t y = 0; y < height; y += step) {
        const uint16_t* src = rgba16 + static_cast<size_t>(y) * stride * 4u;
        for (uint32_t x = 0; x < width; x += step) {
            uint32_t r = src[4u * x + 0u];
            uint32_t g = src[4u * x + 1u];
            uint32_t b = src[4u * x + 2u];
            uint32_t luma = (r * 54u + g * 183u + b * 19u) >> 8;
            uint32_t bl = std::min<uint32_t>(63u, luma >> 10);
            uint32_t br = std::min<uint32_t>(63u, r >> 10);
            uint32_t bg = std::min<uint32_t>(63u, g >> 10);
            uint32_t bb = std::min<uint32_t>(63u, b >> 10);
            max_l = std::max(max_l, ++raw_l[bl]);
            max_rgb = std::max(max_rgb, ++raw_r[br]);
            max_rgb = std::max(max_rgb, ++raw_g[bg]);
            max_rgb = std::max(max_rgb, ++raw_b[bb]);
        }
    }
    for (int i = 0; i < 64; ++i) {
        if (out_luma_64) out_luma_64[i] = static_cast<uint32_t>((static_cast<uint64_t>(raw_l[i]) * 1000ull) / max_l);
        if (out_r_64) out_r_64[i] = static_cast<uint32_t>((static_cast<uint64_t>(raw_r[i]) * 1000ull) / max_rgb);
        if (out_g_64) out_g_64[i] = static_cast<uint32_t>((static_cast<uint64_t>(raw_g[i]) * 1000ull) / max_rgb);
        if (out_b_64) out_b_64[i] = static_cast<uint32_t>((static_cast<uint64_t>(raw_b[i]) * 1000ull) / max_rgb);
    }
}

void spk_ohos_setup_edge_fonts(const char* app_files_dir) {
    if (!app_files_dir || !*app_files_dir) return;
    std::string font_dir = std::string(app_files_dir) + "/edge_fonts";
    mkdir(font_dir.c_str(), 0755);

    const char* candidates[] = {
        "/system/fonts/HarmonyOS_Sans.ttf",
        "/system/fonts/HarmonyOS_Sans_Digit_Medium.ttf",
        "/system/fonts/HarmonyOS_Sans_Regular.ttf",
        "/system/fonts/Roboto-Regular.ttf",
        "/system/fonts/DroidSans.ttf"
    };
    const char* narrow_candidates[] = {
        "/system/fonts/HarmonyOS_Sans_Condensed.ttf",
        "/system/fonts/HarmonyOS_Sans.ttf"
    };
    const char* src_regular = nullptr;
    for (const char* p : candidates) {
        if (access(p, R_OK) == 0) {
            src_regular = p;
            break;
        }
    }
    const char* src_narrow = src_regular;
    for (const char* p : narrow_candidates) {
        if (access(p, R_OK) == 0) {
            src_narrow = p;
            break;
        }
    }
    if (src_regular) {
        const char* targets[] = {
            "LiberationSans-Regular.ttf",
            "LiberationSans-Bold.ttf",
            "LiberationMono-Bold.ttf"
        };
        for (const char* name : targets) {
            std::string dst = font_dir + "/" + name;
            unlink(dst.c_str());
            symlink(src_regular, dst.c_str());
        }
        std::string narrow_dst = font_dir + "/LiberationSansNarrow-Regular.ttf";
        unlink(narrow_dst.c_str());
        symlink(src_narrow ? src_narrow : src_regular, narrow_dst.c_str());
    }
    setenv("SPEKTRALAB_FONT_DIR", font_dir.c_str(), 1);
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Edge font dir configured: %{public}s (src=%{public}s)",
                 font_dir.c_str(), src_regular ? src_regular : "none");
}

void spk_ohos_haptic_tick(int32_t duration_ms) {
    using PlayVibFn = int32_t (*)(int32_t, Vibrator_Attribute);
    static PlayVibFn play_fn = []() -> PlayVibFn {
        void* handle = dlopen("libohvibrator.z.so", RTLD_NOW | RTLD_LOCAL);
        if (!handle) return nullptr;
        return reinterpret_cast<PlayVibFn>(dlsym(handle, "OH_Vibrator_PlayVibration"));
    }();
    if (!play_fn) return;
    int32_t clamped = std::clamp(duration_ms, 1, 40);
    Vibrator_Attribute attr{};
    attr.usage = VIBRATOR_USAGE_TOUCH;
    play_fn(clamped, attr);
}

int32_t spk_ohos_copy_fd_to_fd(
    int32_t src_fd,
    int32_t dst_fd,
    char* err_buf,
    uint32_t err_cap
) {
    if (src_fd < 0 || dst_fd < 0) {
        write_err(err_buf, err_cap, "invalid file descriptor");
        return -1;
    }
    lseek(src_fd, 0, SEEK_SET);
    lseek(dst_fd, 0, SEEK_SET);
    uint8_t buf[65536];
    ssize_t total = 0;
    while (true) {
        ssize_t n = read(src_fd, buf, sizeof(buf));
        if (n == 0) break;
        if (n < 0) {
            if (errno == EINTR) continue;
            char msg[128];
            std::snprintf(msg, sizeof(msg), "read failed: %s (%d)", std::strerror(errno), errno);
            write_err(err_buf, err_cap, msg);
            return -2;
        }
        ssize_t written = 0;
        while (written < n) {
            ssize_t w = write(dst_fd, buf + written, static_cast<size_t>(n - written));
            if (w < 0) {
                if (errno == EINTR) continue;
                char msg[128];
                std::snprintf(msg, sizeof(msg), "write failed: %s (%d)", std::strerror(errno), errno);
                write_err(err_buf, err_cap, msg);
                return -3;
            }
            written += w;
        }
        total += n;
    }
    fsync(dst_fd);
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Copied %{public}lld bytes to gallery asset fd", static_cast<long long>(total));
    if (total <= 0) {
        write_err(err_buf, err_cap, "source image file is empty (0 bytes)");
        return -4;
    }
    return static_cast<int32_t>(total);
}

int32_t spk_ohos_stamp_jpeg_exif(
    const char* jpeg_path,
    const char* software_tag,
    const char* date_time_original
) {
    if (!jpeg_path || !*jpeg_path) return -1;
    OH_ImageSourceNative* source = nullptr;
    Image_ErrorCode rc = OH_ImageSourceNative_CreateFromUri(
        const_cast<char*>(jpeg_path), std::strlen(jpeg_path), &source);
    if (rc != IMAGE_SUCCESS || !source) {
        return -2;
    }
    auto set_prop = [&](const char* k, const char* v) {
        if (!k || !v || !*v) return;
        Image_String key{const_cast<char*>(k), std::strlen(k)};
        Image_String val{const_cast<char*>(v), std::strlen(v)};
        OH_ImageSourceNative_ModifyImageProperty(source, &key, &val);
    };
    set_prop("Software", software_tag);
    if (date_time_original && *date_time_original) {
        set_prop("DateTimeOriginal", date_time_original);
    }
    OH_ImageSourceNative_Release(source);
    return 0;
}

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
) {
    if (!rgba16 || width == 0 || height == 0 || out_fd < 0) {
        write_err(err_buf, err_cap, "invalid pack arguments");
        return -1;
    }

    size_t rgba8_bytes = static_cast<size_t>(width) * static_cast<size_t>(height) * 4u;
    std::vector<uint8_t> rgba8(rgba8_bytes);
    spk_ohos_rgba16_to_rgba8(rgba16, width, height, row_stride_px, rgba8.data());

    OH_Pixelmap_InitializationOptions* pm_opts = nullptr;
    Image_ErrorCode rc = OH_PixelmapInitializationOptions_Create(&pm_opts);
    if (rc != IMAGE_SUCCESS || !pm_opts) {
        write_err(err_buf, err_cap, "OH_PixelmapInitializationOptions_Create failed");
        return -2;
    }
    OH_PixelmapInitializationOptions_SetWidth(pm_opts, width);
    OH_PixelmapInitializationOptions_SetHeight(pm_opts, height);
    OH_PixelmapInitializationOptions_SetPixelFormat(pm_opts, PIXEL_FORMAT_RGBA_8888);
    OH_PixelmapInitializationOptions_SetSrcPixelFormat(pm_opts, PIXEL_FORMAT_RGBA_8888);
    OH_PixelmapInitializationOptions_SetAlphaType(pm_opts, PIXELMAP_ALPHA_TYPE_OPAQUE);

    OH_PixelmapNative* pixelmap = nullptr;
    rc = OH_PixelmapNative_CreatePixelmap(rgba8.data(), rgba8_bytes, pm_opts, &pixelmap);
    OH_PixelmapInitializationOptions_Release(pm_opts);
    if (rc != IMAGE_SUCCESS || !pixelmap) {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_PixelmapNative_CreatePixelmap failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
        return -3;
    }

    // Tag PixelMap with Display P3 or sRGB color space so ImagePacker embeds the matching ICC profile
    const bool use_p3 = output_color_space && std::strcmp(output_color_space, "Display P3") == 0;
    OH_NativeColorSpaceManager* cs_mgr = OH_NativeColorSpaceManager_CreateFromName(use_p3 ? DISPLAY_P3 : SRGB);
    if (cs_mgr) {
        Image_ErrorCode cs_rc = OH_PixelmapNative_SetColorSpaceNative(pixelmap, cs_mgr);
        OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                     "Export PixelMap color space set to %{public}s (rc=%{public}d)",
                     use_p3 ? "Display P3" : "sRGB", int(cs_rc));
    }

    OH_ImagePackerNative* packer = nullptr;
    rc = OH_ImagePackerNative_Create(&packer);
    if (rc != IMAGE_SUCCESS || !packer) {
        if (cs_mgr) OH_NativeColorSpaceManager_Destroy(cs_mgr);
        OH_PixelmapNative_Release(pixelmap);
        write_err(err_buf, err_cap, "OH_ImagePackerNative_Create failed");
        return -4;
    }

    OH_PackingOptions* pack_opts = nullptr;
    rc = OH_PackingOptions_Create(&pack_opts);
    if (rc != IMAGE_SUCCESS || !pack_opts) {
        OH_ImagePackerNative_Release(packer);
        if (cs_mgr) OH_NativeColorSpaceManager_Destroy(cs_mgr);
        OH_PixelmapNative_Release(pixelmap);
        write_err(err_buf, err_cap, "OH_PackingOptions_Create failed");
        return -5;
    }

    std::string mime_str = (mime_type && *mime_type) ? mime_type : "image/jpeg";
    Image_MimeType mime{};
    mime.data = const_cast<char*>(mime_str.c_str());
    mime.size = mime_str.size();
    OH_PackingOptions_SetMimeType(pack_opts, &mime);
    OH_PackingOptions_SetQuality(pack_opts, quality > 100 ? 100 : quality);

    rc = OH_ImagePackerNative_PackToFileFromPixelmap(packer, pack_opts, pixelmap, out_fd);
    OH_PackingOptions_Release(pack_opts);
    OH_ImagePackerNative_Release(packer);
    if (cs_mgr) OH_NativeColorSpaceManager_Destroy(cs_mgr);
    OH_PixelmapNative_Release(pixelmap);

    if (rc != IMAGE_SUCCESS) {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_ImagePackerNative_PackToFileFromPixelmap failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
        return -6;
    }
    return 0;
}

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
) {
    if (!out_path || !*out_path) {
        write_err(err_buf, err_cap, "empty output path");
        return -1;
    }
    int fd = open(out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        write_err(err_buf, err_cap, "open(out_path, O_WRONLY|O_CREAT|O_TRUNC) failed");
        return -2;
    }
    int32_t status = spk_ohos_pack_rgba16_to_fd(
        rgba16, width, height, row_stride_px, fd, mime_type, quality, output_color_space, err_buf, err_cap
    );
    close(fd);
    return status;
}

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
) {
    if (!nv21 || !out_rgba8 || src_w < 2 || src_h < 2) return;
    uint32_t stride = row_stride >= src_w ? row_stride : src_w;
    uint32_t s = (step >= 2u) ? 2u : 1u;
    size_t y_plane_bytes = static_cast<size_t>(stride) * static_cast<size_t>(src_h);
    const bool has_uv = (nv21_len >= y_plane_bytes + (static_cast<size_t>(stride) * (src_h / 2u)));
    const uint8_t* uv_plane = has_uv ? (nv21 + y_plane_bytes) : nullptr;

    int rot = ((rotation_deg % 360) + 360) % 360;
    uint32_t dw = (rot == 90 || rot == 270) ? (src_h / s) : (src_w / s);
    uint32_t dh = (rot == 90 || rot == 270) ? (src_w / s) : (src_h / s);
    if (out_w) *out_w = dw;
    if (out_h) *out_h = dh;

    // Gentle film S-curve helper in [0, 1]
    auto s_curve = [](float x, float contrast) -> float {
        x = std::clamp(x, 0.0f, 1.0f);
        float c = (x - 0.5f) * contrast + 0.5f;
        // Soft highlight shoulder roll-off
        float y = c / (1.0f + std::max(0.0f, c - 0.85f) * 0.65f);
        return std::clamp(y, 0.0f, 1.0f);
    };

    for (uint32_t oy = 0; oy < dh; ++oy) {
        uint8_t* dst_row = out_rgba8 + static_cast<size_t>(oy) * dw * 4u;
        for (uint32_t ox = 0; ox < dw; ++ox) {
            uint32_t mx = mirror_h ? (dw - 1u - ox) : ox;
            uint32_t sx = 0, sy = 0;
            if (rot == 90) {
                sx = oy * s;
                sy = (src_h - 1u) - mx * s;
            } else if (rot == 270) {
                sx = (src_w - 1u) - oy * s;
                sy = mx * s;
            } else if (rot == 180) {
                sx = (src_w - 1u) - mx * s;
                sy = (src_h - 1u) - oy * s;
            } else {
                sx = mx * s;
                sy = oy * s;
            }
            if (sx >= src_w) sx = src_w - 1u;
            if (sy >= src_h) sy = src_h - 1u;

            float Y = static_cast<float>(nv21[static_cast<size_t>(sy) * stride + sx]);
            float R = Y, G = Y, B = Y;
            if (uv_plane) {
                size_t uv_off = static_cast<size_t>(sy >> 1) * stride + (sx & ~1u);
                float V = static_cast<float>(uv_plane[uv_off + 0u]) - 128.0f;
                float U = static_cast<float>(uv_plane[uv_off + 1u]) - 128.0f;
                R = Y + 1.402f * V;
                G = Y - 0.344136f * U - 0.714136f * V;
                B = Y + 1.772f * U;
            }

            float r = std::clamp(R * (1.0f / 255.0f), 0.0f, 1.0f);
            float g = std::clamp(G * (1.0f / 255.0f), 0.0f, 1.0f);
            float b = std::clamp(B * (1.0f / 255.0f), 0.0f, 1.0f);

            // Real-time calibrated film viewfinder emulation matching loaded emulsion family
            if (film_style == 1) {
                // Kodak Portra: warm creamy highlights, gentle pastel contrast
                r = s_curve(r * 1.04f + 0.015f, 0.96f);
                g = s_curve(g * 1.01f + 0.010f, 0.96f);
                b = s_curve(b * 0.95f + 0.018f, 0.95f);
            } else if (film_style == 2) {
                // Kodak Gold / Ultramax: nostalgic golden amber warmth & punch
                r = s_curve(r * 1.09f + 0.012f, 1.08f);
                g = s_curve(g * 1.02f + 0.005f, 1.06f);
                b = s_curve(b * 0.87f + 0.010f, 1.05f);
            } else if (film_style == 3) {
                // CineStill 800T / Tungsten: cool teal-cyan shadows, glowing highlights
                float hi = std::max(0.0f, r - 0.78f);
                r = s_curve(r * 0.96f + hi * 0.35f, 1.12f);
                g = s_curve(g * 1.01f + 0.012f, 1.08f);
                b = s_curve(b * 1.12f + 0.025f, 1.04f);
            } else if (film_style == 4) {
                // Fujifilm Pro / Superia: cool-emerald greens & luminous skin tones
                r = s_curve(r * 0.98f + 0.008f, 1.02f);
                g = s_curve(g * 1.05f + 0.012f, 1.02f);
                b = s_curve(b * 1.03f + 0.010f, 1.00f);
            } else if (film_style == 5) {
                // E-6 Slide (Velvia / Ektachrome): high micro-contrast & rich chromaticity
                float luma = 0.299f * r + 0.587f * g + 0.114f * b;
                r = s_curve(luma + (r - luma) * 1.24f, 1.18f);
                g = s_curve(luma + (g - luma) * 1.20f, 1.18f);
                b = s_curve(luma + (b - luma) * 1.26f, 1.16f);
            } else if (film_style == 6) {
                // Classic Panchromatic B&W (Tri-X / HP5 / Acros)
                float bw = s_curve(0.28f * r + 0.60f * g + 0.12f * b, 1.22f);
                r = bw;
                g = bw;
                b = bw;
            }

            dst_row[4u * ox + 0u] = static_cast<uint8_t>(r * 255.0f + 0.5f);
            dst_row[4u * ox + 1u] = static_cast<uint8_t>(g * 255.0f + 0.5f);
            dst_row[4u * ox + 2u] = static_cast<uint8_t>(b * 255.0f + 0.5f);
            dst_row[4u * ox + 3u] = 255u;
        }
    }
}

int32_t spk_ohos_pack_rgba8_to_jpeg_path(
    const uint8_t* rgba8,
    uint32_t width,
    uint32_t height,
    const char* out_path,
    uint8_t quality,
    int32_t is_display_p3,
    char* err_buf,
    uint32_t err_cap
) {
    if (!rgba8 || width == 0 || height == 0 || !out_path || !*out_path) {
        write_err(err_buf, err_cap, "invalid rgba8 pack arguments");
        return -1;
    }
    int fd = open(out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        write_err(err_buf, err_cap, "open(out_path) failed");
        return -2;
    }

    size_t rgba8_bytes = static_cast<size_t>(width) * static_cast<size_t>(height) * 4u;
    OH_Pixelmap_InitializationOptions* pm_opts = nullptr;
    Image_ErrorCode rc = OH_PixelmapInitializationOptions_Create(&pm_opts);
    if (rc != IMAGE_SUCCESS || !pm_opts) {
        close(fd);
        write_err(err_buf, err_cap, "OH_PixelmapInitializationOptions_Create failed");
        return -3;
    }
    OH_PixelmapInitializationOptions_SetWidth(pm_opts, width);
    OH_PixelmapInitializationOptions_SetHeight(pm_opts, height);
    OH_PixelmapInitializationOptions_SetPixelFormat(pm_opts, PIXEL_FORMAT_RGBA_8888);
    OH_PixelmapInitializationOptions_SetSrcPixelFormat(pm_opts, PIXEL_FORMAT_RGBA_8888);
    OH_PixelmapInitializationOptions_SetAlphaType(pm_opts, PIXELMAP_ALPHA_TYPE_OPAQUE);

    OH_PixelmapNative* pixelmap = nullptr;
    rc = OH_PixelmapNative_CreatePixelmap(const_cast<uint8_t*>(rgba8), rgba8_bytes, pm_opts, &pixelmap);
    OH_PixelmapInitializationOptions_Release(pm_opts);
    if (rc != IMAGE_SUCCESS || !pixelmap) {
        close(fd);
        write_err(err_buf, err_cap, "OH_PixelmapNative_CreatePixelmap failed");
        return -4;
    }

    OH_NativeColorSpaceManager* cs_mgr = OH_NativeColorSpaceManager_CreateFromName(is_display_p3 ? DISPLAY_P3 : SRGB);
    if (cs_mgr) {
        OH_PixelmapNative_SetColorSpaceNative(pixelmap, cs_mgr);
    }

    OH_ImagePackerNative* packer = nullptr;
    rc = OH_ImagePackerNative_Create(&packer);
    if (rc != IMAGE_SUCCESS || !packer) {
        if (cs_mgr) OH_NativeColorSpaceManager_Destroy(cs_mgr);
        OH_PixelmapNative_Release(pixelmap);
        close(fd);
        write_err(err_buf, err_cap, "OH_ImagePackerNative_Create failed");
        return -5;
    }

    OH_PackingOptions* pack_opts = nullptr;
    rc = OH_PackingOptions_Create(&pack_opts);
    if (rc != IMAGE_SUCCESS || !pack_opts) {
        OH_ImagePackerNative_Release(packer);
        if (cs_mgr) OH_NativeColorSpaceManager_Destroy(cs_mgr);
        OH_PixelmapNative_Release(pixelmap);
        close(fd);
        write_err(err_buf, err_cap, "OH_PackingOptions_Create failed");
        return -6;
    }

    std::string mime_str = "image/jpeg";
    Image_MimeType mime{const_cast<char*>(mime_str.c_str()), mime_str.size()};
    OH_PackingOptions_SetMimeType(pack_opts, &mime);
    OH_PackingOptions_SetQuality(pack_opts, quality > 100 ? 100 : quality);

    rc = OH_ImagePackerNative_PackToFileFromPixelmap(packer, pack_opts, pixelmap, fd);
    OH_PackingOptions_Release(pack_opts);
    OH_ImagePackerNative_Release(packer);
    if (cs_mgr) OH_NativeColorSpaceManager_Destroy(cs_mgr);
    OH_PixelmapNative_Release(pixelmap);
    close(fd);

    if (rc != IMAGE_SUCCESS) {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_ImagePackerNative_PackToFileFromPixelmap failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
        return -7;
    }
    return 0;
}

} // extern "C"

namespace {

struct NativeCamReceiverState {
    std::mutex lifecycle_mtx;
    std::mutex cb_mtx;
    std::mutex preview_mtx;
    std::mutex capture_mtx;

    OH_ImageReceiverNative* receiver = nullptr;
    std::atomic<bool> active{false};
    std::atomic<int32_t> rotation_deg{90};
    std::atomic<int32_t> mirror_h{0};
    std::atomic<int32_t> film_style{1};
    std::atomic<uint64_t> frame_seq{0};
    std::atomic<uint64_t> total_frames{0};

    std::chrono::steady_clock::time_point last_preview_tp{};
    std::vector<uint8_t> work_rgba;
    std::vector<uint8_t> latest_rgba;
    uint32_t latest_w = 0;
    uint32_t latest_h = 0;

    std::atomic<bool> capture_pending{false};
    std::atomic<int32_t> capture_state{0}; // 0=idle/pending, 1=ok, -1=err
    std::string capture_target_path;
    std::string capture_result_msg;
};

NativeCamReceiverState& cam_state() {
    static NativeCamReceiverState st;
    return st;
}

void on_cam_image_arrive(OH_ImageReceiverNative* receiver) {
    auto& st = cam_state();
    std::unique_lock<std::mutex> cb_lock(st.cb_mtx, std::try_to_lock);
    if (!cb_lock.owns_lock()) {
        // Another callback or stop() is running; still drain 1 image if active so queue never stalls
        if (st.active.load() && receiver) {
            OH_ImageNative* drop_img = nullptr;
            if (OH_ImageReceiverNative_ReadNextImage(receiver, &drop_img) == IMAGE_SUCCESS && drop_img) {
                OH_ImageNative_Release(drop_img);
            }
        }
        return;
    }
    if (!st.active.load() || !receiver) {
        return;
    }

    OH_ImageNative* img = nullptr;
    Image_ErrorCode rc = OH_ImageReceiverNative_ReadNextImage(receiver, &img);
    if (rc != IMAGE_SUCCESS || !img) {
        return;
    }

    struct ImgAutoRelease {
        OH_ImageNative* ptr;
        ~ImgAutoRelease() {
            if (ptr) {
                OH_ImageNative_Release(ptr);
            }
        }
        void release_now() {
            if (ptr) {
                OH_ImageNative_Release(ptr);
                ptr = nullptr;
            }
        }
    } img_guard{img};

    const bool want_capture = st.capture_pending.exchange(false);
    const auto now = std::chrono::steady_clock::now();
    if (!want_capture && st.total_frames.load() > 0) {
        auto elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(now - st.last_preview_tp).count();
        if (elapsed_ms < 36) {
            // Throttle to ~25 FPS while immediately returning SurfaceBuffer to CameraDaemon
            return;
        }
    }

    Image_Size sz{0, 0};
    if (OH_ImageNative_GetImageSize(img, &sz) != IMAGE_SUCCESS || sz.width == 0 || sz.height == 0) {
        if (want_capture) {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            st.capture_result_msg = "相机帧尺寸无效";
            st.capture_state.store(-1);
        }
        return;
    }

    size_t type_count = 0;
    rc = OH_ImageNative_GetComponentTypes(img, nullptr, &type_count);
    if (rc != IMAGE_SUCCESS || type_count == 0) {
        if (want_capture) {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            st.capture_result_msg = "无法读取相机帧组件类型";
            st.capture_state.store(-1);
        }
        return;
    }

    std::vector<uint32_t> types(type_count, 0);
    uint32_t* types_ptr = types.data();
    rc = OH_ImageNative_GetComponentTypes(img, &types_ptr, &type_count);
    if (rc != IMAGE_SUCCESS || type_count == 0) {
        return;
    }
    const uint32_t comp = types[0];

    int32_t row_stride = static_cast<int32_t>(sz.width);
    size_t buf_size = 0;
    OH_NativeBuffer* native_buf = nullptr;
    OH_ImageNative_GetRowStride(img, comp, &row_stride);
    OH_ImageNative_GetBufferSize(img, comp, &buf_size);
    rc = OH_ImageNative_GetByteBuffer(img, comp, &native_buf);
    if (rc != IMAGE_SUCCESS || !native_buf || buf_size == 0) {
        if (want_capture) {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            st.capture_result_msg = "无法获取相机 NativeBuffer";
            st.capture_state.store(-1);
        }
        return;
    }

    void* vir_addr = nullptr;
    if (OH_NativeBuffer_Map(native_buf, &vir_addr) != 0 || !vir_addr) {
        if (want_capture) {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            st.capture_result_msg = "映射相机 DMA 缓冲失败";
            st.capture_state.store(-1);
        }
        return;
    }

    const uint64_t frame_idx = st.total_frames.fetch_add(1) + 1;
    if (frame_idx == 1) {
        OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                     "NativeCamReceiver first frame: %{public}ux%{public}u stride=%{public}d buf=%{public}zu comp=%{public}u types=%{public}zu",
                     sz.width, sz.height, row_stride, buf_size, comp, type_count);
    }

    const int32_t rot = st.rotation_deg.load();
    const int32_t mirror = st.mirror_h.load();
    const int32_t style = st.film_style.load();
    const uint32_t stride_u = (row_stride >= static_cast<int32_t>(sz.width)) ? static_cast<uint32_t>(row_stride) : sz.width;

    if (want_capture) {
        const int rnorm = ((rot % 360) + 360) % 360;
        const uint32_t est_w = (rnorm == 90 || rnorm == 270) ? sz.height : sz.width;
        const uint32_t est_h = (rnorm == 90 || rnorm == 270) ? sz.width : sz.height;
        std::vector<uint8_t> cap_rgba(static_cast<size_t>(est_w) * est_h * 4u);
        uint32_t cw = est_w, ch = est_h;
        spk_ohos_nv21_film_preview_rgba8(
            static_cast<const uint8_t*>(vir_addr),
            static_cast<uint32_t>(buf_size),
            sz.width,
            sz.height,
            stride_u,
            rot,
            mirror,
            0, // clean neutral full-res for 81-nm Vulkan spectral engine
            1,
            cap_rgba.data(),
            &cw,
            &ch
        );
        OH_NativeBuffer_Unmap(native_buf);
        img_guard.release_now();

        std::string target_path;
        {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            target_path = st.capture_target_path;
        }
        char err_buf[256] = {0};
        int32_t pack_rc = spk_ohos_pack_rgba8_to_jpeg_path(
            cap_rgba.data(), cw, ch, target_path.c_str(), 96, 1, err_buf, sizeof(err_buf)
        );
        {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            if (pack_rc == 0) {
                st.capture_result_msg = target_path;
                st.capture_state.store(1);
                OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                             "NativeCamReceiver shutter captured %{public}ux%{public}u -> %{public}s",
                             cw, ch, target_path.c_str());
            } else {
                st.capture_result_msg = err_buf[0] ? err_buf : "JPEG 封装失败";
                st.capture_state.store(-1);
                OH_LOG_Print(LOG_APP, LOG_ERROR, kLogDomain, kLogTag,
                             "NativeCamReceiver shutter pack failed: %{public}s", st.capture_result_msg.c_str());
            }
        }
        return;
    }

    // Live viewfinder frame (2x downsample + calibrated real-time film look)
    const int rnorm = ((rot % 360) + 360) % 360;
    const uint32_t est_w = (rnorm == 90 || rnorm == 270) ? (sz.height / 2u) : (sz.width / 2u);
    const uint32_t est_h = (rnorm == 90 || rnorm == 270) ? (sz.width / 2u) : (sz.height / 2u);
    if (est_w > 0 && est_h > 0) {
        const size_t needed = static_cast<size_t>(est_w) * est_h * 4u;
        if (st.work_rgba.size() != needed) {
            st.work_rgba.resize(needed);
        }
        uint32_t pw = est_w, ph = est_h;
        spk_ohos_nv21_film_preview_rgba8(
            static_cast<const uint8_t*>(vir_addr),
            static_cast<uint32_t>(buf_size),
            sz.width,
            sz.height,
            stride_u,
            rot,
            mirror,
            style,
            2,
            st.work_rgba.data(),
            &pw,
            &ph
        );
        OH_NativeBuffer_Unmap(native_buf);
        img_guard.release_now();

        st.last_preview_tp = now;
        {
            std::lock_guard<std::mutex> lk(st.preview_mtx);
            st.latest_rgba.swap(st.work_rgba);
            st.latest_w = pw;
            st.latest_h = ph;
        }
        st.frame_seq.fetch_add(1);
    } else {
        OH_NativeBuffer_Unmap(native_buf);
        img_guard.release_now();
    }
}

} // namespace

extern "C" {

int32_t spk_ohos_cam_start(
    uint32_t width,
    uint32_t height,
    int32_t rotation_deg,
    int32_t mirror_h,
    int32_t film_style,
    char* out_surface_id,
    uint32_t surface_id_cap
) {
    if (!out_surface_id || surface_id_cap < 8 || width == 0 || height == 0) {
        return -1;
    }
    spk_ohos_cam_stop();

    auto& st = cam_state();
    std::lock_guard<std::mutex> life_lock(st.lifecycle_mtx);

    OH_ImageReceiverOptions* opts = nullptr;
    Image_ErrorCode rc = OH_ImageReceiverOptions_Create(&opts);
    if (rc != IMAGE_SUCCESS || !opts) {
        return -2;
    }
    Image_Size sz{width, height};
    OH_ImageReceiverOptions_SetSize(opts, sz);
    OH_ImageReceiverOptions_SetCapacity(opts, 8);

    OH_ImageReceiverNative* rec = nullptr;
    rc = OH_ImageReceiverNative_Create(opts, &rec);
    OH_ImageReceiverOptions_Release(opts);
    if (rc != IMAGE_SUCCESS || !rec) {
        return -3;
    }

    uint64_t sid = 0;
    rc = OH_ImageReceiverNative_GetReceivingSurfaceId(rec, &sid);
    if (rc != IMAGE_SUCCESS || sid == 0) {
        OH_ImageReceiverNative_Release(rec);
        return -4;
    }

    st.receiver = rec;
    st.rotation_deg.store(rotation_deg);
    st.mirror_h.store(mirror_h);
    st.film_style.store(film_style);
    st.frame_seq.store(0);
    st.total_frames.store(0);
    st.capture_pending.store(false);
    st.capture_state.store(0);
    st.active.store(true);

    rc = OH_ImageReceiverNative_On(rec, on_cam_image_arrive);
    if (rc != IMAGE_SUCCESS) {
        st.active.store(false);
        st.receiver = nullptr;
        OH_ImageReceiverNative_Release(rec);
        return -5;
    }

    std::snprintf(out_surface_id, surface_id_cap, "%llu", static_cast<unsigned long long>(sid));
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "NativeCamReceiver started: %{public}ux%{public}u sid=%{public}s rot=%{public}d mirror=%{public}d",
                 width, height, out_surface_id, rotation_deg, mirror_h);
    return 0;
}

void spk_ohos_cam_update_config(
    int32_t rotation_deg,
    int32_t mirror_h,
    int32_t film_style
) {
    auto& st = cam_state();
    st.rotation_deg.store(rotation_deg);
    st.mirror_h.store(mirror_h);
    st.film_style.store(film_style);
}

void spk_ohos_cam_request_capture(const char* out_jpeg_path) {
    if (!out_jpeg_path || !*out_jpeg_path) return;
    auto& st = cam_state();
    {
        std::lock_guard<std::mutex> lk(st.capture_mtx);
        st.capture_target_path = out_jpeg_path;
        st.capture_result_msg.clear();
    }
    st.capture_state.store(0);
    st.capture_pending.store(true);
}

uint64_t spk_ohos_cam_poll_preview(
    uint64_t last_seq,
    uint8_t* out_rgba8,
    uint32_t out_cap,
    uint32_t* out_w,
    uint32_t* out_h
) {
    auto& st = cam_state();
    uint64_t seq = st.frame_seq.load();
    if (seq == 0 || seq == last_seq || !out_rgba8 || out_cap == 0) {
        return 0;
    }
    std::lock_guard<std::mutex> lk(st.preview_mtx);
    seq = st.frame_seq.load();
    if (seq == 0 || seq == last_seq || st.latest_rgba.empty() || st.latest_rgba.size() > out_cap) {
        return 0;
    }
    std::memcpy(out_rgba8, st.latest_rgba.data(), st.latest_rgba.size());
    if (out_w) *out_w = st.latest_w;
    if (out_h) *out_h = st.latest_h;
    return seq;
}

int32_t spk_ohos_cam_poll_capture(char* out_msg, uint32_t msg_cap) {
    auto& st = cam_state();
    int32_t s = st.capture_state.load();
    if (s == 0) {
        return 0;
    }
    std::lock_guard<std::mutex> lk(st.capture_mtx);
    if (out_msg && msg_cap > 0) {
        std::snprintf(out_msg, msg_cap, "%s", st.capture_result_msg.c_str());
    }
    st.capture_state.store(0);
    return s;
}

void spk_ohos_cam_stop(void) {
    auto& st = cam_state();
    std::lock_guard<std::mutex> life_lock(st.lifecycle_mtx);
    st.active.store(false);
    st.capture_pending.store(false);
    if (st.receiver) {
        OH_ImageReceiverNative_Off(st.receiver);
    }
    // Wait until any in-flight callback exits
    {
        std::lock_guard<std::mutex> cb_lock(st.cb_mtx);
    }
    if (st.receiver) {
        OH_ImageReceiverNative_Release(st.receiver);
        st.receiver = nullptr;
    }
    {
        std::lock_guard<std::mutex> lk(st.preview_mtx);
        st.latest_rgba.clear();
        st.work_rgba.clear();
        st.latest_w = 0;
        st.latest_h = 0;
    }
    st.frame_seq.store(0);
}

int32_t spk_ohos_engine_smoke_test(
    const char* resources_dir,
    char* out_json,
    uint32_t out_cap
) {
    if (!resources_dir || !out_json || out_cap == 0) return -1;

    spk_ohos_vulkan_info vk{};
    int32_t vk_rc = spk_ohos_probe_vulkan(&vk);
    if (vk_rc != 0 || !vk.available) {
        std::snprintf(out_json, out_cap,
                      "{\"ok\":false,\"stage\":\"vulkan_probe\",\"error\":\"%s\"}",
                      vk.error_message);
        return -2;
    }

    spk_engine* engine = spk_engine_create(resources_dir, nullptr);
    if (!engine) {
        std::snprintf(out_json, out_cap,
                      "{\"ok\":false,\"stage\":\"engine_create\",\"gpu\":\"%s\",\"error\":\"%s\"}",
                      vk.device_name, spk_last_error(nullptr));
        return -3;
    }

    spk_ohos_decoded_image sample{};
    if (spk_ohos_generate_sample_f32(160, 100, &sample) != 0) {
        spk_engine_destroy(engine);
        std::snprintf(out_json, out_cap, "{\"ok\":false,\"stage\":\"sample_gen\"}");
        return -4;
    }

    spk_image img{};
    img.data = sample.rgb_f32;
    img.width = sample.width;
    img.height = sample.height;
    img.channels = 3;

    const char* params =
        "{\"film_stock\":\"kodak_portra_400\",\"print_stock\":\"kodak_portra_endura\","
        "\"input_color_space\":\"sRGB\",\"input_cctf_decoding\":true,"
        "\"output_color_space\":\"Display P3\",\"output_cctf_encoding\":true,"
        "\"grain_active\":false,\"glare_active\":false}";
    char* open_json = nullptr;
    spk_session* session = spk_open(engine, &img, params, &open_json);
    spk_ohos_free_decoded(&sample);
    if (open_json) spk_string_free(open_json);

    if (!session) {
        std::snprintf(out_json, out_cap,
                      "{\"ok\":false,\"stage\":\"spk_open\",\"gpu\":\"%s\",\"error\":\"%s\"}",
                      vk.device_name, spk_last_error(engine));
        spk_engine_destroy(engine);
        return -5;
    }

    spk_result res{};
    spk_status st = spk_render(session, "live", &res);
    if (st != SPK_OK || !res.rgba16 || res.width == 0 || res.height == 0) {
        std::snprintf(out_json, out_cap,
                      "{\"ok\":false,\"stage\":\"spk_render\",\"status\":%d,\"gpu\":\"%s\",\"error\":\"%s\"}",
                      int(st), vk.device_name, spk_last_error(engine));
        spk_session_release(session);
        spk_engine_destroy(engine);
        return -6;
    }

    uint64_t sum = 0;
    size_t n = static_cast<size_t>(res.width) * res.height;
    for (size_t i = 0; i < n; ++i) {
        sum += res.rgba16[i * 4u + 0u] + res.rgba16[i * 4u + 1u] + res.rgba16[i * 4u + 2u];
    }
    double mean = n > 0 ? static_cast<double>(sum) / (3.0 * static_cast<double>(n) * 65535.0) : 0.0;

    char libraw_ver[64] = {0};
    spk_ohos_libraw_version(libraw_ver, sizeof(libraw_ver));

    std::snprintf(
        out_json, out_cap,
        "{\"ok\":true,\"gpu\":\"%s\",\"vulkan\":\"%u.%u.%u\",\"maxStorageMB\":%llu,"
        "\"renderedWidth\":%u,\"renderedHeight\":%u,\"elapsedMs\":%.2f,\"meanLuma\":%.4f,"
        "\"outputColorSpace\":\"Display P3\",\"rawDecoder\":\"%s\"}",
        vk.device_name,
        vk.api_version_major, vk.api_version_minor, vk.api_version_patch,
        static_cast<unsigned long long>(vk.max_storage_buffer_range / (1024ull * 1024ull)),
        res.width, res.height, res.elapsed_ms, mean, libraw_ver
    );

    spk_result_free(&res);
    spk_session_release(session);
    spk_trim_pool(engine, 0);
    spk_engine_destroy(engine);
    return 0;
}

} // extern "C"
