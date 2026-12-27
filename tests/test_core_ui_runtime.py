"""Exercise the complete scripts with linked messages and mocked simulator services."""
import asyncio
import re
import uuid
from test_touch_runtime import OWNER, VISITOR, REPO, World

IM_RULE = '~' * 20

def track_messages(messages):
    return [entry for entry in messages if not entry[1].startswith(IM_RULE)]

class Pair:
    def __init__(self, sounds, language='ja', prior=False, version=None):
        def make(name):
            file = f'SL_Music_Player_{name}.lsl'
            if prior:
                file = 'archive/' + file.replace('.lsl', '_before_beta13.lsl')
            if version:
                file = 'archive/' + file.replace('.lsl', f'_{version}.lsl')
            source = (REPO / file).read_bytes()
            # Lummao 0.5.2 lacks this simulator builtin. Route it to a datastore mock.
            if b'llLinksetDataDeleteFound(' in source:
                source = source.replace(b'llLinksetDataDeleteFound(', b'testDeleteFound(')
                source = b'list testDeleteFound(string pattern, string password) { return []; }\n' + source
            return World(source, sounds=sounds, language=language)
        self.core, self.ui = make('Core'), make('UI')
        self.library = None if prior or version else make('List')
        self.scripts = [self.core, self.ui]
        if self.library:
            self.scripts.append(self.library)
            self.library.data = self.core.data
        self.ims = []
        self.ui.script.builtin_funcs['llInstantMessage'] = lambda av, msg: self.ims.append((av,msg))
        self.bus = []
        self.reads = []
        self.core.data.update({'SL_Music_Player.cfg': 'junk'*4000, 'Other.setting': 'keep'})
        for side in self.scripts:
            b = side.script.builtin_funcs
            b['llGetLinkNumber'] = lambda: 1
            b['llGetInventoryType'] = lambda name: 1 if name in sounds else -1
            b['llMessageLinked'] = lambda link, num, msg, who: self.bus.append((num,msg,who))
            b['llLinksetDataRead'] = lambda k: self.reads.append(k) or self.core.data.get(k, '')
            b['llLinksetDataDelete'] = lambda k: 0 if self.core.data.pop(k,None) is not None else 4
            side.script.testDeleteFound = self.delete_matching_keys
        self.core.script.builtin_funcs['llGenerateKey'] = lambda: type(OWNER)(str(uuid.uuid4()))

    async def seed_selection(self, refs):
        saved = await self.library.script.saveSetList(refs)
        if saved:
            self.core.script.gSetList = refs
        return saved

    async def delete_matching_keys(self, pattern, password):
        assert password == ''
        matches = [key for key in self.core.data if re.search(pattern, key)]
        for key in matches:
            del self.core.data[key]
        return [len(matches), 0]

    async def drain(self):
        for _ in range(300):
            if not self.bus:
                return
            num, msg, who = self.bus.pop(0)
            for side in self.scripts:
                side.script.queue_event('link_message', [1,num,msg,who])
                await side.script.execute()
        raise AssertionError('link message loop')

    async def start(self):
        await self.ui.start()
        await self.core.start()
        if self.library:
            await self.library.start()
        await self.drain()

    async def tick(self):
        if self.library:
            self.library.script.queue_event('timer', [])
            await self.library.script.execute()
            await self.drain()
        self.core.now += 0.25
        self.core.script.queue_event('timer', [])
        await self.core.script.execute()
        await self.drain()

    async def ready(self):
        for _ in range(150):
            if self.core.script.gReady: return
            await self.tick()
        raise AssertionError('scan did not finish')

    async def button(self,label):
        assert label in self.ui.dialogs[-1][2], self.ui.dialogs[-1]
        await self.ui.press(OWNER,label)
        await self.drain()


async def individual_repeat(lang):
    w = Pair(['Alpha_000', 'Beta_000', 'Beta_001', 'Gamma_000'], lang)
    core = w.core.script
    jp = lang == 'ja'
    await w.start()
    await w.ready()
    await w.ui.click()
    await w.drain()
    random = '🔀ランダム' if jp else '🔀 Random'
    repeat = '🔁リピート' if jp else '🔁 Repeat'
    await w.button(random)
    assert core.gRandom and "Mode: 🔀" in w.ui.dialogs[-1][1]
    await w.button(random)
    assert not core.gRandom and "Mode: Seq." in w.ui.dialogs[-1][1]
    await w.button(random)
    assert core.gRandom
    await w.button(repeat)
    assert core.gRepeat == 1
    assert '🔁1' in w.ui.dialogs[-1][1]
    await w.button('📋️リスト' if jp else '📋 List')
    await w.button('🎵単曲' if jp else '🎵 Single')
    await w.button('2')
    assert not core.gPhase and core.gSetList == 'B'
    await w.button('⏯️')
    assert core.gSetList == 'B' and core.gRandom and not core.gRunRandom
    assert w.ui.dialogs[-1][2][1] == random
    await w.button(random)
    assert not core.gRandom and w.ui.dialogs[-1][2][1] == random

    for _ in range(325):
        await w.tick()
        if len(w.core.played) >= 3:
            break
    assert w.core.played == ['Beta_000', 'Beta_001', 'Beta_000']
    assert core.gSelected == 1 and core.gOrder == 'B'
    assert not w.ims

    await w.button(repeat)
    assert '🔁全' in w.ui.dialogs[-1][1]
    for _ in range(325):
        await w.tick()
        if len(w.core.played) >= 5:
            break
    assert w.core.played == ['Beta_000', 'Beta_001', 'Beta_000', 'Beta_001', 'Beta_000']

    await w.button(repeat)
    assert '🔁' not in w.ui.dialogs[-1][1]
    for _ in range(325):
        await w.tick()
        if core.gPhase == 0:
            break
    assert core.gPhase == 0 and len(w.core.played) == 6
    await w.button('📋️リスト' if jp else '📋 List')
    await w.button('☑予約' if jp else '☑ Queue')
    await w.button('1')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button('🔼戻る' if jp else 'Back')
    assert core.gSetList == 'BA' and not core.gRandom
    assert w.ui.dialogs[-1][2][1] == random
    await w.button('📋️リスト' if jp else '📋 List')
    await w.button('☑予約' if jp else '☑ Queue')
    await w.button('3')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button('🔼戻る' if jp else 'Back')
    assert core.gSetList == 'BAC' and not core.gRandom
    assert w.ui.dialogs[-1][2][1] == random
    await w.button(random)
    assert core.gRandom and "Mode: 🔀" in w.ui.dialogs[-1][1]


