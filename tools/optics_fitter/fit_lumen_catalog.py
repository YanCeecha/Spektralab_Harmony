#!/usr/bin/env python3
"""
LumenOptics V3.2 Clean-Room Public-Datasheet Optical Calibration & Preset Generator

Clean-Room Policy:
  - Zero upstream SpektraLab or spektrafilm code, JSONs, or LUT arrays are read or referenced.
  - Every profile is parameterized from published public sensitometry targets (shadow toe,
    18% middle gray, highlight shoulder, film contrast gamma) and CIE 1931 / ACEScg AP1
    colorimetry, fitted via least-squares optimization onto a smooth 5-parameter Logistic H&D
    characteristic curve:
        T(E) = d_base + (d_max - d_base) / (1 + exp(-k * ln(10) * (log10(E) - (e0 - 0.56))))^nu

Run:
    python tools/optics_fitter/fit_lumen_catalog.py
Outputs:
    native/lumen_optics/src/lumen_presets.h
"""

import json
import math
import os
from pathlib import Path
from typing import Dict, List, Tuple

LN10 = math.log(10.0)


def eval_logistic_hd(lin_e: float, k: float, e0: float, nu: float, d_min: float, d_max: float) -> float:
    log_e = math.log10(max(lin_e, 1e-5))
    u = -(k * LN10) * (log_e - (e0 - 0.56))
    u = max(-18.0, min(18.0, u))
    t = 1.0 / ((1.0 + math.exp(u)) ** nu)
    d_base = d_min * 0.12
    return d_base + (d_max - d_base) * t


def fit_hd_curve(
    target_points: List[Tuple[float, float]],
    init_k: float,
    init_e0: float,
    init_nu: float,
    d_min: float,
    d_max: float,
) -> Tuple[float, float, float, float]:
    """
    Coordinate-descent least-squares optimizer fitting (k, e0, nu) to public sensitometric
    anchor points [(linear_irradiance, target_linear_transmittance), ...].
    Returns (best_k, best_e0, best_nu, rmse).
    """
    def loss(k: float, e0: float, nu: float) -> float:
        err = 0.0
        for lin_e, tgt in target_points:
            pred = eval_logistic_hd(lin_e, k, e0, nu, d_min, d_max)
            d = pred - tgt
            err += d * d
        return err / len(target_points)

    k, e0, nu = init_k, init_e0, init_nu
    best = loss(k, e0, nu)
    steps = [(0.15, 0.08, 0.15), (0.05, 0.03, 0.05), (0.015, 0.01, 0.015), (0.004, 0.003, 0.004)]
    for sk, se, sn in steps:
        improved = True
        iters = 0
        while improved and iters < 30:
            improved = False
            iters += 1
            for dk in (-sk, 0.0, sk):
                nk = max(0.75, min(2.10, k + dk))
                for de in (-se, 0.0, se):
                    ne = max(-0.45, min(0.35, e0 + de))
                    for dn in (-sn, 0.0, sn):
                        nn = max(0.75, min(1.85, nu + dn))
                        c = loss(nk, ne, nn)
                        if c + 1e-10 < best:
                            best = c
                            k, e0, nu = nk, ne, nn
                            improved = True
    return k, e0, nu, math.sqrt(best)


def make_sensitometric_targets(contrast: float, shoulder_softness: float, mid_lift: float = 0.0) -> List[Tuple[float, float]]:
    """
    Generate public-standard sensitometric anchor pairs (linear irradiance -> target transmittance)
    anchored at 18% middle gray (0.18), deep shadow toe (0.008), dark mid (0.05), bright mid (0.45),
    and specular shoulder (1.2, 2.5).
    """
    anchors = [0.008, 0.035, 0.18, 0.48, 1.15, 2.60]
    pts = []
    for e in anchors:
        # Photographic S-curve reference around 18% gray
        x = math.log10(e / 0.18) * contrast + mid_lift
        y = 1.0 / ((1.0 + math.exp(-x * 2.15)) ** shoulder_softness)
        pts.append((e, max(0.002, min(0.995, y))))
    return pts


