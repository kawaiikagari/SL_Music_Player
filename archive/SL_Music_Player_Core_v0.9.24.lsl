// SL_Music_Player_Core | Version: v0.9.24
// Put together with sounds in the root prim.

integer NOW_PLAYING_TITLE_BYTES = 64; // UTF-8 display limit (1-64 bytes).

float gSeconds = 29.5;
string SECONDS_KEY = "SL_Music_Player.seconds";
string SET_KEY = "SL_Music_Player.index";
string ORDER_KEY = "SL_Music_Player.order";
string CFG_KEY = "SL_Music_Player.cfg";
float QUEUE_LEAD = 2.0;
float QUEUE_FLAG_WAIT = 0.75;
float FINISH_GRACE = 1.0;

float OPERATOR_LIMIT = 20.0;
integer gTesting;
key gOperator = NULL_KEY;
key gPendingPlay = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 99;
integer SCAN_MIN_FREE = 8192;

list gCatalog;
string IDS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆ";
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
float gBeginAt = 0.0;
float gClipEnd = 0.0;
float gQueueReadyAt = 0.0;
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
integer gVerify = 0;
integer gRestore;
string gLastSig = "";

integer LINK_CMD = 9001;
integer LINK_STATUS = 9002;
integer LINK_LIST = 9003;
integer LINK_QUEUE_IM = 9004;

string noExt(string s)
{
    if (llToLower(llGetSubString(s, -4, -1)) == ".wav")
        return llDeleteSubString(s, -4, -1);
    return s;
}

integer partNum(string s)
{
    s = noExt(s);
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

string sanitizeRefs(string refs)
{
    integer n = trackCount();
    string out = "";
    integer i;
    for (i = 0; i < llStringLength(refs); ++i)
    {
        string tok = llGetSubString(refs, i, i);
        integer idx = llSubStringIndex(IDS, tok);
        if (idx >= 0 && idx < n && llSubStringIndex(out, tok) < 0)
            out += tok;
    }
    return out;
}

saveCfg()
{
    llLinksetDataWrite(CFG_KEY, (string)gRandom + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + (string)llRound(OPERATOR_LIMIT) + "|" + (string)llRound(gCacheWait) + "|" + (string)gHover);
}

integer canRandomize()
{
    if (!gReady) return FALSE;
    if (gSetList != "") return llStringLength(gSetList) >= 3;
    return trackCount() >= 3;
}

clearUnavailableRandom()
{
    if (gRandom && !canRandomize())
    {
        gRandom = FALSE;
        saveCfg();
    }
}

integer saveSetList(string refs)
{
    refs = sanitizeRefs(refs);
    string current = llLinksetDataRead(SET_KEY);
    string bank = "a";
    if (llGetSubString(current, 0, 0) == "a") bank = "b";
    integer i;
    for (i = 0; i < llStringLength(refs); ++i)
    {
        integer t = llSubStringIndex(IDS, llGetSubString(refs, i, i));
        string row = llGetSubString("0" + (string)(i + 1), -2, -1) + "|" + trackTitle(t)
            + "|" + llGetSubString("00" + (string)trackMax(t), -3, -1);
        string k = "SL_Music_Player.song." + bank + (string)i;
        if (llLinksetDataWrite(k,row) && llLinksetDataRead(k) != row) { llOwnerSay("Song save failed"); return FALSE; }
    }
    string index = bank + (string)llStringLength(refs);
    if (llLinksetDataWrite(SET_KEY,index) && llLinksetDataRead(SET_KEY) != index) { llOwnerSay("Index save failed"); return FALSE; }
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
        integer t = trackIndex(llGetSubString(row,3,-5));
        if (t >= 0) gSetList += llGetSubString(IDS,t,t);
    }
}

