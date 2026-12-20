"""Execute beta.9's complete converted LSL with mocked Simulator services.

python -X utf8 tests/test_player_runtime.py [--deps PATH_TO_LUMMAO]
"""
import asyncio
import json
import re
from test_touch_runtime import World as BaseWorld, OWNER, VISITOR, REPO, lummao

VERSION = 'v0.8.0-beta.9'
series, current = VERSION.rsplit('.', 1)
archived = [int(match[1]) for path in (REPO / 'archive').glob('*.lsl')
            if (match := re.fullmatch(r'SL_Music_Player_' + re.escape(series) +
                                     r'\.(\d+)(?:_.*)?\.lsl', path.name))]
assert int(current) == max(archived) + 1, (VERSION, archived)
assert [path.name for path in REPO.glob('SL_Music_Player_*.lsl')] == [f'SL_Music_Player_{VERSION}.lsl']
SOURCE = (REPO / f'SL_Music_Player_{VERSION}.lsl').read_bytes()
assert SOURCE.startswith(f'// SL_Music_Player | Version: {VERSION}'.encode())


class World(BaseWorld):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.listening = []
        self.read_keys = []
        b = self.script.builtin_funcs
        b['llGetLinkNumber'] = lambda: self.script_link
        b['llGetLinkPrimitiveParams'] = self.get_params
        b['llGetInventoryType'] = lambda item: 1 if item in self.sounds else -1
        b['llListen'] = self.register
        b['llLinksetDataRead'] = self.read_data

    def read_data(self, key):
        self.read_keys.append(key)
        return self.data.get(key, '')

    def get_params(self, link, params):
        assert params == [43] and link in (-4, 1)
        return [self.actions[self.script_link if link == -4 else link]]

    def register(self, channel, *args):
        self.listening.append(channel)
        return len(self.listening)

    async def press(self, avatar, label):
        assert self.listening == [self.script.gChannel]
        await super().press(avatar, label)

    async def release(self, avatar=OWNER):
        self.script.queue_event('touch_end', [1], [lummao.DetectedDetails(Key=avatar)])
        await self.script.execute()


def selected_names(w):
    return [record['title'] for record in json.loads(w.data['MP_SETLIST'])['tracks']]


async def tick(w, step=0.1):
    w.now += step
    w.script.queue_event('timer', [])
    await w.script.execute()


async def ready(w):
    for _ in range(50):
        if w.script.gReady:
            return
        await tick(w)
    raise AssertionError('catalog scan did not finish')


