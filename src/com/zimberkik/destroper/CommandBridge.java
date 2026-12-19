package com.zimberkik.destroper;

import net.minecraft.client.Minecraft;
import net.minecraft.client.multiplayer.ClientPacketListener;
import net.minecraft.network.protocol.game.ServerboundChatCommandPacket;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ConcurrentLinkedDeque;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Мост команд: локальный TCP-сервер, через который снаружи (скрипт, ИИ, что угодно)
 * можно заливать команды в игру пачками. Команды уходят на сервер пакетом
 * ServerboundChatCommandPacket — без открытия чата и без задержек.
 *
 * Протокол: одна строка = одна команда (ведущий "/" необязателен).
 * Строки, начинающиеся с "#", — управляющие:
 *   #help              список команд моста
 *   #pos               координаты игрока, поворот, измерение, чанк
 *   #status            состояние очереди
 *   #rate <n>          команд за тик
 *   #turbo <n>         отправить до n команд за тик (0 = обычный режим) — для залпа до кика
 *   #attack ...        тройная атака: редстоун-машина + кубы песка + мобы, всё в один залп
 *   #cooldown <мс>     пауза после входа в мир
 *   #clear             очистить очередь
 *   #stop              очистить очередь
 *   #wait              ждать, пока очередь опустеет (до 180 с)
 *   #exec <команда>    выполнить вне очереди (в начало)
 *   #file <путь>       залить в очередь текстовый файл с командами
 *   #echo <текст>      написать в чат игры
 *   #close             закрыть соединение
 */
public final class CommandBridge {

    public static final ConcurrentLinkedDeque<String> QUEUE = new ConcurrentLinkedDeque<>();
    private static final AtomicLong SENT = new AtomicLong();
    private static final AtomicLong ACCEPTED = new AtomicLong();
    private static final List<Client> CLIENTS = new CopyOnWriteArrayList<>();

    public static volatile int port = 25599;
    public static volatile int rate = 10;
    /** >0 — сколько команд выгребать за тик в режиме залпа (турбо). 0 — обычный лимит rate. */
    public static volatile int turbo = 0;
    public static volatile boolean enabled = false;
    public static volatile String lastError = "";

    public static volatile boolean playerReady = false;
    /** Пауза после входа в мир: сервер кикает за команды сразу после подключения. */
    public static volatile long joinCooldownMs = 8000L;
    public static volatile double px, py, pz;
    public static volatile float yaw, pitch;
    public static volatile String dim = "?";

    private static ServerSocket server;
    private static Thread acceptor;

    /** Последнее соединение с сервером — чтобы ловить выход/новый вход. */
    private static volatile ClientPacketListener lastConn = null;
    /** До этого времени команды не отправляются (пауза после входа). */
    private static volatile long cooldownUntil = 0L;

    private CommandBridge() {
    }

    public static synchronized void start(int p, int r) {
        stop();
        port = p;
        rate = Math.max(1, r);
        lastError = "";
        try {
            ServerSocket s = new ServerSocket();
            s.setReuseAddress(true);
            s.bind(new InetSocketAddress(InetAddress.getLoopbackAddress(), port), 8);
            server = s;
        } catch (IOException ex) {
            server = null;
            enabled = false;
            lastError = ex.getClass().getSimpleName() + ": " + ex.getMessage();
            Destroper.LOGGER.error("мост: не смог занять порт {}", port, ex);
            return;
        }
        enabled = true;
        acceptor = new Thread(CommandBridge::acceptLoop, "Destroper-Bridge");
        acceptor.setDaemon(true);
        acceptor.start();
        Destroper.LOGGER.info("мост: слушаю 127.0.0.1:{} ({} команд/тик)", port, rate);
    }

    public static synchronized void stop() {
        enabled = false;
        for (Client c : CLIENTS) {
            c.close();
        }
        CLIENTS.clear();
        if (server != null) {
            try {
                server.close();
            } catch (IOException ignored) {
            }
            server = null;
        }
        acceptor = null;
    }

