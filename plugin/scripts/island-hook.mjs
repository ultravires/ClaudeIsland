#!/usr/bin/env node
// Claude Island —— Claude Code 插件侧事件转发器。
//
// Claude Code 在各类生命周期事件发生时通过 stdin 把 JSON 负载传入本脚本。
// 本脚本不保存任何会话状态：它只把原始事件通过 Unix domain socket 发给
// ClaudeIsland.app，由 App 在内存中折叠状态并展示。App 未运行时按配置自动拉起并短暂重试。
// 任何异常都吞掉并 exit 0，绝不影响会话。
//
// 运行时文件（$CLAUDE_ISLAND_DIR 或 ~/.claude/island）：
//   island.sock    App 监听的 Unix domain socket（状态通道）
//   app.pid        灵动岛 App 写入的进程号
//   config.json    可选配置（autoLaunch 等）

import fs from 'node:fs';
import os from 'node:os';
import net from 'node:net';
import path from 'node:path';
import { spawn, execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const LAUNCH_RETRY_MS = 20_000;
const CONNECT_RETRY_TOTAL_MS = 2500;
const CONNECT_RETRY_INTERVAL_MS = 60;

// ---------- 文件与环境 ----------

export function resolveIslandDir(env = process.env) {
  if (env.CLAUDE_ISLAND_DIR) return env.CLAUDE_ISLAND_DIR;
  const home = env.HOME || os.homedir();
  return path.join(home, '.claude', 'island');
}

export function socketPath(dir) {
  return path.join(dir, 'island.sock');
}

function readJSON(file) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return null; }
}

function isAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try { process.kill(pid, 0); return true; } catch (err) { return !!(err && err.code === 'EPERM'); }
}

function ensureDirs(dir) {
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
}

/** 会话开始时确保灵动岛 App 在运行（可在 config.json 中关闭 autoLaunch）。 */
export function ensureAppRunning(dir, env = process.env, now = Date.now()) {
  const cfg = readJSON(path.join(dir, 'config.json')) || {};
  if (cfg.autoLaunch === false) return false;

  const pidFile = path.join(dir, 'app.pid');
  try {
    if (isAlive(Number.parseInt(fs.readFileSync(pidFile, 'utf8'), 10))) return true;
  } catch {
    // no pid file
  }

  const stampFile = path.join(dir, '.launch-attempt');
  try {
    const last = Number.parseInt(fs.readFileSync(stampFile, 'utf8'), 10);
    if (Number.isFinite(last) && now - last < LAUNCH_RETRY_MS) return false;
  } catch {
    // no stamp
  }

  const home = env.HOME || os.homedir();
  const candidates = [
    env.CLAUDE_ISLAND_APP,
    path.join(home, 'Applications', 'ClaudeIsland.app', 'Contents', 'MacOS', 'ClaudeIsland'),
    '/Applications/ClaudeIsland.app/Contents/MacOS/ClaudeIsland',
  ].filter(Boolean);

  const binary = candidates.find((p) => {
    try {
      fs.accessSync(p, fs.constants.X_OK);
      return true;
    } catch {
      return false;
    }
  });
  if (!binary) return false;

  try {
    ensureDirs(dir);
    fs.writeFileSync(stampFile, String(now));
    const child = spawn(binary, ['--auto'], {
      detached: true,
      stdio: 'ignore',
      env: { ...env, CLAUDE_ISLAND_DIR: dir },
    });
    child.unref();
    return true;
  } catch {
    return false;
  }
}

// ---------- socket 通信 ----------

