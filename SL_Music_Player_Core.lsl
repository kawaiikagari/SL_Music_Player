// SL_Music_Player_Core | Version: v0.9.57
// Put Core, List, UI, and sounds in the root prim of a dedicated linkset.

integer NOW_PLAYING_TITLE_BYTES = 64; // UTF-8 display limit (1-64 bytes).

float gSeconds = 29.5;
float QUEUE_LEAD = 8.0; // Seconds before the estimated part end to submit the next part.
float QUEUE_FLAG_WAIT = 0.75;
float QUEUE_SLOT_WAIT = 1.10;
float QUEUE_RESET_LEAD = 0.5;
float FINISH_GRACE = 1.0;

float OPERATOR_LIMIT = 20.0;
integer gTesting;
key gOperator = NULL_KEY;
key gPendingPlay = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer SCAN_MIN_FREE = 1536;
integer gScanFailed;

string gPlaybackTracks;
key gScanRequest;
string gScanCommand;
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
integer gQueueInvalidated;
integer gQueueRestart;
integer gEditsSent;
integer gEditsApplied;
integer gPreloadedThrough = -1;
integer gRepeat = 0;
integer gRandom = 0;
float gVolume = 1.0;
integer gQueuedGainChanged;
integer gHover = TRUE;
integer gReady = FALSE;
integer gLastSig = -1;

integer LINK_CMD = 9001;
integer LINK_STATUS = 9002;
integer LINK_SCAN = 9005;
integer LINK_CATALOG = 9006;
integer LINK_LIST_OP = 9007;

string noExt(string s)
{
    if (llToLower(llGetSubString(s, -4, -1)) == ".wav")
        return llDeleteSubString(s, -4, -1);
    return s;
}

integer trackCount() { return llStringLength(gPlaybackTracks) / 2; }

integer trackRow(integer t)
{
    integer offset = t * 2;
    return (llOrd(gPlaybackTracks, offset) - 256) |
        ((llOrd(gPlaybackTracks, offset + 1) - 256) << 12);
}

integer trackMax(integer t) { return trackRow(t) & 127; }
integer trackFirst(integer t) { return (trackRow(t) >> 7) & 1; }
integer trackParts(integer t) { return trackMax(t) + 1 - trackFirst(t); }

