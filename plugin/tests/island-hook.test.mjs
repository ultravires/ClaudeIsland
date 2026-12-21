import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { resolveIslandDir, socketPath } from '../scripts/island-hook.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const HOOK = path.join(HERE, '..', 'scripts', 'island-hook.mjs');
const CTL = path.join(HERE, '..', 'scripts', 'island-ctl.mjs');

const base = {
  session_id: 'sess-1',
  cwd: '/Users/me/proj/demo-project',
  transcript_path: '/tmp/t.jsonl',
  permission_mode: 'default',
};
const ev = (hook_event_name, extra = {}) => ({ ...base, hook_event_name, ...extra });

function makeDir() {
  // 用 /tmp 下的短路径，避免 Unix socket 路径超过 104 字节上限。
  return fs.mkdtempSync('/tmp/island-hook-test-');
}

function startFakeApp(dir, responder = () => ({ ok: true })) {
  const messages = [];
  const server = net.createServer((socket) => {
    let buf = '';
    socket.setEncoding('utf8');
    socket.on('data', (chunk) => {
      buf += chunk;
      let nl;
      while ((nl = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, nl);
        buf = buf.slice(nl + 1);
        if (!line.trim()) continue;
        const msg = JSON.parse(line);
        messages.push(msg);
        socket.write(JSON.stringify(responder(msg)) + '\n');
      }
    });
  });
  const ready = new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(socketPath(dir), resolve);
  });
  return { messages, ready, close: () => new Promise((resolve) => server.close(resolve)) };
}

// 用异步子进程：同一进程内的假 App server 需要在钩子运行期间继续处理事件循环。
function runNode(script, args, env, input = '') {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [script, ...args], { env, stdio: ['pipe', 'pipe', 'pipe'] });
    let stdout = '';
    let stderr = '';
    const timer = setTimeout(() => child.kill('SIGKILL'), 8000);
    child.stdout.on('data', (d) => { stdout += d; });
    child.stderr.on('data', (d) => { stderr += d; });
    child.on('error', (err) => { clearTimeout(timer); reject(err); });
    child.on('close', (code) => {
      clearTimeout(timer);
      if (code === 0) resolve({ stdout, stderr });
      else reject(new Error(`exit ${code}: ${stderr}`));
    });
    child.stdin.end(input);
  });
}

function runHook(dir, payload) {
  const env = { ...process.env, CLAUDE_ISLAND_DIR: dir };
  const input = typeof payload === 'string' ? payload : JSON.stringify(payload);
  return runNode(HOOK, [], env, input);
}

function runCtl(dir, args) {
  const env = { ...process.env, CLAUDE_ISLAND_DIR: dir };
  return runNode(CTL, args, env).then((r) => r.stdout);
}

test('hook 通过 Unix socket 转发原始事件，不写任何会话 JSON 文件', async () => {
  const dir = makeDir();
  fs.writeFileSync(path.join(dir, 'config.json'), JSON.stringify({ autoLaunch: false }));
  const fake = startFakeApp(dir);
  await fake.ready;

  await runHook(dir, ev('SessionStart', { source: 'startup', model: 'claude-sonnet-5-5' }));
  await runHook(dir, ev('UserPromptSubmit', { prompt: '测试任务' }));
  await runHook(dir, ev('PreToolUse', { tool_name: 'Bash', tool_input: { command: 'echo hi', description: '回显' } }));

  assert.equal(fake.messages.length, 3);
  assert.ok(fake.messages.every((m) => m.type === 'event' && typeof m.now === 'number'));
  assert.equal(fake.messages[0].event.hook_event_name, 'SessionStart');
  assert.equal(fake.messages[0].event.model, 'claude-sonnet-5-5');
  assert.equal(fake.messages[1].event.prompt, '测试任务');
  assert.equal(fake.messages[2].event.tool_name, 'Bash');
  assert.equal(fake.messages[2].event.tool_input.description, '回显');
  assert.equal(fake.messages[2].event.session_id, 'sess-1');

  // 状态只存在于 App 内存：状态目录里不应产生 sessions 目录或会话 JSON 文件。
  assert.equal(fs.existsSync(path.join(dir, 'sessions')), false);
  assert.deepEqual(fs.readdirSync(dir).sort(), ['config.json', 'island.sock']);

  await fake.close();
  fs.rmSync(dir, { recursive: true, force: true });
});

test('非法 JSON 输入静默成功退出且不发请求', async () => {
  const dir = makeDir();
  fs.writeFileSync(path.join(dir, 'config.json'), JSON.stringify({ autoLaunch: false }));
  const fake = startFakeApp(dir);
  await fake.ready;

  await runHook(dir, 'not json');
  await runHook(dir, JSON.stringify({ hook_event_name: 'Stop' })); // 缺少 session_id
  assert.equal(fake.messages.length, 0);

  await fake.close();
  fs.rmSync(dir, { recursive: true, force: true });
});

test('App 未运行且 autoLaunch=false 时 hook 快速静默退出', async () => {
  const dir = makeDir();
  fs.writeFileSync(path.join(dir, 'config.json'), JSON.stringify({ autoLaunch: false }));
  const started = Date.now();
  await runHook(dir, ev('UserPromptSubmit', { prompt: 'x' }));
  assert.ok(Date.now() - started < 2000);
  assert.equal(fs.existsSync(path.join(dir, 'sessions')), false);
  fs.rmSync(dir, { recursive: true, force: true });
});

test('CLI status / clear / doctor 通过 socket 查询 App 内存状态', async () => {
  const dir = makeDir();
  fs.writeFileSync(path.join(dir, 'config.json'), JSON.stringify({ autoLaunch: false }));
  fs.writeFileSync(path.join(dir, 'app.pid'), String(process.pid));
  const fake = startFakeApp(dir, (msg) => {
    if (msg.type === 'status') {
      return {
        ok: true,
        pid: process.pid,
        sessions: [
          {
            sessionId: 'sess-1',
            status: 'working',
            activity: '运行命令 · 回显',
            project: 'demo-project',
            model: 'claude-sonnet-5-5',
            prompt: '测试任务',
            turnStartedAt: Date.now() - 5000,
            updatedAt: Date.now(),
          },
          { sessionId: 'sess-2', status: 'ended', updatedAt: Date.now() },
        ],
      };
    }
    if (msg.type === 'clear') return { ok: true, cleared: 2 };
    if (msg.type === 'ping') return { ok: true, pid: process.pid };
    return { ok: true };
  });
  await fake.ready;

  const status = await runCtl(dir, ['status']);
  assert.match(status, /灵动岛 App：运行中/);
  assert.match(status, /working\s+demo-project/);
  assert.match(status, /运行命令 · 回显/);
  assert.match(status, /任务：测试任务/);
  assert.doesNotMatch(status, /sess-2/);

  const cleared = await runCtl(dir, ['clear']);
  assert.match(cleared, /已清除 2 个会话状态/);
  const clearMsg = fake.messages.find((m) => m.type === 'clear');
  assert.equal(clearMsg.mode, 'all');

  const doctor = await runCtl(dir, ['doctor']);
  assert.match(doctor, /状态通道\s+OK/);

  await fake.close();
  fs.rmSync(dir, { recursive: true, force: true });
});

test('resolveIslandDir 优先环境变量，其次 ~/.claude/island', () => {
  assert.equal(resolveIslandDir({ CLAUDE_ISLAND_DIR: '/x/y', HOME: '/h' }), '/x/y');
  assert.equal(resolveIslandDir({ HOME: '/h' }), '/h/.claude/island');
});
