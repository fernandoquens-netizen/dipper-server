// ============================================================
//  DipperLarec — сервер мира (Node.js + Express + Neon Postgres)
//  Развёрнут на Render. Отдаёт только API, статика (index.html)
//  живёт отдельно (GitHub Pages / локальный файл).
//
//  Маршруты:
//    POST /api/auth/player  — вход/регистрация игрока (сервер + UID Аризоны)
//    POST /api/auth/dev     — вход разработчика (логин/пароль из базы)
//    POST /api/sync         — сохранение прогресса игрока
//    GET  /api/health       — проверка живости (Render Health Check)
// ============================================================

const express = require("express");
const crypto = require("crypto");
const { Pool } = require("pg");

const app = express();
app.use(express.json({ limit: "2mb" }));

// --- CORS: страница может лежать на GitHub Pages или открываться
//     из file:// — разрешаем запросы отовсюду (API всё равно закрыто токенами)
app.use((req, res, next) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET,POST,OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type");
  if (req.method === "OPTIONS") return res.sendStatus(204);
  next();
});

// --- Подключение к Neon: DATABASE_URL задаётся в Environment на Render
const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  ssl: { rejectUnauthorized: false },
});

// --- Схема: создаётся один раз, повторные запуски ничего не ломают
async function ensureSchema() {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS accounts (
      id         SERIAL PRIMARY KEY,
      nick       TEXT NOT NULL,
      server     INT  NOT NULL DEFAULT 0,
      uid        TEXT,
      role       TEXT NOT NULL DEFAULT 'player',
      password   TEXT,
      token      TEXT,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );
  `);
  await pool.query(`
    CREATE TABLE IF NOT EXISTS sync_data (
      account_id INT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
      data       JSONB NOT NULL DEFAULT '{}'::jsonb,
      updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );
  `);
  // Дев-аккаунт по умолчанию: логин dipper, пароль admin (смените!)
  await pool.query(`
    INSERT INTO accounts (nick, server, uid, role, password)
    VALUES ('dipper', 0, NULL, 'developer', 'admin')
    ON CONFLICT DO NOTHING;
  `);
}
ensureSchema().catch((e) => console.error("schema:", e));

// --- Вспомогательное: выдать свежий токен аккаунту
async function issueToken(accId) {
  const token = crypto.randomBytes(16).toString("hex");
  await pool.query("UPDATE accounts SET token=$1 WHERE id=$2", [token, accId]);
  return token;
}

// ============================================================
//  POST /api/auth/player
//  Принимает: { nick, server, uid }
//  Логика привязки:
//    1) главная — пара «сервер + UID» (UID Аризоны не меняется при смене ника)
//    2) если аккаунт есть по нику, но ещё без UID — привязываем UID к нему
//    3) иначе — создаём нового игрока
//    Если UID ещё не получен (pending) — работаем по нику, ничего не теряем.
// ============================================================
app.post("/api/auth/player", async (req, res) => {
  try {
    const nick = String(req.body.nick || "").trim();
    const server = parseInt(req.body.server, 10) || 0;
    const uid = String(req.body.uid || "").trim();
    const realUid = /^\d+$/.test(uid);
    if (!nick) return res.json({ ok: false, error: "Нет ника" });

    let acc = null;

    if (realUid) {
      // 1) главная привязка: сервер + UID
      const byUid = await pool.query(
        "SELECT * FROM accounts WHERE server=$1 AND uid=$2 LIMIT 1",
        [server, uid]
      );
      if (byUid.rows.length) {
        acc = byUid.rows[0];
        if (String(acc.nick) !== nick) {
          // игрок сменил ник в Аризоне — обновляем, прогресс остаётся
          await pool.query("UPDATE accounts SET nick=$1 WHERE id=$2", [nick, acc.id]);
          acc.nick = nick;
        }
      } else {
        // 2) аккаунт создан ранее по нику и ещё без UID — привязываем
        const byNick = await pool.query(
          `SELECT * FROM accounts
            WHERE server=$1 AND nick=$2
              AND (uid IS NULL OR uid='' OR uid='pending')
            LIMIT 1`,
          [server, nick]
        );
        if (byNick.rows.length) {
          acc = byNick.rows[0];
          await pool.query("UPDATE accounts SET uid=$1 WHERE id=$2", [uid, acc.id]);
        } else {
          // 3) новый игрок
          const ins = await pool.query(
            "INSERT INTO accounts (nick, server, uid, role) VALUES ($1,$2,$3,'player') RETURNING *",
            [nick, server, uid]
          );
          acc = ins.rows[0];
        }
      }
    } else {
      // UID ещё не получен: входим по нику, чтобы игрок сразу был в базе
      const byNick = await pool.query(
        `SELECT * FROM accounts
          WHERE server=$1 AND nick=$2
            AND (uid IS NULL OR uid='' OR uid='pending')
          LIMIT 1`,
        [server, nick]
      );
      if (byNick.rows.length) acc = byNick.rows[0];
      else {
        const ins = await pool.query(
          "INSERT INTO accounts (nick, server, uid, role) VALUES ($1,$2,NULL,'player') RETURNING *",
          [nick, server]
        );
        acc = ins.rows[0];
      }
    }

    const token = await issueToken(acc.id);
    return res.json({
      ok: true,
      id: acc.id,
      role: acc.role,
      token,
      name: acc.nick,
      display: acc.nick,
    });
  } catch (e) {
    console.error("auth/player:", e);
    return res.json({ ok: false, error: "Ошибка сервера" });
  }
});

// ============================================================
//  POST /api/auth/dev
//  Принимает: { user, pass }
//  Проверка по таблице accounts: роль developer/admin и пароль.
// ============================================================
app.post("/api/auth/dev", async (req, res) => {
  try {
    const user = String(req.body.user || "").trim();
    const pass = String(req.body.pass || "");
    if (!user || !pass) return res.json({ ok: false, error: "Введите логин и пароль" });

    const q = await pool.query(
      "SELECT * FROM accounts WHERE nick=$1 AND role IN ('developer','admin') LIMIT 1",
      [user]
    );
    if (!q.rows.length) return res.json({ ok: false, error: "Неверный логин или пароль" });

    const acc = q.rows[0];
    // Если пароль в базе ещё не задан — считаем аккаунт неактивным для входа
    if (!acc.password || String(acc.password) !== pass) {
      return res.json({ ok: false, error: "Неверный логин или пароль" });
    }

    const token = await issueToken(acc.id);
    return res.json({
      ok: true,
      role: acc.role,
      id: acc.id,
      token,
      name: acc.nick,
    });
  } catch (e) {
    console.error("auth/dev:", e);
    return res.json({ ok: false, error: "Ошибка сервера" });
  }
});

// ============================================================
//  POST /api/sync
//  Lua шлёт сюда прогресс. Принимает: { token } или { nick, server, uid }
//  + произвольный payload с данными.
// ============================================================
app.post("/api/sync", async (req, res) => {
  try {
    let acc = null;
    const token = String(req.body.token || "").trim();
    if (token) {
      const q = await pool.query("SELECT * FROM accounts WHERE token=$1 LIMIT 1", [token]);
      if (q.rows.length) acc = q.rows[0];
    }
    if (!acc) {
      const uid = String(req.body.uid || "").trim();
      const server = parseInt(req.body.server, 10) || 0;
      if (/^\d+$/.test(uid)) {
        const q = await pool.query(
          "SELECT * FROM accounts WHERE server=$1 AND uid=$2 LIMIT 1", [server, uid]);
        if (q.rows.length) acc = q.rows[0];
      }
    }
    if (!acc) {
      const nick = String(req.body.nick || "").trim();
      const server = parseInt(req.body.server, 10) || 0;
      if (nick) {
        const q = await pool.query(
          "SELECT * FROM accounts WHERE server=$1 AND nick=$2 LIMIT 1", [server, nick]);
        if (q.rows.length) acc = q.rows[0];
      }
    }
    if (!acc) return res.json({ ok: false, error: "Аккаунт не найден" });

    const { token: _t, nick: _n, server: _s, uid: _u, ...payload } = req.body;
    await pool.query(
      `INSERT INTO sync_data (account_id, data, updated_at)
       VALUES ($1, $2::jsonb, now())
       ON CONFLICT (account_id)
       DO UPDATE SET data = $2::jsonb, updated_at = now()`,
      [acc.id, JSON.stringify(payload)]
    );
    return res.json({ ok: true, id: acc.id });
  } catch (e) {
    console.error("sync:", e);
    return res.json({ ok: false, error: "Ошибка сервера" });
  }
});

// ============================================================
//  GET /api/health — для Render Health Check Path
// ============================================================
app.get("/api/health", (req, res) => res.json({ ok: true }));

// --- Старт
const PORT = process.env.PORT || 3000;
app.listen(PORT, () => console.log("DipperLarec server on port " + PORT));
