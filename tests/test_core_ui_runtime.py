"""Exercise both complete scripts with linked messages and mocked simulator services."""
import asyncio
from test_touch_runtime import OWNER, REPO, World

class Pair:
    def __init__(self, sounds, language='ja', prior=False):
        def make(name):
            file = f'SL_Music_Player_{name}.lsl'
            if prior:
                file = 'archive/' + file.replace('.lsl', '_before_beta13.lsl')
            return World((REPO / file).read_bytes(), sounds=sounds, language=language)
        self.core, self.ui = make('Core'), make('UI')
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
    repeat = '🔁 リピート' if jp else '🔁 Repeat'
    await w.button(random)
    assert core.gRandom and random in w.ui.dialogs[-1][1]
    await w.button(random)
    assert not core.gRandom and random not in w.ui.dialogs[-1][1]
    await w.button(random)
    assert core.gRandom
    await w.button(repeat)
    assert core.gRepeat == 1
    assert ('🔂一曲' if jp else '🔂 1-Track') in w.ui.dialogs[-1][1]
    await w.button('📋 リスト・取説' if jp else '📋 List & Guide')
    await w.button('🎵 単曲' if jp else '🎵 Single')
    await w.button('個別設定' if jp else 'TrackCfg')
    await w.button('2')
    assert core.gSetList == 'B' and not core.gRandom and not core.gRunRandom
    assert w.ui.dialogs[-1][2][10] == unavailable
    await w.button(unavailable)
    assert not core.gRandom and w.ui.dialogs[-1][2][10] == unavailable

    for _ in range(325):
        await w.tick()
        if len(w.core.played) >= 3:
            break
    assert w.core.played == ['Beta_000', 'Beta_001', 'Beta_000']
    assert core.gSelected == 1 and core.gOrder == 'B'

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
    await w.button('📋 リスト・取説' if jp else '📋 List & Guide')
    await w.button('📋 予約' if jp else '📋 Queue')
    await w.button('個別設定' if jp else 'TrackCfg')
    await w.button('1')
    await w.button('戻る' if jp else 'Back')
    await w.button('戻る' if jp else 'Back')
    assert core.gSetList == 'BA' and not core.gRandom
    assert w.ui.dialogs[-1][2][10] == unavailable
    await w.button('📋 リスト・取説' if jp else '📋 List & Guide')
    await w.button('個別設定' if jp else 'TrackCfg')
    await w.button('3')
    await w.button('戻る' if jp else 'Back')
    await w.button('戻る' if jp else 'Back')
    assert core.gSetList == 'BAC' and not core.gRandom
    assert w.ui.dialogs[-1][2][10] == random
    await w.button(random)
    assert core.gRandom and random in w.ui.dialogs[-1][1]


async def reserved_random(lang):
    w = Pair(['A_000', 'B_000', 'C_000', 'D_000'], lang)
    jp = lang == 'ja'
    random = '🔀ランダム' if jp else '🔀 Random'
    menus = '📋 リスト・取説' if jp else '📋 List & Guide'
    tracks = '個別設定' if jp else 'TrackCfg'
    back = '戻る' if jp else 'Back'
    await w.start()
    await w.ready()
    await w.ui.click()
    await w.drain()
    await w.button(random)
    await w.button(menus)
    await w.button('📋 予約' if jp else '📋 Queue')
    await w.button(tracks)
    await w.button('1')
    await w.button(back)
    await w.button(back)
    assert w.ui.dialogs[-1][2][10] == ('— ランダム' if jp else '— Random')
    assert random not in w.ui.dialogs[-1][1]
    await w.button(menus)
    await w.button(tracks)
    await w.button('3')
    await w.button(back)
    await w.button(back)
    assert w.core.script.gSetList == 'AC'
    assert w.ui.dialogs[-1][2][10] == ('— ランダム' if jp else '— Random')
    await w.button(menus)
    await w.button(tracks)
    await w.button('4')
    await w.button(back)
    await w.button(back)
    assert w.core.script.gSetList == 'ACD'
    assert random in w.ui.dialogs[-1][1], w.ui.dialogs[-1][1]
    await w.button('⏯️')
    assert w.core.script.gOrder == 'CDA'
    for _ in range(450):
        await w.tick()
        if w.core.played and w.core.script.gPhase == 0:
            break
    assert w.core.played == ['C_000', 'D_000', 'A_000']
    assert w.core.script.gSetList == 'ACD'

    await w.button(menus)
    await w.button(tracks)
    await w.button('4')
    await w.button(back)
    await w.button(back)
    assert w.core.script.gSetList == 'AC' and w.core.script.gRandom
    await w.button('⏯️')
    assert w.core.script.gOrder == 'AC'
    assert not w.core.script.gRandom and not w.core.script.gRunRandom


