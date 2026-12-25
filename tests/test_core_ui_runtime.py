"""Exercise both complete scripts with linked messages and mocked simulator services."""
import asyncio
from test_touch_runtime import OWNER, VISITOR, REPO, World

class Pair:
    def __init__(self, sounds, language='ja', prior=False, version=None):
        def make(name):
            file = f'SL_Music_Player_{name}.lsl'
            if prior:
                file = 'archive/' + file.replace('.lsl', '_before_beta13.lsl')
            if version:
                file = 'archive/' + file.replace('.lsl', f'_{version}.lsl')
            return World((REPO / file).read_bytes(), sounds=sounds, language=language)
        self.core, self.ui = make('Core'), make('UI')
        self.ims = []
        self.core.script.builtin_funcs['llInstantMessage'] = lambda av, msg: self.ims.append((av,msg))
        self.bus = []
        self.reads = []
        self.core.data.update({'SL_Music_Player.cfg': 'junk'*4000, 'Other.setting': 'keep'})
        for side in (self.core, self.ui):
            b = side.script.builtin_funcs
            b['llGetLinkNumber'] = lambda: 1
            b['llGetInventoryType'] = lambda name: 1 if name in sounds else -1
            b['llMessageLinked'] = lambda link, num, msg, who: self.bus.append((num,msg,who))
        b = self.core.script.builtin_funcs
        b['llLinksetDataRead'] = lambda k: self.reads.append(k) or self.core.data.get(k, '')
        b['llLinksetDataDelete'] = lambda k: 0 if self.core.data.pop(k,None) is not None else 4

    async def drain(self):
        for _ in range(100):
            if not self.bus:
                return
            num, msg, who = self.bus.pop(0)
            for side in (self.core, self.ui):
                side.script.queue_event('link_message', [1,num,msg,who])
                await side.script.execute()
        raise AssertionError('link message loop')

    async def start(self):
        await self.ui.start()
        await self.core.start()
        await self.drain()

    async def tick(self):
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
    unavailable = '— ランダム' if jp else '— Random'
    repeat = '🔁リピート' if jp else '🔁 Repeat'
    await w.button(random)
    assert core.gRandom and random in w.ui.dialogs[-1][1]
    await w.button(random)
    assert not core.gRandom and random not in w.ui.dialogs[-1][1]
    await w.button(random)
    assert core.gRandom
    await w.button(repeat)
    assert core.gRepeat == 1
    assert ('🔂一曲' if jp else '🔂 1-Track') in w.ui.dialogs[-1][1]
    await w.button('📋️リスト' if jp else '📋 List')
    await w.button('🎵単曲' if jp else '🎵 Single')
    await w.button('2')
    assert not core.gPhase and core.gSetList == 'B'
    await w.button('⏯️')
    assert core.gSetList == 'B' and not core.gRandom and not core.gRunRandom
    assert w.ui.dialogs[-1][2][1] == unavailable
    await w.button(unavailable)
    assert not core.gRandom and w.ui.dialogs[-1][2][1] == unavailable

    for _ in range(325):
        await w.tick()
        if len(w.core.played) >= 3:
            break
    assert w.core.played == ['Beta_000', 'Beta_001', 'Beta_000']
    assert core.gSelected == 1 and core.gOrder == 'B'
    assert len(w.ims) == 1 and w.ims[0][1].splitlines()[2] == ('リピート：1曲' if jp else 'Repeat: One')

    await w.button(repeat)
    assert ('🔁全曲' if jp else '🔁 All') in w.ui.dialogs[-1][1]
    for _ in range(325):
        await w.tick()
        if len(w.core.played) >= 5:
            break
    assert w.core.played == ['Beta_000', 'Beta_001', 'Beta_000', 'Beta_001', 'Beta_000']

    await w.button(repeat)
    assert ('リピート: オフ' if jp else 'Repeat: Off') in w.ui.dialogs[-1][1]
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
    assert w.ui.dialogs[-1][2][1] == unavailable
    await w.button('📋️リスト' if jp else '📋 List')
    await w.button('☑予約' if jp else '☑ Queue')
    await w.button('3')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button('🔼戻る' if jp else 'Back')
    assert core.gSetList == 'BAC' and not core.gRandom
    assert w.ui.dialogs[-1][2][1] == random
    await w.button(random)
    assert core.gRandom and random in w.ui.dialogs[-1][1]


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
    assert w.ui.dialogs[-1][2][1] == ('— ランダム' if jp else '— Random')
    assert random not in w.ui.dialogs[-1][1]
    await w.button(menus)
    await w.button(tracks)
    await w.button('3')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button(back)
    assert w.core.script.gSetList == 'AC'
    assert w.ui.dialogs[-1][2][1] == ('— ランダム' if jp else '— Random')
    await w.button(menus)
    await w.button(tracks)
    await w.button('4')
    await w.button('🔼戻る' if jp else 'Back')
    await w.button(back)
    assert w.core.script.gSetList == 'ACD'
    assert random in w.ui.dialogs[-1][1], w.ui.dialogs[-1][1]
    await w.button('⏯️')
    assert w.core.script.gOrder == 'CDA'
    assert w.ims[-1][1].splitlines()[1] == ('再生方式：ランダム' if jp else 'Mode: Random')
    assert w.ims[-1][1].splitlines()[5:] == ['1. C','2. D','3. A']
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
    assert w.core.script.gOrder == 'AC'
    assert not w.core.script.gRandom and not w.core.script.gRunRandom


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
        core.builtin_funcs['llSetText'] = lambda label, color, alpha: hover.append(label)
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
    reads = w.core.inventory_reads
    await w.button(select)
    assert w.core.inventory_reads - reads == 4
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


