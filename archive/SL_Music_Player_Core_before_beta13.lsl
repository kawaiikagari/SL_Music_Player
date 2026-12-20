// SL_Music_Player_Core | Version: v0.9-unified-core-r4-scanfix
// Put together with sounds in the root prim.

float gSeconds = 29.5;
string SECONDS_KEY = "SL_Music_Player.seconds";
string SET_KEY = "SL_Music_Player.index";
string ORDER_KEY = "SL_Music_Player.order";
string CFG_KEY = "SL_Music_Player.cfg";
float QUEUE_LEAD = 30.0;
float QUEUE_MIN_PLAY = 0.25;
float QUEUE_FLAG_WAIT = 0.75;
float FINISH_GRACE = 1.0;

integer gTestMode = FALSE;
float OPERATOR_LIMIT = 20.0;
key gOperator = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 60;
integer MAX_TRACKS = 12;

list gCatalog;
string IDS = "ABCDEFGHIJKL";
string gSetList = "";
string gOrder = "";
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
float gClipStart = 0.0;
float gClipEnd = 0.0;
integer gQueuedClip = -1;
integer gPreloadedThrough = -1;
integer gRepeat = 0;
integer gRandom = 0;
float gVolume = 1.0;
float gRadius = 25.0;
integer gHover = TRUE;
integer gReady = FALSE;
integer gScanAt = 0;
integer gScanTotal = -1;
integer gScanSounds = 0;
integer gScanPhase = 1;
integer gVerify = 0;
string gLastSig = "";

integer LINK_CMD = 9001;
integer LINK_STATUS = 9002;
integer LINK_LIST = 9003;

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
    llLinksetDataWrite(CFG_KEY, (string)gRandom + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + (string)llRound(gRadius) + "|" + (string)llRound(gCacheWait) + "|" + (string)gHover);
}

loadCfg()
{
    string raw = llLinksetDataRead(CFG_KEY);
    if (raw != "")
    {
        list p = llParseString2List(raw, ["|"], []);
        if (llGetListLength(p) >= 6)
        {
            gRandom = (integer)llList2String(p, 0);
            gRepeat = (integer)llList2String(p, 1);
            gVolume = (float)llList2String(p, 2) / 100.0;
            gRadius = (float)llList2String(p, 3);
            gCacheWait = (float)llList2String(p, 4);
            gHover = (integer)llList2String(p, 5);
        }
    }
    if (gVolume < 0.5) gVolume = 1.0;
    if (gVolume > 1.0) gVolume = 1.0;
    if (gRadius < 20.0) gRadius = 25.0;
    if (gRadius > 100.0) gRadius = 100.0;

    string sec = llLinksetDataRead(SECONDS_KEY);
    if (sec != "")
    {
        float s = (float)sec;
        if (s >= 2.0 && s <= 30.0) gSeconds = s;
    }
}

saveSetList(string refs)
{
    gSetList = sanitizeRefs(refs);
    llLinksetDataWrite(SET_KEY, gSetList);
}

pushStatus(integer force)
{
    string title = "NoSound";
    if (gReady && trackCount() > 0) title = llGetSubString(trackTitle(gSelected), 0, 19);
    string sig = (string)gReady + "|" + (string)trackCount() + "|" + (string)gPhase + "|" + (string)gClip + "|" + gSetList + "|" + (string)gRandom + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + title;
    if (!force && sig == gLastSig) return;
    gLastSig = sig;
    if (gHover)
        llSetText(title + "\nP" + (string)gPhase + " C" + (string)(gClip + 1) + " V" + (string)llRound(gVolume * 100.0) + "% R" + (string)llRound(gRadius) + "m", <0.9, 0.85, 0.65>, 1.0);
    else
        llSetText("", ZERO_VECTOR, 0.0);
    llMessageLinked(LINK_THIS, LINK_STATUS, (string)gReady + "|" + (string)trackCount() + "|" + (string)gRandom + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + gSetList + "|" + (string)llRound(gCacheWait) + "|" + (string)gSeconds + "|" + title, NULL_KEY);
}