    public static String statusLine() {
        return "мост " + (enabled ? "ON" : "OFF")
                + " · порт " + port
                + " · " + (turbo > 0 ? "турбо " + turbo : rate + "") + "/тик"
                + " · в очереди " + QUEUE.size()
                + " · отправлено " + SENT.get()
                + " · принято " + ACCEPTED.get()
                + " · ghost " + (Destroper.ghostMode ? "ON" : "OFF")
                + (lastError.isEmpty() ? "" : " · ошибка: " + lastError);
    }

    // ------------------------------------------------------------- отправка

    /** Вызывается из клиентского тика: выгребает до rate команд за тик. */
    public static void pump(Minecraft mc) {
        if (!enabled) {
            return;
        }
        ClientPacketListener conn = mc.getConnection();
        if (conn == null) {
            // вышли с сервера — очередь не тащим в следующий вход
            if (lastConn != null) {
                lastConn = null;
                cooldownUntil = 0L;
                QUEUE.clear();
                Destroper.LOGGER.info("мост: выход с сервера, очередь сброшена");
            }
            return;
        }
        if (conn != lastConn) {
            // новый вход — чистим остатки и ждём, чтобы сервер не кикнул за спам
            lastConn = conn;
            QUEUE.clear();
            cooldownUntil = System.currentTimeMillis() + Math.max(0L, joinCooldownMs);
            Destroper.LOGGER.info("мост: новое соединение, очередь сброшена, пауза {} мс", joinCooldownMs);
            return;
        }
        if (!playerReady) {
            return;
        }
        if (System.currentTimeMillis() < cooldownUntil) {
            return;
        }
        int limit = turbo > 0 ? turbo : rate;
        int n = 0;
        while (n < limit) {
            String cmd = QUEUE.pollFirst();
            if (cmd == null) {
                break;
            }
            send(conn, cmd);
            n++;
        }
    }

    private static void send(ClientPacketListener conn, String cmd) {
        try {
            conn.send(new ServerboundChatCommandPacket(cmd));
            SENT.incrementAndGet();
        } catch (Throwable t) {
            Destroper.LOGGER.error("мост: команда не ушла: {}", cmd, t);
        }
    }

    // ------------------------------------------------------------- приём

    private static void acceptLoop() {
        while (enabled && server != null && !server.isClosed()) {
            try {
                Socket s = server.accept();
                Client c = new Client(s);
                CLIENTS.add(c);
                Thread t = new Thread(c::loop, "Destroper-Bridge-Client");
                t.setDaemon(true);
                t.start();
            } catch (IOException ex) {
                if (enabled) {
                    lastError = ex.getClass().getSimpleName() + ": " + ex.getMessage();
                }
                return;
            }
        }
    }

    private static void handle(Client c, String line) {
        String s = line.trim();
        if (s.isEmpty()) {
            return;
        }
        if (s.startsWith("#")) {
            control(c, s);
            return;
        }
        if (s.startsWith("/")) {
            s = s.substring(1);
        }
        if (s.isEmpty()) {
            return;
        }
        if (!playerReady) {
            c.reply("err нет игрока в мире");
            return;
        }
        QUEUE.addLast(s);
        ACCEPTED.incrementAndGet();
        c.reply("ok " + QUEUE.size());
    }

