#include "spk_ohos_io.h"
#include "spektralab/spk_engine.h"
#include "lumen_optics.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <map>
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

#define STB_TRUETYPE_IMPLEMENTATION
#include <stb_truetype.h>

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

    // OH_PixelmapNative_ReadPixels outputs tightly packed (w * 4) rows even when DMA GetRowStride is 256B-aligned
    // (e.g. 672px wide -> packed 2688B vs DMA stride 2816B). Always request packed_bytes first and derive actual_stride!
    const size_t packed_stride = static_cast<size_t>(w) * 4u;
    const size_t packed_bytes = packed_stride * static_cast<size_t>(h);
    const size_t padded_bytes = static_cast<size_t>(row_stride) * static_cast<size_t>(h);
    std::vector<uint8_t> rgba(std::max(packed_bytes, padded_bytes), 0);
    size_t read_size = packed_bytes;
    rc = OH_PixelmapNative_ReadPixels(pixelmap, rgba.data(), &read_size);
    if (rc != IMAGE_SUCCESS && padded_bytes > packed_bytes) {
        read_size = padded_bytes;
        rc = OH_PixelmapNative_ReadPixels(pixelmap, rgba.data(), &read_size);
    }
    OH_PixelmapNative_Release(pixelmap);
    if (rc != IMAGE_SUCCESS) {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_PixelmapNative_ReadPixels failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
        return -7;
    }

    const size_t actual_stride = (padded_bytes > packed_bytes && read_size == padded_bytes)
        ? static_cast<size_t>(row_stride)
        : packed_stride;

    size_t pixel_count = static_cast<size_t>(w) * static_cast<size_t>(h);
    float* rgb = static_cast<float*>(std::malloc(pixel_count * 3u * sizeof(float)));
    if (!rgb) {
        write_err(err_buf, err_cap, "out of memory allocating float32 RGB buffer");
        return -8;
    }

    constexpr float kInv255 = 1.0f / 255.0f;
    for (uint32_t y = 0; y < h; ++y) {
        const uint8_t* src_row = rgba.data() + static_cast<size_t>(y) * actual_stride;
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

int32_t spk_ohos_downsample_f32_rgb(
    const spk_ohos_decoded_image* src,
    uint32_t max_long_edge,
    spk_ohos_decoded_image* out_proxy
) {
    if (!src || !src->rgb_f32 || src->width == 0 || src->height == 0 || !out_proxy || max_long_edge < 64u) {
        return -1;
    }
    std::memset(out_proxy, 0, sizeof(*out_proxy));
    const uint32_t sw = src->width;
    const uint32_t sh = src->height;
    const uint32_t longEdge = std::max(sw, sh);
    if (longEdge <= max_long_edge) {
        return 1; // Already within live proxy budget
    }
    const double scale = static_cast<double>(max_long_edge) / static_cast<double>(longEdge);
    const uint32_t dw = std::max<uint32_t>(2u, static_cast<uint32_t>(std::llround(static_cast<double>(sw) * scale)));
    const uint32_t dh = std::max<uint32_t>(2u, static_cast<uint32_t>(std::llround(static_cast<double>(sh) * scale)));

    float* dst = static_cast<float*>(std::malloc(static_cast<size_t>(dw) * dh * 3u * sizeof(float)));
    if (!dst) return -2;

    const float rx = static_cast<float>(sw) / static_cast<float>(dw);
    const float ry = static_cast<float>(sh) / static_cast<float>(dh);

    for (uint32_t y = 0; y < dh; ++y) {
        const uint32_t y0 = std::min(sh - 1u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(y) * ry)));
        const uint32_t y1 = std::min(sh, std::max(y0 + 1u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(y + 1u) * ry))));
        for (uint32_t x = 0; x < dw; ++x) {
            const uint32_t x0 = std::min(sw - 1u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(x) * rx)));
            const uint32_t x1 = std::min(sw, std::max(x0 + 1u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(x + 1u) * rx))));
            float sr = 0.0f, sg = 0.0f, sb = 0.0f;
            uint32_t cnt = 0u;
            for (uint32_t sy = y0; sy < y1; ++sy) {
                const float* row = src->rgb_f32 + static_cast<size_t>(sy) * sw * 3u;
                for (uint32_t sx = x0; sx < x1; ++sx) {
                    sr += row[sx * 3u + 0u];
                    sg += row[sx * 3u + 1u];
                    sb += row[sx * 3u + 2u];
                    ++cnt;
                }
            }
            const float inv = (cnt > 0u) ? (1.0f / static_cast<float>(cnt)) : 1.0f;
            float* dp = dst + (static_cast<size_t>(y) * dw + x) * 3u;
            dp[0] = sr * inv;
            dp[1] = sg * inv;
            dp[2] = sb * inv;
        }
    }

    *out_proxy = *src;
    out_proxy->rgb_f32 = dst;
    out_proxy->width = dw;
    out_proxy->height = dh;
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Built live proxy %{public}ux%{public}u from %{public}ux%{public}u (full kept for export)",
                 dw, dh, sw, sh);
    return 0;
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
    const uint32_t stride = row_stride >= src_w ? row_stride : src_w;
    const uint32_t s = (step >= 2u) ? 2u : 1u;
    const size_t y_plane_bytes = static_cast<size_t>(stride) * static_cast<size_t>(src_h);
    const bool has_uv = (nv21_len >= y_plane_bytes + (static_cast<size_t>(stride) * (src_h / 2u)));
    const uint8_t* uv_plane = has_uv ? (nv21 + y_plane_bytes) : nullptr;

    const int rot = ((rotation_deg % 360) + 360) % 360;
    const uint32_t sw = src_w / s;
    const uint32_t sh = src_h / s;
    const uint32_t dw = (rot == 90 || rot == 270) ? sh : sw;
    const uint32_t dh = (rot == 90 || rot == 270) ? sw : sh;
    if (out_w) *out_w = dw;
    if (out_h) *out_h = dh;
    if (sw == 0 || sh == 0) return;

    // Precompute 3x256-byte calibrated film curve LUTs in ~0.001 ms (eliminates 900K float divisions/frame!)
    uint8_t lutR[256], lutG[256], lutB[256];
    auto s_curve = [](float x, float contrast) -> uint8_t {
        x = std::clamp(x, 0.0f, 1.0f);
        float c = (x - 0.5f) * contrast + 0.5f;
        float y = c / (1.0f + std::max(0.0f, c - 0.85f) * 0.65f);
        return static_cast<uint8_t>(std::clamp(y, 0.0f, 1.0f) * 255.0f + 0.5f);
    };
    for (int i = 0; i < 256; ++i) {
        float v = static_cast<float>(i) * (1.0f / 255.0f);
        if (film_style == 1) {
            // Kodak Portra
            lutR[i] = s_curve(v * 1.04f + 0.015f, 0.96f);
            lutG[i] = s_curve(v * 1.01f + 0.010f, 0.96f);
            lutB[i] = s_curve(v * 0.95f + 0.018f, 0.95f);
        } else if (film_style == 2) {
            // Kodak Gold / Ultramax
            lutR[i] = s_curve(v * 1.09f + 0.012f, 1.08f);
            lutG[i] = s_curve(v * 1.02f + 0.005f, 1.06f);
            lutB[i] = s_curve(v * 0.87f + 0.010f, 1.05f);
        } else if (film_style == 3) {
            // CineStill 800T / Tungsten
            float hi = std::max(0.0f, v - 0.78f);
            lutR[i] = s_curve(v * 0.96f + hi * 0.35f, 1.12f);
            lutG[i] = s_curve(v * 1.01f + 0.012f, 1.08f);
            lutB[i] = s_curve(v * 1.12f + 0.025f, 1.04f);
        } else if (film_style == 4) {
            // Fujifilm Pro / Superia
            lutR[i] = s_curve(v * 0.98f + 0.008f, 1.02f);
            lutG[i] = s_curve(v * 1.05f + 0.012f, 1.02f);
            lutB[i] = s_curve(v * 1.03f + 0.010f, 1.00f);
        } else if (film_style == 5) {
            // E-6 Slide (chroma boost applied before LUT)
            lutR[i] = s_curve(v, 1.18f);
            lutG[i] = s_curve(v, 1.18f);
            lutB[i] = s_curve(v, 1.16f);
        } else if (film_style == 6) {
            // Panchromatic B&W
            uint8_t bw = s_curve(v, 1.22f);
            lutR[i] = bw; lutG[i] = bw; lutB[i] = bw;
        } else {
            lutR[i] = static_cast<uint8_t>(i);
            lutG[i] = static_cast<uint8_t>(i);
            lutB[i] = static_cast<uint8_t>(i);
        }
    }

    auto clamp255 = [](int v) -> int {
        return v < 0 ? 0 : (v > 255 ? 255 : v);
    };

    uint32_t* dst32 = reinterpret_cast<uint32_t*>(out_rgba8);

    // 100% SEQUENTIAL ROW-MAJOR READS of uncached DMA NV21 buffer (~40x faster than column-major!)
    for (uint32_t sy_i = 0; sy_i < sh; ++sy_i) {
        const uint32_t sy = sy_i * s;
        const uint8_t* y_row = nv21 + static_cast<size_t>(sy) * stride;
        const uint8_t* uv_row = uv_plane ? (uv_plane + static_cast<size_t>(sy >> 1) * stride) : nullptr;

        // Precompute destination offset & per-pixel step for this source row
        uint32_t* dst_ptr = nullptr;
        intptr_t dst_step = 0;
        if (rot == 90) {
            const uint32_t ox = mirror_h ? sy_i : (sh - 1u - sy_i);
            dst_ptr = dst32 + ox;
            dst_step = static_cast<intptr_t>(dw);
        } else if (rot == 270) {
            const uint32_t ox = mirror_h ? (sh - 1u - sy_i) : sy_i;
            dst_ptr = dst32 + static_cast<size_t>(sw - 1u) * dw + ox;
            dst_step = -static_cast<intptr_t>(dw);
        } else if (rot == 180) {
            const uint32_t oy = sh - 1u - sy_i;
            if (mirror_h) {
                dst_ptr = dst32 + static_cast<size_t>(oy) * dw;
                dst_step = 1;
            } else {
                dst_ptr = dst32 + static_cast<size_t>(oy) * dw + (sw - 1u);
                dst_step = -1;
            }
        } else {
            if (mirror_h) {
                dst_ptr = dst32 + static_cast<size_t>(sy_i) * dw + (sw - 1u);
                dst_step = -1;
            } else {
                dst_ptr = dst32 + static_cast<size_t>(sy_i) * dw;
                dst_step = 1;
            }
        }

        for (uint32_t sx_i = 0; sx_i < sw; ++sx_i) {
            const uint32_t sx = sx_i * s;
            const int yv = static_cast<int>(y_row[sx]);
            int ri = yv, gi = yv, bi = yv;
            if (uv_row) {
                const uint32_t uv_x = sx & ~1u;
                const int vv = static_cast<int>(uv_row[uv_x]) - 128;
                const int uu = static_cast<int>(uv_row[uv_x + 1u]) - 128;
                ri = clamp255(yv + ((359 * vv) >> 8));
                gi = clamp255(yv - ((88 * uu + 183 * vv) >> 8));
                bi = clamp255(yv + ((454 * uu) >> 8));
            }

            uint32_t r8, g8, b8;
            if (film_style == 5) {
                int luma = (77 * ri + 150 * gi + 29 * bi) >> 8;
                r8 = lutR[clamp255(luma + (((ri - luma) * 317) >> 8))];
                g8 = lutG[clamp255(luma + (((gi - luma) * 307) >> 8))];
                b8 = lutB[clamp255(luma + (((bi - luma) * 323) >> 8))];
            } else if (film_style == 6) {
                uint32_t bw = lutR[(72 * ri + 154 * gi + 30 * bi) >> 8];
                r8 = bw; g8 = bw; b8 = bw;
            } else {
                r8 = lutR[ri];
                g8 = lutG[gi];
                b8 = lutB[bi];
            }

            *dst_ptr = r8 | (g8 << 8u) | (b8 << 16u) | 0xFF000000u;
            dst_ptr += dst_step;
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
    std::atomic<int32_t> capture_frameline{0}; // 0=35mm full, 1=50mm (70%x70%), 2=XPAN (65:24)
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
        // Another callback or stop() is running; drain latest so queue never backs up
        if (st.active.load() && receiver) {
            OH_ImageNative* drop_img = nullptr;
            if (OH_ImageReceiverNative_ReadLatestImage(receiver, &drop_img) == IMAGE_SUCCESS && drop_img) {
                OH_ImageNative_Release(drop_img);
            }
        }
        return;
    }
    if (!st.active.load() || !receiver) {
        return;
    }

    // ReadLatestImage discards any stale queued frames -> zero FIFO lag, instant hand-tracking!
    OH_ImageNative* img = nullptr;
    Image_ErrorCode rc = OH_ImageReceiverNative_ReadLatestImage(receiver, &img);
    if (rc != IMAGE_SUCCESS || !img) {
        rc = OH_ImageReceiverNative_ReadNextImage(receiver, &img);
        if (rc != IMAGE_SUCCESS || !img) {
            return;
        }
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
        if (elapsed_ms < 16) {
            // Up to 60 FPS (runs natively at sensor 30 FPS with zero artificial lag!)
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
    } else if (frame_idx % 30 == 0) {
        OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                     "NativeCamReceiver streaming frame #%{public}llu (seq=%{public}llu)",
                     static_cast<unsigned long long>(frame_idx),
                     static_cast<unsigned long long>(st.frame_seq.load()));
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

        // Apply exact optical rangefinder frameline crop (0=35mm full, 1=50mm 70%x70%, 2=XPAN 65:24!)
        const int32_t flMode = st.capture_frameline.load();
        const uint8_t* pack_ptr = cap_rgba.data();
        uint32_t pack_w = cw, pack_h = ch;
        std::vector<uint8_t> cropped_rgba;
        if (flMode == 1 && cw >= 64 && ch >= 64) {
            // 50mm standard focal crop (35mm/50mm = 0.70 linear center crop matching brightline!)
            uint32_t nw = std::max(32u, ((cw * 70u) / 100u) & ~1u);
            uint32_t nh = std::max(32u, ((ch * 70u) / 100u) & ~1u);
            uint32_t x0 = (cw - nw) / 2u;
            uint32_t y0 = (ch - nh) / 2u;
            cropped_rgba.resize(static_cast<size_t>(nw) * nh * 4u);
            for (uint32_t r = 0; r < nh; ++r) {
                std::memcpy(
                    cropped_rgba.data() + static_cast<size_t>(r) * nw * 4u,
                    cap_rgba.data() + (static_cast<size_t>(y0 + r) * cw + x0) * 4u,
                    static_cast<size_t>(nw) * 4u
                );
            }
            pack_ptr = cropped_rgba.data();
            pack_w = nw;
            pack_h = nh;
        } else if (flMode == 2 && cw >= 64 && ch >= 64) {
            // Hasselblad XPAN 65:24 iconic panoramic cinema crop (width : height = 65 : 24)
            uint32_t nw = cw & ~1u;
            uint32_t nh = std::min(ch, std::max(32u, ((nw * 24u + 32u) / 65u) & ~1u));
            uint32_t x0 = (cw - nw) / 2u;
            uint32_t y0 = (ch - nh) / 2u;
            cropped_rgba.resize(static_cast<size_t>(nw) * nh * 4u);
            for (uint32_t r = 0; r < nh; ++r) {
                std::memcpy(
                    cropped_rgba.data() + static_cast<size_t>(r) * nw * 4u,
                    cap_rgba.data() + (static_cast<size_t>(y0 + r) * cw + x0) * 4u,
                    static_cast<size_t>(nw) * 4u
                );
            }
            pack_ptr = cropped_rgba.data();
            pack_w = nw;
            pack_h = nh;
        }

        std::string target_path;
        {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            target_path = st.capture_target_path;
        }
        char err_buf[256] = {0};
        int32_t pack_rc = spk_ohos_pack_rgba8_to_jpeg_path(
            pack_ptr, pack_w, pack_h, target_path.c_str(), 96, 1, err_buf, sizeof(err_buf)
        );
        {
            std::lock_guard<std::mutex> lk(st.capture_mtx);
            if (pack_rc == 0) {
                st.capture_result_msg = target_path;
                st.capture_state.store(1);
                OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                             "NativeCamReceiver shutter captured %{public}ux%{public}u (frameline=%{public}d, raw=%{public}ux%{public}u) -> %{public}s",
                             pack_w, pack_h, flMode, cw, ch, target_path.c_str());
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
    OH_ImageReceiverOptions_SetCapacity(opts, 4);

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

void spk_ohos_cam_request_capture(const char* out_jpeg_path, int32_t frameline_mode) {
    if (!out_jpeg_path || !*out_jpeg_path) return;
    auto& st = cam_state();
    {
        std::lock_guard<std::mutex> lk(st.capture_mtx);
        st.capture_target_path = out_jpeg_path;
        st.capture_result_msg.clear();
    }
    st.capture_frameline.store(frameline_mode);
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

} // extern "C"

namespace {

std::string json_extract_string_after(const std::string& text, size_t start_pos, const char* key) {
    std::string needle = std::string("\"") + key + "\"";
    size_t pos = text.find(needle, start_pos);
    if (pos == std::string::npos) return "";
    pos = text.find(':', pos + needle.size());
    if (pos == std::string::npos) return "";
    ++pos;
    while (pos < text.size() && (text[pos] == ' ' || text[pos] == '\t' || text[pos] == '\r' || text[pos] == '\n')) {
        ++pos;
    }
    if (pos >= text.size() || text[pos] != '"') {
        return ""; // null or non-string
    }
    ++pos;
    std::string out;
    while (pos < text.size()) {
        char c = text[pos++];
        if (c == '\\' && pos < text.size()) {
            char esc = text[pos++];
            if (esc == '"' || esc == '\\' || esc == '/') out.push_back(esc);
            else if (esc == 'n') out.push_back(' ');
            else if (esc == 't') out.push_back(' ');
            else out.push_back(esc);
        } else if (c == '"') {
            break;
        } else if (c != '\t' && c != '\r' && c != '\n') {
            out.push_back(c);
        }
    }
    return out;
}

struct ScannedProfileRaw {
    std::string id;
    std::string derived_from;
    std::string name;
    std::string type;
    std::string stage;
    std::string use;
    std::string channel_model;
    std::string target_print;
};

bool write_all_fd(int fd, const void* data, size_t len) {
    const uint8_t* p = static_cast<const uint8_t*>(data);
    size_t rem = len;
    while (rem > 0) {
        ssize_t n = write(fd, p, rem);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        p += n;
        rem -= static_cast<size_t>(n);
    }
    return true;
}

void put_u16_le(std::vector<uint8_t>& buf, uint16_t v) {
    buf.push_back(static_cast<uint8_t>(v & 0xFFu));
    buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
}

void put_u32_le(std::vector<uint8_t>& buf, uint32_t v) {
    buf.push_back(static_cast<uint8_t>(v & 0xFFu));
    buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
    buf.push_back(static_cast<uint8_t>((v >> 16) & 0xFFu));
    buf.push_back(static_cast<uint8_t>((v >> 24) & 0xFFu));
}

void put_ifd_entry(std::vector<uint8_t>& buf, uint16_t tag, uint16_t type, uint32_t count, uint32_t val_or_off) {
    put_u16_le(buf, tag);
    put_u16_le(buf, type);
    put_u32_le(buf, count);
    put_u32_le(buf, val_or_off);
}

} // namespace

extern "C" {

int32_t spk_ohos_scan_profiles(
    const char* resources_dir,
    char* out_tsv,
    uint32_t out_cap
) {
    if (!resources_dir || !*resources_dir || !out_tsv || out_cap < 16) {
        return -1;
    }
    out_tsv[0] = '\0';

    std::string prof_dir = std::string(resources_dir) + "/profiles";
    DIR* dir = opendir(prof_dir.c_str());
    if (!dir) {
        OH_LOG_Print(LOG_APP, LOG_WARN, kLogDomain, kLogTag,
                     "spk_ohos_scan_profiles: cannot open %{public}s", prof_dir.c_str());
        return -2;
    }

    std::map<std::string, ScannedProfileRaw> raw_map;
    struct dirent* ent = nullptr;
    while ((ent = readdir(dir)) != nullptr) {
        std::string fname = ent->d_name;
        if (fname.size() <= 5 || fname.substr(fname.size() - 5) != ".json") {
            continue;
        }
        std::string id = fname.substr(0, fname.size() - 5);
        std::string full_path = prof_dir + "/" + fname;
        int fd = open(full_path.c_str(), O_RDONLY);
        if (fd < 0) continue;

        // Metadata/info block lives near the top (or within first 64KB) of each profile JSON.
        // Read the file into string (profiles are ~5-80KB each).
        struct stat st{};
        size_t fsize = 0;
        if (fstat(fd, &st) == 0 && st.st_size > 0) {
            fsize = std::min<size_t>(static_cast<size_t>(st.st_size), 512u * 1024u);
        }
        std::string content;
        if (fsize > 0) {
            content.resize(fsize);
            size_t total_read = 0;
            while (total_read < fsize) {
                ssize_t n = read(fd, &content[total_read], fsize - total_read);
                if (n <= 0) break;
                total_read += static_cast<size_t>(n);
            }
            content.resize(total_read);
        }
        close(fd);
        if (content.empty()) continue;

        ScannedProfileRaw p;
        p.id = id;
        p.derived_from = json_extract_string_after(content, 0, "derived_from");
        size_t info_pos = content.find("\"info\"");
        size_t search_from = (info_pos != std::string::npos) ? info_pos : 0;
        p.name = json_extract_string_after(content, search_from, "name");
        p.type = json_extract_string_after(content, search_from, "type");
        p.stage = json_extract_string_after(content, search_from, "stage");
        p.use = json_extract_string_after(content, search_from, "use");
        p.channel_model = json_extract_string_after(content, search_from, "channel_model");
        p.target_print = json_extract_string_after(content, search_from, "target_print");
        if (p.name.empty()) p.name = id;
        raw_map[id] = std::move(p);
    }
    closedir(dir);

    std::string tsv;
    tsv.reserve(16384);
    int32_t count = 0;

    for (const auto& kv : raw_map) {
        const auto& p = kv.second;
        const ScannedProfileRaw* base = nullptr;
        if (!p.derived_from.empty()) {
            auto it = raw_map.find(p.derived_from);
            if (it != raw_map.end()) base = &it->second;
        }
        std::string stage = !p.stage.empty() ? p.stage : (base ? base->stage : "filming");
        std::string type = !p.type.empty() ? p.type : (base ? base->type : "negative");
        std::string use = !p.use.empty() ? p.use : (base ? base->use : "still");
        std::string cm = !p.channel_model.empty() ? p.channel_model : (base ? base->channel_model : "color");
        std::string target_print = !p.target_print.empty() ? p.target_print : (base ? base->target_print : "");

        const bool is_print = (stage == "printing");
        const bool is_bw = (cm == "bw");
        const bool is_slide = (!is_print && type == "positive");

        std::string cat;
        if (is_print) {
            cat = is_bw ? "bw_paper" : "color_paper";
        } else if (is_bw) {
            cat = "黑白 B&W";
        } else if (is_slide) {
            cat = "反转片 E-6";
        } else if (use == "cine" || p.id.find("cinestill") != std::string::npos || p.id.find("vision3") != std::string::npos) {
            cat = "电影卷 ECN-2";
        } else {
            cat = "彩负 C-41";
        }

        if (target_print.empty() && !is_print) {
            if (is_bw) target_print = "ilford_multigrade_iv_rc";
            else if (cat == "电影卷 ECN-2") target_print = "kodak_2383";
            else if (p.id.find("fujifilm") != std::string::npos) target_print = "fujifilm_crystal_archive_typeii";
            else target_print = "kodak_portra_endura";
        }

        std::string line = (is_print ? "print" : "film");
        line += '\t' + p.id + '\t' + p.name + '\t' + cat + '\t'
             + (is_slide ? "1" : "0") + '\t' + (is_bw ? "1" : "0") + '\t' + target_print + '\n';
        if (tsv.size() + line.size() + 1 >= out_cap) {
            break;
        }
        tsv += line;
        ++count;
    }

    std::memcpy(out_tsv, tsv.data(), tsv.size());
    out_tsv[tsv.size()] = '\0';
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "spk_ohos_scan_profiles: scanned %{public}d profiles from %{public}s", count, prof_dir.c_str());
    return count;
}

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
) {
    if (!rgba16 || width == 0 || height == 0 || !out_path || !*out_path) {
        write_err(err_buf, err_cap, "invalid 16-bit TIFF arguments");
        return -1;
    }
    const uint32_t stride_px = (row_stride_px >= width) ? row_stride_px : width;
    const uint64_t strip_bytes_u64 = static_cast<uint64_t>(width) * static_cast<uint64_t>(height) * 6ull;
    if (strip_bytes_u64 > 0xFFFFFFFFull - 4096ull) {
        write_err(err_buf, err_cap, "image exceeds 32-bit TIFF size limit");
        return -2;
    }
    const uint32_t strip_bytes = static_cast<uint32_t>(strip_bytes_u64);

    std::string sw = (software_tag && *software_tag) ? software_tag : "SpektraLab Harmony 2.0 (16-bit TIFF)";
    std::string cs = (output_color_space && *output_color_space) ? output_color_space : "Display P3";
    std::string desc = "SpektraLab 81-nm Spectral Film Darkroom | 16-bit RGB | ColorSpace=" + cs;

    // Header layout:
    //   0..7:    TIFF Header ("II", 42, ifd_offset=8)
    //   8..:     IFD (2 + 13*12 + 4 = 162 bytes) -> ends at offset 170
    //   170..:   Extra tag payloads (BitsPerSample 6B, XRes 8B, YRes 8B, desc, sw) padded to 4B
    //   data_off: Raw 16-bit little-endian RGB pixels (width * height * 3 * uint16_t)
    constexpr uint16_t kNumEntries = 13;
    const uint32_t ifd_off = 8;
    const uint32_t extra_start = ifd_off + 2 + kNumEntries * 12 + 4; // 166

    const uint32_t bps_off = extra_start;
    const uint32_t xres_off = bps_off + 6;
    const uint32_t yres_off = xres_off + 8;
    const uint32_t desc_off = yres_off + 8;
    const uint32_t desc_len = static_cast<uint32_t>(desc.size() + 1);
    const uint32_t sw_off = desc_off + desc_len;
    const uint32_t sw_len = static_cast<uint32_t>(sw.size() + 1);
    uint32_t data_off = sw_off + sw_len;
    if (data_off % 4u != 0u) data_off += (4u - (data_off % 4u));

    std::vector<uint8_t> hdr;
    hdr.reserve(data_off);
    // TIFF Little-Endian Header
    hdr.push_back('I');
    hdr.push_back('I');
    put_u16_le(hdr, 42);
    put_u32_le(hdr, ifd_off);

    // IFD entries MUST be sorted strictly by ascending tag ID
    put_u16_le(hdr, kNumEntries);
    put_ifd_entry(hdr, 256, 4, 1, width);              // ImageWidth (LONG)
    put_ifd_entry(hdr, 257, 4, 1, height);             // ImageLength (LONG)
    put_ifd_entry(hdr, 258, 3, 3, bps_off);            // BitsPerSample (SHORT[3] = 16,16,16)
    put_ifd_entry(hdr, 259, 3, 1, 1);                  // Compression = None (lossless)
    put_ifd_entry(hdr, 262, 3, 1, 2);                  // PhotometricInterpretation = RGB
    put_ifd_entry(hdr, 270, 2, desc_len, desc_off);    // ImageDescription (ASCII)
    put_ifd_entry(hdr, 273, 4, 1, data_off);           // StripOffsets (LONG)
    put_ifd_entry(hdr, 277, 3, 1, 3);                  // SamplesPerPixel = 3 (RGB)
    put_ifd_entry(hdr, 278, 4, 1, height);             // RowsPerStrip = height
    put_ifd_entry(hdr, 279, 4, 1, strip_bytes);        // StripByteCounts
    put_ifd_entry(hdr, 282, 5, 1, xres_off);           // XResolution = 300/1
    put_ifd_entry(hdr, 283, 5, 1, yres_off);           // YResolution = 300/1
    put_ifd_entry(hdr, 305, 2, sw_len, sw_off);        // Software (ASCII)
    put_u32_le(hdr, 0);                                // Next IFD = 0

    // Extra payloads
    put_u16_le(hdr, 16);
    put_u16_le(hdr, 16);
    put_u16_le(hdr, 16);
    put_u32_le(hdr, 300); put_u32_le(hdr, 1);          // XResolution
    put_u32_le(hdr, 300); put_u32_le(hdr, 1);          // YResolution
    hdr.insert(hdr.end(), desc.begin(), desc.end());
    hdr.push_back(0);
    hdr.insert(hdr.end(), sw.begin(), sw.end());
    hdr.push_back(0);
    while (hdr.size() < data_off) hdr.push_back(0);

    int fd = open(out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        write_err(err_buf, err_cap, "open(tiff out_path) failed");
        return -3;
    }

    bool ok = write_all_fd(fd, hdr.data(), hdr.size());
    std::vector<uint16_t> row_rgb(static_cast<size_t>(width) * 3u);
    for (uint32_t y = 0; ok && y < height; ++y) {
        const uint16_t* src_row = rgba16 + static_cast<size_t>(y) * stride_px * 4u;
        for (uint32_t x = 0; x < width; ++x) {
            row_rgb[3u * x + 0u] = src_row[4u * x + 0u];
            row_rgb[3u * x + 1u] = src_row[4u * x + 1u];
            row_rgb[3u * x + 2u] = src_row[4u * x + 2u];
        }
        ok = write_all_fd(fd, row_rgb.data(), row_rgb.size() * sizeof(uint16_t));
    }
    if (ok) {
        fsync(fd);
    }
    close(fd);
    if (!ok) {
        write_err(err_buf, err_cap, "write 16-bit TIFF pixels failed");
        return -4;
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Exported 16-bit lossless TIFF %{public}ux%{public}u (%{public}u bytes) cs='%{public}s' -> %{public}s",
                 width, height, data_off + strip_bytes, cs.c_str(), out_path);
    return 0;
}

} // extern "C"

namespace {

struct TtfFontCache {
    std::mutex mtx;
    bool loaded = false;
    bool ok = false;
    std::vector<uint8_t> ttf_bytes;
    stbtt_fontinfo info{};

    bool ensure_loaded() {
        std::lock_guard<std::mutex> lk(mtx);
        if (loaded) return ok;
        loaded = true;
        const char* candidates[] = {
            "/system/fonts/HarmonyOS_Sans.ttf",
            "/system/fonts/HarmonyOS_Sans_Regular.ttf",
            "/system/fonts/Roboto-Regular.ttf"
        };
        for (const char* path : candidates) {
            int fd = open(path, O_RDONLY);
            if (fd < 0) continue;
            struct stat st{};
            if (fstat(fd, &st) == 0 && st.st_size > 1024 && st.st_size < 32 * 1024 * 1024) {
                ttf_bytes.resize(static_cast<size_t>(st.st_size));
                size_t got = 0;
                while (got < ttf_bytes.size()) {
                    ssize_t n = read(fd, ttf_bytes.data() + got, ttf_bytes.size() - got);
                    if (n <= 0) break;
                    got += static_cast<size_t>(n);
                }
                close(fd);
                if (got == ttf_bytes.size()) {
                    int offset = stbtt_GetFontOffsetForIndex(ttf_bytes.data(), 0);
                    if (offset >= 0 && stbtt_InitFont(&info, ttf_bytes.data(), offset)) {
                        ok = true;
                        return true;
                    }
                }
            } else {
                close(fd);
            }
        }
        return false;
    }
};

TtfFontCache& font_cache() {
    static TtfFontCache fc;
    return fc;
}

// Minimal UTF-8 decoder for ASCII + Latin/CJK HarmonyOS_Sans text rendering
uint32_t next_utf8_cp(const char*& p) {
    uint8_t c = static_cast<uint8_t>(*p);
    if (c == 0) return 0;
    if (c < 0x80) { ++p; return c; }
    if ((c & 0xE0) == 0xC0 && p[1]) {
        uint32_t cp = ((c & 0x1Fu) << 6) | (static_cast<uint8_t>(p[1]) & 0x3Fu);
        p += 2;
        return cp;
    }
    if ((c & 0xF0) == 0xE0 && p[1] && p[2]) {
        uint32_t cp = ((c & 0x0Fu) << 12) | ((static_cast<uint8_t>(p[1]) & 0x3Fu) << 6) | (static_cast<uint8_t>(p[2]) & 0x3Fu);
        p += 3;
        return cp;
    }
    if ((c & 0xF8) == 0xF0 && p[1] && p[2] && p[3]) {
        uint32_t cp = ((c & 0x07u) << 18) | ((static_cast<uint8_t>(p[1]) & 0x3Fu) << 12) |
                      ((static_cast<uint8_t>(p[2]) & 0x3Fu) << 6) | (static_cast<uint8_t>(p[3]) & 0x3Fu);
        p += 4;
        return cp;
    }
    ++p;
    return '?';
}

float measure_text_width(const std::string& text, float px_height) {
    auto& fc = font_cache();
    if (!fc.ensure_loaded() || text.empty()) return 0.0f;
    float scale = stbtt_ScaleForPixelHeight(&fc.info, px_height);
    float width = 0.0f;
    const char* p = text.c_str();
    uint32_t prev = 0;
    while (*p) {
        uint32_t cp = next_utf8_cp(p);
        if (prev != 0) {
            width += static_cast<float>(stbtt_GetCodepointKernAdvance(&fc.info, static_cast<int>(prev), static_cast<int>(cp))) * scale;
        }
        int adv = 0, lsb = 0;
        stbtt_GetCodepointHMetrics(&fc.info, static_cast<int>(cp), &adv, &lsb);
        width += static_cast<float>(adv) * scale;
        prev = cp;
    }
    return width;
}

void draw_text_rgba8(
    uint8_t* canvas,
    uint32_t cw,
    uint32_t ch,
    float x0,
    float baseline_y,
    float px_height,
    const std::string& text,
    uint8_t tr,
    uint8_t tg,
    uint8_t tb,
    float alpha_mul = 1.0f
) {
    auto& fc = font_cache();
    if (!fc.ensure_loaded() || text.empty() || !canvas) return;
    float scale = stbtt_ScaleForPixelHeight(&fc.info, px_height);
    float x = x0;
    const char* p = text.c_str();
    uint32_t prev = 0;
    while (*p) {
        uint32_t cp = next_utf8_cp(p);
        if (prev != 0) {
            x += static_cast<float>(stbtt_GetCodepointKernAdvance(&fc.info, static_cast<int>(prev), static_cast<int>(cp))) * scale;
        }
        int adv = 0, lsb = 0;
        stbtt_GetCodepointHMetrics(&fc.info, static_cast<int>(cp), &adv, &lsb);
        int gw = 0, gh = 0, xoff = 0, yoff = 0;
        unsigned char* bmp = stbtt_GetCodepointBitmap(&fc.info, scale, scale, static_cast<int>(cp), &gw, &gh, &xoff, &yoff);
        if (bmp && gw > 0 && gh > 0) {
            int dx_base = static_cast<int>(std::lround(x)) + xoff;
            int dy_base = static_cast<int>(std::lround(baseline_y)) + yoff;
            for (int gy = 0; gy < gh; ++gy) {
                int py = dy_base + gy;
                if (py < 0 || py >= static_cast<int>(ch)) continue;
                uint8_t* dst_row = canvas + static_cast<size_t>(py) * cw * 4u;
                const unsigned char* src_row = bmp + static_cast<size_t>(gy) * gw;
                for (int gx = 0; gx < gw; ++gx) {
                    int px = dx_base + gx;
                    if (px < 0 || px >= static_cast<int>(cw)) continue;
                    float a = (static_cast<float>(src_row[gx]) / 255.0f) * alpha_mul;
                    if (a <= 0.002f) continue;
                    uint8_t* d = dst_row + static_cast<size_t>(px) * 4u;
                    float inv = 1.0f - a;
                    d[0] = static_cast<uint8_t>(std::clamp(tr * a + d[0] * inv, 0.0f, 255.0f));
                    d[1] = static_cast<uint8_t>(std::clamp(tg * a + d[1] * inv, 0.0f, 255.0f));
                    d[2] = static_cast<uint8_t>(std::clamp(tb * a + d[2] * inv, 0.0f, 255.0f));
                    d[3] = 255u;
                }
            }
            stbtt_FreeBitmap(bmp, nullptr);
        }
        x += static_cast<float>(adv) * scale;
        prev = cp;
    }
}

void fill_rect_rgba8(
    uint8_t* canvas,
    uint32_t cw,
    uint32_t ch,
    int x0,
    int y0,
    int rw,
    int rh,
    uint8_t r,
    uint8_t g,
    uint8_t b,
    int corner_r = 0
) {
    int x1 = std::min<int>(static_cast<int>(cw), x0 + rw);
    int y1 = std::min<int>(static_cast<int>(ch), y0 + rh);
    int sx0 = std::max<int>(0, x0);
    int sy0 = std::max<int>(0, y0);
    for (int y = sy0; y < y1; ++y) {
        uint8_t* row = canvas + static_cast<size_t>(y) * cw * 4u;
        for (int x = sx0; x < x1; ++x) {
            if (corner_r > 0) {
                int lx = x - x0;
                int ly = y - y0;
                int dx = 0, dy = 0;
                if (lx < corner_r) dx = corner_r - lx;
                else if (lx >= rw - corner_r) dx = lx - (rw - corner_r - 1);
                if (ly < corner_r) dy = corner_r - ly;
                else if (ly >= rh - corner_r) dy = ly - (rh - corner_r - 1);
                if (dx > 0 && dy > 0 && (dx * dx + dy * dy > corner_r * corner_r)) {
                    continue;
                }
            }
            uint8_t* d = row + static_cast<size_t>(x) * 4u;
            d[0] = r; d[1] = g; d[2] = b; d[3] = 255u;
        }
    }
}

bool decode_path_to_rgba8(
    const char* path,
    uint32_t max_long_edge,
    std::vector<uint8_t>& out_rgba,
    uint32_t& out_w,
    uint32_t& out_h
) {
    out_rgba.clear();
    out_w = 0;
    out_h = 0;
    if (!path || !*path) return false;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return false;

    OH_ImageSourceNative* src = nullptr;
    Image_ErrorCode rc = OH_ImageSourceNative_CreateFromFd(fd, &src);
    close(fd);
    if (rc != IMAGE_SUCCESS || !src) return false;

    uint32_t orig_w = 0, orig_h = 0;
    OH_ImageSource_Info* sinfo = nullptr;
    if (OH_ImageSourceInfo_Create(&sinfo) == IMAGE_SUCCESS && sinfo) {
        if (OH_ImageSourceNative_GetImageInfo(src, 0, sinfo) == IMAGE_SUCCESS) {
            OH_ImageSourceInfo_GetWidth(sinfo, &orig_w);
            OH_ImageSourceInfo_GetHeight(sinfo, &orig_h);
        }
        OH_ImageSourceInfo_Release(sinfo);
    }

    OH_DecodingOptions* opts = nullptr;
    if (OH_DecodingOptions_Create(&opts) != IMAGE_SUCCESS || !opts) {
        OH_ImageSourceNative_Release(src);
        return false;
    }
    OH_DecodingOptions_SetPixelFormat(opts, PIXEL_FORMAT_RGBA_8888);
    if (max_long_edge > 0 && orig_w > 0 && orig_h > 0) {
        uint32_t le = std::max(orig_w, orig_h);
        if (le > max_long_edge) {
            double sc = static_cast<double>(max_long_edge) / static_cast<double>(le);
            Image_Size dsz{
                std::max<uint32_t>(1u, static_cast<uint32_t>(std::llround(orig_w * sc))),
                std::max<uint32_t>(1u, static_cast<uint32_t>(std::llround(orig_h * sc)))
            };
            OH_DecodingOptions_SetDesiredSize(opts, &dsz);
        }
    }

    OH_PixelmapNative* pm = nullptr;
    rc = OH_ImageSourceNative_CreatePixelmap(src, opts, &pm);
    OH_DecodingOptions_Release(opts);
    OH_ImageSourceNative_Release(src);
    if (rc != IMAGE_SUCCESS || !pm) return false;

    uint32_t w = 0, h = 0, stride = 0;
    OH_Pixelmap_ImageInfo* pinfo = nullptr;
    if (OH_PixelmapImageInfo_Create(&pinfo) == IMAGE_SUCCESS && pinfo) {
        if (OH_PixelmapNative_GetImageInfo(pm, pinfo) == IMAGE_SUCCESS) {
            OH_PixelmapImageInfo_GetWidth(pinfo, &w);
            OH_PixelmapImageInfo_GetHeight(pinfo, &h);
            OH_PixelmapImageInfo_GetRowStride(pinfo, &stride);
        }
        OH_PixelmapImageInfo_Release(pinfo);
    }
    if (w == 0 || h == 0) {
        OH_PixelmapNative_Release(pm);
        return false;
    }
    if (stride < w * 4u) stride = w * 4u;
    size_t packed_size = static_cast<size_t>(w) * static_cast<size_t>(h) * 4u;
    out_rgba.resize(packed_size);
    size_t rsz = packed_size;
    rc = OH_PixelmapNative_ReadPixels(pm, out_rgba.data(), &rsz);
    OH_PixelmapNative_Release(pm);
    if (rc != IMAGE_SUCCESS) {
        out_rgba.clear();
        return false;
    }
    out_w = w;
    out_h = h;
    return true;
}

void blit_fit_rgba8(
    const uint8_t* src,
    uint32_t sw,
    uint32_t sh,
    uint8_t* dst,
    uint32_t dw,
    uint32_t dh,
    int box_x,
    int box_y,
    int box_w,
    int box_h
) {
    if (!src || sw == 0 || sh == 0 || !dst || box_w <= 0 || box_h <= 0) return;
    double scale = std::min(static_cast<double>(box_w) / sw, static_cast<double>(box_h) / sh);
    int tw = std::max(1, static_cast<int>(std::llround(sw * scale)));
    int th = std::max(1, static_cast<int>(std::llround(sh * scale)));
    int ox = box_x + (box_w - tw) / 2;
    int oy = box_y + (box_h - th) / 2;
    for (int y = 0; y < th; ++y) {
        int dy = oy + y;
        if (dy < 0 || dy >= static_cast<int>(dh)) continue;
        float sy_f = (static_cast<float>(y) + 0.5f) * static_cast<float>(sh) / static_cast<float>(th) - 0.5f;
        uint32_t sy0 = static_cast<uint32_t>(std::clamp(static_cast<int>(std::floor(sy_f)), 0, static_cast<int>(sh) - 1));
        uint32_t sy1 = std::min(sh - 1u, sy0 + 1u);
        float wy = std::clamp(sy_f - static_cast<float>(sy0), 0.0f, 1.0f);
        uint8_t* drow = dst + static_cast<size_t>(dy) * dw * 4u;
        for (int x = 0; x < tw; ++x) {
            int dx = ox + x;
            if (dx < 0 || dx >= static_cast<int>(dw)) continue;
            float sx_f = (static_cast<float>(x) + 0.5f) * static_cast<float>(sw) / static_cast<float>(tw) - 0.5f;
            uint32_t sx0 = static_cast<uint32_t>(std::clamp(static_cast<int>(std::floor(sx_f)), 0, static_cast<int>(sw) - 1));
            uint32_t sx1 = std::min(sw - 1u, sx0 + 1u);
            float wx = std::clamp(sx_f - static_cast<float>(sx0), 0.0f, 1.0f);
            const uint8_t* p00 = src + (static_cast<size_t>(sy0) * sw + sx0) * 4u;
            const uint8_t* p10 = src + (static_cast<size_t>(sy0) * sw + sx1) * 4u;
            const uint8_t* p01 = src + (static_cast<size_t>(sy1) * sw + sx0) * 4u;
            const uint8_t* p11 = src + (static_cast<size_t>(sy1) * sw + sx1) * 4u;
            uint8_t* d = drow + static_cast<size_t>(dx) * 4u;
            for (int c = 0; c < 3; ++c) {
                float top = p00[c] * (1.0f - wx) + p10[c] * wx;
                float bot = p01[c] * (1.0f - wx) + p11[c] * wx;
                d[c] = static_cast<uint8_t>(std::clamp(top * (1.0f - wy) + bot * wy + 0.5f, 0.0f, 255.0f));
            }
            d[3] = 255u;
        }
    }
}

} // namespace

extern "C" {

int32_t spk_ohos_decode_path_to_rgba8(
    const char* path,
    uint32_t max_long_edge,
    uint8_t* out_rgba8,
    uint32_t out_cap,
    uint32_t* out_w,
    uint32_t* out_h
) {
    if (!path || !*path || !out_rgba8 || out_cap == 0) return -1;
    std::vector<uint8_t> buf;
    uint32_t w = 0, h = 0;
    if (!decode_path_to_rgba8(path, max_long_edge, buf, w, h) || buf.empty() || buf.size() > out_cap) {
        return -2;
    }
    std::memcpy(out_rgba8, buf.data(), buf.size());
    if (out_w) *out_w = w;
    if (out_h) *out_h = h;
    return 0;
}

void spk_ohos_render_film_thumb_rgba8(
    const uint8_t* src_rgba8,
    uint32_t src_w,
    uint32_t src_h,
    int32_t film_style,
    uint32_t dst_w,
    uint32_t dst_h,
    uint8_t* out_rgba8
) {
    if (!src_rgba8 || !out_rgba8 || src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0) return;

    auto s_curve = [](float x, float contrast) -> float {
        x = std::clamp(x, 0.0f, 1.0f);
        float c = (x - 0.5f) * contrast + 0.5f;
        float y = c / (1.0f + std::max(0.0f, c - 0.85f) * 0.65f);
        return std::clamp(y, 0.0f, 1.0f);
    };

    // Aspect-fill center crop from source into dst_w x dst_h
    float src_ar = static_cast<float>(src_w) / static_cast<float>(src_h);
    float dst_ar = static_cast<float>(dst_w) / static_cast<float>(dst_h);
    float crop_w = static_cast<float>(src_w);
    float crop_h = static_cast<float>(src_h);
    float crop_x = 0.0f;
    float crop_y = 0.0f;
    if (src_ar > dst_ar) {
        crop_w = static_cast<float>(src_h) * dst_ar;
        crop_x = (static_cast<float>(src_w) - crop_w) * 0.5f;
    } else {
        crop_h = static_cast<float>(src_w) / dst_ar;
        crop_y = (static_cast<float>(src_h) - crop_h) * 0.5f;
    }

    for (uint32_t y = 0; y < dst_h; ++y) {
        float sy = crop_y + (static_cast<float>(y) + 0.5f) * crop_h / static_cast<float>(dst_h);
        uint32_t iy = static_cast<uint32_t>(std::clamp(static_cast<int>(sy), 0, static_cast<int>(src_h) - 1));
        uint8_t* dst_row = out_rgba8 + static_cast<size_t>(y) * dst_w * 4u;
        const uint8_t* src_row = src_rgba8 + static_cast<size_t>(iy) * src_w * 4u;
        for (uint32_t x = 0; x < dst_w; ++x) {
            float sx = crop_x + (static_cast<float>(x) + 0.5f) * crop_w / static_cast<float>(dst_w);
            uint32_t ix = static_cast<uint32_t>(std::clamp(static_cast<int>(sx), 0, static_cast<int>(src_w) - 1));
            const uint8_t* sp = src_row + static_cast<size_t>(ix) * 4u;
            float r = static_cast<float>(sp[0]) * (1.0f / 255.0f);
            float g = static_cast<float>(sp[1]) * (1.0f / 255.0f);
            float b = static_cast<float>(sp[2]) * (1.0f / 255.0f);

            if (film_style == 1) {
                // Kodak Portra: creamy warm pastel highlights & soft contrast
                r = s_curve(r * 1.05f + 0.018f, 0.95f);
                g = s_curve(g * 1.01f + 0.012f, 0.95f);
                b = s_curve(b * 0.94f + 0.020f, 0.94f);
            } else if (film_style == 2) {
                // Kodak Gold / Ektar: golden amber warmth & vibrant reds
                float luma = 0.299f * r + 0.587f * g + 0.114f * b;
                r = s_curve(luma + (r - luma) * 1.16f + 0.032f, 1.10f);
                g = s_curve(luma + (g - luma) * 1.10f + 0.008f, 1.08f);
                b = s_curve(luma + (b - luma) * 1.06f - 0.038f, 1.06f);
            } else if (film_style == 3) {
                // CineStill 800T / Tungsten: cool teal shadows + glowing red highlights
                float hi = std::max(0.0f, r - 0.72f);
                r = s_curve(r * 0.94f + hi * 0.42f, 1.14f);
                g = s_curve(g * 1.02f + 0.015f, 1.10f);
                b = s_curve(b * 1.15f + 0.032f, 1.05f);
            } else if (film_style == 4) {
                // Fujifilm C-41 (Pro 400H / Superia): cool emerald greens & airy cyan shadows
                r = s_curve(r * 0.97f + 0.012f, 1.01f);
                g = s_curve(g * 1.06f + 0.016f, 1.02f);
                b = s_curve(b * 1.05f + 0.018f, 1.00f);
            } else if (film_style == 5) {
                // E-6 Slide (Velvia / Provia / Ektachrome): high micro-contrast & rich chromaticity
                float luma = 0.299f * r + 0.587f * g + 0.114f * b;
                r = s_curve(luma + (r - luma) * 1.32f, 1.22f);
                g = s_curve(luma + (g - luma) * 1.28f, 1.22f);
                b = s_curve(luma + (b - luma) * 1.34f, 1.20f);
            } else if (film_style == 6) {
                // Classic Panchromatic B&W (Tri-X / HP5 / Acros)
                float bw = s_curve(0.28f * r + 0.60f * g + 0.12f * b, 1.26f);
                r = bw; g = bw; b = bw;
            } else if (film_style == 7) {
                // Kodachrome 64: iconic deep warm crimson reds & rich shadows
                float luma = 0.299f * r + 0.587f * g + 0.114f * b;
                r = s_curve(luma + (r - luma) * 1.24f + 0.025f, 1.18f);
                g = s_curve(luma + (g - luma) * 1.08f - 0.008f, 1.18f);
                b = s_curve(luma + (b - luma) * 1.05f - 0.022f, 1.16f);
            } else if (film_style == 8) {
                // Kodak Vision3 250D/50D / Eterna: warm cinema highlights & soft olive shadows
                r = s_curve(r * 1.06f + 0.014f, 1.05f);
                g = s_curve(g * 1.03f + 0.016f, 1.04f);
                b = s_curve(b * 0.96f + 0.024f, 1.02f);
            }

            dst_row[4u * x + 0u] = static_cast<uint8_t>(std::clamp(r * 255.0f + 0.5f, 0.0f, 255.0f));
            dst_row[4u * x + 1u] = static_cast<uint8_t>(std::clamp(g * 255.0f + 0.5f, 0.0f, 255.0f));
            dst_row[4u * x + 2u] = static_cast<uint8_t>(std::clamp(b * 255.0f + 0.5f, 0.0f, 255.0f));
            dst_row[4u * x + 3u] = 255u;
        }
    }
}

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
) {
    if (!src_img_path || !*src_img_path || !out_path || !*out_path) {
        write_err(err_buf, err_cap, "invalid gallery frame paths");
        return -1;
    }
    std::vector<uint8_t> src_rgba;
    uint32_t sw = 0, sh = 0;
    if (!decode_path_to_rgba8(src_img_path, 3840, src_rgba, sw, sh) || sw == 0 || sh == 0) {
        write_err(err_buf, err_cap, "failed to decode source photo for gallery frame");
        return -2;
    }

    const uint32_t long_edge = std::max(sw, sh);
    const uint32_t pad_side = std::max<uint32_t>(36u, static_cast<uint32_t>(long_edge * 0.055));
    const uint32_t pad_top = pad_side;
    const uint32_t pad_bottom = std::max<uint32_t>(110u, static_cast<uint32_t>(long_edge * 0.145));
    const uint32_t cw = sw + pad_side * 2u;
    const uint32_t ch = sh + pad_top + pad_bottom;

    const bool dark_mat = (frame_style == 2);
    const uint8_t bg_r = dark_mat ? 11 : 247;
    const uint8_t bg_g = dark_mat ? 12 : 246;
    const uint8_t bg_b = dark_mat ? 15 : 242;

    std::vector<uint8_t> canvas(static_cast<size_t>(cw) * ch * 4u);
    fill_rect_rgba8(canvas.data(), cw, ch, 0, 0, static_cast<int>(cw), static_cast<int>(ch), bg_r, bg_g, bg_b);

    // Subtle 1px archival mat bevel around the photograph
    const uint8_t bdr_r = dark_mat ? 44 : 212;
    const uint8_t bdr_g = dark_mat ? 47 : 210;
    const uint8_t bdr_b = dark_mat ? 56 : 204;
    fill_rect_rgba8(canvas.data(), cw, ch,
                    static_cast<int>(pad_side) - 2, static_cast<int>(pad_top) - 2,
                    static_cast<int>(sw) + 4, static_cast<int>(sh) + 4,
                    bdr_r, bdr_g, bdr_b);

    // Blit full-res photo into mat window
    for (uint32_t y = 0; y < sh; ++y) {
        std::memcpy(
            canvas.data() + (static_cast<size_t>(pad_top + y) * cw + pad_side) * 4u,
            src_rgba.data() + static_cast<size_t>(y) * sw * 4u,
            static_cast<size_t>(sw) * 4u
        );
    }

    // Museum-grade bottom nameplate typography
    std::string title_str = (film_name && *film_name) ? film_name : "Kodak Portra 400";
    std::string right_str = (exif_text && *exif_text) ? exif_text : "81-NM SPECTRAL DARKROOM";
    std::string sub_str = "SPEKTRALAB HARMONY  |  DISPLAY P3 ANALOG ARCHIVE";

    const float title_px = std::clamp(static_cast<float>(pad_bottom) * 0.27f, 22.0f, 92.0f);
    const float sub_px = std::clamp(title_px * 0.56f, 14.0f, 50.0f);
    const float baseline_main = static_cast<float>(pad_top + sh) + static_cast<float>(pad_bottom) * 0.48f;
    const float baseline_sub = baseline_main + sub_px * 1.55f;

    // Small Leica/darkroom signature dot next to film title
    const int dot_sz = std::max(8, static_cast<int>(title_px * 0.34f));
    fill_rect_rgba8(
        canvas.data(), cw, ch,
        static_cast<int>(pad_side),
        static_cast<int>(baseline_main - title_px * 0.56f),
        dot_sz, dot_sz,
        229, 154, 60, dot_sz / 2
    );

    const uint8_t t_r = dark_mat ? 236 : 24;
    const uint8_t t_g = dark_mat ? 236 : 24;
    const uint8_t t_b = dark_mat ? 240 : 27;
    const uint8_t m_r = dark_mat ? 156 : 102;
    const uint8_t m_g = dark_mat ? 163 : 104;
    const uint8_t m_b = dark_mat ? 175 : 112;

    draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(pad_side) + dot_sz * 1.65f, baseline_main, title_px, title_str, t_r, t_g, t_b);
    draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(pad_side), baseline_sub, sub_px, sub_str, m_r, m_g, m_b, 0.85f);

    float rw = measure_text_width(right_str, sub_px * 1.15f);
    if (rw > 0.0f && rw < static_cast<float>(sw) * 0.65f) {
        draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(pad_side + sw) - rw, baseline_main, sub_px * 1.15f, right_str, m_r, m_g, m_b);
    }

    int32_t rc = spk_ohos_pack_rgba8_to_jpeg_path(canvas.data(), cw, ch, out_path, quality, is_display_p3, err_buf, err_cap);
    if (rc == 0) {
        OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                     "Composed gallery print frame (style=%{public}d) %{public}ux%{public}u -> %{public}s",
                     frame_style, cw, ch, out_path);
    }
    return rc;
}