async def repeat_with_delayed_sound_queue(random):
    titles = [f'Track{i:02d}' for i in range(20)]
    parts = {title: [f'{title}_{part:03d}.WaV' for part in range(i % 2, i % 2 + 6)]
             for i, title in enumerate(titles)}
    w = Pair([name for clips in parts.values() for name in clips])
    core = w.core.script
    duration = 2.0
    actual_end = None
    pending = None
    queue_enabled = False
    first_request = True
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
        nonlocal actual_end, pending, first_request
        advance()
        w.core.played.append(name)
        if first_request:
            assert not queue_enabled, f'Queue enabled before requesting {name}'
            first_request = False
        else:
            assert queue_enabled, f'Queue not enabled for subsequent part {name}'
        if actual_end is None:
            audible.append(name)
            actual_end = w.core.now + duration + 0.75
        elif pending is None:
            pending = name
        else:
            rejected.append(name)

    def stop():
        nonlocal actual_end, pending, first_request
        actual_end = pending = None
        first_request = True

    def set_queue(enabled):
        nonlocal queue_enabled
        queue_enabled = bool(enabled)

    core.builtin_funcs['llPlaySound'] = play
    core.builtin_funcs['llStopSound'] = stop
    core.builtin_funcs['llSetSoundQueueing'] = set_queue
    await w.start()
    await w.ready()
    assert len(core.gCatalog) == 20
    core.gSeconds = duration
    core.gRandom = random
    core.gRepeat = 2
    await core.startSet('ABCDEFGHIJKLMNOPQRST', OWNER)
    first_order = core.gOrder
    for _ in range(4800):
        await w.tick()
        advance()
        if rejected or len(audible) == 240:
            break
    assert not rejected, f'One-slot queue still occupied for {rejected}, random={random}'
    assert len(audible) == 240
    second_order = core.gOrder
    assert (first_order != second_order) == bool(random)
    expected = [name for ref in first_order + second_order for name in parts[titles[ord(ref) - ord('A')]]]
    assert audible == expected
    assert len(w.ims) == 1 and w.ims[0][0] == OWNER
    assert w.ims[0][1].splitlines()[2] == "リピート：全曲"
    assert w.ims[0][1].splitlines()[5:] == [
        f'{i}. {titles[ord(ref)-65]}' for i, ref in enumerate(first_order, 1)]