    private static void control(Client c, String s) {
        String body = s.substring(1).trim();
        int sp = body.indexOf(' ');
        String name = (sp < 0 ? body : body.substring(0, sp)).toLowerCase(Locale.ROOT);
        String arg = sp < 0 ? "" : body.substring(sp + 1).trim();

        switch (name) {
            case "help" -> c.reply("help: #pos #status #rate <n> #turbo <n> #attack [sand=N] [mobs=N] [radius=N] [type=zombie] #cooldown <ms> #clear #stop #wait #exec <cmd> #file <path> #echo <text> #ghost on|off #close");
            case "pos" -> {
                if (!playerReady) {
                    c.reply("err нет игрока в мире");
                } else {
                    c.reply(String.format(Locale.ROOT,
                            "pos %.2f %.2f %.2f yaw=%.1f pitch=%.1f dim=%s chunk=%d %d",
                            px, py, pz, yaw, pitch, dim,
                            (int) Math.floor(px) >> 4, (int) Math.floor(pz) >> 4));
                }
            }
            case "status" -> c.reply("status " + statusLine());
            case "rate" -> {
                try {
                    rate = Math.max(1, Integer.parseInt(arg));
                    c.reply("rate " + rate);
                } catch (NumberFormatException ex) {
                    c.reply("err rate нужно число");
                }
            }
            case "turbo" -> {
                try {
                    turbo = Math.max(0, Integer.parseInt(arg));
                    c.reply("turbo " + turbo);
                } catch (NumberFormatException ex) {
                    c.reply("err turbo нужно число (0 = выкл)");
                }
            }
            case "cooldown" -> {
                try {
                    joinCooldownMs = Math.max(0L, Long.parseLong(arg));
                    c.reply("cooldown " + joinCooldownMs);
                } catch (NumberFormatException ex) {
                    c.reply("err cooldown нужно число мс");
                }
            }
            case "attack" -> {
                if (!playerReady) {
                    c.reply("err нет игрока в мире");
                    return;
                }
                int sand = 8;
                int mobs = 400;
                int radius = 24;
                String mob = "zombie";
                for (String a : arg.split("\\s+")) {
                    int eq = a.indexOf('=');
                    if (eq < 0) {
                        continue;
                    }
                    String k = a.substring(0, eq).toLowerCase(Locale.ROOT);
                    String v = a.substring(eq + 1);
                    try {
                        switch (k) {
                            case "sand" -> sand = Math.max(0, Integer.parseInt(v));
                            case "mobs" -> mobs = Math.max(0, Integer.parseInt(v));
                            case "radius" -> radius = Math.max(1, Integer.parseInt(v));
                            case "type" -> mob = v;
                            default -> {
                            }
                        }
                    } catch (NumberFormatException ignored) {
                    }
                }
                int n = buildTripleAttack(sand, mobs, radius, mob);
                turbo = Math.max(turbo, n);
                c.reply("attack " + n + " queued=" + QUEUE.size() + " turbo=" + turbo);
            }
            case "clear", "stop" -> {
                QUEUE.clear();
                c.reply("clear 0");
            }
            case "wait" -> {
                long deadline = System.currentTimeMillis() + 180_000L;
                while (!QUEUE.isEmpty() && System.currentTimeMillis() < deadline) {
                    try {
                        Thread.sleep(40L);
                    } catch (InterruptedException ex) {
                        Thread.currentThread().interrupt();
                        break;
                    }
                }
                c.reply("done queued=" + QUEUE.size() + " sent=" + SENT.get());
            }
            case "exec" -> {
                if (arg.isEmpty()) {
                    c.reply("err пустая команда");
                } else if (!playerReady) {
                    c.reply("err нет игрока в мире");
                } else {
                    QUEUE.addFirst(arg.startsWith("/") ? arg.substring(1) : arg);
                    ACCEPTED.incrementAndGet();
                    c.reply("exec ok");
                }
            }
            case "file" -> {
                if (arg.isEmpty()) {
                    c.reply("err нужен путь");
                    return;
                }
                if (!playerReady) {
                    c.reply("err нет игрока в мире");
                    return;
                }
                try {
                    Path p = Path.of(arg.replace("\"", ""));
                    int n = 0;
                    for (String l : Files.readAllLines(p, StandardCharsets.UTF_8)) {
                        String t = l.trim();
                        if (t.isEmpty() || t.startsWith("#")) {
                            continue;
                        }
                        QUEUE.addLast(t.startsWith("/") ? t.substring(1) : t);
                        ACCEPTED.incrementAndGet();
                        n++;
                    }
                    c.reply("file " + n + " queued=" + QUEUE.size());
                } catch (Exception ex) {
                    c.reply("err " + ex.getClass().getSimpleName() + ": " + ex.getMessage());
                }
            }
            case "echo" -> {
                String text = arg;
                Destroper.onMainThread(() -> Destroper.msg(text));
                c.reply("echo ok");
            }
            case "ghost" -> {
                String v = arg.toLowerCase(Locale.ROOT);
                if (v.equals("on") || v.equals("1") || v.equals("true")) {
                    Destroper.ghostMode = true;
                } else if (v.equals("off") || v.equals("0") || v.equals("false")) {
                    Destroper.ghostMode = false;
                } else if (v.isEmpty() || v.equals("toggle")) {
                    Destroper.ghostMode = !Destroper.ghostMode;
                } else {
                    c.reply("err ghost: on|off|toggle");
                    return;
                }
                c.reply("ghost " + (Destroper.ghostMode ? "on" : "off"));
            }
            case "close", "quit", "bye" -> {
                c.reply("bye");
                c.close();
            }
            default -> c.reply("err неизвестная команда #" + name);
        }
    }

