console.log("server.js: старт, версия 3");
const express = require("express");
const { Pool } = require("pg");
const crypto = require("crypto");

const app = express();
app.use(express.json());

// CORS: HTML-форма разработчика открывается локально и ходит на этот сервер
app.use((req, res, next) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type, Authorization");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  if (req.method === "OPTIONS") return res.sendStatus(204);
  next();
});

const pool = new Pool({
  connectionString: process.env.DATABASE_URL,
  ssl: { rejectUnauthorized: false },
});

const UID_RE = /^\d+$/;
const newToken = () => crypto.randomBytes(16).toString("hex");

async function ensureSchema() {
  await pool.query(`CREATE TABLE IF NOT EXISTS accounts (
    id serial PRIMARY KEY,
    username text,
    role text DEFAULT 'player',
    nick text,
    az_server text DEFAULT '0',
    uid text,
    created_at timestamptz DEFAULT now(),
    password text,
    token text
  )`);
  await pool.query(`CREATE TABLE IF NOT EXISTS sync_data (
    id serial PRIMARY KEY,
    account_id integer,
    data jsonb DEFAULT '{}'::jsonb,
    updated_at timestamptz DEFAULT now()
  )`);

  // дев-аккаунт: создаём, только если его ещё нет
  const dev = await pool.query("SELECT id, password FROM accounts WHERE nick='dipper' LIMIT 1");
  if (!dev.rows.length) {
    await pool.query("INSERT INTO accounts (nick, role, password, az_server) VALUES ('dipper','developer','admin','0')");
    console.log("Создан дев-аккаунт dipper (пароль admin) — ОБЯЗАТЕЛЬНО смени пароль в базе!");
  } else if (!dev.rows[0].password) {
    await pool.query("UPDATE accounts SET password='admin' WHERE id=$1", [dev.rows[0].id]);
    console.log("Дев-аккаунту dipper выставлен пароль admin — ОБЯЗАТЕЛЬНО смени его в базе!");
  }
}

// ---------- /api/health ----------
app.get("/api/health", (req, res) => res.json({ ok: true }));

// ---------- /api/auth/player ----------
// Главная привязка: сервер + UID Аризоны. Ник — просто отображаемое имя.
// Сменил ник -> зашёл -> тот же UID -> сервер нашёл запись и обновил ник.
app.post("/api/auth/player", async (req, res) => {
  try {
    const nick = String(req.body.nick || "").trim();
    const server = String(req.body.server || "0").trim();
    const uid = String(req.body.uid || "").trim();
    if (!nick) return res.json({ ok: false, error: "Нет ника" });

    let acc = null;

    if (uid && UID_RE.test(uid)) {
      // 1) главная привязка: сервер + UID
      const byUid = await pool.query(
        "SELECT * FROM accounts WHERE az_server=$1 AND uid=$2 LIMIT 1",
        [server, uid]
      );
      if (byUid.rows.length) {
        acc = byUid.rows[0];
        if (String(acc.nick) !== nick) {
          await pool.query("UPDATE accounts SET nick=$1 WHERE id=$2", [nick, acc.id]);
          acc.nick = nick;
        }
      } else {
        // 2) аккаунт ещё не привязан к UID (вход по нику) — привязываем
        const byNick = await pool.query(
          "SELECT * FROM accounts WHERE az_server=$1 AND nick=$2 AND (uid IS NULL OR uid='' OR uid='pending') LIMIT 1",
          [server, nick]
        );
        if (byNick.rows.length) {
          acc = byNick.rows[0];
          await pool.query("UPDATE accounts SET uid=$1 WHERE id=$2", [uid, acc.id]);
          acc.uid = uid;
        } else {
          // 3) новый игрок
          const ins = await pool.query(
            "INSERT INTO accounts (nick, az_server, uid, role) VALUES ($1,$2,$3,'player') RETURNING *",
            [nick, server, uid]
          );
          acc = ins.rows[0];
        }
      }
    } else {
      // UID ещё не получен: работаем по нику, чтобы игрок сразу был в базе
      const byNick = await pool.query(
        "SELECT * FROM accounts WHERE az_server=$1 AND nick=$2 AND (uid IS NULL OR uid='' OR uid='pending') LIMIT 1",
        [server, nick]
      );
      if (byNick.rows.length) {
        acc = byNick.rows[0];
      } else {
        const ins = await pool.query(
          "INSERT INTO accounts (nick, az_server, uid, role) VALUES ($1,$2,NULL,'player') RETURNING *",
          [nick, server]
        );
        acc = ins.rows[0];
      }
    }

    const tok = newToken();
    await pool.query("UPDATE accounts SET token=$1 WHERE id=$2", [tok, acc.id]);
    return res.json({ ok: true, id: acc.id, role: acc.role, token: tok, name: acc.nick, display: acc.nick });
  } catch (e) {
    console.error("auth/player:", e);
    return res.json({ ok: false, error: "Ошибка сервера" });
  }
});

