#ifndef LUMEN_PRESETS_H
#define LUMEN_PRESETS_H

#include "lumen_optics.h"
#include "lumen_colorimetry.h"
#include <cstring>

namespace lumen {

// Clean-Room Parametric Optical Profile:
// Every profile is defined by compact physical optics parameters (NOT copied LUT arrays):
//   - Spectral channel sensitivity & white-balance tint matrix (AP1 working space)
//   - 5-parameter Logistic H&D characteristic curve per C/M/Y emulsion layer
//   - DIR interlayer chemical inhibition matrix (color separation & purity)
//   - Shadow/Highlight spectral dye split (Beer-Lambert base tint)
//   - Optical PSF parameters (Fresnel halation, Mie diffusion mist, horizontal anamorphic streak)
//   - Stochastic grain amplitude & roughness
struct OpticalProfile {
    LumenPresetInfo info;

    // Stage 1: Spectral sensitivity & color balance (applied in linear AP1)
    float wbGain[3];         // R, G, B linear exposure gain
    float spectralMix[3][3]; // 3x3 spectral emulsion cross-talk / sensitivity matrix

    // Stage 2: 5-parameter Logistic H&D curve per channel (log10 exposure domain)
    float hdContrast[3];     // Slope k (contrast / gamma per layer)
    float hdMidpoint[3];     // E0 log10 exposure midpoint
    float hdShoulder[3];     // Asymmetry nu (>1 softer highlights, <1 crisper highlights)
    float dMin[3];           // Base fog / highlight lift
    float dMax[3];           // Deepest black density floor (shadow richness)

    // Stage 2b: DIR Coupler / Chemical Saturation & Split-Toning
    float chromaBoost;       // Perceptual chroma multiplier (0.0 = pure monochrome!)
    float shadowTint[3];     // Subtle base tint in deep shadows (linear AP1 offset)
    float highlightTint[3];  // Subtle paper-white warmth/coolness tint

    // Stage 3: Optical PSF (Fresnel Halation + Mie Mist Diffusion + Anamorphic Flare)
    float halationStrength;
    float halationThreshold;
    float halationColor[3];  // Spectral color of back-reflected halation
    float halationRadiusPct; // % of image short edge

    float diffusionStrength;
    float diffusionRadiusPct;
    float anamorphicStrength;// >0 adds horizontal blue/gold cinema streak!
    float anamorphicColor[3];