async def click_checks():
    cases = 0
    for link in (1, 2):
        w = World(SOURCE, script_link=link, language='en')
        await w.start()
        await ready(w)
        # Simulate a lost or overwritten action on both root and host.
        w.actions[1] = 8
        w.actions[link] = 9
        await w.click(VISITOR)
        assert not w.dialogs
        await tick(w, 2.1)
        await w.click(VISITOR)
        await w.release(VISITOR)
        assert len(w.dialogs) == 1 and w.dialogs[0][0] == VISITOR
        assert 'Tracks' in w.dialogs[0][2]
        if link == 1:
            assert w.actions[2] == 5  # other scripts' child actions remain intact
        # The second user's start event was missed while clicking together.
        await w.release(OWNER)
        assert len(w.dialogs) == 2 and w.dialogs[-1][0] == OWNER
        # Visitor dismissed their prior dialog in the Viewer (no listen event).
        await w.release(VISITOR)
        assert len(w.dialogs) == 3 and w.dialogs[-1][0] == VISITOR
        await w.press(VISITOR, 'Tracks')
        assert '1' in w.dialogs[-1][2]
        await w.press(VISITOR, '1')
        assert w.script.gPhase == 1 and selected_names(w) == ['Alpha']
        for _ in range(50):
            await tick(w, 0.2)
            if w.played:
                break
        assert w.played == ['Alpha_000']
        await w.click(OWNER)
        await w.release(OWNER)
        await w.press(OWNER, 'Stop')
        assert not w.script.gPhase and not w.script.gPaused
        await w.press(OWNER, 'Close')
        assert await w.script.sessionIndex(OWNER) == -1
        cases += 1

    w = World(SOURCE, script_link=2, language='en')
    await w.start()
    w.actions[1] = 8
    w.actions[2] = 5
    w.script.queue_event('changed', [32])  # CHANGED_LINK
    await w.script.execute()
    await w.click(VISITOR)
    await w.release(VISITOR)
    assert len(w.dialogs) == 1
    w.nearby = False
    await w.press(VISITOR, 'Settings')
    assert w.messages[-1][0] == VISITOR and '20m' in w.messages[-1][1] and not w.writes
    w.nearby = True
    await ready(w)
    await w.click(VISITOR)
    await w.release(VISITOR)
    for label in ['Play Mode', 'Edit Queue', 'Select All', 'Back', 'Repeat', 'Play Queue']:
        assert label in w.dialogs[-1][2], label
        await w.press(VISITOR, label)
    assert selected_names(w) == ['Alpha', '日本語'] and w.script.gPhase == 1
    assert w.script.gRepeat == 1
    cases += 1

    for expiry in ('before cleanup', 'after cleanup', 'eviction'):
        w = World(SOURCE)
        await w.start()
        await ready(w)
        await w.click()
        await w.press(OWNER, '曲一覧')
        if expiry == 'eviction':
            for i in range(4):
                await w.click(lummao.Key(f'20000000-0000-0000-0000-{i:012d}'))
            assert len(w.script.gSessions) == 16
        elif expiry == 'after cleanup':
            await tick(w, 121)
        else:
            w.now += 121
        count = len(w.dialogs)
        await w.press(OWNER, '1')
        assert len(w.dialogs) == count + 1 and '曲一覧' in w.dialogs[-1][2]
        assert not w.writes and not w.script.gPhase
        await w.press(OWNER, '設定')
        assert '再読込' in w.dialogs[-1][2]
        cases += 1

    # Only use button labels visible in actual dialogs, including while scanning.
    w = World(SOURCE, sounds=['Broken_002', 'Good_000'])
    await w.start()
    await tick(w)
    assert w.script.gCatalog and not w.script.gReady
    await w.click()
    for label in ('曲一覧', '予約編集', '再生'):
        assert label in w.dialogs[-1][2]
        await w.press(OWNER, label)
        assert '読み込み中' in w.dialogs[-1][1] and '1' not in w.dialogs[-1][2]
    await w.press(OWNER, '再生方式')
    await w.press(OWNER, '曲選択')
    assert '読み込み中' in w.dialogs[-1][1] and not w.writes
    await ready(w)
    await w.press(OWNER, '曲一覧')
    assert 'Good' in w.dialogs[-1][1] and 'Broken' not in w.dialogs[-1][1]
    cases += 1

    # Replacing inventory keeps the listener, but invalidates displayed numbers.
    original_channel = w.script.gChannel
    w.sounds = ['New_000']
    w.script.queue_event('changed', [1])  # CHANGED_INVENTORY
    await w.script.execute()
    assert not w.script.gReady and w.listening == [original_channel]
    await w.click(VISITOR)
    assert '読み込み中' in w.dialogs[-1][1]
    await ready(w)
    await w.press(OWNER, '1')
    assert '曲一覧' in w.dialogs[-1][2] and not w.writes
    await w.press(OWNER, '曲一覧')
    await w.press(OWNER, '1')
    assert selected_names(w) == ['New'] and w.script.gPhase == 1
    w.script.queue_event('changed', [1])
    await w.script.execute()
    assert w.script.gPhase == 0 and not w.script.gRun and not w.script.gCatalog
    await w.click()
    await w.press(OWNER, '設定')
    await w.press(OWNER, '再読込')
    assert '読み込み中' in w.dialogs[-1][1] and w.listening == [original_channel]
    cases += 1

    w = World(SOURCE, sounds=[])
    w.data['MP_SETLIST'] = '{"tracks":["Alpha"]}'
    await w.start()
    await ready(w)
    await w.click()
    await w.press(OWNER, '再生方式')
    await w.press(OWNER, '全曲再生')
    assert '再生できる音源がありません' in w.dialogs[-1][1]
    assert not w.writes and 'SLMP.reserved' not in w.read_keys
    cases += 1

    w = World(SOURCE)
    w.data['SLMP.reserved'] = '["Alpha","Alpha","missing"]'
    w.free_memory = 4096
    await w.start()
    await ready(w)
    await w.click()
    assert 'メモリ不足' in w.dialogs[-1][1] and w.dialogs[-1][2] == ['再読込', '閉じる']
    assert not w.writes and 'SLMP.reserved' not in w.read_keys
    w.free_memory = 32000
    await w.press(OWNER, '再読込')
    await ready(w)
    await w.click()
    assert w.script.gReserved == [0] and '予約編集' in w.dialogs[-1][2]
    cases += 1
    return cases


