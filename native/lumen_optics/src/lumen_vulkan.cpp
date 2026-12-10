#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>

#include "lumen_vulkan.h"
#include "lumen_film_spv.h"
#include "lumen_glow_extract_spv.h"
#include "lumen_blur_sep_spv.h"

#include <algorithm>
#include <chrono>
#include <cstring>
#include <dlfcn.h>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace lumen {

namespace {

enum class BufMemKind {
    DeviceLocal,     // Pure GPU VRAM/L2 (no host mapping) for hal/dif/tmp
    HostWrite,       // Fast CPU write -> GPU read (srcBuf_, uboBuf_)
    HostCachedRead   // CPU-cached readback with vkInvalidateMappedMemoryRanges (dstBuf_, histBuf_)
};

struct GpuBuf {
    VkBuffer buf = VK_NULL_HANDLE;
    VkDeviceMemory mem = VK_NULL_HANDLE;
    void* mapped = nullptr;
    VkDeviceSize capacity = 0;
    VkMemoryPropertyFlags memFlags = 0;
    bool isCoherent = true;
};

static inline void packF32RgbToFp16RgbaRange(const float* srcRgb, uint32_t beginIdx, uint32_t endIdx, void* dstMapped) {
#if defined(__aarch64__) || defined(__ARM_FP16_FORMAT_IEEE)
    __fp16* dst = static_cast<__fp16*>(dstMapped);
    uint32_t i = beginIdx;
    // 4-pixel unrolled ARM64 hardware fcvt loop (auto-vectorized to NEON vcvt_f16_f32!)
    for (; i + 4u <= endIdx; i += 4u) {
        const float* s = srcRgb + static_cast<size_t>(i) * 3u;
        __fp16* d = dst + static_cast<size_t>(i) * 4u;
        d[0]  = static_cast<__fp16>(s[0]);  d[1]  = static_cast<__fp16>(s[1]);  d[2]  = static_cast<__fp16>(s[2]);  d[3]  = static_cast<__fp16>(0.0f);
        d[4]  = static_cast<__fp16>(s[3]);  d[5]  = static_cast<__fp16>(s[4]);  d[6]  = static_cast<__fp16>(s[5]);  d[7]  = static_cast<__fp16>(0.0f);
        d[8]  = static_cast<__fp16>(s[6]);  d[9]  = static_cast<__fp16>(s[7]);  d[10] = static_cast<__fp16>(s[8]);  d[11] = static_cast<__fp16>(0.0f);
        d[12] = static_cast<__fp16>(s[9]);  d[13] = static_cast<__fp16>(s[10]); d[14] = static_cast<__fp16>(s[11]); d[15] = static_cast<__fp16>(0.0f);
    }
    for (; i < endIdx; ++i) {
        const float* s = srcRgb + static_cast<size_t>(i) * 3u;
        __fp16* d = dst + static_cast<size_t>(i) * 4u;
        d[0] = static_cast<__fp16>(s[0]);
        d[1] = static_cast<__fp16>(s[1]);
        d[2] = static_cast<__fp16>(s[2]);
        d[3] = static_cast<__fp16>(0.0f);
    }
#else
    auto f32ToF16 = [](float val) -> uint16_t {
        uint32_t x = 0;
        std::memcpy(&x, &val, 4);
        uint32_t sign = (x >> 16) & 0x8000u;
        int32_t exp = static_cast<int32_t>((x >> 23) & 0xFFu) - 112;
        uint32_t mant = x & 0x007FFFFFu;
        if (exp <= 0) return static_cast<uint16_t>(sign);
        if (exp >= 31) return static_cast<uint16_t>(sign | 0x7BFFu);
        return static_cast<uint16_t>(sign | (static_cast<uint32_t>(exp) << 10) | (mant >> 13));
    };
    uint16_t* dst = static_cast<uint16_t*>(dstMapped);
    for (uint32_t i = beginIdx; i < endIdx; ++i) {
        const float* s = srcRgb + static_cast<size_t>(i) * 3u;
        uint16_t* d = dst + static_cast<size_t>(i) * 4u;
        d[0] = f32ToF16(s[0]);
        d[1] = f32ToF16(s[1]);
        d[2] = f32ToF16(s[2]);
        d[3] = 0u;
    }
#endif
}

static inline void packF32RgbToFp16Rgba(const float* srcRgb, uint32_t pixelCount, void* dstMapped) {
    if (pixelCount >= 524288u) {
        // 4-thread parallel ARM64 NEON packing -> ~4x faster cold upload on 12MP/24MP photos!
        constexpr uint32_t kThreads = 4u;
        const uint32_t chunk = (pixelCount + kThreads - 1u) / kThreads;
        std::thread workers[kThreads - 1u];
        for (uint32_t t = 0; t < kThreads - 1u; ++t) {
            uint32_t b = t * chunk;
            uint32_t e = std::min(pixelCount, b + chunk);
            workers[t] = std::thread(packF32RgbToFp16RgbaRange, srcRgb, b, e, dstMapped);
        }
        uint32_t lastB = (kThreads - 1u) * chunk;
        if (lastB < pixelCount) {
            packF32RgbToFp16RgbaRange(srcRgb, lastB, pixelCount, dstMapped);
        }
        for (uint32_t t = 0; t < kThreads - 1u; ++t) {
            workers[t].join();
        }
    } else {
        packF32RgbToFp16RgbaRange(srcRgb, 0u, pixelCount, dstMapped);
    }
}

struct BlurPush {
    uint32_t gw;
    uint32_t gh;
    int32_t radius;
    uint32_t axis;
};

class VulkanComputeEngine {
public:
    static VulkanComputeEngine& instance() {
        static VulkanComputeEngine inst;
        return inst;
    }

    bool ensureInit() {
        std::lock_guard<std::mutex> lk(mu_);
        if (initTried_) return ready_;
        initTried_ = true;
        ready_ = initLocked();
        return ready_;
    }