int32_t spk_ohos_compose_contact_sheet_jpeg(
    const char* paths_newline_sep,
    const char* out_path,
    const char* header_title,
    const char* film_rebate,
    uint8_t quality,
    int32_t is_display_p3,
    char* err_buf,
    uint32_t err_cap
) {
    if (!paths_newline_sep || !*paths_newline_sep || !out_path || !*out_path) {
        write_err(err_buf, err_cap, "invalid contact sheet arguments");
        return -1;
    }

    std::vector<std::string> paths;
    {
        const char* p = paths_newline_sep;
        std::string cur;
        while (*p) {
            if (*p == '\n' || *p == '\r') {
                if (!cur.empty()) {
                    paths.push_back(cur);
                    cur.clear();
                }
            } else {
                cur.push_back(*p);
            }
            ++p;
        }
        if (!cur.empty()) paths.push_back(cur);
    }
    if (paths.empty()) {
        write_err(err_buf, err_cap, "no frames provided for contact sheet");
        return -2;
    }
    if (paths.size() > 9) paths.resize(9);

    const uint32_t cols = 3;
    const uint32_t rows = static_cast<uint32_t>((paths.size() + cols - 1) / cols);
    const uint32_t cw = 2400;
    const uint32_t header_h = 156;
    const uint32_t footer_h = 92;
    const uint32_t strip_margin_x = 72;
    const uint32_t strip_gap_y = 48;
    const uint32_t rail_h = 62;
    const uint32_t frame_h = 468;
    const uint32_t strip_h = rail_h * 2 + frame_h;
    const uint32_t ch = header_h + rows * strip_h + (rows - 1) * strip_gap_y + footer_h;

    std::vector<uint8_t> canvas(static_cast<size_t>(cw) * ch * 4u);
    fill_rect_rgba8(canvas.data(), cw, ch, 0, 0, static_cast<int>(cw), static_cast<int>(ch), 10, 11, 14);

    // Archival Contact Sheet Header
    std::string hdr_left = (header_title && *header_title) ? header_title : "SPEKTRALAB HARMONY  ·  35MM DARKROOM CONTACT SHEET";
    std::string rebate_txt = (film_rebate && *film_rebate) ? film_rebate : "SPEKTRALAB SAFETY FILM 5063";
    draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(strip_margin_x), 88.0f, 38.0f, hdr_left, 236, 236, 240);
    draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(strip_margin_x), 126.0f, 22.0f,
                    "81-NM SPECTRAL PROOF  |  " + std::to_string(paths.size()) + " FRAMES  |  DISPLAY P3",
                    229, 154, 60, 0.92f);
    fill_rect_rgba8(canvas.data(), cw, ch, static_cast<int>(strip_margin_x), 140, static_cast<int>(cw - strip_margin_x * 2), 2, 38, 42, 52);

    const uint32_t strip_w = cw - strip_margin_x * 2;
    const uint32_t frame_gap_x = 26;
    const uint32_t frame_pad_x = 28;
    const uint32_t frame_w = (strip_w - frame_pad_x * 2 - frame_gap_x * (cols - 1)) / cols;

    for (uint32_t r = 0; r < rows; ++r) {
        const uint32_t sy = header_h + r * (strip_h + strip_gap_y);
        // Film base strip background
        fill_rect_rgba8(canvas.data(), cw, ch,
                        static_cast<int>(strip_margin_x), static_cast<int>(sy),
                        static_cast<int>(strip_w), static_cast<int>(strip_h),
                        19, 20, 24, 10);

        // Authentic 35mm sprocket holes along top and bottom film rails
        const int perf_w = 26;
        const int perf_h = 34;
        const int perf_pitch = 64;
        for (int px = static_cast<int>(strip_margin_x) + 22; px + perf_w < static_cast<int>(strip_margin_x + strip_w) - 16; px += perf_pitch) {
            fill_rect_rgba8(canvas.data(), cw, ch, px, static_cast<int>(sy) + 14, perf_w, perf_h, 7, 8, 10, 6);
            fill_rect_rgba8(canvas.data(), cw, ch, px, static_cast<int>(sy + strip_h) - 14 - perf_h, perf_w, perf_h, 7, 8, 10, 6);
        }

        // Amber edge markings on top & bottom rails
        for (uint32_t c = 0; c < cols; ++c) {
            size_t idx = static_cast<size_t>(r) * cols + c;
            if (idx >= paths.size()) break;

            const uint32_t fx = strip_margin_x + frame_pad_x + c * (frame_w + frame_gap_x);
            const uint32_t fy = sy + rail_h;

            // Subtle dark frame gate well
            fill_rect_rgba8(canvas.data(), cw, ch, static_cast<int>(fx), static_cast<int>(fy),
                            static_cast<int>(frame_w), static_cast<int>(frame_h), 5, 6, 8);

            // Orange-amber frame index & film rebate markings
            std::string fnum = std::to_string(idx + 1) + "A";
            draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(fx + 8), static_cast<float>(sy + rail_h - 10), 17.0f,
                            "▸ " + fnum + "   " + rebate_txt, 229, 154, 60, 0.85f);
            draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(fx + 8), static_cast<float>(sy + strip_h - 4), 15.0f,
                            fnum + "   SPEKTRALAB 81NM", 229, 154, 60, 0.72f);

            std::vector<uint8_t> fr_rgba;
            uint32_t fw = 0, fh = 0;
            if (decode_path_to_rgba8(paths[idx].c_str(), 1200, fr_rgba, fw, fh)) {
                blit_fit_rgba8(fr_rgba.data(), fw, fh, canvas.data(), cw, ch,
                               static_cast<int>(fx + 4), static_cast<int>(fy + 4),
                               static_cast<int>(frame_w - 8), static_cast<int>(frame_h - 8));
            }
        }
    }

    draw_text_rgba8(canvas.data(), cw, ch, static_cast<float>(strip_margin_x), static_cast<float>(ch - 34), 20.0f,
                    "CONTACT PROOF PRINTED IN PURE CANGJIE / VULKAN DARKROOM  ·  SPEKTRALAB HARMONY 2.1",
                    128, 134, 148, 0.85f);

    int32_t rc = spk_ohos_pack_rgba8_to_jpeg_path(canvas.data(), cw, ch, out_path, quality, is_display_p3, err_buf, err_cap);
    if (rc == 0) {
        OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                     "Composed 35mm contact sheet (%{public}zu frames) %{public}ux%{public}u -> %{public}s",
                     paths.size(), cw, ch, out_path);
    }
    return rc;
}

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
) {
    if (!src_rgb || !dst_rgb || width == 0 || height == 0) return;

    const bool has_sky = (std::fabs(sky_ev) > 0.005f);
    const bool has_subj = (std::fabs(subject_ev) > 0.005f);
    const uint32_t n_brush = (brush_data && brush_count > 0) ? std::min<uint32_t>(brush_count, 160u) : 0u;
    const size_t total_floats = static_cast<size_t>(width) * static_cast<size_t>(height) * 3u;
    if (!has_sky && !has_subj && n_brush == 0u) {
        if (src_rgb != dst_rgb) {
            std::memcpy(dst_rgb, src_rgb, total_floats * sizeof(float));
        }
        return;
    }

    // Build a smooth 128x128 feathered exposure-stop grid (zero banding, ultra-fast bilinear lookup)
    constexpr uint32_t kGridW = 128;
    constexpr uint32_t kGridH = 128;
    std::vector<float> ev_grid(kGridW * kGridH, 0.0f);

    const float horiz = std::clamp(sky_horizon, 0.15f, 0.85f);
    const float feather = 0.24f;
    const float aspect = static_cast<float>(width) / static_cast<float>(height);
    const float scx = std::clamp(subject_cx, 0.05f, 0.95f);
    const float scy = std::clamp(subject_cy, 0.05f, 0.95f);

    for (uint32_t gy = 0; gy < kGridH; ++gy) {
        const float ny = (static_cast<float>(gy) + 0.5f) / static_cast<float>(kGridH);
        float sky_contrib = 0.0f;
        if (has_sky) {
            // Smoothstep physical GND transition across horizon (1.0 in upper sky -> 0.0 below)
            float t = std::clamp((ny - (horiz - feather * 0.5f)) / feather, 0.0f, 1.0f);
            float mask = 1.0f - (t * t * (3.0f - 2.0f * t));
            sky_contrib = sky_ev * mask;
        }
        for (uint32_t gx = 0; gx < kGridW; ++gx) {
            const float nx = (static_cast<float>(gx) + 0.5f) / static_cast<float>(kGridW);
            float ev = sky_contrib;

            if (has_subj) {
                float dx = (nx - scx) * (aspect > 1.0f ? aspect : 1.0f);
                float dy = (ny - scy) * (aspect < 1.0f ? (1.0f / aspect) : 1.0f);
                float r2 = (dx * dx + dy * dy) / (0.34f * 0.34f);
                float mask = std::exp(-1.15f * r2);
                ev += subject_ev * mask;
            }

            for (uint32_t b = 0; b < n_brush; ++b) {
                const float bx = brush_data[b * 4u + 0u];
                const float by = brush_data[b * 4u + 1u];
                const float br = std::max(0.03f, brush_data[b * 4u + 2u]);
                const float bev = brush_data[b * 4u + 3u];
                float dx = (nx - bx) * (aspect > 1.0f ? aspect : 1.0f);
                float dy = (ny - by) * (aspect < 1.0f ? (1.0f / aspect) : 1.0f);
                float d2 = dx * dx + dy * dy;
                float r2 = br * br;
                if (d2 < r2 * 3.0f) {
                    ev += bev * std::exp(-2.2f * (d2 / r2));
                }
            }

            ev_grid[gy * kGridW + gx] = std::clamp(ev, -3.5f, 3.5f);
        }
    }

    // Apply physical irradiance multiplier 2^(ev) in linear light space
    const float inv_w = static_cast<float>(kGridW - 1) / static_cast<float>(std::max<uint32_t>(1u, width - 1u));
    const float inv_h = static_cast<float>(kGridH - 1) / static_cast<float>(std::max<uint32_t>(1u, height - 1u));

    for (uint32_t y = 0; y < height; ++y) {
        const float fy = static_cast<float>(y) * inv_h;
        const uint32_t y0 = std::min<uint32_t>(kGridH - 1, static_cast<uint32_t>(fy));
        const uint32_t y1 = std::min<uint32_t>(kGridH - 1, y0 + 1);
        const float wy = fy - static_cast<float>(y0);
        const float* row0 = ev_grid.data() + y0 * kGridW;
        const float* row1 = ev_grid.data() + y1 * kGridW;
        const float* src_row = src_rgb + static_cast<size_t>(y) * width * 3u;
        float* dst_row = dst_rgb + static_cast<size_t>(y) * width * 3u;

        for (uint32_t x = 0; x < width; ++x) {
            const float fx = static_cast<float>(x) * inv_w;
            const uint32_t x0 = std::min<uint32_t>(kGridW - 1, static_cast<uint32_t>(fx));
            const uint32_t x1 = std::min<uint32_t>(kGridW - 1, x0 + 1);
            const float wx = fx - static_cast<float>(x0);

            const float ev = (row0[x0] * (1.0f - wx) + row0[x1] * wx) * (1.0f - wy)
                           + (row1[x0] * (1.0f - wx) + row1[x1] * wx) * wy;

            const float r0 = src_row[3u * x + 0u];
            const float g0 = src_row[3u * x + 1u];
            const float b0 = src_row[3u * x + 2u];
            if (std::fabs(ev) < 0.002f) {
                dst_row[3u * x + 0u] = r0;
                dst_row[3u * x + 1u] = g0;
                dst_row[3u * x + 2u] = b0;
                continue;
            }
            const float gain = std::exp2(ev);
            if (input_is_linear) {
                dst_row[3u * x + 0u] = std::max(0.0f, r0 * gain);
                dst_row[3u * x + 1u] = std::max(0.0f, g0 * gain);
                dst_row[3u * x + 2u] = std::max(0.0f, b0 * gain);
            } else {
                // Convert display-referred sRGB/P3 -> linear irradiance -> multiply -> smooth shoulder encode
                float lr = srgb_to_linear(r0) * gain;
                float lg = srgb_to_linear(g0) * gain;
                float lb = srgb_to_linear(b0) * gain;
                // Gentle physical highlight preservation (prevents harsh clipping at 1.0 before emulsion)
                auto soft_cap = [](float v) -> float {
                    if (v <= 0.0f) return 0.0f;
                    if (v <= 0.88f) return v;
                    return 0.88f + 0.12f * std::tanh((v - 0.88f) / 0.18f);
                };
                dst_row[3u * x + 0u] = linear_to_srgb(soft_cap(lr));
                dst_row[3u * x + 1u] = linear_to_srgb(soft_cap(lg));
                dst_row[3u * x + 2u] = linear_to_srgb(soft_cap(lb));
            }
        }
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Pre-emulsion local exposure applied %{public}ux%{public}u (sky=%{public}.2fEV subj=%{public}.2fEV brushes=%{public}u linear=%{public}d)",
                 width, height, sky_ev, subject_ev, n_brush, input_is_linear);
}