async def schedule(lang):
    titles = [f'{i:02d}東京🎵' * 4 for i in range(99)]
    w = Pair([t + '_000' for t in titles], lang)
    await w.start()
    await w.ready()
    c = w.core.script
    async def command(msg):
        w.bus.append((9001, msg, VISITOR))
        await w.drain()
    for msg in ('RAND','REP','VOL-','LEAVE:55','WAIT+','TXT','SEC:5','RELOAD'):
        await command(msg)
    assert c.gReady and not c.gRandom and not c.gRepeat and c.gVolume == 1
    assert c.gHover and c.OPERATOR_LIMIT == 20 and c.gSeconds == 29.5 and c.gCacheWait == 3
    await w.ui.click(VISITOR)
    await w.drain()
    await w.ui.press(VISITOR,'⏯️')
    await w.drain()
    assert len(w.ims) > 1 and not w.core.played
    assert all(av == VISITOR and len(m.encode()) <= 900 for av,m in w.ims)
    lines = '\n'.join(m for _,m in w.ims).splitlines()
    assert lines[:5] == (['【演奏予定リスト】','再生方式：順次','リピート：なし','予約曲数：99曲','']
                        if lang == 'ja' else ['Playback schedule','Mode: Sequential','Repeat: Off','Tracks: 99',''])
    assert lines[5:] == [f'{i}. {t}' for i,t in enumerate(titles,1)]
    w.ims.clear()
    await command('PAUSE')
    await command('PLAY')
    assert not w.ims and c.gPhase
    await command('STOP')
    def memory_drop(av, msg):
        w.ims.append((av, msg))
        w.core.free_memory = 5000
    c.builtin_funcs['llInstantMessage'] = memory_drop
    await command('PLAY')
    assert len(w.ims) == 1 and c.gPhase
    await command('STOP')
    w.ims.clear()
    w.core.free_memory = 6000
    await command('PLAY')
    assert not w.ims and c.gPhase
    for _ in range(50):
        await w.tick()
        if w.core.played: break
    assert w.core.played == [titles[0] + '_000']
    w.core.nearby = False
    for _ in range(30): await w.tick()
    assert not c.gPhase


