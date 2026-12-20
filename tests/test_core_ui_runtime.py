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


async def tests():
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
        await w.button('リスト' if lang == 'ja' else 'List')
        await w.button('単曲' if lang == 'ja' else 'Single')
        await w.button('個別設定' if lang == 'ja' else 'TrackCfg')
        await w.ready()
        assert len(w.core.script.gCatalog) == 20
        assert not w.reads
        assert w.ui.script.gPages == 5 and w.ui.script.gNames[:2] == titles[:2]
        assert w.ui.script.gSetList == ''
        await w.button('2')
        assert w.core.script.gSelected == 1 and w.core.script.gPhase == 1
        assert '01|曲|02|005' in w.core.data.values()
        for _ in range(50):
            await w.tick()
            if w.core.played: break
        assert w.core.played == ['曲|02_000.WaV']
        assert w.ui.script.gInfo == '曲|02'
        await w.button('停止' if lang == 'ja' else 'Stop')
        assert w.core.script.gPhase == 0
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
    print('Original scan failures reproduced. Repaired Core/UI passed bilingual startup, 20 tracks / 120 clips, deferred pages, selection, sound calls, stop, and invalid/extra track checks.')

asyncio.run(tests())
