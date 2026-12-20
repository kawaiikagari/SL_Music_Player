// Limited translation of selected LSL functions; no Simulator/Viewer emulation.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '..', 'archive', 'SL_Music_Player_v0.8.0-beta.3.lsl'), 'utf8');
const env = {
  gRunCount: 0, gRunMode: 0, gRunRandom: false, gRunPos: 0, gOperator: null,
  gSelected: 0, gRepeat: false, gRandom: false,
  gTitles: ['A', 'B', 'あ', 'x,y'], SET_KEY: 'MP_SETLIST',
  JSON_TRUE: true, JSON_FALSE: false, JSON_ARRAY: 'array',
  JSON_OBJECT: 'object', JSON_INVALID: 'invalid', TRUE: true, FALSE: false,
  db: {}, writesFail: false, notices: [], sent: [],
  gQueuedClip: -1, gClip: 0, gLastSent: 0, gPlaylist: [], gVolume: 1,
  gTestMode: false, gClipEnd: 10,
};
env.llLinksetDataRead = k => env.db[k] ?? '';
env.llLinksetDataWrite = (k, v) => {
  if (env.writesFail) return 1;
  env.db[k] = v;
  return 0;
};
env.llGetListLength = a => a.length;
env.llList2String = (a, i) => a[i] ?? '';
env.llList2Integer = (a, i) => a[i] ?? 0;
env.llListFindList = (a, b) => a.indexOf(b[0]);
// Deterministic reorder tests round membership, not randomness quality.
env.llListRandomize = a => a.slice().reverse();
env.llList2List = (a, first, last) => a.slice(first, last === -1 ? undefined : last + 1);
env.llOwnerSay = s => env.notices.push(s);
env.llRegionSayTo = (_a, _c, s) => env.notices.push(s);
env.isJapanese = () => false;
env.tr = (jp, a, b) => jp ? a : b;
env.prepareSong = i => { env.gSelected = i; };
env.clipName = i => i;
env.llPlaySound = i => env.sent.push(i);
env.llGetRegionTimeDilation = () => 1;
env.notify = s => env.notices.push(s);
env.llJsonGetValue = (doc, keys) => {
  let value = keys.reduce((a, k) => a?.[k], JSON.parse(doc));
  return Array.isArray(value) ? JSON.stringify(value) : value;
};
env.llJsonValueType = (doc, keys) => {
  try {
    let value = keys.reduce((a, k) => a?.[k], JSON.parse(doc));
    return Array.isArray(value) ? 'array' : typeof value;
  } catch { return 'invalid'; }
};
env.llJson2List = JSON.parse;
env.llJsonSetValue = (doc, [key], value) => JSON.stringify({
  ...JSON.parse(doc), [key]: key === 'tracks' ? JSON.parse(value) : value,
});
env.llList2Json = (type, values) => type === 'array' ? JSON.stringify(values) : JSON.stringify({
  source: values[1], order: values[3], repeat: values[5], tracks: JSON.parse(values[7]),
});
function translate(text) {
  return text.replace(/\(string\)/g, '')
    .replace(/^(?:(?:integer|string) )?(\w+)\((.*)\)$/gm, 'function $1($2)')
    .replace(/\b(?:integer|string|list|float|key) /g, 'let ')
    .replace(/\(let /g, '(').replace(/, let /g, ', ')
    .replace('let names;', 'let names=[];')
    .replace('names += [llList2String(gTitles, llList2Integer(tracks, i))];',
      'names.push(gTitles[tracks[i]]);')
    .replace('llList2List(names, 1, -1) + [llList2String(names, 0)]',
      'names.slice(1).concat(names[0])');
}
vm.createContext(env);
vm.runInContext(translate(source.slice(source.indexOf('integer storeSet'), source.indexOf('string buttonEnglish'))), env);
vm.runInContext(translate(source.slice(source.indexOf('reserveNext(integer'), source.indexOf('// Preload one'))), env);
let runCases = 0;
for (let mode = 0; mode < 3; mode++) {
  for (const random of [false, true]) for (const repeat of [false, true]) {
    const selected = [[1], [2, 0], [0, 1, 2, 3]][mode];
    env.gRandom = random;
    env.gRepeat = repeat;
    env.startRun('operator', selected, mode);
    const snapshot = JSON.parse(env.db.MP_SETLIST);
    assert.equal(snapshot.source, ['single', 'reservation', 'all'][mode]);
    assert.equal(snapshot.order, random ? 'random' : 'sequence');
    assert.equal(snapshot.repeat, repeat);
    for (let round = 0; round < (repeat ? 4 : 1); round++) {
      const actual = [];
      for (let i = 0; i < selected.length; i++) {
        actual.push(env.gSelected);
        env.gSelected = env.nextTrack();
      }
      assert.deepEqual(actual.slice().sort(), selected.slice().sort());
      if (!random) assert.deepEqual(actual, selected);
    }
    if (!repeat) assert.equal(env.gSelected, -1);
    env.toggleRepeat();
    assert.equal(JSON.parse(env.db.MP_SETLIST).repeat, env.gRepeat);
    runCases++;
  }
}
for (const size of [1, 2, 3, 52, 120]) {
  env.gPlaylist = Array(size);
  env.sent = [0]; env.gLastSent = 0; env.gQueuedClip = -1;
  for (env.gClip = 0; env.gClip < size; env.gClip++) {
    for (let attempt = 0; attempt < 4; attempt++) env.reserveNext(env.gClip + 1, 0);
    env.gQueuedClip = -1;
    env.reserveNext(env.gClip + 1, 0);
  }
  assert.deepEqual(env.sent, Array.from({length: size}, (_, i) => i));
}
env.gRandom = false; env.gRepeat = false;
env.startRun('operator', [0, 2], 1);
const saved = env.db.MP_SETLIST;
env.writesFail = true;
env.startRun('new-operator', [1], 0);
assert.equal(env.db.MP_SETLIST, saved);
assert.equal(env.gOperator, 'operator');
env.toggleRepeat();
assert.equal(env.gRepeat, false);
env.writesFail = false;
env.startRun('operator', [], 1);
assert.equal(env.db.MP_SETLIST, saved);
assert.equal(env.storeSet('invalid-json'), false);
console.log(`${runCases} playback/repeat cases, 5 duplicate-request cases, save-failure and empty-set guards passed.`);
console.log('Model only; LSL compile, JSON runtime semantics and actual audio remain unverified.');