string trackTitle(integer t)
{
    string raw = llGetInventoryName(INVENTORY_SOUND, (trackRow(t) >> 8) & 65535);
    return llGetSubString(noExt(raw), 0, -5);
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

integer queueUpdating()
{
    return gEditsSent != gEditsApplied || gQueueInvalidated || gQueueRestart;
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
    else if (trackCount() > 0) title = trackTitle(gSelected);
    llMessageLinked(LINK_THIS, LINK_STATUS, (string)gReady + "|" + (string)trackCount() + "|" + (string)gRandom + "|" + (string)gRepeat + "|" + (string)llRound(gVolume * 100.0) + "|" + effectiveSetRefs() + "|" + (string)llRound(gCacheWait) + "|" + (string)gSeconds + "|" + llStringToBase64(title) + "|" + (string)llRound(OPERATOR_LIMIT) + "|" + (string)playback + "|" + (string)NOW_PLAYING_TITLE_BYTES + "|" + (string)(gClip + 1) + "|" + (string)gHover + "|" + (string)queueUpdating(), reply);
}

pushStatus(integer force)
{
    sendStatus(force, NULL_KEY);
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
    gQueueInvalidated = FALSE;
    gQueueRestart = FALSE;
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

flushAudioQueue()
{
    llSetSoundQueueing(FALSE);
    llStopSound();
    llSleep(0.2);
    llStopSound();
}

stopAudio(integer rewind)
{
    flushAudioQueue();
    clearPlayback(rewind);
    clearLookahead();
}

prepareSongState(integer index, integer firstClip, integer natural)
{
    integer warmed = 0;
    if (natural && index == gLookTrack && firstClip == 0) warmed = gLookParts;
    gLookTrack = -1;
    gLookParts = 0;
    if (natural)
    {
        if (gPhase == 3) flushAudioQueue();
        clearPlayback(FALSE);
    }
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

integer rebuildRemainingOrder(string refs)
{
    string current = llGetSubString(IDS, gSelected, gSelected);
    if (llSubStringIndex(refs, current) < 0) return FALSE;
    string played = "";
    string remaining = "";
    integer i;
    for (i = 0; i < llStringLength(refs); ++i)
    {
        string ref = llGetSubString(refs, i, i);
        integer position = llSubStringIndex(gOrder, ref);
        if (position < 0 || position > gRunPos) remaining += ref;
    }
    for (i = 0; i < gRunPos; ++i)
    {
        string ref = llGetSubString(gOrder, i, i);
        if (llSubStringIndex(refs, ref) >= 0) played += ref;
    }
    gRunPos = llStringLength(played);
    gRunRandom = gRandom && llStringLength(refs) >= 2;
    gOrder = played + current + makeOrder(remaining, gRunRandom, -1);
    clearLookahead();
    return TRUE;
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
    if (queueUpdating())
    {
        gPendingPlay = av;
        sendStatus(TRUE, av);
        return;
    }
    if (!operatorNearby(av))
    {
        llRegionSayTo(av, 0, "離脱距離未満で操作 / Stay closer than " + (string)llRound(OPERATOR_LIMIT) + "m.");
        return;
    }
    if (gPaused) { gOperator = av; playRunPosition(gRunPos, gClip, FALSE); }
    else startCurrentSet(av, FALSE);
}

publishQueueStatus()
{
    pushStatus(TRUE);
    if (gReady && !queueUpdating() && gPendingPlay != NULL_KEY)
    {
        key av = gPendingPlay;
        gPendingPlay = NULL_KEY;
        requestPlay(av);
    }
}

requestScan(string command)
{
    if (!gReady && gScanCommand == "BOOT") command = "BOOT";
    stopAudio(TRUE);
    gReady = FALSE;
    gScanFailed = FALSE;
    gSelected = 0;
    gPlaybackTracks = "";
    gSetList = "";
    gEditsSent = 0;
    gEditsApplied = 0;
    gScanCommand = command;
    gScanRequest = llGenerateKey();
    llMessageLinked(LINK_THIS, LINK_SCAN, gScanCommand, gScanRequest);
    pushStatus(TRUE);
}

catalogMessage(string response, key request)
{
    if (response == "O")
    {
        if (gReady) requestScan("RELOAD");
        else llMessageLinked(LINK_THIS, LINK_SCAN, gScanCommand, gScanRequest);
        return;
    }
    if (request != gScanRequest) return;
    string kind = llGetSubString(response, 0, 0);
    if (kind == "S" && gReady && !gScanFailed)
    {
        integer separator = llSubStringIndex(response, "|");
        if (separator < 2) return;
        integer edit = (integer)llGetSubString(response, 1, separator - 1);
        if (edit <= gEditsApplied || edit > gEditsSent) return;
        gEditsApplied = edit;
        string selection = llDeleteSubString(response, 0, separator);
        if (selection == gSetList) { publishQueueStatus(); return; }
        string previous = effectiveSetRefs();
        gSetList = selection;
        string refs = effectiveSetRefs();
        if (gPhase || gPaused)
        {
            integer currentRemains = TRUE;
            if (refs != previous) currentRemains = rebuildRemainingOrder(refs);
            if (!currentRemains)
            {
                if (gPhase)
                {
                    if (startSet(refs, gOperator, FALSE)) return;
                }
                stopAudio(TRUE);
            }
            else if (gPhase == 3 && gQueuedClip >= 0) gQueueInvalidated = TRUE;
        }
        publishQueueStatus();
        return;
    }
    if (gReady || (kind != "R" && kind != "F")) return;
    gReady = TRUE;
    gScanFailed = kind == "F";
    if (gScanFailed) gPendingPlay = NULL_KEY;
    else
    {
        integer separator = llSubStringIndex(response, "|");
        if (separator > 1) gPlaybackTracks = llGetSubString(response, 1, separator - 1);
        if (separator + 1 < llStringLength(response))
            gSetList = llGetSubString(response, separator + 1, -1);
    }
    publishQueueStatus();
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
    requestScan("RELOAD");
    return FALSE;
}

restartInvalidatedQueue(float now, integer count)
{
    if (now < gClipEnd - QUEUE_RESET_LEAD) return;
    if (now >= gClipEnd && gQueuedClip >= 0)
    {
        // The viewer may already have started this part. Never submit it again.
        gClip = gQueuedClip;
        gQueuedClip = -1;
        gClipEnd += gSeconds;
    }
    else if (gClip + 1 < count)
    {
        integer next = gClip + 1;
        flushAudioQueue();
        clearPlayback(FALSE);
        gClip = next;
        llSetSoundQueueing(TRUE);
        gNextSoundAt = llGetTime() + QUEUE_FLAG_WAIT;
        gPhase = 2;
        gQueueRestart = TRUE;
    }
    else gQueueInvalidated = FALSE;
    pushStatus(TRUE);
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
        llOwnerSay("Core v0.9.57 boot free=" + (string)llGetFreeMemory());
        integer saved = (integer)llLinksetDataRead("SLMP.leave");
        if (saved >= 1 && saved <= 256) OPERATOR_LIMIT = (float)saved;
        llSetSoundQueueing(FALSE);
        llStopSound();
        llSetSoundRadius(20.0);
        requestScan("BOOT");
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
        if (c & CHANGED_INVENTORY) requestScan("RELOAD");
    }

    link_message(integer sender, integer num, string str, key id)
    {
        if (num == LINK_CATALOG) { catalogMessage(str, id); return; }
        if (num != LINK_CMD) return;
        if (llGetSubString(str, 0, 4) == "PAGE:")
        {
            if (gReady) llMessageLinked(LINK_THIS, LINK_LIST_OP, (string)gScanRequest + "|0|" + str, id);
            return;
        }
        if (str == "RSV_ALL" || str == "RSV_CLR" || llGetSubString(str, 0, 7) == "RSV_TOG:"
            || llGetSubString(str, 0, 3) == "SEL:")
        {
            if (gReady && !gScanFailed)
            {
                ++gEditsSent;
                pushStatus(TRUE);
                llMessageLinked(LINK_THIS, LINK_LIST_OP, (string)gScanRequest + "|" + (string)gEditsSent + "|" + str, id);
            }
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
        if (str == "RELOAD") { requestScan("RELOAD"); return; }
        if (str == "STOP") { stopAudio(TRUE); pushStatus(TRUE); return; }
        if (str == "PAUSE")
        {
            gPendingPlay = NULL_KEY;
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; pushStatus(TRUE); }
            return;
        }
        if (str == "PLAY") { requestPlay(id); return; }
        if (str == "NEXT" || str == "PREV")
        {
            if (queueUpdating()) { sendStatus(TRUE, id); return; }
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
        if (!gReady || (!gPhase && !gPaused)) return;
        if (!operatorNearby(gOperator)) { stopAudio(TRUE); pushStatus(TRUE); return; }
        float now = llGetTime();
        if (!gPhase) return;
        if (gEditsSent != gEditsApplied) return;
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
            if (gQueueRestart)
            {
                gQueueRestart = FALSE;
                pushStatus(TRUE);
            }
            if (!playClip(gClip)) return;
            float startedAt = llGetTime();
            gClipEnd = startedAt + gSeconds;
            gNextSoundAt = startedAt + 0.25;
            gQueuedClip = -1;
            pushStatus(TRUE);
            return;
        }
        if (gPhase != 3) return;
        if (gQueueInvalidated)
        {
            restartInvalidatedQueue(now, count);
            return;
        }
        if (now >= gClipEnd && gClip + 1 < count)
        {
            integer next = gClip + 1;
            float boundary = gClipEnd;
            if (gQueuedClip != next)
            {
                if (gQueuedClip >= 0)
                {
                    llOwnerSay("Core queue mismatch: expected part " + (string)(next + 1)
                        + ", queued part " + (string)(gQueuedClip + 1));
                    stopAudio(TRUE);
                    pushStatus(TRUE);
                    return;
                }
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
            else { stopAudio(TRUE); pushStatus(TRUE); }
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