    // Stage 4: Stochastic Grain & Tone
    float grainStrength;
    float grainColorNoise;   // 0.0 = silver monochrome grain, 0.35 = color dye cloud grain
    float shoulderKnee;      // Perceptual highlight roll-off knee (0.55 .. 0.85)
    int32_t isMonochrome;
    int32_t isInfrared;      // 1 = 720nm Wood-effect IR foliage bright + sky dark
};

static const OpticalProfile kProfiles[] = {
    // 1. SIGNATURE ORIGINAL: 东方青瓷 · 江南烟雨 (Celadon Mist)
    {
        { "celadon_mist", "东方青瓷 · 烟雨", "自研原创", "ISO 160", 0xFF2FA36B, 1 },
        { 0.94f, 1.03f, 1.05f },
        {
            {  0.94f,  0.07f, -0.01f },
            { -0.02f,  1.04f, -0.02f },
            { -0.03f,  0.10f,  0.93f }
        },
        { 1.18f, 1.22f, 1.20f },
        { -0.10f, -0.12f, -0.10f },
        { 1.28f, 1.25f, 1.32f },
        { 0.018f, 0.024f, 0.028f },
        { 0.96f, 0.98f, 0.99f },
        0.92f,
        { -0.008f, 0.010f, 0.014f },
        { 0.014f, 0.010f, -0.004f },
        0.22f, 0.82f, { 0.85f, 0.98f, 0.92f }, 0.018f,
        0.28f, 0.024f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.22f, 0.20f, 0.68f, 0, 0
    },

    // 2. SIGNATURE ORIGINAL: 晨光暖调人像 (Amber Portrait)
    {
        { "amber_portrait", "晨光暖调人像", "自研原创", "ISO 200", 0xFFE59A3C, 1 },
        { 1.07f, 1.01f, 0.91f },
        {
            {  1.04f,  0.02f, -0.06f },
            {  0.03f,  0.99f, -0.02f },
            { -0.02f,  0.05f,  0.97f }
        },
        { 1.12f, 1.15f, 1.10f },
        { -0.14f, -0.13f, -0.10f },
        { 1.35f, 1.32f, 1.28f },
        { 0.024f, 0.018f, 0.012f },
        { 0.98f, 0.97f, 0.95f },
        0.98f,
        { 0.012f, 0.004f, -0.006f },
        { 0.022f, 0.012f, -0.010f },
        0.34f, 0.78f, { 1.00f, 0.52f, 0.16f }, 0.022f,
        0.22f, 0.020f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.24f, 0.25f, 0.66f, 0, 0
    },

    // 3. SIGNATURE ORIGINAL: 赛博霓虹光晕 (Chromatic Halation)
    {
        { "chromatic_halation", "赛博霓虹光晕", "自研原创", "ISO 800T", 0xFFE11D48, 1 },
        { 0.88f, 1.02f, 1.18f },
        {
            {  1.08f, -0.05f, -0.03f },
            { -0.04f,  1.05f, -0.01f },
            { -0.06f,  0.08f,  0.98f }
        },
        { 1.32f, 1.28f, 1.34f },
        { -0.12f, -0.12f, -0.15f },
        { 1.15f, 1.18f, 1.22f },
        { 0.010f, 0.018f, 0.026f },
        { 0.99f, 0.99f, 1.00f },
        1.16f,
        { -0.014f, 0.008f, 0.020f },
        { 0.018f, 0.004f, 0.010f },
        0.85f, 0.68f, { 1.00f, 0.22f, 0.08f }, 0.030f,
        0.24f, 0.018f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.42f, 0.35f, 0.70f, 0, 0
    },

    // 4. SIGNATURE ORIGINAL: 徕卡极简银盐 (Monochrom Silver)
    {
        { "monochrom_silver", "徕卡极简银盐", "自研原创", "ISO 400", 0xFFCBD5E1, 1 },
        { 1.12f, 1.00f, 0.82f },
        {
            { 1.0f, 0.0f, 0.0f },
            { 0.0f, 1.0f, 0.0f },
            { 0.0f, 0.0f, 1.0f }
        },
        { 1.42f, 1.42f, 1.42f },
        { -0.11f, -0.11f, -0.11f },
        { 1.18f, 1.18f, 1.18f },
        { 0.014f, 0.014f, 0.015f },
        { 0.99f, 0.99f, 0.99f },
        0.0f,
        { 0.002f, 0.002f, 0.004f },
        { 0.006f, 0.005f, 0.002f },
        0.24f, 0.80f, { 0.95f, 0.95f, 0.95f }, 0.016f,
        0.10f, 0.015f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.38f, 0.0f, 0.72f, 1, 0
    },

    // 5. SIGNATURE ORIGINAL: 变形宽银幕电影 (Anamorphic Cinema)
    {
        { "anamorphic_cinema", "变形宽银幕电影", "自研原创", "ISO 500T", 0xFF38BDF8, 1 },
        { 0.96f, 1.02f, 1.06f },
        {
            {  1.06f, -0.02f, -0.04f },
            { -0.02f,  1.02f,  0.00f },
            { -0.05f,  0.07f,  0.98f }
        },
        { 1.24f, 1.22f, 1.26f },
        { -0.13f, -0.12f, -0.13f },
        { 1.32f, 1.30f, 1.28f },
        { 0.022f, 0.028f, 0.034f },
        { 0.97f, 0.98f, 0.99f },
        1.06f,
        { -0.012f, 0.008f, 0.018f },
        { 0.024f, 0.014f, -0.006f },
        0.38f, 0.76f, { 1.00f, 0.42f, 0.14f }, 0.022f,
        0.18f, 0.018f,
        0.65f, { 0.30f, 0.68f, 1.00f },
        0.30f, 0.25f, 0.68f, 0, 0
    },

    // 6. PUBLIC-DATA CALIBRATED: Lumen 经典彩负 400 (E-4040 Soft-Shoulder Portrait Model)
    {
        { "lumen_portrait_400", "Lumen 彩负 400", "公开数据标定", "ISO 400", 0xFFF59E0B, 0 },
        { 1.03f, 1.00f, 0.96f },
        {
            {  1.02f,  0.01f, -0.03f },
            {  0.01f,  1.00f, -0.01f },
            { -0.01f,  0.03f,  0.98f }
        },
        { 1.15f, 1.16f, 1.14f },
        { -0.15f, -0.15f, -0.14f },
        { 1.40f, 1.38f, 1.36f },
        { 0.020f, 0.019f, 0.018f },
        { 0.97f, 0.97f, 0.97f },
        0.96f,
        { 0.006f, 0.004f, 0.002f },
        { 0.014f, 0.009f, -0.004f },
        0.26f, 0.80f, { 1.00f, 0.38f, 0.12f }, 0.018f,
        0.08f, 0.014f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.28f, 0.26f, 0.64f, 0, 0
    },

    // 7. PUBLIC-DATA CALIBRATED: Lumen 风光反转 50 (RVP50 Vivid Slide Model)
    {
        { "lumen_vivid_50", "Lumen 反转 50", "公开数据标定", "ISO 50", 0xFF10B981, 0 },
        { 1.04f, 1.01f, 0.98f },
        {
            {  1.12f, -0.08f, -0.04f },
            { -0.05f,  1.10f, -0.05f },
            { -0.03f, -0.06f,  1.09f }
        },
        { 1.48f, 1.50f, 1.46f },
        { -0.09f, -0.10f, -0.09f },
        { 1.10f, 1.12f, 1.10f },
        { 0.006f, 0.005f, 0.008f },
        { 0.995f, 0.995f, 0.995f },
        1.28f,
        { 0.004f, -0.004f, 0.010f },
        { 0.008f, -0.002f, 0.004f },
        0.16f, 0.86f, { 1.00f, 0.34f, 0.14f }, 0.014f,
        0.04f, 0.012f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.14f, 0.16f, 0.76f, 0, 0
    },

    // 8. PUBLIC-DATA CALIBRATED: Lumen 阳光街拍 200 (Consumer Warm C-41 Model)
    {
        { "lumen_gold_200", "Lumen 阳光 200", "公开数据标定", "ISO 200", 0xFFEAB308, 0 },
        { 1.08f, 1.02f, 0.89f },
        {
            {  1.07f,  0.01f, -0.08f },
            {  0.02f,  1.01f, -0.03f },
            { -0.04f,  0.02f,  1.02f }
        },
        { 1.28f, 1.26f, 1.24f },
        { -0.13f, -0.12f, -0.10f },
        { 1.24f, 1.22f, 1.22f },
        { 0.018f, 0.015f, 0.010f },
        { 0.98f, 0.98f, 0.97f },
        1.10f,
        { 0.010f, 0.006f, -0.008f },
        { 0.024f, 0.016f, -0.014f },
        0.32f, 0.78f, { 1.00f, 0.44f, 0.10f }, 0.020f,
        0.08f, 0.014f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.30f, 0.28f, 0.68f, 0, 0
    },

    // 9. PUBLIC-DATA CALIBRATED: Lumen 纪实黑白 400 (F-4017 Panchromatic B&W Model)
    {
        { "lumen_trix_400", "Lumen 纪实黑白 400", "公开数据标定", "ISO 400", 0xFF94A3B8, 0 },
        { 1.05f, 1.00f, 0.92f },
        {
            { 1.0f, 0.0f, 0.0f },
            { 0.0f, 1.0f, 0.0f },
            { 0.0f, 0.0f, 1.0f }
        },
        { 1.54f, 1.54f, 1.54f },
        { -0.12f, -0.12f, -0.12f },
        { 1.12f, 1.12f, 1.12f },
        { 0.018f, 0.018f, 0.018f },
        { 0.995f, 0.995f, 0.995f },
        0.0f,
        { 0.0f, 0.0f, 0.0f },
        { 0.004f, 0.003f, 0.001f },
        0.20f, 0.82f, { 0.96f, 0.96f, 0.96f }, 0.016f,
        0.06f, 0.012f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.52f, 0.0f, 0.74f, 1, 0
    },

    // 10. SIGNATURE ORIGINAL: Lumen 红外 720nm (Wood Effect Surreal IR)
    {
        { "lumen_infrared_720", "红外 720nm (木效应)", "自研原创", "IR 720", 0xFFC084FC, 1 },
        { 1.00f, 1.00f, 1.00f },
        {
            { 1.0f, 0.0f, 0.0f },
            { 0.0f, 1.0f, 0.0f },
            { 0.0f, 0.0f, 1.0f }
        },
        { 1.62f, 1.62f, 1.62f },
        { -0.14f, -0.14f, -0.14f },
        { 1.15f, 1.15f, 1.15f },
        { 0.010f, 0.010f, 0.012f },
        { 0.995f, 0.995f, 0.995f },
        0.0f,
        { 0.002f, 0.001f, 0.006f },
        { 0.010f, 0.008f, 0.012f },
        0.55f, 0.70f, { 1.00f, 0.92f, 0.98f }, 0.026f,
        0.34f, 0.022f,
        0.0f, { 0.0f, 0.0f, 0.0f },
        0.44f, 0.0f, 0.76f, 1, 1
    }
};

static constexpr uint32_t kProfileCount = static_cast<uint32_t>(sizeof(kProfiles) / sizeof(kProfiles[0]));

static inline const OpticalProfile& findProfile(const char* id) {
    if (id && id[0] != '\0') {
        for (uint32_t i = 0; i < kProfileCount; ++i) {
            if (std::strcmp(kProfiles[i].info.id, id) == 0) {
                return kProfiles[i];
            }
        }
    }
    return kProfiles[0];
}

} // namespace lumen

#endif // LUMEN_PRESETS_H
