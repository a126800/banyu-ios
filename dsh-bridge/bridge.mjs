#!/usr/bin/env node
// 肥鱼伴侣 · DSH 电脑桥接
// Lets the phone app hand chat messages to DeepSeek Harness (`dsh --profile headless`) on this computer
// and streams the answer back as Server-Sent Events. No npm dependencies: Node 22.19+ only (dsh needs it anyway).
//
//   GET  /v1/health   header X-Bridge-Token → {"ok":true,...}
//   POST /v1/chat     header X-Bridge-Token, body {"message":"...","sessionId":"session-…"?}
//                     → text/event-stream of {"type":"status|delta|session|done|error", ...}
import http from 'node:http';
import os from 'node:os';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn, execFile } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const configPath = path.join(here, 'config.json');
const VERSION = '1.0.0';

// ---------- config ----------
const defaults = {
  port: 3210,
  host: '0.0.0.0',
  token: '',
  dshCommand: 'dsh',                 // e.g. "dsh", "npx @deepseek-ai/dsh", or a full path to dsh.cmd
  profile: 'headless',
  workdir: path.join(os.homedir(), 'dsh-workspace'),
  permissionMode: '',                // e.g. "workspace-write"; empty = dsh default
  approvalPolicy: 'never',           // headless has no one to answer prompts; "ask" would hang
  addDirs: [],
  jsonEvents: false,                 // true = pass --json and stream run events as status lines
  taskTimeoutMinutes: 20,
  maxMessageChars: 20000
};

function loadConfig() {
  let saved = {};
  try { saved = JSON.parse(fs.readFileSync(configPath, 'utf8')); } catch { /* first run */ }
  const config = { ...defaults, ...saved };
  if (!config.workdir) config.workdir = defaults.workdir;
  if (!Number.isInteger(Number(config.port)) || Number(config.port) <= 0) config.port = defaults.port;
  if (!Array.isArray(config.addDirs)) config.addDirs = [];
  if (process.env.DSH_BRIDGE_TOKEN) config.token = process.env.DSH_BRIDGE_TOKEN;
  if (process.env.DSH_BRIDGE_PORT) config.port = Number(process.env.DSH_BRIDGE_PORT);
  let changed = false;
  if (!config.token || String(config.token).length < 12) {
    config.token = crypto.randomBytes(18).toString('base64url');
    changed = true;
  }
  if (!fs.existsSync(configPath) || changed) {
    fs.writeFileSync(configPath, JSON.stringify(config, null, 2), 'utf8');
  }
  fs.mkdirSync(config.workdir, { recursive: true });
  return config;
}

const config = loadConfig();
const isWindows = process.platform === 'win32';

// ---------- helpers ----------
const lanAddresses = () => Object.values(os.networkInterfaces()).flat()
  .filter(item => item && item.family === 'IPv4' && !item.internal).map(item => item.address);

const tokenOK = header => {
  const given = Buffer.from(String(header || ''));
  const expected = Buffer.from(String(config.token));
  return given.length === expected.length && crypto.timingSafeEqual(given, expected);
};

const failures = new Map(); // ip -> {count, until}
const blocked = ip => { const entry = failures.get(ip); return entry && entry.until > Date.now(); };
const recordFailure = ip => {
  const entry = failures.get(ip) || { count: 0, until: 0 };
  entry.count += 1;
  if (entry.count >= 5) { entry.until = Date.now() + 60_000; entry.count = 0; }
  failures.set(ip, entry);
};

const json = (res, status, body) => {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(body));
};

const readBody = req => new Promise((resolve, reject) => {
  let size = 0; const parts = [];
  req.on('data', chunk => {
    size += chunk.length;
    if (size > 1_000_000) { reject(new Error('请求太大')); req.destroy(); return; }
    parts.push(chunk);
  });
  req.on('end', () => resolve(Buffer.concat(parts).toString('utf8')));
  req.on('error', reject);
});

