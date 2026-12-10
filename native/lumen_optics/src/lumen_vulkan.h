#ifndef LUMEN_VULKAN_H
#define LUMEN_VULKAN_H

#include <stdint.h>

#include "lumen_optics.h"

namespace lumen {

// Exact std140 UBO layout mirror of shaders/lumen_film.comp & lumen_glow_extract.comp
struct alignas(16) LumenGpuUbo {
    uint32_t dims[4];         // width, height, gw, gh
    uint32_t flags[4];        // inputIsLinear, needPsf, isMono, isInfrared
    uint32_t flags2[4];       // output16Bit, grainSeed, computeHist, 0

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
    float hdMidpoint[4];      // xyz = (midpoint - 0.56) * log2(10), w = halAmt
    float hdShoulder[4];      // xyz = shoulder, w = difAmt
    float dMin[4];            // xyz = dMin * 0.12 (dBase), w = anaAmt
    float dMax[4];            // xyz = dMax - dBase (span), w = grainAmp
    float shadowTint[4];      // xyz = shadowTint, w = grainColorNoise
    float highlightTint[4];   // xyz = highlightTint, w = halThreshold
    float anaColor[4];        // xyz = anamorphicColor, w = 0
    float halColor[4];        // xyz = halationColor, w = 0
    float rawGain[4];         // xyz = expGain * wratten (pre-WB for glow extract), w = 0
    float localCtrl0[4];      // x = skyEv, y = skyHorizon, z = subjectEv, w = brushCount
    float localCtrl1[4];      // x = subjectCx, y = subjectCy, z = localActive (0/1), w = 0
    float localBrushes[64][4];// [nx, ny, invRadSq, evDelta]
};

struct LumenBlurRadii {
    int32_t halRadius;
    int32_t difRx;
    int32_t difRy;
};

bool lumenVulkanIsReady();
const char* lumenVulkanDeviceName();
void lumenVulkanGetLastProfile(LumenGpuProfile* outProfile);
void lumenVulkanTrimBuffers();

// 100% GPU-Resident 4-Pass Single-CommandBuffer Vulkan 1.3 Compute Dispatch:
//   Pass 1: Quarter-res glow extract on GPU (zero CPU downsample/powf)
//   Pass 2: Separable horizontal + vertical blur on GPU for Halation & Diffusion/Anamorphic
//   Pass 3: Vectorized exp2/log2 Optical Emulsion + Grain + Gamut Compress + Shared-Mem Histogram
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
    uint32_t* outHist256 // optional: [0..63]=Luma, [64..127]=R, [128..191]=G, [192..255]=B (normalized 0..1000)
);

} // namespace lumen

#endif // LUMEN_VULKAN_H