/** 向 App 发送一条 JSON 请求并等待一行 JSON 响应；失败/超时返回 null。 */
export function requestApp(sockFile, payload, timeoutMs = 800) {
  return new Promise((resolve) => {
    let settled = false;
    let buf = '';
    let timer = null;
    const sock = net.createConnection(sockFile);
    const finish = (value) => {
      if (settled) return;
      settled = true;
      if (timer) clearTimeout(timer);
      sock.destroy();
      resolve(value);
    };
    timer = setTimeout(() => finish(null), timeoutMs);
    sock.setEncoding('utf8');
    sock.on('connect', () => {
      try {
        sock.write(JSON.stringify(payload) + '\n');
      } catch {
        finish(null);
      }
    });
    sock.on('data', (chunk) => {
      buf += chunk;
      const nl = buf.indexOf('\n');
      if (nl >= 0) {
        try {
          finish(JSON.parse(buf.slice(0, nl)));
        } catch {
          finish(null);
        }
      }
    });
    sock.on('end', () => {
      if (settled) return;
      const text = buf.trim();
      if (!text) return finish(null);
      try {
        finish(JSON.parse(text));
      } catch {
        finish(null);
      }
    });
    sock.on('error', () => finish(null));
  });
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * 从 hook 进程沿父进程链向上找到 Claude Code 本体进程号。
 * App 用它判断会话是否还活着（异常退出时没触发 SessionEnd 时用来隐藏残留状态）。
 */
export function resolveClaudePid() {
  try {
    const out = execFileSync('/bin/ps', ['-ax', '-o', 'pid=,ppid=,comm='], {
      encoding: 'utf8',
      timeout: 1500,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const table = new Map();
    for (const line of out.split('\n')) {
      const m = line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/);
      if (m) table.set(Number(m[1]), { ppid: Number(m[2]), comm: m[3] });
    }
    let pid = process.ppid;
    for (let i = 0; i < 10 && pid > 1; i++) {
      const row = table.get(pid);
      if (!row) break;
      if (row.comm.toLowerCase().includes('claude')) return pid;
      pid = row.ppid;
    }
  } catch {
    // ignore
  }
  return null;
}

function debugLog(dir, event) {
  try {
    ensureDirs(dir);
    fs.appendFileSync(
      path.join(dir, 'hook-debug.log'),
      JSON.stringify({ ts: Date.now(), event: event?.hook_event_name, payload: event }) + '\n',
      { mode: 0o600 }
    );
  } catch {
    // ignore
  }
}

// ---------- 入口 ----------

async function main() {
  const dir = resolveIslandDir();
  let raw = '';
  try {
    raw = await new Promise((resolve) => {
      let buf = '';
      process.stdin.setEncoding('utf8');
      process.stdin.on('data', (c) => {
        buf += c;
        if (buf.length > 2_000_000) buf = buf.slice(0, 2_000_000);
      });
      process.stdin.on('end', () => resolve(buf));
      process.stdin.on('error', () => resolve(buf));
      // 某些调用方不关闭 stdin，超时后直接使用已读内容。
      setTimeout(() => resolve(buf), 1500).unref();
    });
  } catch {
    return;
  }

  let event;
  try {
    event = JSON.parse(raw);
  } catch {
    return;
  }
  if (!event || typeof event !== 'object') return;
  if (!event.session_id) return;

  const now = Date.now();
  if (process.env.CLAUDE_ISLAND_DEBUG === '1') debugLog(dir, event);

  try {
    const hook = String(event.hook_event_name || '');
    const sockFile = socketPath(dir);
    const payload = { type: 'event', event, now };
    if (hook === 'SessionStart' || hook === 'UserPromptSubmit') {
      const pid = resolveClaudePid();
      if (pid) payload.claudePid = pid;
    }

    let reply = await requestApp(sockFile, payload, 700);
    if (reply) return;

    const launched = ensureAppRunning(dir, process.env, now);
    if (!launched) {
      // 可能另一个进程刚好在拉起 App，再试一次；autoLaunch=false 或刚尝试过启动时尽快放弃。
      await requestApp(sockFile, payload, 200);
      return;
    }
    const deadline = Date.now() + CONNECT_RETRY_TOTAL_MS;
    while (!reply && Date.now() < deadline) {
      await sleep(CONNECT_RETRY_INTERVAL_MS);
      reply = await requestApp(sockFile, payload, 600);
    }
  } catch {
    // 状态展示失败不应影响 Claude Code 会话。
  }
}

const isMain = (() => {
  try {
    return process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
  } catch {
    return false;
  }
})();

if (isMain) {
  main().finally(() => process.exit(0));
}
