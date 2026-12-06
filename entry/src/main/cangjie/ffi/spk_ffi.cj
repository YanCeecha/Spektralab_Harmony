package ohos_app_cangjie_entry.ffi

import std.collection.ArrayList

// Exact C ABI mirror of third_party/SpektraLab/engine/include/spektralab/spk_engine.h
// and entry/src/main/cpp/include/spk_ohos_io.h

public const SPK_OK: Int32 = 0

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
    func spk_render(session: CPointer<Unit>, tier: CString, out: CPointer<SpkResult>): Int32
    func spk_reprint(session: CPointer<Unit>, tier: CString, out: CPointer<SpkResult>): Int32
    func spk_result_free(result: CPointer<SpkResult>): Unit
    func spk_session_release(session: CPointer<Unit>): Unit

    func spk_string_free(s: CString): Unit
    func spk_last_error(engine: CPointer<Unit>): CString
    func spk_build_info(): CString
}

// HarmonyOS thin native I/O & Vulkan probe libspk_ohos_io.so
foreign {
    func spk_ohos_probe_vulkan(outInfo: CPointer<SpkOhosVulkanInfo>): Int32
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
    func spk_ohos_pack_rgba16_to_fd(
        rgba16: CPointer<UInt16>,
        width: UInt32,
        height: UInt32,
        rowStridePx: UInt32,
        outFd: Int32,
        mimeType: CString,
        quality: UInt8,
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

public class RenderedFrame {
    public let rgba8: Array<UInt8>
    public let width: UInt32
    public let height: UInt32
    public let elapsedMs: Float64
    public let reprint: Bool
    public let histogram64: Array<UInt32>

    public init(
        rgba8: Array<UInt8>,
        width: UInt32,
        height: UInt32,
        elapsedMs: Float64,
        reprint: Bool,
        histogram64: Array<UInt32>
    ) {
        this.rgba8 = rgba8
        this.width = width
        this.height = height
        this.elapsedMs = elapsedMs
        this.reprint = reprint
        this.histogram64 = histogram64
    }
}

public class NativeEngineHost {
    private var enginePtr: CPointer<Unit> = CPointer<Unit>()
    private var sessionPtr: CPointer<Unit> = CPointer<Unit>()
    private var currentWidth: UInt32 = 0
    private var currentHeight: UInt32 = 0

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

    public func openSampleImage(width: UInt32, height: UInt32, paramsJson: String): (Bool, String, Array<UInt8>, UInt32, UInt32) {
        if (enginePtr.isNull()) {
            return (false, "Engine not initialized", Array<UInt8>(), 0, 0)
        }
        var decoded = SpkOhosDecodedImage()
        let rc = unsafe { spk_ohos_generate_sample_f32(width, height, inout decoded) }
        if (rc != 0 || decoded.rgbF32.isNull()) {
            return (false, "Failed to generate sample image", Array<UInt8>(), 0, 0)
        }
        return openDecodedImage(decoded, paramsJson)
    }

    public func openImageFromFd(fd: Int32, maxLongEdge: UInt32, paramsJson: String): (Bool, String, Array<UInt8>, UInt32, UInt32) {
        if (enginePtr.isNull()) {
            return (false, "Engine not initialized", Array<UInt8>(), 0, 0)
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
            return (false, "Decode failed: ${cBufToString(errBuf)}", Array<UInt8>(), 0, 0)
        }
        return openDecodedImage(decoded, paramsJson)
    }

    private func openDecodedImage(decodedIn: SpkOhosDecodedImage, paramsJson: String): (Bool, String, Array<UInt8>, UInt32, UInt32) {
        var decoded = decodedIn
        closeSession()

        // Capture a downsized/direct RGBA8 copy of the original image for Before/After comparison
        let origBytes = Int64(decoded.width) * Int64(decoded.height) * 4
        let origRgba = Array<UInt8>(origBytes, repeat: 0)
        unsafe {
            let dstHandle = acquireArrayRawData(origRgba)
            try {
                spk_ohos_f32_rgb_to_rgba8(decoded.rgbF32, decoded.width, decoded.height, dstHandle.pointer)
            } finally {
                releaseArrayRawData(dstHandle)
            }
        }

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
                spk_ohos_free_decoded(inout decoded)
            }
        }

        if (sessionPtr.isNull()) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_open failed" } else { s.toString() }
            }
            return (false, errMsg, Array<UInt8>(), 0, 0)
        }

        currentWidth = img.width
        currentHeight = img.height
        return (true, openMsg, origRgba, img.width, img.height)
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

    public func renderTier(tier: String): (Bool, String, Option<RenderedFrame>) {
        if (sessionPtr.isNull()) {
            return (false, "No active session", None)
        }
        var res = SpkResult()
        let st: Int32 = unsafe {
            let cTier = LibC.mallocCString(tier)
            try {
                spk_render(sessionPtr, cTier, inout res)
            } finally {
                LibC.free(cTier)
            }
        }
        if (st != SPK_OK || res.rgba16.isNull() || res.width == 0 || res.height == 0) {
            let errMsg = unsafe {
                let s = spk_last_error(enginePtr)
                if (s.isNull()) { "spk_render(${tier}) failed (${st})" } else { s.toString() }
            }
            unsafe { spk_result_free(inout res) }
            return (false, errMsg, None)
        }

        let rgbaBytes = Int64(res.width) * Int64(res.height) * 4
        let rgba8 = Array<UInt8>(rgbaBytes, repeat: 0)
        let hist64 = Array<UInt32>(64, repeat: 0)
        unsafe {
            let dstHandle = acquireArrayRawData(rgba8)
            let histHandle = acquireArrayRawData(hist64)
            try {
                spk_ohos_rgba16_to_rgba8(res.rgba16, res.width, res.height, res.rowStridePx, dstHandle.pointer)
                spk_ohos_rgba16_histogram64(res.rgba16, res.width, res.height, res.rowStridePx, histHandle.pointer)
            } finally {
                releaseArrayRawData(histHandle)
                releaseArrayRawData(dstHandle)
                spk_result_free(inout res)
            }
        }

        let frame = RenderedFrame(
            rgba8,
            res.width,
            res.height,
            res.elapsedMs,
            res.reprint != 0,
            hist64
        )
        return (true, "OK", Some(frame))
    }

    public func exportFullToFd(fd: Int32, mimeType: String, quality: UInt8): (Bool, String, UInt32, UInt32, Float64) {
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
            let errHandle = acquireArrayRawData(errBuf)
            try {
                spk_ohos_pack_rgba16_to_fd(
                    res.rgba16, res.width, res.height, res.rowStridePx,
                    fd, cMime, quality, errHandle.pointer, UInt32(errBuf.size)
                )
            } finally {
                releaseArrayRawData(errHandle)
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

    public func exportFullToPath(outPath: String, mimeType: String, quality: UInt8): (Bool, String, UInt32, UInt32, Float64) {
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
            let errHandle = acquireArrayRawData(errBuf)
            try {
                spk_ohos_pack_rgba16_to_path(
                    res.rgba16, res.width, res.height, res.rowStridePx,
                    cPath, cMime, quality, errHandle.pointer, UInt32(errBuf.size)
                )
            } finally {
                releaseArrayRawData(errHandle)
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

    public func destroy(): Unit {
        closeSession()
        if (!enginePtr.isNull()) {
            unsafe {
                spk_trim_pool(enginePtr, UIntNative(0))
                spk_engine_destroy(enginePtr)
            }
            enginePtr = CPointer<Unit>()
        }
    }
}
