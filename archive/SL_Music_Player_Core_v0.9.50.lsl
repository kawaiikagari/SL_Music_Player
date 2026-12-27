// SL_Music_Player_Core | Version: v0.9.50
// Put Core, UI, and sounds in the root prim of a dedicated linkset.

integer NOW_PLAYING_TITLE_BYTES = 64; // UTF-8 display limit (1-64 bytes).

float gSeconds = 29.5;
string SET_KEY = "SL_Music_Player.index";
float QUEUE_LEAD = 30.0;
float QUEUE_FLAG_WAIT = 0.75;
float QUEUE_SLOT_WAIT = 1.10;
float FINISH_GRACE = 1.0;

float OPERATOR_LIMIT = 20.0;
integer gTesting;
key gOperator = NULL_KEY;
key gPendingPlay = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 100;
integer SCAN_MIN_FREE = 1536;
integer gScanFailed;

list gCatalog;
string IDS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよ";
string gSetList = "";
string gOrder = "";
integer gRunRandom;
integer gNextFirst = -1;
integer gLookTrack = -1;
integer gLookParts;
integer gRunPos = 0;
integer gSelected = 0;
integer gClip = 0;
integer gPhase = 0;
integer gPaused = FALSE;
integer gWarmIndex = 0;
integer gWarmEnd = 0;
float gWarmUntil = 0.0;
float gCacheWait = 3.0;
float gNextSoundAt = 0.0;
float gClipEnd = 0.0;
integer gQueuedClip = -1;
integer gPreloadedThrough = -1;
integer gRepeat = 0;
integer gRandom = 0;
float gVolume = 1.0;
integer gQueuedGainChanged;
integer gHover = TRUE;
integer gReady = FALSE;
integer gScanAt = 0;
integer gScanTotal = -1;
integer gScanSounds = 0;
integer gScanOverflow;
integer gScanPhase = 1;
integer gScanTrack = -1;
integer gScanRow;
string gScanTitle;
integer gVerify = 0;
integer gRestore;
integer gLastSig = -1;

integer LINK_CMD = 9001;
integer LINK_STATUS = 9002;
integer LINK_LIST = 9003;
integer LINK_TRACK_IM = 9004;

string noExt(string s)
{
    if (llToLower(llGetSubString(s, -4, -1)) == ".wav")
        return llDeleteSubString(s, -4, -1);
    return s;
}

integer partNum(string s)
{
    if (llStringLength(s) < 5 || llGetSubString(s, -4, -4) != "_") return -1;
    string d = llGetSubString(s, -3, -1);
    integer i;
    for (i = 0; i < 3; ++i)
    {
        if (llSubStringIndex("0123456789", llGetSubString(d, i, i)) < 0) return -1;
    }
    return (integer)d;
}

integer trackCount() { return llGetListLength(gCatalog); }
integer trackMax(integer t) { return llList2Integer(gCatalog, t) & 127; }
integer trackFirst(integer t) { return (llList2Integer(gCatalog, t) >> 7) & 1; }
integer trackParts(integer t) { return trackMax(t) + 1 - trackFirst(t); }

string trackTitle(integer t)
{
    string raw = llGetInventoryName(INVENTORY_SOUND, (llList2Integer(gCatalog, t) >> 8) & 65535);
    return llGetSubString(noExt(raw), 0, -5);
}

integer utf8Width(integer codepoint)
{
    if (codepoint >= 65536) return 4;
    if (codepoint >= 2048) return 3;
    if (codepoint >= 128) return 2;
    return 1;
}

integer utf8Bytes(string text)
{
    integer i;
    integer bytes;
    integer length = llStringLength(text);
    for (i = 0; i < length; ++i)
        bytes += utf8Width(llOrd(text, i));
    return bytes;
}

string displayTitle(string title)
{
    integer remaining = NOW_PLAYING_TITLE_BYTES;
    if (remaining < 1) remaining = 1;
    if (remaining > 64) remaining = 64;

    integer length = llStringLength(title);
    integer i;
    for (i = 0; i < length && remaining > 0; ++i)
    {
        integer bytes = utf8Width(llOrd(title, i));
        if (bytes > remaining) jump title_end;
        remaining -= bytes;
    }
@title_end;
    if (i == length) return title;
    if (i == 0) return "";
    return llGetSubString(title, 0, i - 1);
}

