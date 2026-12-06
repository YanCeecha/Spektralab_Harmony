package ohos_app_cangjie_entry

import std.math.round

public class DarkroomTheme {
    public static const BG_ROOT: UInt32 = 0x0B0C0F
    public static const BG_CANVAS: UInt32 = 0x07080A
    public static const BG_PANEL: UInt32 = 0x14171D
    public static const BG_CARD: UInt32 = 0x1D212B
    public static const BG_CARD_ACTIVE: UInt32 = 0x2A2318
    public static const BORDER: UInt32 = 0x2A303C
    public static const ACCENT: UInt32 = 0xE59A3C
    public static const ACCENT_SOFT: UInt32 = 0x3D2E18
    public static const TEXT_PRIMARY: UInt32 = 0xF3F4F6
    public static const TEXT_SECONDARY: UInt32 = 0x9CA3AF
    public static const TEXT_MUTED: UInt32 = 0x6B7280
    public static const SUCCESS: UInt32 = 0x34D399
    public static const ERROR: UInt32 = 0xF87171
}

public func formatFixed1(v: Float64): String {
    let scaled = Int64(round(v * 10.0))
    let sign = if (scaled < 0) { "-" } else { "" }
    let absVal = if (scaled < 0) { -scaled } else { scaled }
    let intPart = absVal / 10
    let fracPart = absVal % 10
    return "${sign}${intPart}.${fracPart}"
}

public func formatFixed2(v: Float64): String {
    let scaled = Int64(round(v * 100.0))
    let sign = if (scaled < 0) { "-" } else { "" }
    let absVal = if (scaled < 0) { -scaled } else { scaled }
    let intPart = absVal / 100
    let fracPart = absVal % 100
    let fracStr = if (fracPart < 10) { "0${fracPart}" } else { "${fracPart}" }
    return "${sign}${intPart}.${fracStr}"
}

public func formatSigned2(v: Float64): String {
    let scaled = Int64(round(v * 100.0))
    let sign = if (scaled > 0) { "+" } else if (scaled < 0) { "-" } else { "" }
    let absVal = if (scaled < 0) { -scaled } else { scaled }
    let intPart = absVal / 100
    let fracPart = absVal % 100
    let fracStr = if (fracPart < 10) { "0${fracPart}" } else { "${fracPart}" }
    return "${sign}${intPart}.${fracStr}"
}
