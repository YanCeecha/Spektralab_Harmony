package ohos_app_cangjie_entry.ffi

import std.collection.ArrayList
import std.convert.Parsable

// Exact C ABI mirror of third_party/SpektraLab/engine/include/spektralab/spk_engine.h
// and entry/src/main/cpp/include/spk_ohos_io.h

public const SPK_OK: Int32 = 0
public const SPK_ERR_CANCELLED: Int32 = -7

@C
public struct SpkImage {
    public var data: CPointer<Float32> = CPointer<Float32>()
    public var width: UInt32 = 0
    public var height: UInt32 = 0
    public var channels: UInt32 = 3
}

@C
public struct SpkResult {
    public var rgba16: CPointer<UInt16> = CPointer<UInt16>()
    public var texture: CPointer<Unit> = CPointer<Unit>()
    public var width: UInt32 = 0
    public var height: UInt32 = 0
    public var rowStridePx: UInt32 = 0
    public var elapsedMs: Float64 = 0.0
    public var reprint: Int32 = 0
    public var negativeWasCached: Int32 = 0
    public var progressId: VArray<UInt8, $40> = VArray<UInt8, $40>(repeat: 0)
}

@C
public struct SpkOhosDecodedImage {
    public var rgbF32: CPointer<Float32> = CPointer<Float32>()
    public var width: UInt32 = 0
    public var height: UInt32 = 0
    public var originalWidth: UInt32 = 0
    public var originalHeight: UInt32 = 0
    public var isRaw: Int32 = 0
    public var inputIsLinear: Int32 = 0
    public var inputColorSpace: VArray<UInt8, $32> = VArray<UInt8, $32>(repeat: 0)
    public var rawDecoderInfo: VArray<UInt8, $64> = VArray<UInt8, $64>(repeat: 0)
    public var exifSummary: VArray<UInt8, $192> = VArray<UInt8, $192>(repeat: 0)
    public var exifDate: VArray<UInt8, $32> = VArray<UInt8, $32>(repeat: 0)
}

@C
public struct SpkOhosVulkanInfo {
    public var available: Int32 = 0
    public var apiVersionMajor: UInt32 = 0
    public var apiVersionMinor: UInt32 = 0
    public var apiVersionPatch: UInt32 = 0
    public var maxStorageBufferRange: UInt64 = 0
    public var maxWorkgroupCountX: UInt32 = 0
    public var maxWorkgroupCountY: UInt32 = 0
    public var maxWorkgroupInvocations: UInt32 = 0
    public var maxDescriptorSetStorageBuffers: UInt32 = 0
    public var deviceLocalMemoryMb: UInt64 = 0
    public var deviceName: VArray<UInt8, $256> = VArray<UInt8, $256>(repeat: 0)
    public var errorMessage: VArray<UInt8, $256> = VArray<UInt8, $256>(repeat: 0)
}

// Upstream libspektralab_engine.so C ABI
foreign {
    func spk_engine_create(resourcesDir: CString, device: CPointer<Unit>): CPointer<Unit>
    func spk_engine_destroy(engine: CPointer<Unit>): Unit
    func spk_capabilities(engine: CPointer<Unit>): CString
    func spk_params_schema(engine: CPointer<Unit>): CString
    func spk_memory_report(engine: CPointer<Unit>): CString
    func spk_trim_pool(engine: CPointer<Unit>, keepBytes: UIntNative): UIntNative
    func spk_warm_up(engine: CPointer<Unit>, filmStock: CString, printStock: CString, outJson: CPointer<CPointer<UInt8>>): Int32

    func spk_open(engine: CPointer<Unit>, input: CPointer<SpkImage>, paramsDeltaJson: CString, outJson: CPointer<CPointer<UInt8>>): CPointer<Unit>
    func spk_set_params(session: CPointer<Unit>, paramsDeltaJson: CString, outJson: CPointer<CPointer<UInt8>>): Int32
    func spk_get_params(session: CPointer<Unit>, outJson: CPointer<CPointer<UInt8>>): Int32
    func spk_solve(session: CPointer<Unit>, target: CString, outJson: CPointer<CPointer<UInt8>>): Int32
    func spk_scene_latitude(session: CPointer<Unit>, requestJson: CString, outJson: CPointer<CPointer<UInt8>>): Int32
    func spk_render(session: CPointer<Unit>, tier: CString, out: CPointer<SpkResult>): Int32
    func spk_reprint(session: CPointer<Unit>, tier: CString, out: CPointer<SpkResult>): Int32
    func spk_preview_stock_lut(
        session: CPointer<Unit>,
        printStock: CString,
        tier: CString,
        out: CPointer<SpkResult>,
        outJson: CPointer<CPointer<UInt8>>
    ): Int32
    func spk_print_lut_catalog(engine: CPointer<Unit>): CString
    func spk_cancel(session: CPointer<Unit>, progressId: CPointer<UInt8>): Unit
    func spk_progress(session: CPointer<Unit>, progressId: CPointer<UInt8>, outJson: CPointer<CPointer<UInt8>>): Int32
    func spk_result_free(result: CPointer<SpkResult>): Unit
    func spk_session_release(session: CPointer<Unit>): Unit

    func spk_string_free(s: CString): Unit
    func spk_last_error(engine: CPointer<Unit>): CString
    func spk_build_info(): CString
}