    // ------------------------------------------------------------- тройная атака

    /**
     * Собирает залп из трёх волн вокруг игрока:
     *  1) редстоун-машина: плита редстоуна + сетка наблюдателей, смотрящих друг на друга (бесконечный цикл
     *     обновлений блоков) + ряд поршней с блоками;
     *  2) песок: кубы 32x32x32 над игроком — каждый блок становится падающей сущностью (одна команда fill
     *     = до 32768 падающих блоков, поэтому сотни тысяч улетают десятком команд, а не сотней тысяч summon);
     *  3) мобы.
     *
     * @return сколько команд добавлено в очередь
     */
    private static int buildTripleAttack(int sandCubes, int mobs, int radius, String mob) {
        int cx = (int) Math.floor(px);
        int cy = (int) Math.floor(py);
        int cz = (int) Math.floor(pz);
        List<String> cmds = new java.util.ArrayList<>();

        // ---- 1) редстоун-машина
        int y0 = cy + 3;
        cmds.add("fill " + (cx - 8) + " " + y0 + " " + (cz - 8) + " " + (cx + 8) + " " + y0 + " " + (cz + 8) + " redstone_block");
        for (int x = cx - 8; x <= cx + 7; x += 2) {
            for (int z = cz - 8; z <= cz + 8; z += 2) {
                cmds.add("setblock " + x + " " + (y0 + 1) + " " + z + " observer[facing=east]");
                cmds.add("setblock " + (x + 1) + " " + (y0 + 1) + " " + z + " observer[facing=west]");
            }
        }
        for (int i = 0; i < 16; i++) {
            cmds.add("setblock " + (cx - 8 + i) + " " + (y0 + 1) + " " + (cz - 4) + " piston[facing=up]");
            cmds.add("setblock " + (cx - 8 + i) + " " + (y0 + 2) + " " + (cz - 4) + " stone");
        }

        // ---- 2) песок: кубы над игроком, падают в пустоту
        for (int i = 0; i < sandCubes; i++) {
            int by = cy + 20 + i * 32;
            cmds.add("fill " + (cx - 16) + " " + by + " " + (cz - 16) + " " + (cx + 15) + " " + (by + 31) + " " + (cz + 15) + " sand");
        }

        // ---- 3) мобы
        java.util.Random rng = new java.util.Random();
        for (int i = 0; i < mobs; i++) {
            int x = cx + rng.nextInt(radius * 2 + 1) - radius;
            int z = cz + rng.nextInt(radius * 2 + 1) - radius;
            int y = cy + 2 + rng.nextInt(10);
            cmds.add("summon " + mob + " " + x + " " + y + " " + z);
        }

        QUEUE.addAll(cmds);
        ACCEPTED.addAndGet(cmds.size());
        return cmds.size();
    }

    // ------------------------------------------------------------- соединение

    private static final class Client {
        private final Socket socket;
        private final BufferedReader in;
        private final BufferedWriter out;
        private volatile boolean closed = false;

        Client(Socket socket) throws IOException {
            this.socket = socket;
            this.socket.setTcpNoDelay(true);
            this.in = new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8));
            this.out = new BufferedWriter(new OutputStreamWriter(socket.getOutputStream(), StandardCharsets.UTF_8));
        }

        void loop() {
            try {
                String line;
                while (!closed && (line = in.readLine()) != null) {
                    handle(this, line);
                }
            } catch (IOException ignored) {
            } finally {
                close();
            }
        }

        void reply(String s) {
            if (closed) {
                return;
            }
            try {
                synchronized (out) {
                    out.write(s);
                    out.write('\n');
                    out.flush();
                }
            } catch (IOException ex) {
                close();
            }
        }

        void close() {
            closed = true;
            CLIENTS.remove(this);
            try {
                socket.close();
            } catch (IOException ignored) {
            }
        }
    }
}