async def reserved_random(lang):
    w = Pair(['A_000', 'B_000', 'C_000', 'D_000'], lang)
    jp = lang == 'ja'
    random = '🔀ランダム' if jp else '🔀 Random'
    menus = '📋️リスト' if jp else '📋 List'
    tracks = '☑予約' if jp else '☑ Queue'
    back = '🔼戻る' if jp else 'Back'
    await w.start()
    await w.ready()
    await w.ui.click()
    await w.drain()
    await w.button(random)
    await w.button(menus)
    await w.button(tracks)
    await w.button('1')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button(back)
    assert w.ui.dialogs[-1][2][1] == random
    assert "Mode: 🔀" in w.ui.dialogs[-1][1]
    await w.button(menus)
    await w.button(tracks)
    await w.button('3')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button(back)
    assert w.core.script.gSetList == 'AC'
    assert w.ui.dialogs[-1][2][1] == random
    await w.button(menus)
    await w.button(tracks)
    await w.button('4')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button(back)
    assert w.core.script.gSetList == 'ACD'
    assert "Mode: 🔀" in w.ui.dialogs[-1][1], w.ui.dialogs[-1][1]
    await w.button('⏯️')
    assert w.core.script.gOrder == 'CDA'
    assert not w.ims
    for _ in range(450):
        await w.tick()
        if w.core.played and w.core.script.gPhase == 0:
            break
    assert w.core.played == ['C_000', 'D_000', 'A_000']
    assert w.core.script.gSetList == 'ACD'

    await w.button(menus)
    await w.button(tracks)
    await w.button('4')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button(back)
    assert w.core.script.gSetList == 'AC' and w.core.script.gRandom
    await w.button('⏯️')
    assert w.core.script.gOrder == 'CA'
    assert w.core.script.gRandom and w.core.script.gRunRandom


async def now_playing_title(lang, version=None):
    cases = [
        ('Short|曲', 'Short|曲', None),
        ('0123456789ABCDEF', '0123456789ABCDEF', None),
        ('日本語の曲名を表示', '日本語の曲', 16),
        ('123456789012345éZ', '123456789012345', 16),
        ('1234567890123🎵Z', '1234567890123', 16),
        ('123456789012🎵Z', '123456789012🎵', 16),
        ('Aé日本🎵long title after 20 chars', 'Aé日本🎵long title after 20 chars', 64),
        ('曲', '', 1),
    ]
    if version is None:
        cases.extend([
            ('日本語の曲名を表示', '日本語の曲名を表示', None),
            ('曲' * 20 + '🎵Z', '曲' * 20 + '🎵', None),
            ('曲' * 21 + '🎵', '曲' * 21, None),
        ])
    for title, expected, limit in cases:
        name = f'{title}_001.WaV'
        w = Pair([name], lang, version=version)
        hover = []
        core = w.core.script
        display = w.ui.script if version is None else core
        display.builtin_funcs['llSetText'] = lambda label, color, alpha: hover.append(label)
        await w.start()
        await w.ready()
        if limit is not None:
            core.NOW_PLAYING_TITLE_BYTES = limit
        else:
            assert core.NOW_PLAYING_TITLE_BYTES == (64 if version is None else 16)
        await w.ui.click()
        await w.drain()
        await w.button('⏯️')
        for _ in range(50):
            await w.tick()
            if w.core.played:
                break
        assert w.core.played == [name]
        await w.ui.click()
        await w.drain()
        assert w.ui.script.gInfo == expected
        assert w.ui.dialogs[-1][1].splitlines()[0] == '▶️ ' + expected
        assert hover[-1].split('\n', 1)[0] == expected
        reads = w.core.inventory_reads
        await core.pushStatus(0)
        assert not w.bus and w.core.inventory_reads == reads


async def full_selection_titles(lang):
    ascii_titles = ['A' * 57 + '|' + str(i) for i in range(4)]
    long_title = '🎵' * 58 + '甲'
    other_title = '🎵' * 58 + '乙'
    short_title = '日本語の短い曲'
    sounds = [title + '_000' for title in ascii_titles + [long_title, other_title, short_title]]
    w = Pair(sounds, lang)
    jp = lang == 'ja'
    select = '☑予約' if jp else '☑ Queue'
    prev = '◀前頁' if jp else '◀ Prev'
    next_page = '▶次頁' if jp else '▶ Next'
    await w.start()
    await w.ready()
    w.core.script.NOW_PLAYING_TITLE_BYTES = 64
    await w.ui.click()
    await w.drain()
    await w.button('📋️リスト' if jp else '📋 List')
    reads = w.library.inventory_reads
    await w.button(select)
    assert w.library.inventory_reads - reads == 4
    assert w.ui.script.gPages == 3
    body = w.ui.dialogs[-1][1]
    assert len(body.encode('utf-8')) < 512
    assert body.splitlines()[-4:] == [f'{i}. {title}' for i, title in enumerate(ascii_titles, 1)]

    await w.button(prev)
    assert w.ui.script.gPage == 2
    body = w.ui.dialogs[-1][1]
    assert len(body.encode('utf-8')) < 512
    assert body.splitlines()[-2:] == [f'1. {other_title}', f'2. {short_title}']
    await w.button('2')
    assert w.core.script.gSetList == 'G'
    assert f'2. [1] {short_title}' in w.ui.dialogs[-1][1]
    await w.button(next_page)
    assert w.ui.script.gPage == 0
    await w.button(next_page)
    assert f'1. {long_title}' in w.ui.dialogs[-1][1]
    assert w.ui.dialogs[-1][2][6:] == ['1']

    await w.button('🔼戻る' if jp else 'Back')
    await w.button('🎵単曲' if jp else '🎵 Single')
    await w.button(next_page)
    await w.button('1')
    assert not w.core.script.gPhase
    await w.button('⏯️')
    assert w.core.script.gSelected == 4
    for _ in range(50):
        await w.tick()
        if w.core.played:
            break
    assert w.core.played == [long_title + '_000']


