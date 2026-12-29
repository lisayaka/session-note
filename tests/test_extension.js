// 模拟编辑器接口，两个入口均调用临时主目录中的真实 Python CLI。
const assert = require('node:assert/strict');
const { execFileSync, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

test('编辑器与 PopClip 只摘录选中原文，并遵守停止状态', { timeout: 15000 }, async t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'session-note-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const env = { ...process.env, HOME: home, USERPROFILE: home };
  const script = path.join(home, '.codex/skills/session-note/scripts/session_note.py');
  fs.mkdirSync(path.dirname(script), { recursive: true });
  fs.copyFileSync(path.join(__dirname, '../scripts/session_note.py'), script);
  const win32 = process.platform === 'win32';
  function cli(...args) {
    const cmd = ['-X', 'utf8', script, ...args, '--json'];
    if (win32) cmd.unshift('-3');
    return JSON.parse(execFileSync(win32 ? 'py' : 'python3', cmd, { env }));
  }

  const button = { show() {} };
  const ui = { createStatusBarItem: () => button };
  let run;
  const vscode = {
    window: ui, StatusBarAlignment: { Right: 1 },
    commands: { registerCommand(id, action) { assert.equal(id, button.command); run = action; } },
  };
  const extension = {};
  const source = fs.readFileSync(path.join(__dirname, '../companion/vscode-ext/extension.js'), 'utf8');
  vm.runInNewContext(source, {
    exports: extension, process,
    require(name) {
      if (name === 'vscode') return vscode;
      if (name === 'node:os') return { homedir: () => home };
      if (name === 'node:child_process') return {
        execFile: (cmd, args, options, done) => require(name).execFile(cmd, args, { ...options, env }, done),
      };
      return require(name);
    },
  });
  extension.activate({ subscriptions: [] });
  function select(text) {
    ui.activeTextEditor = { selection: { isEmpty: !text }, document: { getText: () => text } };
    return new Promise(resolve => {
      for (const kind of ['Information', 'Warning', 'Error']) {
        ui['show' + kind + 'Message'] = message => resolve([kind, message]);
      }
      run();
    });
  }

  assert.equal((await select(''))[0], 'Warning');
  assert.equal((await select('未绑定'))[0], 'Error');
  const note = cli('init', '--topic', '练习').target_file;
  const body = '  第一行\n$(test)\n\t`原文`  ';
  assert.equal((await select(body))[0], 'Information');
  assert.match((await select(body))[1], /重复/);
  const saved = fs.readFileSync(note, 'utf8');
  assert.ok(saved.includes(body));
  assert.match(saved, /source=hotkey/);
  fs.appendFileSync(note, '\n手工修改\n');
  assert.equal((await select('新的内容'))[0], 'Warning');

  const popclip = () => spawnSync('/bin/zsh', ['-f', path.join(__dirname, '../extras/popclip/SessionNote.popcliptxt')],
    { env, input: body, encoding: 'utf8' });
  if (process.platform === 'darwin') {
    assert.equal(popclip().status, 0);
    assert.match(fs.readFileSync(note, 'utf8'), /source=popclip/);
  }
  cli('stop');
  const stopped = fs.readFileSync(note, 'utf8');
  assert.equal((await select('停止后'))[0], 'Error');
  if (process.platform === 'darwin') assert.notEqual(popclip().status, 0);
  assert.equal(fs.readFileSync(note, 'utf8'), stopped);
});
