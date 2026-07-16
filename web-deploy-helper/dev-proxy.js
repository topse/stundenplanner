const http = require('http');
const httpProxy = require('http-proxy');
const fs = require('fs');
const path = require('path');

const FLUTTER_PORT = 5000;
const COUCHDB_PORT = 5984;
const PROXY_PORT = 8080;
const PID_FILE = path.join(__dirname, '.proxy.pid');

// Shut down any previously running instance
if (fs.existsSync(PID_FILE)) {
  const oldPid = parseInt(fs.readFileSync(PID_FILE, 'utf8'), 10);
  try { process.kill(oldPid); } catch (_) {}
  fs.unlinkSync(PID_FILE);
}

function cleanup() {
  try { fs.unlinkSync(PID_FILE); } catch (_) {}
}
process.on('exit', cleanup);
process.on('SIGTERM', () => { cleanup(); process.exit(0); });
process.on('SIGINT', () => { cleanup(); process.exit(0); });

const proxy = httpProxy.createProxyServer({ ws: true });
proxy.on('error', (err, req, res) => {
  console.error('Proxy error:', err.message);
  if (res && res.writeHead) { res.writeHead(502); res.end('Bad Gateway'); }
});

const server = http.createServer((req, res) => {
  if (req.url.startsWith('/db')) {
    req.url = req.url.slice(3) || '/';
    proxy.web(req, res, { target: `http://localhost:${COUCHDB_PORT}` });
  } else {
    proxy.web(req, res, { target: `http://localhost:${FLUTTER_PORT}` });
  }
});

server.on('upgrade', (req, socket, head) => {
  proxy.ws(req, socket, head, { target: `http://localhost:${FLUTTER_PORT}` });
});

function onReady() {
  fs.writeFileSync(PID_FILE, String(process.pid));
  console.log(`Dev proxy running on http://localhost:${PROXY_PORT}`);
  console.log(`  /db  →  CouchDB     at localhost:${COUCHDB_PORT}`);
  console.log(`  /*   →  Flutter dev at localhost:${FLUTTER_PORT}`);
}

let retries = 5;
server.on('error', (err) => {
  if (err.code === 'EADDRINUSE' && retries-- > 0) {
    setTimeout(() => server.close(() => server.listen(PROXY_PORT, onReady)), 300);
  } else {
    console.error('Failed to start proxy:', err.message);
    process.exit(1);
  }
});

server.listen(PROXY_PORT, onReady);