integer trackIndex(string title)
{
    integer i = trackCount();
    while (i > 0)
    {
        --i;
        if (trackTitle(i) == title) return i;
    }
    return -1;
}

string partName(integer t, integer part)
{
    string pad = (string)part;
    if (part < 10) pad = "00" + pad;
    else if (part < 100) pad = "0" + pad;
    string stem = trackTitle(t) + "_" + pad;
    if (llGetInventoryType(stem) == INVENTORY_SOUND) return stem;
    if (llGetInventoryType(stem + ".wav") == INVENTORY_SOUND) return stem + ".wav";
    string variants = "waVwAvwAVWavWaVWAvWAV";
    integer i;
    for (i = 0; i < 21; i += 3)
    {
        string item = stem + "." + llGetSubString(variants, i, i + 2);
        if (llGetInventoryType(item) == INVENTORY_SOUND) return item;
    }
    return "";
}

string clipName(integer pos)
{
    if (pos < 0 || pos >= trackParts(gSelected)) return "";
    return partName(gSelected, pos + trackFirst(gSelected));
}

string allRefs()
{
    integer n = trackCount();
    if (n <= 0) return "";
    return llGetSubString(IDS, 0, n - 1);
}

string effectiveSetRefs()
{
    if (!gReady) return "";
    if (gSetList != "") return gSetList;
    return allRefs();
}

integer canSaveSongs()
{
    integer free = llGetFreeMemory();
    if (free >= SCAN_MIN_FREE) return TRUE;
    llOwnerSay("Core setlist save aborted: low memory, free=" + (string)free);
    return FALSE;
}

// Callers supply unique track references from the current catalog.
integer saveSetList(string refs)
{
    if (refs != "")
    {
        if (!canSaveSongs()) return FALSE;
    }
    string current = llLinksetDataRead(SET_KEY);
    string bank = "a";
    if (llGetSubString(current, 0, 0) == "a") bank = "b";
    integer i;
    for (i = 0; i < llStringLength(refs); ++i)
    {
        if (!canSaveSongs()) return FALSE;
        integer t = llSubStringIndex(IDS, llGetSubString(refs, i, i));
        string number = (string)(i + 1);
        if (i < 9) number = "0" + number;
        string row = number + "|" + trackTitle(t)
            + "|" + llGetSubString("00" + (string)trackMax(t), -3, -1);
        string k = "SL_Music_Player.song." + bank + (string)i;
        integer result = llLinksetDataWrite(k, row);
        if (result && llLinksetDataRead(k) != row)
        {
            llOwnerSay("Song save failed: row=" + number + " code=" + (string)result);
            return FALSE;
        }
    }
    string index = bank + (string)llStringLength(refs);
    integer result = llLinksetDataWrite(SET_KEY, index);
    if (result && llLinksetDataRead(SET_KEY) != index)
    {
        llOwnerSay("Index save failed: code=" + (string)result);
        return FALSE;
    }
    gSetList = refs;
    for (i = 0; i < (integer)llGetSubString(current, 1, -1) && i < MAX_TRACKS; ++i)
        llLinksetDataDelete("SL_Music_Player.song." + llGetSubString(current, 0, 0) + (string)i);
    return TRUE;
}

restoreSelection()
{
    string index = llLinksetDataRead(SET_KEY);
    integer n = (integer)llGetSubString(index, 1, -1);
    integer i;
    for (i = 0; i < n && i < MAX_TRACKS; ++i)
    {
        string row = llLinksetDataRead("SL_Music_Player.song." + llGetSubString(index,0,0) + (string)i);
        integer separator = llSubStringIndex(row, "|");
        if (separator < 0) jump nextRow;
        integer t = trackIndex(llGetSubString(row, separator + 1, -5));
        if (t >= 0)
        {
            string ref = llGetSubString(IDS, t, t);
            if (llSubStringIndex(gSetList, ref) < 0) gSetList += ref;
        }
        @nextRow;
    }
}