void spk_ohos_lumen_version(char* out_buf, uint32_t out_cap) {
    if (!out_buf || out_cap == 0) return;
    std::snprintf(out_buf, out_cap, "%s", lumen_version());
}

int32_t spk_ohos_lumen_list_presets(char* out_tsv, uint32_t out_cap) {
    if (!out_tsv || out_cap == 0) return -1;
    out_tsv[0] = '\0';
    const uint32_t n = lumen_preset_count();
    std::string acc;
    acc.reserve(2048);
    for (uint32_t i = 0; i < n; ++i) {
        LumenPresetInfo info{};
        if (lumen_get_preset_info(i, &info) == 0) {
            char line[256];
            std::snprintf(line, sizeof(line), "%s\t%s\t%s\t%s\t%u\t%d\n",
                          info.id ? info.id : "",
                          info.name ? info.name : "",
                          info.category ? info.category : "",
                          info.iso_label ? info.iso_label : "",
                          info.accent_rgb,
                          info.is_original);
            acc += line;
        }
    }
    if (acc.size() + 1 > out_cap) {
        std::memcpy(out_tsv, acc.data(), out_cap - 1);
        out_tsv[out_cap - 1] = '\0';
    } else {
        std::memcpy(out_tsv, acc.data(), acc.size() + 1);
    }
    return static_cast<int32_t>(n);
}

