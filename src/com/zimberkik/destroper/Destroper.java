package com.zimberkik.destroper;

import com.mojang.blaze3d.platform.InputConstants;
import net.minecraft.client.CloudStatus;
import net.minecraft.client.KeyMapping;
import net.minecraft.client.Minecraft;
import net.minecraft.client.Options;
import net.minecraft.network.chat.Component;
import net.minecraft.resources.Identifier;
import net.minecraft.server.level.ParticleStatus;
import net.minecraftforge.client.event.RegisterKeyMappingsEvent;
import net.minecraftforge.client.event.RenderHandEvent;
import net.minecraftforge.client.event.ViewportEvent;
import net.minecraftforge.event.TickEvent;
import net.minecraftforge.fml.common.Mod;
import net.minecraftforge.fml.loading.FMLPaths;
import org.lwjgl.glfw.GLFW;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.function.Predicate;

/**
 * Destroper 2.0 — клиентский инструмент для превращения территории в руины.
 *
 * Функции (каждая — отдельный бинд в Управлении):
 *  - Зум: зажать клавишу + колесо мыши (1x .. 500x)
 *  - Все частицы вкл/выкл
 *  - Скрыть ВСЕ сущности кроме игроков + заморозить анимации блоков
 *  - Убить рендер целиком (сущности, частицы, туман, руки, облака)
 *  - Мост команд: мод слушает 127.0.0.1:25599 и мгновенно шлёт команды на сервер
 */
@Mod("destroper")
public final class Destroper {
    public static final String MODID = "destroper";
    public static final String VERSION = "2.0.0";
    public static final Logger LOGGER = LoggerFactory.getLogger(MODID);

    public static final KeyMapping.Category CATEGORY =
            KeyMapping.Category.register(Identifier.fromNamespaceAndPath(MODID, "main"));

    public static KeyMapping keyRender;
    public static KeyMapping keyParticles;
    public static KeyMapping keyEntities;
    public static KeyMapping keyReload;
    public static KeyMapping keyZoom;
    public static KeyMapping keyStart;
    public static KeyMapping keyStop;
    public static KeyMapping keySpam;
    public static KeyMapping keyStatus;
    public static KeyMapping keyGhost;

    // --- бинды (NumPad 1..9), сохраняются в конфиг и не слетают после перезахода
    private static final String[] BIND_ORDER = {"status", "entities", "render", "start", "reload", "spam", "stop", "particles", "zoom", "ghost"};
    private static final KeyMapping[] bindRefs = new KeyMapping[10];
    private static final int[] bindCodes = {-1, -1, -1, -1, -1, -1, -1, -1, -1, -1};
    /** Дефолтные коды: NumPad 1..9, зум — C (67). */
    private static final int[] BIND_DEFAULTS = {321, 322, 323, 324, 325, 326, 327, 328, 67, 329};
    private static boolean bindsApplied = false;
    /** true — только после того, как мы сами применили бинды; до этого options.txt главнее. */
    private static boolean bindsOwned = false;
    private static int bindSyncTimer = 0;

    /** Полный выключатель рендера. */
    public static volatile boolean killRender = false;
    /** Все частицы выключены. */
    public static volatile boolean killParticles = false;
    /** Скрыть все сущности, кроме игроков. */
    public static volatile boolean hideEntities = false;
    /** Заморозить анимации блоков (анимированные текстуры). */
    public static volatile boolean killAnimations = false;
    /**
     * GHOST: клиент вообще не создаёт сущности и не играет звуки мира.
     * Сервер держит их и лагает, клиент — нет. Включается NumPad 9 или #ghost on.
     */
    public static volatile boolean ghostMode = false;

    /** Текущий зум. Применяется, только пока зажата клавиша зума. */
    public static volatile double zoom = 1.0;
    public static final double MAX_ZOOM = 500.0;
    private static final double ZOOM_STEP = 1.25;

    private static ParticleStatus savedParticles;
    private static CloudStatus savedClouds;
    private static boolean savedCloudsValid = false;

