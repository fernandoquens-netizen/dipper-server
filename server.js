const http = require('http');
const WebSocket = require('ws');

const PORT = process.env.PORT || 3000;
const TIMEOUT = 20000; // мс без активности -> игрок удаляется

const server = http.createServer((req, res) => {
  res.setHeader('Content-Type', 'application/json');
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.end(JSON.stringify({ status: 'ok', service: 'DIPPERLAREC', players: wss.clients.size }));
});

const wss = new WebSocket.Server({ server });

const rooms = new Map(); // room -> Map(id -> {ws, nick, last, x, z, ang, a})

function roomOf(ws) { return rooms.get(ws._room || 'main'); }

function broadcast(room, msg, exceptId) {
  const r = rooms.get(room);
  if (!r) return;
  const s = JSON.stringify(msg);
  for (const [id, p] of r) {
    if (exceptId && id === exceptId) continue;
    if (p.ws.readyState === 1) { try { p.ws.send(s); } catch (e) {} }
  }
}

wss.on('connection', (ws) => {
  ws.isAlive = true;
  ws.on('pong', () => { ws.isAlive = true; });

  ws.on('message', (raw) => {
    let m;
    try { m = JSON.parse(raw); } catch (e) { return; }
    if (!m || typeof m.t !== 'string') return;

    if (m.t === 'hi') {
      ws._id = String(m.id || 'a' + Date.now().toString(36)).slice(0, 24);
      ws._nick = String(m.nick || 'игрок').slice(0, 20);
      ws._room = 'main';
      if (!rooms.has(ws._room)) rooms.set(ws._room, new Map());
      const r = rooms.get(ws._room);
      // если уже был с этим id (переподключение) — убираем старую запись
      if (r.has(ws._id)) { try { r.get(ws._id).ws.terminate(); } catch (e) {} }
      r.set(ws._id, { ws, nick: ws._nick, last: Date.now() });
      try { ws.send(JSON.stringify({ t: 'you', id: ws._id })); } catch (e) {}
      for (const [id, p] of r) {
        if (id !== ws._id) { try { ws.send(JSON.stringify({ t: 'join', id, nick: p.nick })); } catch (e) {} }
      }
      broadcast(ws._room, { t: 'join', id: ws._id, nick: ws._nick }, ws._id);
    }
    else if (m.t === 'st' && ws._id) {
      const r = roomOf(ws); if (!r) return;
      const p = r.get(ws._id);
      if (p) {
        p.last = Date.now();
        p.x = +m.x || 0; p.z = +m.z || 0; p.ang = +m.ang || 0; p.a = (+m.a | 0);
      }
      broadcast(ws._room, { t: 'st', id: ws._id, x: +m.x || 0, z: +m.z || 0, ang: +m.ang || 0, a: (+m.a | 0) }, ws._id);
    }
    else if (m.t === 'open' && ws._id) {
      broadcast(ws._room, { t: 'open', id: ws._id, nick: ws._nick, chest: String(m.chest || '').slice(0, 40) }, ws._id);
    }
  });

  ws.on('close', () => {
    if (!ws._id) return;
    const r = rooms.get(ws._room || 'main');
    if (r && r.get(ws._id) && r.get(ws._id).ws === ws) {
      r.delete(ws._id);
      broadcast(ws._room || 'main', { t: 'leave', id: ws._id });
    }
  });
  ws.on('error', () => {});
});

// вычистка призраков (молчат дольше TIMEOUT)
setInterval(() => {
  const now = Date.now();
  for (const [rn, r] of rooms) {
    for (const [id, p] of r) {
      if (now - p.last > TIMEOUT || p.ws.readyState > 1) {
        try { p.ws.terminate(); } catch (e) {}
        r.delete(id);
        broadcast(rn, { t: 'leave', id });
      }
    }
  }
}, 5000);

// ping/pong для Render (не даёт соединениям протухнуть)
setInterval(() => {
  wss.clients.forEach((c) => {
    if (c.isAlive === false) { try { c.terminate(); } catch (e) {} return; }
    c.isAlive = false;
    try { c.ping(); } catch (e) {}
  });
}, 15000);

server.listen(PORT, () => console.log('DIPPERLAREC server ready'));
