// DIPPERLAREC multiplayer server (Node.js + ws + Postgres auth)
const http = require('http');
const WebSocket = require('ws');
const crypto = require('crypto');
const { Pool } = require('pg');

const PORT = process.env.PORT || 3000;
const clients = new Map();

// подключение к базе (строка берётся из переменных окружения Render)
const pool = new Pool({ connectionString: process.env.DATABASE_URL });

function safe(s, max) {
  s = String(s == null ? '' : s).replace(/[\u0000-\u001f\u007f]/g, ' ').trim();
  return s.slice(0, max);
}
function sendTo(ws, obj) { try { ws.send(JSON.stringify(obj)); } catch (e) {} }
function broadcast(obj) { const s = JSON.stringify(obj); for (const [w] of clients) { try { w.send(s); } catch (e) {} } }
function sendCount() { broadcast({ t: 'n', n: clients.size }); }

// проверка сессии по токену — для всех будущих игровых действий
async function requireSession(token) {
  if (!token) return null;
  const r = await pool.query(`
    SELECT a.id, a.role, a.nick, a.az_server
    FROM sessions s JOIN accounts a ON a.id = s.account_id
    WHERE s.token = $1`, [token]);
  return r.rows[0] || null;
}

const server = http.createServer((req, res) => {
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.setHeader('Access-Control-Allow-Origin', '*');

  // preflight-запрос браузера (нужен для формы входа из HTML)
  if (req.method === 'OPTIONS') {
    res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
    res.end();
    return;
  }

  // --- вход разработчика (id = 0) ---
  if (req.method === 'POST' && req.url.split('?')[0] === '/api/auth/dev') {
    let body = '';
    req.on('data', c => body += c);
    req.on('end', async () => {
      let d; try { d = JSON.parse(body); } catch (e) { d = {}; }
      if (d.user !== process.env.DEV_USER || d.pass !== process.env.DEV_PASSWORD)
        return res.end(JSON.stringify({ ok: false, error: 'Неверный логин или пароль' }));
      try {
        await pool.query(
          `INSERT INTO accounts (id, username, role) VALUES (0, $1, 'developer')
           ON CONFLICT (id) DO NOTHING`, [process.env.DEV_USER]);
        const token = crypto.randomBytes(16).toString('hex');
        await pool.query(`INSERT INTO sessions (token, account_id) VALUES ($1, 0)`, [token]);
        res.end(JSON.stringify({ ok: true, role: 'developer', id: 0, token, name: d.user }));
      } catch (e) {
        console.error('auth/dev:', e.message);
        res.end(JSON.stringify({ ok: false, error: 'Ошибка базы' }));
      }
    });
    return;
  }

  // --- авторегистрация игрока по данным Аризоны (ник + сервер + UID) ---
  if (req.method === 'POST' && req.url.split('?')[0] === '/api/auth/player') {
    let body = '';
    req.on('data', c => body += c);
    req.on('end', async () => {
      let d; try { d = JSON.parse(body); } catch (e) { d = {}; }
      const nick = safe(d.nick, 32), serverId = parseInt(d.server) || 0;
      const uid = safe(d.uid, 32);
      if (!nick || !serverId)
        return res.end(JSON.stringify({ ok: false, error: 'нет данных Аризоны' }));
      try {
        let acc = null;
        // 1) ищем по UID (главный уникальный ключ)
        if (uid && uid !== 'pending') {
          const r = await pool.query(`SELECT * FROM accounts WHERE uid = $1`, [uid]);
          acc = r.rows[0] || null;
        }
        // 2) если UID ещё не пойман — ищем по нику + номеру сервера
        if (!acc) {
          const r2 = await pool.query(
            `SELECT * FROM accounts WHERE nick = $1 AND az_server = $2 AND uid IS NULL`,
            [nick, serverId]);
          acc = r2.rows[0] || null;
        }
        if (!acc) {
          // новый игрок: порядковый номер от 1 (0 закреплён за разработчиком)
          const next = await pool.query(
            `SELECT COALESCE(MAX(id), 0) + 1 AS id FROM accounts WHERE id > 0`);
          const ins = await pool.query(
            `INSERT INTO accounts (id, nick, az_server, uid) VALUES ($1,$2,$3,$4) RETURNING *`,
            [next.rows[0].id, nick, serverId, (uid && uid !== 'pending') ? uid : null]);
          acc = ins.rows[0];
        } else if (uid && uid !== 'pending' && !acc.uid) {
          // доигрались до /stats — закрепляем UID за аккаунтом
          await pool.query(`UPDATE accounts SET uid = $1 WHERE id = $2`, [uid, acc.id]);
          acc.uid = uid;
        }
        const token = crypto.randomBytes(16).toString('hex');
        await pool.query(`INSERT INTO sessions (token, account_id) VALUES ($1, $2)`, [token, acc.id]);
        res.end(JSON.stringify({ ok: true, role: 'player', id: acc.id, token,
          display: `${nick}[${serverId}](${acc.id})` }));
      } catch (e) {
        console.error('auth/player:', e.message);
        res.end(JSON.stringify({ ok: false, error: 'Ошибка базы' }));
      }
    });
    return;
  }

  // --- старый эндпоинт статистики ларцов (не трогаем) ---
  if (req.method === 'POST' && req.url.split('?')[0] === '/api/sync') {
    let body = '';
    let aborted = false;
    req.on('data', chunk => {
      if (aborted) return;
      body += chunk;
      if (body.length > 100000) {
        aborted = true;
        req.destroy();
      }
    });
    req.on('end', () => {
      if (aborted) return;
      let data;
      try {
        data = JSON.parse(body);
      } catch (e) {
        res.statusCode = 400;
        res.end(JSON.stringify({ error: 'Invalid JSON' }));
        return;
      }
      const totalOpened = (data && data.log && data.log.total_opened) || 0;
      const totalMoney = (data && data.log && data.log.total_money) || 0;
      const time = new Date().toLocaleTimeString();
      const ip = req.socket.remoteAddress || '';
      console.log(`[OK] ${time} от ${ip} | ларцов: ${totalOpened}, вирт: ${totalMoney}`);
      res.end(JSON.stringify({ status: 'ok' }));
    });
    return;
  }

  res.end(JSON.stringify({ status: 'ok', service: 'DIPPERLAREC', players: clients.size }));
});

