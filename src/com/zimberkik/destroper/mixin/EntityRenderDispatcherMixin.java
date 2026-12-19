package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import net.minecraft.client.renderer.culling.Frustum;
import net.minecraft.client.renderer.entity.EntityRenderDispatcher;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.player.Player;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/** Скрывает все сущности, кроме игроков. */
@Mixin(EntityRenderDispatcher.class)
public class EntityRenderDispatcherMixin {

    @Inject(method = "shouldRender", at = @At("HEAD"), cancellable = true)
    private void destroper$hideEntities(Entity entity, Frustum frustum, double x, double y, double z,
                                        float partialTick, CallbackInfoReturnable<Boolean> cir) {
        if (!Destroper.hideEntities) {
            return;
        }
        if (entity instanceof Player) {
            return;
        }
        cir.setReturnValue(false);
    }
}
