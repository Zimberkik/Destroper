package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import net.minecraft.client.particle.Particle;
import net.minecraft.client.particle.ParticleEngine;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Полный запрет любых частиц. */
@Mixin(ParticleEngine.class)
public class ParticleEngineMixin {

    @Inject(method = "add", at = @At("HEAD"), cancellable = true)
    private void destroper$blockAllParticles(Particle particle, CallbackInfo ci) {
        if (Destroper.killParticles || Destroper.killRender) {
            ci.cancel();
        }
    }
}
