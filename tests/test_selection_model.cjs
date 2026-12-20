// Source-derived helper checks. No Simulator, Viewer, or heap emulation.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.join(__dirname, '..');
const source = fs.readFileSync(path.join(root, 'archive', 'SL_Music_Player_v0.8.0-beta.4.lsl'), 'utf8');
const baseline = fs.readFileSync(path.join(root, 'archive', 'SL_Music_Player_v0.8.0-beta.1.lsl'), 'utf8');
const env = {
  gTitles: ['Alpha', 'Beta', '日本語,曲'], gRandom: 0, gRepeat: 0,
  gRun: [], gRemaining: [], gPlayed: [], gRunPos: 0, gRunRandom: 0,
  gSelected: 0, gOperator: null, SET_KEY: 'MP_SETLIST',
  JSON_INVALID: 'invalid', JSON_ARRAY: 'array', JSON_OBJECT: 'object',
  JSON_TRUE: true, JSON_FALSE: false, TRUE: 1, FALSE: 0,
  db: {}, writes: 0, draws: 0, fraction: 0.85, fail: false, prepared: [],
};
const list = a => Array.from(a);
env.llGetListLength = a => a.length;
env.llList2String = (a, i) => a[i] ?? '';
env.llList2Integer = (a, i) => a[i] ?? 0;
env.llListFindList = (a, b) => a.indexOf(b[0]);
env.llDeleteSubList = (a, i, j) => a.slice(0, i).concat(a.slice(j + 1));
env.llFrand = limit => { env.draws++; return env.fraction * limit; };
env.llLinksetDataRead = key => env.db[key] ?? '';
env.llLinksetDataWrite = (key, value) => {
  if (env.fail) return 1;
  env.db[key] = value; env.writes++; return 0;
};
env.llOwnerSay = env.llRegionSayTo = () => {};
env.prepareSong = track => { env.gSelected = track; env.prepared.push(track); };
env.llList2Json = (type, values) => {
  if (type === 'array') return JSON.stringify(values);
  const obj = {};
  for (let i = 0; i < values.length; i += 2) obj[values[i]] = values[i + 1];
  return JSON.stringify(obj);
};
env.llJsonSetValue = (doc, [key], value) => {
  const obj = JSON.parse(doc);
  try { obj[key] = typeof value === 'string' ? JSON.parse(value) : value; }
  catch { obj[key] = value; }
  return JSON.stringify(obj);
};
env.llJsonGetValue = (doc, keys) => {
  try {
    const value = keys.reduce((o, k) => o?.[k], JSON.parse(doc));
    return Array.isArray(value) ? JSON.stringify(value) : (value ?? 'invalid');
  } catch { return 'invalid'; }
};
env.llJsonValueType = (doc, keys) => {
  try {
    const value = keys.reduce((o, k) => o?.[k], JSON.parse(doc));
    return Array.isArray(value) ? 'array' : typeof value;
  } catch { return 'invalid'; }
};
env.llJson2List = JSON.parse;
function convert(text) {
  return text.replace(/\(string\)gRepeat/g, 'String(gRepeat)')
    .replace(/\((?:string|float|integer)\)/g, '')
    .replace(/^(?:(?:integer|list|string) )?(\w+)\((.*)\)$/gm, 'function $1($2)')
    .replace(/\b(?:integer|string|list|float|key) /g, 'let ')
    .replace(/\(let /g, '(').replace(/, let /g, ', ')
    .replace(/(names|tracks|gPlayed) \+= (\[[^;]*\]);/g, '$1 = $1.concat($2);')
    .replace('let pick = llFrand(choices);', 'let pick = Math.trunc(llFrand(choices));');
}
vm.createContext(env);
vm.runInContext(convert(source.slice(source.indexOf('integer writeSelection'), source.indexOf('string buttonEnglish'))), env);
let cases = 0;
assert.equal(env.updateSelectionOptions(0), 1);
env.startRun('operator');
assert.equal(env.writes, 0);
assert.equal(env.prepared.length, 0);
cases++;
env.gRandom = 1;
assert.equal(env.selectSet([0, 2], 'reservation'), 1);
assert.deepEqual(JSON.parse(env.db.MP_SETLIST).tracks, ['Alpha', '日本語,曲']);
assert.equal(env.draws, 0);
cases++;
const stored = env.db.MP_SETLIST;
let writes = env.writes;
env.startRun('operator');
assert.equal(env.gSelected, 2);
assert.equal(env.draws, 1);
assert.equal(env.writes, writes);
assert.equal(env.db.MP_SETLIST, stored);
assert.equal(env.nextRunTrack(), 0);
assert.equal(env.nextRunTrack(), -1);
assert.ok(env.prepared.every(i => [0, 2].includes(i)));
cases++;
assert.equal(env.previousRunTrack(), 2);
const draws = env.draws;
assert.equal(env.nextRunTrack(), 0);
assert.equal(env.draws, draws);
cases++;
env.gRepeat = 2;
env.startRun('operator');
const sequence = [env.gSelected];
for (let i = 0; i < 19; i++) {
  env.fraction = i % 2 ? 0.01 : 0.99;
  const next = env.nextRunTrack(); env.gSelected = next; sequence.push(next);
}
for (let i = 0; i < sequence.length; i += 2) {
  assert.deepEqual(sequence.slice(i, i + 2).sort(), [0, 2]);
  if (i) assert.notEqual(sequence[i], sequence[i - 1]);
}
assert.ok(env.gPlayed.length <= 2);
assert.equal(env.db.MP_SETLIST, stored);
cases++;
// Selecting a new draft changes saved membership, not an active run.
const active = list(env.gRun), pending = list(env.gRemaining);
env.selectSet([1], 'single');
assert.deepEqual(list(env.gRun), active);
assert.deepEqual(list(env.gRemaining), pending);
cases++;
const previousDoc = env.db.MP_SETLIST;
env.fail = true;
assert.equal(env.selectSet([0], 'single'), 0);
assert.equal(env.db.MP_SETLIST, previousDoc);
env.fail = false;
cases++;
// All tracks can also be the selected membership; draw only from that set.
env.selectSet([0, 1, 2], 'all');
env.gRepeat = 0;
env.startRun('operator');
const all = [env.gSelected, env.nextRunTrack(), env.nextRunTrack()];
assert.deepEqual(all.sort(), [0, 1, 2]);
assert.equal(env.nextRunTrack(), -1);
cases++;
const memberNames = JSON.parse(env.db.MP_SETLIST).tracks;
const drawsBeforeMode = env.draws;
env.gRandom = 0;
env.updateSelectionOptions(0);
env.gRepeat = 1;
env.updateSelectionOptions(1);
assert.deepEqual(JSON.parse(env.db.MP_SETLIST).tracks, memberNames);
assert.equal(env.draws, drawsBeforeMode);
cases++;
env.gRepeat = 0;
env.startRun('operator');
const drawsBeforeSequence = env.draws;
assert.equal(env.gSelected, 0);
assert.equal(env.nextRunTrack(), 1);
assert.equal(env.nextRunTrack(), 2);
assert.equal(env.nextRunTrack(), -1);
assert.equal(env.draws, drawsBeforeSequence);
cases++;
// Missing catalog titles must not silently produce a partial selection.
env.gTitles = ['Alpha'];
env.startRun('operator');
assert.deepEqual(list(env.savedTracks()), []);
cases++;
env.selectSet([], 'reservation');
assert.deepEqual(JSON.parse(env.db.MP_SETLIST).tracks, []);
const preparations = env.prepared.length;
env.startRun('operator');
assert.equal(env.prepared.length, preparations);
cases++;
// Keep baseline touch and menu code unchanged while changing selection semantics.
const menus = text => text.slice(text.indexOf('string buttonEnglish'), text.indexOf('default\n{'));
assert.equal(menus(source), menus(baseline));
const startup = text => text.slice(text.indexOf('    state_entry()'), text.indexOf('    listen('))
  .replace('configureTouch();', 'llSetClickAction(CLICK_ACTION_TOUCH);')
  .replace('        if (change & CHANGED_LINK) configureTouch();\n', '');
assert.equal(startup(source), startup(baseline));
assert.ok(!source.slice(source.indexOf('startRun(key'), source.indexOf('string buttonEnglish')).includes('selectSet('));
assert.ok(!source.includes('llListRandomize('));
cases++;
console.log(`${cases} selection/random helper checks passed (model; no in-world validation).`);