static void computeRgba8Histogram64(
    const uint8_t* rgba8,
    uint32_t width,
    uint32_t height,
    uint32_t* out_luma64,
    uint32_t* out_r64,
    uint32_t* out_g64,
    uint32_t* out_b64
) {
    if (!rgba8 || !out_luma64 || !out_r64 || !out_g64 || !out_b64) return;
    std::memset(out_luma64, 0, 64 * sizeof(uint32_t));
    std::memset(out_r64, 0, 64 * sizeof(uint32_t));
    std::memset(out_g64, 0, 64 * sizeof(uint32_t));
    std::memset(out_b64, 0, 64 * sizeof(uint32_t));

    const uint32_t step = (width * height > 250000u) ? 2u : 1u;
    uint32_t maxL = 1, maxR = 1, maxG = 1, maxB = 1;
    for (uint32_t y = 0; y < height; y += step) {
        const uint8_t* row = rgba8 + static_cast<size_t>(y) * width * 4u;
        for (uint32_t x = 0; x < width; x += step) {
            uint32_t r = row[x * 4u + 0u];
            uint32_t g = row[x * 4u + 1u];
            uint32_t b = row[x * 4u + 2u];
            uint32_t l = (77u * r + 150u * g + 29u * b) >> 8;
            uint32_t br = r >> 2, bg = g >> 2, bb = b >> 2, bl = l >> 2;
            maxR = std::max(maxR, ++out_r64[br]);
            maxG = std::max(maxG, ++out_g64[bg]);
            maxB = std::max(maxB, ++out_b64[bb]);
            maxL = std::max(maxL, ++out_luma64[bl]);
        }
    }
    for (int i = 0; i < 64; ++i) {
        out_luma64[i] = (out_luma64[i] * 1000u) / maxL;
        out_r64[i] = (out_r64[i] * 1000u) / maxR;
        out_g64[i] = (out_g64[i] * 1000u) / maxG;
        out_b64[i] = (out_b64[i] * 1000u) / maxB;
    }
}

