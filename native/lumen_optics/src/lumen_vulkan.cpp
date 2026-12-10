#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>

#include "lumen_vulkan.h"
#include "lumen_film_spv.h"

#include <algorithm>
#include <cstring>
#include <dlfcn.h>
#include <mutex>
#include <string>
#include <vector>

namespace lumen {

namespace {

struct GpuBuf {
    VkBuffer buf = VK_NULL_HANDLE;
    VkDeviceMemory mem = VK_NULL_HANDLE;
    void* mapped = nullptr;
    VkDeviceSize capacity = 0;
};

class VulkanComputeEngine {
public:
    static VulkanComputeEngine& instance() {
        static VulkanComputeEngine inst;
        return inst;
    }

    bool ensureInit() {
        std::lock_guard<std::mutex> lk(mu_);
        if (initTried_) {
            return ready_;
        }
        initTried_ = true;
        ready_ = initLocked();
        return ready_;
    }

    const char* deviceName() {
        ensureInit();
        return deviceName_.c_str();
    }

    bool dispatch(
        const float* srcRgb,
        uint32_t width,
        uint32_t height,
        const float* halRgb,
        const float* difRgb,
        uint32_t gw,
        uint32_t gh,
        const LumenGpuUbo& ubo,
        void* dstOut,
        uint32_t dstBytes
    ) {
        if (!ensureInit()) {
            return false;
        }
        std::lock_guard<std::mutex> lk(mu_);
        if (!ready_) {
            return false;
        }

        const VkDeviceSize srcBytes = static_cast<VkDeviceSize>(width) * height * 3u * sizeof(float);
        const VkDeviceSize glowBytes = std::max<VkDeviceSize>(
            64u, static_cast<VkDeviceSize>(std::max(1u, gw)) * std::max(1u, gh) * 3u * sizeof(float)
        );
        const VkDeviceSize dstReq = static_cast<VkDeviceSize>(dstBytes);

        bool needUpdateDesc = false;
        if (!ensureBuffer(srcBuf_, srcBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, needUpdateDesc)) return false;
        if (!ensureBuffer(halBuf_, glowBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, needUpdateDesc)) return false;
        if (!ensureBuffer(difBuf_, glowBytes, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, needUpdateDesc)) return false;
        if (!ensureBuffer(dstBuf_, dstReq, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, needUpdateDesc)) return false;
        if (!ensureBuffer(uboBuf_, sizeof(LumenGpuUbo), VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT, needUpdateDesc)) return false;

        if (needUpdateDesc || !descBound_) {
            VkDescriptorBufferInfo bi[5]{};
            bi[0] = { srcBuf_.buf, 0, srcBuf_.capacity };
            bi[1] = { halBuf_.buf, 0, halBuf_.capacity };
            bi[2] = { difBuf_.buf, 0, difBuf_.capacity };
            bi[3] = { dstBuf_.buf, 0, dstBuf_.capacity };
            bi[4] = { uboBuf_.buf, 0, sizeof(LumenGpuUbo) };

            VkWriteDescriptorSet writes[5]{};
            for (int i = 0; i < 5; ++i) {
                writes[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
                writes[i].dstSet = descSet_;
                writes[i].dstBinding = static_cast<uint32_t>(i);
                writes[i].descriptorCount = 1;
                writes[i].descriptorType = (i == 4) ? VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER : VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
                writes[i].pBufferInfo = &bi[i];
            }
            vkUpdateDescriptorSets_(device_, 5, writes, 0, nullptr);
            descBound_ = true;
        }

        // Fast source fingerprint to skip redundant full-frame memcpy when dragging sliders on same photo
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
        if (fp != lastSrcFp_ || srcBytes != lastSrcBytes_ || needUpdateDesc) {
            std::memcpy(srcBuf_.mapped, srcRgb, static_cast<size_t>(srcBytes));
            lastSrcFp_ = fp;
            lastSrcBytes_ = srcBytes;
        }

        if (halRgb && gw > 0 && gh > 0) {
            std::memcpy(halBuf_.mapped, halRgb, static_cast<size_t>(gw) * gh * 3u * sizeof(float));
        }
        if (difRgb && gw > 0 && gh > 0) {
            std::memcpy(difBuf_.mapped, difRgb, static_cast<size_t>(gw) * gh * 3u * sizeof(float));
        }
        std::memcpy(uboBuf_.mapped, &ubo, sizeof(LumenGpuUbo));

        vkResetCommandBuffer_(cmdBuf_, 0);
        VkCommandBufferBeginInfo biCmd{};
        biCmd.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
        biCmd.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        if (vkBeginCommandBuffer_(cmdBuf_, &biCmd) != VK_SUCCESS) return false;

        vkCmdBindPipeline_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline_);
        vkCmdBindDescriptorSets_(cmdBuf_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeLayout_, 0, 1, &descSet_, 0, nullptr);
        const uint32_t gx = (width + 15u) / 16u;
        const uint32_t gy = (height + 15u) / 16u;
        vkCmdDispatch_(cmdBuf_, gx, gy, 1u);

        if (vkEndCommandBuffer_(cmdBuf_) != VK_SUCCESS) return false;

        vkResetFences_(device_, 1, &fence_);
        VkSubmitInfo si{};
        si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
        si.commandBufferCount = 1;
        si.pCommandBuffers = &cmdBuf_;
        if (vkQueueSubmit_(queue_, 1, &si, fence_) != VK_SUCCESS) return false;

        // 5-second timeout safety
        if (vkWaitForFences_(device_, 1, &fence_, VK_TRUE, 5000000000ULL) != VK_SUCCESS) {
            return false;
        }

        std::memcpy(dstOut, dstBuf_.mapped, static_cast<size_t>(dstReq));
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
            destroyBuffer(dstBuf_);
            destroyBuffer(uboBuf_);
            if (fence_ != VK_NULL_HANDLE) vkDestroyFence_(device_, fence_, nullptr);
            if (cmdPool_ != VK_NULL_HANDLE) vkDestroyCommandPool_(device_, cmdPool_, nullptr);
            if (descPool_ != VK_NULL_HANDLE) vkDestroyDescriptorPool_(device_, descPool_, nullptr);
            if (pipeline_ != VK_NULL_HANDLE) vkDestroyPipeline_(device_, pipeline_, nullptr);
            if (pipeLayout_ != VK_NULL_HANDLE) vkDestroyPipelineLayout_(device_, pipeLayout_, nullptr);
            if (descLayout_ != VK_NULL_HANDLE) vkDestroyDescriptorSetLayout_(device_, descLayout_, nullptr);
            if (shaderMod_ != VK_NULL_HANDLE) vkDestroyShaderModule_(device_, shaderMod_, nullptr);
            vkDestroyDevice_(device_, nullptr);
        }
        if (instance_ != VK_NULL_HANDLE) {
            vkDestroyInstance_(instance_, nullptr);
        }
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