sendStatus(integer force, key reply)
{
    integer playback = gPhase;
    if (gPaused) playback = -1;
    integer randomAvailable = canRandomize();
    integer randomSetting = gRandom && randomAvailable;
    string sig = (string)gReady + "|" + (string)trackCount() + "|" + (string)playback + "|" + (string)gClip + "|" + gSetList + "|" + (string)randomSetting + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + (string)gSelected;
    if (!force && sig == gLastSig) return;
    gLastSig = sig;
    string title = "音源なし / No sounds";
    if (!gReady) title = "読込中 / Loading";
    else if (trackCount() > 0) title = displayTitle(trackTitle(gSelected));
    string details = "P" + (string)gPhase + " C" + (string)(gClip + 1) + " V" + (string)llRound(gVolume * 100.0) + "% R:20m";
    if (gHover)
        llSetText(title + "\n" + details, <0.9, 0.85, 0.65>, 1.0);
    else
        llSetText("", ZERO_VECTOR, 0.0);
    llMessageLinked(LINK_THIS, LINK_STATUS, (string)gReady + "|" + (string)trackCount() + "|" + (string)randomSetting + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + gSetList + "|" + (string)llRound(gCacheWait) + "|" + (string)gSeconds + "|" + llStringToBase64(title) + "|" + (string)llRound(OPERATOR_LIMIT) + "|" + (string)playback + "|" + (string)randomAvailable + "|" + details, reply);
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
    string out = (string)page + "|" + (string)pages;
    for (i = 0; i < 6; ++i)
    {
        integer idx = first + i;
        if (idx < end && llGetFreeMemory() > 4096)
            out += "|" + llStringToBase64(trackTitle(idx));
        else
            out += "|";
    }
    llMessageLinked(LINK_THIS, LINK_LIST, out + "|" + (string)first, av);
}

integer operatorNearby(key av)
{
    if (av == NULL_KEY) return FALSE;
    list d = llGetObjectDetails(av, [OBJECT_POS]);
    if (llGetListLength(d) != 1 || llGetAgentSize(av) == ZERO_VECTOR)
        return FALSE;
    return llVecDist(llGetPos(), llList2Vector(d, 0)) < OPERATOR_LIMIT;
}

clearPlayback(integer rewind)
{
    gPendingPlay = NULL_KEY;
    gPhase = 0;
    gQueuedGainChanged = FALSE;
    gPaused = FALSE;
    gQueueReadyAt = 0.0;
    gQueuedClip = -1;
    gPreloadedThrough = -1;
    if (rewind) { gClip = 0; gOperator = NULL_KEY; }
}

stopAudio(integer rewind)
{
    llSetSoundQueueing(FALSE);
    llStopSound();
    llSleep(0.2);
    llStopSound();
    clearPlayback(rewind);
}

prepareSong(integer index, integer firstClip)
{
    integer warmed = 0;
    if (index == gLookTrack && firstClip == 0) warmed = gLookParts;
    gLookTrack = -1;
    gLookParts = 0;
    stopAudio(FALSE);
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

integer applyOrder(string order)
{
    if (llLinksetDataWrite(ORDER_KEY, order) != 0 && llLinksetDataRead(ORDER_KEY) != order)
    { llOwnerSay("Playback order save failed"); return FALSE; }
    gOrder = order;
    gNextFirst = -1;
    return TRUE;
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
        gNextFirst = llSubStringIndex(IDS,llGetSubString(gOrder,pos,pos));
        return gNextFirst;
    }
    return llSubStringIndex(IDS,llGetSubString(gOrder,pos,pos));
}

sendListPart(key av, string msg, integer queue)
{
    // Keep manual IM delays out of the playback script.
    if (queue) llMessageLinked(LINK_THIS, LINK_QUEUE_IM, msg, av);
    else llInstantMessage(av, msg);
}