async def repeat_with_delayed_sound_queue(random, startup_delay):
    titles = [f'Track{i:02d}' for i in range(20)]
    parts = {title: [f'{title}_{part:03d}.WaV' for part in range(i % 2, i % 2 + 6)]
             for i, title in enumerate(titles)}
    w = Pair([name for clips in parts.values() for name in clips])
    core = w.core.script
    duration = 2.0
    actual_end = None
    pending = None
    queue_enabled = False
    audible = []
    rejected = []

    def advance():
        nonlocal actual_end, pending
        if actual_end is not None and w.core.now >= actual_end:
            if pending is None:
                actual_end = None
            else:
                audible.append(pending)
                pending = None
                actual_end += duration

    def play(name, volume):
        nonlocal actual_end, pending
        advance()
        w.core.played.append(name)
        assert queue_enabled, f'Queue disabled when requesting {name}'
        if actual_end is None:
            audible.append(name)
            actual_end = w.core.now + duration + startup_delay
        elif pending is None:
            pending = name
        else:
            rejected.append(name)

    def stop():
        nonlocal actual_end, pending
        actual_end = pending = None

    def set_queue(enabled):
        nonlocal queue_enabled
        queue_enabled = bool(enabled)

    core.builtin_funcs['llPlaySound'] = play
    core.builtin_funcs['llStopSound'] = stop
    core.builtin_funcs['llSetSoundQueueing'] = set_queue
    await w.start()
    await w.ready()
    assert len(w.library.script.gCatalog) == 20
    core.gSeconds = duration
    core.gRandom = random
    core.gRepeat = 2
    await core.startSet('ABCDEFGHIJKLMNOPQRST', OWNER, 0)
    first_order = core.gOrder
    for tick in range(4800):
        if tick % 4 == 0:
            w.core.now += 0.09
        prev_clip = core.gClip
        was_queued = core.gQueuedClip == prev_clip + 1
        boundary = core.gClipEnd
        await w.tick()
        if was_queued and core.gClip == prev_clip + 1:
            assert abs(core.gClipEnd - (boundary + duration)) < 0.001
        advance()
        if rejected or len(audible) == 240:
            break
    assert not rejected, f'One-slot queue still occupied for {rejected}, random={random}'
    assert len(audible) == 240
    second_order = core.gOrder
    assert (first_order != second_order) == bool(random)
    expected = [name for ref in first_order + second_order for name in parts[titles[ord(ref) - ord('A')]]]
    assert audible == expected
    assert not w.ims


async def reservation_lead():
    w = Pair(['Track_000', 'Track_001', 'Track_002'])
    await w.start()
    await w.ready()
    await w.core.script.startSet('A', OWNER, 0)
    submitted = []
    for _ in range(275):
        before = len(w.core.played)
        await w.tick()
        if len(w.core.played) > before >= 1:
            c = w.core.script
            assert c.gQueuedClip == c.gClip + 1
            submitted.append(c.gClipEnd - w.core.now)
        if len(submitted) == 2:
            break
    assert w.core.played == ['Track_000', 'Track_001', 'Track_002']
    assert len(submitted) == 2 and all(7.75 <= remaining <= 8.0 for remaining in submitted)


async def schedule(lang):
    titles = [f'{i:02d}東京🎵' * 4 for i in range(100)]
    w = Pair([t + '_000' for t in titles], lang)
    await w.start()
    await w.ready()
    c = w.core.script
    async def command(msg):
        w.bus.append((9001, msg, VISITOR))
        await w.drain()
    for msg in ('LEAVE:55','WAIT+','TXT','SEC:5','RELOAD','TEST'):
        await command(msg)
    assert c.gReady and not c.gRandom and not c.gRepeat and c.gVolume == 1
    assert not c.gTesting and c.gHover and c.OPERATOR_LIMIT == 20 and c.gSeconds == 29.5 and c.gCacheWait == 3
    await w.ui.click(VISITOR)
    await w.drain()
    jp = lang == 'ja'
    async def visitor_button(label):
        assert label in w.ui.dialogs[-1][2]
        await w.ui.press(VISITOR, label)
        await w.drain()
    random = '🔀ランダム' if jp else '🔀 Random'
    repeat = '🔁リピート' if jp else '🔁 Repeat'
    await visitor_button(random)
    assert c.gRandom
    await visitor_button(random)
    assert not c.gRandom
    await visitor_button(repeat)
    assert c.gRepeat == 1
    await visitor_button(repeat)
    assert c.gRepeat == 2
    await visitor_button(repeat)
    assert not c.gRepeat
    await visitor_button('🔈️音量ー' if jp else '🔉 Vol-')
    assert abs(c.gVolume - 0.9) < 0.001
    await visitor_button('🔈️音量＋' if jp else '🔊 Vol+')
    assert c.gVolume == 1
    await visitor_button('📋️リスト' if jp else '📋 List')
    await visitor_button('⚙️設定' if jp else '⚙️ Settings')
    assert w.ui.script.gMode == 1 and w.ui.messages[-1][0] == VISITOR
    await w.ui.click(VISITOR)
    await w.drain()
    await w.ui.press(VISITOR,'⏯️')
    await w.drain()
    assert not w.ims
    list_button, im_button = ('📋️リスト', '📥️リストIM') if lang == 'ja' else ('📋 List', '📥 List IM')
    await w.ui.press(VISITOR, list_button)
    await w.drain()
    await w.ui.press(VISITOR, im_button)
    await w.drain()
    assert not w.core.played
    assert track_messages(w.ims) == [(VISITOR, f'{i}. {title}') for i, title in enumerate(titles, 1)]
    heading = 'Mode: Seq.  Songs: 100'
    assert w.ims[0][0] == VISITOR and w.ims[0][1].splitlines()[1] == heading
    assert w.ims[0][1].splitlines()[::2] == [IM_RULE, IM_RULE]
    assert w.ims[-1] == (VISITOR, IM_RULE)
    w.ims.clear()
    assert await w.seed_selection('HBA')
    await command('STOP')
    def play_after_header(av, msg):
        w.ims.append((av, msg))
        if len(w.ims) == 1:
            w.bus.append((9001, 'PLAY', VISITOR))
    w.ui.script.builtin_funcs['llInstantMessage'] = play_after_header
    await w.ui.press(VISITOR, im_button)
    await w.drain()
    assert track_messages(w.ims) == [(VISITOR, f'{i}. {titles[index]}')
                     for i, index in enumerate((7, 1, 0), 1)]
    assert len(w.ims) == 5 and w.ims[-1] == (VISITOR, IM_RULE) and c.gPhase
    assert await w.seed_selection(await c.allRefs())
    w.ims.clear()
    await command('PAUSE')
    await command('PLAY')
    assert not w.ims and c.gPhase
    await command('STOP')
    def memory_drop(av, msg):
        w.ims.append((av, msg))
        w.library.free_memory = 1400
    w.ui.script.builtin_funcs['llInstantMessage'] = memory_drop
    await w.ui.press(VISITOR, im_button)
    await w.drain()
    assert len(w.ims) == 1 and not track_messages(w.ims)
    await command('STOP')
    w.ims.clear()
    w.core.free_memory = 1400
    await command('PLAY')
    assert not w.ims and c.gPhase
    for _ in range(50):
        await w.tick()
        if w.core.played: break
    assert w.core.played == [titles[0] + '_000']
    w.core.nearby = False
    for _ in range(30): await w.tick()
    assert not c.gPhase


async def scan_batches_consecutive_parts():
    sounds = [f'A_{i:03d}.WaV' for i in range(74)]
    sounds += [f'B_{i:03d}' for i in range(75)]
    sounds.append('A_074.WaV')
    w = Pair(sounds)
    w.library.free_memory = 2090
    c = w.library.script
    replace_list = c.builtin_funcs['llListReplaceList']
    collection_writes = []

    def record_replacement(items, values, start, end):
        if c.gScanPhase == 1:
            collection_writes.append(start)
        return replace_list(items, values, start, end)

    c.builtin_funcs['llListReplaceList'] = record_replacement
    await w.start()
    for _ in range(320):
        await w.tick()
        if c.gReady:
            break
    assert c.gReady and not c.gScanFailed
    assert len(c.gCatalog) == 2
    assert [await c.trackTitle(i) for i in range(2)] == ['A', 'B']
    assert [await c.trackParts(i) for i in range(2)] == [75, 75]
    assert collection_writes == [0, 1, 0]


