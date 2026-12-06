package ohos_app_cangjie_entry.core

import std.fs.Directory
import std.fs.File
import std.fs.OpenMode as StdOpenMode
import std.fs.Path
import std.fs.exists
import std.collection.ArrayList
import kit.AbilityKit.UIAbilityContext
import kit.PerformanceAnalysisKit.Hilog

public class ResourceSync {
    private static let RAW_PREFIX: String = "engine_resources"
    private static let MANIFEST_NAME: String = "manifest.txt"

    public static func ensureEngineResources(
        ctx: UIAbilityContext,
        onProgress: (Int64, Int64, String) -> Unit
    ): (Bool, String) {
        let baseDir = "${ctx.filesDir}/${RAW_PREFIX}"
        let localManifestPath = "${baseDir}/${MANIFEST_NAME}"

        try {
            let resMgr = ctx.resourceManager
            let manifestBytes = resMgr.getRawFileContent("${RAW_PREFIX}/${MANIFEST_NAME}")
            let manifestText = String.fromUtf8(manifestBytes)
            let rawLines = manifestText.split("\n", removeEmpty: true)
            if (rawLines.size < 2) {
                return (false, "Invalid engine_resources/manifest.txt")
            }

            let targetVersion = rawLines[0].trimAscii()
            if (exists(Path(localManifestPath))) {
                let existingBytes = File.readFrom(Path(localManifestPath))
                let existingText = String.fromUtf8(existingBytes)
                let existingLines = existingText.split("\n", removeEmpty: true)
                if (existingLines.size > 0 && existingLines[0].trimAscii() == targetVersion) {
                    Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Engine resources up-to-date (version=${targetVersion})"])
                    onProgress(rawLines.size - 1, rawLines.size - 1, "引擎资源已就绪")
                    return (true, baseDir)
                }
            }

            ensureDir(baseDir)
            let total = rawLines.size - 1
            for (i in 1..rawLines.size) {
                let rel = rawLines[i].trimAscii()
                if (rel.isEmpty()) {
                    continue
                }
                let dstPath = "${baseDir}/${rel}"
                let parent = parentDirOf(dstPath)
                if (!parent.isEmpty()) {
                    ensureDir(parent)
                }
                let data = resMgr.getRawFileContent("${RAW_PREFIX}/${rel}")
                File.writeTo(Path(dstPath), data)
                if (i == 1 || i % 16 == 0 || i == total) {
                    onProgress(i, total, "正在初始化暗房引擎资源 (${i}/${total})...")
                }
            }

            File.writeTo(Path(localManifestPath), manifestBytes)
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Extracted ${total} engine resource files to ${baseDir}"])
            return (true, baseDir)
        } catch (e: Exception) {
            let msg = "资源解压失败: ${e.message}"
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", [msg])
            return (false, msg)
        }
    }

    public static func readLicenseText(resourcesDir: String, fileName: String): String {
        let p = Path("${resourcesDir}/licenses/${fileName}")
        if (!exists(p)) {
            return "未找到许可文件: ${fileName}"
        }
        try {
            let bytes = File.readFrom(p)
            return String.fromUtf8(bytes)
        } catch (e: Exception) {
            return "读取许可文件失败: ${e.message}"
        }
    }

    private static func parentDirOf(fullPath: String): String {
        match (fullPath.lastIndexOf("/")) {
            case Some(idx) =>
                if (idx <= 0) { "" } else { fullPath[0..idx] }
            case None => ""
        }
    }

    private static func ensureDir(dirPath: String): Unit {
        let p = Path(dirPath)
        if (!exists(p)) {
            Directory.create(p, recursive: true)
        }
    }
}
