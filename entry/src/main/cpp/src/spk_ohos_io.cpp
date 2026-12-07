#include "spk_ohos_io.h"
#include "spektralab/spk_engine.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

#include <hilog/log.h>
#include <multimedia/image_framework/image/image_common.h>
#include <multimedia/image_framework/image/image_packer_native.h>
#include <multimedia/image_framework/image/image_source_native.h>
#include <multimedia/image_framework/image/pixelmap_native.h>
#include <sensors/vibrator_type.h>
#include <vulkan/vulkan_core.h>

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
    extract_exif_metadata(
        source,
        out_img->exif_summary,
        sizeof(out_img->exif_summary),
        out_img->exif_date,
        sizeof(out_img->exif_date)
    );

    OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
                 "Decoded image %{public}ux%{public}u (orig %{public}ux%{public}u) exif='%{public}s'",
                 w, h, out_img->original_width, out_img->original_height, out_img->exif_summary);
    return 0;
}

} // namespace

extern "C" {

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
    OH_ImageSourceNative* source = nullptr;
    Image_ErrorCode rc = OH_ImageSourceNative_CreateFromFd(fd, &source);
    if (rc != IMAGE_SUCCESS || !source) {
        char msg[128];
        std::snprintf(msg, sizeof(msg), "OH_ImageSourceNative_CreateFromFd failed (%d)", int(rc));
        write_err(err_buf, err_cap, msg);
        return -2;
    }
    int32_t status = decode_image_source_to_f32(source, max_long_edge, out_img, err_buf, err_cap);
    OH_ImageSourceNative_Release(source);
    return status;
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

void spk_ohos_f32_rgb_to_rgba8(
    const float* rgb_f32,
    uint32_t width,
    uint32_t height,
    uint8_t* out_rgba8
) {
    if (!rgb_f32 || !out_rgba8 || width == 0 || height == 0) return;
    size_t n = static_cast<size_t>(width) * static_cast<size_t>(height);
    for (size_t i = 0; i < n; ++i) {
        float r = std::clamp(rgb_f32[3u * i + 0u], 0.0f, 1.0f);
        float g = std::clamp(rgb_f32[3u * i + 1u], 0.0f, 1.0f);
        float b = std::clamp(rgb_f32[3u * i + 2u], 0.0f, 1.0f);
        out_rgba8[4u * i + 0u] = static_cast<uint8_t>(r * 255.0f + 0.5f);
        out_rgba8[4u * i + 1u] = static_cast<uint8_t>(g * 255.0f + 0.5f);
        out_rgba8[4u * i + 2u] = static_cast<uint8_t>(b * 255.0f + 0.5f);
        out_rgba8[4u * i + 3u] = 255u;
    }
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
            uint32_t luma = (r * 54u + g * 183u + b * 19u) >> 8; // Rec.709 luma in 0..65535
            uint32_t bin = luma >> 10; // 0..63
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

    OH_ImagePackerNative* packer = nullptr;
    rc = OH_ImagePackerNative_Create(&packer);
    if (rc != IMAGE_SUCCESS || !packer) {
        OH_PixelmapNative_Release(pixelmap);
        write_err(err_buf, err_cap, "OH_ImagePackerNative_Create failed");
        return -4;
    }

    OH_PackingOptions* pack_opts = nullptr;
    rc = OH_PackingOptions_Create(&pack_opts);
    if (rc != IMAGE_SUCCESS || !pack_opts) {
        OH_ImagePackerNative_Release(packer);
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
        rgba16, width, height, row_stride_px, fd, mime_type, quality, err_buf, err_cap
    );
    close(fd);
    return status;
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
        "\"output_color_space\":\"sRGB\",\"output_cctf_encoding\":true,"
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

    std::snprintf(
        out_json, out_cap,
        "{\"ok\":true,\"gpu\":\"%s\",\"vulkan\":\"%u.%u.%u\",\"maxStorageMB\":%llu,"
        "\"renderedWidth\":%u,\"renderedHeight\":%u,\"elapsedMs\":%.2f,\"meanLuma\":%.4f}",
        vk.device_name,
        vk.api_version_major, vk.api_version_minor, vk.api_version_patch,
        static_cast<unsigned long long>(vk.max_storage_buffer_range / (1024ull * 1024ull)),
        res.width, res.height, res.elapsed_ms, mean
    );

    spk_result_free(&res);
    spk_session_release(session);
    spk_trim_pool(engine, 0);
    spk_engine_destroy(engine);
    return 0;
}

} // extern "C"