sendStatus(integer force, key reply)
{
    integer playback = gPhase;
    if (gPaused) playback = -1;
    integer sig = (playback + 1) * 128 + gClip;
    if (!force && sig == gLastSig) return;
    gLastSig = sig;
    string title = "音源なし / No sounds";
    if (gScanFailed) title = "メモリ不足 / Low memory";
    else if (!gReady) title = "読込中 / Loading";
    else if (trackCount() > 0) title = displayTitle(trackTitle(gSelected));
    string details = "P" + (string)gPhase + " C" + (string)(gClip + 1) + " V" + (string)llRound(gVolume * 100.0) + "% R:20m";
    llMessageLinked(LINK_THIS, LINK_STATUS, (string)gReady + "|" + (string)trackCount() + "|" + (string)gRandom + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + effectiveSetRefs() + "|" + (string)llRound(gCacheWait) + "|" + (string)gSeconds + "|" + llStringToBase64(title) + "|" + (string)llRound(OPERATOR_LIMIT) + "|" + (string)playback + "|1|" + details + "|" + (string)gHover + "|" + (string)(gSetList != ""), reply);
}

pushStatus(integer force)
{
    sendStatus(force, NULL_KEY);
}

sendPage(integer page, key av)
{
    integer count = trackCount();
    string starts = "A";
    integer rows;
    integer usedBytes;
    integer i;
    for (i = 0; i < count; ++i)
    {
        integer rowBytes = ((llList2Integer(gCatalog, i) >> 24) & 255) + 9;
        if (rows == 6 || (rows && usedBytes + rowBytes > 320))
        {
            starts += llGetSubString(IDS, i, i);
            rows = 0;
            usedBytes = 0;
        }
        ++rows;
        usedBytes += rowBytes;
    }
    integer pages = llStringLength(starts);
    if (page < 0) page = pages - 1;
    if (page >= pages) page = 0;
    integer first = llSubStringIndex(IDS, llGetSubString(starts, page, page));
    integer end = count;
    if (page + 1 < pages)
        end = llSubStringIndex(IDS, llGetSubString(starts, page + 1, page + 1));
    llMessageLinked(LINK_THIS, LINK_LIST, "P" + (string)page + "|" + (string)pages + "|" + (string)first, av);
    for (i = first; i < end; ++i)
    {
        if (llGetFreeMemory() < SCAN_MIN_FREE)
        {
            llMessageLinked(LINK_THIS, LINK_LIST, "L", av);
            return;
        }
        llMessageLinked(LINK_THIS, LINK_LIST, "R" + trackTitle(i), av);
    }
    llMessageLinked(LINK_THIS, LINK_LIST, "D", av);
}

integer operatorNearby(key av)
{
    if (av == NULL_KEY) return FALSE;
    list d = llGetObjectDetails(av, [OBJECT_POS]);
    if (llGetListLength(d) != 1 || llGetAgentSize(av) == ZERO_VECTOR)
        return FALSE;
    return llVecDist(llGetPos(), llList2Vector(d, 0)) < OPERATOR_LIMIT;
}

clearLookahead()
{
    gNextFirst = -1;
    gLookTrack = -1;
    gLookParts = 0;
}

clearPlayback(integer rewind)
{
    gPendingPlay = NULL_KEY;
    gPhase = 0;
    gQueuedGainChanged = FALSE;
    gPaused = FALSE;
    gQueuedClip = -1;
    gPreloadedThrough = -1;
    gWarmIndex = 0;
    gWarmEnd = 0;
    gWarmUntil = 0.0;
    gNextSoundAt = 0.0;
    gClipEnd = 0.0;
    if (rewind)
    {
        gClip = 0;
        gOperator = NULL_KEY;
        gOrder = "";
        gRunPos = 0;
        gRunRandom = FALSE;
        clearLookahead();
    }
}

stopAudio(integer rewind)
{
    llSetSoundQueueing(FALSE);
    llStopSound();
    llSleep(0.2);
    llStopSound();
    clearPlayback(rewind);
    clearLookahead();
}

prepareSongState(integer index, integer firstClip, integer natural)
{
    integer warmed = 0;
    if (natural && index == gLookTrack && firstClip == 0) warmed = gLookParts;
    gLookTrack = -1;
    gLookParts = 0;
    if (natural) clearPlayback(FALSE);
    else stopAudio(FALSE);
    integer count = trackCount();
    if (count == 0) { pushStatus(TRUE); return; }
    if (index < 0) index = count - 1;
    if (index >= count) index = 0;
    gSelected = index;
    if (!trackParts(gSelected)) { clearPlayback(TRUE); pushStatus(TRUE); return; }
    if (firstClip < 0 || firstClip >= trackParts(gSelected)) firstClip = 0;
    gClip = firstClip;
    gWarmIndex = gClip + warmed;
    gPreloadedThrough = gWarmIndex - 1;
    gWarmEnd = gClip + PRELOAD_AHEAD + 1;
    if (gWarmEnd > trackParts(gSelected)) gWarmEnd = trackParts(gSelected);
    gWarmUntil = 0.0;
    if (gWarmIndex == gWarmEnd) gWarmUntil = llGetTime() + gCacheWait;
    gPhase = 1;
    pushStatus(TRUE);
}