sendPage(integer page, key av)
{
    integer count = trackCount();
    integer pages = (count + 3) / 4;
    if (pages < 1) pages = 1;
    if (page < 0) page = pages - 1;
    if (page >= pages) page = 0;
    string out = (string)page + "|" + (string)pages;
    integer i;
    for (i = 0; i < 4; ++i)
    {
        integer idx = page * 4 + i;
        string name = "NONE";
        if (idx < count)
        {
            name = llGetSubString(trackTitle(idx), 0, 15);
            if (name == "") name = "NONE";
        }
        out += "|" + name;
    }
    llMessageLinked(LINK_THIS, LINK_LIST, out, av);
}

integer operatorNearby(key av)
{
    if (av == NULL_KEY) return FALSE;
    list d = llGetObjectDetails(av, [OBJECT_POS]);
    if (llGetListLength(d) != 1) return FALSE;
    if (llGetAgentSize(av) == ZERO_VECTOR) return FALSE;
    return llVecDist(llGetPos(), llList2Vector(d, 0)) < OPERATOR_LIMIT;
}

clearPlayback(integer rewind)
{
    gPhase = 0;
    gPaused = FALSE;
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
    stopAudio(FALSE);
    integer count = trackCount();
    if (count == 0) { pushStatus(TRUE); return; }
    if (index < 0) index = count - 1;
    if (index >= count) index = 0;
    gSelected = index;
    if (!trackParts(gSelected)) { clearPlayback(TRUE); pushStatus(TRUE); return; }
    if (firstClip < 0 || firstClip >= trackParts(gSelected)) firstClip = 0;
    gClip = firstClip;
    gWarmIndex = gClip;
    gPreloadedThrough = gClip - 1;
    gWarmEnd = gClip + PRELOAD_AHEAD + 1;
    if (gWarmEnd > trackParts(gSelected)) gWarmEnd = trackParts(gSelected);
    gWarmUntil = 0.0;
    if (gWarmIndex == gWarmEnd) gWarmUntil = llGetTime() + gCacheWait;
    gPhase = 1;
    pushStatus(TRUE);
}

startSet(string refs, key av)
{
    saveSetList(refs);
    integer n = llStringLength(gSetList);
    if (n <= 0 || !gReady) return;
    string pool = gSetList;
    string order = "";
    if (gRandom && n > 1)
    {
        while (llStringLength(pool) > 0)
        {
            integer p = (integer)llFrand(llStringLength(pool));
            order += llGetSubString(pool, p, p);
            pool = llDeleteSubString(pool, p, p);
        }
    }
    else order = pool;
    gOrder = order;
    gRunPos = 0;
    gOperator = av;
    llLinksetDataWrite(ORDER_KEY, order);
    integer first = llSubStringIndex(IDS, llGetSubString(gOrder, 0, 0));
    if (first >= 0) prepareSong(first, 0);
}

beginScan()
{
    gVerify = 0;
    gSelected = 0;
    gRunPos = 0;
    gReady = FALSE;
    gScanAt = 0;
    gScanTotal = -1;
    gScanSounds = 0;
    gScanPhase = 1;
    gCatalog = [];
    gOrder = "";
}

