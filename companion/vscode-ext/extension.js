const vscode = require('vscode');
const { execFile } = require('node:child_process');
const { homedir } = require('node:os');
const path = require('node:path');

function appendSelection() {
  const win = vscode.window;
  const editor = win.activeTextEditor;
  const text = editor && !editor.selection.isEmpty && editor.document.getText(editor.selection);
  if (!text || !text.trim()) {
    return win.showWarningMessage('请先在编辑器中选中要摘录的文字。');
  }

  const script = path.join(homedir(), '.codex', 'skills', 'session-note', 'scripts', 'session_note.py');
  const windows = process.platform === 'win32';
  const args = ['-I', '-X', 'utf8', script, 'append', '--source', 'hotkey', '--stdin', '--json'];
  if (windows) args.unshift('-3');
  let inputFailed = false;
  const child = execFile(windows ? 'py' : 'python3', args, { cwd: homedir(), windowsHide: true },
    (err, stdout) => {
      let result;
      try {
        result = JSON.parse(stdout);
      } catch {
        win.showErrorMessage('无法确认写入结果，请核对笔记、本地 Python 3.9+ 和 ~/.codex/skills/session-note。');
        return;
      }
      if (err || inputFailed || !['appended', 'duplicate_skipped'].includes(result.status)) {
        win.showErrorMessage(result.message || '无法确认写入结果，请核对笔记。');
        return;
      }
      const message = result.status === 'duplicate_skipped'
        ? '已跳过重复摘录。' : '已记入 ' + path.basename(result.target_file);
      if (result.warning) win.showWarningMessage(message + ' ' + result.warning);
      else win.showInformationMessage(message);
    });
  child.stdin.on('error', () => { inputFailed = true; });
  child.stdin.end(text, 'utf8');
}

exports.activate = function (context) {
  const button = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right);
  button.command = 'session-note.append';
  button.text = '$(note) 摘录';
  button.tooltip = '将编辑器选中文字记入当前会话笔记';
  context.subscriptions.push(button, vscode.commands.registerCommand(button.command, appendSelection));
  button.show();
};