    const char* deviceName() {
        ensureInit();
        return deviceName_.c_str();
    }

    void getLastProfile(LumenGpuProfile* outProfile) {
        if (!outProfile) return;
        std::lock_guard<std::mutex> lk(mu_);
        *outProfile = lastProfile_;
    }

    void trimBuffers() {
        std::lock_guard<std::mutex> lk(mu_);
        if (!ready_ || device_ == VK_NULL_HANDLE) return;
        vkDeviceWaitIdle_(device_);
        destroyBuffer(srcBuf_);
        destroyBuffer(halBuf_);
        destroyBuffer(difBuf_);
        destroyBuffer(tmpBuf_);
        destroyBuffer(dstBuf_);
        descBound_ = false;
        lastSrcFp_ = 0;
        lastSrcBytes_ = 0;
    }

    bool dispatchFullGpu(
        const float* srcRgb,
        uint32_t width,
        uint32_t height,
        uint32_t gw,
        uint32_t gh,
        const LumenBlurRadii& radii,
        const LumenGpuUbo& ubo,
        void* dstOut,
        uint32_t dstBytes,
        uint32_t* outHist256
    ) {
        if (!ensureInit()) return false;
        std::lock_guard<std::mutex> lk(mu_);
        if (!ready_) return false;

        const uint32_t pixelCount = width * height;
        const VkDeviceSize srcBytes = static_cast<VkDeviceSize>(pixelCount) * 4u * sizeof(uint16_t); // 8B/px fp16x4!
        const VkDeviceSize glowBytes = std::max<VkDeviceSize>(
            64u, static_cast<VkDeviceSize>(std::max(1u, gw)) * std::max(1u, gh) * 4u * sizeof(uint16_t) // 8B/px fp16x4 DEVICE_LOCAL!
        );
        const VkDeviceSize dstReq = static_cast<VkDeviceSize>(dstBytes);
        const VkDeviceSize histBytes = 256u * sizeof(uint32_t);

        bool needUpdateDesc = false;
        if (!ensureBuffer(srcBuf_, srcBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, BufMemKind::HostWrite, needUpdateDesc)) return false;
        if (!ensureBuffer(halBuf_, glowBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, BufMemKind::DeviceLocal, needUpdateDesc)) return false;
        if (!ensureBuffer(difBuf_, glowBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, BufMemKind::DeviceLocal, needUpdateDesc)) return false;
        if (!ensureBuffer(tmpBuf_, glowBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, BufMemKind::DeviceLocal, needUpdateDesc)) return false;
        if (!ensureBuffer(dstBuf_, dstReq, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, BufMemKind::HostCachedRead, needUpdateDesc)) return false;
        if (!ensureBuffer(uboBuf_, sizeof(LumenGpuUbo), VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT, BufMemKind::HostWrite, needUpdateDesc)) return false;
        if (!ensureBuffer(histBuf_, histBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, BufMemKind::HostCachedRead, needUpdateDesc)) return false;

        if (needUpdateDesc || !descBound_) {
            // 1. Main film + glow extract descriptor set (bindings 0..5)
            VkDescriptorBufferInfo mainBi[6]{};
            mainBi[0] = { srcBuf_.buf, 0, srcBuf_.capacity };
            mainBi[1] = { halBuf_.buf, 0, halBuf_.capacity };
            mainBi[2] = { difBuf_.buf, 0, difBuf_.capacity };
            mainBi[3] = { dstBuf_.buf, 0, dstBuf_.capacity };
            mainBi[4] = { uboBuf_.buf, 0, sizeof(LumenGpuUbo) };
            mainBi[5] = { histBuf_.buf, 0, histBytes };

            VkWriteDescriptorSet mainWrites[6]{};
            for (int i = 0; i < 6; ++i) {
                mainWrites[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
                mainWrites[i].dstSet = mainDescSet_;
                mainWrites[i].dstBinding = static_cast<uint32_t>(i);
                mainWrites[i].descriptorCount = 1;
                mainWrites[i].descriptorType = (i == 4) ? VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER : VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
                mainWrites[i].pBufferInfo = &mainBi[i];
            }
            vkUpdateDescriptorSets_(device_, 6, mainWrites, 0, nullptr);

            // 2. Blur ping-pong descriptor sets (hal->tmp, tmp->hal, dif->tmp, tmp->dif)
            updateBlurDescSet(blurDescHalToTmp_, halBuf_, tmpBuf_);
            updateBlurDescSet(blurDescTmpToHal_, tmpBuf_, halBuf_);
            updateBlurDescSet(blurDescDifToTmp_, difBuf_, tmpBuf_);
            updateBlurDescSet(blurDescTmpToDif_, tmpBuf_, difBuf_);
            descBound_ = true;
        }

        // Source fingerprint cache: skips redundant 12MB+ upload when dragging sliders on same photo!
        const auto tUp0 = std::chrono::steady_clock::now();
        const size_t nFloats = static_cast<size_t>(width) * height * 3u;
        uint64_t fp = static_cast<uint64_t>(nFloats) ^ reinterpret_cast<uintptr_t>(srcRgb);
        if (nFloats >= 16u) {
            uint32_t s0 = 0, s1 = 0, s2 = 0, s3 = 0;
            std::memcpy(&s0, srcRgb, 4);
            std::memcpy(&s1, srcRgb + nFloats / 3u, 4);
            std::memcpy(&s2, srcRgb + (nFloats * 2u) / 3u, 4);
            std::memcpy(&s3, srcRgb + nFloats - 1u, 4);
            fp ^= (static_cast<uint64_t>(s0) << 32) ^ (static_cast<uint64_t>(s1) << 16) ^ (static_cast<uint64_t>(s2) << 8) ^ s3;
        }
        bool cacheHit = true;
        if (fp != lastSrcFp_ || srcBytes != lastSrcBytes_ || needUpdateDesc) {
            cacheHit = false;
            packF32RgbToFp16Rgba(srcRgb, pixelCount, srcBuf_.mapped);
            flushBufIfNeeded(srcBuf_);
            lastSrcFp_ = fp;
            lastSrcBytes_ = srcBytes;
        }
        std::memcpy(uboBuf_.mapped, &ubo, sizeof(LumenGpuUbo));
        flushBufIfNeeded(uboBuf_);
        const bool doHist = (ubo.flags2[2] != 0u && outHist256 != nullptr);
        if (doHist) {
            std::memset(histBuf_.mapped, 0, static_cast<size_t>(histBytes));
            flushBufIfNeeded(histBuf_);
        }
        const auto tUp1 = std::chrono::steady_clock::now();

        vkResetCommandBuffer_(cmdBuf_, 0);
        VkCommandBufferBeginInfo biCmd{};
        biCmd.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
        biCmd.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        if (vkBeginCommandBuffer_(cmdBuf_, &biCmd) != VK_SUCCESS) return false;

        auto insertComputeBarrier = [&]() {
            VkMemoryBarrier mb{};
            mb.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
            mb.srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
            mb.dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT;
            vkCmdPipelineBarrier_(
                cmdBuf_,
                VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
                VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                0, 1, &mb, 0, nullptr, 0, nullptr
            );
        };

        // Pass 1..3: 100% GPU-Resident Quarter-Res Glow Extract + Separable Blur
        const bool needPsf = (ubo.flags[1] != 0u && gw > 0u && gh > 0u);
        if (needPsf) {
            const uint32_t ggx = (gw + 15u) / 16u;
            const uint32_t ggy = (gh + 15u) / 16u;

            // Pass 1: Extract highlight halation & Mie diffusion maps directly from srcBuf on GPU
            vkCmdBindPipeline_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeGlowExtract_);
            vkCmdBindDescriptorSets_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, mainPipeLayout_, 0, 1, &mainDescSet_, 0, nullptr);
            vkCmdDispatch_(cmdBuf_, ggx, ggy, 1u);
            insertComputeBarrier();

            // Pass 2: Separable Halation Blur (H then V)
            if (radii.halRadius > 0) {
                vkCmdBindPipeline_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeBlurSep_);
                BlurPush pcH{ gw, gh, radii.halRadius, 0u };
                vkCmdBindDescriptorSets_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, blurPipeLayout_, 0, 1, &blurDescHalToTmp_, 0, nullptr);
                vkCmdPushConstants_(cmdBuf_, blurPipeLayout_, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof(BlurPush), &pcH);
                vkCmdDispatch_(cmdBuf_, ggx, ggy, 1u);
                insertComputeBarrier();

