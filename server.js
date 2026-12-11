// ============================================================
//  DIPPERLAREC multiplayer server (Node.js + ws)
//  Запуск: node server.js  (порт берётся из переменной окружения
//  PORT, Render задаёт её сам)
// ============================================================
const http = require('http');
const { WebSocketServer } = (() => { try { return require('ws'); } catch(e) { return { WebSocketServer: null }; } })();
const PORT = process.env.PORT || 3000;

if (!WebSocketServer) {
  console.error('Не найден модуль ws. Выполните: npm install');
  process.exit(1);
}

// ---------------- Состояние мира ----------------
const players = new Map();      // id -> {nick, x, y, z, ang, anim, lastSeen}
const openedChests = new Set(); // id открытых ларцов (общее состояние)
const CHEST_TIMEOUT = 20000;    // мс без новостей -> игрок удалён
const MAX_PLAYERS = 32;

function broadcast(data, exceptId) {
  const msg = JSON.stringify(data);
  for (const [id, ws] of socks) {
    if (id !== exceptId && ws.readyState === 1) ws.send(msg);
  }
}

const socks = new Map(); // id -> ws
let nextId = 1;

// ---------------- HTTP: статус для Render ----------------
const server = http.createServer((req, res) => {
  if (req.url === '/health' || req.url === '/') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({
      status: 'ok',
      players: players.size,
      openedChests: openedChests.size,
      uptime: Math.round(process.uptime())
    }));
  } else { res.writeHead(404); res.end(); }
});

// ---------------- WebSocket ----------------
const wss = new WebSocketServer({ server });

wss.on('connection', (ws) => {
  if (players.size >= MAX_PLAYERS) { ws.close(); return; }
  const id = 'p' + (nextId++);
  socks.set(id, ws);
  players.set(id, { nick: 'Dipper', x: 0, y: 0, z: 0, ang: 0, anim: 'idle', lastSeen: Date.now() });

  // новому игроку: его id + список всех + открытые ларцы
  const snapshot = [...players.entries()].map(([pid, p]) =>
    ({ id: pid, nick: p.nick, x: p.x, y: p.y, z: p.z, ang: p.ang, anim: p.anim }));
  ws.send(JSON.stringify({ t: 'init', id, players: snapshot, chests: [...openedChests] }));
  broadcast({ t: 'join', id, nick: 'Dipper' }, id);

  ws.on('message', (raw) => {
    let m; try { m = JSON.parse(raw); } catch (e) { return; }
    const p = players.get(id); if (!p) return;
    p.lastSeen = Date.now();
    switch (m.t) {
      case 'state': // {t, x, y, z, ang, anim, nick?}
        if (Number.isFinite(m.x)) p.x = m.x;
        if (Number.isFinite(m.y)) p.y = m.y;
        if (Number.isFinite(m.z)) p.z = m.z;
        if (Number.isFinite(m.ang)) p.ang = m.ang;
        if (typeof m.anim === 'string') p.anim = m.anim.slice(0, 8);
        if (typeof m.nick === 'string' && m.nick.trim()) p.nick = m.nick.trim().slice(0, 24);
        broadcast({ t: 'state', id, x: p.x, y: p.y, z: p.z, ang: p.ang, anim: p.anim, nick: p.nick }, id);
        break;
      case 'chest': // {t, id: <id ларца>} — открытие
        if (typeof m.id === 'string' && m.id.length <= 32 && !openedChests.has(m.id)) {
          openedChests.add(m.id);
          broadcast({ t: 'chest', id: m.id, by: id, nick: players.get(id).nick });
        }
        break;
    }
  });

  ws.on('close', () => {
    socks.delete(id); players.delete(id);
    broadcast({ t: 'leave', id });
  });
});

// ---------------- Таймер: выписываем призраков ----------------
setInterval(() => {
  const now = Date.now();
  for (const [id, p] of players) {
    if (now - p.lastSeen > CHEST_TIMEOUT) {
      players.delete(id);
      const s = socks.get(id);
      if (s) { try { s.terminate(); } catch (e) {} }
      socks.delete(id);
      broadcast({ t: 'leave', id });
    }
  }
}, 5000);

server.listen(PORT, () => {
  console.log('DIPPERLAREC server ready on port ' + PORT);
});