notifyOrder(key av, string order, integer queue)
{
    if (llGetFreeMemory() < 8192) return;
    integer n = llStringLength(order);
    string msg;
    if (queue)
    {
        msg = "Queue";
        if (llGetSubString(llToLower(llGetAgentLanguage(av)), 0, 1) == "ja") msg = "【予約リスト】";
        if (!n) msg += "\n-";
    }
    else if (llGetSubString(llToLower(llGetAgentLanguage(av)), 0, 1) == "ja")
    {
        msg = "【演奏予定リスト】\n再生方式：";
        if (gRunRandom) msg += "ランダム";
        else msg += "順次";
        msg += "\nリピート：";
        if (gRepeat == 1) msg += "1曲";
        else if (gRepeat == 2) msg += "全曲";
        else msg += "なし";
        msg += "\n予約曲数：" + (string)n + "曲\n";
    }
    else
    {
        msg = "Playback schedule\nMode: ";
        if (gRunRandom) msg += "Random";
        else msg += "Sequential";
        msg += "\nRepeat: ";
        if (gRepeat == 1) msg += "One";
        else if (gRepeat == 2) msg += "All";
        else msg += "Off";
        msg += "\nTracks: " + (string)n + "\n";
    }
    integer used = utf8Bytes(msg);
    integer i;
    for (i = 0; i < n; ++i)
    {
        if (llGetFreeMemory() < 6144) return;
        string row = (string)(i + 1) + ". " + trackTitle(llSubStringIndex(IDS, llGetSubString(order, i, i)));
        integer size = utf8Bytes(row);
        if (size > 900 || llGetFreeMemory() < 4096) return;
        if (used + 1 + size > 900)
        {
            sendListPart(av, msg, queue);
            if (!operatorNearby(av)) return;
            msg = row;
            used = size;
        }
        else
        {
            msg += "\n" + row;
            used += 1 + size;
        }
    }
    if (llGetFreeMemory() >= 4096) sendListPart(av, msg, queue);
}

startSet(string refs, key av)
{
    if (refs == "" || !gReady) return;
    if (refs != gSetList) { if (!saveSetList(refs)) return; }
    integer runRandom = gRandom && canRandomize();
    if (!applyOrder(makeOrder(gSetList,runRandom,-1))) return;
    clearUnavailableRandom();
    if (gPhase != 0) stopAudio(FALSE);
    gRunRandom = runRandom;
    gRunPos = 0;
    gOperator = av;
    integer first = llSubStringIndex(IDS, llGetSubString(gOrder, 0, 0));
    if (first >= 0)
    {
        notifyOrder(av, gOrder, FALSE);
        if (!operatorNearby(av)) { stopAudio(TRUE); pushStatus(TRUE); return; }
        prepareSong(first, 0);
    }
}

