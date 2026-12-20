"""Execute complete LSL via Lummao; simulator calls and click routing are mocked.

Usage: python -X utf8 tests/test_touch_runtime.py [--deps PATH_TO_LUMMAO]
This does not verify in-world compilation, script memory, or Viewer input.
"""
import argparse
import asyncio
import json
from pathlib import Path
import subprocess
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--deps', type=Path)
args = parser.parse_args()
if args.deps:
    sys.path.insert(0, str(args.deps.resolve()))
import lummao

REPO = Path(__file__).resolve().parents[1]
TARGET = REPO / 'archive' / 'SL_Music_Player_v0.8.0-beta.4.lsl'
OWNER = lummao.Key('10000000-0000-0000-0000-000000000001')
VISITOR = lummao.Key('10000000-0000-0000-0000-000000000002')


class World:
    def __init__(self, source, script_link=1, language='ja', sounds=None):
        generated = lummao.convert_script(source).decode('utf-8')
        # Lummao 0.5.2 Windows wheel misdecodes compiler-owned JSON constants.
        # Correct those literals only in the test conversion, never in the LSL.
        for code in range(0xFDD0, 0xFDF0):
            sentinel = chr(code)
            garbled = ''.join(bytes([b]).decode('cp1252') if b not in
                              (0x81, 0x8D, 0x8F, 0x90, 0x9D) else chr(b)
                              for b in sentinel.encode('utf-8'))
            generated = generated.replace(garbled, sentinel)
        namespace = vars(lummao).copy()
        exec(generated, namespace)
        self.script = namespace['Script']()
        self.script_link = script_link
        self.language = language
        self.sounds = ['Alpha_000', 'Alpha_001', '日本語_000'] if sounds is None else sounds
        self.actions = {1: 5, 2: 5}  # Existing root click action: play parcel media.
        self.dialogs = []
        self.messages = []
        self.writes = []
        self.data = {}
        self.fail = False
        self.inventory_reads = 0
        self.shuffles = 0
        self.played = []
        self.preloaded = []
        self.nearby = True
        self.now = 0.0
        self.free_memory = 32000
        self.memory_limit = None
        b = self.script.builtin_funcs
        for name in ['llSetSoundQueueing', 'llStopSound', 'llSetSoundRadius',
                     'llSetTouchText', 'llSetTimerEvent', 'llSetText', 'llSleep',
                     'llPlaySound', 'llPreloadSound', 'llAdjustSoundVolume']:
            b[name] = lambda *a: None
        b['llSetClickAction'] = lambda action: self.actions.update({self.script_link: action})
        b['llSetLinkPrimitiveParamsFast'] = self.set_params
        b['llGetOwner'] = lambda: OWNER
        b['llGetAgentLanguage'] = lambda avatar: self.language
        b['llGetInventoryNumber'] = lambda kind: len(self.sounds)
        b['llGetInventoryName'] = self.inventory_name
        b['llLinksetDataRead'] = lambda key: self.data.get(key, '')
        b['llLinksetDataWrite'] = self.write_data
        b['llJsonSetValue'] = self.json_set
        # The bundled lsljson walker fails for nested object records in arrays.
        # Mock JSON reads explicitly as well; this is not Simulator JSON validation.
        b['llJsonGetValue'] = self.json_get
        b['llJsonValueType'] = self.json_type
        b['llListRandomize'] = self.shuffle
        b['llPlaySound'] = lambda sound, volume: self.played.append(sound)
        b['llPreloadSound'] = self.preloaded.append
        b['llGetFreeMemory'] = lambda: self.free_memory
        b['llSetMemoryLimit'] = lambda size: setattr(self, 'memory_limit', size) or 1
        b['llGetTime'] = lambda: self.now
        b['llFrand'] = lambda limit: limit * 0.5
        b['llListen'] = lambda *a: 1
        b['llOwnerSay'] = self.messages.append
        b['llRegionSayTo'] = lambda avatar, channel, text: self.messages.append((avatar, text))
        b['llDialog'] = self.dialog
        b['llGetObjectDetails'] = lambda *a: [lummao.Vector((1.0 if self.nearby else 30.0, 0., 0.))]
        b['llGetAgentSize'] = lambda *a: lummao.Vector((1., 1., 2.))
        b['llGetPos'] = lambda: lummao.Vector((0., 0., 0.))

    def inventory_name(self, kind, index):
        self.inventory_reads += 1
        return self.sounds[index]

    def write_data(self, key, value):
        if self.fail:
            return 1
        self.data[key] = value
        self.writes.append((key, value))
        return 0

    def shuffle(self, values, stride):
        assert stride == 1
        self.shuffles += 1
        return list(reversed(values))

    @staticmethod
    def json_node(doc, keys):
        node = json.loads(doc)
        for key in keys:
            node = node[key]
        return node

    @classmethod
    def json_get(cls, doc, keys):
        from lummao.vendor.lslopt import lsljson as j
        try:
            node = cls.json_node(doc, keys)
        except (ValueError, KeyError, IndexError, TypeError):
            return j.JSON_INVALID
        if isinstance(node, str):
            return node
        if node is True:
            return j.JSON_TRUE
        if node is False:
            return j.JSON_FALSE
        if node is None:
            return j.JSON_NULL
        return json.dumps(node, ensure_ascii=False, separators=(',', ':'))

    @classmethod
    def json_type(cls, doc, keys):
        from lummao.vendor.lslopt import lsljson as j
        try:
            node = cls.json_node(doc, keys)
        except (ValueError, KeyError, IndexError, TypeError):
            return j.JSON_INVALID
        if isinstance(node, dict):
            return j.JSON_OBJECT
        if isinstance(node, list):
            return j.JSON_ARRAY
        if isinstance(node, str):
            return j.JSON_STRING
        if node is True:
            return j.JSON_TRUE
        if node is False:
            return j.JSON_FALSE
        if node is None:
            return j.JSON_NULL
        return j.JSON_NUMBER

    @staticmethod
    def json_set(doc, keys, value):
        from lummao.vendor.lslopt import lsljson
        assert len(keys) == 1
        if value == lsljson.JSON_TRUE:
            decoded = True
        elif value == lsljson.JSON_FALSE:
            decoded = False
        else:
            try:
                decoded = json.loads(value)
            except (ValueError, TypeError):
                decoded = value
        obj = json.loads(doc)
        obj[keys[0]] = decoded
        return json.dumps(obj, ensure_ascii=False, separators=(',', ':'))

    def set_params(self, link, params):
        assert link == 1 and params == [43, 0], (link, params)
        self.actions[link] = params[1]

    def dialog(self, avatar, text, buttons, channel):
        assert 0 < len(text.encode('utf-8')) < 512
        assert 0 < len(buttons) <= 12
        assert all(0 < len(label.encode('utf-8')) <= 24 for label in buttons)
        assert channel == self.script.gChannel and channel < 0
        self.dialogs.append((avatar, text, buttons))

    async def start(self):
        await self.script.execute()

    async def click(self, avatar=OWNER):
        # Model the documented root override. The clicked prim hosts the script;
        # sibling touch forwarding / Viewer delivery are not simulated here.
        if self.actions[1] != 0 or self.actions[self.script_link] != 0:
            return
        self.script.queue_event('touch_start', [1], [lummao.DetectedDetails(Key=avatar)])
        await self.script.execute()

    async def press(self, avatar, label):
        self.script.queue_event('listen', [self.script.gChannel, '', avatar, label])
        await self.script.execute()