async def tests():
    cases = await click_checks()
    for link in [1, 2]:
        for lang in ['ja', 'en']:
            for avatar in [OWNER, VISITOR]:
                w = World(SOURCE, script_link=link, language=lang)
                await w.start()
                assert not w.script.gReady and w.inventory_reads == 0
                await w.click(avatar)
                assert len(w.dialogs) == 1 and VERSION in w.dialogs[-1][1]
                assert w.inventory_reads == 0 and not w.writes
                await w.press(avatar, 'Settings' if lang == 'en' else '設定')
                assert len(w.dialogs) == 2
                assert (('Clip Seconds' if lang == 'en' else '秒数設定') in w.dialogs[-1][2]) == (avatar == OWNER)
                await ready(w)
                await w.click(avatar)
                assert 'Loading' not in w.dialogs[-1][1] and '読み込み中' not in w.dialogs[-1][1]
                assert not w.writes
                cases += 1
    # Bound each scan event, including a full supported catalog and long Japanese names.
    sounds = [f'{"長い曲名" * 8}{song:02d}_{part:03d}' for song in range(20) for part in range(6)]
    w = World(SOURCE, sounds=sounds)
    await w.start()
    await tick(w)
    assert w.inventory_reads == 12
    await w.click()
    assert len(w.dialogs) == 1
    await ready(w)
    assert len(w.script.gCatalog) == 60
    assert not hasattr(w.script, 'gPlaylist') and not hasattr(w.script, 'gScanCandidates')
    for menu in [1, 2, 4, 5]:
        await w.script.showMenu(OWNER, menu, 0)  # validates all dialog byte/button limits
    assert await w.script.selectSet(list(range(20)), 'all')
    records = json.loads(w.data['MP_SETLIST'])['tracks']
    assert len(records) == 20 and [r['number'] for r in records] == list(range(1, 21))
    assert all(r['max_part'] == 5 and set(r) == {'number', 'title', 'max_part'} for r in records)
    assert await w.script.savedTracks() == list(range(20))
    assert len(w.script.gCatalog) == 60
    cases += 1
    for sounds in [[], ['Bad_000', 'Bad_002'], ['Dup_000', 'Dup_000.wav'], [f'A_{i:03d}' for i in range(121)]]:
        w = World(SOURCE, sounds=sounds)
        await w.start()
        await ready(w)
        assert not w.script.gCatalog
        await w.click()
        assert len(w.dialogs) == 1
        cases += 1
    w = World(SOURCE, sounds=['Alpha_000', 'Alpha_001', 'Beta_000', 'Beta_001', 'Gamma_000'])
    await w.start()
    await ready(w)
    await w.click()
    await w.press(OWNER, '予約編集')
    await w.press(OWNER, '1')
    await w.press(OWNER, '3')
    assert json.loads(w.data['MP_SETLIST'])['tracks'] == [
        {'number': 1, 'title': 'Alpha', 'max_part': 1},
        {'number': 2, 'title': 'Gamma', 'max_part': 0},
    ]
    await w.script.showMenu(OWNER, 4, 0)
    await w.press(OWNER, 'ランダム')
    saved = w.data['MP_SETLIST']
    assert w.shuffles == 0
    await w.script.showHome(OWNER)
    await w.press(OWNER, '再生')
    assert w.script.gRunOrder == [1, 0] and w.script.gSelected == 2
    assert w.shuffles == 1 and w.data['MP_SETLIST'] == saved
    order_doc = json.loads(w.data['MP_PLAY_ORDER'])
    assert order_doc == {'catalog_numbers': [1, 3], 'play_order': [1, 0]}
    assert await w.script.nextRunTrack() == 0
    assert await w.script.nextRunTrack() == -1
    assert w.shuffles == 1
    assert await w.script.previousRunTrack() == 2
    assert await w.script.nextRunTrack() == 0 and w.shuffles == 1
    cases += 1
    # Editing the next selection cannot change the active order or selected membership.
    active, order = list(w.script.gRun), list(w.script.gRunOrder)
    assert await w.script.selectSet([1], 'single')
    assert w.script.gRun == active and w.script.gRunOrder == order
    # The preceding direct helper calls bypass prepareSong; synchronize the
    # selected song as real playback does before testing a round transition.
    w.script.gSelected = active[order[w.script.gRunPos]]
    w.script.gRepeat = 2
    next_song = await w.script.nextRunTrack()
    assert next_song in active and next_song != 0
    assert sorted(w.script.gRunOrder) == [0, 1]
    cases += 1
    # Sequence performs no randomization; a failed save cannot start another run.
    w.script.gRandom = 0
    assert await w.script.selectSet([0, 1, 2], 'all')
    await w.script.startRun(OWNER)
    before = w.shuffles
    assert w.script.gSelected == 0 and w.script.gRunOrder == [0, 1, 2]
    assert await w.script.nextRunTrack() == 1
    assert await w.script.nextRunTrack() == 2
    assert w.shuffles == before
    snapshot = (list(w.script.gRun), list(w.script.gRunOrder), w.script.gSelected)
    assert await w.script.selectSet([0, 1], 'all')
    w.fail = True
    await w.script.startRun(OWNER)
    assert (w.script.gRun, w.script.gRunOrder, w.script.gSelected) == snapshot
    w.fail = False
    cases += 1
    # Exercise the actual timer and sound calls; parts stay in order and only queue once.
    w = World(SOURCE, sounds=['Alpha_000', 'Alpha_001', 'Beta_000', 'Beta_001'])
    await w.start()
    await ready(w)
    assert await w.script.selectSet([0, 1], 'all')
    await w.script.startRun(OWNER)
    for _ in range(100):
        await tick(w, 0.2)
        if w.script.gPhase == 3:
            break
    assert w.played == ['Alpha_000']
    for _ in range(10):
        await tick(w, 0.2)
    assert w.played == ['Alpha_000', 'Alpha_001']
    assert set(w.preloaded) <= {'Alpha_000', 'Alpha_001', 'Beta_000'}
    w.now = w.script.gClipEnd
    await tick(w)
    assert w.script.gClip == 1 and w.played == ['Alpha_000', 'Alpha_001']
    for _ in range(5):
        await tick(w)
    assert 'Beta_000' in w.preloaded and 'Beta_001' in w.preloaded
    assert set(w.preloaded[-2:]) <= {'Beta_000', 'Beta_001'}
    w.now = w.script.gClipEnd + 1.0
    await tick(w)
    assert w.script.gSelected == 1 and w.script.gPhase == 1
    cases += 1
    # Pause/resume preserves the frozen order and does not shuffle again.
    w.script.gRandom = 1
    assert await w.script.selectSet([0, 1], 'all')
    await w.script.startRun(OWNER)
    frozen, before = list(w.script.gRunOrder), w.shuffles
    await w.script.showHome(OWNER)
    await w.press(OWNER, '一時停止')
    assert w.script.gPaused
    await w.press(OWNER, '再生')
    assert w.script.gRunOrder == frozen and w.shuffles == before
    cases += 1
    # No selection: startup, menus and Play must not invent saved membership or order.
    w = World(SOURCE)
    await w.start()
    await ready(w)
    await w.click()
    await w.press(OWNER, '再生')
    assert not w.writes and not w.played
    cases += 1
    # A one-song selection must not escape into other catalog songs via Next.
    assert await w.script.selectSet([0], 'single')
    await w.script.startRun(OWNER)
    await w.press(OWNER, '次の曲')
    assert w.script.gPhase == 0 and selected_names(w) == ['Alpha']
    cases += 1
    # One shared catalog remains small even for 120 parts of a long song title.
    title = '長い曲名' * 12
    w = World(SOURCE, sounds=[f'{title}_{i:03d}' for i in reversed(range(120))])
    await w.start()
    await ready(w)
    assert w.script.gCatalog == [1, title, 119]
    assert await w.script.selectSet([0], 'single')
    await w.script.startRun(OWNER)
    assert w.script.gCatalog == [1, title, 119]
    assert json.loads(w.data['MP_SETLIST'])['tracks'] == [{'number': 1, 'title': title, 'max_part': 119}]
    assert await w.script.clipName(0) == f'{title}_000'
    assert await w.script.clipName(119) == f'{title}_119'
    assert not hasattr(w.script, 'gPlaylist')
    reads = w.inventory_reads
    assert await w.script.clipName(99) == f'{title}_099'
    assert w.inventory_reads == reads
    cases += 1
    # First-part variants and mixed-case extensions resolve through the same catalog.
    w = World(SOURCE, sounds=['Song_003.WaV', 'Song_001.wav', 'Song_002'])
    await w.start()
    await ready(w)
    assert w.script.gCatalog == [1, 'Song', 3]
    assert await w.script.soundName(0, 0) == 'Song_001.wav'
    assert await w.script.soundName(0, 1) == 'Song_002'
    assert await w.script.soundName(0, 2) == 'Song_003.WaV'
    cases += 1
    # A duplicate plus a balancing gap must not pass a min/max/count-only check.
    w = World(SOURCE, sounds=['Song_000', 'Song_000.wav', 'Song_002'])
    await w.start()
    await ready(w)
    assert not w.script.gCatalog
    cases += 1
    # Low headroom stops catalog allocation while the menu remains available.
    w = World(SOURCE)
    w.free_memory = 4096
    await w.start()
    assert w.memory_limit == 65536
    await ready(w)
    assert not w.script.gCatalog and w.script.gMemoryBlocked
    await w.click()
    assert len(w.dialogs) == 1
    cases += 1
    # Legacy name-only JSON is accepted without rewriting it at startup/Play.
    w = World(SOURCE)
    w.data['MP_SETLIST'] = json.dumps({'source': 'single', 'order': 'sequence', 'tracks': ['Alpha']})
    legacy_doc = w.data['MP_SETLIST']
    await w.start()
    await ready(w)
    assert await w.script.savedTracks() == [0]
    await w.script.startRun(OWNER)
    assert w.data['MP_SETLIST'] == legacy_doc
    cases += 1
    # Reject stale maximums/invalid serials rather than silently playing a different set.
    assert await w.script.selectSet([0], 'single')
    doc = json.loads(w.data['MP_SETLIST'])
    doc['tracks'][0]['max_part'] = 9
    w.data['MP_SETLIST'] = json.dumps(doc)
    assert await w.script.savedTracks() == []
    doc['tracks'][0]['max_part'] = 1
    doc['tracks'][0]['number'] = 9
    w.data['MP_SETLIST'] = json.dumps(doc)
    assert await w.script.savedTracks() == []
    cases += 1
    print(f'{cases} {VERSION} complete-LSL execution checks passed.')
    print('Simulator calls, entropy, input routing and JSON reads/writes are mocked; actual Mono heap is not emulated.')


asyncio.run(tests())