integer scanStep()
{
    if (llGetFreeMemory() < 2048) { gCatalog = []; llOwnerSay("scan abort: low mem"); return TRUE; }
    integer budget = 3;
    if (gScanPhase == 1)
    {
        if (gScanTotal < 0) gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
        while (gScanAt < gScanTotal && budget > 0)
        {
            --budget;
            string item = llGetInventoryName(INVENTORY_SOUND, gScanAt);
            integer part = partNum(item);
            if (part >= 0)
            {
                string tname = llGetSubString(noExt(item), 0, -5);
                integer at = trackIndex(tname);
                ++gScanSounds;
                if (gScanSounds > MAX_SOUNDS || (at < 0 && trackCount() >= MAX_TRACKS))
                {
                    gCatalog = [];
                    llOwnerSay("scan abort: limit exceeded sounds=" + (string)gScanSounds + " tracks=" + (string)trackCount());
                    return TRUE;
                }
                if (part > 127) part = 127;
                integer row = (gScanAt << 8) | 128;
                if (at >= 0) row = llList2Integer(gCatalog, at);
                if (!part) row = row & ~128;
                if (part > (row & 127)) row = (row & ~127) | part;
                row += 16777216;
                if (at < 0) gCatalog += [row];
                else gCatalog = llListReplaceList(gCatalog, [row], at, at);
            }
            ++gScanAt;
        }
        if (gScanAt < gScanTotal) return FALSE;
        gScanAt = 0;
        gScanPhase = 2;
        return FALSE;
    }
    while (gScanAt < trackCount() && budget > 0)
    {
        --budget;
        integer value = llList2Integer(gCatalog, gScanAt);
        integer required = trackParts(gScanAt);
        integer valid = (value >> 24) == required;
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
                gCatalog = llListReplaceList(gCatalog, [value & 16777215], gScanAt, gScanAt);
                gVerify = 0;
                ++gScanAt;
            }
        }
    }
    if (gScanAt == trackCount())
    {
        llOwnerSay("scan done: tracks=" + (string)trackCount() + " sounds=" + (string)gScanSounds);
        return TRUE;
    }
    return FALSE;
}