    // --- файловый режим (быстрый старт списка команд) ---
    private static final List<String> fileCmds = new ArrayList<>();
    private static boolean spamMode = false;
    private static int spamInterval = 1;
    private static int spamTimer = 0;
    private static int spamIndex = 0;

    public Destroper() {
        RegisterKeyMappingsEvent.BUS.addListener(Destroper::registerKeys);
        TickEvent.ClientTickEvent.Post.BUS.addListener(e -> onTick());
        ViewportEvent.RenderFog.BUS.addListener(Destroper::onFog);
        RenderHandEvent.BUS.addListener((Predicate<RenderHandEvent>) e -> killRender);
        loadConfig();
        LOGGER.info("Destroper {} loaded", VERSION);
    }

    private static void registerKeys(RegisterKeyMappingsEvent e) {
        keyZoom = new KeyMapping("key.destroper.zoom", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_C, CATEGORY);
        keyRender = new KeyMapping("key.destroper.render", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_3, CATEGORY);
        keyParticles = new KeyMapping("key.destroper.particles", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_8, CATEGORY);
        keyEntities = new KeyMapping("key.destroper.entities", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_2, CATEGORY);
        keyReload = new KeyMapping("key.destroper.reload", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_5, CATEGORY);
        keyStart = new KeyMapping("key.destroper.start", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_4, CATEGORY);
        keyStop = new KeyMapping("key.destroper.stop", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_7, CATEGORY);
        keySpam = new KeyMapping("key.destroper.spam", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_6, CATEGORY);
        keyStatus = new KeyMapping("key.destroper.status", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_1, CATEGORY);
        keyGhost = new KeyMapping("key.destroper.ghost", InputConstants.Type.KEYBOARD, GLFW.GLFW_KEY_KP_9, CATEGORY);
        e.register(keyZoom);
        e.register(keyRender);
        e.register(keyParticles);
        e.register(keyEntities);
        e.register(keyReload);
        e.register(keyStart);
        e.register(keyStop);
        e.register(keySpam);
        e.register(keyStatus);
        e.register(keyGhost);
        bindRefs[0] = keyStatus;
        bindRefs[1] = keyEntities;
        bindRefs[2] = keyRender;
        bindRefs[3] = keyStart;
        bindRefs[4] = keyReload;
        bindRefs[5] = keySpam;
        bindRefs[6] = keyStop;
        bindRefs[7] = keyParticles;
        bindRefs[8] = keyZoom;
        bindRefs[9] = keyGhost;
    }

    // ------------------------------------------------------------------ tick

    private static void onTick() {
        Minecraft mc = Minecraft.getInstance();

        // бинды: применить сохранённые после загрузки options.txt и следить за правками
        if (!bindsApplied) {
            bindsApplied = true;
            LOGGER.info("бинды: первый тик, применяю сохранённые");
            applySavedBinds();
            bindSyncTimer = 0;
            return;
        }
        if (++bindSyncTimer >= 20) {
            bindSyncTimer = 0;
            syncBinds();
        }

        if (keyRender != null && keyRender.consumeClick()) {
            toggleRender();
        }
        if (keyParticles != null && keyParticles.consumeClick()) {
            toggleParticles();
        }
        if (keyEntities != null && keyEntities.consumeClick()) {
            toggleEntities();
        }
        if (keyReload != null && keyReload.consumeClick()) {
            loadConfig();
            loadFileCmds();
            msg("Конфиг перечитан · " + CommandBridge.statusLine());
        }
        if (keyStart != null && keyStart.consumeClick()) {
            startFileCmds();
        }
        if (keyStop != null && keyStop.consumeClick()) {
            stopAll();
        }
        if (keySpam != null && keySpam.consumeClick()) {
            toggleSpam();
        }
        if (keyStatus != null && keyStatus.consumeClick()) {
            msg(CommandBridge.statusLine());
        }
        if (keyGhost != null && keyGhost.consumeClick()) {
            toggleGhost();
        }

        // кеш данных игрока для моста
        if (mc.player != null && mc.level != null) {
            CommandBridge.playerReady = true;
            CommandBridge.px = mc.player.getX();
            CommandBridge.py = mc.player.getY();
            CommandBridge.pz = mc.player.getZ();
            CommandBridge.yaw = mc.player.getYRot();
            CommandBridge.pitch = mc.player.getXRot();
            CommandBridge.dim = mc.level.dimension().identifier().toString();
        } else {
            CommandBridge.playerReady = false;
            CommandBridge.dim = "?";
        }

        // нет соединения — файловый спам не должен пережить выход
        if (mc.getConnection() == null && spamMode) {
            spamMode = false;
            LOGGER.info("Destroper: спам остановлен (нет соединения)");
        }

        // главное: выгребаем очередь моста
        CommandBridge.pump(mc);

        // спам файлового списка
        if (spamMode) {
            if (fileCmds.isEmpty()) {
                loadFileCmds();
            }
            if (!fileCmds.isEmpty() && CommandBridge.playerReady) {
                if (++spamTimer >= spamInterval) {
                    spamTimer = 0;
                    String cmd = fileCmds.get(spamIndex % fileCmds.size());
                    spamIndex++;
                    CommandBridge.QUEUE.addLast(cmd);
                }
            }
        }
    }