const splitCommand = command => (command.match(/"[^"]*"|\S+/g) || []).map(part => part.replace(/^"|"$/g, ''));

function dshArgs(sessionId) {
  const args = ['--profile', config.profile];
  if (config.jsonEvents) args.push('--json');
  if (sessionId) args.push('--session-id', sessionId);
  if (config.permissionMode) args.push('--permission-mode', config.permissionMode);
  if (config.approvalPolicy) args.push('--approval-policy', config.approvalPolicy);
  for (const dir of config.addDirs || []) args.push('--add-dir', dir);
  args.push('-'); // task text comes from stdin, so no shell quoting of user text is ever needed
  return args;
}

function startDsh(sessionId) {
  const [command, ...prefix] = splitCommand(config.dshCommand);
  const args = [...prefix, ...dshArgs(sessionId)];
  // npm installs dsh as dsh.cmd on Windows, which needs a shell. Every argument here is
  // fixed or validated (session ids match /^session-[\w-]+$/), never user text.
  return spawn(command, args, {
    cwd: config.workdir,
    shell: isWindows,
    windowsHide: true,
    env: { ...process.env, FORCE_COLOR: '0', NO_COLOR: '1' }
  });
}

function killTree(child) {
  if (!child || child.exitCode !== null) return;
  if (isWindows) execFile('taskkill', ['/PID', String(child.pid), '/T', '/F'], () => {});
  else child.kill('SIGTERM');
}

const stripAnsi = text => text.replace(/\u001b\[[0-9;?]*[ -/]*[@-~]/g, '').replace(/\r/g, '');
const sessionPattern = /\bsession-[A-Za-z0-9_-]{6,}\b/;

// Best-effort reading of `--json` run events (the schema is still changing upstream).
function describeEvent(event) {
  const type = String(event.type || event.event || event.kind || '').toLowerCase();
  const pick = (...keys) => { for (const key of keys) if (typeof event[key] === 'string' && event[key].trim()) return event[key]; return ''; };
  const tool = pick('tool', 'toolName', 'name');
  if (type.includes('tool')) return { status: tool ? `调用工具：${tool}` : '正在调用工具…' };
  if (type.includes('delta')) return { delta: pick('delta', 'text', 'content') };
  if (/(final|result|answer|assistant|message)/.test(type)) return { final: pick('text', 'content', 'message', 'output', 'result', 'answer') };
  return { status: type ? `DSH：${type}` : '' };
}

let running = null; // only one task at a time: one agent, one working directory

async function handleChat(req, res) {
  let body;
  try { body = JSON.parse(await readBody(req) || '{}'); } catch { return json(res, 400, { error: '请求格式不正确' }); }
  const message = typeof body.message === 'string' ? body.message.trim() : '';
  if (!message) return json(res, 400, { error: '消息是空的' });
  if (message.length > config.maxMessageChars) return json(res, 413, { error: `消息最多 ${config.maxMessageChars} 字` });
  const sessionId = typeof body.sessionId === 'string' && /^session-[A-Za-z0-9_-]{6,120}$/.test(body.sessionId) ? body.sessionId : '';
  if (running) return json(res, 409, { error: 'DSH 正在处理上一个任务，请稍后再试' });

  res.writeHead(200, {
    'Content-Type': 'text/event-stream; charset=utf-8',
    'Cache-Control': 'no-store',
    Connection: 'keep-alive',
    'X-Accel-Buffering': 'no'
  });
  const send = payload => { if (!res.writableEnded) res.write(`data: ${JSON.stringify(payload)}\n\n`); };
  const started = Date.now();
  let output = '', finalText = '', session = sessionId, closed = false, pendingLine = '';
  send({ type: 'status', text: sessionId ? 'DSH 继续上次的会话…' : 'DSH 已接到任务…' });
  if (sessionId) send({ type: 'session', id: sessionId });

  let child;
  try { child = startDsh(sessionId); } catch (error) {
    send({ type: 'error', message: '无法启动 dsh：' + error.message }); res.end(); return;
  }
  running = child;
  const heartbeat = setInterval(() => { if (!res.writableEnded) res.write(': ping\n\n'); }, 15_000);
  const timeout = setTimeout(() => {
    send({ type: 'error', message: `任务超过 ${config.taskTimeoutMinutes} 分钟，已停止` });
    killTree(child);
  }, config.taskTimeoutMinutes * 60_000);

  const noteSession = text => {
    const match = text.match(sessionPattern);
    if (match && match[0] !== session) { session = match[0]; send({ type: 'session', id: session }); }
  };

  child.stdin.on('error', () => {});
  child.stdin.end(message + '\n', 'utf8');

  child.stdout.setEncoding('utf8');
  child.stdout.on('data', chunk => {
    const text = stripAnsi(chunk);
    noteSession(text);
    if (!config.jsonEvents) { output += text; send({ type: 'delta', text }); return; }
    pendingLine += text;
    const lines = pendingLine.split('\n');
    pendingLine = lines.pop();
    for (const line of lines) {
      if (!line.trim()) continue;
      let event;
      try { event = JSON.parse(line); } catch { output += line + '\n'; send({ type: 'delta', text: line + '\n' }); continue; }
      if (typeof event.sessionId === 'string') noteSession(event.sessionId);
      const info = describeEvent(event);
      if (info.delta) { output += info.delta; send({ type: 'delta', text: info.delta }); }
      if (info.final) finalText = info.final;
      if (info.status) send({ type: 'status', text: info.status.slice(0, 120) });
    }
  });

  child.stderr.setEncoding('utf8');
  child.stderr.on('data', chunk => {
    const text = stripAnsi(chunk);
    noteSession(text);
    for (const line of text.split('\n')) {
      const value = line.trim();
      if (value) send({ type: 'status', text: value.slice(0, 160) });
    }
  });

  const finish = code => {
    if (closed) return;
    closed = true;
    clearInterval(heartbeat); clearTimeout(timeout);
    running = null;
    const answer = (finalText || output).trim();
    if (code === 0 || answer) {
      send({ type: 'done', text: answer, sessionId: session || undefined, seconds: Math.round((Date.now() - started) / 1000) });
    } else {
      send({ type: 'error', message: `dsh 退出（代码 ${code}）。请在电脑上运行 “${config.dshCommand} --version” 确认已安装。` });
    }
    res.write('data: [DONE]\n\n');
    res.end();
    console.log(`[${new Date().toLocaleTimeString()}] 任务结束 · 代码 ${code} · ${Math.round((Date.now() - started) / 1000)} 秒`);
  };
  child.on('error', error => {
    send({ type: 'error', message: error.code === 'ENOENT' ? `找不到 “${config.dshCommand}”，请先安装 DeepSeek Harness（npm i -g @deepseek-ai/dsh）` : error.message });
    finish(-1);
  });
  child.on('close', code => finish(code));
  // Phone closed the connection (stop button, app closed): stop the agent too.
  res.on('close', () => { if (!closed) { console.log('手机端已断开，停止任务'); killTree(child); } });
  console.log(`[${new Date().toLocaleTimeString()}] 收到任务（${message.length} 字）${sessionId ? ' · 续接 ' + sessionId : ''}`);
}

function dshVersion() {
  return new Promise(resolve => {
    const [command, ...prefix] = splitCommand(config.dshCommand);
    execFile(command, [...prefix, '--version'], { shell: isWindows, windowsHide: true, timeout: 20_000 }, (error, stdout) => {
      resolve(error ? '' : String(stdout).trim().split('\n')[0]);
    });
  });
}

const server = http.createServer(async (req, res) => {
  const ip = req.socket.remoteAddress || '';
  const url = new URL(req.url, 'http://bridge');
  if (url.pathname === '/' && req.method === 'GET') {
    return json(res, 200, { name: 'feiyu-dsh-bridge', version: VERSION, hint: '用 X-Bridge-Token 访问 /v1/health' });
  }
  if (!url.pathname.startsWith('/v1/')) return json(res, 404, { error: 'not found' });
  if (blocked(ip)) return json(res, 429, { error: '令牌错误次数太多，请 1 分钟后再试' });
  if (!tokenOK(req.headers['x-bridge-token'])) {
    recordFailure(ip);
    return json(res, 401, { error: '连接令牌不对' });
  }
  failures.delete(ip);
  try {
    if (url.pathname === '/v1/health' && req.method === 'GET') {
      const dsh = await dshVersion();
      return json(res, 200, { ok: true, bridge: VERSION, dsh: dsh || null, busy: !!running,
        workdir: config.workdir, computer: os.hostname() });
    }
    if (url.pathname === '/v1/chat' && req.method === 'POST') return handleChat(req, res);
    if (url.pathname === '/v1/stop' && req.method === 'POST') {
      if (running) killTree(running);
      return json(res, 200, { ok: true });
    }
    return json(res, 404, { error: 'not found' });
  } catch (error) {
    if (!res.headersSent) json(res, 500, { error: error.message });
  }
});

server.listen(config.port, config.host, async () => {
  const addresses = lanAddresses();
  const version = await dshVersion();
  console.log('');
  console.log('  肥鱼伴侣 · DSH 桥接已启动  v' + VERSION);
  console.log('  ------------------------------------------');
  console.log('  在 App「设置 → 电脑桥接 · DSH」里填写：');
  for (const address of addresses.length ? addresses : ['127.0.0.1']) console.log(`    电脑地址：http://${address}:${config.port}`);
  console.log(`    连接令牌：${config.token}`);
  console.log('  ------------------------------------------');
  console.log(`  DSH：${version || '没找到 dsh，请先 npm i -g @deepseek-ai/dsh'}`);
  console.log(`  工作目录：${config.workdir}`);
  console.log('  权限很大：知道令牌的人可以让 DSH 在这台电脑上执行任务。只在可信 Wi-Fi 使用，不用时关掉此窗口。');
  console.log('');
});

server.on('error', error => {
  console.error(error.code === 'EADDRINUSE' ? `端口 ${config.port} 已被占用，改 config.json 里的 port 再试。` : error.message);
  process.exit(1);
});