    uint32_t findHostCoherentMemType(uint32_t typeBits) const {
        const VkMemoryPropertyFlags want = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        // Prefer HOST_VISIBLE | HOST_COHERENT | HOST_CACHED when available for fast CPU readback on unified mobile RAM!
        const VkMemoryPropertyFlags preferCached = want | VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
        for (uint32_t i = 0; i < memProps_.memoryTypeCount; ++i) {
            if ((typeBits & (1u << i)) && ((memProps_.memoryTypes[i].propertyFlags & preferCached) == preferCached)) {
                return i;
            }
        }
        for (uint32_t i = 0; i < memProps_.memoryTypeCount; ++i) {
            if ((typeBits & (1u << i)) && ((memProps_.memoryTypes[i].propertyFlags & want) == want)) {
                return i;
            }
        }
        return UINT32_MAX;
    }

    bool ensureBuffer(GpuBuf& b, VkDeviceSize reqBytes, VkBufferUsageFlags usage, bool& resized) {
        if (b.buf != VK_NULL_HANDLE && b.capacity >= reqBytes) {
            return true;
        }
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
        uint32_t memIdx = findHostCoherentMemType(mr.memoryTypeBits);
        if (memIdx == UINT32_MAX) {
            destroyBuffer(b);
            return false;
        }
        VkMemoryAllocateInfo mai{};
        mai.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
        mai.allocationSize = mr.size;
        mai.memoryTypeIndex = memIdx;
        if (vkAllocateMemory_(device_, &mai, nullptr, &b.mem) != VK_SUCCESS) {
            destroyBuffer(b);
            return false;
        }
        if (vkBindBufferMemory_(device_, b.buf, b.mem, 0) != VK_SUCCESS) {
            destroyBuffer(b);
            return false;
        }
        if (vkMapMemory_(device_, b.mem, 0, allocSize, 0, &b.mapped) != VK_SUCCESS) {
            destroyBuffer(b);
            return false;
        }
        b.capacity = allocSize;
        resized = true;
        return true;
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
        ai.applicationVersion = VK_MAKE_VERSION(3, 2, 0);
        ai.pEngineName = "LumenOpticsCleanRoom";
        ai.engineVersion = VK_MAKE_VERSION(3, 2, 0);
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
        LOAD_DEV(vkCmdDispatch);
        LOAD_DEV(vkCreateFence);
        LOAD_DEV(vkDestroyFence);
        LOAD_DEV(vkResetFences);
        LOAD_DEV(vkWaitForFences);
        LOAD_DEV(vkQueueSubmit);
        #undef LOAD_DEV

        vkGetDeviceQueue_(device_, qFamily, 0, &queue_);

        VkShaderModuleCreateInfo smci{};
        smci.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
        smci.codeSize = sizeof(kLumenFilmSpv);
        smci.pCode = kLumenFilmSpv;
        if (vkCreateShaderModule_(device_, &smci, nullptr, &shaderMod_) != VK_SUCCESS) return false;

        VkDescriptorSetLayoutBinding bindings[5]{};
        for (uint32_t i = 0; i < 5; ++i) {
            bindings[i].binding = i;
            bindings[i].descriptorType = (i == 4) ? VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER : VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            bindings[i].descriptorCount = 1;
            bindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
        }
        VkDescriptorSetLayoutCreateInfo dslci{};
        dslci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
        dslci.bindingCount = 5;
        dslci.pBindings = bindings;
        if (vkCreateDescriptorSetLayout_(device_, &dslci, nullptr, &descLayout_) != VK_SUCCESS) return false;

        VkPipelineLayoutCreateInfo plci{};
        plci.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
        plci.setLayoutCount = 1;
        plci.pSetLayouts = &descLayout_;
        if (vkCreatePipelineLayout_(device_, &plci, nullptr, &pipeLayout_) != VK_SUCCESS) return false;

        VkComputePipelineCreateInfo cpci{};
        cpci.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
        cpci.layout = pipeLayout_;
        cpci.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        cpci.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
        cpci.stage.module = shaderMod_;
        cpci.stage.pName = "main";
        if (vkCreateComputePipelines_(device_, VK_NULL_HANDLE, 1, &cpci, nullptr, &pipeline_) != VK_SUCCESS) return false;

        VkDescriptorPoolSize poolSizes[2]{};
        poolSizes[0] = { VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 4 };
        poolSizes[1] = { VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 1 };
        VkDescriptorPoolCreateInfo dpci{};
        dpci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
        dpci.maxSets = 1;
        dpci.poolSizeCount = 2;
        dpci.pPoolSizes = poolSizes;
        if (vkCreateDescriptorPool_(device_, &dpci, nullptr, &descPool_) != VK_SUCCESS) return false;

        VkDescriptorSetAllocateInfo dsai{};
        dsai.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
        dsai.descriptorPool = descPool_;
        dsai.descriptorSetCount = 1;
        dsai.pSetLayouts = &descLayout_;
        if (vkAllocateDescriptorSets_(device_, &dsai, &descSet_) != VK_SUCCESS) return false;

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
    VkShaderModule shaderMod_ = VK_NULL_HANDLE;
    VkDescriptorSetLayout descLayout_ = VK_NULL_HANDLE;
    VkPipelineLayout pipeLayout_ = VK_NULL_HANDLE;
    VkPipeline pipeline_ = VK_NULL_HANDLE;
    VkDescriptorPool descPool_ = VK_NULL_HANDLE;
    VkDescriptorSet descSet_ = VK_NULL_HANDLE;
    VkCommandPool cmdPool_ = VK_NULL_HANDLE;
    VkCommandBuffer cmdBuf_ = VK_NULL_HANDLE;
    VkFence fence_ = VK_NULL_HANDLE;

    GpuBuf srcBuf_{}, halBuf_{}, difBuf_{}, dstBuf_{}, uboBuf_{};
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

bool lumenVulkanDispatch(
    const float* srcRgb,
    uint32_t width,
    uint32_t height,
    const float* halRgb,
    const float* difRgb,
    uint32_t gw,
    uint32_t gh,
    const LumenGpuUbo& ubo,
    void* dstOut,
    uint32_t dstBytes
) {
    return VulkanComputeEngine::instance().dispatch(
        srcRgb, width, height, halRgb, difRgb, gw, gh, ubo, dstOut, dstBytes
    );
}

} // namespace lumen
