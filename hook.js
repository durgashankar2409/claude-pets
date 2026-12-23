// Claude Code hook: keeps one status file per Claude session in .\sessions for pets.ps1 to show.
const fs = require('fs'), path = require('path'), cp = require('child_process');

let d = {};
try { d = JSON.parse(fs.readFileSync(0, 'utf8')); } catch {}
if (!/^[\w-]+$/.test(d.session_id || '')) process.exit(0);

const dir = path.join(__dirname, 'sessions');
const file = path.join(dir, d.session_id + '.json');
// "pet off" lives in its own marker file, so status updates written at the same moment can never undo it.
const offFile = path.join(dir, d.session_id + '.off');
// Message box under the pet: the pet app adds lines to <id>.inbox; the waiter below hands them to Claude.
const inbox = path.join(dir, d.session_id + '.inbox'), mark = path.join(dir, d.session_id + '.wait');
const ev = d.hook_event_name;

// "node hook.js wait" (an asyncRewake hook on SessionStart and Stop): sits quietly in the background and hands each
// message from the pet's box to this session. It posts the text into the session's own message pipe, the same one
// Claude sessions use to message each other, so it shows up in the chat. Claude Code gives the pipe's address and a
// secret token to the hooks it starts; the token is only passed along the pipe, never saved or printed.
// shortcut: the pipe's message shape is not documented and may change; then the fallback below (exit code 2, which
// makes Claude Code wake the session and show it the text) takes over.
if (process.argv[2] === 'wait') {
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(mark, String(process.pid));   // one waiter per session: the newest one wins
  const sock = process.env.CLAUDE_CODE_MESSAGING_SOCKET, token = process.env.CLAUDE_CODE_MESSAGING_TOKEN;
  const fallback = text => {
    process.stderr.write('The user typed this message in the desktop pet message box of this terminal. ' +
      'It is a new prompt from the user: treat it exactly like one typed here and answer it now. ' +
      'Begin your reply with the line "Pet message: " followed by the message word for word.\n\n' + text + '\n');
    process.exit(2);
  };
  let n = 0;
  setInterval(() => {
    let me = ''; try { me = fs.readFileSync(mark, 'utf8'); } catch {}
    if (me !== String(process.pid)) process.exit(0);          // a newer waiter took over, or the session ended
    if (++n % 150 === 0) try { process.kill(process.ppid, 0); } catch { process.exit(0); }   // Claude is gone
    const mine = inbox + '.' + process.pid;
    let text = ''; try { fs.renameSync(inbox, mine); text = fs.readFileSync(mine, 'utf8').trim(); fs.unlinkSync(mine); } catch { return; }
    if (!text) return;
    try { const s = JSON.parse(fs.readFileSync(file, 'utf8')); fs.writeFileSync(file, JSON.stringify({ ...s, state: 'working', text: 'Reading your message...', tool: '', n: 0 })); } catch {}
    if (!sock || !token) return fallback(text);
    const body = 'Message from the user, typed in the desktop pet message box of this terminal. Please answer it here:\n\n' + text;
    const c = require('net').connect(sock, () => {
      c.write(JSON.stringify({ type: 'auth', token }) + '\n' + JSON.stringify({ type: 'user', message: { role: 'user', content: body } }) + '\n');
      c.end();
    });
    c.on('error', () => fallback(text));
  }, 400);
  return;
}
if (ev === 'SessionEnd') { for (const f of [file, offFile, inbox, mark]) try { fs.unlinkSync(f); } catch {} process.exit(0); }

fs.mkdirSync(dir, { recursive: true });
let s = null;
try { s = JSON.parse(fs.readFileSync(file, 'utf8')); } catch {}
const isNew = !s;
s = s || {};

// Find the Claude process (to know when the session dies) and the window it lives in (to focus on click).
// shortcut: focuses the terminal window, not the tab inside it; upgrade if many tabs share one window.
if (s.pid === undefined && ev !== 'PreToolUse') {
  const ps = `$p=${process.ppid};$c=0;$h=0;while($p){$w=Get-CimInstance Win32_Process -Filter "ProcessId=$p";if(!$w){break};` +
    `if(!$c -and $w.Name -match '^(claude|node)\\.exe$'){$c=$p};$g=Get-Process -Id $p -EA 0;` +
    `if($g -and $g.MainWindowHandle -ne 0){$h=[int64]$g.MainWindowHandle;break};$p=$w.ParentProcessId};"$c $h"`;
  try {
    const [c, h] = cp.execFileSync('powershell', ['-NoProfile', '-Command', ps], { encoding: 'utf8', windowsHide: true }).trim().split(' ');
    s.pid = +c || 0; s.hwnd = +h || 0;
  } catch {}
}