requestPlay(key av)
{
    if (!gReady)
    {
        gPendingPlay = av;
        llRegionSayTo(av, 0, "読込完了後に再生します / Play after loading");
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
    if (gPaused) { gOperator = av; prepareSong(gSelected, gClip); }
    else if (gSetList != "") startSet(gSetList, av);
    else startSet(allRefs(), av);
}

beginScan()
{
    gVerify = 0;
    gSelected = 0;
    gRunPos = 0;
    gReady = FALSE;
    gScanAt = 0;
    gScanTotal = -1;
    gScanOverflow = FALSE;
    gScanSounds = 0;
    gScanPhase = 1;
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
    gRestore = FALSE;
    gPendingPlay = NULL_KEY;
    llOwnerSay("Core scan aborted: low memory, phase=" + (string)gScanPhase
        + " position=" + (string)gScanAt + " free=" + (string)free);
    return TRUE;
}

integer scanStep()
{
    integer budget = 3;
    if (gScanPhase == 1)
    {
        if (gScanTotal < 0) gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
        while (gScanAt < gScanTotal && budget > 0)
        {
            if (scanMemoryLow()) return TRUE;
            --budget;
            string item = llGetInventoryName(INVENTORY_SOUND, gScanAt);
            integer part = partNum(item);
            if (part >= 0)
            {
                string tname = llGetSubString(noExt(item), 0, -5);
                integer at = trackIndex(tname);
                ++gScanSounds;
                if (at < 0 && trackCount() >= MAX_TRACKS)
                {
                    if (!gScanOverflow) llOwnerSay("曲数上限99曲 / Track limit reached: 99");
                    gScanOverflow = TRUE;
                    jump nextSound;
                }
                if (gScanAt > 65535)
                    jump nextSound;
                if (part > 127) part = 127;
                integer row = (gScanAt << 8) | 128;
                if (at >= 0) row = llList2Integer(gCatalog, at);
                integer previous = row;
                if (!part) row = row & ~128;
                if (part > (row & 127)) row = (row & ~127) | part;
                if ((row >> 24) <= MAX_SOUNDS) row += 16777216;
                if (at < 0) gCatalog += [row];
                else if (row != previous) gCatalog = llListReplaceList(gCatalog, [row], at, at);
            }
            @nextSound;
            ++gScanAt;
        }
        if (gScanAt < gScanTotal) return FALSE;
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
    llLinksetDataDelete(ORDER_KEY);
    llLinksetDataDelete(SECONDS_KEY);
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

default
{
    state_entry()
    {
        llSetMemoryLimit(65536);
        llOwnerSay("Core v0.9.24 boot free=" + (string)llGetFreeMemory());
        integer saved = (integer)llLinksetDataRead("SLMP.leave");
        if (saved >= 1 && saved <= 256) OPERATOR_LIMIT = (float)saved;
        clearPlayerData();
        llLinksetDataDelete(CFG_KEY);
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

    on_rez(integer p) { llResetScript(); }

    changed(integer c)
    {
        if (c & CHANGED_OWNER) { stopAudio(TRUE); llResetScript(); return; }
        if (c & CHANGED_LINK) llSetSoundRadius(20.0);
        if (c & CHANGED_INVENTORY) { gRestore = TRUE; stopAudio(TRUE); beginScan(); pushStatus(TRUE); }
    }

    link_message(integer sender, integer num, string str, key id)
    {
        if (num != LINK_CMD) return;
        if (str == "LIST_IM") { notifyOrder(id, gSetList, TRUE); return; }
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
        if (id != llGetOwner() && (str == "REP" || str == "RAND" || str == "VOL+" || str == "VOL-" || str == "RELOAD")) return;
        if (str == "REP")
        {
            gRepeat = (gRepeat + 1) % 3;
            saveCfg();
            sendStatus(TRUE, id);
            return;
        }
        if (str == "RAND")
        {
            if (canRandomize())
            {
                gRandom = !gRandom;
                saveCfg();
            }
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
            saveCfg();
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
        if (str == "PLAY_RSV")
        {
            if (gPhase == 0 && gReady && gSetList != "") startSet(gSetList, id);
            return;
        }
        if (str == "PLAY_ALL")
        {
            string refs = allRefs();
            if (gReady && refs != "") startSet(refs, id);
            return;
        }
        if (str == "RSV_ALL")
        {
            string refs = allRefs();
            if (gReady && refs != "") saveSetList(refs);
            pushStatus(TRUE);
            return;
        }
        if (!gReady) return;
        if (str == "RSV_CLR")
        {
            saveSetList("");
            pushStatus(TRUE);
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
                saveSetList(nextList);
                pushStatus(TRUE);
            }
            return;
        }
        if (llGetSubString(str, 0, 3) == "SEL:")
        {
            integer idx = (integer)llGetSubString(str, 4, -1);
            if (idx >= 0 && idx < trackCount())
            {
                saveSetList(llGetSubString(IDS, idx, idx));
                pushStatus(TRUE);
            }
            return;
        }
        if (str == "NEXT")
        {
            integer n = llStringLength(gOrder);
            if (n > 0)
            {
                gRunPos = (gRunPos + 1) % n;
                integer idx = llSubStringIndex(IDS, llGetSubString(gOrder, gRunPos, gRunPos));
                if (idx >= 0 && operatorNearby(id)) { gOperator = id; prepareSong(idx, 0); }
            }
            return;
        }
        if (str == "PREV")
        {
            integer n = llStringLength(gOrder);
            if (n > 0)
            {
                gRunPos = (gRunPos + n - 1) % n;
                integer idx = llSubStringIndex(IDS, llGetSubString(gOrder, gRunPos, gRunPos));
                if (idx >= 0 && operatorNearby(id)) { gOperator = id; prepareSong(idx, 0); }
            }
            return;
        }
        if (id != llGetOwner()) return;
        if (str == "WAIT-") { gCacheWait -= 1.0; if (gCacheWait < 1.0) gCacheWait = 1.0; saveCfg(); pushStatus(TRUE); return; }
        if (str == "WAIT+") { gCacheWait += 1.0; if (gCacheWait > 20.0) gCacheWait = 20.0; saveCfg(); pushStatus(TRUE); return; }
        if (str == "TXT") { gHover = !gHover; saveCfg(); pushStatus(TRUE); return; }
        if (llGetSubString(str, 0, 3) == "SEC:")
        {
            float s = (float)llGetSubString(str, 4, -1);
            if (s >= 2.0 && s <= 30.0)
            {
                stopAudio(TRUE);
                gSeconds = s;
                llLinksetDataWrite(SECONDS_KEY, (string)s);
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
                if (trackCount() < 3) clearUnavailableRandom();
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
                if (gWarmIndex == gWarmEnd) gWarmUntil = now + gCacheWait;
                pushStatus(FALSE);
                return;
            }
            if (now < gWarmUntil) return;
            llSetSoundRadius(20.0);
            llSetSoundQueueing(FALSE);
            gBeginAt = now + QUEUE_FLAG_WAIT;
            gPhase = 2;
            pushStatus(FALSE);
            return;
        }
        if (gPhase == 2 && now >= gBeginAt)
        {
            gPhase = 3;
            if (!playClip(gClip)) return;
            gClipEnd = now + gSeconds;
            gQueuedClip = -1;
            pushStatus(TRUE);
            return;
        }
        if (gPhase != 3) return;
        if (now >= gClipEnd && gClip + 1 < count)
        {
            integer next = gClip + 1;
            if (gQueuedClip == -1)
            {
                if (!playClip(next)) return;
            }
            if (gQueuedGainChanged) { llAdjustSoundVolume(gVolume); gQueuedGainChanged = FALSE; }
            ++gClip;
            gClipEnd = now + gSeconds;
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
                        if (!applyOrder(makeOrder(gOrder,gRunRandom,nextTrack))) { stopAudio(TRUE); return; }
                        gRunPos = 0;
                    }
                }
                prepareSong(nextTrack, 0);
            }
            else { clearPlayback(TRUE); pushStatus(TRUE); }
            return;
        }
        float remaining = gClipEnd - now;
        if (gClip + 1 < count && gQueueReadyAt == 0.0 && remaining > QUEUE_FLAG_WAIT)
        {
            llSetSoundQueueing(TRUE);
            gQueueReadyAt = now + QUEUE_FLAG_WAIT;
        }
        if (gClip + 1 < count && gQueueReadyAt > 0.0 && now >= gQueueReadyAt
            && gQueuedClip == -1 && gPreloadedThrough > gClip
            && remaining <= QUEUE_LEAD && remaining <= gSeconds * 0.5)
        {
            if (!playClip(gClip + 1)) return;
            gQueuedClip = gClip + 1;
            return;
        }
        if (gPreloadedThrough < count - 1 && gPreloadedThrough < gClip + PRELOAD_AHEAD && remaining > 1.2)
        {
            integer nx = gPreloadedThrough + 1;
            if (nx <= gClip) nx = gClip + 1;
            if (nx < count) { preload(clipName(nx)); gPreloadedThrough = nx; }
            return;
        }
        integer slots = PRELOAD_AHEAD - (count - gClip - 1);
        if (slots > 0 && gPreloadedThrough >= count - 1 && remaining > 1.2)
        {
            integer t = upcomingTrack();
            if (t < 0) return;
            if (t != gLookTrack) { gLookTrack = t; gLookParts = 0; }
            if (gLookParts < slots && gLookParts < trackParts(t))
            {
                preload(partName(t,gLookParts + trackFirst(t)));
                ++gLookParts;
            }
        }
    }
}