async def tests():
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
    def depart(*args):
        w.ims.append(args)
        c.builtin_funcs['llGetObjectDetails'] = lambda *_: []
    c.builtin_funcs['llInstantMessage'] = depart
    w.bus.append((9001, 'PLAY', OWNER))
    await w.drain()
    assert w.ims and not c.gPhase and not w.core.played
    for random in (0, 1):
        await repeat_with_delayed_sound_queue(random)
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
        w.core.script.builtin_funcs['llSetText'] = lambda label, color, alpha: hover.append(label)
        w.ui.script.builtin_funcs['llTextBox'] = lambda *args: textboxes.append(args)
        await w.start()
        assert w.core.data == {'Other.setting':'keep'} and w.reads == ['SLMP.leave']
        await w.ui.click()
        await w.drain()
        jp = lang == 'ja'
        transport = ['⏹️', '⏸️', '⏯️', '⏮️', '⏭️']
        main = (['🔁リピート','— ランダム','❌️閉じる','🔈️音量＋','🔈️音量ー','📖取説','⏮️','⏭️','📋️リスト']
                if jp else ['🔁 Repeat','— Random','Close','🔊 Vol+','🔉 Vol-','📖 Guide','⏮️','⏭️','📋 List']) + transport[:3]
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
        await w.button(menu[4])
        assert w.ui.messages[-1] == (OWNER, '-')
        ui = w.ui.script
        sent = []
        ui.builtin_funcs['llInstantMessage'] = lambda av, msg: sent.append((av, msg))
        ui.builtin_funcs['llGetInventoryType'] = lambda name: 7 if name == 'license' else -1
        ui.builtin_funcs['llGetNotecardLine'] = lambda name, line: OWNER
        await w.button(menu[4])
        for line in ('Voice A', 'Voice B', '\n\n\n'):
            ui.queue_event('dataserver', [OWNER, line])
            await ui.execute()
        assert w.ui.messages[-2:] == [(OWNER, 'Voice A'), (OWNER, 'Voice B')]
        await w.button('📖取説' if jp else '📖 Guide')
        prompt = 'SL Music Playerの取扱説明書を開きますか？' if jp else 'Open the SL Music Player user guide?'
        assert urls == [(OWNER, prompt, 'https://kawaiikagari.github.io/SL_Music_Player/')]
        assert w.core.script.gPhase == 0 and w.ui.script.gMode == 1
        await w.button('🎵単曲' if jp else '🎵 Single')
        await w.ready()
        assert len(w.core.script.gCatalog) == 20
        assert w.reads == ['SLMP.leave']
        assert w.ui.script.gPages == 4 and w.ui.script.gNames[:2] == titles[:2]
        assert w.ui.script.gSetList == ''
        assert w.ui.dialogs[-1][1].splitlines()[1] == hover[-1].splitlines()[1]
        assert w.ui.dialogs[-1][2] == (['クリア','📥️リストIM','❌️閉じる','◀前頁','🔼戻る','▶次頁'] if jp else
                                          ['Clear','📥 List IM','Close','◀ Prev','Back','▶ Next']) + list('456123')
        await w.button(menu[1])
        assert w.ui.dialogs[-1][2] == menu
        await w.button(menu[5])
        assert sent[-1] == (OWNER, ('【予約リスト】' if jp else 'Queue') + '\n-')
        await w.button(menu[7])
        await w.button('2')
        assert not w.core.script.gPhase
        await w.button('⏯️')
        assert w.core.script.gSelected == 1 and w.core.script.gPhase == 1
        assert '01|曲|02|005' in w.core.data.values()
        for _ in range(50):
            await w.tick()
            if w.core.played: break
        assert w.ims and w.core.script.gTesting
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
        assert sent[-1][0] == OWNER and sent[-1][1].endswith('1. 曲|02')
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
    w = Pair(['Bad_000','Bad_002','Valid_001.WAV'] + [f'S{i}_000' for i in range(21)])
    await w.start()
    await w.ready()
    assert await w.core.script.trackIndex('Bad') == -1
    assert await w.core.script.trackIndex('Valid') >= 0
    assert len(w.core.script.gCatalog) == 22
    titles = [f'Song{i:02d}' for i in range(1, 101)]
    w = Pair([title + '_000' for title in titles])
    await w.start()
    await w.ready()
    core = w.core.script
    assert len(core.gCatalog) == 99 and core.gScanOverflow
    await w.ui.click()
    await w.drain()
    await w.button('📋️リスト')
    await w.button('全曲')
    assert len(set(core.gSetList)) == 99
    assert '99|Song99|000' in w.core.data.values()
    await w.button('🎵単曲')
    await w.button('◀前頁')
    assert w.ui.script.gPages == 17 and '[99] Song99' in w.ui.dialogs[-1][1]
    await w.button('3')
    assert not w.core.script.gPhase
    await w.button('⏯️')
    for _ in range(50):
        await w.tick()
        if w.core.played: break
    assert w.core.played == ['Song99_000']
    w = Pair(['Alpha_000', 'Beta_000', 'Gamma_000'])
    await w.start()
    await w.ready()
    w.core.script.gRandom = 1
    w.core.script.gRepeat = 2
    await w.core.script.startSet('ABC', OWNER)
    assert sorted(w.core.script.gOrder) == list('ABC')
    await w.core.script.saveSetList('B')
    w.core.script.gRunPos = 2
    last = 'ABC'.index(w.core.script.gOrder[2])
    await w.core.script.prepareSong(last,0)
    for _ in range(40):
        await w.tick()
        if w.core.script.gNextFirst >= 0: break
    first = w.core.script.gNextFirst
    assert first >= 0 and first != last
    assert w.core.preloaded[-1] == w.core.sounds[first]
    w.core.now = w.core.script.gClipEnd + 2
    await w.tick()
    assert w.core.script.gSelected == first and w.core.script.gWarmIndex == 1
    assert sorted(w.core.script.gOrder) == list('ABC') and w.core.script.gSetList == 'B'
    w.core.fail = True
    assert not await w.core.script.saveSetList('CA')
    assert w.core.script.gSetList == 'B'
    print('v0.9.23 passed schedule, permissions, explicit start, delayed one-slot audio queue, two full 20-track rounds in sequential and random order, bilingual live dialogs, complete selection titles, and existing scan checks.')
    print('v0.9.23 and v0.9.7.1 passed bilingual playback title and UTF-8 byte limit checks.')

asyncio.run(tests())
