package com.zimberkik.destroper.mixin;

import com.zimberkik.destroper.Destroper;
import net.minecraft.client.Camera;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/** Мощный зум: режем итоговый FOV камеры, пока зажата клавиша зума. */
@Mixin(Camera.class)
public class CameraMixin {

    @Inject(method = "calculateFov", at = @At("RETURN"), cancellable = true)
    private void destroper$zoom(float partialTick, CallbackInfoReturnable<Float> cir) {
        double z = Destroper.zoom;
        if (z > 1.0 && Destroper.zoomActive()) {
            float fov = cir.getReturnValue();
            cir.setReturnValue((float) (fov / z));
        }
    }
}
