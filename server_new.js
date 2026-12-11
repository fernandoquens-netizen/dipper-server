// DIPPERLAREC multiplayer server (Node.js + ws)
const http = require('http');
const WebSocket = require('ws');

const PORT = process.env.PORT || 3000;
const TIMEOUT_MS = 25000; // молчащий дольше — выписываем
const MAX_PLAYERS = 24;

const players = new Map(); // id -> {ws,nick,x,z,ang,a,last}

const server = http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify({ status: 'ok', service: 'DIPPERLAREC', players: players.size }));
});

const wss = new WebSocket.Server({ server });

function safeSend(ws, obj) {
  if (ws && ws.readyState === 1) { try { ws.send(JSON.stringify(obj)); } catch (e) {} }
}
function broadcast(obj, exceptId) {
  for (const [id, p] of players) { if (id !== exceptId) safeSend(p.ws, obj); }
}

wss.on('connection', (ws) => {
  let myId = null;
  ws.on('message', (raw) => {
    let m; try { m = JSON.parse(raw.toString()); } catch (e) { return; }
    if (!m || typeof m !== 'object') return;

    if (m.t === 'hi') {
      const id = String(m.id || '').slice(0, 32);
      if (!id) { try { ws.close(); } catch (e) {} return; }
      const nick = String(m.nick || 'player').slice(0, 24);
      if (players.size >= MAX_PLAYERS) { safeSend(ws, { t: 'full' }); try { ws.close(); } catch (e) {} return; }
      const prev = players.get(id);
      const isNew = !prev;
      players.set(id, { ws, nick, x: 0, z: 0, ang: 0, a: 0, last: Date.now() });
      myId = id;
      if (isNew) broadcast({ t: 'join', id, nick }, id);
      for (const [pid, pp] of players) { if (pid !== id) safeSend(ws, { t: 'join', id: pid, nick: pp.nick }); }
      return;
    }
    if (!myId || !players.has(myId)) return;
    const p = players.get(myId);
    p.last = Date.now();

    if (m.t === 'st') {
      p.x = +m.x || 0; p.z = +m.z || 0; p.ang = +m.ang || 0; p.a = +m.a || 0;
      broadcast({ t: 'st', id: myId, x: p.x, z: p.z, ang: p.ang, a: p.a }, myId);
    } else if (m.t === 'open') {
      broadcast({ t: 'open', id: myId, nick: p.nick, chest: String(m.chest || '').slice(0, 64) }, myId);
    } else if (m.t === 'nick') {
      p.nick = String(m.nick || p.nick).slice(0, 24);
      broadcast({ t: 'nick', id: myId, nick: p.nick }, myId);
    }
  });

  ws.on('close', () => {
    if (myId && players.has(myId) && players.get(myId).ws === ws) {
      players.delete(myId);
      broadcast({ t: 'leave', id: myId });
    }
  });
  ws.on('error', () => {});
});

setInterval(() => {
  const now = Date.now();
  for (const [id, p] of players) {
    if (now - p.last > TIMEOUT_MS) {
      try { p.ws.close(); } catch (e) {}
      players.delete(id);
      broadcast({ t: 'leave', id });
    }
  }
}, 5000);

setInterval(() => {
  for (const [, p] of players) { if (p.ws.readyState === 1) { try { p.ws.ping(); } catch (e) {} } }
}, 10000);

server.listen(PORT, () => console.log('DIPPERLAREC server ready'));