default
{
    state_entry()
    {
        loadCfg();
        llSetSoundQueueing(FALSE);
        llStopSound();
        llSetSoundRadius(gRadius);
        beginScan();
        pushStatus(TRUE);
        llOwnerSay("core free=" + (string)llGetFreeMemory() + " vol=" + (string)llRound(gVolume * 100.0) + "% rad=" + (string)llRound(gRadius) + "m");
        llSetTimerEvent(0.25);
    }

    on_rez(integer p) { llResetScript(); }

    changed(integer c)
    {
        if (c & CHANGED_OWNER) { stopAudio(TRUE); llResetScript(); return; }
        if (c & CHANGED_INVENTORY) { stopAudio(TRUE); beginScan(); pushStatus(TRUE); }
    }

    link_message(integer sender, integer num, string str, key id)
    {
        if (num != LINK_CMD) return;
        if (str == "STATUS") { pushStatus(TRUE); return; }
        if (llGetSubString(str, 0, 4) == "PAGE:") { sendPage((integer)llGetSubString(str, 5, -1), id); return; }
        if (str == "RELOAD") { stopAudio(TRUE); saveSetList(""); beginScan(); pushStatus(TRUE); return; }
        if (str == "STOP") { stopAudio(TRUE); pushStatus(TRUE); return; }
        if (str == "PAUSE") { if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; pushStatus(TRUE); } return; }
        if (str == "PLAY" || str == "PLAY_RSV")
        {
            if (gPhase == 0 && gReady && trackCount() > 0)
            {
                if (gPaused && str == "PLAY") { gOperator = id; prepareSong(gSelected, gClip); }
                else if (gSetList != "") startSet(gSetList, id);
                else if (str == "PLAY") startSet(allRefs(), id);
            }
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
                startSet(llGetSubString(IDS, idx, idx), id);
            return;
        }
        if (str == "NEXT")
        {
            integer n = llStringLength(gOrder);
            if (n > 0)
            {
                gRunPos = (gRunPos + 1) % n;
                integer idx = llSubStringIndex(IDS, llGetSubString(gOrder, gRunPos, gRunPos));
                if (idx >= 0) { gOperator = id; prepareSong(idx, 0); }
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
                if (idx >= 0) { gOperator = id; prepareSong(idx, 0); }
            }
            return;
        }
        if (str == "VOL-") { gVolume -= 0.1; if (gVolume < 0.1) gVolume = 0.1; saveCfg(); pushStatus(TRUE); return; }
        if (str == "VOL+") { gVolume += 0.1; if (gVolume > 1.0) gVolume = 1.0; saveCfg(); pushStatus(TRUE); return; }
        if (str == "RAND") { gRandom = !gRandom; saveCfg(); pushStatus(TRUE); return; }
        if (str == "REP") { gRepeat = (gRepeat + 1) % 3; saveCfg(); pushStatus(TRUE); return; }
        if (str == "RAD-") { gRadius -= 5.0; if (gRadius < 20.0) gRadius = 20.0; llSetSoundRadius(gRadius); saveCfg(); pushStatus(TRUE); return; }
        if (str == "RAD+") { gRadius += 5.0; if (gRadius > 100.0) gRadius = 100.0; llSetSoundRadius(gRadius); saveCfg(); pushStatus(TRUE); return; }
        if (str == "WAIT-") { gCacheWait -= 1.0; if (gCacheWait < 1.0) gCacheWait = 1.0; saveCfg(); pushStatus(TRUE); return; }
        if (str == "WAIT+") { gCacheWait += 1.0; if (gCacheWait > 20.0) gCacheWait = 20.0; saveCfg(); pushStatus(TRUE); return; }
        if (str == "TXT") { gHover = !gHover; saveCfg(); pushStatus(TRUE); return; }
        if (str == "DBG") { gTestMode = !gTestMode; pushStatus(TRUE); return; }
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
                saveSetList(llLinksetDataRead(SET_KEY));
                pushStatus(TRUE);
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
                llPreloadSound(clipName(gWarmIndex));
                ++gWarmIndex;
                gPreloadedThrough = gWarmIndex - 1;
                if (gWarmIndex == gWarmEnd) gWarmUntil = now + gCacheWait;
                pushStatus(FALSE);
                return;
            }
            if (now < gWarmUntil) return;
            llSetSoundQueueing(TRUE);
            gBeginAt = now + QUEUE_FLAG_WAIT;
            gPhase = 2;
            return;
        }
        if (gPhase == 2 && now >= gBeginAt)
        {
            gPhase = 3;
            llPlaySound(clipName(gClip), gVolume);
            gClipStart = now;
            gClipEnd = gClipStart + gSeconds;
            gQueuedClip = -1;
            pushStatus(TRUE);
            return;
        }
        if (gPhase != 3) return;
        if (now >= gClipEnd && gClip + 1 < count)
        {
            integer next = gClip + 1;
            if (gQueuedClip == -1) { llPlaySound(clipName(next), gVolume); gQueuedClip = next; }
            ++gClip;
            gClipStart = now;
            gClipEnd = gClipStart + gSeconds;
            gQueuedClip = -1;
            pushStatus(TRUE);
            return;
        }
        if (gClip == count - 1 && now >= gClipEnd + FINISH_GRACE)
        {
            if (gRepeat == 1) prepareSong(gSelected, 0);
            else if (gRepeat == 2 && llStringLength(gOrder) > 0)
            {
                gRunPos = (gRunPos + 1) % llStringLength(gOrder);
                prepareSong(llSubStringIndex(IDS, llGetSubString(gOrder, gRunPos, gRunPos)), 0);
            }
            else if (gRunPos + 1 < llStringLength(gOrder))
            {
                ++gRunPos;
                prepareSong(llSubStringIndex(IDS, llGetSubString(gOrder, gRunPos, gRunPos)), 0);
            }
            else { clearPlayback(TRUE); pushStatus(TRUE); }
            return;
        }
        if (gClip + 1 < count && gQueuedClip == -1 && now >= gClipStart + QUEUE_MIN_PLAY && gClipEnd - now <= QUEUE_LEAD)
        {
            llPlaySound(clipName(gClip + 1), gVolume);
            gQueuedClip = gClip + 1;
            return;
        }
        if (gPreloadedThrough < count - 1 && gPreloadedThrough < gClip + PRELOAD_AHEAD && gClipEnd - now > 1.2)
        {
            integer nx = gPreloadedThrough + 1;
            if (nx <= gClip) nx = gClip + 1;
            if (nx < count) { llPreloadSound(clipName(nx)); gPreloadedThrough = nx; }
        }
    }
}