    // ------------------------------------------------------------- переключатели

    private static void toggleRender() {
        killRender = !killRender;
        Minecraft mc = Minecraft.getInstance();
        Options o = mc.options;
        if (killRender) {
            savedParticles = o.particles().get();
            o.particles().set(ParticleStatus.MINIMAL);
            savedClouds = o.cloudStatus().get();
            savedCloudsValid = true;
            o.cloudStatus().set(CloudStatus.OFF);
            mc.particleEngine.clearParticles();
        } else {
            if (savedParticles != null) {
                o.particles().set(savedParticles);
            }
            if (savedCloudsValid) {
                o.cloudStatus().set(savedClouds);
            }
        }
        msg("Рендер: " + (killRender ? "ВЫКЛ (сущности, частицы, туман, руки, облака)" : "ВКЛ"));
    }

    private static void toggleParticles() {
        killParticles = !killParticles;
        if (killParticles) {
            Minecraft.getInstance().particleEngine.clearParticles();
        }
        msg("Частицы: " + (killParticles ? "ВЫКЛ" : "ВКЛ"));
    }

    public static void toggleGhost() {
        ghostMode = !ghostMode;
        msg("GHOST: " + (ghostMode
                ? "ВКЛ (клиент не создаёт сущности и не играет звуки, грузится только сервер)"
                : "ВЫКЛ (сущности и звуки снова на клиенте)"));
    }

    private static void toggleEntities() {
        hideEntities = !hideEntities;
        killAnimations = hideEntities;
        msg("Сущности/анимации: " + (hideEntities
                ? "ВЫКЛ (видны только игроки, текстуры блоков заморожены)"
                : "ВКЛ"));
    }

    // ------------------------------------------------------------------- зум

    public static boolean zoomActive() {
        Minecraft mc = Minecraft.getInstance();
        return keyZoom != null && keyZoom.isDown() && mc.level != null && mc.player != null;
    }

    /** @return true если колесо съедено зумом (не переключать хотбар) */
    public static boolean onWheel(double delta) {
        if (!zoomActive() || delta == 0.0) {
            return false;
        }
        if (delta > 0.0) {
            zoom = Math.min(MAX_ZOOM, zoom * ZOOM_STEP);
        } else {
            zoom = Math.max(1.0, zoom / ZOOM_STEP);
        }
        Minecraft mc = Minecraft.getInstance();
        if (mc.gui != null && mc.gui.hud != null) {
            mc.gui.hud.setOverlayMessage(
                    Component.literal(String.format(Locale.ROOT, "Зум: %.1fx", zoom)), false);
        }
        return true;
    }

    private static void onFog(ViewportEvent.RenderFog e) {
        if (killRender) {
            e.setNearPlaneDistance(0.0f);
            e.setFarPlaneDistance(1_000_000.0f);
        }
    }

