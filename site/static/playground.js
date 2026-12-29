'use strict';

const $ = selector => document.querySelector(selector);
const sources = JSON.parse($('#sources').textContent);
const repo = 'https://github.com/glynskyi/vicodin';
const examples = {
  validation: {
    title: 'Catch a missing dependency',
    intro: 'The profile repository needs an API client. Register its missing token store to complete the dependency graph.',
    note: 'Validation runs real builders. Use fakes for services that access a database or network.',
    guide: ['Testing guide', '#testing'],
    action: ['add', 'Register TokenStore'],
    alternate: ['remove', 'Remove TokenStore'],
  },
  requests: {
    title: 'Isolate concurrent requests',
    intro: 'Two requests share one database. Request B finishes first. See when each transaction closes, even if A fails.',
    note: 'Each withBound callback gets its own scope. Vicodin waits for cleanup before returning or rethrowing.',
    guide: ['Request scopes', '#automatic-cleanup'],
    action: ['play', 'Run requests'],
    option: 'Fail request A',
  },
  sessions: {
    title: 'Switch users safely',
    intro: 'A profile model survives rebuilds within one session. Switch users to close the old model and create a fresh one.',
    note: 'This example awaits disposal before switching users. The Flutter sample also shows how to key the profile widget.',
    guide: ['Flutter example', '/tree/master/example/flutter'],
    action: ['routes', 'Switch to Leo'],
    alternate: ['routes', 'Switch to Maya'],
  },
  startup: {
    title: 'Diagnose a slow startup',
    intro: 'Settings waits for a database that opens in 700 ms. Change the deadline to see which services are still starting.',
    note: 'A ready() timeout ends the wait. The same builds keep running and a second call can wait for them.',
    guide: ['Startup diagnostics', '#startup-diagnostics'],
    action: ['play', 'Start app'],
    option: 'Allow 1,200 ms',
  },
};

const run = $('#run');
const option = $('#option input');
const log = $('#log');
const code = $('#code');
const output = $('#output');
const statusLine = $('#status');
let engine;
let current;
let toastTimer;

function notify(message) {
  $('#notice').textContent = message;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { $('#notice').textContent = ''; }, 2000);
}

function showCode(show) {
  output.hidden = show;
  code.hidden = !show;
  $('#show-output').setAttribute('aria-pressed', String(!show));
  $('#show-code').setAttribute('aria-pressed', String(show));
  const copy = $('[data-copy="view"]');
  copy.title = show ? 'Copy Dart code' : 'Copy output';
  copy.setAttribute('aria-label', copy.title);
}

function renderSource({name, flag}) {
  let source = sources[name];
  if (name === 'validation') source = source.replace('checkGraph(false)', 'checkGraph(' + flag + ')');
  if (name === 'requests') source = source.replace('runRequests(false)', 'runRequests(' + flag + ')');
  if (name === 'startup' && flag) source = source.replace('startApp(200)', 'startApp(1200)');
  code.replaceChildren();
  // Only decorate text nodes. The same unmodified source is copied to the clipboard.
  const tokens = /(\/\/[^\n]*|'[^'\n]*'|\b(?:async|await|class|const|final|import|return|try|if|finally|throw|catch|on|void|true|false|int|bool)\b)/g;
  source.split(tokens).forEach((text, index) => {
    if (index % 2 === 0) return code.append(text);
    const span = document.createElement('span');
    span.className = text.startsWith('//') ? 'comment' : text.startsWith("'") ? 'literal' : 'keyword';
    span.textContent = text;
    code.append(span);
  });
  code.scrollTop = 0;
}

function renderDiagram(state) {
  const {name, flag, phase, lines} = state;
  const graph = $('#diagram');
  graph.replaceChildren();
  function node(title, subtitle, kind = 'default', reverse = false) {
    if (graph.childElementCount) {
      const arrow = document.createElement('span');
      arrow.className = reverse ? 'connector reverse' : 'connector';
      graph.append(arrow);
    }
    const box = document.createElement('div');
    box.className = 'node ' + kind;
    const label = document.createElement('b');
    label.textContent = title;
    const small = document.createElement('small');
    small.textContent = subtitle;
    box.append(label, small);
    graph.append(box);
  }
  switch (name) {
    case 'validation':
      node('ProfileRepository', 'Factory', 'alt');
      node('ApiClient', 'Singleton');
      node('TokenStore', flag ? 'Registered' : 'Missing', flag ? 'found' : 'missing');
      break;
    case 'requests': {
      function transaction(id) {
        const closed = lines.includes('Closed transaction ' + id);
        const running = phase === 'busy';
        node('Request ' + id, closed ? 'Closed' : running ? 'Running' : 'Scoped',
          closed ? 'found' : running ? 'busy' : 'alt', id === 'B');
      }
      transaction('A');
      node('Database', phase === 'done' ? 'Released' : 'Shared');
      transaction('B');
      break;
    }
    case 'sessions':
      node('App', 'Shared');
      node('User', flag ? 'Leo' : 'Maya', 'alt');
      node('ProfileModel', flag ? 'Leo’s model' : 'Maya’s model', 'found');
      break;
    case 'startup': {
      const ready = phase === 'done';
      const loading = phase === 'busy';
      node('ready()', flag ? '1,200 ms' : '200 ms', 'alt');
      node('Settings', ready ? 'Ready' : loading ? 'Waiting' : 'Singleton', ready ? 'found' : 'default');
      node('Database', ready ? 'Ready' : '700 ms', ready ? 'found' : loading ? 'busy' : 'idle');
    }
  }
}

