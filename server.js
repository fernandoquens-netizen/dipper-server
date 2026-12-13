// DIPPERLAREC multiplayer server (Node.js + ws)
const http = require('http');
const WebSocket = require('ws');

const PORT = process.env.PORT || 3000;
const clients = new Map();

function safe(s, max) {
  s = String(s == null ? '' : s).replace(/[\u0000-\u001f\u007f]/g, ' ').trim();
  return s.slice(0, max);
}
function sendTo(ws, obj) { try { ws.send(JSON.stringify(obj)); } catch (e) {} }
function broadcast(obj) { const s = JSON.stringify(obj); for (const [w] of clients) { try { w.send(s); } catch (e) {} } }
function sendCount() { broadcast({ t: 'n', n: clients.size }); }

const server = http.createServer((req, res) => {
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.setHeader('Access-Control-Allow-Origin', '*');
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
  } else {
    res.end(JSON.stringify({ status: 'ok', service: 'DIPPERLAREC', players: clients.size }));
  }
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

server.listen(PORT, () => console.log('DIPPERLAREC server ready'));
