#include "lumen_optics.h"
#include "lumen_colorimetry.h"
#include "lumen_presets.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <thread>
#include <vector>

namespace {

using namespace lumen;

// Wratten optical camera filter linear channel transmission factors (derived from Kodak Pub. B-3)
static inline void getWrattenTransmission(const char* filterId, float& tr, float& tg, float& tb) {
    tr = 1.0f; tg = 1.0f; tb = 1.0f;
    if (!filterId || filterId[0] == '\0') return;
    if (std::strcmp(filterId, "w8") == 0) {
        tr = 1.06f; tg = 1.02f; tb = 0.58f; // Light Yellow #8
    } else if (std::strcmp(filterId, "w15") == 0) {
        tr = 1.14f; tg = 0.96f; tb = 0.24f; // Deep Yellow #15
    } else if (std::strcmp(filterId, "w21") == 0) {
        tr = 1.24f; tg = 0.68f; tb = 0.10f; // Orange #21
    } else if (std::strcmp(filterId, "w25") == 0) {
        tr = 1.38f; tg = 0.24f; tb = 0.05f; // Red #25A
    } else if (std::strcmp(filterId, "w58") == 0) {
        tr = 0.32f; tg = 1.26f; tb = 0.36f; // Green #58
    }
}

// Fast deterministic integer hash -> [-1, +1] approximate Gaussian via 2-tap triangular sum
static inline float fastGrainNoise(uint32_t x, uint32_t y, uint32_t seed) {
    uint32_t h1 = (x * 374761393u) ^ (y * 668265263u) ^ (seed * 2246822519u);
    h1 = (h1 ^ (h1 >> 13)) * 1274126177u;
    h1 ^= (h1 >> 16);

    uint32_t h2 = ((x + 17u) * 2654435761u) ^ ((y + 31u) * 3266489917u) ^ (seed * 1597334677u);
    h2 = (h2 ^ (h2 >> 13)) * 2246822519u;
    h2 ^= (h2 >> 16);

    float u1 = static_cast<float>(h1 & 0xFFFFu) * (1.0f / 65535.0f);
    float u2 = static_cast<float>(h2 & 0xFFFFu) * (1.0f / 65535.0f);
    return (u1 + u2 - 1.0f); // zero-mean triangular distribution in [-1, 1]
}

// O(N) Separable 2-pass Box-Gaussian blur on RGB float buffer (downsampled pyramid)
static void separableBoxBlurRgb(
    std::vector<float>& buf,
    std::vector<float>& tmp,
    uint32_t w,
    uint32_t h,
    int rx,
    int ry,
    int passes
) {
    if (w == 0 || h == 0) return;
    rx = std::max(0, std::min(rx, static_cast<int>(w) - 1));
    ry = std::max(0, std::min(ry, static_cast<int>(h) - 1));
    if (rx == 0 && ry == 0) return;

    for (int pass = 0; pass < passes; ++pass) {
        // Horizontal pass
        if (rx > 0) {
            const float invX = 1.0f / static_cast<float>(2 * rx + 1);
            for (uint32_t y = 0; y < h; ++y) {
                const float* row = buf.data() + static_cast<size_t>(y) * w * 3;
                float* outRow = tmp.data() + static_cast<size_t>(y) * w * 3;
                float sr = 0.0f, sg = 0.0f, sb = 0.0f;
                for (int k = -rx; k <= rx; ++k) {
                    int idx = std::max(0, std::min(k, static_cast<int>(w) - 1));
                    sr += row[idx * 3 + 0];
                    sg += row[idx * 3 + 1];
                    sb += row[idx * 3 + 2];
                }
                for (uint32_t x = 0; x < w; ++x) {
                    outRow[x * 3 + 0] = sr * invX;
                    outRow[x * 3 + 1] = sg * invX;
                    outRow[x * 3 + 2] = sb * invX;
                    int oldX = std::max(0, static_cast<int>(x) - rx);
                    int newX = std::min(static_cast<int>(w) - 1, static_cast<int>(x) + rx + 1);
                    sr += row[newX * 3 + 0] - row[oldX * 3 + 0];
                    sg += row[newX * 3 + 1] - row[oldX * 3 + 1];
                    sb += row[newX * 3 + 2] - row[oldX * 3 + 2];
                }
            }
        } else {
            tmp = buf;
        }

        // Vertical pass
        if (ry > 0) {
            const float invY = 1.0f / static_cast<float>(2 * ry + 1);
            for (uint32_t x = 0; x < w; ++x) {
                float sr = 0.0f, sg = 0.0f, sb = 0.0f;
                for (int k = -ry; k <= ry; ++k) {
                    int idy = std::max(0, std::min(k, static_cast<int>(h) - 1));
                    const float* p = tmp.data() + (static_cast<size_t>(idy) * w + x) * 3;
                    sr += p[0]; sg += p[1]; sb += p[2];
                }
                for (uint32_t y = 0; y < h; ++y) {
                    float* dst = buf.data() + (static_cast<size_t>(y) * w + x) * 3;
                    dst[0] = sr * invY;
                    dst[1] = sg * invY;
                    dst[2] = sb * invY;
                    int oldY = std::max(0, static_cast<int>(y) - ry);
                    int newY = std::min(static_cast<int>(h) - 1, static_cast<int>(y) + ry + 1);
                    const float* pOld = tmp.data() + (static_cast<size_t>(oldY) * w + x) * 3;
                    const float* pNew = tmp.data() + (static_cast<size_t>(newY) * w + x) * 3;
                    sr += pNew[0] - pOld[0];
                    sg += pNew[1] - pOld[1];
                    sb += pNew[2] - pOld[2];
                }
            }
        } else {
            buf = tmp;
        }
    }
}

// 5-parameter Logistic H&D Sensitometric Response (clean-room physical film curve)
// Calibrated in log10 irradiance centered around 18% middle gray (log10(0.18) = -0.745):
// - Deep shadows (0.005 linear) roll cleanly to velvety film black (Dmax)
// - Midtones (0.18 linear) track authentic film contrast gamma cleanly
// - Specular highlights (1.0..4.0 linear) roll smoothly along a silky analog shoulder
static inline float applyLogisticHD(float linVal, float k, float e0, float nu, float dMin, float dMax) {
    float logE = std::log10(std::max(linVal, 1e-5f));
    // Natural-log slope scaling (ln(10) = 2.302585) so k=1.0 corresponds to unity photographic gamma!
    float u = -(k * 2.302585f) * (logE - (e0 - 0.56f));
    u = clampf(u, -18.0f, 18.0f);
    float t = 1.0f / std::pow(1.0f + std::exp(u), nu);
    float dBase = dMin * 0.12f; // Subtle organic film toe without milky shadow washout
    return dBase + (dMax - dBase) * t;
}

template <bool OUTPUT_16BIT>
static int32_t renderInternal(
    const float* srcRgb,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* p,
    void* dstOut,
    double* outElapsedMs
) {
    if (!srcRgb || !p || !dstOut || width == 0 || height == 0) {
        return -1;
    }
    const auto t0 = std::chrono::steady_clock::now();

    const OpticalProfile& prof = findProfile(p->preset_id);
    const Mat3 inToAp1 = inputToWorkingAp1(p->input_color_space);
    const Mat3 ap1ToOut = workingAp1ToOutput(p->output_color_space);
    const bool isLin = (p->input_is_linear != 0);

    float wTr = 1.0f, wTg = 1.0f, wTb = 1.0f;
    getWrattenTransmission(p->camera_filter, wTr, wTg, wTb);

    // Enlarger / exposure gains
    const float expGain = std::pow(2.0f, clampf(p->exposure_ev, -4.0f, 4.0f)) *
                          clampf(p->print_exposure, 0.2f, 4.0f);
    const float gammaMult = clampf(p->gamma, 0.5f, 2.0f);

    // Dichroic Y (warm/cool) & M (green/magenta) filter head shifts
    const float yShift = clampf(p->y_filter_shift, -1.0f, 1.0f);
    const float mShift = clampf(p->m_filter_shift, -1.0f, 1.0f);
    const float headGainR = std::pow(2.0f, yShift * 0.26f + mShift * 0.16f);
    const float headGainG = std::pow(2.0f, -mShift * 0.24f);
    const float headGainB = std::pow(2.0f, -yShift * 0.30f + mShift * 0.14f);

    // Optical PSF switches
    const float halAmt = (p->halation_active != 0) ? (prof.halationStrength * clampf(p->halation_amount, 0.0f, 3.0f)) : 0.0f;
    const float difAmt = (p->diffusion_active != 0)
        ? clampf(prof.diffusionStrength + p->diffusion_amount * 0.45f, 0.0f, 1.2f)
        : prof.diffusionStrength;
    const float anaAmt = prof.anamorphicStrength;
    const bool needPsf = (halAmt > 0.01f || difAmt > 0.01f || anaAmt > 0.01f);

    // Resolution-independent grain amplitude scaled by film format (36mm = 1.0 baseline)
    const float fmtMm = clampf(p->film_format_mm > 1.0f ? p->film_format_mm : 36.0f, 18.0f, 150.0f);
    const float fmtGrainScale = std::sqrt(36.0f / fmtMm);
    const float grainAmp = (p->grain_active != 0)
        ? (prof.grainStrength * clampf(p->grain_amount, 0.0f, 2.0f) * fmtGrainScale * 0.085f)
        : 0.0f;
    const uint32_t grainSeed = (p->grain_seed != 0) ? p->grain_seed : 2026081u;

    // -------------------------------------------------------------------------
    // Stage 1: Build quarter-resolution highlight / glow map for Fresnel Halation,
    // Mie Optical Diffusion, and Anamorphic horizontal streak (ultra-fast O(N/16))
    // -------------------------------------------------------------------------
    uint32_t gw = 0, gh = 0;
    std::vector<float> halMap;
    std::vector<float> difMap;
    if (needPsf) {
        const uint32_t ds = (std::max(width, height) > 1600u) ? 8u : 4u;
        gw = std::max(1u, width / ds);
        gh = std::max(1u, height / ds);
        const size_t gN = static_cast<size_t>(gw) * gh * 3;
        halMap.assign(gN, 0.0f);
        difMap.assign(gN, 0.0f);
        std::vector<float> tmp(gN, 0.0f);

        for (uint32_t gy = 0; gy < gh; ++gy) {
            uint32_t sy = std::min(height - 1u, gy * ds + ds / 2u);
            for (uint32_t gx = 0; gx < gw; ++gx) {
                uint32_t sx = std::min(width - 1u, gx * ds + ds / 2u);
                const float* sp = srcRgb + (static_cast<size_t>(sy) * width + sx) * 3;
                float r = isLin ? std::max(0.0f, sp[0]) : srgbToLinear(sp[0]);
                float g = isLin ? std::max(0.0f, sp[1]) : srgbToLinear(sp[1]);
                float b = isLin ? std::max(0.0f, sp[2]) : srgbToLinear(sp[2]);
                Vec3 ap = mulMat3(inToAp1, { r, g, b });
                ap.x = std::max(0.0f, ap.x * expGain * wTr);
                ap.y = std::max(0.0f, ap.y * expGain * wTg);
                ap.z = std::max(0.0f, ap.z * expGain * wTb);

                const size_t gi = (static_cast<size_t>(gy) * gw + gx) * 3;
                float lum = 0.272f * ap.x + 0.674f * ap.y + 0.054f * ap.z;
                if (lum > prof.halationThreshold) {
                    float ex = std::min(5.0f, (lum - prof.halationThreshold) * 1.85f);
                    halMap[gi + 0] = ex * prof.halationColor[0];
                    halMap[gi + 1] = ex * prof.halationColor[1];
                    halMap[gi + 2] = ex * prof.halationColor[2];
                }
                // Soft Mie diffusion blooms mid-high highlights gently
                float dEx = std::max(0.0f, lum - 0.35f);
                difMap[gi + 0] = ap.x * clampf(dEx, 0.0f, 1.5f);
                difMap[gi + 1] = ap.y * clampf(dEx, 0.0f, 1.5f);
                difMap[gi + 2] = ap.z * clampf(dEx, 0.0f, 1.5f);
            }
        }

        const float shortEdge = static_cast<float>(std::min(gw, gh));
        if (halAmt > 0.01f) {
            int hr = std::max(2, static_cast<int>(shortEdge * prof.halationRadiusPct * 1.4f));
            separableBoxBlurRgb(halMap, tmp, gw, gh, hr, hr, 2);
        }
        if (difAmt > 0.01f || anaAmt > 0.01f) {
            int dr = std::max(2, static_cast<int>(shortEdge * prof.diffusionRadiusPct * 1.5f));
            int dxR = (anaAmt > 0.01f) ? std::max(dr * 3, 10) : dr;
            int dyR = (anaAmt > 0.01f) ? std::max(1, dr / 2) : dr;
            separableBoxBlurRgb(difMap, tmp, gw, gh, dxR, dyR, 2);
        }
    }

    // -------------------------------------------------------------------------
    // Stage 2..6: Multi-threaded Per-Row Spectral Emulsion, Grain & Gamut Map
    // -------------------------------------------------------------------------
    const uint32_t hwThreads = std::thread::hardware_concurrency();
    const uint32_t numThreads = std::max(1u, std::min(hwThreads > 0 ? hwThreads : 4u, (height >= 256u) ? 6u : 1u));

    auto worker = [&](uint32_t yStart, uint32_t yEnd) {
        const float invW = (gw > 1) ? static_cast<float>(gw - 1) / static_cast<float>(std::max(1u, width - 1u)) : 0.0f;
        const float invH = (gh > 1) ? static_cast<float>(gh - 1) / static_cast<float>(std::max(1u, height - 1u)) : 0.0f;

        for (uint32_t y = yStart; y < yEnd; ++y) {
            const float fy = static_cast<float>(y) * invH;
            const uint32_t gy0 = needPsf ? std::min(gh - 1u, static_cast<uint32_t>(static_cast<int32_t>(fy))) : 0u;
            const uint32_t gy1 = needPsf ? std::min(gh - 1u, gy0 + 1u) : 0u;
            const float wy = fy - static_cast<float>(gy0);

            for (uint32_t x = 0; x < width; ++x) {
                const size_t idx3 = (static_cast<size_t>(y) * width + x) * 3;
                float r0 = isLin ? std::max(0.0f, srcRgb[idx3 + 0]) : srgbToLinear(srcRgb[idx3 + 0]);
                float g0 = isLin ? std::max(0.0f, srcRgb[idx3 + 1]) : srgbToLinear(srcRgb[idx3 + 1]);
                float b0 = isLin ? std::max(0.0f, srcRgb[idx3 + 2]) : srgbToLinear(srcRgb[idx3 + 2]);

                // Transform into wide-gamut AP1 optical irradiance space
                Vec3 ap = mulMat3(inToAp1, { r0, g0, b0 });
                ap.x = std::max(0.0f, ap.x * expGain * wTr * prof.wbGain[0] * headGainR);
                ap.y = std::max(0.0f, ap.y * expGain * wTg * prof.wbGain[1] * headGainG);
                ap.z = std::max(0.0f, ap.z * expGain * wTb * prof.wbGain[2] * headGainB);

                // Inject pre-emulsion Fresnel Halation + Mie Optical Diffusion + Anamorphic Streak
                if (needPsf) {
                    const float fx = static_cast<float>(x) * invW;
                    const uint32_t gx0 = std::min(gw - 1u, static_cast<uint32_t>(static_cast<int32_t>(fx)));
                    const uint32_t gx1 = std::min(gw - 1u, gx0 + 1u);
                    const float wx = fx - static_cast<float>(gx0);

                    const size_t i00 = (static_cast<size_t>(gy0) * gw + gx0) * 3;
                    const size_t i10 = (static_cast<size_t>(gy0) * gw + gx1) * 3;
                    const size_t i01 = (static_cast<size_t>(gy1) * gw + gx0) * 3;
                    const size_t i11 = (static_cast<size_t>(gy1) * gw + gx1) * 3;

                    const float w00 = (1.0f - wx) * (1.0f - wy);
                    const float w10 = wx * (1.0f - wy);
                    const float w01 = (1.0f - wx) * wy;
                    const float w11 = wx * wy;

                    if (halAmt > 0.01f) {
                        float hr = w00 * halMap[i00 + 0] + w10 * halMap[i10 + 0] + w01 * halMap[i01 + 0] + w11 * halMap[i11 + 0];
                        float hg = w00 * halMap[i00 + 1] + w10 * halMap[i10 + 1] + w01 * halMap[i01 + 1] + w11 * halMap[i11 + 1];
                        float hb = w00 * halMap[i00 + 2] + w10 * halMap[i10 + 2] + w01 * halMap[i01 + 2] + w11 * halMap[i11 + 2];
                        ap.x += hr * halAmt * 0.95f;
                        ap.y += hg * halAmt * 0.95f;
                        ap.z += hb * halAmt * 0.95f;
                    }
                    if (difAmt > 0.01f || anaAmt > 0.01f) {
                        float dr = w00 * difMap[i00 + 0] + w10 * difMap[i10 + 0] + w01 * difMap[i01 + 0] + w11 * difMap[i11 + 0];
                        float dg = w00 * difMap[i00 + 1] + w10 * difMap[i10 + 1] + w01 * difMap[i01 + 1] + w11 * difMap[i11 + 1];
                        float db = w00 * difMap[i00 + 2] + w10 * difMap[i10 + 2] + w01 * difMap[i01 + 2] + w11 * difMap[i11 + 2];
                        if (difAmt > 0.01f) {
                            ap.x += dr * difAmt * 0.24f;
                            ap.y += dg * difAmt * 0.24f;
                            ap.z += db * difAmt * 0.24f;
                        }
                        if (anaAmt > 0.01f) {
                            float dLum = 0.272f * dr + 0.674f * dg + 0.054f * db;
                            ap.x += dLum * anaAmt * prof.anamorphicColor[0] * 0.28f;
                            ap.y += dLum * anaAmt * prof.anamorphicColor[1] * 0.28f;
                            ap.z += dLum * anaAmt * prof.anamorphicColor[2] * 0.28f;
                        }
                    }
                }

                // Spectral Emulsion Sensitivity Matrix (or Wood-Effect 720nm IR / Panchromatic B&W)
                Vec3 em{};
                if (prof.isInfrared != 0) {
                    // 720nm Wood effect: chlorophyll reflects strongly (bright green foliage),
                    // Rayleigh sky scatters short wavelengths (deep black blue sky)
                    float foliage = std::max(0.0f, ap.y * 1.45f - ap.z * 0.65f);
                    float irLum = std::max(0.0f, 0.55f * ap.x + 0.85f * foliage - 0.35f * ap.z);
                    em = { irLum, irLum, irLum };
                } else if (prof.isMonochrome != 0) {
                    float mono = std::max(0.0f, 0.34f * ap.x + 0.54f * ap.y + 0.12f * ap.z);
                    em = { mono, mono, mono };
                } else {
                    em = {
                        std::max(0.0f, prof.spectralMix[0][0] * ap.x + prof.spectralMix[0][1] * ap.y + prof.spectralMix[0][2] * ap.z),
                        std::max(0.0f, prof.spectralMix[1][0] * ap.x + prof.spectralMix[1][1] * ap.y + prof.spectralMix[1][2] * ap.z),
                        std::max(0.0f, prof.spectralMix[2][0] * ap.x + prof.spectralMix[2][1] * ap.y + prof.spectralMix[2][2] * ap.z)
                    };
                }

                // 5-parameter Logistic H&D Sensitometric Response per emulsion layer
                float cR = applyLogisticHD(em.x, prof.hdContrast[0] * gammaMult, prof.hdMidpoint[0], prof.hdShoulder[0], prof.dMin[0], prof.dMax[0]);
                float cG = applyLogisticHD(em.y, prof.hdContrast[1] * gammaMult, prof.hdMidpoint[1], prof.hdShoulder[1], prof.dMin[1], prof.dMax[1]);
                float cB = applyLogisticHD(em.z, prof.hdContrast[2] * gammaMult, prof.hdMidpoint[2], prof.hdShoulder[2], prof.dMin[2], prof.dMax[2]);

                // Perceptual Chroma Coupling + Beer-Lambert Shadow/Highlight Dye Split
                float lum = 0.2722287f * cR + 0.6740818f * cG + 0.0536895f * cB;
                if (prof.isMonochrome == 0) {
                    cR = lum + (cR - lum) * prof.chromaBoost;
                    cG = lum + (cG - lum) * prof.chromaBoost;
                    cB = lum + (cB - lum) * prof.chromaBoost;
                }
                float shW = (1.0f - clampf(lum, 0.0f, 1.0f));
                shW = shW * shW;
                float hlW = clampf(lum, 0.0f, 1.0f);
                hlW = hlW * hlW;
                cR += prof.shadowTint[0] * shW + prof.highlightTint[0] * hlW;
                cG += prof.shadowTint[1] * shW + prof.highlightTint[1] * hlW;
                cB += prof.shadowTint[2] * shW + prof.highlightTint[2] * hlW;

                // Density-weighted stochastic film grain (peaks in midtones, gentle in shadows/highlights)
                if (grainAmp > 1e-4f) {
                    float densityEnv = 4.0f * clampf(lum, 0.02f, 0.98f) * (1.0f - clampf(lum, 0.02f, 0.98f));
                    densityEnv = 0.35f + 0.65f * std::sqrt(densityEnv);
                    float nL = fastGrainNoise(x, y, grainSeed);
                    float gL = nL * grainAmp * densityEnv;
                    if (prof.grainColorNoise > 0.01f && prof.isMonochrome == 0) {
                        float nR = fastGrainNoise(x + 13u, y + 7u, grainSeed + 101u) * prof.grainColorNoise * grainAmp * densityEnv;
                        float nB = fastGrainNoise(x + 29u, y + 19u, grainSeed + 307u) * prof.grainColorNoise * grainAmp * densityEnv;
                        cR += gL + nR;
                        cG += gL;
                        cB += gL + nB;
                    } else {
                        cR += gL;
                        cG += gL;
                        cB += gL;
                    }
                }

                // Perceptual hue-preserving gamut & highlight shoulder compression -> Target Gamut (P3 or sRGB)
                Vec3 outLin = mulMat3(ap1ToOut, { cR, cG, cB });
                Vec3 mapped = softGamutCompress(outLin, prof.shoulderKnee);

                float oR = linearToSrgb(mapped.x);
                float oG = linearToSrgb(mapped.y);
                float oB = linearToSrgb(mapped.z);

                const size_t idx4 = (static_cast<size_t>(y) * width + x) * 4;
                if constexpr (OUTPUT_16BIT) {
                    uint16_t* dst16 = static_cast<uint16_t*>(dstOut);
                    dst16[idx4 + 0] = static_cast<uint16_t>(static_cast<int32_t>(clampf(oR * 65535.0f + 0.5f, 0.0f, 65535.0f)));
                    dst16[idx4 + 1] = static_cast<uint16_t>(static_cast<int32_t>(clampf(oG * 65535.0f + 0.5f, 0.0f, 65535.0f)));
                    dst16[idx4 + 2] = static_cast<uint16_t>(static_cast<int32_t>(clampf(oB * 65535.0f + 0.5f, 0.0f, 65535.0f)));
                    dst16[idx4 + 3] = 65535u;
                } else {
                    uint8_t* dst8 = static_cast<uint8_t*>(dstOut);
                    dst8[idx4 + 0] = static_cast<uint8_t>(static_cast<int32_t>(clampf(oR * 255.0f + 0.5f, 0.0f, 255.0f)));
                    dst8[idx4 + 1] = static_cast<uint8_t>(static_cast<int32_t>(clampf(oG * 255.0f + 0.5f, 0.0f, 255.0f)));
                    dst8[idx4 + 2] = static_cast<uint8_t>(static_cast<int32_t>(clampf(oB * 255.0f + 0.5f, 0.0f, 255.0f)));
                    dst8[idx4 + 3] = 255u;
                }
            }
        }
    };

    if (numThreads <= 1u) {
        worker(0u, height);
    } else {
        std::vector<std::thread> pool;
        pool.reserve(numThreads - 1u);
        const uint32_t rowsPerThread = (height + numThreads - 1u) / numThreads;
        for (uint32_t t = 0; t < numThreads - 1u; ++t) {
            uint32_t y0 = t * rowsPerThread;
            uint32_t y1 = std::min(height, y0 + rowsPerThread);
            if (y0 < y1) {
                pool.emplace_back(worker, y0, y1);
            }
        }
        uint32_t lastY0 = (numThreads - 1u) * rowsPerThread;
        if (lastY0 < height) {
            worker(lastY0, height);
        }
        for (auto& th : pool) {
            th.join();
        }
    }

    if (outElapsedMs) {
        const auto t1 = std::chrono::steady_clock::now();
        *outElapsedMs = std::chrono::duration<double, std::milli>(t1 - t0).count();
    }
    return 0;
}

} // anonymous namespace

extern "C" {

const char* lumen_version(void) {
    return "LumenOptics 3.0.0-cleanroom (AP1 + Logistic-HD + Fresnel/Mie PSF + Stochastic Grain)";
}

uint32_t lumen_preset_count(void) {
    return lumen::kProfileCount;
}

int32_t lumen_get_preset_info(uint32_t index, LumenPresetInfo* out_info) {
    if (!out_info || index >= lumen::kProfileCount) {
        return -1;
    }
    *out_info = lumen::kProfiles[index].info;
    return 0;
}

int32_t lumen_render_f32_to_rgba16(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint16_t* dst_rgba16,
    double* out_elapsed_ms
) {
    return renderInternal<true>(src_rgb_f32, width, height, params, dst_rgba16, out_elapsed_ms);
}

int32_t lumen_render_f32_to_rgba8(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint8_t* dst_rgba8,
    double* out_elapsed_ms
) {
    return renderInternal<false>(src_rgb_f32, width, height, params, dst_rgba8, out_elapsed_ms);
}

} // extern "C"