integer runTrackAt(integer position)
{
    if (position < 0 || position >= llStringLength(gOrder)) return -1;
    return llSubStringIndex(IDS, llGetSubString(gOrder, position, position));
}

playRunPosition(integer position, integer clip, integer natural)
{
    integer track = runTrackAt(position);
    if (track < 0) return;
    gRunPos = position;
    prepareSongState(track, clip, natural);
}

string makeOrder(string refs, integer random, integer first)
{
    string pool = refs;
    string order = "";
    if (random && llStringLength(pool) > 1)
    {
        while (llStringLength(pool) > 0)
        {
            integer p;
            if (order == "" && first >= 0) p = llSubStringIndex(pool,llGetSubString(IDS,first,first));
            else p = (integer)llFrand(llStringLength(pool));
            order += llGetSubString(pool, p, p);
            pool = llDeleteSubString(pool, p, p);
        }
    }
    else order = pool;
    return order;
}

integer upcomingTrack()
{
    integer n = llStringLength(gOrder);
    if (n == 0) return -1;
    integer pos = gRunPos + 1;
    if (gRepeat == 1) pos = gRunPos;
    else if (pos >= n)
    {
        if (gRepeat != 2) return -1;
        if (gNextFirst >= 0) return gNextFirst;
        pos = 0;
        if (gRunRandom && n > 1) pos = (integer)llFrand(n - 1);
        gNextFirst = runTrackAt(pos);
        return gNextFirst;
    }
    return runTrackAt(pos);
}

integer startSet(string refs, key av, integer fromEnd)
{
    if (refs == "" || !gReady || !operatorNearby(av)) return FALSE;
    integer random = gRandom && llStringLength(refs) >= 2;
    if (random && llGetFreeMemory() < SCAN_MIN_FREE) return FALSE;
    stopAudio(TRUE);
    gOrder = refs;
    if (random) gOrder = makeOrder(refs, TRUE, -1);
    gRunRandom = random;
    gOperator = av;
    integer position;
    if (fromEnd) position = llStringLength(gOrder) - 1;
    playRunPosition(position, 0, TRUE);
    return TRUE;
}

startCurrentSet(key av, integer fromEnd)
{
    startSet(effectiveSetRefs(), av, fromEnd);
}

updateSetList(string refs, key requester)
{
    if (refs == gSetList) { pushStatus(TRUE); return; }
    if (saveSetList(refs))
    {
        if (gPhase)
        {
            if (startSet(effectiveSetRefs(), gOperator, FALSE)) return;
            stopAudio(TRUE);
        }
        else if (gPaused) stopAudio(TRUE);
    }
    else llRegionSayTo(requester, 0, "リスト保存失敗 現状のリスト再生を継続します。");
    pushStatus(TRUE);
}

requestPlay(key av)
{
    if (!gReady)
    {
        gPendingPlay = av;
        llRegionSayTo(av, 0, "読込完了後に再生します / Play after loading");
        return;
    }
    if (gScanFailed)
    {
        llRegionSayTo(av, 0, "メモリ不足で読込中止 / Scan stopped: low memory");
        return;
    }
    if (!trackCount())
    {
        llRegionSayTo(av, 0, "再生可能な音源がありません。曲名_000 などの連番を確認してください。 / No valid tracks.");
        return;
    }
    if (gPhase != 0) return;
    if (!operatorNearby(av))
    {
        llRegionSayTo(av, 0, "離脱距離未満で操作 / Stay closer than " + (string)llRound(OPERATOR_LIMIT) + "m.");
        return;
    }
    if (gPaused) { gOperator = av; playRunPosition(gRunPos, gClip, FALSE); }
    else startCurrentSet(av, FALSE);
}