function status(label, kind = '') {
  statusLine.textContent = label;
  statusLine.dataset.kind = kind;
}

function updateButton() {
  const example = examples[current.name];
  const [icon, text] = current.flag && example.alternate ? example.alternate : example.action;
  run.querySelector('use').setAttribute('href', '#' + icon);
  run.querySelector('span').textContent = current.phase === 'busy' ? 'Running…' : text;
  run.disabled = option.disabled = !engine || current.phase === 'busy';
}

function engineError(error) {
  console.error(error);
  status('Unable to run the example', 'bad');
  log.textContent = 'Reload the page to retry. You can also copy the Dart code and run it locally.';
}

// Each run owns its output. Switching examples while a timer is active
// must never let a late callback write into another example’s console.
async function execute() {
  const state = current;
  const {name, flag} = state;
  state.phase = 'busy';
  state.lines = [];
  renderDiagram(state);
  renderSource(state);
  showCode(false);
  updateButton();
  status('Running…');
  log.textContent = '';
  output.scrollTop = 0;
  try {
    const ok = await engine(name, flag, line => {
      if (state !== current) return;
      state.lines.push(line);
      log.textContent = state.lines.join('\n');
      if (name === 'requests') renderDiagram(state);
      if (line.startsWith('Timed out')) status('Deadline exceeded · waiting for startup', 'bad');
    });
    if (state !== current) return;
    state.phase = 'done';
    if (!ok) status('×  Validation failed', 'bad');
    else if (name === 'validation') status('✓  Validation passed', 'ok');
    else if (name === 'sessions') status('✓  ' + (flag ? 'Leo' : 'Maya') + ' is signed in', 'ok');
    else if (name === 'requests') status(flag ? 'Request A failed · both transactions closed' : '✓  Both transactions closed', flag ? 'bad' : 'ok');
    else status(state.lines.some(s => s.startsWith('Timed out')) ? '✓  Ready after timeout' : '✓  Ready within deadline', 'ok');
  } catch (error) {
    if (state !== current) return;
    state.phase = 'error';
    engineError(error);
  } finally {
    if (state === current) {
      updateButton();
      renderDiagram(state);
    }
  }
}

function select(name) {
  if (current?.name === name) return;
  if (current?.name === 'sessions' && engine) engine('close', false, () => {}).catch(console.error);
  current = {name, flag: false, phase: 'idle', lines: []};
  const item = examples[name];
  for (const link of document.querySelectorAll('.switcher a')) {
    if (link.hash === '#' + name) link.setAttribute('aria-current', 'location');
    else link.removeAttribute('aria-current');
  }
  $('#title').textContent = item.title;
  $('#description').textContent = item.intro;
  $('#note').textContent = item.note;
  $('#guide').href = repo + item.guide[1];
  $('#guide').firstChild.textContent = item.guide[0] + ' ';
  $('#option').hidden = !item.option;
  $('#option span').textContent = item.option || '';
  option.checked = false;
  showCode(false);
  renderDiagram(current);
  renderSource(current);
  updateButton();
  if (engine) execute();
}

function fromHash() {
  const name = location.hash.slice(1);
  if (Object.hasOwn(examples, name)) {
    select(name);
    $('#examples').scrollIntoView({block: 'start'});
  } else if (!current) select('validation');
}

function copyButton(button) {
  const mode = button.dataset.copy;
  const value = mode === 'install' ? $('#install').textContent :
    mode === 'link' ? location.href.split('#')[0] + '#' + current.name :
    code.hidden ? log.textContent : code.textContent;
  return {value, message: mode === 'install' ? 'Install command copied' :
    mode === 'link' ? 'Example link copied' : code.hidden ? 'Output copied' : 'Dart code copied'};
}

document.querySelectorAll('[data-copy]').forEach(button => {
  button.addEventListener('click', async () => {
    const {value, message} = copyButton(button);
    try {
      await navigator.clipboard.writeText(value);
      notify(message);
    } catch {
      window.prompt('Copy this text', value);
    }
  });
});

$('#show-code').onclick = () => showCode(true);
$('#show-output').onclick = () => showCode(false);
const dialog = $('dialog');
const expand = $('#expand-view');
function resizeConsole(expanded) {
  const label = expanded ? 'Close expanded console' : 'Expand console';
  expand.title = label;
  expand.setAttribute('aria-label', label);
  expand.querySelector('use').setAttribute('href', expanded ? '#close' : '#expand');
  const pane = code.hidden ? output : code;
  const scroll = pane.scrollTop;
  (expanded ? dialog : $('.workspace')).append($('.console'));
  (expanded ? dialog : document.body).append($('#notice'));
  if (expanded) dialog.showModal();
  pane.scrollTop = scroll;
  expand.focus({preventScroll: true});
}
expand.onclick = () => dialog.open ? dialog.close() : resizeConsole(true);
dialog.onclose = () => resizeConsole(false);
dialog.onclick = event => {
  if (event.target === dialog) dialog.close();
};
run.onclick = () => {
  if (!examples[current.name].option) current.flag = !current.flag;
  execute();
};
option.onchange = () => {
  current.flag = option.checked;
  execute();
};

window.attachVicodin = fn => {
  engine = fn;
  execute();
};
window.addEventListener('hashchange', fromHash);
fromHash();
window.addEventListener('load', () => {
  if (!engine) engineError(new Error('Vicodin did not load'));
});