    // ------------------------------------------------------- файловые команды

    private static void loadFileCmds() {
        fileCmds.clear();
        spamInterval = 1;
        Path cfg = FMLPaths.CONFIGDIR.get().resolve("destroper_commands.txt");
        Path legacy = FMLPaths.GAMEDIR.get().resolve("fastcmd.txt");
        readCmdFile(cfg);
        readCmdFile(legacy);
    }

    private static void readCmdFile(Path p) {
        if (!Files.exists(p)) {
            return;
        }
        try {
            for (String l : Files.readAllLines(p, StandardCharsets.UTF_8)) {
                String s = l.trim();
                if (s.toLowerCase(Locale.ROOT).startsWith("interval=")) {
                    try {
                        spamInterval = Math.max(1, Integer.parseInt(s.substring(9).trim()));
                    } catch (NumberFormatException ignored) {
                    }
                    continue;
                }
                if (s.isEmpty() || s.startsWith("#")) {
                    continue;
                }
                fileCmds.add(s.startsWith("/") ? s.substring(1) : s);
            }
        } catch (IOException ex) {
            LOGGER.error("не смог прочитать список команд {}", p, ex);
        }
    }

    private static void startFileCmds() {
        loadFileCmds();
        if (fileCmds.isEmpty()) {
            msg("Список команд пуст (config/destroper_commands.txt)");
            return;
        }
        for (String c : fileCmds) {
            CommandBridge.QUEUE.addLast(c);
        }
        msg("В очередь залито команд: " + fileCmds.size());
    }

    private static void toggleSpam() {
        spamMode = !spamMode;
        if (spamMode) {
            loadFileCmds();
            spamIndex = 0;
            spamTimer = 0;
            msg("СПАМ: ВКЛ (" + fileCmds.size() + " команд, интервал " + spamInterval + ")");
        } else {
            msg("СПАМ: ВЫКЛ");
        }
    }

    private static void stopAll() {
        spamMode = false;
        CommandBridge.QUEUE.clear();
        msg("Стоп. Очередь очищена.");
    }

    // ------------------------------------------------------------------ конфиг

    private static final String DEFAULT_CONFIG = String.join("\n",
            "# Destroper 2.0 — конфиг",
            "# port  — порт моста команд (только локальный 127.0.0.1)",
            "# rate  — сколько команд отправлять за один тик (20 тиков = 1 секунда)",
            "# bind.* — коды клавиш (NumPad 1..9 = 321..329), меняются в Управлении",
            "port=25599",
            "rate=10",
            "bind.status=321",
            "bind.entities=322",
            "bind.render=323",
            "bind.start=324",
            "bind.reload=325",
            "bind.spam=326",
            "bind.stop=327",
            "bind.particles=328",
            "bind.zoom=67",
            "bind.ghost=329",
            "");

    private static void loadConfig() {
        Path p = FMLPaths.CONFIGDIR.get().resolve("destroper.txt");
        int port = 25599;
        int rate = 10;
        try {
            if (!Files.exists(p)) {
                Files.createDirectories(p.getParent());
                Files.write(p, DEFAULT_CONFIG.getBytes(StandardCharsets.UTF_8));
            }
            for (String line : Files.readAllLines(p, StandardCharsets.UTF_8)) {
                String s = line.trim();
                if (s.isEmpty() || s.startsWith("#") || !s.contains("=")) {
                    continue;
                }
                String k = s.substring(0, s.indexOf('=')).trim().toLowerCase(Locale.ROOT);
                String v = s.substring(s.indexOf('=') + 1).trim();
                try {
                    if (k.equals("port")) {
                        port = Integer.parseInt(v);
                    } else if (k.equals("rate")) {
                        rate = Math.max(1, Integer.parseInt(v));
                    } else if (k.startsWith("bind.")) {
                        int idx = bindIndex(k.substring(5));
                        if (idx >= 0) {
                            bindCodes[idx] = Integer.parseInt(v);
                        }
                    }
                } catch (NumberFormatException ignored) {
                }
            }
        } catch (IOException ex) {
            LOGGER.error("не смог прочитать конфиг {}", p, ex);
        }
        // нет bind.* в конфиге — ставим дефолты (NumPad 1..8 + C), чтобы не подхватить старые F-бинды из options.txt
        for (int i = 0; i < bindCodes.length; i++) {
            if (bindCodes[i] < 0) {
                bindCodes[i] = BIND_DEFAULTS[i];
            }
        }
        CommandBridge.start(port, rate);
    }