                BlurPush pcV{ gw, gh, radii.halRadius, 1u };
                vkCmdBindDescriptorSets_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, blurPipeLayout_, 0, 1, &blurDescTmpToHal_, 0, nullptr);
                vkCmdPushConstants_(cmdBuf_, blurPipeLayout_, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof(BlurPush), &pcV);
                vkCmdDispatch_(cmdBuf_, ggx, ggy, 1u);
                insertComputeBarrier();
            }

            // Pass 3: Separable Diffusion / Anamorphic Blur (H then V)
            if (radii.difRx > 0 || radii.difRy > 0) {
                vkCmdBindPipeline_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeBlurSep_);
                BlurPush pcH{ gw, gh, radii.difRx, 0u };
                vkCmdBindDescriptorSets_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, blurPipeLayout_, 0, 1, &blurDescDifToTmp_, 0, nullptr);
                vkCmdPushConstants_(cmdBuf_, blurPipeLayout_, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof(BlurPush), &pcH);
                vkCmdDispatch_(cmdBuf_, ggx, ggy, 1u);
                insertComputeBarrier();

                BlurPush pcV{ gw, gh, radii.difRy, 1u };
                vkCmdBindDescriptorSets_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, blurPipeLayout_, 0, 1, &blurDescTmpToDif_, 0, nullptr);
                vkCmdPushConstants_(cmdBuf_, blurPipeLayout_, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof(BlurPush), &pcV);
                vkCmdDispatch_(cmdBuf_, ggx, ggy, 1u);
                insertComputeBarrier();
            }
        }

        // Pass 4: Full-Resolution Optical Film Shader + In-Shader Shared-Memory Histogram (histBuf_ pre-zeroed before submit)
        vkCmdBindPipeline_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeFilm_);
        vkCmdBindDescriptorSets_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, mainPipeLayout_, 0, 1, &mainDescSet_, 0, nullptr);
        vkCmdDispatch_(cmdBuf_, (width + 15u) / 16u, (height + 15u) / 16u, 1u);

        if (vkEndCommandBuffer_(cmdBuf_) != VK_SUCCESS) return false;

        const auto tGpu0 = std::chrono::steady_clock::now();
        vkResetFences_(device_, 1, &fence_);
        VkSubmitInfo si{};
        si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
        si.commandBufferCount = 1;
        si.pCommandBuffers = &cmdBuf_;
        if (vkQueueSubmit_(queue_, 1, &si, fence_) != VK_SUCCESS) return false;

        if (vkWaitForFences_(device_, 1, &fence_, VK_TRUE, 5000000000ULL) != VK_SUCCESS) {
            return false;
        }
        const auto tGpu1 = std::chrono::steady_clock::now();

        invalidateBufIfNeeded(dstBuf_);
        std::memcpy(dstOut, dstBuf_.mapped, static_cast<size_t>(dstReq));

        // Normalize 256-uint GPU histogram to [0..1000] in <0.01ms (zero full-frame CPU readback!)
        if (doHist) {
            invalidateBufIfNeeded(histBuf_);
            const uint32_t* rawH = static_cast<const uint32_t*>(histBuf_.mapped);
            for (int ch = 0; ch < 4; ++ch) {
                const uint32_t* srcCh = rawH + ch * 64;
                uint32_t* dstCh = outHist256 + ch * 64;
                uint32_t mx = 1u;
                for (int i = 0; i < 64; ++i) {
                    if (srcCh[i] > mx) mx = srcCh[i];
                }
                for (int i = 0; i < 64; ++i) {
                    dstCh[i] = (srcCh[i] * 1000u) / mx;
                }
            }
        }
        const auto tRb1 = std::chrono::steady_clock::now();
        lastProfile_.upload_ms = std::chrono::duration<double, std::milli>(tUp1 - tUp0).count();
        lastProfile_.gpu_exec_ms = std::chrono::duration<double, std::milli>(tGpu1 - tGpu0).count();
        lastProfile_.readback_ms = std::chrono::duration<double, std::milli>(tRb1 - tGpu1).count();
        lastProfile_.src_mem_flags = srcBuf_.memFlags;
        lastProfile_.glow_mem_flags = halBuf_.memFlags;
        lastProfile_.dst_mem_flags = dstBuf_.memFlags;
        lastProfile_.cache_hit = cacheHit ? 1 : 0;
        return true;
    }

