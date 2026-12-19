package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import net.minecraft.client.MouseHandler;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Колесо мыши при зажатой клавише зума крутит зум, а не хотбар. */
@Mixin(MouseHandler.class)
public class MouseHandlerMixin {

    @Inject(method = "onScroll", at = @At("HEAD"), cancellable = true)
    private void destroper$zoomWheel(long window, double deltaX, double deltaY, CallbackInfo ci) {
        if (Destroper.onWheel(deltaY)) {
            ci.cancel();
        }
    }
}