async def tests():
    for lang in ('ja', 'en'):
        await individual_repeat(lang)
        await reserved_random(lang)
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
        await w.start()
        assert w.core.data == {'Other.setting':'keep'} and not w.reads
        await w.ui.click()
        await w.drain()
        jp = lang == 'ja'
        transport = ['⏹️', '⏸️', '⏯️', '⏮️', '⏭️']
        main = transport + (['📋 リスト・取説', '🔉 音量-', '🔊 音量+', '⚙️ 設定', '🔁 リピート', '— ランダム', '閉じる']
                            if jp else ['📋 List & Guide', '🔉 Vol-', '🔊 Vol+', '⚙️ Settings', '🔁 Repeat', '— Random', 'Close'])
        settings = (['再読込', '範囲-', '範囲+', '秒数', '待機-', '待機+', '表示', '戻る', '閉じる']
                    if jp else ['Reload', 'Range-', 'Range+', 'Sec', 'Wait-', 'Wait+', 'Text', 'Back', 'Close'])
        assert w.ui.dialogs[-1][1].splitlines()[0] == '⏳ ' + w.ui.script.gInfo
        assert w.ui.dialogs[-1][2] == main
        assert '🔀' not in w.ui.dialogs[-1][1]
        await w.button(main[8])
        assert w.ui.dialogs[-1][2] == settings
        await w.button(settings[7])
        assert w.ui.dialogs[-1][2] == main
        urls = []
        w.ui.script.builtin_funcs['llLoadURL'] = lambda avatar, message, url: urls.append((avatar, message, url))
        await w.button(main[5])
        assert w.ui.dialogs[-1][2] == (['個別設定', '🎵 単曲', '📋 予約', '全曲', 'クリア', '戻る', '閉じる', '📖 取説']
                                      if jp else ['TrackCfg', '🎵 Single', '📋 Queue', 'All', 'Clear', 'Back', 'Close', '📖 Guide'])
        await w.button('📖 取説' if jp else '📖 Guide')
        prompt = 'SL Music Playerの取扱説明書を開きますか？' if jp else 'Open the SL Music Player user guide?'
        assert urls == [(OWNER, prompt, 'https://kawaiikagari.github.io/SL_Music_Player/')]
        assert w.core.script.gPhase == 0 and w.ui.script.gMode == 1
        await w.button('🎵 単曲' if jp else '🎵 Single')
        await w.button('個別設定' if lang == 'ja' else 'TrackCfg')
        await w.ready()
        assert len(w.core.script.gCatalog) == 20
        assert not w.reads
        assert w.ui.script.gPages == 5 and w.ui.script.gNames[:2] == titles[:2]
        assert w.ui.script.gSetList == ''
        assert w.ui.dialogs[-1][2] == ['1', '2', '3', '4', ' ', '  ',
                                       '前頁' if jp else 'PrevPg', '次頁' if jp else 'NextPg', '   ',
                                       '戻る' if jp else 'Back', '閉じる' if jp else 'Close', '    ']
        await w.button('2')
        assert w.core.script.gSelected == 1 and w.core.script.gPhase == 1
        assert '01|曲|02|005' in w.core.data.values()
        for _ in range(50):
            await w.tick()
            if w.core.played: break
        assert w.core.played == ['曲|02_000.WaV']
        assert w.ui.script.gInfo == '曲|02'
        await w.ui.click()
        await w.drain()
        assert w.ui.dialogs[-1][1].startswith('▶️ 曲|02')
        await w.button(main[1])
        assert w.core.script.gPaused
        assert w.ui.dialogs[-1][1].startswith('⏸️ 曲|02')
        await w.button(main[2])
        assert w.ui.dialogs[-1][1].startswith('⏳ 曲|02')
        for _ in range(50):
            await w.tick()
            if len(w.core.played) == 2: break
        assert w.core.played == ['曲|02_000.WaV', '曲|02_000.WaV']
        await w.button(main[0])
        assert w.core.script.gPhase == 0
        assert w.ui.dialogs[-1][1].startswith('⏹️ 曲|02')
    w = Pair(['Bad_000','Bad_002','Valid_001.WAV'] + [f'S{i}_000' for i in range(21)])
    await w.start()
    await w.ready()
    assert await w.core.script.trackIndex('Bad') == -1
    assert await w.core.script.trackIndex('Valid') >= 0
    assert 0 < len(w.core.script.gCatalog) <= 20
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
    print('Original scan failures reproduced. v0.9.8 Core and UI passed bilingual menu layout, startup, 20 tracks / 120 clips, deferred pages, selection, sound calls, stop, and invalid/extra track checks.')

asyncio.run(tests())
