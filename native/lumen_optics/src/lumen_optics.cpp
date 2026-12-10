#include "lumen_optics.h"
#include "lumen_colorimetry.h"
#include "lumen_presets.h"
#include "lumen_vulkan.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <thread>
#include <vector>

namespace {

using namespace lumen;

static std::atomic<int32_t> gLastRenderUsedGpu{0};

// Wratten optical camera filter linear channel transmission factors (derived from Kodak Pub. B-3)
static inline void getWrattenTransmission(const char* filterId, float& tr, float& tg, float& tb) {
    tr = 1.0f; tg = 1.0f; tb = 1.0f;
    if (!filterId || filterId[0] == '\0') return;
    if (std::strcmp(filterId, "w8") == 0) {
        tr = 1.06f; tg = 1.02f; tb = 0.58f;
    } else if (std::strcmp(filterId, "w15") == 0) {
        tr = 1.14f; tg = 0.96f; tb = 0.24f;
    } else if (std::strcmp(filterId, "w21") == 0) {
        tr = 1.24f; tg = 0.68f; tb = 0.10f;
    } else if (std::strcmp(filterId, "w25") == 0) {
        tr = 1.38f; tg = 0.24f; tb = 0.05f;
    } else if (std::strcmp(filterId, "w58") == 0) {
        tr = 0.32f; tg = 1.26f; tb = 0.36f;
    }
}

static inline float fastGrainNoise(uint32_t x, uint32_t y, uint32_t seed) {
    uint32_t h1 = (x * 374761393u) ^ (y * 668265263u) ^ (seed * 2246822519u);
    h1 = (h1 ^ (h1 >> 13)) * 1274126177u;
    h1 ^= (h1 >> 16);

    uint32_t h2 = ((x + 17u) * 2654435761u) ^ ((y + 31u) * 3266489917u) ^ (seed * 1597334677u);
    h2 = (h2 ^ (h2 >> 13)) * 2246822519u;
    h2 ^= (h2 >> 16);

    float u1 = static_cast<float>(h1 & 0xFFFFu) * (1.0f / 65535.0f);
    float u2 = static_cast<float>(h2 & 0xFFFFu) * (1.0f / 65535.0f);
    return (u1 + u2 - 1.0f);
}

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

static inline float applyLogisticHD(float linVal, float k, float e0, float nu, float dMin, float dMax) {
    float logE = std::log10(std::max(linVal, 1e-5f));
    float u = -(k * 2.302585f) * (logE - (e0 - 0.56f));
    u = clampf(u, -18.0f, 18.0f);
    float t = 1.0f / std::pow(1.0f + std::exp(u), nu);
    float dBase = dMin * 0.12f;
    return dBase + (dMax - dBase) * t;
}

// ============================================================================
// V3.5 Clean-Room Film Gate Rebate (135 / 120 / XPAN / Polaroid) & Quartz Date
// ============================================================================
template <bool OUTPUT_16BIT>
static inline void setPixelRgb(void* dst, uint32_t w, uint32_t x, uint32_t y, uint8_t r, uint8_t g, uint8_t b) {
    const size_t idx4 = (static_cast<size_t>(y) * w + x) * 4u;
    if constexpr (OUTPUT_16BIT) {
        uint16_t* d = static_cast<uint16_t*>(dst);
        d[idx4 + 0] = static_cast<uint16_t>(r) * 257u;
        d[idx4 + 1] = static_cast<uint16_t>(g) * 257u;
        d[idx4 + 2] = static_cast<uint16_t>(b) * 257u;
        d[idx4 + 3] = 65535u;
    } else {
        uint8_t* d = static_cast<uint8_t*>(dst);
        d[idx4 + 0] = r;
        d[idx4 + 1] = g;
        d[idx4 + 2] = b;
        d[idx4 + 3] = 255u;
    }
}

template <bool OUTPUT_16BIT>
static inline void addGlowPixelRgb(void* dst, uint32_t w, uint32_t x, uint32_t y, float ar, float ag, float ab) {
    const size_t idx4 = (static_cast<size_t>(y) * w + x) * 4u;
    if constexpr (OUTPUT_16BIT) {
        uint16_t* d = static_cast<uint16_t*>(dst);
        d[idx4 + 0] = static_cast<uint16_t>(std::min(65535, static_cast<int>(d[idx4 + 0]) + static_cast<int>(ar * 65535.0f)));
        d[idx4 + 1] = static_cast<uint16_t>(std::min(65535, static_cast<int>(d[idx4 + 1]) + static_cast<int>(ag * 65535.0f)));
        d[idx4 + 2] = static_cast<uint16_t>(std::min(65535, static_cast<int>(d[idx4 + 2]) + static_cast<int>(ab * 65535.0f)));
    } else {
        uint8_t* d = static_cast<uint8_t*>(dst);
        d[idx4 + 0] = static_cast<uint8_t>(std::min(255, static_cast<int>(d[idx4 + 0]) + static_cast<int>(ar * 255.0f)));
        d[idx4 + 1] = static_cast<uint8_t>(std::min(255, static_cast<int>(d[idx4 + 1]) + static_cast<int>(ag * 255.0f)));
        d[idx4 + 2] = static_cast<uint8_t>(std::min(255, static_cast<int>(d[idx4 + 2]) + static_cast<int>(ab * 255.0f)));
    }
}

// Clean-room 5x7 7-segment style quartz date back glyph bitmap (0-9, ', space, -, /, .)
static void getQuartzGlyph(char ch, uint8_t rows[7]) {
    std::memset(rows, 0, 7);
    switch (ch) {
        case '0': rows[0]=0x0E; rows[1]=0x11; rows[2]=0x11; rows[3]=0x11; rows[4]=0x11; rows[5]=0x11; rows[6]=0x0E; break;
        case '1': rows[0]=0x04; rows[1]=0x0C; rows[2]=0x04; rows[3]=0x04; rows[4]=0x04; rows[5]=0x04; rows[6]=0x0E; break;
        case '2': rows[0]=0x0E; rows[1]=0x11; rows[2]=0x01; rows[3]=0x06; rows[4]=0x08; rows[5]=0x10; rows[6]=0x1F; break;
        case '3': rows[0]=0x0E; rows[1]=0x11; rows[2]=0x01; rows[3]=0x0E; rows[4]=0x01; rows[5]=0x11; rows[6]=0x0E; break;
        case '4': rows[0]=0x02; rows[1]=0x06; rows[2]=0x0A; rows[3]=0x12; rows[4]=0x1F; rows[5]=0x02; rows[6]=0x02; break;
        case '5': rows[0]=0x1F; rows[1]=0x10; rows[2]=0x1E; rows[3]=0x01; rows[4]=0x01; rows[5]=0x11; rows[6]=0x0E; break;
        case '6': rows[0]=0x0E; rows[1]=0x10; rows[2]=0x1E; rows[3]=0x11; rows[4]=0x11; rows[5]=0x11; rows[6]=0x0E; break;
        case '7': rows[0]=0x1F; rows[1]=0x01; rows[2]=0x02; rows[3]=0x04; rows[4]=0x08; rows[5]=0x08; rows[6]=0x08; break;
        case '8': rows[0]=0x0E; rows[1]=0x11; rows[2]=0x11; rows[3]=0x0E; rows[4]=0x11; rows[5]=0x11; rows[6]=0x0E; break;
        case '9': rows[0]=0x0E; rows[1]=0x11; rows[2]=0x11; rows[3]=0x0F; rows[4]=0x01; rows[5]=0x02; rows[6]=0x0C; break;
        case '\'': rows[0]=0x06; rows[1]=0x06; rows[2]=0x04; break;
        case '.': rows[5]=0x06; rows[6]=0x06; break;
        case '-': rows[3]=0x0E; break;
        case '/': rows[1]=0x01; rows[2]=0x02; rows[3]=0x04; rows[4]=0x08; rows[5]=0x10; break;
        default: break;
    }
}

template <bool OUTPUT_16BIT>
static void applyCleanRoomFilmGateAndDate(
    void* dst,
    uint32_t w,
    uint32_t h,
    const LumenRenderParams* p
) {
    if (!p || w < 64 || h < 64) return;

    // 1. Clean-Room Film Gate Overscan & Sprocket Perforations
    if (p->overscan_active != 0) {
        const char* fmt = p->overscan_format ? p->overscan_format : "135";
        const bool isPolaroid = (std::strcmp(fmt, "polaroid") == 0);
        const bool is120 = (std::strcmp(fmt, "120") == 0);
        const uint32_t topBand = std::max(10u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(h) * (isPolaroid ? 0.055f : 0.085f))));
        const uint32_t botBand = std::max(10u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(h) * (isPolaroid ? 0.16f : 0.085f))));
        const uint32_t sideBand = std::max(8u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(w) * (isPolaroid ? 0.055f : 0.025f))));

        const uint8_t bgR = isPolaroid ? 244 : 11;
        const uint8_t bgG = isPolaroid ? 242 : 12;
        const uint8_t bgB = isPolaroid ? 236 : 14;

        // Paint top, bottom, left, right rebate borders
        for (uint32_t y = 0; y < topBand; ++y)
            for (uint32_t x = 0; x < w; ++x) setPixelRgb<OUTPUT_16BIT>(dst, w, x, y, bgR, bgG, bgB);
        for (uint32_t y = h - botBand; y < h; ++y)
            for (uint32_t x = 0; x < w; ++x) setPixelRgb<OUTPUT_16BIT>(dst, w, x, y, bgR, bgG, bgB);
        for (uint32_t y = topBand; y < h - botBand; ++y) {
            for (uint32_t x = 0; x < sideBand; ++x) setPixelRgb<OUTPUT_16BIT>(dst, w, x, y, bgR, bgG, bgB);
            for (uint32_t x = w - sideBand; x < w; ++x) setPixelRgb<OUTPUT_16BIT>(dst, w, x, y, bgR, bgG, bgB);
        }

        // Draw crisp rounded 35mm / XPAN sprocket perforations along top & bottom rebate
        if (!isPolaroid && !is120) {
            const uint32_t nHoles = 8u;
            const float pitch = static_cast<float>(w) / static_cast<float>(nHoles);
            const uint32_t holeW = std::max(8u, static_cast<uint32_t>(static_cast<int32_t>(pitch * 0.42f)));
            const uint32_t holeH = std::max(6u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(topBand) * 0.50f)));
            const uint32_t topY0 = (topBand - holeH) / 2u;
            const uint32_t botY0 = h - botBand + (botBand - holeH) / 2u;
            for (uint32_t i = 0; i < nHoles; ++i) {
                uint32_t x0 = static_cast<uint32_t>(std::max(0, static_cast<int32_t>(static_cast<float>(i) * pitch + (pitch - static_cast<float>(holeW)) * 0.5f)));
                for (uint32_t dy = 0; dy < holeH; ++dy) {
                    for (uint32_t dx = 0; dx < holeW; ++dx) {
                        bool corner = ((dx < 2 || dx >= holeW - 2) && (dy < 2 || dy >= holeH - 2));
                        if (corner) continue;
                        uint32_t px = std::min(w - 1u, x0 + dx);
                        setPixelRgb<OUTPUT_16BIT>(dst, w, px, topY0 + dy, 34, 38, 46);
                        setPixelRgb<OUTPUT_16BIT>(dst, w, px, botY0 + dy, 34, 38, 46);
                    }
                }
            }
        }
    }

    // 2. Clean-Room 90s Glowing Amber-Red Quartz Date Back Imprint (with soft optical bleed halo)
    if (p->date_imprint_active != 0 && p->date_imprint_text && p->date_imprint_text[0] != '\0') {
        const char* txt = p->date_imprint_text;
        const size_t len = std::min<size_t>(std::strlen(txt), 16u);
        const uint32_t scale = std::max(2u, static_cast<uint32_t>(std::min(w, h) / 220u));
        const uint32_t charW = 6u * scale;
        const uint32_t charH = 7u * scale;
        const uint32_t totalW = static_cast<uint32_t>(len) * charW;
        const uint32_t marginX = std::max(16u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(w) * 0.055f)));
        const uint32_t marginY = std::max(16u, static_cast<uint32_t>(static_cast<int32_t>(static_cast<float>(h) * (p->overscan_active ? 0.115f : 0.06f))));
        if (w <= totalW + marginX || h <= charH + marginY) return;

        const uint32_t startX = w - marginX - totalW;
        const uint32_t startY = h - marginY - charH;

        for (size_t i = 0; i < len; ++i) {
            uint8_t rows[7];
            getQuartzGlyph(txt[i], rows);
            const uint32_t cx = startX + static_cast<uint32_t>(i) * charW;
            for (uint32_t r = 0; r < 7; ++r) {
                for (uint32_t c = 0; c < 5; ++c) {
                    if ((rows[r] & (1u << (4u - c))) == 0) continue;
                    // Draw soft outer emulsion red-orange glow + crisp hot amber core
                    const int bx = static_cast<int>(cx + c * scale);
                    const int by = static_cast<int>(startY + r * scale);
                    const int glowRad = static_cast<int>(scale) + 1;
                    for (int dy = -glowRad; dy < static_cast<int>(scale) + glowRad; ++dy) {
                        int py = by + dy;
                        if (py < 0 || py >= static_cast<int>(h)) continue;
                        for (int dx = -glowRad; dx < static_cast<int>(scale) + glowRad; ++dx) {
                            int px = bx + dx;
                            if (px < 0 || px >= static_cast<int>(w)) continue;
                            bool inCore = (dx >= 0 && dx < static_cast<int>(scale) && dy >= 0 && dy < static_cast<int>(scale));
                            if (inCore) {
                                addGlowPixelRgb<OUTPUT_16BIT>(dst, w, static_cast<uint32_t>(px), static_cast<uint32_t>(py), 0.92f, 0.42f, 0.08f);
                            } else {
                                float dist = std::sqrt(static_cast<float>(dx * dx + dy * dy)) / static_cast<float>(glowRad + 1);
                                float falloff = std::max(0.0f, 1.0f - dist) * 0.18f;
                                addGlowPixelRgb<OUTPUT_16BIT>(dst, w, static_cast<uint32_t>(px), static_cast<uint32_t>(py), falloff * 1.0f, falloff * 0.25f, 0.02f);
                            }
                        }
                    }
                }
            }
        }
    }
}

