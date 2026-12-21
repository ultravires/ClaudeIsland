#!/usr/bin/env node
// Claude Island 控制脚本：status | open | quit | clear | doctor
// 会话状态只保存在 ClaudeIsland.app 内存中，控制脚本通过 Unix socket 查询/操作。
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { ensureAppRunning, requestApp, resolveIslandDir, socketPath } from './island-hook.mjs';

const dir = resolveIslandDir();
const home = process.env.HOME || os.homedir();
const appBinary = process.env.CLAUDE_ISLAND_APP ||
  path.join(home, 'Applications', 'ClaudeIsland.app', 'Contents', 'MacOS', 'ClaudeIsland');

function readJSON(file) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return null; }
}

function pidAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try { process.kill(pid, 0); return true; } catch (e) { return e && e.code === 'EPERM'; }
}

function runningPid() {
  let pid = Number.parseInt((() => {
    try { return fs.readFileSync(path.join(dir, 'app.pid'), 'utf8'); } catch { return ''; }
  })(), 10);
  return pidAlive(pid) ? pid : 0;
}

function query(payload, timeoutMs = 1500) {
  return requestApp(socketPath(dir), payload, timeoutMs);
}

function fmtDuration(ms) {
  const s = Math.max(0, Math.round(ms / 1000));
  if (s < 60) return `${s}s`;
  if (s < 3600) return `${Math.floor(s / 60)}m${String(s % 60).padStart(2, '0')}s`;
  return `${Math.floor(s / 3600)}h${String(Math.floor((s % 3600) / 60)).padStart(2, '0')}m`;
}

const STATUS_GLYPH = { working: '●', waiting: '◆', done: '✔', idle: '○', ended: '×' };

async function cmdStatus() {
  const pid = runningPid();
  const running = pid > 0;
  console.log(`Claude Island · 状态目录 ${dir.replace(home, '~')}`);
  console.log(`灵动岛 App：${running ? `运行中 (pid ${pid})` : '未运行'}`);
  if (!running) {
    console.log('当前没有活跃会话。');
    return;
  }
  const res = await query({ type: 'status' }, 1200);
  if (!res || !res.ok) {
    console.log('无法连接灵动岛 App 的状态通道（island.sock）。');
    return;
  }
  const sessions = (Array.isArray(res.sessions) ? res.sessions : [])
    .filter((s) => s && s.sessionId && s.status !== 'ended')
    .sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0));
  if (!sessions.length) {
    console.log('当前没有活跃会话。');
    return;
  }
  const now = Date.now();
  console.log(`会话（${sessions.length}）：`);
  for (const s of sessions) {
    const glyph = STATUS_GLYPH[s.status] || '·';
    const start = s.status === 'done' ? (s.finishedAt || s.since) : (s.turnStartedAt || s.since);
    const dur = s.status === 'done' ? '' : fmtDuration(now - (start || now));
    const model = s.model ? `  [${s.model}]` : '';
    console.log(`  ${glyph} ${String(s.status).padEnd(8)} ${(s.project || '?').padEnd(18)} ${dur.padEnd(7)} ${s.activity || ''}${model}`);
    if (s.prompt && s.status === 'working') console.log(`      ↳ 任务：${s.prompt}`);
  }
}

function cmdOpen() {
  const pid = runningPid();
  if (pid > 0) { console.log(`Claude Island 已在运行 (pid ${pid})`); return; }
  if (!fs.existsSync(appBinary)) {
    console.error(`未找到 App：${appBinary}\n请先在项目目录运行 scripts/install.sh`);
    process.exit(1);
  }
  try { fs.unlinkSync(path.join(dir, '.launch-attempt')); } catch {}
  const ok = ensureAppRunning(dir, process.env, Date.now());
  console.log(ok ? 'Claude Island 已启动' : '启动失败：请检查 config.json 中的 autoLaunch 是否为 false');
}

function cmdQuit() {
  const pidFile = path.join(dir, 'app.pid');
  let pid = Number.parseInt((() => { try { return fs.readFileSync(pidFile, 'utf8'); } catch { return ''; } })(), 10);
  if (!pidAlive(pid)) {
    console.log('Claude Island 未在运行');
    try { fs.unlinkSync(pidFile); } catch {}
    try { fs.unlinkSync(socketPath(dir)); } catch {}
    return;
  }
  try { process.kill(pid, 'SIGTERM'); } catch {}
  // 等待进程退出后清理 pid / socket 文件（SIGTERM 不一定会走 NSApplication 的退出回调）
  const deadline = Date.now() + 1500;
  while (pidAlive(pid) && Date.now() < deadline) {
    try { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50); } catch { break; }
  }
  try { fs.unlinkSync(pidFile); } catch {}
  try { fs.unlinkSync(socketPath(dir)); } catch {}
  console.log(`已退出 Claude Island (pid ${pid})`);
}

async function cmdClear() {
  if (runningPid() <= 0) {
    console.log('灵动岛 App 未运行（会话状态只保存在 App 内存中，无需清理）');
    return;
  }
  const res = await query({ type: 'clear', mode: 'all' }, 1500);
  if (res && res.ok) {
    console.log(`已清除 ${res.cleared} 个会话状态`);
  } else {
    console.log('清除失败：无法连接灵动岛 App 的状态通道');
  }
}

async function cmdDoctor() {
  const running = runningPid();
  let channel = '不可用（App 未运行）';
  if (running) {
    const pong = await query({ type: 'ping' }, 1000);
    channel = pong && pong.ok ? `OK  运行中 (pid ${pong.pid || running})` : '异常（无法连接 socket）';
  }
  const checks = [
    ['状态目录', fs.existsSync(dir) ? `OK  ${dir}` : `缺失 ${dir}`],
    ['App 二进制', fs.existsSync(appBinary) ? `OK  ${appBinary}` : `未找到 ${appBinary}`],
    ['autoLaunch', String((readJSON(path.join(dir, 'config.json')) || {}).autoLaunch ?? true)],
    ['node', process.version],
    ['状态通道', channel],
  ];
  for (const [k, v] of checks) console.log(`${k.padEnd(12)} ${v}`);
}

const actions = { status: cmdStatus, open: cmdOpen, quit: cmdQuit, clear: cmdClear, doctor: cmdDoctor };
const cmd = (process.argv[2] || 'status').toLowerCase();
if (!actions[cmd]) {
  console.log('用法：claude-island [status|open|quit|clear|doctor]');
  process.exit(cmd === 'help' || cmd === '--help' ? 0 : 1);
}
Promise.resolve(actions[cmd]()).catch((err) => {
  console.error(`执行失败：${err && err.message ? err.message : err}`);
  process.exit(1);
});