const wss = new WebSocket.Server({ server, path: '/ws' });

wss.on('connection', (ws) => {
  const st = { id: 'p' + Date.now().toString(36) + Math.random().toString(36).slice(2, 4),
    nick: 'Игрок', x: 0, z: 0, ang: 0, a: 0, last: Date.now(), chatT: 0 };
  clients.set(ws, st);
  sendTo(ws, { t: 'w', id: st.id });
  sendCount();
  ws.on('message', (raw) => {
    let m; try { m = JSON.parse(raw.toString()); } catch (e) { return; }
    st.last = Date.now();
    if (m.t === 'hi') {
      if (m.id) st.id = safe(m.id, 16);
      if (m.nick) st.nick = safe(m.nick, 24) || 'Игрок';
    } else if (m.t === 'p') {
      if (isFinite(m.x)) st.x = +m.x;
      if (isFinite(m.z)) st.z = +m.z;
      if (isFinite(m.g)) st.ang = +m.g;
      st.a = (m.a | 0) || 0;
    } else if (m.t === 'c') {
      const now = Date.now();
      if (now - st.chatT < 1200) return;
      st.chatT = now;
      const txt = safe(m.m, 140);
      if (!txt) return;
      broadcast({ t: 'c', k: st.nick, m: txt });
    } else if (m.t === 'nk') {
      const nn = safe(m.n, 24);
      if (nn) st.nick = nn;
    } else if (m.t === 'o') {
      broadcast({ t: 'o', k: st.nick });
    }
  });
  ws.on('close', () => { clients.delete(ws); sendCount(); });
  ws.on('error', () => {});
});

setInterval(() => {
  if (!clients.size) return;
  for (const [ws] of clients) {
    const l = [];
    for (const [w2, s2] of clients) {
      if (w2 !== ws) l.push([s2.id, s2.nick, +s2.x.toFixed(2), +s2.z.toFixed(2), +s2.ang.toFixed(2), s2.a]);
    }
    sendTo(ws, { t: 's', l });
  }
}, 100);

setInterval(sendCount, 5000);
setInterval(() => {
  const now = Date.now();
  for (const [w2, s2] of clients) if (now - s2.last > 60000) { try { w2.terminate(); } catch (e) {} }
}, 10000);

server.listen(PORT, () => console.log('DIPPERLAREC server ready (with auth)'));