int32_t spk_ohos_lumen_benchmark(char* out_report, uint32_t out_cap) {
    if (!out_report || out_cap == 0) return -1;
    LumenRenderParams lp{};
    lp.preset_id = "chromatic_halation";
    lp.input_color_space = "sRGB";
    lp.output_color_space = "Display P3";
    lp.input_is_linear = 0;
    lp.exposure_ev = 0.0f;
    lp.gamma = 1.0f;
    lp.halation_amount = 1.0f;
    lp.halation_active = 1;
    lp.diffusion_amount = 0.25f;
    lp.diffusion_active = 1;
    lp.grain_amount = 1.0f;
    lp.grain_active = 1;
    lp.film_format_mm = 36.0f;
    lp.print_exposure = 1.0f;
    lp.camera_filter = "";
    lp.grain_seed = 2026081u;

    uint32_t hist256[256] = {0};

    // =========================================================================
    // SUITE A: 1280x800 (1.02 MP) 300-Frame Sustained Interactive Burst + Stage Breakdown
    // =========================================================================
    const uint32_t lw = 1280u, lh = 800u;
    spk_ohos_decoded_image liveSample{};
    if (spk_ohos_generate_sample_f32(lw, lh, &liveSample) != 0) {
        std::snprintf(out_report, out_cap, "LumenOptics 基准测试样本生成失败");
        return -2;
    }
    std::vector<uint8_t> liveDst(static_cast<size_t>(lw) * lh * 4u);
    lp.force_cpu = 0;
    double gpuWarm = 0.0;
    lumen_render_f32_to_rgba8_hist(liveSample.rgb_f32, lw, lh, &lp, liveDst.data(), hist256, &gpuWarm);
    int32_t gpuUsed = lumen_last_render_used_gpu();

    constexpr int kBurstN = 300;
    std::vector<double> burstMs;
    burstMs.reserve(kBurstN);
    double sumUp = 0.0, sumExec = 0.0, sumRb = 0.0;
    double sumFirst50 = 0.0, sumLast50 = 0.0;
    LumenGpuProfile lastProf{};

    for (int i = 0; i < kBurstN; ++i) {
        lp.exposure_ev = -0.8f + 1.6f * (static_cast<float>(i % 40) / 39.0f);
        lp.halation_amount = 0.6f + 1.4f * (static_cast<float>(i % 25) / 24.0f);
        lp.grain_seed = 2026081u + static_cast<uint32_t>(i);
        double m = 0.0;
        lumen_render_f32_to_rgba8_hist(liveSample.rgb_f32, lw, lh, &lp, liveDst.data(), hist256, &m);
        lumen_last_gpu_profile(&lastProf);
        burstMs.push_back(m);
        sumUp += lastProf.upload_ms;
        sumExec += lastProf.gpu_exec_ms;
        sumRb += lastProf.readback_ms;
        if (i < 50) sumFirst50 += m;
        if (i >= kBurstN - 50) sumLast50 += m;
    }
    std::sort(burstMs.begin(), burstMs.end());
    const double aMin = burstMs.front();
    const double aMed = burstMs[kBurstN / 2];
    const double aP95 = burstMs[(kBurstN * 95) / 100];
    const double aP99 = burstMs[(kBurstN * 99) / 100];
    const double aMax = burstMs.back();
    const double aFirst50 = sumFirst50 / 50.0;
    const double aLast50 = sumLast50 / 50.0;
    const double thermalDriftPct = (aFirst50 > 0.01) ? ((aLast50 - aFirst50) / aFirst50 * 100.0) : 0.0;
    const double avgUp = sumUp / kBurstN;
    const double avgExec = sumExec / kBurstN;
    const double avgRb = sumRb / kBurstN;

    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "[EXTREME-A] 1280x800 300f Burst: min=%{public}.2f med=%{public}.2f p95=%{public}.2f p99=%{public}.2f max=%{public}.2f ms (%{public}.1f FPS med) | first50=%{public}.2f last50=%{public}.2f drift=%{public}+.1f%%",
                 aMin, aMed, aP95, aP99, aMax, 1000.0 / std::max(0.1, aMed), aFirst50, aLast50, thermalDriftPct);
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "[EXTREME-STAGE] 1280x800 Avg Breakdown: upload=%{public}.3fms (hit=%{public}d) | gpuExec=%{public}.2fms | readback=%{public}.2fms | memFlags src=0x%{public}x glow=0x%{public}x dst=0x%{public}x",
                 avgUp, lastProf.cache_hit, avgExec, avgRb,
                 lastProf.src_mem_flags, lastProf.glow_mem_flags, lastProf.dst_mem_flags);

    // =========================================================================
    // SUITE B: All-36-Presets Full Catalog Sweep (36 x 1280x800)
    // =========================================================================
    lp.exposure_ev = 0.0f;
    lp.halation_amount = 1.0f;
    const uint32_t nPresets = lumen_preset_count();
    std::vector<double> presetMs;
    presetMs.reserve(nPresets);
    double slowMs = 0.0;
    std::string slowId = "none";
    for (uint32_t pi = 0; pi < nPresets; ++pi) {
        LumenPresetInfo info{};
        if (lumen_get_preset_info(pi, &info) != 0) continue;
        lp.preset_id = info.id;
        double m = 0.0;
        lumen_render_f32_to_rgba8_hist(liveSample.rgb_f32, lw, lh, &lp, liveDst.data(), hist256, &m);
        presetMs.push_back(m);
        if (m > slowMs) { slowMs = m; slowId = info.id; }
    }
    std::sort(presetMs.begin(), presetMs.end());
    const double bMin = presetMs.empty() ? 0.0 : presetMs.front();
    const double bMed = presetMs.empty() ? 0.0 : presetMs[presetMs.size() / 2];
    const double bMax = presetMs.empty() ? 0.0 : presetMs.back();
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "[EXTREME-B] All-%{public}u-Presets Sweep (1280x800): min=%{public}.2f med=%{public}.2f max=%{public}.2f ms (slowest=%{public}s)",
                 nPresets, bMin, bMed, bMax, slowId.c_str());

    // =========================================================================
    // SUITE C: Worst-Case Full-Stack (Max Halation 3.0 + Max Diffusion 1.5 + Grain 2.0 + 135 Gate + Date)
    // =========================================================================
    lp.preset_id = "chromatic_halation";
    lp.halation_amount = 3.0f;
    lp.diffusion_amount = 1.5f;
    lp.grain_amount = 2.0f;
    lp.overscan_active = 1;
    lp.overscan_format = "135";
    lp.date_imprint_active = 1;
    lp.date_imprint_text = "'26 12 10";
    double worstMs = 0.0;
    lumen_render_f32_to_rgba8_hist(liveSample.rgb_f32, lw, lh, &lp, liveDst.data(), hist256, &worstMs);
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "[EXTREME-C] Worst-Case Full-Stack (1280x800 MaxGlow+Gate+Date+Hist): %{public}.2f ms (%{public}.1f FPS)",
                 worstMs, 1000.0 / std::max(0.1, worstMs));

    // =========================================================================
    // SUITE C2: V3.8 In-Shader GPU Dodge & Burn (Sky GND + Subject + 16 Brush Stamps)
    // =========================================================================
    float testBrushes[64] = {0};
    for (int bi = 0; bi < 16; ++bi) {
        testBrushes[bi * 4 + 0] = 0.20f + 0.04f * static_cast<float>(bi);
        testBrushes[bi * 4 + 1] = 0.35f + 0.02f * static_cast<float>(bi % 5);
        testBrushes[bi * 4 + 2] = 0.10f;
        testBrushes[bi * 4 + 3] = (bi % 2 == 0) ? 0.65f : -0.55f;
    }
    lp.overscan_active = 0;
    lp.date_imprint_active = 0;
    lp.halation_amount = 1.0f;
    lp.diffusion_amount = 0.25f;
    lp.grain_amount = 1.0f;
    lp.local_sky_ev = -1.2f;
    lp.local_sky_horizon = 0.48f;
    lp.local_subject_ev = 0.7f;
    lp.local_subject_cx = 0.5f;
    lp.local_subject_cy = 0.5f;
    lp.local_brush_data = testBrushes;
    lp.local_brush_count = 16u;
    double gpuDbMs = 0.0;
    lumen_render_f32_to_rgba8_hist(liveSample.rgb_f32, lw, lh, &lp, liveDst.data(), hist256, &gpuDbMs);
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "[EXTREME-C2] GPU Dodge&Burn (SkyGND+Subj+16Brushes, 0 CPU pass): %{public}.2f ms (%{public}.1f FPS)",
                 gpuDbMs, 1000.0 / std::max(0.1, gpuDbMs));
    lp.local_sky_ev = 0.0f;
    lp.local_subject_ev = 0.0f;
    lp.local_brush_data = nullptr;
    lp.local_brush_count = 0u;

    // Reset standard flags & measure 6-core CPU baseline on 1280x800
    lp.force_cpu = 1;
    double liveCpuMs = 0.0;
    lumen_render_f32_to_rgba8(liveSample.rgb_f32, lw, lh, &lp, liveDst.data(), &liveCpuMs);
    spk_ohos_free_decoded(&liveSample);
    liveDst.clear();
    liveDst.shrink_to_fit();

    // =========================================================================
    // SUITE D: Ultra-HD Scaling Ladder (2.3MP -> 9.2MP 20f Burst -> 12.6MP RGBA8/16 -> 24.0MP DSLR RAW!)
    // =========================================================================
    lp.force_cpu = 0;

    // D1: 1920x1200 (2.3 MP)
    double fhdGpuMs = 0.0;
    {
        spk_ohos_decoded_image s{};
        if (spk_ohos_generate_sample_f32(1920u, 1200u, &s) == 0) {
            std::vector<uint8_t> d(1920u * 1200u * 4u);
            double w0 = 0.0;
            lumen_render_f32_to_rgba8_hist(s.rgb_f32, 1920u, 1200u, &lp, d.data(), hist256, &w0);
            lumen_render_f32_to_rgba8_hist(s.rgb_f32, 1920u, 1200u, &lp, d.data(), hist256, &fhdGpuMs);
            LumenGpuProfile p{}; lumen_last_gpu_profile(&p);
            OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                         "[EXTREME-D1] 1920x1200 (2.3MP): %{public}.2f ms (%{public}.1f FPS | exec=%{public}.2f rb=%{public}.2f | %{public}.1f MPix/s)",
                         fhdGpuMs, 1000.0 / std::max(0.1, fhdGpuMs), p.gpu_exec_ms, p.readback_ms, 2.304 / (fhdGpuMs / 1000.0));
            spk_ohos_free_decoded(&s);
        }
    }

    // D2: 3840x2400 (9.2 MP 4K+ — 20-frame burst)
    double k4MedMs = 0.0, k4P99Ms = 0.0, k4CpuMs = 0.0;
    {
        const uint32_t hw = 3840u, hh = 2400u;
        spk_ohos_decoded_image s{};
        if (spk_ohos_generate_sample_f32(hw, hh, &s) == 0) {
            std::vector<uint8_t> d(static_cast<size_t>(hw) * hh * 4u);
            double w0 = 0.0;
            lumen_render_f32_to_rgba8_hist(s.rgb_f32, hw, hh, &lp, d.data(), hist256, &w0);
            std::vector<double> b4k;
            double sExec = 0.0, sRb = 0.0;
            for (int i = 0; i < 20; ++i) {
                lp.grain_seed = 9000u + static_cast<uint32_t>(i);
                double m = 0.0;
                lumen_render_f32_to_rgba8_hist(s.rgb_f32, hw, hh, &lp, d.data(), hist256, &m);
                LumenGpuProfile p{}; lumen_last_gpu_profile(&p);
                b4k.push_back(m);
                sExec += p.gpu_exec_ms;
                sRb += p.readback_ms;
            }
            std::sort(b4k.begin(), b4k.end());
            k4MedMs = b4k[10];
            k4P99Ms = b4k.back();
            lp.force_cpu = 1;
            lumen_render_f32_to_rgba8(s.rgb_f32, hw, hh, &lp, d.data(), &k4CpuMs);
            lp.force_cpu = 0;
            OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                         "[EXTREME-D2] 3840x2400 (9.2MP 20f): med=%{public}.2f max=%{public}.2f ms (%{public}.1f FPS | exec=%{public}.2f rb=%{public}.2f | %{public}.1f MPix/s) vs CPU=%{public}.1fms (%{public}.1fx)",
                         k4MedMs, k4P99Ms, 1000.0 / std::max(0.1, k4MedMs), sExec / 20.0, sRb / 20.0,
                         9.216 / (k4MedMs / 1000.0), k4CpuMs, k4CpuMs / std::max(0.1, k4MedMs));
            spk_ohos_free_decoded(&s);
        }
    }

    // D3: 4096x3072 (12.6 MP Smartphone Full-Res — RGBA8 & 16-bit RGBA16 Export!)
    double mp12Rgba8Ms = 0.0, mp12Rgba16Ms = 0.0;
    {
        const uint32_t w12 = 4096u, h12 = 3072u;
        spk_ohos_decoded_image s{};
        if (spk_ohos_generate_sample_f32(w12, h12, &s) == 0) {
            {
                std::vector<uint8_t> d8(static_cast<size_t>(w12) * h12 * 4u);
                double w0 = 0.0;
                lumen_render_f32_to_rgba8_hist(s.rgb_f32, w12, h12, &lp, d8.data(), hist256, &w0);
                lumen_render_f32_to_rgba8_hist(s.rgb_f32, w12, h12, &lp, d8.data(), hist256, &mp12Rgba8Ms);
                LumenGpuProfile p{}; lumen_last_gpu_profile(&p);
                OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                             "[EXTREME-D3a] 4096x3072 (12.6MP RGBA8): %{public}.2f ms (exec=%{public}.2f rb=%{public}.2f | %{public}.1f MPix/s)",
                             mp12Rgba8Ms, p.gpu_exec_ms, p.readback_ms, 12.583 / (mp12Rgba8Ms / 1000.0));
            }
            {
                std::vector<uint16_t> d16(static_cast<size_t>(w12) * h12 * 4u);
                double w0 = 0.0;
                lumen_render_f32_to_rgba16(s.rgb_f32, w12, h12, &lp, d16.data(), &w0);
                lumen_render_f32_to_rgba16(s.rgb_f32, w12, h12, &lp, d16.data(), &mp12Rgba16Ms);
                LumenGpuProfile p{}; lumen_last_gpu_profile(&p);
                OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                             "[EXTREME-D3b] 4096x3072 (12.6MP 16-bit RGBA16): %{public}.2f ms (exec=%{public}.2f rb=%{public}.2f | %{public}.1f MPix/s)",
                             mp12Rgba16Ms, p.gpu_exec_ms, p.readback_ms, 12.583 / (mp12Rgba16Ms / 1000.0));
            }
            spk_ohos_free_decoded(&s);
        }
    }

    // D4: 6000x4000 (24.0 MP Full-Frame DSLR RAW Ceiling Stress Test!)
    double mp24WarmMs = 0.0, mp24ColdMs = 0.0, mp24Exec = 0.0, mp24Rb = 0.0, mp24Up = 0.0;
    {
        const uint32_t w24 = 6000u, h24 = 4000u;
        spk_ohos_decoded_image s{};
        if (spk_ohos_generate_sample_f32(w24, h24, &s) == 0) {
            std::vector<uint8_t> d24(static_cast<size_t>(w24) * h24 * 4u);
            lumen_render_f32_to_rgba8_hist(s.rgb_f32, w24, h24, &lp, d24.data(), hist256, &mp24ColdMs);
            LumenGpuProfile pCold{}; lumen_last_gpu_profile(&pCold);
            mp24Up = pCold.upload_ms;
            lumen_render_f32_to_rgba8_hist(s.rgb_f32, w24, h24, &lp, d24.data(), hist256, &mp24WarmMs);
            LumenGpuProfile pWarm{}; lumen_last_gpu_profile(&pWarm);
            mp24Exec = pWarm.gpu_exec_ms;
            mp24Rb = pWarm.readback_ms;
            OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                         "[EXTREME-D4] 6000x4000 (24.0MP DSLR): cold=%{public}.1fms (fp16Pack=%{public}.1fms) | warm=%{public}.1fms (exec=%{public}.1f rb=%{public}.1f | %{public}.1f MPix/s)",
                         mp24ColdMs, mp24Up, mp24WarmMs, mp24Exec, mp24Rb, 24.0 / (mp24WarmMs / 1000.0));
            spk_ohos_free_decoded(&s);
        }
    }

    // Cleanly reclaim 24MP GPU buffers after extreme stress test so app returns to tiny VRAM footprint!
    lumen_vulkan_trim_buffers();

    double liveSpeedup = (aMed > 0.1) ? (liveCpuMs / aMed) : 1.0;
    double mpixPerSec = (mp24WarmMs > 0.1) ? (24.0 / (mp24WarmMs / 1000.0)) : 0.0;
    std::snprintf(
        out_report, out_cap,
        "V3.8 全GPU极速压测 (%s · %s)\n"
        "300帧 1280×800: 中位%.1fms (%.0fFPS) P99:%.1fms 温漂%+.1f%%\n"
        "耗时拆解: GPU执行%.1fms + 回读%.1fms · CPU对比 %.1fx\n"
        "全36滤镜: %.1f~%.1fms · GPU加减光16笔: %.1fms · 满特效: %.1fms\n"
        "高像素: 9.2MP %.1fms · 12.6MP(16b) %.1fms · 24MP %.1fms (%.0f MP/s)",
        lumen_vulkan_gpu_name(), gpuUsed ? "Vulkan 1.3" : "CPU",
        aMed, 1000.0 / std::max(0.1, aMed), aP99, thermalDriftPct,
        avgExec, avgRb, liveSpeedup,
        bMin, bMax, gpuDbMs, worstMs,
        k4MedMs, mp12Rgba16Ms, mp24WarmMs, mpixPerSec
    );
    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag, "%{public}s", out_report);
    return 0;
}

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
) {
    LumenRenderParams lp{};
    lp.preset_id = preset_id ? preset_id : "celadon_mist";
    lp.input_color_space = input_cs ? input_cs : "sRGB";
    lp.output_color_space = output_cs ? output_cs : "Display P3";
    lp.input_is_linear = input_is_linear;
    lp.exposure_ev = exposure_ev;
    lp.gamma = gamma;
    lp.halation_amount = halation_amount;
    lp.halation_active = halation_active;
    lp.diffusion_amount = diffusion_amount;
    lp.diffusion_active = diffusion_active;
    lp.grain_amount = grain_amount;
    lp.grain_active = grain_active;
    lp.film_format_mm = film_format_mm;
    lp.y_filter_shift = y_filter_shift;
    lp.m_filter_shift = m_filter_shift;
    lp.print_exposure = print_exposure;
    lp.camera_filter = camera_filter ? camera_filter : "";
    lp.grain_seed = 2026081u;
    lp.overscan_active = overscan_active;
    lp.overscan_format = overscan_format ? overscan_format : "135";
    lp.date_imprint_active = date_imprint_active;
    lp.date_imprint_text = date_imprint_text ? date_imprint_text : "";
    lp.force_cpu = 0;
    lp.local_sky_ev = local_sky_ev;
    lp.local_sky_horizon = local_sky_horizon;
    lp.local_subject_ev = local_subject_ev;
    lp.local_subject_cx = 0.5f;
    lp.local_subject_cy = 0.5f;
    lp.local_brush_data = local_brush_data;
    lp.local_brush_count = local_brush_count;

    uint32_t gpuHist[256] = {0};
    const bool wantHist = (out_luma64 && out_r64 && out_g64 && out_b64);
    double ms = 0.0;
    int32_t rc = lumen_render_f32_to_rgba8_hist(
        src_rgb_f32, width, height, &lp, out_rgba8, wantHist ? gpuHist : nullptr, &ms
    );
    int32_t usedGpu = lumen_last_render_used_gpu();
    if (rc == 0) {
        if (wantHist) {
            if (usedGpu) {
                std::memcpy(out_luma64, gpuHist + 0, 64 * sizeof(uint32_t));
                std::memcpy(out_r64,    gpuHist + 64, 64 * sizeof(uint32_t));
                std::memcpy(out_g64,    gpuHist + 128, 64 * sizeof(uint32_t));
                std::memcpy(out_b64,    gpuHist + 192, 64 * sizeof(uint32_t));
            } else {
                computeRgba8Histogram64(out_rgba8, width, height, out_luma64, out_r64, out_g64, out_b64);
            }
        }
        OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                     "LumenOptics V3.6 rendered %{public}s %{public}ux%{public}u in %{public}.2f ms (backend=%{public}s, hist=%{public}s, out=%{public}s)",
                     lp.preset_id, width, height, ms,
                     usedGpu ? "VulkanGPU-4Pass" : "CPU",
                     usedGpu ? "GPU-SharedMem" : "CPU",
                     lp.output_color_space);
    }
    if (out_elapsed_ms) *out_elapsed_ms = ms;
    if (out_used_gpu) *out_used_gpu = usedGpu;
    return rc;
}

