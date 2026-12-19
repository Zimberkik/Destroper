package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import net.minecraft.client.resources.sounds.SoundInstance;
import net.minecraft.client.sounds.SoundEngine;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/**
 * GHOST: 200k зомби на сервере заливают клиент тысячами ambient-звуков.
 * Пока режим включён, клиентский звуковой движок ничего не запускает.
 */
@Mixin(SoundEngine.class)
public class SoundEngineMixin {

    @Inject(method = "play", at = @At("HEAD"), cancellable = true)
    private void destroper$ghostMute(SoundInstance instance, CallbackInfoReturnable<SoundEngine.PlayResult> cir) {
        if (Destroper.ghostMode) {
            cir.setReturnValue(SoundEngine.PlayResult.NOT_STARTED);
        }
    }

    @Inject(method = "playDelayed", at = @At("HEAD"), cancellable = true)
    private void destroper$ghostMuteDelayed(SoundInstance instance, int delay, CallbackInfo ci) {
        if (Destroper.ghostMode) {
            ci.cancel();
        }
    }
}