async def tests():
    current = TARGET.read_bytes()
    baseline = subprocess.check_output(['git', '-C', str(REPO), 'show',
                                        '05ea31e:SL_Music_Player_v0.8.0-beta.4.lsl'])
    old = World(baseline, script_link=2)
    await old.start()
    await old.click()
    assert not old.dialogs, 'Baseline should reproduce modeled root click override'
    cases = 1
    for link in [1, 2]:
        for language in ['ja', 'en']:
            for avatar in [OWNER, VISITOR]:
                w = World(current, link, language)
                await w.start()
                await w.click(avatar)
                assert len(w.dialogs) == 1 and w.dialogs[-1][0] == avatar
                await w.press(avatar, 'Settings' if language == 'en' else '設定')
                assert len(w.dialogs) == 2
                owner_button = 'Clip Seconds' if language == 'en' else '秒数設定'
                assert (owner_button in w.dialogs[-1][2]) == (avatar == OWNER)
                assert not w.writes, 'Startup/click/menu navigation must not create a setlist'
                w.nearby = False
                await w.press(avatar, 'Toggle Text' if language == 'en' else '表示切替')
                assert w.messages[-1][0] == avatar and '20m' in w.messages[-1][1]
                assert w.script.gHover == 1, 'Rejected operation must not change settings'
                cases += 1
    w = World(current, script_link=2, sounds=[])
    await w.start()
    await w.click()
    assert len(w.dialogs) == 1 and not w.writes
    w.actions[1] = 5
    w.script.queue_event('changed', [32])  # CHANGED_LINK
    await w.script.execute()
    await w.click()
    assert len(w.dialogs) == 2
    cases += 1
    # Inventory and settings are deliberately unchanged by this touch fix.
    def selection(source):
        text = source.decode('utf-8').replace('\r\n', '\n')
        return text[text.index('integer writeSelection'):text.index('string buttonEnglish')]
    assert selection(current) == selection(baseline)
    cases += 1
    print(f'{cases} compiled-LSL touch checks passed (mocked routing/services; no in-world validation).')


if __name__ == '__main__':
    asyncio.run(tests())
