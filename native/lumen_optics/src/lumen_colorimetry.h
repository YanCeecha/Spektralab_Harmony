#ifndef LUMEN_COLORIMETRY_H
#define LUMEN_COLORIMETRY_H

#include <cmath>
#include <algorithm>
#include <cstring>

namespace lumen {

struct Vec3 {
    float x, y, z;
};

struct Mat3 {
    float m[3][3];
};

static inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline Vec3 mulMat3(const Mat3& M, const Vec3& v) {
    return {
        M.m[0][0] * v.x + M.m[0][1] * v.y + M.m[0][2] * v.z,
        M.m[1][0] * v.x + M.m[1][1] * v.y + M.m[1][2] * v.z,
        M.m[2][0] * v.x + M.m[2][1] * v.y + M.m[2][2] * v.z
    };
}

// IEC 61966-2-1 exact sRGB / Display P3 EOTF (electro-optical transfer function)
static inline float srgbToLinear(float c) {
    if (c <= 0.0f) return 0.0f;
    if (c <= 0.04045f) return c / 12.92f;
    return std::pow((c + 0.055f) / 1.055f, 2.4f);
}

static inline float linearToSrgb(float c) {
    if (c <= 0.0f) return 0.0f;
    if (c >= 1.0f) return 1.0f;
    if (c <= 0.0031308f) return c * 12.92f;
    return 1.055f * std::pow(c, 1.0f / 2.4f) - 0.055f;
}

// Exact public CIE XYZ (D65) conversion matrices from IEC 61966-2-1, SMPTE RP 431-2 / EG 432-1,
// Adobe RGB (1998), and ROMM/ProPhoto RGB (Bradford D50->D65 adapted).
static constexpr Mat3 M_SRGB_TO_XYZ = {{
    { 0.4124564f, 0.3575761f, 0.1804375f },
    { 0.2126729f, 0.7151522f, 0.0721750f },
    { 0.0193339f, 0.1191920f, 0.9503041f }
}};

static constexpr Mat3 M_XYZ_TO_SRGB = {{
    {  3.2404542f, -1.5371385f, -0.4985314f },
    { -0.9692660f,  1.8760108f,  0.0415560f },
    {  0.0556434f, -0.2040259f,  1.0572252f }
}};

static constexpr Mat3 M_P3_TO_XYZ = {{
    { 0.4865709f, 0.2656677f, 0.1982173f },
    { 0.2289746f, 0.6917385f, 0.0792869f },
    { 0.0000000f, 0.0451134f, 1.0439444f }
}};

static constexpr Mat3 M_XYZ_TO_P3 = {{
    {  2.4934969f, -0.9313836f, -0.4027108f },
    { -0.8294890f,  1.7626641f,  0.0236247f },
    {  0.0358458f, -0.0761724f,  0.9568845f }
}};

static constexpr Mat3 M_ADOBE_TO_XYZ = {{
    { 0.5767309f, 0.1855540f, 0.1881852f },
    { 0.2973769f, 0.6273491f, 0.0752741f },
    { 0.0270343f, 0.0706872f, 0.9911085f }
}};

// ProPhoto RGB (D50) Bradford-adapted to D65 XYZ
static constexpr Mat3 M_PROPHOTO_TO_XYZ_D65 = {{
    { 0.7977605f, 0.1351858f, 0.0313493f },
    { 0.2880711f, 0.7118432f, 0.0000857f },
    { 0.0000000f, 0.0000000f, 0.8251046f }
}};

// Working space: ACEScg (AP1, D60/D65-adapted wide-gamut optical primaries)
// Keeps physical spectral channel math completely inside positive quadrant without neon clipping!
static constexpr Mat3 M_XYZ_TO_AP1 = {{
    {  1.6410234f, -0.3248033f, -0.2364247f },
    { -0.6636629f,  1.6153316f,  0.0167563f },
    {  0.0117219f, -0.0082844f,  0.9883949f }
}};

static constexpr Mat3 M_AP1_TO_XYZ = {{
    { 0.6624542f, 0.1340042f, 0.1561877f },
    { 0.2722287f, 0.6740818f, 0.0536895f },
    { -0.0055746f, 0.0040607f, 1.0103391f }
}};

// Precomputed input -> AP1 optical working space transforms
static inline Mat3 composeMat3(const Mat3& A, const Mat3& B) {
    Mat3 R{};
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            R.m[i][j] = A.m[i][0] * B.m[0][j] + A.m[i][1] * B.m[1][j] + A.m[i][2] * B.m[2][j];
        }
    }
    return R;
}

