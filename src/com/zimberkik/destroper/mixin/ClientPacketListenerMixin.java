package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import net.minecraft.client.multiplayer.ClientPacketListener;
import net.minecraft.network.protocol.game.ClientboundAddEntityPacket;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * GHOST: сервер спавнит сущности, а клиент их вообще не создаёт.
 * Пакет приходит, но клиентская Entity не появляется — ни тиков, ни рендера, ни звуков.
 */
@Mixin(ClientPacketListener.class)
public class ClientPacketListenerMixin {

    @Inject(method = "handleAddEntity", at = @At("HEAD"), cancellable = true)
    private void destroper$ghostSpawn(ClientboundAddEntityPacket packet, CallbackInfo ci) {
        if (Destroper.ghostMode) {
            ci.cancel();
        }
    }
}
