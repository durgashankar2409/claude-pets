// Claude Pets installer (Windows). Run from this folder:
//   node install.js          switch the pets on for every Claude Code terminal
//   node install.js remove   switch them off again
// It only adds (or removes) its own lines in ~/.claude/settings.json and keeps a backup beside it.
const fs = require('fs'), path = require('path'), os = require('os');

if (process.platform !== 'win32') { console.error('Claude Pets works on Windows only.'); process.exit(1); }
const remove = process.argv[2] === 'remove';
const hook = path.join(__dirname, 'hook.js').replace(/\\/g, '/');
const file = path.join(os.homedir(), '.claude', 'settings.json');

let cfg = {};
if (fs.existsSync(file)) {
  const raw = fs.readFileSync(file, 'utf8');
  try { cfg = JSON.parse(raw); } catch { console.error(`${file} is not valid JSON. Nothing was changed.`); process.exit(1); }
  fs.writeFileSync(file + '.pets-backup', raw);
}

const ours = g => (g.hooks || []).some(h => (h.command || '').includes(hook));
cfg.hooks = cfg.hooks || {};
// The two that are not async must finish before Claude goes on: "pet on/off" stops the prompt, SessionEnd removes the pet.
const events = { SessionStart: true, UserPromptSubmit: false, PreToolUse: true, PostToolUse: true, PostToolUseFailure: true, Notification: true, Stop: true, SessionEnd: false };
for (const [ev, async] of Object.entries(events)) {
  const list = (cfg.hooks[ev] || []).filter(g => !ours(g));   // drop our old entry first, so running twice never doubles it
  if (!remove) list.push({ hooks: [{ type: 'command', command: `node "${hook}"`, ...(async ? { async: true } : {}) }] });
  if (list.length) cfg.hooks[ev] = list; else delete cfg.hooks[ev];
}
// The waiter behind each pet's message box: started when a session opens and each time Claude finishes a reply.
if (!remove) for (const ev of ['SessionStart', 'Stop'])
  cfg.hooks[ev].push({ hooks: [{ type: 'command', command: `node "${hook}" wait`, asyncRewake: true, timeout: 86400 }] });
if (!Object.keys(cfg.hooks).length) delete cfg.hooks;

// "/pet on" and "/pet off": a tiny custom command, so the slash form reaches the hook instead of "unknown command".
// disable-model-invocation keeps its description out of Claude's context, so it costs no tokens per session.
// The command's whole prompt is "pet on" / "pet off", which the hook stops before Claude sees it.
const cmdFile = path.join(os.homedir(), '.claude', 'commands', 'pet.md');
const cmdText = '---\ndescription: Turn this terminal\'s desktop pet on or off (pet on / pet off)\nargument-hint: on | off\ndisable-model-invocation: true\n---\npet $ARGUMENTS\n';
const cmdOurs = !fs.existsSync(cmdFile) || fs.readFileSync(cmdFile, 'utf8').includes('desktop pet');
if (cmdOurs) {   // never touch somebody else's /pet command
  if (remove) { try { fs.unlinkSync(cmdFile); } catch {} }
  else { fs.mkdirSync(path.dirname(cmdFile), { recursive: true }); fs.writeFileSync(cmdFile, cmdText); }
}

fs.mkdirSync(path.dirname(file), { recursive: true });
fs.writeFileSync(file, JSON.stringify(cfg, null, 2) + '\n');
console.log(remove
  ? 'Claude Pets removed. Right-click a pet to close the ones on screen.'
  : 'Claude Pets installed. Open a new Claude Code terminal and its pet appears.\n' +
    'Type "pet off" or "pet on" in a terminal to hide or show its pet. Right-click a pet to close all pets.');