beginScan()
{
    gVerify = 0;
    gSelected = 0;
    gRunPos = 0;
    gReady = FALSE;
    gScanAt = 0;
    gScanFailed = FALSE;
    gScanTotal = -1;
    gScanOverflow = FALSE;
    gScanSounds = 0;
    gScanPhase = 1;
    gScanTrack = -1;
    gScanTitle = "";
    gSetList = "";
    gCatalog = [];
    gOrder = "";
    gNextFirst = -1;
    gLookTrack = -1;
    gLookParts = 0;
}

integer scanMemoryLow()
{
    integer free = llGetFreeMemory();
    if (free >= SCAN_MIN_FREE) return FALSE;
    gCatalog = [];
    gScanFailed = TRUE;
    gScanTitle = "";
    gRestore = FALSE;
    gPendingPlay = NULL_KEY;
    llOwnerSay("Core scan aborted: low memory, phase=" + (string)gScanPhase
        + " position=" + (string)gScanAt + " free=" + (string)free);
    return TRUE;
}

flushScanTrack()
{
    if (gScanTrack >= 0 && gScanRow != llList2Integer(gCatalog, gScanTrack))
        gCatalog = llListReplaceList(gCatalog, [gScanRow], gScanTrack, gScanTrack);
}

integer scanStep()
{
    integer budget = 1;
    if (llGetFreeMemory() >= 3072) budget = 3;
    if (gScanPhase == 1)
    {
        if (gScanTotal < 0) gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
        while (gScanAt < gScanTotal && budget > 0)
        {
            if (scanMemoryLow()) return TRUE;
            --budget;
            string item = noExt(llGetInventoryName(INVENTORY_SOUND, gScanAt));
            integer part = partNum(item);
            if (part >= 0)
            {
                ++gScanSounds;
                if (gScanAt > 65535)
                    jump nextSound;
                string title = llGetSubString(item, 0, -5);
                if (title != gScanTitle)
                {
                    flushScanTrack();
                    gScanTitle = title;
                    gScanTrack = trackIndex(title);
                    if (gScanTrack >= 0) gScanRow = llList2Integer(gCatalog, gScanTrack);
                    else if (trackCount() < MAX_TRACKS)
                    {
                        gScanTrack = trackCount();
                        gScanRow = (gScanAt << 8) | 128;
                        gCatalog += [gScanRow];
                    }
                    else if (!gScanOverflow)
                    {
                        llOwnerSay("曲数上限100曲 / Track limit reached: 100");
                        gScanOverflow = TRUE;
                    }
                }
                if (gScanTrack >= 0)
                {
                    if (!part) gScanRow = gScanRow & ~128;
                    if (part > 127) part = 127;
                    if (part > (gScanRow & 127)) gScanRow = (gScanRow & ~127) | part;
                    if ((gScanRow >> 24) <= MAX_SOUNDS) gScanRow += 16777216;
                }
            }
            @nextSound;
            ++gScanAt;
        }
        if (gScanAt < gScanTotal) return FALSE;
        flushScanTrack();
        gScanTrack = -1;
        gScanTitle = "";
        gScanAt = 0;
        gScanPhase = 2;
        return FALSE;
    }
    while (gScanAt < trackCount() && budget > 0)
    {
        if (scanMemoryLow()) return TRUE;
        --budget;
        integer value = llList2Integer(gCatalog, gScanAt);
        integer required = trackParts(gScanAt);
        integer valid = required <= MAX_SOUNDS && (value >> 24) == required;
        if (valid) valid = partName(gScanAt, gVerify + trackFirst(gScanAt)) != "";
        if (!valid)
        {
            llOwnerSay("scan drop track: " + trackTitle(gScanAt));
            gCatalog = llDeleteSubList(gCatalog, gScanAt, gScanAt);
            gVerify = 0;
        }
        else
        {
            ++gVerify;
            if (gVerify == required)
            {
                integer titleBytes = ((utf8Bytes(trackTitle(gScanAt)) + 2) / 3) * 3;
                gCatalog = llListReplaceList(gCatalog, [(value & 16777215) | (titleBytes << 24)], gScanAt, gScanAt);
                gVerify = 0;
                ++gScanAt;
            }
        }
    }
    if (gScanAt == trackCount())
    {
        llOwnerSay("scan done: tracks=" + (string)trackCount() + " sounds=" + (string)gScanSounds + " free=" + (string)llGetFreeMemory());
        return TRUE;
    }
    return FALSE;
}