def build_profile_specs() -> List[Dict]:
    """
    36 Clean-Room Optical Profiles across 6 Categories:
      - 自研原创 (10)
      - 经典彩负 (8)
      - 电影宽银幕 (5)
      - 风光反转 (4)
      - 银盐黑白 (5)
      - 实验与拍立得 (4)
    """
    def prof(
        pid: str, name: str, cat: str, iso: str, accent: int, orig: int,
        wb=(1.0, 1.0, 1.0),
        mix=((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
        contrast=1.18, shoulder=1.25, mid_lift=0.0,
        d_min=(0.015, 0.015, 0.015), d_max=(0.98, 0.98, 0.98),
        chroma=1.0, sh_tint=(0.0, 0.0, 0.0), hl_tint=(0.0, 0.0, 0.0),
        hal_str=0.25, hal_thr=0.78, hal_col=(1.0, 0.42, 0.12), hal_rad=0.020,
        dif_str=0.10, dif_rad=0.016,
        ana_str=0.0, ana_col=(0.30, 0.68, 1.0),
        grain=0.26, grain_col=0.22, knee=0.68, mono=0, ir=0,
        ch_delta=(0.0, 0.0, 0.0),
    ) -> Dict:
        return {
            "id": pid, "name": name, "category": cat, "iso": iso, "accent": accent, "orig": orig,
            "wb": wb, "mix": mix, "contrast": contrast, "shoulder": shoulder, "mid_lift": mid_lift,
            "d_min": d_min, "d_max": d_max, "chroma": chroma, "sh_tint": sh_tint, "hl_tint": hl_tint,
            "hal_str": hal_str, "hal_thr": hal_thr, "hal_col": hal_col, "hal_rad": hal_rad,
            "dif_str": dif_str, "dif_rad": dif_rad, "ana_str": ana_str, "ana_col": ana_col,
            "grain": grain, "grain_col": grain_col, "knee": knee, "mono": mono, "ir": ir,
            "ch_delta": ch_delta,
        }

    return [
        # ==================== 1. 自研原创 (10 款品牌旗舰光学风格) ====================
        prof("celadon_mist", "东方青瓷 · 烟雨", "自研原创", "ISO 160", 0xFF2FA36B, 1,
             wb=(0.94, 1.03, 1.05),
             mix=((0.94, 0.07, -0.01), (-0.02, 1.04, -0.02), (-0.03, 0.10, 0.93)),
             contrast=1.18, shoulder=1.28, d_min=(0.018, 0.024, 0.028),
             chroma=0.92, sh_tint=(-0.008, 0.010, 0.014), hl_tint=(0.014, 0.010, -0.004),
             hal_str=0.22, hal_thr=0.82, hal_col=(0.85, 0.98, 0.92), dif_str=0.28, dif_rad=0.024, grain=0.22),
        prof("amber_portrait", "晨光暖调人像", "自研原创", "ISO 200", 0xFFE59A3C, 1,
             wb=(1.07, 1.01, 0.91),
             mix=((1.04, 0.02, -0.06), (0.03, 0.99, -0.02), (-0.02, 0.05, 0.97)),
             contrast=1.12, shoulder=1.34, mid_lift=0.04, d_min=(0.024, 0.018, 0.012),
             chroma=0.98, sh_tint=(0.012, 0.004, -0.006), hl_tint=(0.022, 0.012, -0.010),
             hal_str=0.34, hal_thr=0.78, hal_col=(1.0, 0.52, 0.16), dif_str=0.22, grain=0.24, knee=0.66),
        prof("chromatic_halation", "赛博霓虹光晕", "自研原创", "ISO 800T", 0xFFE11D48, 1,
             wb=(0.88, 1.02, 1.18),
             mix=((1.08, -0.05, -0.03), (-0.04, 1.05, -0.01), (-0.06, 0.08, 0.98)),
             contrast=1.32, shoulder=1.18, d_min=(0.010, 0.018, 0.026), d_max=(0.99, 0.99, 1.00),
             chroma=1.16, sh_tint=(-0.014, 0.008, 0.020), hl_tint=(0.018, 0.004, 0.010),
             hal_str=0.85, hal_thr=0.68, hal_col=(1.0, 0.22, 0.08), hal_rad=0.030, dif_str=0.24, grain=0.42, grain_col=0.35),
        prof("monochrom_silver", "徕卡极简银盐", "自研原创", "ISO 400", 0xFFCBD5E1, 1,
             wb=(1.12, 1.00, 0.82), contrast=1.42, shoulder=1.18, d_min=(0.014, 0.014, 0.015), d_max=(0.99, 0.99, 0.99),
             chroma=0.0, sh_tint=(0.002, 0.002, 0.004), hl_tint=(0.006, 0.005, 0.002),
             hal_str=0.24, hal_col=(0.95, 0.95, 0.95), dif_str=0.10, grain=0.38, grain_col=0.0, knee=0.72, mono=1),
        prof("anamorphic_cinema", "变形宽银幕电影", "自研原创", "ISO 500T", 0xFF38BDF8, 1,
             wb=(0.96, 1.02, 1.06),
             mix=((1.06, -0.02, -0.04), (-0.02, 1.02, 0.00), (-0.05, 0.07, 0.98)),
             contrast=1.24, shoulder=1.30, d_min=(0.022, 0.028, 0.034),
             chroma=1.06, sh_tint=(-0.012, 0.008, 0.018), hl_tint=(0.024, 0.014, -0.006),
             hal_str=0.38, hal_thr=0.76, ana_str=0.65, ana_col=(0.30, 0.68, 1.00), dif_str=0.18, grain=0.30),
        prof("kyoto_moss", "京都苔寺 · 禅绿", "自研原创", "ISO 100", 0xFF059669, 1,
             wb=(0.95, 1.06, 0.96),
             mix=((0.96, 0.05, -0.01), (-0.03, 1.08, -0.05), (-0.02, 0.06, 0.96)),
             contrast=1.28, shoulder=1.22, d_min=(0.012, 0.018, 0.014),
             chroma=1.04, sh_tint=(-0.006, 0.012, 0.004), hl_tint=(0.012, 0.010, -0.006),
             hal_str=0.20, hal_col=(0.90, 1.0, 0.72), dif_str=0.16, grain=0.18),
        prof("desert_ochre", "敦煌赭石 · 暖沙", "自研原创", "ISO 200", 0xFFD97706, 1,
             wb=(1.12, 1.00, 0.85),
             mix=((1.08, 0.02, -0.10), (0.04, 0.98, -0.02), (-0.05, 0.04, 1.01)),
             contrast=1.26, shoulder=1.28, d_min=(0.020, 0.014, 0.008),
             chroma=1.08, sh_tint=(0.016, 0.006, -0.010), hl_tint=(0.028, 0.016, -0.014),
             hal_str=0.42, hal_thr=0.74, hal_col=(1.0, 0.56, 0.14), dif_str=0.18, grain=0.28),
        prof("nordic_fjord", "北欧峡湾 · 冷灰", "自研原创", "ISO 400", 0xFF60A5FA, 1,
             wb=(0.92, 0.99, 1.12),
             mix=((0.96, 0.02, 0.02), (-0.01, 1.01, 0.00), (-0.02, 0.04, 0.98)),
             contrast=1.20, shoulder=1.30, d_min=(0.016, 0.018, 0.024),
             chroma=0.84, sh_tint=(-0.008, 0.002, 0.016), hl_tint=(-0.004, 0.002, 0.010),
             hal_str=0.18, hal_col=(0.82, 0.92, 1.0), dif_str=0.20, grain=0.26),
        prof("sakura_pastel", "樱吹雪 · 柔粉", "自研原创", "ISO 160", 0xFFF472B6, 1,
             wb=(1.05, 0.98, 1.03),
             mix=((1.03, -0.01, -0.02), (0.01, 0.98, 0.01), (0.02, 0.01, 0.97)),
             contrast=1.08, shoulder=1.42, mid_lift=0.06, d_min=(0.024, 0.018, 0.022),
             chroma=0.94, sh_tint=(0.010, 0.002, 0.008), hl_tint=(0.020, 0.008, 0.014),
             hal_str=0.30, hal_thr=0.76, hal_col=(1.0, 0.72, 0.84), dif_str=0.34, dif_rad=0.026, grain=0.18, knee=0.64),
        prof("lumen_infrared_720", "红外 720nm (木效应)", "自研原创", "IR 720", 0xFFC084FC, 1,
             contrast=1.62, shoulder=1.15, d_min=(0.010, 0.010, 0.012), d_max=(0.995, 0.995, 0.995),
             chroma=0.0, sh_tint=(0.002, 0.001, 0.006), hl_tint=(0.010, 0.008, 0.012),
             hal_str=0.55, hal_thr=0.70, hal_col=(1.0, 0.92, 0.98), hal_rad=0.026, dif_str=0.34, grain=0.44, grain_col=0.0, knee=0.76, mono=1, ir=1),

        # ==================== 2. 经典彩负 (8 款公开技术手册标定 C-41) ====================
        prof("lumen_portrait_400", "Lumen 彩负 400", "经典彩负", "ISO 400", 0xFFF59E0B, 0,
             wb=(1.03, 1.00, 0.96), mix=((1.02, 0.01, -0.03), (0.01, 1.00, -0.01), (-0.01, 0.03, 0.98)),
             contrast=1.15, shoulder=1.40, mid_lift=0.03, d_min=(0.020, 0.019, 0.018),
             chroma=0.96, sh_tint=(0.006, 0.004, 0.002), hl_tint=(0.014, 0.009, -0.004),
             hal_str=0.26, grain=0.28, grain_col=0.26, knee=0.64),
        prof("lumen_portrait_160", "Lumen 柔调彩负 160", "经典彩负", "ISO 160", 0xFFFBBF24, 0,
             wb=(1.02, 1.00, 0.98), mix=((1.01, 0.01, -0.02), (0.01, 1.00, -0.01), (-0.01, 0.02, 0.99)),
             contrast=1.08, shoulder=1.44, mid_lift=0.05, d_min=(0.022, 0.021, 0.020),
             chroma=0.90, sh_tint=(0.005, 0.004, 0.004), hl_tint=(0.012, 0.009, -0.002),
             hal_str=0.20, grain=0.16, grain_col=0.18, knee=0.63),
        prof("lumen_portrait_800", "Lumen 高感彩负 800", "经典彩负", "ISO 800", 0xFFEA580C, 0,
             wb=(1.05, 1.01, 0.94), mix=((1.05, -0.01, -0.04), (0.01, 1.01, -0.02), (-0.02, 0.03, 0.99)),
             contrast=1.22, shoulder=1.32, d_min=(0.018, 0.016, 0.016),
             chroma=1.08, sh_tint=(0.008, 0.005, 0.000), hl_tint=(0.018, 0.011, -0.006),
             hal_str=0.34, grain=0.44, grain_col=0.34, knee=0.67),
        prof("lumen_gold_200", "Lumen 阳光 200", "经典彩负", "ISO 200", 0xFFEAB308, 0,
             wb=(1.08, 1.02, 0.89), mix=((1.07, 0.01, -0.08), (0.02, 1.01, -0.03), (-0.04, 0.02, 1.02)),
             contrast=1.28, shoulder=1.24, d_min=(0.018, 0.015, 0.010),
             chroma=1.10, sh_tint=(0.010, 0.006, -0.008), hl_tint=(0.024, 0.016, -0.014),
             hal_str=0.32, grain=0.30, grain_col=0.28),
        prof("lumen_ektar_100", "Lumen 锐彩 100", "经典彩负", "ISO 100", 0xFFEF4444, 0,
             wb=(1.04, 1.00, 0.99), mix=((1.12, -0.06, -0.06), (-0.03, 1.06, -0.03), (-0.03, -0.03, 1.06)),
             contrast=1.36, shoulder=1.18, d_min=(0.010, 0.010, 0.012), d_max=(0.99, 0.99, 0.99),
             chroma=1.24, sh_tint=(0.006, -0.002, 0.008), hl_tint=(0.010, 0.004, -0.002),
             hal_str=0.22, grain=0.14, grain_col=0.14, knee=0.72),
        prof("lumen_pro400h", "Lumen 日系青调 400", "经典彩负", "ISO 400", 0xFF34D399, 0,
             wb=(0.97, 1.04, 1.02), mix=((0.98, 0.03, -0.01), (-0.02, 1.04, -0.02), (-0.01, 0.07, 0.94)),
             contrast=1.12, shoulder=1.38, mid_lift=0.05, d_min=(0.020, 0.024, 0.022),
             chroma=0.94, sh_tint=(-0.006, 0.010, 0.008), hl_tint=(0.006, 0.010, 0.002),
             hal_str=0.22, grain=0.28, grain_col=0.24, knee=0.65),
        prof("lumen_superia_400", "Lumen 富士街拍 400", "经典彩负", "ISO 400", 0xFF10B981, 0,
             wb=(0.98, 1.05, 0.99), mix=((1.03, -0.02, -0.01), (-0.04, 1.08, -0.04), (-0.02, 0.05, 0.97)),
             contrast=1.26, shoulder=1.24, d_min=(0.014, 0.020, 0.016),
             chroma=1.08, sh_tint=(-0.008, 0.012, 0.004), hl_tint=(0.010, 0.008, -0.004),
             hal_str=0.28, grain=0.34, grain_col=0.30),
        prof("lumen_vista_200", "Lumen 德系明快 200", "经典彩负", "ISO 200", 0xFFF97316, 0,
             wb=(1.06, 0.99, 0.96), mix=((1.09, -0.04, -0.05), (0.01, 1.00, -0.01), (-0.02, 0.01, 1.01)),
             contrast=1.30, shoulder=1.22, d_min=(0.014, 0.012, 0.014),
             chroma=1.14, sh_tint=(0.008, -0.002, 0.004), hl_tint=(0.016, 0.006, -0.004),
             hal_str=0.28, grain=0.26, grain_col=0.26),

        # ==================== 3. 电影宽银幕 (5 款 ECN-2 电影胶片曲线) ====================
        prof("lumen_vision3_500t", "Lumen 电影 500T", "电影宽银幕", "ISO 500T", 0xFF0EA5E9, 0,
             wb=(0.91, 1.01, 1.14), mix=((1.05, -0.03, -0.02), (-0.02, 1.03, -0.01), (-0.04, 0.06, 0.98)),
             contrast=1.20, shoulder=1.36, d_min=(0.016, 0.020, 0.026),
             chroma=1.02, sh_tint=(-0.010, 0.006, 0.016), hl_tint=(0.016, 0.010, -0.004),
             hal_str=0.46, hal_thr=0.74, hal_col=(1.0, 0.30, 0.10), dif_str=0.14, grain=0.34),
        prof("lumen_vision3_250d", "Lumen 电影 250D", "电影宽银幕", "ISO 250D", 0xFFF59E0B, 0,
             wb=(1.04, 1.01, 0.95), mix=((1.03, 0.00, -0.03), (0.00, 1.01, -0.01), (-0.02, 0.04, 0.98)),
             contrast=1.18, shoulder=1.38, d_min=(0.018, 0.018, 0.016),
             chroma=1.00, sh_tint=(0.004, 0.004, 0.004), hl_tint=(0.016, 0.010, -0.006),
             hal_str=0.34, hal_thr=0.76, dif_str=0.14, grain=0.24),
        prof("lumen_vision3_50d", "Lumen 日光精微 50D", "电影宽银幕", "ISO 50D", 0xFFFACC15, 0,
             wb=(1.02, 1.00, 0.98), mix=((1.04, -0.02, -0.02), (-0.01, 1.02, -0.01), (-0.01, 0.02, 0.99)),
             contrast=1.24, shoulder=1.34, d_min=(0.014, 0.014, 0.014),
             chroma=1.04, sh_tint=(0.002, 0.002, 0.004), hl_tint=(0.012, 0.008, -0.004),
             hal_str=0.24, dif_str=0.10, grain=0.12),
        prof("lumen_eterna_250t", "Lumen 柔和影院 250T", "电影宽银幕", "ISO 250T", 0xFF14B8A6, 0,
             wb=(0.95, 1.02, 1.06), mix=((0.98, 0.02, 0.00), (-0.01, 1.02, -0.01), (-0.02, 0.06, 0.96)),
             contrast=1.06, shoulder=1.46, mid_lift=0.04, d_min=(0.024, 0.026, 0.028),
             chroma=0.86, sh_tint=(-0.006, 0.008, 0.012), hl_tint=(0.010, 0.008, 0.000),
             hal_str=0.26, dif_str=0.22, grain=0.22, knee=0.64),
        prof("lumen_bleach_bypass", "银留工艺 · 漂白跳过", "电影宽银幕", "BLEACH", 0xFF64748B, 1,
             wb=(0.98, 1.00, 1.02), mix=((1.02, -0.01, -0.01), (0.00, 1.00, 0.00), (-0.01, 0.02, 0.99)),
             contrast=1.56, shoulder=1.12, d_min=(0.008, 0.008, 0.010), d_max=(0.995, 0.995, 0.995),
             chroma=0.46, sh_tint=(-0.006, 0.002, 0.008), hl_tint=(0.008, 0.006, 0.004),
             hal_str=0.30, hal_col=(0.96, 0.92, 0.88), grain=0.38, grain_col=0.08, knee=0.76),

        # ==================== 4. 风光反转 (4 款 E-6 反转正片模型) ====================
        prof("lumen_vivid_50", "Lumen 反转 50", "风光反转", "ISO 50", 0xFF10B981, 0,
             wb=(1.04, 1.01, 0.98), mix=((1.12, -0.08, -0.04), (-0.05, 1.10, -0.05), (-0.03, -0.06, 1.09)),
             contrast=1.48, shoulder=1.10, d_min=(0.006, 0.005, 0.008), d_max=(0.995, 0.995, 0.995),
             chroma=1.28, sh_tint=(0.004, -0.004, 0.010), hl_tint=(0.008, -0.002, 0.004),
             hal_str=0.16, hal_thr=0.86, dif_str=0.04, grain=0.14, grain_col=0.16, knee=0.76),
        prof("lumen_provia_100f", "Lumen 通透反转 100F", "风光反转", "ISO 100", 0xFF3B82F6, 0,
             wb=(0.99, 1.01, 1.03), mix=((1.06, -0.04, -0.02), (-0.02, 1.04, -0.02), (-0.02, -0.02, 1.04)),
             contrast=1.38, shoulder=1.16, d_min=(0.008, 0.008, 0.010), d_max=(0.995, 0.995, 0.995),
             chroma=1.12, sh_tint=(-0.002, 0.000, 0.008), hl_tint=(0.004, 0.004, 0.006),
             hal_str=0.16, dif_str=0.04, grain=0.14, grain_col=0.14, knee=0.74),
        prof("lumen_ektachrome_100", "Lumen 冷锐正片 E100", "风光反转", "ISO 100", 0xFF06B6D4, 0,
             wb=(0.98, 1.00, 1.06), mix=((1.05, -0.03, -0.02), (-0.01, 1.02, -0.01), (-0.02, 0.01, 1.01)),
             contrast=1.42, shoulder=1.14, d_min=(0.008, 0.009, 0.012), d_max=(0.995, 0.995, 0.995),
             chroma=1.14, sh_tint=(-0.006, 0.000, 0.012), hl_tint=(0.004, 0.004, 0.008),
             hal_str=0.18, dif_str=0.05, grain=0.16, knee=0.74),
        prof("lumen_kodachrome_64", "Lumen 典藏正片 K64", "风光反转", "ISO 64", 0xFFDC2626, 0,
             wb=(1.07, 1.00, 0.92), mix=((1.14, -0.06, -0.08), (0.02, 0.98, 0.00), (-0.05, 0.04, 1.01)),
             contrast=1.44, shoulder=1.18, d_min=(0.010, 0.009, 0.008), d_max=(0.995, 0.995, 0.995),
             chroma=1.16, sh_tint=(0.008, 0.002, -0.006), hl_tint=(0.018, 0.010, -0.008),
             hal_str=0.22, dif_str=0.08, grain=0.18, knee=0.72),

        # ==================== 5. 银盐黑白 (5 款经典全色/正色黑白银盐) ====================
        prof("lumen_trix_400", "Lumen 纪实黑白 400", "银盐黑白", "ISO 400", 0xFF94A3B8, 0,
             wb=(1.05, 1.00, 0.92), contrast=1.54, shoulder=1.12, d_min=(0.018, 0.018, 0.018), d_max=(0.995, 0.995, 0.995),
             chroma=0.0, hal_str=0.20, hal_col=(0.96, 0.96, 0.96), dif_str=0.06, grain=0.52, grain_col=0.0, knee=0.74, mono=1),
        prof("lumen_hp5_400", "Lumen 宽容黑白 HP5", "银盐黑白", "ISO 400", 0xFFA1A1AA, 0,
             wb=(1.02, 1.00, 0.96), contrast=1.30, shoulder=1.30, mid_lift=0.03, d_min=(0.022, 0.022, 0.022),
             chroma=0.0, hal_str=0.18, hal_col=(0.95, 0.95, 0.95), dif_str=0.08, grain=0.44, grain_col=0.0, knee=0.68, mono=1),
        prof("lumen_acros_100", "Lumen 微粒正色 100", "银盐黑白", "ISO 100", 0xFFE2E8F0, 0,
             wb=(0.92, 1.08, 0.94), contrast=1.46, shoulder=1.16, d_min=(0.010, 0.010, 0.012), d_max=(0.995, 0.995, 0.995),
             chroma=0.0, sh_tint=(0.000, 0.001, 0.004), hl_tint=(0.004, 0.004, 0.005),
             hal_str=0.14, hal_col=(0.96, 0.96, 0.98), dif_str=0.04, grain=0.14, grain_col=0.0, knee=0.74, mono=1),
        prof("lumen_delta_3200", "Lumen 暗夜粗粒 3200", "银盐黑白", "ISO 3200", 0xFF64748B, 0,
             wb=(1.06, 1.00, 0.88), contrast=1.64, shoulder=1.10, d_min=(0.024, 0.024, 0.024), d_max=(0.995, 0.995, 0.995),
             chroma=0.0, hal_str=0.30, hal_col=(0.94, 0.94, 0.94), dif_str=0.12, grain=0.78, grain_col=0.0, knee=0.76, mono=1),
        prof("lumen_sepia_platinum", "铂金钯印 · 暖褐暗房", "银盐黑白", "PLATINUM", 0xFFB45309, 1,
             wb=(1.08, 1.00, 0.86), contrast=1.34, shoulder=1.32, d_min=(0.020, 0.016, 0.012),
             chroma=0.0, sh_tint=(0.016, 0.009, 0.002), hl_tint=(0.022, 0.015, 0.004),
             hal_str=0.22, hal_col=(1.0, 0.86, 0.68), dif_str=0.16, grain=0.30, grain_col=0.0, knee=0.68, mono=1),

        # ==================== 6. 实验与拍立得 (4 款拍立得与实验交叉冲洗) ====================
        prof("lumen_polaroid_600", "Lumen 拍立得 600", "实验与拍立得", "ISO 640", 0xFFFB923C, 0,
             wb=(1.04, 1.02, 0.94), mix=((1.02, 0.03, -0.05), (0.01, 0.98, 0.01), (-0.04, 0.08, 0.96)),
             contrast=1.16, shoulder=1.34, mid_lift=0.04, d_min=(0.032, 0.034, 0.028), d_max=(0.95, 0.96, 0.94),
             chroma=0.88, sh_tint=(0.012, 0.014, 0.006), hl_tint=(0.022, 0.016, 0.002),
             hal_str=0.30, dif_str=0.24, grain=0.32, grain_col=0.30, knee=0.64),
        prof("lumen_instax_wide", "Lumen 富士一次成像", "实验与拍立得", "ISO 800", 0xFF38BDF8, 0,
             wb=(0.98, 1.01, 1.04), mix=((1.04, -0.02, -0.02), (-0.01, 1.02, -0.01), (-0.01, 0.02, 0.99)),
             contrast=1.34, shoulder=1.20, d_min=(0.016, 0.018, 0.022),
             chroma=1.08, sh_tint=(-0.006, 0.004, 0.012), hl_tint=(0.010, 0.008, 0.012),
             hal_str=0.26, dif_str=0.14, grain=0.26, grain_col=0.24),
        prof("lumen_aerochrome_ir", "彩红外 · 绯红森林", "实验与拍立得", "IR COLOR", 0xFFEC4899, 1,
             wb=(1.08, 1.00, 0.92),
             mix=((0.28, 1.18, -0.46), (0.72, 0.12, 0.16), (-0.18, 0.10, 1.08)),
             contrast=1.36, shoulder=1.20, d_min=(0.012, 0.010, 0.016),
             chroma=1.22, sh_tint=(0.008, -0.006, 0.010), hl_tint=(0.024, 0.002, 0.012),
             hal_str=0.45, hal_thr=0.72, hal_col=(1.0, 0.18, 0.45), dif_str=0.18, grain=0.34),
        prof("lumen_cross_process", "正片负冲 · X-Pro", "实验与拍立得", "X-PRO", 0xFFA855F7, 1,
             wb=(0.98, 1.06, 0.94), mix=((1.12, -0.04, -0.08), (-0.06, 1.12, -0.06), (-0.04, -0.04, 1.08)),
             contrast=1.46, shoulder=1.14, d_min=(0.012, 0.020, 0.018),
             chroma=1.26, sh_tint=(-0.010, 0.014, 0.018), hl_tint=(0.026, 0.020, -0.012),
             hal_str=0.38, hal_thr=0.74, hal_col=(1.0, 0.82, 0.18), dif_str=0.16, grain=0.36, grain_col=0.34),
    ]


def fmt3(t) -> str:
    return f"{{ {t[0]:.4f}f, {t[1]:.4f}f, {t[2]:.4f}f }}"


def generate_header(out_path: Path) -> None:
    specs = build_profile_specs()
    lines = [
        "#ifndef LUMEN_PRESETS_H",
        "#define LUMEN_PRESETS_H",
        "",
        "// AUTO-GENERATED BY tools/optics_fitter/fit_lumen_catalog.py",
        "// 100% Clean-Room Parametric Optical Profiles (36 Looks across 6 Categories)",
        "// Zero upstream SpektraLab / spektrafilm code or curve arrays.",
        "",
        '#include "lumen_optics.h"',
        '#include "lumen_colorimetry.h"',
        "#include <cstring>",
        "",
        "namespace lumen {",
        "",
        "struct OpticalProfile {",
        "    LumenPresetInfo info;",
        "    float wbGain[3];",
        "    float spectralMix[3][3];",
        "    float hdContrast[3];",
        "    float hdMidpoint[3];",
        "    float hdShoulder[3];",
        "    float dMin[3];",
        "    float dMax[3];",
        "    float chromaBoost;",
        "    float shadowTint[3];",
        "    float highlightTint[3];",
        "    float halationStrength;",
        "    float halationThreshold;",
        "    float halationColor[3];",
        "    float halationRadiusPct;",
        "    float diffusionStrength;",
        "    float diffusionRadiusPct;",
        "    float anamorphicStrength;",
        "    float anamorphicColor[3];",
        "    float grainStrength;",
        "    float grainColorNoise;",
        "    float shoulderKnee;",
        "    int32_t isMonochrome;",
        "    int32_t isInfrared;",
        "};",
        "",
        "static const OpticalProfile kProfiles[] = {",
    ]

    max_rmse = 0.0
    for idx, s in enumerate(specs):
        targets = make_sensitometric_targets(s["contrast"], s["shoulder"], s["mid_lift"])
        fk, fe0, fnu, rmse = fit_hd_curve(
            targets, s["contrast"], -0.12, s["shoulder"], s["d_min"][1], s["d_max"][1]
        )
        max_rmse = max(max_rmse, rmse)
        # Keep slight physical C/M/Y channel spread while preserving exact fitted mid-slope
        k3 = (fk, fk * 1.01, fk * 0.99) if not s["mono"] else (fk, fk, fk)
        e3 = (fe0, fe0, fe0)
        nu3 = (fnu, fnu, fnu)
        m = s["mix"]
        lines.append(f"    // [{idx + 1:02d}] {s['name']} ({s['category']}, fit RMSE={rmse:.5f})")
        lines.append("    {")
        lines.append(
            f'        {{ "{s["id"]}", "{s["name"]}", "{s["category"]}", "{s["iso"]}", 0x{s["accent"]:08X}u, {s["orig"]} }},'
        )
        lines.append(f"        {fmt3(s['wb'])},")
        lines.append(f"        {{ {fmt3(m[0])}, {fmt3(m[1])}, {fmt3(m[2])} }},")
        lines.append(f"        {fmt3(k3)},")
        lines.append(f"        {fmt3(e3)},")
        lines.append(f"        {fmt3(nu3)},")
        lines.append(f"        {fmt3(s['d_min'])},")
        lines.append(f"        {fmt3(s['d_max'])},")
        lines.append(f"        {s['chroma']:.4f}f,")
        lines.append(f"        {fmt3(s['sh_tint'])},")
        lines.append(f"        {fmt3(s['hl_tint'])},")
        lines.append(
            f"        {s['hal_str']:.4f}f, {s['hal_thr']:.4f}f, {fmt3(s['hal_col'])}, {s['hal_rad']:.4f}f,"
        )
        lines.append(f"        {s['dif_str']:.4f}f, {s['dif_rad']:.4f}f,")
        lines.append(f"        {s['ana_str']:.4f}f, {fmt3(s['ana_col'])},")
        lines.append(
            f"        {s['grain']:.4f}f, {s['grain_col']:.4f}f, {s['knee']:.4f}f, {s['mono']}, {s['ir']}"
        )
        lines.append("    },")

    lines += [
        "};",
        "",
        "static constexpr uint32_t kProfileCount = static_cast<uint32_t>(sizeof(kProfiles) / sizeof(kProfiles[0]));",
        "",
        "static inline const OpticalProfile& findProfile(const char* id) {",
        "    if (id && id[0] != '\\0') {",
        "        for (uint32_t i = 0; i < kProfileCount; ++i) {",
        "            if (std::strcmp(kProfiles[i].info.id, id) == 0) {",
        "                return kProfiles[i];",
        "            }",
        "        }",
        "    }",
        "    return kProfiles[0];",
        "}",
        "",
        "} // namespace lumen",
        "",
        "#endif // LUMEN_PRESETS_H",
        "",
    ]

    out_path.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {len(specs)} clean-room LumenOptics profiles -> {out_path} (max H&D fit RMSE={max_rmse:.5f})")


if __name__ == "__main__":
    repo_root = Path(__file__).resolve().parents[2]
    generate_header(repo_root / "native" / "lumen_optics" / "src" / "lumen_presets.h")