// HarmonyOS thin native I/O, RAW decoder & Display P3 color helper libspk_ohos_io.so
foreign {
    func spk_ohos_probe_vulkan(outInfo: CPointer<SpkOhosVulkanInfo>): Int32
    func spk_ohos_libraw_version(outBuf: CPointer<UInt8>, outCap: UInt32): Unit
    func spk_ohos_decode_fd_to_f32(
        fd: Int32,
        maxLongEdge: UInt32,
        outImg: CPointer<SpkOhosDecodedImage>,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_decode_path_to_f32(
        path: CString,
        maxLongEdge: UInt32,
        outImg: CPointer<SpkOhosDecodedImage>,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_generate_sample_f32(
        width: UInt32,
        height: UInt32,
        outImg: CPointer<SpkOhosDecodedImage>
    ): Int32
    func spk_ohos_free_decoded(img: CPointer<SpkOhosDecodedImage>): Unit
    func spk_ohos_downsample_f32_rgb(
        src: CPointer<SpkOhosDecodedImage>,
        maxLongEdge: UInt32,
        outProxy: CPointer<SpkOhosDecodedImage>
    ): Int32
    func spk_ohos_f32_rgb_to_display_rgba8(
        rgbF32: CPointer<Float32>,
        width: UInt32,
        height: UInt32,
        inputColorSpace: CString,
        inputIsLinear: Int32,
        dstIsP3: Int32,
        outRgba8: CPointer<UInt8>
    ): Unit
    func spk_ohos_f32_rgb_to_rgba8(
        rgbF32: CPointer<Float32>,
        width: UInt32,
        height: UInt32,
        outRgba8: CPointer<UInt8>
    ): Unit
    func spk_ohos_rgba16_to_rgba8(
        rgba16: CPointer<UInt16>,
        width: UInt32,
        height: UInt32,
        rowStridePx: UInt32,
        outRgba8: CPointer<UInt8>
    ): Unit
    func spk_ohos_rgba16_histogram64(
        rgba16: CPointer<UInt16>,
        width: UInt32,
        height: UInt32,
        rowStridePx: UInt32,
        outBins64: CPointer<UInt32>
    ): Unit
    func spk_ohos_rgba16_histogram_rgb64(
        rgba16: CPointer<UInt16>,
        width: UInt32,
        height: UInt32,
        rowStridePx: UInt32,
        outLuma64: CPointer<UInt32>,
        outR64: CPointer<UInt32>,
        outG64: CPointer<UInt32>,
        outB64: CPointer<UInt32>
    ): Unit
    func spk_ohos_setup_edge_fonts(appFilesDir: CString): Unit
    func spk_ohos_haptic_tick(durationMs: Int32): Unit
    func spk_ohos_copy_fd_to_fd(
        srcFd: Int32,
        dstFd: Int32,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_stamp_jpeg_exif(
        jpegPath: CString,
        softwareTag: CString,
        dateTimeOriginal: CString
    ): Int32
    func spk_ohos_pack_rgba16_to_fd(
        rgba16: CPointer<UInt16>,
        width: UInt32,
        height: UInt32,
        rowStridePx: UInt32,
        outFd: Int32,
        mimeType: CString,
        quality: UInt8,
        outputColorSpace: CString,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_pack_rgba16_to_path(
        rgba16: CPointer<UInt16>,
        width: UInt32,
        height: UInt32,
        rowStridePx: UInt32,
        outPath: CString,
        mimeType: CString,
        quality: UInt8,
        outputColorSpace: CString,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_nv21_film_preview_rgba8(
        nv21: CPointer<UInt8>,
        nv21Len: UInt32,
        srcW: UInt32,
        srcH: UInt32,
        rowStride: UInt32,
        rotationDeg: Int32,
        mirrorH: Int32,
        filmStyle: Int32,
        step: UInt32,
        outRgba8: CPointer<UInt8>,
        outW: CPointer<UInt32>,
        outH: CPointer<UInt32>
    ): Unit
    func spk_ohos_pack_rgba8_to_jpeg_path(
        rgba8: CPointer<UInt8>,
        width: UInt32,
        height: UInt32,
        outPath: CString,
        quality: UInt8,
        isDisplayP3: Int32,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_cam_start(
        width: UInt32,
        height: UInt32,
        rotationDeg: Int32,
        mirrorH: Int32,
        filmStyle: Int32,
        outSurfaceId: CPointer<UInt8>,
        surfaceIdCap: UInt32
    ): Int32
    func spk_ohos_cam_update_config(
        rotationDeg: Int32,
        mirrorH: Int32,
        filmStyle: Int32
    ): Unit
    func spk_ohos_cam_request_capture(outJpegPath: CString, framelineMode: Int32): Unit
    func spk_ohos_cam_poll_preview(
        lastSeq: UInt64,
        outRgba8: CPointer<UInt8>,
        outCap: UInt32,
        outW: CPointer<UInt32>,
        outH: CPointer<UInt32>
    ): UInt64
    func spk_ohos_cam_poll_capture(
        outMsg: CPointer<UInt8>,
        msgCap: UInt32
    ): Int32
    func spk_ohos_cam_stop(): Unit
    func spk_ohos_scan_profiles(
        resourcesDir: CString,
        outTsv: CPointer<UInt8>,
        outCap: UInt32
    ): Int32
    func spk_ohos_pack_rgba16_to_tiff_path(
        rgba16: CPointer<UInt16>,
        width: UInt32,
        height: UInt32,
        rowStridePx: UInt32,
        outPath: CString,
        softwareTag: CString,
        outputColorSpace: CString,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_decode_path_to_rgba8(
        path: CString,
        maxLongEdge: UInt32,
        outRgba8: CPointer<UInt8>,
        outCap: UInt32,
        outW: CPointer<UInt32>,
        outH: CPointer<UInt32>
    ): Int32
    func spk_ohos_render_film_thumb_rgba8(
        srcRgba8: CPointer<UInt8>,
        srcW: UInt32,
        srcH: UInt32,
        filmStyle: Int32,
        dstW: UInt32,
        dstH: UInt32,
        outRgba8: CPointer<UInt8>
    ): Unit
    func spk_ohos_compose_gallery_frame_jpeg(
        srcImgPath: CString,
        outPath: CString,
        frameStyle: Int32,
        filmName: CString,
        exifText: CString,
        quality: UInt8,
        isDisplayP3: Int32,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_compose_contact_sheet_jpeg(
        pathsNewlineSep: CString,
        outPath: CString,
        headerTitle: CString,
        filmRebate: CString,
        quality: UInt8,
        isDisplayP3: Int32,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_apply_local_exposure_f32(
        srcRgb: CPointer<Float32>,
        dstRgb: CPointer<Float32>,
        width: UInt32,
        height: UInt32,
        inputIsLinear: Int32,
        skyEv: Float32,
        skyHorizon: Float32,
        subjectEv: Float32,
        subjectCx: Float32,
        subjectCy: Float32,
        brushData: CPointer<Float32>,
        brushCount: UInt32
    ): Unit
    func spk_ohos_lumen_version(outBuf: CPointer<UInt8>, outCap: UInt32): Unit
    func spk_ohos_lumen_list_presets(outTsv: CPointer<UInt8>, outCap: UInt32): Int32
    func spk_ohos_lumen_benchmark(outReport: CPointer<UInt8>, outCap: UInt32): Int32
    func spk_ohos_lumen_render_rgba8_hist(
        srcRgbF32: CPointer<Float32>,
        width: UInt32,
        height: UInt32,
        presetId: CString,
        inputCs: CString,
        outputCs: CString,
        inputIsLinear: Int32,
        exposureEv: Float32,
        gamma: Float32,
        halationAmount: Float32,
        halationActive: Int32,
        diffusionAmount: Float32,
        diffusionActive: Int32,
        grainAmount: Float32,
        grainActive: Int32,
        filmFormatMm: Float32,
        yFilterShift: Float32,
        mFilterShift: Float32,
        printExposure: Float32,
        cameraFilter: CString,
        overscanActive: Int32,
        overscanFormat: CString,
        dateImprintActive: Int32,
        dateImprintText: CString,
        localSkyEv: Float32,
        localSkyHorizon: Float32,
        localSubjectEv: Float32,
        localBrushData: CPointer<Float32>,
        localBrushCount: UInt32,
        outRgba8: CPointer<UInt8>,
        outLuma64: CPointer<UInt32>,
        outR64: CPointer<UInt32>,
        outG64: CPointer<UInt32>,
        outB64: CPointer<UInt32>,
        outElapsedMs: CPointer<Float64>,
        outUsedGpu: CPointer<Int32>
    ): Int32
    func spk_ohos_lumen_render_thumb_rgba8(
        srcRgba8: CPointer<UInt8>,
        srcW: UInt32,
        srcH: UInt32,
        presetId: CString,
        dstW: UInt32,
        dstH: UInt32,
        outRgba8: CPointer<UInt8>
    ): Int32
    func spk_ohos_lumen_export_path(
        srcRgbF32: CPointer<Float32>,
        width: UInt32,
        height: UInt32,
        presetId: CString,
        inputCs: CString,
        outputCs: CString,
        inputIsLinear: Int32,
        exposureEv: Float32,
        gamma: Float32,
        halationAmount: Float32,
        halationActive: Int32,
        diffusionAmount: Float32,
        diffusionActive: Int32,
        grainAmount: Float32,
        grainActive: Int32,
        filmFormatMm: Float32,
        yFilterShift: Float32,
        mFilterShift: Float32,
        printExposure: Float32,
        cameraFilter: CString,
        overscanActive: Int32,
        overscanFormat: CString,
        dateImprintActive: Int32,
        dateImprintText: CString,
        outPath: CString,
        mimeType: CString,
        quality: UInt8,
        softwareTag: CString,
        outElapsedMs: CPointer<Float64>,
        errBuf: CPointer<UInt8>,
        errCap: UInt32
    ): Int32
    func spk_ohos_engine_smoke_test(
        resourcesDir: CString,
        outJson: CPointer<UInt8>,
        outCap: UInt32
    ): Int32
}

public func fixedBytesToString256(arr: VArray<UInt8, $256>): String {
    let bytes = ArrayList<UInt8>()
    for (i in 0..256) {
        let b = arr[i]
        if (b == 0) {
            break
        }
        bytes.add(b)
    }
    return String.fromUtf8(bytes.toArray())
}

public func fixedBytesToString192(arr: VArray<UInt8, $192>): String {
    let bytes = ArrayList<UInt8>()
    for (i in 0..192) {
        let b = arr[i]
        if (b == 0) {
            break
        }
        bytes.add(b)
    }
    return String.fromUtf8(bytes.toArray())
}

public func fixedBytesToString64(arr: VArray<UInt8, $64>): String {
    let bytes = ArrayList<UInt8>()
    for (i in 0..64) {
        let b = arr[i]
        if (b == 0) {
            break
        }
        bytes.add(b)
    }
    return String.fromUtf8(bytes.toArray())
}

public func fixedBytesToString32(arr: VArray<UInt8, $32>): String {
    let bytes = ArrayList<UInt8>()
    for (i in 0..32) {
        let b = arr[i]
        if (b == 0) {
            break
        }
        bytes.add(b)
    }
    return String.fromUtf8(bytes.toArray())
}

public func getLibRawVersion(): String {
    let buf = Array<UInt8>(96, repeat: 0)
    unsafe {
        let handle = acquireArrayRawData(buf)
        try {
            spk_ohos_libraw_version(handle.pointer, UInt32(buf.size))
        } finally {
            releaseArrayRawData(handle)
        }
    }
    let s = cBufToString(buf)
    return if (s.isEmpty()) { "disabled" } else { s }
}

public func triggerHapticTick(durationMs: Int32): Unit {
    unsafe {
        spk_ohos_haptic_tick(durationMs)
    }
}

public func setupEdgeFonts(appFilesDir: String): Unit {
    unsafe {
        let cDir = LibC.mallocCString(appFilesDir)
        try {
            spk_ohos_setup_edge_fonts(cDir)
        } finally {
            LibC.free(cDir)
        }
    }
}

public func copyFdToFd(srcFd: Int32, dstFd: Int32): (Bool, Int64, String) {
    let errBuf = Array<UInt8>(256, repeat: 0)
    let rc: Int32 = unsafe {
        let handle = acquireArrayRawData(errBuf)
        try {
            spk_ohos_copy_fd_to_fd(srcFd, dstFd, handle.pointer, UInt32(errBuf.size))
        } finally {
            releaseArrayRawData(handle)
        }
    }
    if (rc <= 0) {
        let err = cBufToString(errBuf)
        return (false, 0, if (err.isEmpty()) { "copy returned ${rc}" } else { err })
    }
    return (true, Int64(rc), "OK")
}

public func stampExportJpegExif(jpegPath: String, softwareTag: String, dateTimeOriginal: String): Unit {
    unsafe {
        let cPath = LibC.mallocCString(jpegPath)
        let cSoft = LibC.mallocCString(softwareTag)
        let cDate = LibC.mallocCString(dateTimeOriginal)
        try {
            spk_ohos_stamp_jpeg_exif(cPath, cSoft, cDate)
        } finally {
            LibC.free(cDate)
            LibC.free(cSoft)
            LibC.free(cPath)
        }
    }
}

public func cBufToString(buf: Array<UInt8>): String {
    var len: Int64 = 0
    while (len < buf.size && buf[len] != 0) {
        len += 1
    }
    if (len == 0) {
        return ""
    }
    return String.fromUtf8(buf[0..len])
}

public struct VulkanDiagnostics {
    public let available: Bool
    public let deviceName: String
    public let apiVersion: String
    public let maxStorageBufferMB: UInt64
    public let maxWorkgroupX: UInt32
    public let maxWorkgroupY: UInt32
    public let maxWorkgroupInvocations: UInt32
    public let maxStorageBuffers: UInt32
    public let deviceLocalMemoryMB: UInt64
    public let errorMessage: String
    public let shouldUseStriped: Bool

    public init(
        available: Bool,
        deviceName: String,
        apiVersion: String,
        maxStorageBufferMB: UInt64,
        maxWorkgroupX: UInt32,
        maxWorkgroupY: UInt32,
        maxWorkgroupInvocations: UInt32,
        maxStorageBuffers: UInt32,
        deviceLocalMemoryMB: UInt64,
        errorMessage: String
    ) {
        this.available = available
        this.deviceName = deviceName
        this.apiVersion = apiVersion
        this.maxStorageBufferMB = maxStorageBufferMB
        this.maxWorkgroupX = maxWorkgroupX
        this.maxWorkgroupY = maxWorkgroupY
        this.maxWorkgroupInvocations = maxWorkgroupInvocations
        this.maxStorageBuffers = maxStorageBuffers
        this.deviceLocalMemoryMB = deviceLocalMemoryMB
        this.errorMessage = errorMessage
        // Mobile GPUs (e.g. Adreno/Maleoon) with <= 256 MiB maxStorageBufferRange
        // benefit from upstream striped execution on high-resolution frames.
        this.shouldUseStriped = (maxStorageBufferMB > 0 && maxStorageBufferMB <= 256)
    }
}

public func probeVulkanDevice(): VulkanDiagnostics {
    var info = SpkOhosVulkanInfo()
    unsafe {
        spk_ohos_probe_vulkan(inout info)
    }
    let name = fixedBytesToString256(info.deviceName)
    let err = fixedBytesToString256(info.errorMessage)
    let ver = "${info.apiVersionMajor}.${info.apiVersionMinor}.${info.apiVersionPatch}"
    let maxMb = info.maxStorageBufferRange / (1024 * 1024)
    return VulkanDiagnostics(
        info.available != 0,
        if (name.isEmpty()) { "Unknown GPU" } else { name },
        ver,
        maxMb,
        info.maxWorkgroupCountX,
        info.maxWorkgroupCountY,
        info.maxWorkgroupInvocations,
        info.maxDescriptorSetStorageBuffers,
        info.deviceLocalMemoryMb,
        err
    )
}

public func convertNv21FilmPreview(
    nv21: Array<UInt8>,
    srcW: UInt32,
    srcH: UInt32,
    rowStride: UInt32,
    rotationDeg: Int32,
    mirrorH: Bool,
    filmStyle: Int32,
    step: UInt32
): (Array<UInt8>, UInt32, UInt32) {
    let s: UInt32 = if (step >= 2) { 2 } else { 1 }
    let rot = ((rotationDeg % 360) + 360) % 360
    let estW = if (rot == 90 || rot == 270) { srcH / s } else { srcW / s }
    let estH = if (rot == 90 || rot == 270) { srcW / s } else { srcH / s }
    if (estW == 0 || estH == 0 || nv21.size == 0) {
        return (Array<UInt8>(), 0, 0)
    }
    let outRgba = Array<UInt8>(Int64(estW) * Int64(estH) * 4, repeat: 0)
    var outW: UInt32 = estW
    var outH: UInt32 = estH
    unsafe {
        let srcHandle = acquireArrayRawData(nv21)
        let dstHandle = acquireArrayRawData(outRgba)
        try {
            spk_ohos_nv21_film_preview_rgba8(
                srcHandle.pointer,
                UInt32(nv21.size),
                srcW,
                srcH,
                rowStride,
                rotationDeg,
                if (mirrorH) { 1 } else { 0 },
                filmStyle,
                s,
                dstHandle.pointer,
                inout outW,
                inout outH
            )
        } finally {
            releaseArrayRawData(dstHandle)
            releaseArrayRawData(srcHandle)
        }
    }
    return (outRgba, outW, outH)
}

public func packRgba8ToJpegPath(
    rgba8: Array<UInt8>,
    width: UInt32,
    height: UInt32,
    outPath: String,
    quality: UInt8,
    isDisplayP3: Bool
): (Bool, String) {
    if (rgba8.size == 0 || width == 0 || height == 0 || outPath.isEmpty()) {
        return (false, "invalid rgba8 buffer")
    }
    let errBuf = Array<UInt8>(256, repeat: 0)
    let rc: Int32 = unsafe {
        let cPath = LibC.mallocCString(outPath)
        let srcHandle = acquireArrayRawData(rgba8)
        let errHandle = acquireArrayRawData(errBuf)
        try {
            spk_ohos_pack_rgba8_to_jpeg_path(
                srcHandle.pointer,
                width,
                height,
                cPath,
                quality,
                if (isDisplayP3) { 1 } else { 0 },
                errHandle.pointer,
                UInt32(errBuf.size)
            )
        } finally {
            releaseArrayRawData(errHandle)
            releaseArrayRawData(srcHandle)
            LibC.free(cPath)
        }
    }
    if (rc != 0) {
        return (false, cBufToString(errBuf))
    }
    return (true, "OK")
}

public func camReceiverStart(
    width: UInt32,
    height: UInt32,
    rotationDeg: Int32,
    mirrorH: Bool,
    filmStyle: Int32
): (Bool, String) {
    let sidBuf = Array<UInt8>(64, repeat: 0)
    let rc: Int32 = unsafe {
        let handle = acquireArrayRawData(sidBuf)
        try {
            spk_ohos_cam_start(
                width,
                height,
                rotationDeg,
                if (mirrorH) { 1 } else { 0 },
                filmStyle,
                handle.pointer,
                UInt32(sidBuf.size)
            )
        } finally {
            releaseArrayRawData(handle)
        }
    }
    if (rc != 0) {
        return (false, "native cam start error ${rc}")
    }
    return (true, cBufToString(sidBuf))
}

public func camReceiverUpdateConfig(rotationDeg: Int32, mirrorH: Bool, filmStyle: Int32): Unit {
    unsafe {
        spk_ohos_cam_update_config(rotationDeg, if (mirrorH) { 1 } else { 0 }, filmStyle)
    }
}

public func camReceiverRequestCapture(outJpegPath: String, framelineMode: Int32): Unit {
    unsafe {
        let cPath = LibC.mallocCString(outJpegPath)
        try {
            spk_ohos_cam_request_capture(cPath, framelineMode)
        } finally {
            LibC.free(cPath)
        }
    }
}

public func camReceiverPollPreview(
    lastSeq: UInt64,
    dstRgba: Array<UInt8>
): (UInt64, UInt32, UInt32) {
    if (dstRgba.size == 0) {
        return (0, 0, 0)
    }
    var outW: UInt32 = 0
    var outH: UInt32 = 0
    let seq: UInt64 = unsafe {
        let handle = acquireArrayRawData(dstRgba)
        try {
            spk_ohos_cam_poll_preview(
                lastSeq,
                handle.pointer,
                UInt32(dstRgba.size),
                inout outW,
                inout outH
            )
        } finally {
            releaseArrayRawData(handle)
        }
    }
    return (seq, outW, outH)
}

public func camReceiverPollCapture(): (Int32, String) {
    let msgBuf = Array<UInt8>(512, repeat: 0)
    let st: Int32 = unsafe {
        let handle = acquireArrayRawData(msgBuf)
        try {
            spk_ohos_cam_poll_capture(handle.pointer, UInt32(msgBuf.size))
        } finally {
            releaseArrayRawData(handle)
        }
    }
    if (st == 0) {
        return (0, "")
    }
    return (st, cBufToString(msgBuf))
}

public func camReceiverStop(): Unit {
    unsafe {
        spk_ohos_cam_stop()
    }
}

public func scanBundledProfiles(resourcesDir: String): String {
    let outBuf = Array<UInt8>(32768, repeat: 0)
    let count: Int32 = unsafe {
        let cDir = LibC.mallocCString(resourcesDir)
        let handle = acquireArrayRawData(outBuf)
        try {
            spk_ohos_scan_profiles(cDir, handle.pointer, UInt32(outBuf.size))
        } finally {
            releaseArrayRawData(handle)
            LibC.free(cDir)
        }
    }
    if (count <= 0) {
        return ""
    }
    return cBufToString(outBuf)
}

public func decodePathToRgba8(path: String, maxLongEdge: UInt32): (Array<UInt8>, UInt32, UInt32) {
    if (path.isEmpty()) {
        return (Array<UInt8>(), 0, 0)
    }
    let cap = Int64(maxLongEdge) * Int64(maxLongEdge) * 4
    let buf = Array<UInt8>(if (cap > 0) { cap } else { 640 * 640 * 4 }, repeat: 0)
    var outW: UInt32 = 0
    var outH: UInt32 = 0
    let rc: Int32 = unsafe {
        let cPath = LibC.mallocCString(path)
        let hdl = acquireArrayRawData(buf)
        try {
            spk_ohos_decode_path_to_rgba8(cPath, maxLongEdge, hdl.pointer, UInt32(buf.size), inout outW, inout outH)
        } finally {
            releaseArrayRawData(hdl)
            LibC.free(cPath)
        }
    }
    if (rc != 0 || outW == 0 || outH == 0) {
        return (Array<UInt8>(), 0, 0)
    }
    let exactBytes = Int64(outW) * Int64(outH) * 4
    if (exactBytes == buf.size) {
        return (buf, outW, outH)
    }
    return (buf.slice(0, exactBytes), outW, outH)
}

public func renderFilmThumbRgba8(
    srcRgba: Array<UInt8>,
    srcW: UInt32,
    srcH: UInt32,
    filmStyle: Int32,
    dstW: UInt32,
    dstH: UInt32
): Array<UInt8> {
    if (srcRgba.size == 0 || srcW == 0 || srcH == 0 || dstW == 0 || dstH == 0) {
        return Array<UInt8>()
    }
    let outBuf = Array<UInt8>(Int64(dstW) * Int64(dstH) * 4, repeat: 0)
    unsafe {
        let srcHdl = acquireArrayRawData(srcRgba)
        let dstHdl = acquireArrayRawData(outBuf)
        try {
            spk_ohos_render_film_thumb_rgba8(
                srcHdl.pointer, srcW, srcH, filmStyle, dstW, dstH, dstHdl.pointer
            )
        } finally {
            releaseArrayRawData(dstHdl)
            releaseArrayRawData(srcHdl)
        }
    }
    return outBuf
}

public func composeGalleryFrameJpeg(
    srcImgPath: String,
    outPath: String,
    frameStyle: Int32,
    filmName: String,
    exifText: String,
    quality: UInt8,
    isDisplayP3: Bool
): (Bool, String) {
    let errBuf = Array<UInt8>(256, repeat: 0)
    let rc: Int32 = unsafe {
        let cSrc = LibC.mallocCString(srcImgPath)
        let cOut = LibC.mallocCString(outPath)
        let cFilm = LibC.mallocCString(filmName)
        let cExif = LibC.mallocCString(exifText)
        let errHdl = acquireArrayRawData(errBuf)
        try {
            spk_ohos_compose_gallery_frame_jpeg(
                cSrc, cOut, frameStyle, cFilm, cExif, quality,
                if (isDisplayP3) { 1 } else { 0 },
                errHdl.pointer, UInt32(errBuf.size)
            )
        } finally {
            releaseArrayRawData(errHdl)
            LibC.free(cExif)
            LibC.free(cFilm)
            LibC.free(cOut)
            LibC.free(cSrc)
        }
    }
    if (rc != 0) {
        return (false, cBufToString(errBuf))
    }
    return (true, "OK")
}

public func composeContactSheetJpeg(
    framePaths: Array<String>,
    outPath: String,
    headerTitle: String,
    filmRebate: String,
    quality: UInt8,
    isDisplayP3: Bool
): (Bool, String) {
    var joined = ""
    for (p in framePaths) {
        if (!p.isEmpty()) {
            if (!joined.isEmpty()) {
                joined += "\n"
            }
            joined += p
        }
    }
    if (joined.isEmpty()) {
        return (false, "没有可用于拼合联系表的底片")
    }
    let errBuf = Array<UInt8>(256, repeat: 0)
    let rc: Int32 = unsafe {
        let cPaths = LibC.mallocCString(joined)
        let cOut = LibC.mallocCString(outPath)
        let cHdr = LibC.mallocCString(headerTitle)
        let cReb = LibC.mallocCString(filmRebate)
        let errHdl = acquireArrayRawData(errBuf)
        try {
            spk_ohos_compose_contact_sheet_jpeg(
                cPaths, cOut, cHdr, cReb, quality,
                if (isDisplayP3) { 1 } else { 0 },
                errHdl.pointer, UInt32(errBuf.size)
            )
        } finally {
            releaseArrayRawData(errHdl)
            LibC.free(cReb)
            LibC.free(cHdr)
            LibC.free(cOut)
            LibC.free(cPaths)
        }
    }
    if (rc != 0) {
        return (false, cBufToString(errBuf))
    }
    return (true, "OK")
}

public func getLumenVersion(): String {
    let buf = Array<UInt8>(192, repeat: 0)
    unsafe {
        let hdl = acquireArrayRawData(buf)
        try {
            spk_ohos_lumen_version(hdl.pointer, UInt32(buf.size))
        } finally {
            releaseArrayRawData(hdl)
        }
    }
    return cBufToString(buf)
}

public func listLumenPresetsTsv(): String {
    let buf = Array<UInt8>(8192, repeat: 0)
    let count: Int32 = unsafe {
        let hdl = acquireArrayRawData(buf)
        try {
            spk_ohos_lumen_list_presets(hdl.pointer, UInt32(buf.size))
        } finally {
            releaseArrayRawData(hdl)
        }
    }
    if (count <= 0) {
        return ""
    }
    return cBufToString(buf)
}

public func runLumenBenchmark(): String {
    let buf = Array<UInt8>(1024, repeat: 0)
    unsafe {
        let hdl = acquireArrayRawData(buf)
        try {
            spk_ohos_lumen_benchmark(hdl.pointer, UInt32(buf.size))
        } finally {
            releaseArrayRawData(hdl)
        }
    }
    return cBufToString(buf)
}

public func renderLumenThumbRgba8(
    srcRgba: Array<UInt8>,
    srcW: UInt32,
    srcH: UInt32,
    presetId: String,
    dstW: UInt32,
    dstH: UInt32
): Array<UInt8> {
    if (srcRgba.size == 0 || srcW == 0 || srcH == 0 || dstW == 0 || dstH == 0) {
        return Array<UInt8>()
    }
    let outBuf = Array<UInt8>(Int64(dstW) * Int64(dstH) * 4, repeat: 0)
    let rc: Int32 = unsafe {
        let cPreset = LibC.mallocCString(presetId)
        let srcHdl = acquireArrayRawData(srcRgba)
        let dstHdl = acquireArrayRawData(outBuf)
        try {
            spk_ohos_lumen_render_thumb_rgba8(
                srcHdl.pointer, srcW, srcH, cPreset, dstW, dstH, dstHdl.pointer
            )
        } finally {
            releaseArrayRawData(dstHdl)
            releaseArrayRawData(srcHdl)
            LibC.free(cPreset)
        }
    }
    if (rc != 0) {
        return Array<UInt8>()
    }
    return outBuf
}

public func runEngineSmokeTest(resourcesDir: String): String {
    let outBuf = Array<UInt8>(2048, repeat: 0)
    unsafe {
        let cDir = LibC.mallocCString(resourcesDir)
        let handle = acquireArrayRawData(outBuf)
        try {
            spk_ohos_engine_smoke_test(cDir, handle.pointer, UInt32(outBuf.size))
        } finally {
            releaseArrayRawData(handle)
            LibC.free(cDir)
        }
    }
    return cBufToString(outBuf)
}

public class DecodedPhotoResult {
    public let ok: Bool
    public let message: String
    public let origRgba: Array<UInt8>
    public let width: UInt32
    public let height: UInt32
    public let originalWidth: UInt32
    public let originalHeight: UInt32
    public let isRaw: Bool
    public let inputIsLinear: Bool
    public let inputColorSpace: String
    public let rawDecoderInfo: String
    public let origIsDisplayP3: Bool
    public let exifSummary: String
    public let exifDate: String

    public init(
        ok: Bool,
        message: String,
        origRgba: Array<UInt8>,
        width: UInt32,
        height: UInt32,
        originalWidth: UInt32,
        originalHeight: UInt32,
        isRaw: Bool,
        inputIsLinear: Bool,
        inputColorSpace: String,
        rawDecoderInfo: String,
        origIsDisplayP3: Bool,
        exifSummary: String,
        exifDate: String
    ) {
        this.ok = ok
        this.message = message
        this.origRgba = origRgba
        this.width = width
        this.height = height
        this.originalWidth = originalWidth
        this.originalHeight = originalHeight
        this.isRaw = isRaw
        this.inputIsLinear = inputIsLinear
        this.inputColorSpace = inputColorSpace
        this.rawDecoderInfo = rawDecoderInfo
        this.origIsDisplayP3 = origIsDisplayP3
        this.exifSummary = exifSummary
        this.exifDate = exifDate
    }

    public static func fail(msg: String): DecodedPhotoResult {
        return DecodedPhotoResult(false, msg, Array<UInt8>(), 0, 0, 0, 0, false, false, "sRGB", "", false, "", "")
    }
}

public class RenderedFrame {
    public let rgba8: Array<UInt8>
    public let width: UInt32
    public let height: UInt32
    public let elapsedMs: Float64
    public let reprint: Bool
    public let outputColorSpace: String
    public let histogram64: Array<UInt32>
    public let histR64: Array<UInt32>
    public let histG64: Array<UInt32>
    public let histB64: Array<UInt32>

    public init(
        rgba8: Array<UInt8>,
        width: UInt32,
        height: UInt32,
        elapsedMs: Float64,
        reprint: Bool,
        outputColorSpace: String,
        histogram64: Array<UInt32>,
        histR64: Array<UInt32>,
        histG64: Array<UInt32>,
        histB64: Array<UInt32>
    ) {
        this.rgba8 = rgba8
        this.width = width
        this.height = height
        this.elapsedMs = elapsedMs
        this.reprint = reprint
        this.outputColorSpace = outputColorSpace
        this.histogram64 = histogram64
        this.histR64 = histR64
        this.histG64 = histG64
        this.histB64 = histB64
    }
}

public class NativeEngineHost {
    private var enginePtr: CPointer<Unit> = CPointer<Unit>()
    private var sessionPtr: CPointer<Unit> = CPointer<Unit>()
    private var currentWidth: UInt32 = 0
    private var currentHeight: UInt32 = 0
    private var cachedDecoded: SpkOhosDecodedImage = SpkOhosDecodedImage()
    private var hasCachedDecoded: Bool = false
    private var cachedProxy: SpkOhosDecodedImage = SpkOhosDecodedImage()
    private var hasCachedProxy: Bool = false
    // V3.6 Zero-Allocation Ping-Pong Preview Buffers (eliminates 4MB GC churn per slider drag!)
    private var lumenPreviewBufA: Array<UInt8> = Array<UInt8>()
    private var lumenPreviewBufB: Array<UInt8> = Array<UInt8>()
    private var lumenPreviewToggle: Bool = false
    private var lumenLocalExpBuf: Array<Float32> = Array<Float32>()

    private func releaseCachedDecoded(): Unit {
        if (hasCachedProxy) {
            var tmpP = cachedProxy
            cachedProxy = SpkOhosDecodedImage()
            hasCachedProxy = false
            unsafe {
                spk_ohos_free_decoded(inout tmpP)
            }
        }
        if (hasCachedDecoded) {
            var tmp = cachedDecoded
            cachedDecoded = SpkOhosDecodedImage()
            hasCachedDecoded = false
            unsafe {
                spk_ohos_free_decoded(inout tmp)
            }
        }
    }

    private func acquireLumenPreviewBuf(byteLen: Int64): Array<UInt8> {
        lumenPreviewToggle = !lumenPreviewToggle
        if (lumenPreviewToggle) {
            if (lumenPreviewBufA.size != byteLen) {
                lumenPreviewBufA = Array<UInt8>(byteLen, repeat: 0)
            }
            return lumenPreviewBufA
        } else {
            if (lumenPreviewBufB.size != byteLen) {
                lumenPreviewBufB = Array<UInt8>(byteLen, repeat: 0)
            }
            return lumenPreviewBufB
        }
    }

    public prop isReady: Bool {
        get() { !enginePtr.isNull() }
    }

    public prop hasSession: Bool {
        get() { !sessionPtr.isNull() }
    }

    public prop sourceWidth: UInt32 {
        get() { currentWidth }
    }

    public prop sourceHeight: UInt32 {
        get() { currentHeight }
    }

    public func initialize(resourcesDir: String): (Bool, String) {
        destroy()
        unsafe {
            let cDir = LibC.mallocCString(resourcesDir)
            try {
                enginePtr = spk_engine_create(cDir, CPointer<Unit>())
                if (enginePtr.isNull()) {
                    let errCStr = spk_last_error(CPointer<Unit>())
                    let errMsg = if (errCStr.isNull()) { "spk_engine_create returned null" } else { errCStr.toString() }
                    return (false, errMsg)
                }
            } finally {
                LibC.free(cDir)
            }
        }
        return (true, "OK")
    }

    public func getBuildInfo(): String {
        unsafe {
            let s = spk_build_info()
            return if (s.isNull()) { "unknown" } else { s.toString() }
        }
    }

    public func getCapabilitiesJson(): String {
        if (enginePtr.isNull()) {
            return "{}"
        }
        unsafe {
            let s = spk_capabilities(enginePtr)
            return if (s.isNull()) { "{}" } else { s.toString() }
        }
    }

    public func getMemoryReportJson(): String {
        if (enginePtr.isNull()) {
            return "{}"
        }
        unsafe {
            let s = spk_memory_report(enginePtr)
            return if (s.isNull()) { "{}" } else { s.toString() }
        }
    }

    public func trimPool(keepBytes: UInt64): UInt64 {
        if (enginePtr.isNull()) {
            return 0
        }
        unsafe {
            return UInt64(spk_trim_pool(enginePtr, UIntNative(keepBytes)))
        }
    }

    public func warmUp(filmStock: String, printStock: String): Bool {
        if (enginePtr.isNull()) {
            return false
        }
        var outJsonPtr = CPointer<UInt8>()
        let st: Int32 = unsafe {
            let cFilm = LibC.mallocCString(filmStock)
            let cPrint = LibC.mallocCString(printStock)
            try {
                let code = spk_warm_up(enginePtr, cFilm, cPrint, inout outJsonPtr)
                if (!outJsonPtr.isNull()) {
                    spk_string_free(CString(outJsonPtr))
                }
                code
            } finally {
                LibC.free(cPrint)
                LibC.free(cFilm)
            }
        }
        return st == SPK_OK
    }

    public func getPrintLutCatalogJson(): String {
        if (enginePtr.isNull()) {
            return "{}"
        }
        unsafe {
            let s = spk_print_lut_catalog(enginePtr)
            return if (s.isNull()) { "{}" } else { s.toString() }
        }
    }

    public func cancelSession(): Unit {
        let ptr = sessionPtr
        if (!ptr.isNull()) {
            unsafe {
                // Pass NULL progress_id so engine.cpp cancels whichever render is currently in flight
                spk_cancel(ptr, CPointer<UInt8>())
            }
        }
    }

    public func closeSession(): Unit {
        if (!sessionPtr.isNull()) {
            unsafe {
                spk_session_release(sessionPtr)
            }
            sessionPtr = CPointer<Unit>()
        }
        currentWidth = 0
        currentHeight = 0
    }

    public func openSampleImage(
        width: UInt32,
        height: UInt32,
        dstIsP3: Bool,
        buildParamsJson: (String, Bool) -> String
    ): DecodedPhotoResult {
        if (enginePtr.isNull()) {
            return DecodedPhotoResult.fail("Engine not initialized")
        }
        var decoded = SpkOhosDecodedImage()
        let rc = unsafe { spk_ohos_generate_sample_f32(width, height, inout decoded) }
        if (rc != 0 || decoded.rgbF32.isNull()) {
            return DecodedPhotoResult.fail("Failed to generate sample image")
        }
        return openDecodedImage(decoded, dstIsP3, buildParamsJson)
    }

    public func openImageFromFd(
        fd: Int32,
        maxLongEdge: UInt32,
        dstIsP3: Bool,
        buildParamsJson: (String, Bool) -> String
    ): DecodedPhotoResult {
        if (enginePtr.isNull()) {
            return DecodedPhotoResult.fail("Engine not initialized")
        }
        var decoded = SpkOhosDecodedImage()
        let errBuf = Array<UInt8>(256, repeat: 0)
        let rc: Int32 = unsafe {
            let errHandle = acquireArrayRawData(errBuf)
            try {
                spk_ohos_decode_fd_to_f32(fd, maxLongEdge, inout decoded, errHandle.pointer, UInt32(errBuf.size))
            } finally {
                releaseArrayRawData(errHandle)
            }
        }
        if (rc != 0 || decoded.rgbF32.isNull()) {
            return DecodedPhotoResult.fail("Decode failed: ${cBufToString(errBuf)}")
        }
        return openDecodedImage(decoded, dstIsP3, buildParamsJson)
    }

    private func openDecodedImage(
        decodedIn: SpkOhosDecodedImage,
        dstIsP3: Bool,
        buildParamsJson: (String, Bool) -> String
    ): DecodedPhotoResult {
        var decoded = decodedIn
        closeSession()
        releaseCachedDecoded()

        let origW = decoded.originalWidth
        let origH = decoded.originalHeight
        let isRaw = (decoded.isRaw != 0)
        let isLin = (decoded.inputIsLinear != 0)
        let detectedCs = fixedBytesToString32(decoded.inputColorSpace)
        let inputCs = if (detectedCs.isEmpty()) { "sRGB" } else { detectedCs }
        let rawInfo = fixedBytesToString64(decoded.rawDecoderInfo)
        let exifSum = fixedBytesToString192(decoded.exifSummary)
        let exifDt = fixedBytesToString32(decoded.exifDate)

        // Capture a color-managed RGBA8 copy of the original image for Before/After & Split-Wipe comparison
        // (transforms linear ProPhoto RAW / Display P3 / Adobe RGB cleanly to target display gamut!)
        let origBytes = Int64(decoded.width) * Int64(decoded.height) * 4
        let origRgba = Array<UInt8>(origBytes, repeat: 0)
        unsafe {
            let cInputCs = LibC.mallocCString(inputCs)
            let dstHandle = acquireArrayRawData(origRgba)
            try {
                spk_ohos_f32_rgb_to_display_rgba8(
                    decoded.rgbF32,
                    decoded.width,
                    decoded.height,
                    cInputCs,
                    if (isLin) { 1 } else { 0 },
                    if (dstIsP3) { 1 } else { 0 },
                    dstHandle.pointer
                )
            } finally {
                releaseArrayRawData(dstHandle)
                LibC.free(cInputCs)
            }
        }

        let paramsJson = buildParamsJson(inputCs, isLin)

        var img = SpkImage()
        img.data = decoded.rgbF32
        img.width = decoded.width
        img.height = decoded.height
        img.channels = 3

        var outJsonPtr = CPointer<UInt8>()
        var openMsg = ""
        unsafe {
            let cParams = LibC.mallocCString(paramsJson)
            try {
                sessionPtr = spk_open(enginePtr, inout img, cParams, inout outJsonPtr)
                if (!outJsonPtr.isNull()) {
                    let cs = CString(outJsonPtr)
                    openMsg = cs.toString()
                    spk_string_free(cs)
                }
            } finally {
                LibC.free(cParams)
            }
        }

        if (sessionPtr.isNull()) {
            unsafe {
                spk_ohos_free_decoded(inout decoded)
            }
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_open failed" } else { s.toString() }
            }
            return DecodedPhotoResult.fail(errMsg)
        }

        // Retain clean unedited float32 source so Phase 2.1-B Pre-Emulsion Dodge & Burn & Full-Res Export
        // never lose precision, AND build a <=1280px anti-aliased live proxy for 100+ FPS Lumen V3.6 interaction!
        cachedDecoded = decoded
        hasCachedDecoded = true
        var srcCopy = decoded
        var proxy = SpkOhosDecodedImage()
        let proxyRc = unsafe { spk_ohos_downsample_f32_rgb(inout srcCopy, 1280, inout proxy) }
        if (proxyRc == 0 && !proxy.rgbF32.isNull() && proxy.width > 0 && proxy.height > 0) {
            cachedProxy = proxy
            hasCachedProxy = true
        }
        currentWidth = img.width
        currentHeight = img.height
        return DecodedPhotoResult(
            true, openMsg, origRgba, img.width, img.height, origW, origH,
            isRaw, isLin, inputCs, rawInfo, dstIsP3, exifSum, exifDt
        )
    }

    public func reopenWithLocalExposure(
        paramsJson: String,
        skyEv: Float32,
        skyHorizon: Float32,
        subjectEv: Float32,
        subjectCx: Float32,
        subjectCy: Float32,
        brushFloats: Array<Float32>,
        brushCount: UInt32
    ): (Bool, String) {
        if (enginePtr.isNull() || !hasCachedDecoded || cachedDecoded.rgbF32.isNull() || cachedDecoded.width == 0 || cachedDecoded.height == 0) {
            return (false, "当前无可用底片源，无法应用局部加减光")
        }
        let w = cachedDecoded.width
        let h = cachedDecoded.height
        let isIdentity = (skyEv > -0.005 && skyEv < 0.005) &&
            (subjectEv > -0.005 && subjectEv < 0.005) &&
            (brushCount == 0)

        var newSession = CPointer<Unit>()
        var outJsonPtr = CPointer<UInt8>()
        var openMsg = ""

        if (isIdentity) {
            var img = SpkImage()
            img.data = cachedDecoded.rgbF32
            img.width = w
            img.height = h
            img.channels = 3
            unsafe {
                let cParams = LibC.mallocCString(paramsJson)
                try {
                    newSession = spk_open(enginePtr, inout img, cParams, inout outJsonPtr)
                    if (!outJsonPtr.isNull()) {
                        let cs = CString(outJsonPtr)
                        openMsg = cs.toString()
                        spk_string_free(cs)
                    }
                } finally {
                    LibC.free(cParams)
                }
            }
        } else {
            let totalFloats = Int64(w) * Int64(h) * 3
            let modBuf = Array<Float32>(totalFloats, repeat: 0.0)
            let safeCount = if (brushFloats.size >= Int64(brushCount) * 4) { brushCount } else { UInt32(brushFloats.size / 4) }
            unsafe {
                let dstHandle = acquireArrayRawData(modBuf)
                let cParams = LibC.mallocCString(paramsJson)
                try {
                    if (safeCount > 0 && brushFloats.size > 0) {
                        let brushHandle = acquireArrayRawData(brushFloats)
                        try {
                            spk_ohos_apply_local_exposure_f32(
                                cachedDecoded.rgbF32,
                                dstHandle.pointer,
                                w,
                                h,
                                cachedDecoded.inputIsLinear,
                                skyEv,
                                skyHorizon,
                                subjectEv,
                                subjectCx,
                                subjectCy,
                                brushHandle.pointer,
                                safeCount
                            )
                        } finally {
                            releaseArrayRawData(brushHandle)
                        }
                    } else {
                        spk_ohos_apply_local_exposure_f32(
                            cachedDecoded.rgbF32,
                            dstHandle.pointer,
                            w,
                            h,
                            cachedDecoded.inputIsLinear,
                            skyEv,
                            skyHorizon,
                            subjectEv,
                            subjectCx,
                            subjectCy,
                            CPointer<Float32>(),
                            0
                        )
                    }

                    var img = SpkImage()
                    img.data = dstHandle.pointer
                    img.width = w
                    img.height = h
                    img.channels = 3
                    newSession = spk_open(enginePtr, inout img, cParams, inout outJsonPtr)
                    if (!outJsonPtr.isNull()) {
                        let cs = CString(outJsonPtr)
                        openMsg = cs.toString()
                        spk_string_free(cs)
                    }
                } finally {
                    LibC.free(cParams)
                    releaseArrayRawData(dstHandle)
                }
            }
        }

        if (newSession.isNull()) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "局部加减光重开暗房会话失败" } else { s.toString() }
            }
            return (false, errMsg)
        }

        closeSession()
        sessionPtr = newSession
        currentWidth = w
        currentHeight = h
        return (true, openMsg)
    }

    // V3.6 Clean-Room LumenOptics live renderer (4-Pass Vulkan 1.3 Compute GPU + In-Shader Histogram + <=1280px Live Proxy + Zero-Alloc Ping-Pong)
    public func renderLumenV3(
        presetId: String,
        outputColorSpace: String,
        exposureEv: Float32,
        gamma: Float32,
        halationAmount: Float32,
        halationActive: Bool,
        diffusionAmount: Float32,
        diffusionActive: Bool,
        grainAmount: Float32,
        grainActive: Bool,
        filmFormatMm: Float32,
        yFilterShift: Float32,
        mFilterShift: Float32,
        printExposure: Float32,
        cameraFilter: String,
        overscanActive: Bool,
        overscanFormat: String,
        dateImprintActive: Bool,
        dateImprintText: String,
        skyEv: Float32,
        skyHorizon: Float32,
        subjectEv: Float32,
        brushFloats: Array<Float32>,
        brushCount: UInt32
    ): (Bool, String, Bool, Option<RenderedFrame>) {
        if (!hasCachedDecoded || cachedDecoded.rgbF32.isNull() || cachedDecoded.width == 0 || cachedDecoded.height == 0) {
            return (false, "当前无可用底片源", false, None)
        }
        let useProxy = hasCachedProxy && !cachedProxy.rgbF32.isNull() && cachedProxy.width > 0 && cachedProxy.height > 0
        let srcPtr = if (useProxy) { cachedProxy.rgbF32 } else { cachedDecoded.rgbF32 }
        let w = if (useProxy) { cachedProxy.width } else { cachedDecoded.width }
        let h = if (useProxy) { cachedProxy.height } else { cachedDecoded.height }
        let isLinearInt = if (useProxy) { cachedProxy.inputIsLinear } else { cachedDecoded.inputIsLinear }
        let detectedCs = fixedBytesToString32(cachedDecoded.inputColorSpace)
        let inputCs = if (detectedCs.isEmpty()) { "sRGB" } else { detectedCs }
        let rgba8 = acquireLumenPreviewBuf(Int64(w) * Int64(h) * 4)
        let histL = Array<UInt32>(64, repeat: 0)
        let histR = Array<UInt32>(64, repeat: 0)
        let histG = Array<UInt32>(64, repeat: 0)
        let histB = Array<UInt32>(64, repeat: 0)
        var elapsedMs: Float64 = 0.0
        var usedGpuInt: Int32 = 0

        let hasLocalExp = (skyEv < -0.005 || skyEv > 0.005) || (subjectEv < -0.005 || subjectEv > 0.005) || (brushCount > 0)
        let safeCount = if (brushFloats.size >= Int64(brushCount) * 4) { brushCount } else { UInt32(brushFloats.size / 4) }
        var rc: Int32 = -1

        // V3.8: Up to 64 Dodge & Burn brush stamps + Sky GND + Subject Light execute 100% ON GPU!
        // Zero CPU modBuf pass, 100% fp16x4 source cache hit (~9ms / 110FPS even while painting!).
        if (hasLocalExp && safeCount > 64) {
            let needFloats = Int64(w) * Int64(h) * 3
            if (lumenLocalExpBuf.size != needFloats) {
                lumenLocalExpBuf = Array<Float32>(needFloats, repeat: 0.0)
            }
            let modBuf = lumenLocalExpBuf
            unsafe {
                let modHdl = acquireArrayRawData(modBuf)
                try {
                    let bHdl = acquireArrayRawData(brushFloats)
                    try {
                        spk_ohos_apply_local_exposure_f32(
                            srcPtr, modHdl.pointer, w, h, isLinearInt,
                            skyEv, skyHorizon, subjectEv, 0.5, 0.5, bHdl.pointer, safeCount
                        )
                    } finally {
                        releaseArrayRawData(bHdl)
                    }
                    let cPreset = LibC.mallocCString(presetId)
                    let cInCs = LibC.mallocCString(inputCs)
                    let cOutCs = LibC.mallocCString(outputColorSpace)
                    let cFilt = LibC.mallocCString(cameraFilter)
                    let cOverFmt = LibC.mallocCString(overscanFormat)
                    let cDateTxt = LibC.mallocCString(dateImprintText)
                    let dstHdl = acquireArrayRawData(rgba8)
                    let hlHdl = acquireArrayRawData(histL)
                    let hrHdl = acquireArrayRawData(histR)
                    let hgHdl = acquireArrayRawData(histG)
                    let hbHdl = acquireArrayRawData(histB)
                    try {
                        rc = spk_ohos_lumen_render_rgba8_hist(
                            modHdl.pointer, w, h, cPreset, cInCs, cOutCs, isLinearInt,
                            exposureEv, gamma, halationAmount, if (halationActive) { 1 } else { 0 },
                            diffusionAmount, if (diffusionActive) { 1 } else { 0 },
                            grainAmount, if (grainActive) { 1 } else { 0 },
                            filmFormatMm, yFilterShift, mFilterShift, printExposure, cFilt,
                            if (overscanActive) { 1 } else { 0 }, cOverFmt,
                            if (dateImprintActive) { 1 } else { 0 }, cDateTxt,
                            Float32(0.0), Float32(0.48), Float32(0.0), CPointer<Float32>(), UInt32(0),
                            dstHdl.pointer, hlHdl.pointer, hrHdl.pointer, hgHdl.pointer, hbHdl.pointer,
                            inout elapsedMs, inout usedGpuInt
                        )
                    } finally {
                        releaseArrayRawData(hbHdl)
                        releaseArrayRawData(hgHdl)
                        releaseArrayRawData(hrHdl)
                        releaseArrayRawData(hlHdl)
                        releaseArrayRawData(dstHdl)
                        LibC.free(cDateTxt)
                        LibC.free(cOverFmt)
                        LibC.free(cFilt)
                        LibC.free(cOutCs)
                        LibC.free(cInCs)
                        LibC.free(cPreset)
                    }
                } finally {
                    releaseArrayRawData(modHdl)
                }
            }
        } else {
            unsafe {
                let cPreset = LibC.mallocCString(presetId)
                let cInCs = LibC.mallocCString(inputCs)
                let cOutCs = LibC.mallocCString(outputColorSpace)
                let cFilt = LibC.mallocCString(cameraFilter)
                let cOverFmt = LibC.mallocCString(overscanFormat)
                let cDateTxt = LibC.mallocCString(dateImprintText)
                let dstHdl = acquireArrayRawData(rgba8)
                let hlHdl = acquireArrayRawData(histL)
                let hrHdl = acquireArrayRawData(histR)
                let hgHdl = acquireArrayRawData(histG)
                let hbHdl = acquireArrayRawData(histB)
                try {
                    if (hasLocalExp && safeCount > 0 && brushFloats.size > 0) {
                        let bHdl = acquireArrayRawData(brushFloats)
                        try {
                            rc = spk_ohos_lumen_render_rgba8_hist(
                                srcPtr, w, h, cPreset, cInCs, cOutCs, isLinearInt,
                                exposureEv, gamma, halationAmount, if (halationActive) { 1 } else { 0 },
                                diffusionAmount, if (diffusionActive) { 1 } else { 0 },
                                grainAmount, if (grainActive) { 1 } else { 0 },
                                filmFormatMm, yFilterShift, mFilterShift, printExposure, cFilt,
                                if (overscanActive) { 1 } else { 0 }, cOverFmt,
                                if (dateImprintActive) { 1 } else { 0 }, cDateTxt,
                                skyEv, skyHorizon, subjectEv, bHdl.pointer, safeCount,
                                dstHdl.pointer, hlHdl.pointer, hrHdl.pointer, hgHdl.pointer, hbHdl.pointer,
                                inout elapsedMs, inout usedGpuInt
                            )
                        } finally {
                            releaseArrayRawData(bHdl)
                        }
                    } else {
                        rc = spk_ohos_lumen_render_rgba8_hist(
                            srcPtr, w, h, cPreset, cInCs, cOutCs, isLinearInt,
                            exposureEv, gamma, halationAmount, if (halationActive) { 1 } else { 0 },
                            diffusionAmount, if (diffusionActive) { 1 } else { 0 },
                            grainAmount, if (grainActive) { 1 } else { 0 },
                            filmFormatMm, yFilterShift, mFilterShift, printExposure, cFilt,
                            if (overscanActive) { 1 } else { 0 }, cOverFmt,
                            if (dateImprintActive) { 1 } else { 0 }, cDateTxt,
                            if (hasLocalExp) { skyEv } else { Float32(0.0) },
                            skyHorizon,
                            if (hasLocalExp) { subjectEv } else { Float32(0.0) },
                            CPointer<Float32>(), UInt32(0),
                            dstHdl.pointer, hlHdl.pointer, hrHdl.pointer, hgHdl.pointer, hbHdl.pointer,
                            inout elapsedMs, inout usedGpuInt
                        )
                    }
                } finally {
                    releaseArrayRawData(hbHdl)
                    releaseArrayRawData(hgHdl)
                    releaseArrayRawData(hrHdl)
                    releaseArrayRawData(hlHdl)
                    releaseArrayRawData(dstHdl)
                    LibC.free(cDateTxt)
                    LibC.free(cOverFmt)
                    LibC.free(cFilt)
                    LibC.free(cOutCs)
                    LibC.free(cInCs)
                    LibC.free(cPreset)
                }
            }
        }

        if (rc != 0) {
            return (false, "LumenOptics V3.6 渲染失败 (${rc})", false, None)
        }
        return (true, "OK", usedGpuInt != 0, Some(RenderedFrame(rgba8, w, h, elapsedMs, false, outputColorSpace, histL, histR, histG, histB)))
    }

    public func exportLumenV3ToPath(
        presetId: String,
        outputColorSpace: String,
        exposureEv: Float32,
        gamma: Float32,
        halationAmount: Float32,
        halationActive: Bool,
        diffusionAmount: Float32,
        diffusionActive: Bool,
        grainAmount: Float32,
        grainActive: Bool,
        filmFormatMm: Float32,
        yFilterShift: Float32,
        mFilterShift: Float32,
        printExposure: Float32,
        cameraFilter: String,
        overscanActive: Bool,
        overscanFormat: String,
        dateImprintActive: Bool,
        dateImprintText: String,
        outPath: String,
        mimeType: String,
        quality: UInt8,
        softwareTag: String
    ): (Bool, String, UInt32, UInt32, Float64) {
        if (!hasCachedDecoded || cachedDecoded.rgbF32.isNull() || cachedDecoded.width == 0 || cachedDecoded.height == 0) {
            return (false, "当前无可用底片源", 0, 0, 0.0)
        }
        let w = cachedDecoded.width
        let h = cachedDecoded.height
        let detectedCs = fixedBytesToString32(cachedDecoded.inputColorSpace)
        let inputCs = if (detectedCs.isEmpty()) { "sRGB" } else { detectedCs }
        var elapsedMs: Float64 = 0.0
        let errBuf = Array<UInt8>(256, repeat: 0)
        let rc: Int32 = unsafe {
            let cPreset = LibC.mallocCString(presetId)
            let cInCs = LibC.mallocCString(inputCs)
            let cOutCs = LibC.mallocCString(outputColorSpace)
            let cFilt = LibC.mallocCString(cameraFilter)
            let cOverFmt = LibC.mallocCString(overscanFormat)
            let cDateTxt = LibC.mallocCString(dateImprintText)
            let cPath = LibC.mallocCString(outPath)
            let cMime = LibC.mallocCString(mimeType)
            let cSw = LibC.mallocCString(softwareTag)
            let errHdl = acquireArrayRawData(errBuf)
            try {
                spk_ohos_lumen_export_path(
                    cachedDecoded.rgbF32, w, h, cPreset, cInCs, cOutCs, cachedDecoded.inputIsLinear,
                    exposureEv, gamma, halationAmount, if (halationActive) { 1 } else { 0 },
                    diffusionAmount, if (diffusionActive) { 1 } else { 0 },
                    grainAmount, if (grainActive) { 1 } else { 0 },
                    filmFormatMm, yFilterShift, mFilterShift, printExposure, cFilt,
                    if (overscanActive) { 1 } else { 0 }, cOverFmt,
                    if (dateImprintActive) { 1 } else { 0 }, cDateTxt,
                    cPath, cMime, quality, cSw, inout elapsedMs, errHdl.pointer, UInt32(errBuf.size)
                )
            } finally {
                releaseArrayRawData(errHdl)
                LibC.free(cSw)
                LibC.free(cMime)
                LibC.free(cPath)
                LibC.free(cDateTxt)
                LibC.free(cOverFmt)
                LibC.free(cFilt)
                LibC.free(cOutCs)
                LibC.free(cInCs)
                LibC.free(cPreset)
            }
        }
        if (rc != 0) {
            return (false, cBufToString(errBuf), w, h, elapsedMs)
        }
        return (true, "LumenOptics V3.5 Exported ${w}x${h}", w, h, elapsedMs)
    }

    public func setParams(paramsDeltaJson: String): (Bool, String) {
        if (sessionPtr.isNull()) {
            return (false, "No active session")
        }
        var outJsonPtr = CPointer<UInt8>()
        var reply = ""
        let st: Int32 = unsafe {
            let cParams = LibC.mallocCString(paramsDeltaJson)
            try {
                let code = spk_set_params(sessionPtr, cParams, inout outJsonPtr)
                if (!outJsonPtr.isNull()) {
                    let cs = CString(outJsonPtr)
                    reply = cs.toString()
                    spk_string_free(cs)
                }
                code
            } finally {
                LibC.free(cParams)
            }
        }
        if (st != SPK_OK) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_set_params failed (${st})" } else { s.toString() }
            }
            return (false, errMsg)
        }
        return (true, reply)
    }

    public func solve(target: String): (Bool, String) {
        if (sessionPtr.isNull()) {
            return (false, "No active session")
        }
        var outJsonPtr = CPointer<UInt8>()
        var reply = ""
        let st: Int32 = unsafe {
            let cTarget = LibC.mallocCString(target)
            try {
                let code = spk_solve(sessionPtr, cTarget, inout outJsonPtr)
                if (!outJsonPtr.isNull()) {
                    let cs = CString(outJsonPtr)
                    reply = cs.toString()
                    spk_string_free(cs)
                }
                code
            } finally {
                LibC.free(cTarget)
            }
        }
        if (st != SPK_OK) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_solve failed (${st})" } else { s.toString() }
            }
            return (false, errMsg)
        }
        return (true, reply)
    }

    public func measureSceneLatitude(requestJson: String): (Bool, String) {
        if (sessionPtr.isNull()) {
            return (false, "No active session")
        }
        var outJsonPtr = CPointer<UInt8>()
        var reply = ""
        let st: Int32 = unsafe {
            let cReq = LibC.mallocCString(requestJson)
            try {
                let code = spk_scene_latitude(sessionPtr, cReq, inout outJsonPtr)
                if (!outJsonPtr.isNull()) {
                    let cs = CString(outJsonPtr)
                    reply = cs.toString()
                    spk_string_free(cs)
                }
                code
            } finally {
                LibC.free(cReq)
            }
        }
        if (st != SPK_OK) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_scene_latitude failed (${st})" } else { s.toString() }
            }
            return (false, errMsg)
        }
        return (true, reply)
    }

    private func extractFrameFromResult(resIn: SpkResult, forceReprint: Bool, outputColorSpace: String): RenderedFrame {
        var res = resIn
        let rgbaBytes = Int64(res.width) * Int64(res.height) * 4
        let rgba8 = Array<UInt8>(rgbaBytes, repeat: 0)
        let histL = Array<UInt32>(64, repeat: 0)
        let histR = Array<UInt32>(64, repeat: 0)
        let histG = Array<UInt32>(64, repeat: 0)
        let histB = Array<UInt32>(64, repeat: 0)
        let w = res.width
        let h = res.height
        let elapsed = res.elapsedMs
        let isReprint = forceReprint || (res.reprint != 0)
        unsafe {
            let dstHandle = acquireArrayRawData(rgba8)
            let hlHandle = acquireArrayRawData(histL)
            let hrHandle = acquireArrayRawData(histR)
            let hgHandle = acquireArrayRawData(histG)
            let hbHandle = acquireArrayRawData(histB)
            try {
                spk_ohos_rgba16_to_rgba8(res.rgba16, res.width, res.height, res.rowStridePx, dstHandle.pointer)
                spk_ohos_rgba16_histogram_rgb64(
                    res.rgba16, res.width, res.height, res.rowStridePx,
                    hlHandle.pointer, hrHandle.pointer, hgHandle.pointer, hbHandle.pointer
                )
            } finally {
                releaseArrayRawData(hbHandle)
                releaseArrayRawData(hgHandle)
                releaseArrayRawData(hrHandle)
                releaseArrayRawData(hlHandle)
                releaseArrayRawData(dstHandle)
                spk_result_free(inout res)
            }
        }
        return RenderedFrame(rgba8, w, h, elapsed, isReprint, outputColorSpace, histL, histR, histG, histB)
    }

    public func renderTier(
        tier: String,
        preferReprint!: Bool = false,
        outputColorSpace!: String = "sRGB"
    ): (Bool, String, Option<RenderedFrame>) {
        if (sessionPtr.isNull()) {
            return (false, "No active session", None)
        }
        var res = SpkResult()
        let st: Int32 = unsafe {
            let cTier = LibC.mallocCString(tier)
            try {
                if (preferReprint) {
                    let rp = spk_reprint(sessionPtr, cTier, inout res)
                    if (rp == SPK_OK && !res.rgba16.isNull() && res.width > 0 && res.height > 0) {
                        rp
                    } else {
                        spk_result_free(inout res)
                        res = SpkResult()
                        spk_render(sessionPtr, cTier, inout res)
                    }
                } else {
                    spk_render(sessionPtr, cTier, inout res)
                }
            } finally {
                LibC.free(cTier)
            }
        }
        if (st == SPK_ERR_CANCELLED) {
            unsafe { spk_result_free(inout res) }
            return (false, "CANCELLED", None)
        }
        if (st != SPK_OK || res.rgba16.isNull() || res.width == 0 || res.height == 0) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_render(${tier}) failed (${st})" } else { s.toString() }
            }
            unsafe { spk_result_free(inout res) }
            return (false, errMsg, None)
        }

        let frame = extractFrameFromResult(res, false, outputColorSpace)
        return (true, "OK", Some(frame))
    }

    public func previewStockLut(printStock: String, tier: String): (Bool, String, Option<RenderedFrame>) {
        if (sessionPtr.isNull()) {
            return (false, "No active session", None)
        }
        var res = SpkResult()
        var outJsonPtr = CPointer<UInt8>()
        let st: Int32 = unsafe {
            let cPrint = LibC.mallocCString(printStock)
            let cTier = LibC.mallocCString(tier)
            try {
                let code = spk_preview_stock_lut(sessionPtr, cPrint, cTier, inout res, inout outJsonPtr)
                if (!outJsonPtr.isNull()) {
                    spk_string_free(CString(outJsonPtr))
                }
                code
            } finally {
                LibC.free(cTier)
                LibC.free(cPrint)
            }
        }
        if (st == SPK_ERR_CANCELLED) {
            unsafe { spk_result_free(inout res) }
            return (false, "CANCELLED", None)
        }
        if (st != SPK_OK || res.rgba16.isNull() || res.width == 0 || res.height == 0) {
            unsafe { spk_result_free(inout res) }
            return (false, "LUT unavailable", None)
        }
        // All shipped print_luts.json tables are baked in Display P3 output color space
        let frame = extractFrameFromResult(res, true, "Display P3")
        return (true, "OK", Some(frame))
    }

    public func exportFullToFd(
        fd: Int32,
        mimeType: String,
        quality: UInt8,
        outputColorSpace: String
    ): (Bool, String, UInt32, UInt32, Float64) {
        if (sessionPtr.isNull()) {
            return (false, "No active session", 0, 0, 0.0)
        }
        var res = SpkResult()
        let st: Int32 = unsafe {
            let cTier = LibC.mallocCString("full")
            try {
                spk_render(sessionPtr, cTier, inout res)
            } finally {
                LibC.free(cTier)
            }
        }
        if (st == SPK_ERR_CANCELLED) {
            unsafe { spk_result_free(inout res) }
            return (false, "已取消导出", 0, 0, 0.0)
        }
        if (st != SPK_OK || res.rgba16.isNull() || res.width == 0 || res.height == 0) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_render(full) failed (${st})" } else { s.toString() }
            }
            unsafe { spk_result_free(inout res) }
            return (false, errMsg, 0, 0, 0.0)
        }

        let outW = res.width
        let outH = res.height
        let elapsed = res.elapsedMs
        let errBuf = Array<UInt8>(256, repeat: 0)
        let packRc: Int32 = unsafe {
            let cMime = LibC.mallocCString(mimeType)
            let cOutCs = LibC.mallocCString(outputColorSpace)
            let errHandle = acquireArrayRawData(errBuf)
            try {
                spk_ohos_pack_rgba16_to_fd(
                    res.rgba16, res.width, res.height, res.rowStridePx,
                    fd, cMime, quality, cOutCs, errHandle.pointer, UInt32(errBuf.size)
                )
            } finally {
                releaseArrayRawData(errHandle)
                LibC.free(cOutCs)
                LibC.free(cMime)
                spk_result_free(inout res)
            }
        }

        // Proactively trim GPU compute pool after full-resolution export to prevent mobile OOM
        trimPool(0)

        if (packRc != 0) {
            return (false, "Pack failed: ${cBufToString(errBuf)}", outW, outH, elapsed)
        }
        return (true, "Exported ${outW}x${outH}", outW, outH, elapsed)
    }

    public func exportFullToPath(
        outPath: String,
        mimeType: String,
        quality: UInt8,
        outputColorSpace: String
    ): (Bool, String, UInt32, UInt32, Float64) {
        if (sessionPtr.isNull()) {
            return (false, "No active session", 0, 0, 0.0)
        }
        var res = SpkResult()
        let st: Int32 = unsafe {
            let cTier = LibC.mallocCString("full")
            try {
                spk_render(sessionPtr, cTier, inout res)
            } finally {
                LibC.free(cTier)
            }
        }
        if (st == SPK_ERR_CANCELLED) {
            unsafe { spk_result_free(inout res) }
            return (false, "已取消导出", 0, 0, 0.0)
        }
        if (st != SPK_OK || res.rgba16.isNull() || res.width == 0 || res.height == 0) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_render(full) failed (${st})" } else { s.toString() }
            }
            unsafe { spk_result_free(inout res) }
            return (false, errMsg, 0, 0, 0.0)
        }

        let outW = res.width
        let outH = res.height
        let elapsed = res.elapsedMs
        let errBuf = Array<UInt8>(256, repeat: 0)
        let packRc: Int32 = unsafe {
            let cPath = LibC.mallocCString(outPath)
            let cMime = LibC.mallocCString(mimeType)
            let cOutCs = LibC.mallocCString(outputColorSpace)
            let errHandle = acquireArrayRawData(errBuf)
            try {
                spk_ohos_pack_rgba16_to_path(
                    res.rgba16, res.width, res.height, res.rowStridePx,
                    cPath, cMime, quality, cOutCs, errHandle.pointer, UInt32(errBuf.size)
                )
            } finally {
                releaseArrayRawData(errHandle)
                LibC.free(cOutCs)
                LibC.free(cMime)
                LibC.free(cPath)
                spk_result_free(inout res)
            }
        }

        trimPool(0)

        if (packRc != 0) {
            return (false, "Pack failed: ${cBufToString(errBuf)}", outW, outH, elapsed)
        }
        return (true, "Exported ${outW}x${outH}", outW, outH, elapsed)
    }

    // Lock-free progress query during active full-resolution render (spk_progress)
    public func queryProgress(): (String, Float64) {
        let sess = sessionPtr
        if (sess.isNull()) {
            return ("", 0.0)
        }
        var outJsonPtr = CPointer<UInt8>()
        var jsonStr = ""
        let st: Int32 = unsafe {
            let code = spk_progress(sess, CPointer<UInt8>(), inout outJsonPtr)
            if (!outJsonPtr.isNull()) {
                let cs = CString(outJsonPtr)
                jsonStr = cs.toString()
                spk_string_free(cs)
            }
            code
        }
        if (st != SPK_OK || jsonStr.isEmpty()) {
            return ("", 0.0)
        }
        var stage = ""
        var pct: Float64 = 0.0
        match (jsonStr.indexOf("\"stage\":\"")) {
            case Some(idx) =>
                let start = idx + 9
                if (start < jsonStr.size) {
                    let rest = jsonStr[start..jsonStr.size]
                    match (rest.indexOf("\"")) {
                        case Some(endIdx) => stage = rest[0..endIdx]
                        case None => ()
                    }
                }
            case None => ()
        }
        match (jsonStr.indexOf("\"pct\":")) {
            case Some(idx) =>
                let start = idx + 6
                if (start < jsonStr.size) {
                    let rest = jsonStr[start..jsonStr.size]
                    var endPos: Int64 = 0
                    let bytes = rest.toArray()
                    while (endPos < bytes.size) {
                        let b = bytes[endPos]
                        if ((b >= 48 && b <= 57) || b == 46 || b == 45) {
                            endPos += 1
                        } else {
                            break
                        }
                    }
                    if (endPos > 0) {
                        try {
                            pct = Float64.parse(rest[0..endPos])
                        } catch (_: Exception) {}
                    }
                }
            case None => ()
        }
        return (stage, pct)
    }

    public func exportFullToTiffPath(
        outPath: String,
        softwareTag: String,
        outputColorSpace: String
    ): (Bool, String, UInt32, UInt32, Float64) {
        if (sessionPtr.isNull()) {
            return (false, "No active session", 0, 0, 0.0)
        }
        var res = SpkResult()
        let st: Int32 = unsafe {
            let cTier = LibC.mallocCString("full")
            try {
                spk_render(sessionPtr, cTier, inout res)
            } finally {
                LibC.free(cTier)
            }
        }
        if (st == SPK_ERR_CANCELLED) {
            unsafe { spk_result_free(inout res) }
            return (false, "已取消导出", 0, 0, 0.0)
        }
        if (st != SPK_OK || res.rgba16.isNull() || res.width == 0 || res.height == 0) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_render(full) failed (${st})" } else { s.toString() }
            }
            unsafe { spk_result_free(inout res) }
            return (false, errMsg, 0, 0, 0.0)
        }

        let outW = res.width
        let outH = res.height
        let elapsed = res.elapsedMs
        let errBuf = Array<UInt8>(256, repeat: 0)
        let packRc: Int32 = unsafe {
            let cPath = LibC.mallocCString(outPath)
            let cSw = LibC.mallocCString(softwareTag)
            let cOutCs = LibC.mallocCString(outputColorSpace)
            let errHandle = acquireArrayRawData(errBuf)
            try {
                spk_ohos_pack_rgba16_to_tiff_path(
                    res.rgba16, res.width, res.height, res.rowStridePx,
                    cPath, cSw, cOutCs, errHandle.pointer, UInt32(errBuf.size)
                )
            } finally {
                releaseArrayRawData(errHandle)
                LibC.free(cOutCs)
                LibC.free(cSw)
                LibC.free(cPath)
                spk_result_free(inout res)
            }
        }

        trimPool(0)

        if (packRc != 0) {
            return (false, "16-bit TIFF 写入失败: ${cBufToString(errBuf)}", outW, outH, elapsed)
        }
        return (true, "Exported 16-bit TIFF ${outW}x${outH}", outW, outH, elapsed)
    }

    public func destroy(): Unit {
        closeSession()
        releaseCachedDecoded()
        if (!enginePtr.isNull()) {
            unsafe {
                spk_trim_pool(enginePtr, UIntNative(0))
                spk_engine_destroy(enginePtr)
            }
            enginePtr = CPointer<Unit>()
        }
    }
}