clearPlayerData()
{
    llLinksetDataDelete(SET_KEY);
    llLinksetDataDelete("SL_Music_Player.order");
    llLinksetDataDelete("SL_Music_Player.seconds");
    llLinksetDataDelete("SL_Music_Player.settings");
    llLinksetDataDelete("MP_SETLIST.index");
    llLinksetDataDelete("MP_SETLIST");
    llLinksetDataDelete("MP_PLAY_ORDER");
    llLinksetDataDelete("MP_RESERVATION");
    llLinksetDataDelete("SLMP.seconds");
    llLinksetDataDelete("SLMP.settings");
    llLinksetDataDelete("SLMP.reserved");
    integer i;
    for (i = 0; i < 62; ++i)
    {
        string slot = llGetSubString("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", i, i);
        llLinksetDataDelete("SL_Music_Player.song." + slot);
        llLinksetDataDelete("MP_SETLIST." + slot);
    }
}

integer playClip(integer index)
{
    string name = clipName(index);
    if (name != "")
    {
        llPlaySound(name, gVolume);
        return TRUE;
    }

    llOwnerSay("Missing sound: " + trackTitle(gSelected) + " / part " + (string)(index + trackFirst(gSelected)) + ". Rescanning.");
    gRestore = TRUE;
    stopAudio(TRUE);
    beginScan();
    pushStatus(TRUE);
    return FALSE;
}

preload(string name)
{
    if (name != "") llPreloadSound(name);
}

preloadAcrossTrack(integer count)
{
    integer slots = PRELOAD_AHEAD - (count - gClip - 1);
    if (slots <= 0 || gPreloadedThrough < count - 1) return;
    integer track = upcomingTrack();
    if (track < 0) return;
    if (track != gLookTrack) { gLookTrack = track; gLookParts = 0; }
    if (gLookParts >= slots || gLookParts >= trackParts(track)) return;
    preload(partName(track, gLookParts + trackFirst(track)));
    ++gLookParts;
}