private:
    VulkanComputeEngine() = default;
    ~VulkanComputeEngine() {
        if (!ready_) return;
        if (device_ != VK_NULL_HANDLE) {
            vkDeviceWaitIdle_(device_);
            destroyBuffer(srcBuf_);
            destroyBuffer(halBuf_);
            destroyBuffer(difBuf_);
            destroyBuffer(tmpBuf_);
            destroyBuffer(dstBuf_);
            destroyBuffer(uboBuf_);
            destroyBuffer(histBuf_);
            if (fence_ != VK_NULL_HANDLE) vkDestroyFence_(device_, fence_, nullptr);
            if (cmdPool_ != VK_NULL_HANDLE) vkDestroyCommandPool_(device_, cmdPool_, nullptr);
            if (descPool_ != VK_NULL_HANDLE) vkDestroyDescriptorPool_(device_, descPool_, nullptr);
            if (pipeFilm_ != VK_NULL_HANDLE) vkDestroyPipeline_(device_, pipeFilm_, nullptr);
            if (pipeGlowExtract_ != VK_NULL_HANDLE) vkDestroyPipeline_(device_, pipeGlowExtract_, nullptr);
            if (pipeBlurSep_ != VK_NULL_HANDLE) vkDestroyPipeline_(device_, pipeBlurSep_, nullptr);
            if (mainPipeLayout_ != VK_NULL_HANDLE) vkDestroyPipelineLayout_(device_, mainPipeLayout_, nullptr);
            if (blurPipeLayout_ != VK_NULL_HANDLE) vkDestroyPipelineLayout_(device_, blurPipeLayout_, nullptr);
            if (mainDescLayout_ != VK_NULL_HANDLE) vkDestroyDescriptorSetLayout_(device_, mainDescLayout_, nullptr);
            if (blurDescLayout_ != VK_NULL_HANDLE) vkDestroyDescriptorSetLayout_(device_, blurDescLayout_, nullptr);
            if (shaderFilm_ != VK_NULL_HANDLE) vkDestroyShaderModule_(device_, shaderFilm_, nullptr);
            if (shaderGlowExtract_ != VK_NULL_HANDLE) vkDestroyShaderModule_(device_, shaderGlowExtract_, nullptr);
            if (shaderBlurSep_ != VK_NULL_HANDLE) vkDestroyShaderModule_(device_, shaderBlurSep_, nullptr);
            vkDestroyDevice_(device_, nullptr);
        }
        if (instance_ != VK_NULL_HANDLE) {
            vkDestroyInstance_(instance_, nullptr);
        }
    }

    void updateBlurDescSet(VkDescriptorSet ds, const GpuBuf& inB, const GpuBuf& outB) {
        VkDescriptorBufferInfo bi[2]{};
        bi[0] = { inB.buf, 0, inB.capacity };
        bi[1] = { outB.buf, 0, outB.capacity };
        VkWriteDescriptorSet ws[2]{};
        for (int i = 0; i < 2; ++i) {
            ws[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
            ws[i].dstSet = ds;
            ws[i].dstBinding = static_cast<uint32_t>(i);
            ws[i].descriptorCount = 1;
            ws[i].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            ws[i].pBufferInfo = &bi[i];
        }
        vkUpdateDescriptorSets_(device_, 2, ws, 0, nullptr);
    }

    void destroyBuffer(GpuBuf& b) {
        if (b.mapped && b.mem != VK_NULL_HANDLE) {
            vkUnmapMemory_(device_, b.mem);
            b.mapped = nullptr;
        }
        if (b.buf != VK_NULL_HANDLE) {
            vkDestroyBuffer_(device_, b.buf, nullptr);
            b.buf = VK_NULL_HANDLE;
        }
        if (b.mem != VK_NULL_HANDLE) {
            vkFreeMemory_(device_, b.mem, nullptr);
            b.mem = VK_NULL_HANDLE;
        }
        b.capacity = 0;
    }

    void flushBufIfNeeded(const GpuBuf& b) {
        if (!b.isCoherent && b.mem != VK_NULL_HANDLE) {
            VkMappedMemoryRange mr{};
            mr.sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE;
            mr.memory = b.mem;
            mr.offset = 0;
            mr.size = VK_WHOLE_SIZE;
            vkFlushMappedMemoryRanges_(device_, 1, &mr);
        }
    }

    void invalidateBufIfNeeded(const GpuBuf& b) {
        if (!b.isCoherent && b.mem != VK_NULL_HANDLE) {
            VkMappedMemoryRange mr{};
            mr.sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE;
            mr.memory = b.mem;
            mr.offset = 0;
            mr.size = VK_WHOLE_SIZE;
            vkInvalidateMappedMemoryRanges_(device_, 1, &mr);
        }
    }

    uint32_t findMemType(uint32_t typeBits, BufMemKind kind, bool& outCoherent) const {
        auto search = [&](VkMemoryPropertyFlags req) -> uint32_t {
            for (uint32_t i = 0; i < memProps_.memoryTypeCount; ++i) {
                if ((typeBits & (1u << i)) && ((memProps_.memoryTypes[i].propertyFlags & req) == req)) {
                    outCoherent = ((memProps_.memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) != 0);
                    return i;
                }
            }
            return UINT32_MAX;
        };

        if (kind == BufMemKind::DeviceLocal) {
            // Pure GPU-local memory (zero CPU cache snooping!)
            for (uint32_t i = 0; i < memProps_.memoryTypeCount; ++i) {
                VkMemoryPropertyFlags f = memProps_.memoryTypes[i].propertyFlags;
                if ((typeBits & (1u << i)) && (f & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT) && !(f & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)) {
                    outCoherent = false;
                    return i;
                }
            }
            uint32_t idx = search(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
            if (idx != UINT32_MAX) return idx;
            return search(0);
        }

        if (kind == BufMemKind::HostCachedRead) {
            // CPU-cached readback (5-10x faster memcpy on ARM64!)
            uint32_t idx = search(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
            if (idx != UINT32_MAX) return idx;
            idx = search(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
            if (idx != UINT32_MAX) return idx;
            return search(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        }

        // HostWrite: prefer DEVICE_LOCAL + HOST_VISIBLE + HOST_COHERENT (mobile unified RAM zero-copy!)
        uint32_t idx = search(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        if (idx != UINT32_MAX) return idx;
        idx = search(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        if (idx != UINT32_MAX) return idx;
        return search(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT);
    }

    bool ensureBuffer(GpuBuf& b, VkDeviceSize reqBytes, VkBufferUsageFlags usage, BufMemKind kind, bool& resized) {
        if (b.buf != VK_NULL_HANDLE && b.capacity >= reqBytes) return true;
        destroyBuffer(b);
        VkDeviceSize allocSize = std::max<VkDeviceSize>(reqBytes, 65536u);
        VkBufferCreateInfo bci{};
        bci.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
        bci.size = allocSize;
        bci.usage = usage;
        bci.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        if (vkCreateBuffer_(device_, &bci, nullptr, &b.buf) != VK_SUCCESS) return false;

        VkMemoryRequirements mr{};
        vkGetBufferMemoryRequirements_(device_, b.buf, &mr);
        bool isCoh = true;
        uint32_t memIdx = findMemType(mr.memoryTypeBits, kind, isCoh);
        if (memIdx == UINT32_MAX) { destroyBuffer(b); return false; }

        VkMemoryAllocateInfo mai{};
        mai.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
        mai.allocationSize = mr.size;
        mai.memoryTypeIndex = memIdx;
        if (vkAllocateMemory_(device_, &mai, nullptr, &b.mem) != VK_SUCCESS) { destroyBuffer(b); return false; }
        if (vkBindBufferMemory_(device_, b.buf, b.mem, 0) != VK_SUCCESS) { destroyBuffer(b); return false; }
        if (kind != BufMemKind::DeviceLocal) {
            if (vkMapMemory_(device_, b.mem, 0, allocSize, 0, &b.mapped) != VK_SUCCESS) { destroyBuffer(b); return false; }
        }
        b.capacity = allocSize;
        b.memFlags = memProps_.memoryTypes[memIdx].propertyFlags;
        b.isCoherent = isCoh;
        resized = true;
        return true;
    }

    bool createComputePipe(const uint32_t* code, size_t codeBytes, VkPipelineLayout layout, VkShaderModule& mod, VkPipeline& pipe) {
        VkShaderModuleCreateInfo smci{};
        smci.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
        smci.codeSize = codeBytes;
        smci.pCode = code;
        if (vkCreateShaderModule_(device_, &smci, nullptr, &mod) != VK_SUCCESS) return false;

        VkComputePipelineCreateInfo cpci{};
        cpci.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
        cpci.layout = layout;
        cpci.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        cpci.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
        cpci.stage.module = mod;
        cpci.stage.pName = "main";
        return vkCreateComputePipelines_(device_, VK_NULL_HANDLE, 1, &cpci, nullptr, &pipe) == VK_SUCCESS;
    }

    bool initLocked() {
        lib_ = dlopen("libvulkan.so", RTLD_NOW | RTLD_LOCAL);
        if (!lib_) lib_ = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
        if (!lib_) return false;

        auto getInstProc = reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(lib_, "vkGetInstanceProcAddr"));
        if (!getInstProc) return false;
        auto vkCreateInstance = reinterpret_cast<PFN_vkCreateInstance>(getInstProc(nullptr, "vkCreateInstance"));
        if (!vkCreateInstance) return false;

        VkApplicationInfo ai{};
        ai.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
        ai.pApplicationName = "LumenOptics";
        ai.applicationVersion = VK_MAKE_VERSION(3, 6, 0);
        ai.pEngineName = "LumenOpticsCleanRoom";
        ai.engineVersion = VK_MAKE_VERSION(3, 6, 0);
        ai.apiVersion = VK_API_VERSION_1_1;

        VkInstanceCreateInfo ici{};
        ici.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
        ici.pApplicationInfo = &ai;
        if (vkCreateInstance(&ici, nullptr, &instance_) != VK_SUCCESS) return false;

        #define LOAD_INST(fn) fn##_ = reinterpret_cast<PFN_##fn>(getInstProc(instance_, #fn)); if (!fn##_) return false
        LOAD_INST(vkDestroyInstance);
        LOAD_INST(vkEnumeratePhysicalDevices);
        LOAD_INST(vkGetPhysicalDeviceProperties);
        LOAD_INST(vkGetPhysicalDeviceMemoryProperties);
        LOAD_INST(vkGetPhysicalDeviceQueueFamilyProperties);
        LOAD_INST(vkCreateDevice);
        LOAD_INST(vkGetDeviceProcAddr);
        #undef LOAD_INST

        uint32_t devCount = 0;
        if (vkEnumeratePhysicalDevices_(instance_, &devCount, nullptr) != VK_SUCCESS || devCount == 0) return false;
        std::vector<VkPhysicalDevice> devs(devCount);
        if (vkEnumeratePhysicalDevices_(instance_, &devCount, devs.data()) != VK_SUCCESS) return false;

        uint32_t qFamily = UINT32_MAX;
        for (auto pd : devs) {
            uint32_t qfCount = 0;
            vkGetPhysicalDeviceQueueFamilyProperties_(pd, &qfCount, nullptr);
            std::vector<VkQueueFamilyProperties> qfs(qfCount);
            vkGetPhysicalDeviceQueueFamilyProperties_(pd, &qfCount, qfs.data());
            for (uint32_t i = 0; i < qfCount; ++i) {
                if (qfs[i].queueFlags & VK_QUEUE_COMPUTE_BIT) {
                    physDev_ = pd;
                    qFamily = i;
                    break;
                }
            }
            if (physDev_ != VK_NULL_HANDLE) break;
        }
        if (physDev_ == VK_NULL_HANDLE || qFamily == UINT32_MAX) return false;

        VkPhysicalDeviceProperties props{};
        vkGetPhysicalDeviceProperties_(physDev_, &props);
        deviceName_ = props.deviceName;
        vkGetPhysicalDeviceMemoryProperties_(physDev_, &memProps_);

        float qPrio = 1.0f;
        VkDeviceQueueCreateInfo qci{};
        qci.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
        qci.queueFamilyIndex = qFamily;
        qci.queueCount = 1;
        qci.pQueuePriorities = &qPrio;

        VkDeviceCreateInfo dci{};
        dci.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
        dci.queueCreateInfoCount = 1;
        dci.pQueueCreateInfos = &qci;
        if (vkCreateDevice_(physDev_, &dci, nullptr, &device_) != VK_SUCCESS) return false;

        #define LOAD_DEV(fn) fn##_ = reinterpret_cast<PFN_##fn>(vkGetDeviceProcAddr_(device_, #fn)); if (!fn##_) return false
        LOAD_DEV(vkDestroyDevice);
        LOAD_DEV(vkDeviceWaitIdle);
        LOAD_DEV(vkGetDeviceQueue);
        LOAD_DEV(vkCreateBuffer);
        LOAD_DEV(vkDestroyBuffer);
        LOAD_DEV(vkGetBufferMemoryRequirements);
        LOAD_DEV(vkAllocateMemory);
        LOAD_DEV(vkFreeMemory);
        LOAD_DEV(vkBindBufferMemory);
        LOAD_DEV(vkMapMemory);
        LOAD_DEV(vkUnmapMemory);
        LOAD_DEV(vkFlushMappedMemoryRanges);
        LOAD_DEV(vkInvalidateMappedMemoryRanges);
        LOAD_DEV(vkCreateShaderModule);
        LOAD_DEV(vkDestroyShaderModule);
        LOAD_DEV(vkCreateDescriptorSetLayout);
        LOAD_DEV(vkDestroyDescriptorSetLayout);
        LOAD_DEV(vkCreatePipelineLayout);
        LOAD_DEV(vkDestroyPipelineLayout);
        LOAD_DEV(vkCreateComputePipelines);
        LOAD_DEV(vkDestroyPipeline);
        LOAD_DEV(vkCreateDescriptorPool);
        LOAD_DEV(vkDestroyDescriptorPool);
        LOAD_DEV(vkAllocateDescriptorSets);
        LOAD_DEV(vkUpdateDescriptorSets);
        LOAD_DEV(vkCreateCommandPool);
        LOAD_DEV(vkDestroyCommandPool);
        LOAD_DEV(vkAllocateCommandBuffers);
        LOAD_DEV(vkResetCommandBuffer);
        LOAD_DEV(vkBeginCommandBuffer);
        LOAD_DEV(vkEndCommandBuffer);
        LOAD_DEV(vkCmdBindPipeline);
        LOAD_DEV(vkCmdBindDescriptorSets);
        LOAD_DEV(vkCmdPushConstants);
        LOAD_DEV(vkCmdPipelineBarrier);
        LOAD_DEV(vkCmdFillBuffer);
        LOAD_DEV(vkCmdDispatch);
        LOAD_DEV(vkCreateFence);
        LOAD_DEV(vkDestroyFence);
        LOAD_DEV(vkResetFences);
        LOAD_DEV(vkWaitForFences);
        LOAD_DEV(vkQueueSubmit);
        #undef LOAD_DEV

        vkGetDeviceQueue_(device_, qFamily, 0, &queue_);

        // 1. Main descriptor layout (bindings 0..5) shared by GlowExtract & Film shaders
        VkDescriptorSetLayoutBinding mainBindings[6]{};
        for (uint32_t i = 0; i < 6; ++i) {
            mainBindings[i].binding = i;
            mainBindings[i].descriptorType = (i == 4) ? VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER : VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            mainBindings[i].descriptorCount = 1;
            mainBindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
        }
        VkDescriptorSetLayoutCreateInfo mainDslci{};
        mainDslci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
        mainDslci.bindingCount = 6;
        mainDslci.pBindings = mainBindings;
        if (vkCreateDescriptorSetLayout_(device_, &mainDslci, nullptr, &mainDescLayout_) != VK_SUCCESS) return false;

        VkPipelineLayoutCreateInfo mainPlci{};
        mainPlci.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
        mainPlci.setLayoutCount = 1;
        mainPlci.pSetLayouts = &mainDescLayout_;
        if (vkCreatePipelineLayout_(device_, &mainPlci, nullptr, &mainPipeLayout_) != VK_SUCCESS) return false;

        // 2. Blur descriptor layout (bindings 0..1 + 16-byte push constant)
        VkDescriptorSetLayoutBinding blurBindings[2]{};
        for (uint32_t i = 0; i < 2; ++i) {
            blurBindings[i].binding = i;
            blurBindings[i].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            blurBindings[i].descriptorCount = 1;
            blurBindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
        }
        VkDescriptorSetLayoutCreateInfo blurDslci{};
        blurDslci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
        blurDslci.bindingCount = 2;
        blurDslci.pBindings = blurBindings;
        if (vkCreateDescriptorSetLayout_(device_, &blurDslci, nullptr, &blurDescLayout_) != VK_SUCCESS) return false;

        VkPushConstantRange pcr{};
        pcr.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
        pcr.offset = 0;
        pcr.size = sizeof(BlurPush);
        VkPipelineLayoutCreateInfo blurPlci{};
        blurPlci.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
        blurPlci.setLayoutCount = 1;
        blurPlci.pSetLayouts = &blurDescLayout_;
        blurPlci.pushConstantRangeCount = 1;
        blurPlci.pPushConstantRanges = &pcr;
        if (vkCreatePipelineLayout_(device_, &blurPlci, nullptr, &blurPipeLayout_) != VK_SUCCESS) return false;

        // 3. Create all 3 compute pipelines
        if (!createComputePipe(kLumenGlowExtractSpv, sizeof(kLumenGlowExtractSpv), mainPipeLayout_, shaderGlowExtract_, pipeGlowExtract_)) return false;
        if (!createComputePipe(kLumenBlurSepSpv, sizeof(kLumenBlurSepSpv), blurPipeLayout_, shaderBlurSep_, pipeBlurSep_)) return false;
        if (!createComputePipe(kLumenFilmSpv, sizeof(kLumenFilmSpv), mainPipeLayout_, shaderFilm_, pipeFilm_)) return false;

        // 4. Descriptor pool (1 main set + 4 blur ping-pong sets = 5 sets, 13 storage + 1 uniform)
        VkDescriptorPoolSize poolSizes[2]{};
        poolSizes[0] = { VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 16 };
        poolSizes[1] = { VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 2 };
        VkDescriptorPoolCreateInfo dpci{};
        dpci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
        dpci.maxSets = 5;
        dpci.poolSizeCount = 2;
        dpci.pPoolSizes = poolSizes;
        if (vkCreateDescriptorPool_(device_, &dpci, nullptr, &descPool_) != VK_SUCCESS) return false;

        VkDescriptorSetLayout layouts[5] = {
            mainDescLayout_, blurDescLayout_, blurDescLayout_, blurDescLayout_, blurDescLayout_
        };
        VkDescriptorSet sets[5]{};
        VkDescriptorSetAllocateInfo dsai{};
        dsai.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
        dsai.descriptorPool = descPool_;
        dsai.descriptorSetCount = 5;
        dsai.pSetLayouts = layouts;
        if (vkAllocateDescriptorSets_(device_, &dsai, sets) != VK_SUCCESS) return false;
        mainDescSet_ = sets[0];
        blurDescHalToTmp_ = sets[1];
        blurDescTmpToHal_ = sets[2];
        blurDescDifToTmp_ = sets[3];
        blurDescTmpToDif_ = sets[4];

        VkCommandPoolCreateInfo cmdPci{};
        cmdPci.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
        cmdPci.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        cmdPci.queueFamilyIndex = qFamily;
        if (vkCreateCommandPool_(device_, &cmdPci, nullptr, &cmdPool_) != VK_SUCCESS) return false;

        VkCommandBufferAllocateInfo cbai{};
        cbai.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
        cbai.commandPool = cmdPool_;
        cbai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        cbai.commandBufferCount = 1;
        if (vkAllocateCommandBuffers_(device_, &cbai, &cmdBuf_) != VK_SUCCESS) return false;

        VkFenceCreateInfo fci{};
        fci.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
        if (vkCreateFence_(device_, &fci, nullptr, &fence_) != VK_SUCCESS) return false;

        return true;
    }

    std::mutex mu_;
    bool initTried_ = false;
    bool ready_ = false;
    void* lib_ = nullptr;
    std::string deviceName_ = "CPU Fallback";

    VkInstance instance_ = VK_NULL_HANDLE;
    VkPhysicalDevice physDev_ = VK_NULL_HANDLE;
    VkPhysicalDeviceMemoryProperties memProps_{};
    VkDevice device_ = VK_NULL_HANDLE;
    VkQueue queue_ = VK_NULL_HANDLE;

    VkShaderModule shaderFilm_ = VK_NULL_HANDLE;
    VkShaderModule shaderGlowExtract_ = VK_NULL_HANDLE;
    VkShaderModule shaderBlurSep_ = VK_NULL_HANDLE;
    VkDescriptorSetLayout mainDescLayout_ = VK_NULL_HANDLE;
    VkDescriptorSetLayout blurDescLayout_ = VK_NULL_HANDLE;
    VkPipelineLayout mainPipeLayout_ = VK_NULL_HANDLE;
    VkPipelineLayout blurPipeLayout_ = VK_NULL_HANDLE;
    VkPipeline pipeFilm_ = VK_NULL_HANDLE;
    VkPipeline pipeGlowExtract_ = VK_NULL_HANDLE;
    VkPipeline pipeBlurSep_ = VK_NULL_HANDLE;
    VkDescriptorPool descPool_ = VK_NULL_HANDLE;
    VkDescriptorSet mainDescSet_ = VK_NULL_HANDLE;
    VkDescriptorSet blurDescHalToTmp_ = VK_NULL_HANDLE;
    VkDescriptorSet blurDescTmpToHal_ = VK_NULL_HANDLE;
    VkDescriptorSet blurDescDifToTmp_ = VK_NULL_HANDLE;
    VkDescriptorSet blurDescTmpToDif_ = VK_NULL_HANDLE;
    VkCommandPool cmdPool_ = VK_NULL_HANDLE;
    VkCommandBuffer cmdBuf_ = VK_NULL_HANDLE;
    VkFence fence_ = VK_NULL_HANDLE;

    GpuBuf srcBuf_{}, halBuf_{}, difBuf_{}, tmpBuf_{}, dstBuf_{}, uboBuf_{}, histBuf_{};
    LumenGpuProfile lastProfile_{};
    bool descBound_ = false;
    uint64_t lastSrcFp_ = 0;
    VkDeviceSize lastSrcBytes_ = 0;

    PFN_vkDestroyInstance vkDestroyInstance_ = nullptr;
    PFN_vkEnumeratePhysicalDevices vkEnumeratePhysicalDevices_ = nullptr;
    PFN_vkGetPhysicalDeviceProperties vkGetPhysicalDeviceProperties_ = nullptr;
    PFN_vkGetPhysicalDeviceMemoryProperties vkGetPhysicalDeviceMemoryProperties_ = nullptr;
    PFN_vkGetPhysicalDeviceQueueFamilyProperties vkGetPhysicalDeviceQueueFamilyProperties_ = nullptr;
    PFN_vkCreateDevice vkCreateDevice_ = nullptr;
    PFN_vkGetDeviceProcAddr vkGetDeviceProcAddr_ = nullptr;

    PFN_vkDestroyDevice vkDestroyDevice_ = nullptr;
    PFN_vkDeviceWaitIdle vkDeviceWaitIdle_ = nullptr;
    PFN_vkGetDeviceQueue vkGetDeviceQueue_ = nullptr;
    PFN_vkCreateBuffer vkCreateBuffer_ = nullptr;
    PFN_vkDestroyBuffer vkDestroyBuffer_ = nullptr;
    PFN_vkGetBufferMemoryRequirements vkGetBufferMemoryRequirements_ = nullptr;
    PFN_vkAllocateMemory vkAllocateMemory_ = nullptr;
    PFN_vkFreeMemory vkFreeMemory_ = nullptr;
    PFN_vkBindBufferMemory vkBindBufferMemory_ = nullptr;
    PFN_vkMapMemory vkMapMemory_ = nullptr;
    PFN_vkUnmapMemory vkUnmapMemory_ = nullptr;
    PFN_vkFlushMappedMemoryRanges vkFlushMappedMemoryRanges_ = nullptr;
    PFN_vkInvalidateMappedMemoryRanges vkInvalidateMappedMemoryRanges_ = nullptr;
    PFN_vkCreateShaderModule vkCreateShaderModule_ = nullptr;
    PFN_vkDestroyShaderModule vkDestroyShaderModule_ = nullptr;
    PFN_vkCreateDescriptorSetLayout vkCreateDescriptorSetLayout_ = nullptr;
    PFN_vkDestroyDescriptorSetLayout vkDestroyDescriptorSetLayout_ = nullptr;
    PFN_vkCreatePipelineLayout vkCreatePipelineLayout_ = nullptr;
    PFN_vkDestroyPipelineLayout vkDestroyPipelineLayout_ = nullptr;
    PFN_vkCreateComputePipelines vkCreateComputePipelines_ = nullptr;
    PFN_vkDestroyPipeline vkDestroyPipeline_ = nullptr;
    PFN_vkCreateDescriptorPool vkCreateDescriptorPool_ = nullptr;
    PFN_vkDestroyDescriptorPool vkDestroyDescriptorPool_ = nullptr;
    PFN_vkAllocateDescriptorSets vkAllocateDescriptorSets_ = nullptr;
    PFN_vkUpdateDescriptorSets vkUpdateDescriptorSets_ = nullptr;
    PFN_vkCreateCommandPool vkCreateCommandPool_ = nullptr;
    PFN_vkDestroyCommandPool vkDestroyCommandPool_ = nullptr;
    PFN_vkAllocateCommandBuffers vkAllocateCommandBuffers_ = nullptr;
    PFN_vkResetCommandBuffer vkResetCommandBuffer_ = nullptr;
    PFN_vkBeginCommandBuffer vkBeginCommandBuffer_ = nullptr;
    PFN_vkEndCommandBuffer vkEndCommandBuffer_ = nullptr;
    PFN_vkCmdBindPipeline vkCmdBindPipeline_ = nullptr;
    PFN_vkCmdBindDescriptorSets vkCmdBindDescriptorSets_ = nullptr;
    PFN_vkCmdPushConstants vkCmdPushConstants_ = nullptr;
    PFN_vkCmdPipelineBarrier vkCmdPipelineBarrier_ = nullptr;
    PFN_vkCmdFillBuffer vkCmdFillBuffer_ = nullptr;
    PFN_vkCmdDispatch vkCmdDispatch_ = nullptr;
    PFN_vkCreateFence vkCreateFence_ = nullptr;
    PFN_vkDestroyFence vkDestroyFence_ = nullptr;
    PFN_vkResetFences vkResetFences_ = nullptr;
    PFN_vkWaitForFences vkWaitForFences_ = nullptr;
    PFN_vkQueueSubmit vkQueueSubmit_ = nullptr;
};

} // anonymous namespace

bool lumenVulkanIsReady() {
    return VulkanComputeEngine::instance().ensureInit();
}

const char* lumenVulkanDeviceName() {
    return VulkanComputeEngine::instance().deviceName();
}

void lumenVulkanGetLastProfile(LumenGpuProfile* outProfile) {
    VulkanComputeEngine::instance().getLastProfile(outProfile);
}

void lumenVulkanTrimBuffers() {
    VulkanComputeEngine::instance().trimBuffers();
}

bool lumenVulkanDispatchFullGpu(
    const float* srcRgb,
    uint32_t width,
    uint32_t height,
    uint32_t gw,
    uint32_t gh,
    const LumenBlurRadii& radii,
    const LumenGpuUbo& ubo,
    void* dstOut,
    uint32_t dstBytes,
    uint32_t* outHist256
) {
    return VulkanComputeEngine::instance().dispatchFullGpu(
        srcRgb, width, height, gw, gh, radii, ubo, dstOut, dstBytes, outHist256
    );
}

} // namespace lumen