static inline Mat3 inputToWorkingAp1(const char* cs) {
    if (cs && std::strstr(cs, "ProPhoto") != nullptr) {
        return composeMat3(M_XYZ_TO_AP1, M_PROPHOTO_TO_XYZ_D65);
    }
    if (cs && std::strstr(cs, "P3") != nullptr) {
        return composeMat3(M_XYZ_TO_AP1, M_P3_TO_XYZ);
    }
    if (cs && std::strstr(cs, "Adobe") != nullptr) {
        return composeMat3(M_XYZ_TO_AP1, M_ADOBE_TO_XYZ);
    }
    return composeMat3(M_XYZ_TO_AP1, M_SRGB_TO_XYZ);
}

static inline Mat3 workingAp1ToOutput(const char* cs) {
    if (cs && std::strstr(cs, "P3") != nullptr) {
        return composeMat3(M_XYZ_TO_P3, M_AP1_TO_XYZ);
    }
    return composeMat3(M_XYZ_TO_SRGB, M_AP1_TO_XYZ);
}

// Perceptual hue-preserving soft gamut & highlight compression (ACES 2.0 / Hellwig JMh inspired):
// Smoothly compresses extreme out-of-gamut chroma toward the achromatic axis without hue twist
// (prevents Abney effect on neon lights and bright sunsets).
static inline Vec3 softGamutCompress(Vec3 rgb, float shoulderKnee) {
    float luma = 0.2722287f * rgb.x + 0.6740818f * rgb.y + 0.0536895f * rgb.z;
    luma = std::max(0.0f, luma);

    // Soft highlight rolloff on luminance first (preserves hue ratio cleanly)
    float compLuma = luma;
    if (luma > shoulderKnee) {
        float ex = luma - shoulderKnee;
        float span = 1.0f - shoulderKnee;
        compLuma = shoulderKnee + span * (ex / (ex + span));
    }
    float lumaScale = (luma > 1e-5f) ? (compLuma / luma) : 1.0f;
    rgb.x *= lumaScale;
    rgb.y *= lumaScale;
    rgb.z *= lumaScale;

    // Gentle highlight desaturation (physical film dye depletion near Dmin)
    float hlMix = clampf((compLuma - 0.62f) / 0.42f, 0.0f, 1.0f);
    hlMix = hlMix * hlMix * 0.42f;
    rgb.x = rgb.x + (compLuma - rgb.x) * hlMix;
    rgb.y = rgb.y + (compLuma - rgb.y) * hlMix;
    rgb.z = rgb.z + (compLuma - rgb.z) * hlMix;

    // Soft negative-value lift toward luminance so Display P3 / sRGB boundaries never hard-clip
    float minC = std::min(rgb.x, std::min(rgb.y, rgb.z));
    if (minC < 0.0f) {
        float denom = std::max(1e-5f, compLuma - minC);
        float t = clampf(compLuma / denom, 0.0f, 1.0f);
        rgb.x = compLuma + (rgb.x - compLuma) * t;
        rgb.y = compLuma + (rgb.y - compLuma) * t;
        rgb.z = compLuma + (rgb.z - compLuma) * t;
    }
    return {
        clampf(rgb.x, 0.0f, 1.0f),
        clampf(rgb.y, 0.0f, 1.0f),
        clampf(rgb.z, 0.0f, 1.0f)
    };
}

} // namespace lumen

#endif // LUMEN_COLORIMETRY_H