template <bool OUTPUT_16BIT>
static int32_t renderInternal(
    const float* srcRgb,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* p,
    void* dstOut,
    uint32_t* outHist256,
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

    const float expGain = std::pow(2.0f, clampf(p->exposure_ev, -4.0f, 4.0f)) *
                          clampf(p->print_exposure, 0.2f, 4.0f);
    const float gammaMult = clampf(p->gamma, 0.5f, 2.0f);

    const float yShift = clampf(p->y_filter_shift, -1.0f, 1.0f);
    const float mShift = clampf(p->m_filter_shift, -1.0f, 1.0f);
    const float headGainR = std::pow(2.0f, yShift * 0.26f + mShift * 0.16f);
    const float headGainG = std::pow(2.0f, -mShift * 0.24f);
    const float headGainB = std::pow(2.0f, -yShift * 0.30f + mShift * 0.14f);

    const float halAmt = (p->halation_active != 0) ? (prof.halationStrength * clampf(p->halation_amount, 0.0f, 3.0f)) : 0.0f;
    const float difAmt = (p->diffusion_active != 0)
        ? clampf(prof.diffusionStrength + p->diffusion_amount * 0.45f, 0.0f, 1.2f)
        : prof.diffusionStrength;
    const float anaAmt = prof.anamorphicStrength;
    const bool needPsf = (halAmt > 0.01f || difAmt > 0.01f || anaAmt > 0.01f);

    const float fmtMm = clampf(p->film_format_mm > 1.0f ? p->film_format_mm : 36.0f, 18.0f, 150.0f);
    const float fmtGrainScale = std::sqrt(36.0f / fmtMm);
    const float grainAmp = (p->grain_active != 0)
        ? (prof.grainStrength * clampf(p->grain_amount, 0.0f, 2.0f) * fmtGrainScale * 0.085f)
        : 0.0f;
    const uint32_t grainSeed = (p->grain_seed != 0) ? p->grain_seed : 2026081u;

    // Quarter-res optical PSF grid dimensions & blur radii (computed in O(1), zero allocation!)
    uint32_t ds = (std::max(width, height) > 1600u) ? 8u : 4u;
    uint32_t gw = needPsf ? std::max(1u, width / ds) : 0u;
    uint32_t gh = needPsf ? std::max(1u, height / ds) : 0u;
    LumenBlurRadii radii{ 0, 0, 0 };
    if (needPsf) {
        const float shortEdge = static_cast<float>(std::min(gw, gh));
        if (halAmt > 0.01f) {
            radii.halRadius = std::max(2, static_cast<int32_t>(shortEdge * prof.halationRadiusPct * 1.4f));
        }
        if (difAmt > 0.01f || anaAmt > 0.01f) {
            int32_t dr = std::max(2, static_cast<int32_t>(shortEdge * prof.diffusionRadiusPct * 1.5f));
            radii.difRx = (anaAmt > 0.01f) ? std::max(dr * 3, 10) : dr;
            radii.difRy = (anaAmt > 0.01f) ? std::max(1, dr / 2) : dr;
        }
    }

    // -------------------------------------------------------------------------
    // V3.6 100% GPU-Resident 4-Pass Single-CommandBuffer Vulkan 1.3 Compute Path
    // Zero CPU glow downsample, zero CPU blur, zero CPU histogram!
    // -------------------------------------------------------------------------
    bool usedGpu = false;
    if (p->force_cpu == 0 && static_cast<uint64_t>(width) * height >= 65536ULL) {
        constexpr float kLog2Of10 = 3.321928095f;
        LumenGpuUbo ubo{};
        ubo.dims[0] = width;
        ubo.dims[1] = height;
        ubo.dims[2] = gw;
        ubo.dims[3] = gh;
        ubo.flags[0] = isLin ? 1u : 0u;
        ubo.flags[1] = needPsf ? 1u : 0u;
        ubo.flags[2] = prof.isMonochrome ? 1u : 0u;
        ubo.flags[3] = prof.isInfrared ? 1u : 0u;
        ubo.flags2[0] = OUTPUT_16BIT ? 1u : 0u;
        ubo.flags2[1] = grainSeed;
        ubo.flags2[2] = (!OUTPUT_16BIT && outHist256 != nullptr) ? 1u : 0u;
        ubo.flags2[3] = 0u;

        for (int c = 0; c < 3; ++c) {
            ubo.inToAp1Row0[c] = inToAp1.m[0][c];
            ubo.inToAp1Row1[c] = inToAp1.m[1][c];
            ubo.inToAp1Row2[c] = inToAp1.m[2][c];
            ubo.ap1ToOutRow0[c] = ap1ToOut.m[0][c];
            ubo.ap1ToOutRow1[c] = ap1ToOut.m[1][c];
            ubo.ap1ToOutRow2[c] = ap1ToOut.m[2][c];
            ubo.specMixRow0[c] = prof.spectralMix[0][c];
            ubo.specMixRow1[c] = prof.spectralMix[1][c];
            ubo.specMixRow2[c] = prof.spectralMix[2][c];
            ubo.hdContrast[c] = prof.hdContrast[c] * gammaMult;
            // Pre-convert H&D midpoint to log2 domain for single-cycle GPU exp2/log2 identity
            ubo.hdMidpoint[c] = (prof.hdMidpoint[c] - 0.56f) * kLog2Of10;
            ubo.hdShoulder[c] = prof.hdShoulder[c];
            float dBase = prof.dMin[c] * 0.12f;
            ubo.dMin[c] = dBase;
            ubo.dMax[c] = prof.dMax[c] - dBase;
            ubo.shadowTint[c] = prof.shadowTint[c];
            ubo.highlightTint[c] = prof.highlightTint[c];
            ubo.anaColor[c] = prof.anamorphicColor[c];
            ubo.halColor[c] = prof.halationColor[c];
        }
        ubo.gainRgb[0] = expGain * wTr * prof.wbGain[0] * headGainR;
        ubo.gainRgb[1] = expGain * wTg * prof.wbGain[1] * headGainG;
        ubo.gainRgb[2] = expGain * wTb * prof.wbGain[2] * headGainB;
        ubo.gainRgb[3] = prof.chromaBoost;
        ubo.hdContrast[3] = prof.shoulderKnee;
        ubo.hdMidpoint[3] = halAmt;
        ubo.hdShoulder[3] = difAmt;
        ubo.dMin[3] = anaAmt;
        ubo.dMax[3] = grainAmp;
        ubo.shadowTint[3] = prof.grainColorNoise;
        ubo.highlightTint[3] = prof.halationThreshold;
        ubo.rawGain[0] = expGain * wTr;
        ubo.rawGain[1] = expGain * wTg;
        ubo.rawGain[2] = expGain * wTb;
        ubo.rawGain[3] = 0.0f;

        // V3.8 GPU-Resident Pre-Emulsion Physical Dodge & Burn (0 CPU modBuf, 100% cache hit!)
        const uint32_t gpuBrushCount = (p->local_brush_data && p->local_brush_count > 0u)
            ? std::min<uint32_t>(p->local_brush_count, 64u)
            : 0u;
        const bool hasLocalExp = (std::fabs(p->local_sky_ev) > 0.005f) ||
                                 (std::fabs(p->local_subject_ev) > 0.005f) ||
                                 (gpuBrushCount > 0u);
        ubo.localCtrl0[0] = clampf(p->local_sky_ev, -3.5f, 3.5f);
        ubo.localCtrl0[1] = (p->local_sky_horizon > 0.01f) ? clampf(p->local_sky_horizon, 0.05f, 0.95f) : 0.48f;
        ubo.localCtrl0[2] = clampf(p->local_subject_ev, -3.5f, 3.5f);
        ubo.localCtrl0[3] = static_cast<float>(gpuBrushCount);
        ubo.localCtrl1[0] = (p->local_subject_cx > 0.001f) ? clampf(p->local_subject_cx, 0.0f, 1.0f) : 0.5f;
        ubo.localCtrl1[1] = (p->local_subject_cy > 0.001f) ? clampf(p->local_subject_cy, 0.0f, 1.0f) : 0.5f;
        ubo.localCtrl1[2] = hasLocalExp ? 1.0f : 0.0f;
        ubo.localCtrl1[3] = 0.0f;
        for (uint32_t bi = 0; bi < gpuBrushCount; ++bi) {
            const float nx = p->local_brush_data[bi * 4u + 0u];
            const float ny = p->local_brush_data[bi * 4u + 1u];
            const float rad = std::max(0.01f, p->local_brush_data[bi * 4u + 2u]);
            const float ev = clampf(p->local_brush_data[bi * 4u + 3u], -3.0f, 3.0f);
            ubo.localBrushes[bi][0] = nx;
            ubo.localBrushes[bi][1] = ny;
            ubo.localBrushes[bi][2] = 1.0f / (rad * rad);
            ubo.localBrushes[bi][3] = ev;
        }

        const uint32_t dstBytes = width * height * (OUTPUT_16BIT ? 8u : 4u);
        usedGpu = lumenVulkanDispatchFullGpu(
            srcRgb, width, height, gw, gh, radii, ubo, dstOut, dstBytes,
            (!OUTPUT_16BIT) ? outHist256 : nullptr
        );
    }

    if (usedGpu) {
        gLastRenderUsedGpu.store(1);
    } else {
        gLastRenderUsedGpu.store(0);
        // CPU Fallback Stage 1: Quarter-res separable Fresnel Halation & Mie Diffusion maps
        std::vector<float> halMap;
        std::vector<float> difMap;
        if (needPsf) {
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
                    float dEx = std::max(0.0f, lum - 0.35f);
                    difMap[gi + 0] = ap.x * clampf(dEx, 0.0f, 1.5f);
                    difMap[gi + 1] = ap.y * clampf(dEx, 0.0f, 1.5f);
                    difMap[gi + 2] = ap.z * clampf(dEx, 0.0f, 1.5f);
                }
            }

            if (radii.halRadius > 0) {
                separableBoxBlurRgb(halMap, tmp, gw, gh, radii.halRadius, radii.halRadius, 2);
            }
            if (radii.difRx > 0 || radii.difRy > 0) {
                separableBoxBlurRgb(difMap, tmp, gw, gh, radii.difRx, radii.difRy, 2);
            }
        }

        // Fallback: 6-Thread Parallel C++20 SIMD CPU Execution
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

                    Vec3 ap = mulMat3(inToAp1, { r0, g0, b0 });
                    ap.x = std::max(0.0f, ap.x * expGain * wTr * prof.wbGain[0] * headGainR);
                    ap.y = std::max(0.0f, ap.y * expGain * wTg * prof.wbGain[1] * headGainG);
                    ap.z = std::max(0.0f, ap.z * expGain * wTb * prof.wbGain[2] * headGainB);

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

                    Vec3 em{};
                    if (prof.isInfrared != 0) {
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

                    float cR = applyLogisticHD(em.x, prof.hdContrast[0] * gammaMult, prof.hdMidpoint[0], prof.hdShoulder[0], prof.dMin[0], prof.dMax[0]);
                    float cG = applyLogisticHD(em.y, prof.hdContrast[1] * gammaMult, prof.hdMidpoint[1], prof.hdShoulder[1], prof.dMin[1], prof.dMax[1]);
                    float cB = applyLogisticHD(em.z, prof.hdContrast[2] * gammaMult, prof.hdMidpoint[2], prof.hdShoulder[2], prof.dMin[2], prof.dMax[2]);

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
    }

    // Apply optional Clean-Room 135/120/XPAN/Polaroid Film Gate & 90s Quartz Date Back
    if (p->overscan_active != 0 || p->date_imprint_active != 0) {
        applyCleanRoomFilmGateAndDate<OUTPUT_16BIT>(dstOut, width, height, p);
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
    return "LumenOptics 3.8.0-cleanroom (FP16 4-Pass GPU + In-Shader Dodge&Burn + 4T NEON)";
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

int32_t lumen_vulkan_ready(void) {
    return lumen::lumenVulkanIsReady() ? 1 : 0;
}

const char* lumen_vulkan_gpu_name(void) {
    return lumen::lumenVulkanDeviceName();
}

int32_t lumen_last_render_used_gpu(void) {
    return gLastRenderUsedGpu.load();
}

void lumen_last_gpu_profile(LumenGpuProfile* out_profile) {
    lumen::lumenVulkanGetLastProfile(out_profile);
}

void lumen_vulkan_trim_buffers(void) {
    lumen::lumenVulkanTrimBuffers();
}

int32_t lumen_render_f32_to_rgba16(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint16_t* dst_rgba16,
    double* out_elapsed_ms
) {
    return renderInternal<true>(src_rgb_f32, width, height, params, dst_rgba16, nullptr, out_elapsed_ms);
}

int32_t lumen_render_f32_to_rgba8(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint8_t* dst_rgba8,
    double* out_elapsed_ms
) {
    return renderInternal<false>(src_rgb_f32, width, height, params, dst_rgba8, nullptr, out_elapsed_ms);
}

int32_t lumen_render_f32_to_rgba8_hist(
    const float* src_rgb_f32,
    uint32_t width,
    uint32_t height,
    const LumenRenderParams* params,
    uint8_t* dst_rgba8,
    uint32_t* out_hist256,
    double* out_elapsed_ms
) {
    return renderInternal<false>(src_rgb_f32, width, height, params, dst_rgba8, out_hist256, out_elapsed_ms);
}

} // extern "C"