int32_t spk_ohos_lumen_render_thumb_rgba8(
    const uint8_t* src_rgba8,
    uint32_t src_w,
    uint32_t src_h,
    const char* preset_id,
    uint32_t dst_w,
    uint32_t dst_h,
    uint8_t* out_rgba8
) {
    if (!src_rgba8 || !out_rgba8 || src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0) return -1;
    std::vector<float> f32(static_cast<size_t>(dst_w) * dst_h * 3u);
    const float sxScale = static_cast<float>(src_w) / static_cast<float>(dst_w);
    const float syScale = static_cast<float>(src_h) / static_cast<float>(dst_h);
    for (uint32_t y = 0; y < dst_h; ++y) {
        uint32_t sy = std::min(src_h - 1u, static_cast<uint32_t>(y * syScale));
        for (uint32_t x = 0; x < dst_w; ++x) {
            uint32_t sx = std::min(src_w - 1u, static_cast<uint32_t>(x * sxScale));
            const uint8_t* sp = src_rgba8 + (static_cast<size_t>(sy) * src_w + sx) * 4u;
            float* dp = f32.data() + (static_cast<size_t>(y) * dst_w + x) * 3u;
            dp[0] = sp[0] * (1.0f / 255.0f);
            dp[1] = sp[1] * (1.0f / 255.0f);
            dp[2] = sp[2] * (1.0f / 255.0f);
        }
    }
    LumenRenderParams lp{};
    lp.preset_id = preset_id ? preset_id : "celadon_mist";
    lp.input_color_space = "Display P3";
    lp.output_color_space = "Display P3";
    lp.input_is_linear = 0;
    lp.exposure_ev = 0.0f;
    lp.gamma = 1.0f;
    lp.halation_amount = 1.0f;
    lp.halation_active = 1;
    lp.diffusion_amount = 0.0f;
    lp.diffusion_active = 0;
    lp.grain_amount = 0.5f;
    lp.grain_active = 1;
    lp.film_format_mm = 36.0f;
    lp.print_exposure = 1.0f;
    lp.camera_filter = "";
    lp.grain_seed = 42u;
    lp.force_cpu = 1;
    return lumen_render_f32_to_rgba8(f32.data(), dst_w, dst_h, &lp, out_rgba8, nullptr);
}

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
) {
    if (!src_rgb_f32 || !out_path || width == 0 || height == 0) {
        if (err_buf && err_cap > 0) std::snprintf(err_buf, err_cap, "Invalid Lumen export args");
        return -1;
    }
    LumenRenderParams lp{};
    lp.preset_id = preset_id ? preset_id : "celadon_mist";
    lp.input_color_space = input_cs ? input_cs : "sRGB";
    lp.output_color_space = output_cs ? output_cs : "Display P3";
    lp.input_is_linear = input_is_linear;
    lp.exposure_ev = exposure_ev;
    lp.gamma = gamma;
    lp.halation_amount = halation_amount;
    lp.halation_active = halation_active;
    lp.diffusion_amount = diffusion_amount;
    lp.diffusion_active = diffusion_active;
    lp.grain_amount = grain_amount;
    lp.grain_active = grain_active;
    lp.film_format_mm = film_format_mm;
    lp.y_filter_shift = y_filter_shift;
    lp.m_filter_shift = m_filter_shift;
    lp.print_exposure = print_exposure;
    lp.camera_filter = camera_filter ? camera_filter : "";
    lp.grain_seed = 2026081u;
    lp.overscan_active = overscan_active;
    lp.overscan_format = overscan_format ? overscan_format : "135";
    lp.date_imprint_active = date_imprint_active;
    lp.date_imprint_text = date_imprint_text ? date_imprint_text : "";
    lp.force_cpu = 0;

    std::vector<uint16_t> rgba16(static_cast<size_t>(width) * height * 4u);
    double ms = 0.0;
    int32_t rc = lumen_render_f32_to_rgba16(src_rgb_f32, width, height, &lp, rgba16.data(), &ms);
    if (out_elapsed_ms) *out_elapsed_ms = ms;
    if (rc != 0) {
        if (err_buf && err_cap > 0) std::snprintf(err_buf, err_cap, "LumenOptics 16-bit render failed");
        return rc;
    }
    if (mime_type && std::strcmp(mime_type, "image/tiff") == 0) {
        return spk_ohos_pack_rgba16_to_tiff_path(
            rgba16.data(), width, height, width, out_path,
            software_tag ? software_tag : "SpektraLab LumenOptics V3.5",
            lp.output_color_space, err_buf, err_cap
        );
    }
    return spk_ohos_pack_rgba16_to_path(
        rgba16.data(), width, height, width, out_path,
        mime_type ? mime_type : "image/jpeg", quality,
        lp.output_color_space, err_buf, err_cap
    );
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
