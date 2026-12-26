'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');

// 공유기를 옮기면 바뀌는 주소 대신 Tailscale 주소를 CANVAS_RELAY_LISTEN으로 준다.
const host = process.env.CANVAS_RELAY_LISTEN || '192.168.45.4';
const port = Number(process.env.CANVAS_RELAY_LISTEN_PORT || 8791);
const vaultRoot = process.env.CANVAS_RELAY_VAULT_ROOT || '';
const every = Number(process.env.CANVAS_RELAY_CHECK_MS || 5000);

let said = '';
function say(text) {
  if (text === said) return;   // 같은 상태를 되풀이해 적지 않는다. 예전 기록은 이렇게 160MB가 됐다.
  said = text;
  process.stdout.write(`${new Date().toISOString()} ${text}\n`);
}
const hasAddress = () => Object.values(os.networkInterfaces()).flat().some(item => item.address === host);
function hasVault() {
  try { return !vaultRoot || fs.statSync(vaultRoot).isDirectory(); } catch { return false; }
}
function missing() {
  if (!hasAddress()) return `waiting: this Mac has no address ${host} yet`;
  if (!hasVault()) return 'waiting: the vault folder is missing';
  return null;
}

function start() {
  const reason = missing();
  if (reason) { say(reason); return setTimeout(start,every); }
  const tokenFile = path.join(os.homedir(),'Library','Application Support','CanvasBridgeRelay','token');
  process.env.CANVAS_RELAY_TOKEN = fs.readFileSync(tokenFile,'utf8').trim();
  const server = require('./server').createServer();
  server.on('error',error => { say(`listen failed: ${error.code}`); process.exit(1); });
  server.listen(port,host,() => say(`CanvasBridge relay ready on ${port}`));
  setInterval(() => {
    // 주소가 사라지면 끝낸다. launchd가 다시 켜고, 주소가 돌아올 때까지 위에서 기다린다.
    if (!hasAddress()) { say(`address ${host} went away; restarting`); process.exit(0); }
    say(hasVault() ? `CanvasBridge relay ready on ${port}` : 'the vault folder is missing; saves are refused');
  },every);
}
start();