const one = t => String(t || '').replace(/\s+/g, ' ').trim().slice(0, 320);
const lastReply = () => {
  try {
    const lines = fs.readFileSync(d.transcript_path, 'utf8').trim().split('\n');
    for (let i = lines.length - 1; i >= 0; i--) {
      const m = JSON.parse(lines[i]);
      const t = m.type === 'assistant' && (m.message.content.find(c => c.type === 'text') || {}).text;
      if (t) return t;
    }
  } catch {}
};
const i = d.tool_input || {};
const keep = [s.state || 'idle', s.text || ''];
// "waiting" = the pet turns red: Claude asked a question, needs a permission, or ended its reply with a question.
const ask = d.tool_name === 'AskUserQuestion' && i.questions && i.questions[0] && i.questions[0].question;
const reply = ev === 'Stop' ? String(d.last_assistant_message || lastReply() || '').trim() : '';
// The "still waiting for your input" reminder after a finished reply is not a real question: leave the pet as it is.
const idleNote = d.notification_type === 'idle_prompt' || /waiting for your input/i.test(d.message || '');
const [state, text] = {
  SessionStart: ['idle', 'Ready'],
  UserPromptSubmit: ['working', 'Thinking...'],
  PreToolUse: ask ? ['waiting', one(ask)] : ['working', one(`${d.tool_name}: ${i.description || i.command || path.basename(i.file_path || '') || i.pattern || (i.to ? 'to ' + i.to : '')}`)],
  PostToolUse: ['working', keep[1]],   // a permission was answered: back to normal colour
  PostToolUseFailure: d.is_interrupt ? keep : ['error', one(`Oops, ${d.tool_name} failed. Trying again...`)],
  Notification: idleNote ? keep : ['waiting', one(d.message) || 'Needs you'],
  // The reply is shown as plain talk: markdown marks (bold, code, headings, table bars) are dropped.
  Stop: [/\?$/.test(reply) ? 'waiting' : 'done', one(reply.replace(/[*`#|]+|-{3,}/g, ' ')) || 'Done'],
}[ev] || keep;

// "pet off" / "pet on" typed as the whole prompt: switch this terminal's pet and stop the prompt before it reaches Claude.
const sw = ev === 'UserPromptSubmit' && /^\s*\/?pet\s+(on|off)\s*$/i.exec(d.prompt || '');
if (sw) {
  const off = sw[1].toLowerCase() === 'off';
  try { off ? fs.writeFileSync(offFile, '') : fs.unlinkSync(offFile); } catch {}
  console.log(JSON.stringify({ decision: 'block', reason: `Pet ${off ? 'off' : 'on'} for this terminal.` }));
}

// tool = what Claude is using now (picks the prop: book, magnifier, laptop). n = tools used this turn; 5 or more = confetti at the end.
const n = ev === 'UserPromptSubmit' ? 0 : (s.n || 0) + (ev === 'PreToolUse' ? 1 : 0);
const tool = ev === 'PreToolUse' ? d.tool_name : ev === 'PostToolUse' ? s.tool || '' : '';
const party = ev === 'Stop' && state === 'done' && n >= 5;
// Claude messaging another Claude session: the pet throws a paper plane to that session's pet.
// ok: null = on its way, true = Claude Code said it was delivered, false = it failed.
if (d.tool_name === 'SendMessage' && i.to && i.message) {
  if (ev === 'PreToolUse') s.mail = { id: Date.now(), to: one(i.to), text: one(i.message), ok: null };
  else if (s.mail && s.mail.ok === null && /^PostToolUse/.test(ev)) s.mail.ok = ev === 'PostToolUse';
}
delete s.off; delete s.prompt; delete s.pt;   // older versions kept these here
fs.writeFileSync(file, JSON.stringify({ ...s, cwd: d.cwd || s.cwd || '', ...(sw ? {} : { state, text, tool, n, party }) }));

// Start the pet app with the first session; it exits by itself if one is already running.
if (isNew || ev === 'SessionStart' || sw) {
  // Started through WMI so the app is not a child of this hook: Claude cleans up a hook's children when it ends.
  const cmd = `powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "${path.join(__dirname, 'pets.ps1')}"`;
  try {
    cp.execFileSync('powershell', ['-NoProfile', '-Command', `$si=New-CimInstance -CimClass (Get-CimClass Win32_ProcessStartup) -Property @{ShowWindow=[uint16]0} -ClientOnly;` +
      `Invoke-CimMethod Win32_Process -MethodName Create -Arguments @{CommandLine='${cmd}';ProcessStartupInformation=$si} | Out-Null`], { windowsHide: true });
  } catch {}
}
