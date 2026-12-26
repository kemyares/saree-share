const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');

const PORT = process.env.PORT || 3000;
const clients = new Map(); // id -> { id, name, type, res }

function getLocalIp() {
  const nets = os.networkInterfaces();
  for (const name of Object.keys(nets)) {
    for (const net of nets[name] || []) {
      if (net.family === 'IPv4' && !net.internal) {
        return net.address;
      }
    }
  }
  return 'localhost';
}

function broadcastPeers() {
  const list = Array.from(clients.values()).map(({ id, name, type }) => ({ id, name, type }));
  const payload = `event: peers\ndata: ${JSON.stringify(list)}\n\n`;
  for (const c of clients.values()) {
    try { c.res.write(payload); } catch (_) {}
  }
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, `http://${req.headers.host}`);

  // Serve Web UI
  if (req.method === 'GET' && url.pathname === '/') {
    const html = fs.readFileSync(path.join(__dirname, 'index.html'));
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(html);
    return;
  }

  // Real-time peer presence via Server-Sent Events (SSE)
  if (req.method === 'GET' && url.pathname === '/events') {
    const id = crypto.randomUUID();
    const name = decodeURIComponent(url.searchParams.get('name') || `جهاز-${id.slice(0, 4)}`);
    const type = url.searchParams.get('type') || 'desktop';

    res.writeHead(200, {
      'Content-Type': 'text/event-stream',
      'Cache-Control': 'no-cache',
      'Connection': 'keep-alive',
    });
    res.write(`event: welcome\ndata: ${JSON.stringify({ id, name })}\n\n`);

    clients.set(id, { id, name, type, res });
    broadcastPeers();

    req.on('close', () => {
      clients.delete(id);
      broadcastPeers();
    });
    return;
  }

  // Rename device
  if (req.method === 'POST' && url.pathname === '/rename') {
    let body = '';
    req.on('data', (chunk) => (body += chunk));
    req.on('end', () => {
      try {
        const { id, name } = JSON.parse(body);
        const c = clients.get(id);
        if (c && name) {
          c.name = String(name).slice(0, 40);
          broadcastPeers();
        }
        res.writeHead(200);
        res.end('OK');
      } catch (_) {
        res.writeHead(400);
        res.end('Bad Request');
      }
    });
    return;
  }

  // Direct text relay between any two browsers/PCs/phones
  if (req.method === 'POST' && url.pathname === '/text') {
    const to = req.headers['x-to'];
    const fromName = decodeURIComponent(req.headers['x-from-name'] || 'جهاز قريب');
    const target = clients.get(to);
    if (!target) {
      res.writeHead(404);
      res.end('Target not found');
      return;
    }
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const text = Buffer.concat(chunks).toString('utf8');
      target.res.write(`event: text\ndata: ${JSON.stringify({ fromName, text })}\n\n`);
      res.writeHead(200);
      res.end('OK');
    });
    return;
  }

  // Direct file relay (streamed in-memory as base64 event for simplicity & zero deps)
  if (req.method === 'POST' && url.pathname === '/send') {
    const to = req.headers['x-to'];
    const fromName = decodeURIComponent(req.headers['x-from-name'] || 'جهاز قريب');
    const fileName = decodeURIComponent(req.headers['x-file-name'] || 'file');
    const target = clients.get(to);
    if (!target) {
      res.writeHead(404);
      res.end('Target not found');
      return;
    }
    const chunks = [];
    let size = 0;
    const MAX_BYTES = 50 * 1024 * 1024; // 50 MB safety cap for browser relay
    let aborted = false;

    req.on('data', (c) => {
      size += c.length;
      if (size > MAX_BYTES) {
        aborted = true;
        res.writeHead(413);
        res.end('File too large (max 50MB for browser relay)');
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      if (aborted) return;
      const b64 = Buffer.concat(chunks).toString('base64');
      target.res.write(
        `event: file\ndata: ${JSON.stringify({ fromName, fileName, size, data: b64 })}\n\n`
      );
      res.writeHead(200);
      res.end('OK');
    });
    return;
  }

  res.writeHead(404);
  res.end('Not Found');
});

server.listen(PORT, '0.0.0.0', () => {
  const ip = getLocalIp();
  console.log(`\n⚡ سريع | Saree' Cross-Platform Web Server running!`);
  console.log(`   Local:   http://localhost:${PORT}`);
  console.log(`   Network: http://${ip}:${PORT}\n`);
});