default
{
    state_entry()
    {
        llSetText("", ZERO_VECTOR, 0.0);
        llSetMemoryLimit(65536);
        llOwnerSay("Core v0.9.50 boot free=" + (string)llGetFreeMemory());
        integer saved = (integer)llLinksetDataRead("SLMP.leave");
        if (saved >= 1 && saved <= 256) OPERATOR_LIMIT = (float)saved;
        clearPlayerData();
        llLinksetDataDelete("SL_Music_Player.cfg");
        integer i;
        for (i = 0; i < MAX_TRACKS; ++i)
        {
            llLinksetDataDelete("SL_Music_Player.song.a" + (string)i);
            llLinksetDataDelete("SL_Music_Player.song.b" + (string)i);
        }
        llSetSoundQueueing(FALSE);
        llStopSound();
        llSetSoundRadius(20.0);
        beginScan();
        pushStatus(TRUE);
        llOwnerSay("core free=" + (string)llGetFreeMemory() + " vol=" + (string)llRound(gVolume * 100.0) + "%");
        llSetTimerEvent(0.25);
    }

    on_rez(integer p)
    {
        llSetText("", ZERO_VECTOR, 0.0);
        llOwnerSay("Core reset: rez");
        llResetScript();
    }

    changed(integer c)
    {
        if (c & CHANGED_OWNER) { stopAudio(TRUE); llResetScript(); return; }
        if (c & CHANGED_LINK) llSetSoundRadius(20.0);
        if (c & CHANGED_INVENTORY) { gRestore = TRUE; stopAudio(TRUE); beginScan(); pushStatus(TRUE); }
    }

    link_message(integer sender, integer num, string str, key id)
    {
        if (num != LINK_CMD) return;
        if (llGetSubString(str, 0, 2) == "IM:")
        {
            string ref = llGetSubString(str, 3, 3);
            integer track = llSubStringIndex(IDS, ref);
            if (gReady && track >= 0 && track < trackCount() && llGetFreeMemory() >= SCAN_MIN_FREE)
                llMessageLinked(LINK_THIS, LINK_TRACK_IM, ref + trackTitle(track), id);
            return;
        }
        if (str == "STATUS") { sendStatus(TRUE, id); return; }
        if (str == "TEST" && id == llGetOwner())
        {
            gTesting = !gTesting;
            if (gTesting)
            {
                llOwnerSay("Core TEST ON  free=" + (string)llGetFreeMemory());
                llScriptProfiler(PROFILE_SCRIPT_MEMORY);
            }
            else
            {
                llScriptProfiler(PROFILE_NONE);
                llOwnerSay("Core TEST OFF  peak=" + (string)llGetSPMaxMemory() + " free=" + (string)llGetFreeMemory());
            }
            return;
        }
        if (str == "RELOAD" && id != llGetOwner()) return;
        if (str == "REP")
        {
            gRepeat = (gRepeat + 1) % 3;
            clearLookahead();
            sendStatus(TRUE, id);
            return;
        }
        if (str == "RAND")
        {
            gRandom = !gRandom;
            sendStatus(TRUE, id);
            return;
        }
        if (llGetSubString(str, 0, 4) == "PAGE:") { sendPage((integer)llGetSubString(str, 5, -1), id); return; }
        if (llGetSubString(str, 0, 5) == "LEAVE:")
        {
            if (id != llGetOwner()) return;
            string value = llGetSubString(str, 6, -1);
            integer meters = (integer)value;
            if (meters < 1 || meters > 256 || (string)meters != value)
                llRegionSayTo(id, 0, "整数で入力 / Enter 1-256 m");
            else if ((float)meters != OPERATOR_LIMIT)
            {
                if (llLinksetDataWrite("SLMP.leave", value) == 0)
                    OPERATOR_LIMIT = (float)meters;
                else llRegionSayTo(id, 0, "保存失敗 / Save failed");
            }
            return;
        }
        if (str == "VOL-" || str == "VOL+")
        {
            if (str == "VOL-") gVolume = (float)llRound(gVolume * 10.0 - 1.0) / 10.0;
            if (str == "VOL+") gVolume = (float)llRound(gVolume * 10.0 + 1.0) / 10.0;
            if (gVolume < 0.1) gVolume = 0.1;
            if (gVolume > 1.0) gVolume = 1.0;
            if (gPhase == 3)
            {
                llAdjustSoundVolume(gVolume);
                gQueuedGainChanged = gQueuedClip >= 0;
            }
            sendStatus(TRUE, id);
            return;
        }
        if (str == "RELOAD") { gRestore = TRUE; stopAudio(TRUE); beginScan(); pushStatus(TRUE); return; }
        if (str == "STOP") { stopAudio(TRUE); pushStatus(TRUE); return; }
        if (str == "PAUSE")
        {
            gPendingPlay = NULL_KEY;
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; pushStatus(TRUE); }
            return;
        }
        if (str == "PLAY") { requestPlay(id); return; }
        if (str == "RSV_ALL")
        {
            string refs = allRefs();
            if (gReady && refs != "") updateSetList(refs, id);
            else pushStatus(TRUE);
            return;
        }
        if (!gReady) return;
        if (str == "RSV_CLR")
        {
            updateSetList("", id);
            return;
        }
        if (llGetSubString(str, 0, 7) == "RSV_TOG:")
        {
            integer idx = (integer)llGetSubString(str, 8, -1);
            if (idx >= 0 && idx < trackCount())
            {
                string tok = llGetSubString(IDS, idx, idx);
                integer pos = llSubStringIndex(gSetList, tok);
                string nextList = gSetList;
                if (pos < 0) nextList += tok;
                else nextList = llDeleteSubString(nextList, pos, pos);
                updateSetList(nextList, id);
            }
            return;
        }
        if (llGetSubString(str, 0, 3) == "SEL:")
        {
            integer idx = (integer)llGetSubString(str, 4, -1);
            if (idx >= 0 && idx < trackCount())
            {
                updateSetList(llGetSubString(IDS, idx, idx), id);
            }
            return;
        }
        if (str == "NEXT" || str == "PREV")
        {
            if (!operatorNearby(id)) return;
            if (!gPhase && !gPaused) { startCurrentSet(id, str == "PREV"); return; }
            integer count = llStringLength(gOrder);
            if (count == 0) return;
            integer step = 1;
            if (str == "PREV") step = -1;
            gOperator = id;
            playRunPosition((gRunPos + count + step) % count, 0, FALSE);
            return;
        }
        if (id != llGetOwner()) return;
        if (str == "WAIT-") { gCacheWait -= 1.0; if (gCacheWait < 1.0) gCacheWait = 1.0; pushStatus(TRUE); return; }
        if (str == "WAIT+") { gCacheWait += 1.0; if (gCacheWait > 20.0) gCacheWait = 20.0; pushStatus(TRUE); return; }
        if (str == "TXT") { gHover = !gHover; pushStatus(TRUE); return; }
        if (llGetSubString(str, 0, 3) == "SEC:")
        {
            float s = (float)llGetSubString(str, 4, -1);
            if (s >= 2.0 && s <= 30.0)
            {
                stopAudio(TRUE);
                gSeconds = s;
                pushStatus(TRUE);
            }
            return;
        }
    }

    timer()
    {
        if (!gReady)
        {
            if (scanStep())
            {
                gReady = TRUE;
                if (gRestore) restoreSelection();
                gRestore = FALSE;
                pushStatus(TRUE);
                if (gPendingPlay != NULL_KEY)
                {
                    key av = gPendingPlay;
                    gPendingPlay = NULL_KEY;
                    requestPlay(av);
                }
            }
            return;
        }
        if (!gPhase && !gPaused) return;
        if (!operatorNearby(gOperator)) { stopAudio(TRUE); pushStatus(TRUE); return; }
        float now = llGetTime();
        if (!gPhase) return;
        integer count = trackParts(gSelected);
        if (gPhase == 1)
        {
            if (gWarmIndex < gWarmEnd)
            {
                preload(clipName(gWarmIndex));
                ++gWarmIndex;
                gPreloadedThrough = gWarmIndex - 1;
                if (gWarmIndex == gWarmEnd) gWarmUntil = llGetTime() + gCacheWait;
                pushStatus(FALSE);
                return;
            }
            if (now < gWarmUntil) { preloadAcrossTrack(count); return; }
            llSetSoundQueueing(TRUE);
            gNextSoundAt = llGetTime() + QUEUE_FLAG_WAIT;
            gPhase = 2;
            pushStatus(FALSE);
            return;
        }
        if (gPhase == 2 && now >= gNextSoundAt)
        {
            gPhase = 3;
            if (!playClip(gClip)) return;
            float startedAt = llGetTime();
            gClipEnd = startedAt + gSeconds;
            gNextSoundAt = startedAt + 0.25;
            gQueuedClip = -1;
            pushStatus(TRUE);
            return;
        }
        if (gPhase != 3) return;
        if (now >= gClipEnd && gClip + 1 < count)
        {
            integer next = gClip + 1;
            float boundary = gClipEnd;
            if (gQueuedClip == -1)
            {
                if (!playClip(next)) return;
                boundary = llGetTime();
            }
            if (gQueuedGainChanged) { llAdjustSoundVolume(gVolume); gQueuedGainChanged = FALSE; }
            gClip = next;
            gClipEnd = boundary + gSeconds;
            // The one-slot viewer queue can still hold the new clip past the estimated boundary.
            gNextSoundAt = boundary + QUEUE_SLOT_WAIT;
            gQueuedClip = -1;
            pushStatus(TRUE);
            return;
        }
        if (gClip == count - 1 && now >= gClipEnd + FINISH_GRACE)
        {
            integer nextTrack = upcomingTrack();
            if (nextTrack >= 0)
            {
                if (gRepeat != 1)
                {
                    ++gRunPos;
                    if (gRunPos >= llStringLength(gOrder))
                    {
                        gOrder = makeOrder(gOrder, gRunRandom, nextTrack);
                        gNextFirst = -1;
                        gRunPos = 0;
                    }
                }
                playRunPosition(gRunPos, 0, TRUE);
            }
            else { clearPlayback(TRUE); pushStatus(TRUE); }
            return;
        }
        float remaining = gClipEnd - now;
        if (gClip + 1 < count && gQueuedClip == -1
            && now >= gNextSoundAt && remaining <= QUEUE_LEAD)
        {
            if (!playClip(gClip + 1)) return;
            gQueuedClip = gClip + 1;
            return;
        }
        if (gPreloadedThrough < count - 1 && gPreloadedThrough < gClip + PRELOAD_AHEAD
            && remaining > 1.2 && (gQueuedClip != -1 || remaining > QUEUE_LEAD + 1.25))
        {
            integer nextPreload = gPreloadedThrough + 1;
            if (nextPreload <= gClip) nextPreload = gClip + 1;
            preload(clipName(nextPreload));
            gPreloadedThrough = nextPreload;
            return;
        }
        if (remaining > 1.2 && (gQueuedClip != -1 || gClip + 1 == count))
            preloadAcrossTrack(count);
    }
}
