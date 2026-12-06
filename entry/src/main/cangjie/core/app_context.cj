package ohos_app_cangjie_entry.core

import kit.AbilityKit.UIAbilityContext

public class AppContextHolder {
    private static var abilityCtx: Option<UIAbilityContext> = None

    public static func setContext(ctx: UIAbilityContext): Unit {
        abilityCtx = Some(ctx)
    }

    public static func getContext(): Option<UIAbilityContext> {
        return abilityCtx
    }
}
