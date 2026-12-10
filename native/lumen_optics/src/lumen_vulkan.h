#ifndef LUMEN_VULKAN_H
#define LUMEN_VULKAN_H

#include <stdint.h>

namespace lumen {

// Exact std140 UBO layout mirror of shaders/lumen_film.comp
struct alignas(16) LumenGpuUbo {
    uint32_t dims[4];         // width, height, gw, gh
    uint32_t flags[4];        // inputIsLinear, needPsf, isMono, isInfrared
    uint32_t flags2[4];       // output16Bit, grainSeed, 0, 0

    float inToAp1Row0[4];
    float inToAp1Row1[4];
    float inToAp1Row2[4];

    float ap1ToOutRow0[4];
    float ap1ToOutRow1[4];
    float ap1ToOutRow2[4];

    float specMixRow0[4];
    float specMixRow1[4];
    float specMixRow2[4];

    float gainRgb[4];         // xyz = gain, w = chromaBoost
    float hdContrast[4];      // xyz = contrast*gamma, w = shoulderKnee
    float hdMidpoint[4];      // xyz = midpoint, w = halAmt
    float hdShoulder[4];      // xyz = shoulder, w = difAmt
    float dMin[4];            // xyz = dMin, w = anaAmt
    float dMax[4];            // xyz = dMax, w = grainAmp
    float shadowTint[4];      // xyz = shadowTint, w = grainColorNoise
    float highlightTint[4];   // xyz = highlightTint, w = 0
    float anaColor[4];        // xyz = anamorphicColor, w = 0
};

bool lumenVulkanIsReady();
const char* lumenVulkanDeviceName();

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
);

} // namespace lumen

#endif // LUMEN_VULKAN_H