async def low_memory_scan():
    sounds = ['A_000', 'A_001', 'B_000', 'C_000']
    limited = Pair([f'Track{i:03d}_{part:03d}' for i in range(100) for part in range(2)])
    limited.library.free_memory = 1776
    await limited.start()
    for _ in range(450):
        if limited.core.script.gReady: break
        await limited.tick()
    assert limited.core.script.gReady
    assert await limited.core.script.trackCount() == 100
    await limited.ui.click()
    await limited.drain()
    await limited.button('⏯️')
    assert not limited.ims
    await limited.button('📋️リスト')
    await limited.button('📥️リストIM')
    assert len(limited.ims) == 102 and limited.ims[-2:] == [(OWNER, '100. Track099'), (OWNER, IM_RULE)]
    for _ in range(50):
        await limited.tick()
        if limited.core.played: break
    assert limited.core.played == ['Track000_000']

    for phase in (1, 2):
        w = Pair(sounds)
        await w.start()
        c = w.core.script
        catalog = w.library.script
        await w.tick()
        assert len(catalog.gCatalog)
        while catalog.gScanPhase < phase:
            await w.tick()
        w.bus.append((9001, 'PLAY', OWNER))
        await w.drain()
        assert c.gPendingPlay == OWNER
        w.library.free_memory = 1534
        await w.tick()
        assert c.gReady and not catalog.gCatalog and not c.gPhase
        assert c.gPendingPlay != OWNER and not w.core.played
        await c.requestPlay(OWNER)
        assert 'low memory' in w.core.messages[-1][1]
        assert any(f'scan aborted: low memory, phase={phase}' in str(m) for m in w.library.messages)
        w.library.free_memory = 2638
        await w.tick()
        assert c.gScanFailed and not catalog.gCatalog
        w.bus.append((9001, 'RELOAD', OWNER))
        await w.drain()
        await w.ready()
        assert len(catalog.gCatalog) == 3 and not c.gPhase
        assert await catalog.utf8Bytes('ABC音😀') == 10


async def rez_always_resets_scripts():
    w = Pair(['A_000'])
    await w.start()
    await w.ready()
    for free, start_param in [(32000, 0), (1534, 12)]:
        for side in w.scripts:
            actions = []
            side.free_memory = free
            side.script.builtin_funcs['llSetText'] = lambda text, *_: actions.append(('text', text))
            side.script.builtin_funcs['llResetScript'] = lambda: actions.append(('reset',))
            side.script.queue_event('on_rez', [start_param])
            await side.script.execute()
            assert actions == ([('text', ''), ('reset',)] if side != w.library else [('reset',)])
    assert w.core.messages.count('Core reset: rez') == 2


async def startup_hover():
    for core_first in (True, False):
        w = Pair(['A_000'])
        hover = ['メモリ不足 / Low memory']
        for side in (w.core, w.ui):
            side.script.builtin_funcs['llSetText'] = lambda label, *_: hover.append(label)
        first, second = (w.core, w.ui) if core_first else (w.ui, w.core)
        await first.start()
        assert hover == ['メモリ不足 / Low memory', '']
        await second.start()
        await w.library.start()
        await w.drain()
        assert hover[-1].startswith('読込中 / Loading')
        assert all('Low memory' not in label for label in hover[1:])
        if core_first:
            w.core.free_memory = 992
            await w.ready()
            assert hover[-1].splitlines()[0] == 'A'
        else:
            w.library.free_memory = 1534
            await w.tick()
            assert hover[-1].startswith('メモリ不足 / Low memory')


async def late_catalog_messages_are_ignored():
    w = Pair(['A_000', 'B_000'])
    await w.start()
    await w.ready()
    core = w.core.script
    old_scan = core.gScanRequest
    w.bus.append((9001, 'RELOAD', OWNER))
    await w.drain()
    assert core.gScanRequest != old_scan and not core.gReady
    w.bus.append((9006, 'F', old_scan))
    await w.drain()
    assert not core.gReady and not core.gScanFailed
    await w.ready()
    w.bus.append((9006, 'S1|B', old_scan))
    await w.drain()
    assert core.gSetList == '' and await core.trackCount() == 2


