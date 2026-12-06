package ohos_app_cangjie_entry.core

import std.collection.ArrayList
import kit.AbilityKit.UIAbilityContext
import kit.PerformanceAnalysisKit.Hilog
import ohos.data.distributed_kv_store.DistributedKVStore
import ohos.data.distributed_kv_store.KVManagerConfig
import ohos.data.distributed_kv_store.KVOptions
import ohos.data.distributed_kv_store.KVSecurityLevel
import ohos.data.distributed_kv_store.KVValueType
import ohos.data.distributed_kv_store.SingleKVStore

// HarmonyOS-Native Distributed Film Recipe Sync via pure Cangjie DistributedKVStore.
// Automatically mirrors user darkroom recipes across Huawei phones, tablets, and PCs on the same account.
public class DistributedRecipeSync {
    private static const BUNDLE_NAME: String = "com.spektralab.harmony"
    private static const STORE_ID: String = "spektralab_recipes_kv"
    private static const KEY_INDEX: String = "spektralab_recipe_ids_v2"
    private static const KEY_PREFIX: String = "recipe_"

    private var kvStore: Option<SingleKVStore> = None
    private var statusText: String = "分布式协同未初始化"

    public prop isConnected: Bool {
        get() { kvStore.isSome() }
    }

    public prop statusSummary: String {
        get() { statusText }
    }

    public func initialize(ctx: UIAbilityContext): Bool {
        try {
            let cfg = KVManagerConfig(ctx, BUNDLE_NAME)
            let mgr = DistributedKVStore.createKVManager(cfg)
            let opts = KVOptions(
                KVSecurityLevel.S1,
                createIfMissing: true,
                encrypt: false,
                backup: false,
                autoSync: true
            )
            let store = mgr.getKVStore<SingleKVStore>(STORE_ID, opts)
            kvStore = Some(store)
            statusText = "鸿蒙分布式配方库已就绪 (Auto-Sync)"
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["DistributedKVStore initialized: ${STORE_ID}"])
            return true
        } catch (e: Exception) {
            kvStore = None
            statusText = "本地配方模式 (${e.message})"
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["DistributedKVStore init fallback: ${e.message}"])
            return false
        }
    }

    private func readIndexIds(store: SingleKVStore): ArrayList<String> {
        let ids = ArrayList<String>()
        try {
            match (store.get(KEY_INDEX)) {
                case KVValueType.StringValue(raw) =>
                    if (!raw.isEmpty()) {
                        for (part in raw.split(",")) {
                            let s = part.trimAscii()
                            if (!s.isEmpty()) {
                                ids.add(s)
                            }
                        }
                    }
                case _ => ()
            }
        } catch (_: Exception) {}
        return ids
    }

    private func writeIndexIds(store: SingleKVStore, ids: ArrayList<String>): Unit {
        var joined = ""
        for (id in ids) {
            if (!joined.isEmpty()) {
                joined += ","
            }
            joined += id
        }
        store.put(KEY_INDEX, KVValueType.StringValue(joined))
    }

    public func putRecipe(recipe: FilmRecipe): Bool {
        match (kvStore) {
            case Some(store) =>
                try {
                    let key = "${KEY_PREFIX}${recipe.id}"
                    let packed = "${recipe.name}\u{001F}${recipe.subtitle}\u{001F}${recipe.payload}"
                    store.put(key, KVValueType.StringValue(packed))

                    let ids = readIndexIds(store)
                    var exists = false
                    for (existing in ids) {
                        if (existing == recipe.id) {
                            exists = true
                            break
                        }
                    }
                    if (!exists) {
                        ids.add(recipe.id)
                        writeIndexIds(store, ids)
                    }
                    statusText = "鸿蒙分布式配方库在线 · ${ids.size} 条跨端配方"
                    return true
                } catch (e: Exception) {
                    Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["DistributedKVStore put failed: ${e.message}"])
                    return false
                }
            case None => return false
        }
    }

    public func deleteRecipe(recipeId: String): Bool {
        match (kvStore) {
            case Some(store) =>
                try {
                    store.delete("${KEY_PREFIX}${recipeId}")
                    let ids = readIndexIds(store)
                    let next = ArrayList<String>()
                    for (existing in ids) {
                        if (existing != recipeId) {
                            next.add(existing)
                        }
                    }
                    writeIndexIds(store, next)
                    statusText = "鸿蒙分布式配方库在线 · ${next.size} 条跨端配方"
                    return true
                } catch (e: Exception) {
                    Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["DistributedKVStore delete failed: ${e.message}"])
                    return false
                }
            case None => return false
        }
    }

    public func loadAllSyncedRecipes(): Array<FilmRecipe> {
        let list = ArrayList<FilmRecipe>()
        match (kvStore) {
            case Some(store) =>
                let ids = readIndexIds(store)
                for (id in ids) {
                    try {
                        match (store.get("${KEY_PREFIX}${id}")) {
                            case KVValueType.StringValue(raw) =>
                                let parts = raw.split("\u{001F}", 3)
                                if (parts.size == 3) {
                                    list.add(FilmRecipe(id, parts[0], parts[1], 0x34D399, parts[2], false, true))
                                }
                            case _ => ()
                        }
                    } catch (_: Exception) {}
                }
                statusText = "鸿蒙分布式配方库在线 · ${list.size} 条跨端配方"
            case None => ()
        }
        return list.toArray()
    }
}
