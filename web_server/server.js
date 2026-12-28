const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');

const PORT = process.env.PORT || 3000;
const RELAY_DIR = path.join(os.tmpdir(), 'saree_relay');
fs.mkdirSync(RELAY_DIR, { recursive: true });

const clients = new Map(); // id -> { id, name, type, res }
const pendingFiles = new Map(); // token -> { filePath, fileName, size, timer }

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

function sanitizeFileName(name) {
  return String(name || 'file')
    .replace(/[/\\]/g, '_')
    .replace(/\.\./g, '_')
    .trim() || 'file';
}

function cleanupToken(token) {
  const entry = pendingFiles.get(token);
  if (!entry) return;
  clearTimeout(entry.timer);
  pendingFiles.delete(token);
  fs.unlink(entry.filePath, () => {});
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

  // Streaming file relay (no RAM base64 cap — supports large files)
  if (req.method === 'POST' && url.pathname === '/send') {
    const to = req.headers['x-to'];
    const fromName = decodeURIComponent(req.headers['x-from-name'] || 'جهاز قريب');
    const fileName = sanitizeFileName(decodeURIComponent(req.headers['x-file-name'] || 'file'));
    const target = clients.get(to);
    if (!target) {
      res.writeHead(404);
      res.end('Target not found');
      return;
    }

    const token = crypto.randomUUID();
    const filePath = path.join(RELAY_DIR, token);
    const ws = fs.createWriteStream(filePath);
    let size = 0;

    req.on('data', (chunk) => { size += chunk.length; });
    req.on('error', () => {
      ws.destroy();
      fs.unlink(filePath, () => {});
    });
    ws.on('error', () => {
      fs.unlink(filePath, () => {});
      if (!res.headersSent) {
        res.writeHead(500);
        res.end('Write failed');
      }
    });

    req.pipe(ws);
    ws.on('finish', () => {
      // Auto-expire unclaimed relay files after 15 minutes
      const timer = setTimeout(() => cleanupToken(token), 15 * 60 * 1000);
      pendingFiles.set(token, { filePath, fileName, size, timer });
      try {
        target.res.write(
          `event: file\ndata: ${JSON.stringify({ fromName, fileName, size, downloadUrl: `/dl/${token}` })}\n\n`
        );
      } catch (_) {}
      res.writeHead(200);
      res.end('OK');
    });
    return;
  }

  // Stream relayed file to receiver and clean up after download
  if (req.method === 'GET' && url.pathname.startsWith('/dl/')) {
    const token = url.pathname.slice(4);
    const entry = pendingFiles.get(token);
    if (!entry || !fs.existsSync(entry.filePath)) {
      res.writeHead(404);
      res.end('File expired or not found');
      return;
    }
    res.writeHead(200, {
      'Content-Type': 'application/octet-stream',
      'Content-Length': entry.size,
      'Content-Disposition': `attachment; filename="${encodeURIComponent(entry.fileName)}"`,
    });
    const rs = fs.createReadStream(entry.filePath);
    rs.on('close', () => cleanupToken(token));
    rs.on('error', () => cleanupToken(token));
    rs.pipe(res);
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