    // ------------------------------------------------------------------ бинды

    private static int bindIndex(String name) {
        for (int i = 0; i < BIND_ORDER.length; i++) {
            if (BIND_ORDER[i].equals(name)) {
                return i;
            }
        }
        return -1;
    }

    /** Код клавиши из KeyMapping ("key.keyboard.321" -> 321), -1 если не клавиша. */
    private static int bindCode(KeyMapping km) {
        if (km == null) {
            return -1;
        }
        String s = km.saveString();
        if (s != null && s.startsWith("key.keyboard.")) {
            try {
                return Integer.parseInt(s.substring("key.keyboard.".length()));
            } catch (NumberFormatException ignored) {
            }
        }
        return -1;
    }

    private static void applySavedBinds() {
        for (int i = 0; i < bindRefs.length; i++) {
            KeyMapping km = bindRefs[i];
            if (km == null || bindCodes[i] < 0) {
                continue;
            }
            try {
                km.setKey(InputConstants.Type.KEYBOARD.getOrCreate(bindCodes[i]));
                LOGGER.info("бинды: {} -> {} (saveString теперь {})", BIND_ORDER[i], bindCodes[i], km.saveString());
            } catch (Throwable t) {
                LOGGER.warn("не смог применить бинд {} = {}", BIND_ORDER[i], bindCodes[i], t);
            }
        }
        // с этого момента конфиг — источник правды, можно отслеживать правки в GUI
        bindsOwned = true;
    }

    private static void syncBinds() {
        if (bindRefs[0] == null || !bindsOwned) {
            return;
        }
        boolean changed = false;
        for (int i = 0; i < bindRefs.length; i++) {
            int code = bindCode(bindRefs[i]);
            if (code >= 0 && code != bindCodes[i]) {
                bindCodes[i] = code;
                changed = true;
            }
        }
        if (changed) {
            saveConfig();
        }
    }

    private static void saveConfig() {
        Path p = FMLPaths.CONFIGDIR.get().resolve("destroper.txt");
        StringBuilder sb = new StringBuilder();
        sb.append("# Destroper 2.0 — конфиг\n");
        sb.append("# port  — порт моста команд (только локальный 127.0.0.1)\n");
        sb.append("# rate  — сколько команд отправлять за один тик (20 тиков = 1 секунда)\n");
        sb.append("# bind.* — коды клавиш (NumPad 1..9 = 321..329), меняются в Управлении\n");
        sb.append("port=").append(CommandBridge.port).append('\n');
        sb.append("rate=").append(CommandBridge.rate).append('\n');
        for (int i = 0; i < BIND_ORDER.length; i++) {
            sb.append("bind.").append(BIND_ORDER[i]).append('=').append(bindCodes[i]).append('\n');
        }
        try {
            Files.write(p, sb.toString().getBytes(StandardCharsets.UTF_8));
        } catch (IOException ex) {
            LOGGER.error("не смог записать конфиг {}", p, ex);
        }
    }

    // ------------------------------------------------------------------ вывод

    public static void msg(String s) {
        Minecraft mc = Minecraft.getInstance();
        if (mc.gui != null && mc.gui.hud != null) {
            mc.gui.hud.getChat().addClientSystemMessage(Component.literal("[Destroper] " + s));
        }
    }

    /** Выполнить что-то в главном потоке игры (безопасно звать из любого потока). */
    public static void onMainThread(Runnable r) {
        Minecraft.getInstance().execute(r);
    }
}