// ---------- /api/auth/dev ----------
app.post("/api/auth/dev", async (req, res) => {
  try {
    const nick = String(req.body.nick || "").trim();
    const password = String(req.body.password || "");
    if (!nick || !password) return res.json({ ok: false, error: "Заполни ник и пароль" });

    const r = await pool.query(
      "SELECT * FROM accounts WHERE nick=$1 AND role IN ('developer','admin') LIMIT 1",
      [nick]
    );
    if (!r.rows.length) return res.json({ ok: false, error: "Нет аккаунта разработчика" });

    const acc = r.rows[0];
    if (String(acc.password || "") !== password) {
      return res.json({ ok: false, error: "Неверный пароль" });
    }

    const tok = newToken();
    await pool.query("UPDATE accounts SET token=$1 WHERE id=$2", [tok, acc.id]);
    return res.json({ ok: true, id: acc.id, role: acc.role, token: tok, name: acc.nick });
  } catch (e) {
    console.error("auth/dev:", e);
    return res.json({ ok: false, error: "Ошибка сервера" });
  }
});

// ---------- поиск аккаунта для /api/sync ----------
// приоритет: токен -> сервер+UID -> сервер+ник
async function find_account(token, uid, nick, server) {
  if (token) {
    const r = await pool.query("SELECT * FROM accounts WHERE token=$1 LIMIT 1", [token]);
    if (r.rows.length) return r.rows[0];
  }
  if (uid && UID_RE.test(uid)) {
    const r = await pool.query(
      "SELECT * FROM accounts WHERE az_server=$1 AND uid=$2 LIMIT 1",
      [server || "0", uid]
    );
    if (r.rows.length) return r.rows[0];
  }
  if (nick) {
    const r = await pool.query(
      "SELECT * FROM accounts WHERE az_server=$1 AND nick=$2 LIMIT 1",
      [server || "0", nick]
    );
    if (r.rows.length) return r.rows[0];
  }
  return null;
}

// ---------- /api/sync ----------
app.post("/api/sync", async (req, res) => {
  try {
    const token = String(req.body.token || "").trim();
    const uid = String(req.body.uid || "").trim();
    const nick = String(req.body.nick || "").trim();
    const server = String(req.body.server || "0").trim();
    const data = req.body.data;
    if (typeof data !== "object" || data === null) {
      return res.json({ ok: false, error: "Нет данных" });
    }

    const acc = await find_account(token, uid, nick, server);
    if (!acc) return res.json({ ok: false, error: "Аккаунт не найден" });

    const existing = await pool.query(
      "SELECT id FROM sync_data WHERE account_id=$1 LIMIT 1",
      [acc.id]
    );
    if (existing.rows.length) {
      await pool.query("UPDATE sync_data SET data=$1, updated_at=now() WHERE account_id=$2", [data, acc.id]);
    } else {
      await pool.query("INSERT INTO sync_data (account_id, data) VALUES ($1,$2)", [acc.id, data]);
    }
    return res.json({ ok: true, id: acc.id, name: acc.nick });
  } catch (e) {
    console.error("sync:", e);
    return res.json({ ok: false, error: "Ошибка сервера" });
  }
});

app.get("/api/sync", async (req, res) => {
  try {
    const token = String(req.query.token || "").trim();
    const uid = String(req.query.uid || "").trim();
    const nick = String(req.query.nick || "").trim();
    const server = String(req.query.server || "0").trim();

    const acc = await find_account(token, uid, nick, server);
    if (!acc) return res.json({ ok: false, error: "Аккаунт не найден" });

    const r = await pool.query("SELECT data, updated_at FROM sync_data WHERE account_id=$1 LIMIT 1", [acc.id]);
    if (!r.rows.length) return res.json({ ok: true, data: null });
    return res.json({ ok: true, data: r.rows[0].data, updated_at: r.rows[0].updated_at });
  } catch (e) {
    console.error("sync/get:", e);
    return res.json({ ok: false, error: "Ошибка сервера" });
  }
});

ensureSchema()
  .then(() => console.log("Схема готова"))
  .catch((e) => console.error("ensureSchema:", e));

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => console.log("Сервер запущен на порту " + PORT));

