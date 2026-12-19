package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import net.minecraft.client.multiplayer.ClientLevel;
import net.minecraft.world.entity.Entity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** GHOST: подстраховка — даже если сущность пришла другим путём, в клиентский уровень она не попадёт. */
@Mixin(ClientLevel.class)
public class ClientLevelMixin {

    @Inject(method = "addEntity", at = @At("HEAD"), cancellable = true)
    private void destroper$ghostAddEntity(Entity entity, CallbackInfo ci) {
        if (Destroper.ghostMode) {
            ci.cancel();
        }
    }
}