async def startup_clears_only_player_keys():
    w = Pair(['A_000'])
    current_keys = [f'SL_Music_Player.song.{bank}{i}' for bank in 'ab' for i in range(100)]
    legacy_keys = [f'{prefix}.{slot}' for prefix in ('SL_Music_Player.song', 'MP_SETLIST')
                   for slot in 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789']
    setting_keys = ['SL_Music_Player.' + key for key in ('index', 'order', 'seconds', 'settings', 'cfg')]
    setting_keys += ['MP_SETLIST', 'MP_SETLIST.index', 'MP_PLAY_ORDER', 'MP_RESERVATION',
                     'SLMP.seconds', 'SLMP.settings', 'SLMP.reserved']
    preserved = {'Other.setting': 'keep', 'SLMP.leave': '32', 'SLMP.leave.backup': '20',
                 'SL_Music_Player.song.a100': 'keep', 'SL_Music_Player.song.a01': 'keep',
                 'MP_SETLIST.index.backup': 'keep'}
    w.core.data.update(dict.fromkeys(current_keys + legacy_keys + setting_keys, 'old'))
    w.core.data.update(preserved)
    await w.start()
    assert w.core.data == preserved and w.reads == ['SLMP.leave']
    assert w.core.script.OPERATOR_LIMIT == 32


async def im_header_symbols():
    w = Pair(['A_000', 'B_000', 'C_000'])
    hover = []
    w.ui.script.builtin_funcs['llSetText'] = lambda label, *_: hover.append(label)
    await w.start()
    await w.ready()
    await w.ui.click()
    await w.drain()
    await w.button('📋️リスト')
    await w.button('全曲')
    for random, repeat, expected in (
        (0, 0, 'Mode: Seq.  Songs: 3'),
        (0, 1, 'Mode: Seq.  Songs: 3  🔁1'),
        (0, 2, 'Mode: Seq.  Songs: 3  🔁全'),
        (1, 1, 'Mode: 🔀  Songs: 3  🔁1'),
        (1, 2, 'Mode: 🔀  Songs: 3  🔁全'),
    ):
        w.core.script.gRandom = random
        w.core.script.gRepeat = repeat
        await w.core.script.pushStatus(1)
        await w.drain()
        assert w.ui.dialogs[-1][1].splitlines()[-1] == hover[-1].splitlines()[-1] == expected
        w.ims.clear()
        await w.button('📥️リストIM')
        assert w.ims[0] == (OWNER, f'{IM_RULE}\n{expected}\n{IM_RULE}')
        assert w.ims[-1] == (OWNER, IM_RULE)


async def setlist_transport():
    w = Pair(['A_000', 'A_001', 'B_000', 'C_000'])
    await w.start()
    await w.ready()
    c = w.core.script

    async def command(message):
        w.bus.append((9001, message, OWNER))
        await w.drain()

    assert await w.seed_selection('CA')
    await command('PREV')
    assert c.gOrder == 'CA' and c.gRunPos == 1 and c.gSelected == 0
    await command('NEXT')
    assert c.gRunPos == 0 and c.gSelected == 2
    w.core.nearby = False
    await command('PREV')
    assert c.gRunPos == 0 and c.gSelected == 2
    w.core.nearby = True
    await command('PAUSE')
    assert await w.seed_selection('B')
    await command('PLAY')
    assert c.gOrder == 'CA' and c.gSelected == 2
    await command('NEXT')
    assert c.gOrder == 'CA' and c.gSelected == 0
    await command('STOP')
    assert not c.gOrder
    await command('NEXT')
    assert c.gOrder == 'B' and c.gSelected == 1
    await command('STOP')
    await command('RSV_CLR')
    await command('NEXT')
    assert c.gSetList == '' and c.gOrder == 'ABC' and c.gSelected == 0


async def rebuild_changed_setlist():
    w = Pair(['A_000', 'A_001', 'B_000', 'C_000'])
    await w.start()
    await w.ready()
    core = w.core.script
    queued = []

    def play(name, volume):
        w.core.played.append(name)
        queued.append(name)

    core.builtin_funcs['llPlaySound'] = play
    core.builtin_funcs['llStopSound'] = queued.clear

    async def command(message, avatar=OWNER):
        w.bus.append((9001, message, avatar))
        await w.drain()

    await command('SEL:0')
    await command('PLAY')
    for _ in range(140):
        await w.tick()
        if core.gQueuedClip == 1:
            break
    assert queued == ['A_000', 'A_001']
    boundary = core.gClipEnd
    await command('SEL:0')
    message = 'リスト保存失敗 現状のリスト再生を継続します。'
    messages_before_failure = len(w.library.messages)
    w.library.fail = True
    await command('SEL:1', VISITOR)
    await command('RSV_CLR', OWNER)
    w.library.fail = False
    assert [entry for entry in w.library.messages[messages_before_failure:] if isinstance(entry, tuple)] == [
        (VISITOR, message), (OWNER, message),
    ]
    assert core.gSetList == core.gOrder == 'A' and core.gClipEnd == boundary
    assert core.gPhase == 3 and core.gClip == 0 and core.gQueuedClip == 1
    assert queued == ['A_000', 'A_001']

    write = w.library.script.builtin_funcs['llLinksetDataWrite']
    writes = []

    def record_write(key, value):
        writes.append(key)
        return write(key, value)

    w.library.script.builtin_funcs['llLinksetDataWrite'] = record_write
    free_memory = w.library.free_memory
    w.library.free_memory = 1400
    await command('RSV_ALL', VISITOR)
    assert not writes
    assert w.library.messages[-2:] == [
        'List setlist save aborted: low memory, free=1400',
        (VISITOR, message),
    ]
    assert core.gSetList == core.gOrder == 'A' and core.gClipEnd == boundary
    w.library.free_memory = free_memory

    await command('SEL:1')
    assert not queued and core.gQueuedClip == -1
    assert core.gClipEnd == core.gNextSoundAt == core.gWarmUntil == 0
    assert core.gOrder == 'B' and core.gRunPos == core.gClip == 0
    for _ in range(40):
        await w.tick()
        if queued:
            break
    assert queued == ['B_000'] and core.gClipEnd > w.core.now

    await command('RSV_TOG:2')
    assert core.gOrder == 'BC' and queued == ['B_000']
    await command('PAUSE')
    w.library.free_memory = 1400
    await command('RSV_CLR')
    w.library.free_memory = free_memory
    assert core.gOrder == 'BAC' and core.gPaused and not queued
    await command('PLAY')
    assert core.gOrder == 'BAC' and core.gSelected == 1
    await command('SEL:2')
    await command('RSV_ALL')
    assert core.gSetList == 'ABC' and core.gOrder == 'CAB' and core.gClipEnd == 0


async def update_the_queue_without_rewinding_a_retained_track():
    w = Pair(['A_000', 'B_000', 'B_001', 'B_002', 'C_000', 'D_000'])
    await w.start()
    await w.ready()
    c = w.core.script
    pending = None
    actual_end = None
    audible = []

    def advance_audio():
        nonlocal pending, actual_end
        if actual_end is None or w.core.now < actual_end:
            return
        if pending is None:
            actual_end = None
            return
        audible.append(pending)
        pending = None
        actual_end += 29.5

    def play(name, volume):
        nonlocal pending, actual_end
        advance_audio()
        w.core.played.append(name)
        if actual_end is None:
            audible.append(name)
            actual_end = w.core.now + 29.5
        else:
            assert pending is None
            pending = name

    def stop():
        nonlocal pending, actual_end
        advance_audio()
        pending = actual_end = None

    c.builtin_funcs['llPlaySound'] = play
    c.builtin_funcs['llStopSound'] = stop

    async def command(message):
        w.bus.append((9001, message, OWNER))
        await w.drain()

    await command('SEL:0')
    await command('RSV_TOG:1')
    await command('RSV_TOG:2')
    await command('PLAY')
    for _ in range(450):
        await w.tick()
        advance_audio()
        if c.gSelected == 1 and c.gClip == 1 and c.gQueuedClip == 2:
            break
    assert w.core.played == ['A_000', 'B_000', 'B_001', 'B_002']
    boundary = c.gClipEnd
    await command('RSV_TOG:2')
    await command('RSV_TOG:3')
    w.bus.append((9006, f'S{c.gEditsApplied}|ABD', c.gScanRequest))
    await w.drain()
    assert c.gOrder == 'ABD' and c.gRunPos == 1
    assert c.gClip == 1 and c.gQueueInvalidated and c.gClipEnd == boundary
    assert pending == 'B_002' and audible[-1] == 'B_001'
    for _ in range(40):
        await w.tick()
        advance_audio()
        if c.gPhase == 2:
            break
    assert pending is None and audible[-1] == 'B_001'
    assert c.gClip == 2 and c.gQueuedClip == -1 and c.gClipEnd == 0
    assert w.ui.script.gQueueUpdating and not c.gQueueInvalidated and c.gQueueRestart
    for _ in range(220):
        await w.tick()
        advance_audio()
        if w.core.played[-1] == 'D_000':
            break
    assert audible == ['A_000', 'B_000', 'B_001', 'B_002', 'D_000']

    await command('STOP')
    await command('SEL:1')
    await command('PLAY')
    for _ in range(140):
        await w.tick()
        if c.gQueuedClip == 1:
            break
    assert c.gQueuedClip == 1
    w.core.now = c.gClipEnd
    await command('RSV_TOG:3')
    submissions = len(w.core.played)
    await w.tick()
    advance_audio()
    assert c.gPhase == 3 and c.gClip == 1 and c.gQueuedClip == -1
    assert len(w.core.played) == submissions and audible[-1] == 'B_001'
    for _ in range(150):
        await w.tick()
        advance_audio()
        if len(w.core.played) > submissions:
            break
    assert w.core.played[submissions:] == ['B_002'] and audible[-1] == 'B_002'
    assert not w.ui.script.gQueueUpdating


async def play_waits_for_the_queue_update():
    w = Pair(['Alpha_000', 'Beta_000', 'Gamma_000'])
    hover = []
    w.ui.script.builtin_funcs['llSetText'] = lambda label, *_: hover.append(label)
    await w.start()
    await w.ready()
    await w.ui.click()
    await w.drain()
    original_send = w.library.script.builtin_funcs['llMessageLinked']
    held = []

    def delay_edit_results(link, number, message, avatar):
        if number == 9006 and message.startswith('S'):
            held.append((number, message, avatar))
        else:
            original_send(link, number, message, avatar)

    w.library.script.builtin_funcs['llMessageLinked'] = delay_edit_results
    w.bus.extend([(9001, 'SEL:1', OWNER), (9001, 'SEL:2', OWNER)])
    await w.drain()
    assert len(held) == 2
    warning = '⚠キュー更新中'
    assert warning in hover[-1] and warning in w.ui.dialogs[-1][1]
    await w.button('⏯️')
    for _ in range(30):
        await w.tick()
    core = w.core.script
    assert core.gPendingPlay == OWNER and not w.core.played
    w.bus.append(held.pop(0))
    await w.drain()
    assert warning in hover[-1] and warning in w.ui.dialogs[-1][1]
    assert core.gSetList == 'B' and not core.gPhase
    w.bus.append(held.pop(0))
    await w.drain()
    assert warning not in hover[-1] and warning not in w.ui.dialogs[-1][1]
    assert core.gSetList == core.gOrder == 'C'
    for _ in range(40):
        await w.tick()
        if w.core.played:
            break
    assert w.core.played == ['Gamma_000']

    await w.button('⏹️')
    w.bus.append((9001, 'SEL:1', OWNER))
    await w.drain()
    await w.button('⏯️')
    await w.button('⏹️')
    w.bus.append(held.pop())
    await w.drain()
    assert not core.gPhase and core.gPendingPlay != OWNER and warning not in hover[-1]
    assert w.core.played == ['Gamma_000']


async def default_setlist_im():
    w = Pair([f'Song{i:03d}_000' for i in range(1, 101)])
    await w.start()
    await w.ready()
    await w.ui.click()
    await w.drain()
    await w.button('📋️リスト')
    await w.button('📥️リストIM')
    assert w.ims[0][1].splitlines()[1] == 'Mode: Seq.  Songs: 100'
    assert track_messages(w.ims) == [(OWNER, f'{i}. Song{i:03d}') for i in range(1, 101)]
    assert w.core.script.gSetList == ''
    await w.button('🔼戻る')
    await w.button('⏯️')
    assert w.core.script.gOrder == w.ui.script.gSetList
    assert w.core.script.gSetList == '' and 'SL_Music_Player.index' not in w.core.data
    await w.button('📋️リスト')
    await w.button('☑予約')
    assert '1. Song001' in w.ui.dialogs[-1][1]
    assert '[1] Song001' not in w.ui.dialogs[-1][1]
    await w.button('2')
    assert '2. [1] Song002' in w.ui.dialogs[-1][1]
    assert w.core.script.gOrder == 'B'
    await w.button('クリア')
    assert w.core.script.gSetList == ''
    assert len(w.core.script.gOrder) == 100
    assert w.core.script.gSelected == 1 and w.core.script.gOrder.startswith('BA')
    empty = Pair([])
    await empty.start()
    await empty.ready()
    await empty.ui.click()
    await empty.drain()
    await empty.button('📋️リスト')
    await empty.button('📥️リストIM')
    assert not empty.ims and '送信できる曲がありません' in empty.ui.messages[-1][1]


async def picker_with_low_core_memory():
    titles = [f'Track|{i:02d}' for i in range(1, 17)]
    w = Pair([title + '_000' for title in titles])
    w.library.free_memory = 2422
    await w.start()
    await w.ready()
    await w.ui.click()
    await w.drain()
    await w.button('📋️リスト')
    await w.button('☑予約')
    assert w.ui.script.gNames == titles[:6]
    assert all(str(i) in w.ui.dialogs[-1][2] for i in range(1, 7))
    await w.button('▶次頁')
    await w.button('2')
    assert w.core.script.gSetList == 'H'
    await w.button('🔼戻る')
    await w.button('🎵単曲')
    assert w.ui.script.gNames == titles[:6]
    await w.button('3')
    assert w.core.script.gSetList == 'C'

    await w.button('📋️リスト')
    w.library.free_memory = 1400
    await w.button('☑予約')
    assert 'メモリ不足で曲一覧を表示できません' in w.ui.dialogs[-1][1]
    assert not any(button.isdigit() for button in w.ui.dialogs[-1][2])


async def tests():
    await picker_with_low_core_memory()
    await default_setlist_im()
    await setlist_transport()
    await rebuild_changed_setlist()
    await update_the_queue_without_rewinding_a_retained_track()
    await play_waits_for_the_queue_update()
    await im_header_symbols()
    await reservation_lead()
    await low_memory_scan()
    await scan_batches_consecutive_parts()
    await rez_always_resets_scripts()
    await startup_hover()
    await late_catalog_messages_are_ignored()
    await startup_clears_only_player_keys()
    w = Pair(['Song_000'])
    w.core.data['SLMP.leave'] = '30'
    await w.start()
    await w.ready()
    c = w.core.script
    assert c.OPERATOR_LIMIT == 30
    for v in ('0', '257', '2x', '1.5'):
        w.bus.append((9001, 'LEAVE:' + v, OWNER))
        await w.drain()
        assert c.OPERATOR_LIMIT == 30
    w.core.nearby = False
    assert not await c.operatorNearby(OWNER)
    for meters in (1, 256, 31):
        w.bus.append((9001, 'LEAVE:' + str(meters), OWNER))
        await w.drain()
        assert c.OPERATOR_LIMIT == meters
    assert await c.operatorNearby(OWNER)
    w.bus.append((9001, 'PLAY', OWNER))
    await w.drain()
    c.builtin_funcs['llGetObjectDetails'] = lambda *_: []
    await w.tick()
    assert not w.ims and not c.gPhase and not w.core.played
    for random in (0, 1):
        for startup_delay in (0.25, 0.5, 0.75, 1.0):
            await repeat_with_delayed_sound_queue(random, startup_delay)
    for lang in ('ja', 'en'):
        await schedule(lang)
        await individual_repeat(lang)
        await reserved_random(lang)
        await now_playing_title(lang)
        await now_playing_title(lang, 'v0.9.7.1')
        await full_selection_titles(lang)
    titles = ['NONE','曲|02'] + [f'Track{i}' for i in range(2,20)]
    sounds = [f'{title}_{p:03d}.WaV' for title in titles for p in range(6)]
    # Two independent regressions in the original files.
    for inventory in ([f'Test_{i:03d}' for i in range(61)], ['曲_001.WAV']):
        old = Pair(inventory, prior=True)
        await old.start()
        await old.ready()
        assert not old.core.script.gCatalog
    for lang in ('ja','en'):
        w = Pair(sounds,lang)
        hover = []
        textboxes = []
        w.ui.script.builtin_funcs['llSetText'] = lambda label, color, alpha: hover.append(label)
        w.ui.script.builtin_funcs['llTextBox'] = lambda *args: textboxes.append(args)
        await w.start()
        assert w.core.data == {'Other.setting':'keep'} and w.reads == ['SLMP.leave']
        await w.ui.click()
        await w.drain()
        jp = lang == 'ja'
        transport = ['⏹️', '⏸️', '⏯️', '⏮️', '⏭️']
        main = (['🔁リピート','🔀ランダム','❌️閉じる','🔈️音量＋','🔈️音量ー','📖取説','⏮️','⏭️','📋️リスト']
                if jp else ['🔁 Repeat','🔀 Random','Close','🔊 Vol+','🔉 Vol-','📖 Guide','⏮️','⏭️','📋 List']) + transport[:3]
        menu = (['クリア','🔼戻る','❌️閉じる','📖取説','ライセンス','📥️リストIM','全曲','🎵単曲','☑予約','⚙️設定']
                if jp else ['Clear','Back','Close','📖 Guide','License','📥 List IM','All','🎵 Single','☑ Queue','⚙️ Settings'])
        settings = (['再読込', '離脱距離', 'テスト', '秒数', '待機-', '待機+', '表示', '🔼戻る', '❌️閉じる']
                    if jp else ['Reload', 'Leave', 'Test', 'Sec', 'Wait-', 'Wait+', 'Text', 'Back', 'Close'])
        assert w.ui.dialogs[-1][1].splitlines()[0] == '⏳ ' + w.ui.script.gInfo
        assert w.ui.dialogs[-1][1].splitlines()[1] == 'P0 C1 V100% R:20m'
        assert w.ui.dialogs[-1][2] == main
        assert '🔀' not in w.ui.dialogs[-1][1]
        await w.button(main[8])
        await w.button(menu[9])
        assert w.ui.dialogs[-1][2] == settings
        profiles = []
        w.core.script.builtin_funcs['llScriptProfiler'] = profiles.append
        w.core.script.builtin_funcs['llGetSPMaxMemory'] = lambda: 40000
        await w.button(settings[2])
        assert w.core.script.gTesting and profiles[-1]
        dialog_count = len(w.ui.dialogs)
        await w.button(settings[1])
        assert w.ui.script.gMode == 5 and textboxes
        textboxes.clear()
        await w.ui.press(OWNER, '32')
        await w.drain()
        assert w.core.data['SLMP.leave'] == '32' and '32m' in w.ui.dialogs[-1][1]
        assert len(w.ui.dialogs) == dialog_count + 1
        assert w.ui.dialogs[-1][1].splitlines()[2] == hover[-1].splitlines()[1] == 'P0 C1 V100% R:20m'
        await w.button(settings[7])
        assert w.ui.dialogs[-1][2] == menu
        await w.button(menu[1])
        assert w.ui.dialogs[-1][2] == main
        urls = []
        w.ui.script.builtin_funcs['llLoadURL'] = lambda avatar, message, url: urls.append((avatar, message, url))
        await w.button(main[5])
        assert len(urls) == 1
        urls.clear()
        await w.ui.click()
        await w.drain()
        await w.button(main[8])
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1]
        assert w.ui.dialogs[-1][2] == menu
        assert w.ui.dialogs[-1][1].splitlines()[-1] == hover[-1].splitlines()[-1] == 'Mode: Seq.  Songs: 0'
        ui = w.ui.script
        w.ui.language = 'ja-JP' if jp else 'fr-FR'
        card = 'license-jp' if jp else 'license-en'
        other_card = 'license-en' if jp else 'license-jp'
        ui.builtin_funcs['llGetInventoryType'] = lambda name: 7 if name in (other_card, 'license') else -1
        await w.button(menu[4])
        assert w.ui.messages[-1] == (OWNER, '-')
        sent = []
        ui.builtin_funcs['llInstantMessage'] = lambda av, msg: sent.append((av, msg))
        ui.builtin_funcs['llGetInventoryType'] = lambda name: 7 if name in (card, other_card) else -1
        reads = []
        ui.builtin_funcs['llGetNotecardLine'] = lambda name, line: reads.append((name, line)) or OWNER
        start = len(w.ui.messages)
        await w.button(menu[4])
        w.ui.language = 'fr-FR' if jp else 'ja-JP'
        lines = (REPO / 'notecards' / f'{card}.txt').read_text(encoding='utf-8').splitlines()
        for line in [*lines, '\n\n\n']:
            ui.queue_event('dataserver', [OWNER, line])
            await ui.execute()
        assert reads == [(card, i) for i in range(len(lines) + 1)]
        assert w.ui.messages[start:] == [(OWNER, line) for line in lines if line]
        w.ui.language = lang
        await w.button('📖取説' if jp else '📖 Guide')
        prompt = 'SL Music Playerの取扱説明書を開きますか？' if jp else 'Open the SL Music Player user guide?'
        assert urls == [(OWNER, prompt, 'https://kawaiikagari.github.io/SL_Music_Player/')]
        assert w.core.script.gPhase == 0 and w.ui.script.gMode == 1
        await w.button('🎵単曲' if jp else '🎵 Single')
        await w.ready()
        assert len(w.library.script.gCatalog) == 20
        assert w.reads == ['SLMP.leave']
        assert w.ui.script.gPages == 4 and w.ui.script.gNames[:2] == titles[:2]
        assert len(w.ui.script.gSetList) == 20 and w.core.script.gSetList == ''
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1]
        assert w.ui.dialogs[-1][2] == (['クリア','📥️リストIM','❌️閉じる','◀前頁','🔼戻る','▶次頁'] if jp else
                                          ['Clear','📥 List IM','Close','◀ Prev','Back','▶ Next']) + list('456123')
        await w.button(menu[1])
        assert w.ui.dialogs[-1][2] == menu
        await w.button(menu[5])
        assert len(sent) == 22 and sent[-1] == (OWNER, IM_RULE)
        assert sent[0][1].splitlines()[1] == "Mode: Seq.  Songs: 20"
        assert track_messages(sent) == [(OWNER, f'{i}. {title}') for i, title in enumerate(titles, 1)]
        sent.clear()
        await w.button(menu[7])
        await w.button('2')
        assert not w.core.script.gPhase
        await w.button('⏯️')
        assert w.core.script.gSelected == 1 and w.core.script.gPhase == 1
        assert '01|曲|02|005' in w.core.data.values()
        for _ in range(50):
            await w.tick()
            if w.core.played: break
        assert not sent and w.core.script.gTesting
        assert w.core.played == ['曲|02_000.WaV']
        assert w.ui.script.gInfo == '曲|02'
        assert w.ui.dialogs[-1][1].startswith('▶️ 曲|02')
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1] == 'P3 C1 V100% R:20m'
        dialog_count = len(w.ui.dialogs)
        await w.button(main[4])
        assert len(w.ui.dialogs) == dialog_count + 1
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1] == 'P3 C1 V90% R:20m'
        await w.button(main[10])
        assert w.core.script.gPaused
        assert w.ui.dialogs[-1][1].startswith('⏸️ 曲|02')
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1]
        await w.button(main[11])
        assert w.ui.dialogs[-1][1].startswith('⏳ 曲|02')
        for _ in range(50):
            await w.tick()
            if len(w.core.played) == 2: break
        assert w.core.played == ['曲|02_000.WaV', '曲|02_000.WaV']
        for _ in range(140):
            await w.tick()
            if w.core.script.gClip == 1:
                break
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1] == 'P3 C2 V90% R:20m'
        dialog_count = len(w.ui.dialogs)
        await w.core.script.pushStatus(1)
        await w.drain()
        assert len(w.ui.dialogs) == dialog_count

        await w.button(main[8])
        await w.button('☑予約' if jp else '☑ Queue')
        await w.button(menu[5])
        assert sent[-2:] == [(OWNER, '1. 曲|02'), (OWNER, IM_RULE)]
        page_buttons = w.ui.dialogs[-1][2]
        w.core.now = w.core.script.gClipEnd
        await w.tick()
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1] == 'P3 C3 V90% R:20m'
        assert w.ui.dialogs[-1][2] == page_buttons
        await w.button('🔼戻る' if jp else 'Back')
        await w.button(settings[7])
        await w.button(main[9])
        assert w.core.script.gPhase == 0
        assert w.ui.dialogs[-1][1].startswith('⏹️ 曲|02')
        await w.button(main[8])
        await w.button(menu[9])
        await w.button(settings[6])
        assert hover[-1] == '' and 'P0 C1 V90% R:20m' in w.ui.dialogs[-1][1]
        await w.button(settings[2])
        assert not w.core.script.gTesting and profiles[-1] == 0
        await w.button(settings[3])
        assert len(textboxes) == 1
        dialog_count = len(w.ui.dialogs)
        w.core.script.OPERATOR_LIMIT = 95.0
        await w.core.script.pushStatus(1)
        await w.drain()
        assert len(w.ui.dialogs) == dialog_count and w.ui.script.gMode == 3
        await w.ui.press(OWNER, '15')
        await w.drain()
        assert 'P0 C1 V90% R:20m' in w.ui.dialogs[-1][1]
        await w.button(settings[8])
        dialog_count = len(w.ui.dialogs)
        w.core.script.OPERATOR_LIMIT = 90.0
        await w.core.script.pushStatus(1)
        await w.drain()
        assert len(w.ui.dialogs) == dialog_count
    w = Pair(['Bad_000','Bad_002','Valid_001.WAV'] + [f'S{i}_000' for i in range(18)])
    await w.start()
    await w.ready()
    assert await w.library.script.trackIndex('Bad') == -1
    assert await w.library.script.trackIndex('Valid') >= 0
    assert len(w.library.script.gCatalog) == 19
    titles = [f'Song{i:02d}' for i in range(1, 102)]
    w = Pair([title + '_000' for title in titles])
    await w.start()
    await w.ready()
    core = w.core.script
    assert len(w.library.script.gCatalog) == 100 and w.library.script.gScanOverflow
    await w.ui.click()
    await w.drain()
    await w.button('📋️リスト')
    await w.button('全曲')
    assert len(set(core.gSetList)) == 100
    assert '100|Song100|000' in w.core.data.values()
    saved_refs = core.gSetList
    w.bus.append((9001, 'RELOAD', OWNER))
    await w.drain()
    await w.ready()
    assert core.gSetList == saved_refs
    await w.button('🎵単曲')
    await w.button('◀前頁')
    assert w.ui.script.gPages == 17 and '[100] Song100' in w.ui.dialogs[-1][1]
    await w.button('4')
    assert not w.core.script.gPhase
    await w.button('⏯️')
    for _ in range(50):
        await w.tick()
        if w.core.played: break
    assert w.core.played == ['Song100_000']
    w = Pair(['Alpha_000', 'Beta_000', 'Gamma_000'])
    await w.start()
    await w.ready()
    w.core.script.gRandom = 1
    w.core.script.gRepeat = 2
    await w.core.script.startSet('ABC', OWNER, 0)
    assert sorted(w.core.script.gOrder) == list('ABC')
    await w.seed_selection('B')
    w.core.script.gRunPos = 2
    last = 'ABC'.index(w.core.script.gOrder[2])
    await w.core.script.playRunPosition(2, 0, 0)
    for _ in range(40):
        await w.tick()
        if w.core.script.gNextFirst >= 0 and w.core.script.gPhase == 3: break
    assert w.core.script.gPhase == 3
    first = w.core.script.gNextFirst
    assert first >= 0 and first != last
    assert w.core.sounds[first] in w.core.preloaded
    w.core.now = w.core.script.gClipEnd + 2
    await w.tick()
    assert w.core.script.gSelected == first
    assert w.core.script.gWarmIndex == 1
    assert sorted(w.core.script.gOrder) == list('ABC') and w.core.script.gSetList == 'B'
    w.library.fail = True
    assert not await w.seed_selection('CA')
    assert w.core.script.gSetList == 'B'
    print('v0.9.57 passed schedule, permissions, explicit start, delayed one-slot audio queue, two full 20-track rounds in sequential and random order, bilingual live dialogs, complete selection titles, and low-memory scan abort and reload.')
    print('v0.9.57 and v0.9.7.1 passed bilingual playback title and UTF-8 byte limit checks.')

asyncio.run(tests())
