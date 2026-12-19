package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Заморозка анимаций блоков (анимированные текстуры: лава, вода, огонь, портал). */
@Mixin(targets = "net.minecraft.client.renderer.texture.SpriteContents$AnimationState")
public class AnimationStateMixin {

    @Inject(method = "tick", at = @At("HEAD"), cancellable = true)
    private void destroper$freezeAnimations(CallbackInfo ci) {
        if (Destroper.killAnimations || Destroper.killRender) {
            ci.cancel();
        }
    }
}
