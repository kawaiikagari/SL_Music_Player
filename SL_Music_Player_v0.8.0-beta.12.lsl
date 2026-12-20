// SL_Music_Player | Version: v0.8.0-beta.12
// Install in a dedicated player object. Rez/reset clears only player-owned keys.
// Second Life / Mono LSL. Put this script and sounds together in the root prim.

float gSeconds = 29.5;
string SECONDS_KEY = "SL_Music_Player.seconds";
float QUEUE_LEAD = 30.0;
float QUEUE_MIN_PLAY = 0.25;
float QUEUE_FLAG_WAIT = 0.75;
float FINISH_GRACE = 1.0;

string VERSION = "v0.8.0-beta.12";
integer gTestMode = FALSE;
float OPERATOR_LIMIT = 20.0;
key gOperator = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 20;

integer gMinFree = 65536;
float gMemoryAt;
list gCatalog;
string gSessions;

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
string IDS = "ABCDEFGHIJKLMNOPQRST";
string gReserved;
string gOrder;
integer gRunRandom;
integer gLookTrack = -1;
integer gLookCount;
integer gNextFirst = -1;
string ORDER_KEY = "SL_Music_Player.order";
integer gReady;
integer gScanAt;
integer gScanTotal;
integer gScanSounds;
integer gScanPhase;
integer gMemoryBlocked;
string SET_KEY = "SL_Music_Player.index";
integer gRunPos;
integer gRandom;
float gVolume = 1.0;
float gRadius = 20.0;
integer gHover = TRUE;
integer gChannel;
float gTouchCheckAt;

integer gVerify;
integer gRestore;

configureTouch()
{
    llSetClickAction(CLICK_ACTION_TOUCH);
    if (llGetLinkNumber() > 1)
        llSetLinkPrimitiveParamsFast(LINK_ROOT, [43, CLICK_ACTION_TOUCH]);
    gTouchCheckAt = llGetTime() + 2.0;
}

checkTouch()
{
    gTouchCheckAt = llGetTime() + 2.0;
    if (llList2Integer(llGetLinkPrimitiveParams(LINK_THIS, [43]), 0) != CLICK_ACTION_TOUCH)
        llSetClickAction(CLICK_ACTION_TOUCH);
    if (llGetLinkNumber() > 1)
        if (llList2Integer(llGetLinkPrimitiveParams(LINK_ROOT, [43]), 0) != CLICK_ACTION_TOUCH)
            llSetLinkPrimitiveParamsFast(LINK_ROOT, [43, CLICK_ACTION_TOUCH]);
}

notify(string message)
{
    if (gTestMode) llOwnerSay(message);
}

string withoutExtension(string item)
{
    if (llToLower(llGetSubString(item, -4, -1)) == ".wav")
        return llDeleteSubString(item, -4, -1);
    return item;
}

integer partNumber(string item)
{
    string stem = withoutExtension(item);
    integer n = llStringLength(stem);
    if (n < 5 || llGetSubString(stem, -4, -4) != "_") return -1;
    string digits = llGetSubString(stem, -3, -1);
    integer i;
    for (i = 0; i < 3; ++i)
    {
        if (llSubStringIndex("0123456789", llGetSubString(digits, i, i)) < 0)
            return -1;
    }
    return (integer)digits;
}

string songTitle(string item)
{
    string stem = withoutExtension(item);
    return llGetSubString(stem, 0, -5);
}

integer trackCount() { return llGetListLength(gCatalog); }
integer trackMax(integer track) { return llList2Integer(gCatalog, track) & 127; }
integer trackFirst(integer track) { return (llList2Integer(gCatalog, track) >> 7) & 1; }

string trackTitle(integer track)
{
    return songTitle(llGetInventoryName(INVENTORY_SOUND, (llList2Integer(gCatalog, track) >> 8) & 65535));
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

string refAt(string refs, integer pos) { return llGetSubString(refs, pos, pos); }
string refID(integer track) { return refAt(IDS, track); }
integer trackAt(string refs, integer pos) { return llSubStringIndex(IDS, refAt(refs, pos)); }

string partName(integer track, integer part)
{
    string stem = trackTitle(track) + "_" + llGetSubString("00" + (string)part, -3, -1);
    if (llGetInventoryType(stem) == INVENTORY_SOUND) return stem;
    string wav = stem + ".wav";
    if (llGetInventoryType(wav) == INVENTORY_SOUND) return wav;
    return "";
}

integer trackParts(integer track)
{
    return trackMax(track) + 1 - trackFirst(track);
}

string soundName(integer track, integer position)
{
    if (position < 0 || position >= trackParts(track)) return "";
    return partName(track, position + trackFirst(track));
}

string clipName(integer position)
{
    return soundName(gSelected, position);
}

integer memoryRoom()
{
    integer free = llGetFreeMemory();
    if (free >= 3072) return TRUE;
    if (!gMemoryBlocked) llOwnerSay("Low mem:" + (string)free);
    gMemoryBlocked = TRUE;
    return FALSE;
}

beginScan()
{
    gVerify = 0;
    gSelected = 0;
    gRunPos = 0;
    gSessions = "";
    gReady = FALSE;
    gMemoryBlocked = FALSE;
    gScanAt = 0;
    gScanTotal = -1;
    gScanSounds = 0;
    gScanPhase = 1;
    gCatalog = [];
    gReserved = "";
    gOrder = "";
    gNextFirst = -1;
}

integer scanStep()
{
    if (!memoryRoom()) { gCatalog = []; return TRUE; }
    integer budget = 6;
    if (gScanPhase == 1)
    {
        if (gScanTotal < 0) gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
        while (gScanAt < gScanTotal && budget > 0)
        {
            --budget;
            string item = llGetInventoryName(INVENTORY_SOUND, gScanAt);
            integer part = partNumber(item);
            if (part >= 0)
            {
                integer at = trackIndex(songTitle(item));
                ++gScanSounds;
                if (gScanSounds > MAX_SOUNDS || gScanAt > 65535 || (at < 0 && trackCount() >= MAX_TRACKS))
                {
                    llOwnerSay("Limit 120/20");
                    gCatalog = [];
                    return TRUE;
                }
                if (part > MAX_SOUNDS) part = 127;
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
        if (valid) valid = soundName(gScanAt, gVerify) != "";
        if (!valid)
        {
            if (gTestMode) notify("Invalid:" + trackTitle(gScanAt));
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
    return gScanAt == trackCount();
}

saveSettings()
{
    string value = llList2Json(JSON_ARRAY, [gRandom, gRepeat, gVolume, gRadius, gCacheWait, gHover, gTestMode]);
    if (llLinksetDataWrite("SL_Music_Player.settings", value) != 0
        && llLinksetDataRead("SL_Music_Player.settings") != value)
        llOwnerSay("Save err");
}

sampleMemory()
{
    integer free = llGetFreeMemory();
    if (free < gMinFree) gMinFree = free;
    if (gTestMode && llGetTime() >= gMemoryAt)
    {
        gMemoryAt = llGetTime() + 15.0;
        llOwnerSay("MEM " + (string)free + "/" + (string)gMinFree);
    }
}

string repeatText()
{
    if (gRepeat == 1) return "One";
    if (gRepeat == 2) return "All";
    return "OFF";
}

string stateText()
{
    if (!gReady) return "Loading";
    if (gMemoryBlocked) return "LowMem";
    if (gPhase == 1) return "Pre " + (string)(gWarmIndex - gClip) + "/" + (string)(gWarmEnd - gClip);
    if (gPhase == 2) return "Prep";
    if (gPhase == 3) return "Play " + (string)(gClip + 1) + "/" + (string)trackParts(gSelected);
    if (gPaused) return "Paused";
    return "Stop";
}

updateHover()
{
    if (!gHover) { llSetText("", ZERO_VECTOR, 0.0); return; }
    string title = "NoSound";
    if (gReady && trackCount() > 0) title = trackTitle(gSelected);
    llSetText(llGetSubString(title, 0, 19) + "\n" + stateText()
        + "\nV" + (string)llRound(gVolume * 100.0) + "% R:" + repeatText(),
        <0.9, 0.85, 0.65>, 1.0);
}

integer operatorNearby(key avatar)
{
    if (avatar == NULL_KEY) return FALSE;
    list details = llGetObjectDetails(avatar, [OBJECT_POS]);
    if (llGetListLength(details) != 1) return FALSE;
    if (llGetAgentSize(avatar) == ZERO_VECTOR) return FALSE;
    return llVecDist(llGetPos(), llList2Vector(details, 0)) < OPERATOR_LIMIT;
}

clearPlaybackState(integer rewind)
{
    gLookTrack = -1;
    gLookCount = 0;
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
    clearPlaybackState(rewind);
}

prepareSongState(integer index, integer firstClip)
{
    integer warmed = 0;
    if (firstClip == 0 && index == gLookTrack) warmed = gLookCount;
    clearPlaybackState(FALSE);
    integer count = trackCount();
    if (count == 0) { updateHover(); return; }
    if (index < 0) index = count - 1;
    if (index >= count) index = 0;
    gSelected = index;
    if (!trackParts(gSelected))
    {
        clearPlaybackState(TRUE);
        updateHover();
        return;
    }
    if (firstClip < 0 || firstClip >= trackParts(gSelected)) firstClip = 0;
    gClip = firstClip;
    gWarmIndex = gClip + warmed;
    gPreloadedThrough = gWarmIndex - 1;
    gWarmEnd = gClip + PRELOAD_AHEAD + 1;
    if (gWarmEnd > trackParts(gSelected)) gWarmEnd = trackParts(gSelected);
    gWarmUntil = 0.0;
    if (gWarmIndex == gWarmEnd) gWarmUntil = llGetTime() + gCacheWait;
    gPhase = 1;
    updateHover();
}

prepareSong(integer index, integer firstClip)
{
    stopAudio(FALSE);
    prepareSongState(index, firstClip);
}

reserveNext(integer next)
{
    if (gQueuedClip != -1) return;
    if (next != gClip + 1 || next >= trackParts(gSelected)) return;
    llPlaySound(clipName(next), gVolume);
    gQueuedClip = next;
    if (gTestMode) llOwnerSay("Q " + (string)next);
}

preloadFuture(integer count)
{
    integer target = gClip + PRELOAD_AHEAD;
    if (target >= count) target = count - 1;
    integer next = gPreloadedThrough + 1;
    if (next <= gClip) next = gClip + 1;
    if (next <= target)
    {
        llPreloadSound(clipName(next));
        gPreloadedThrough = next;
    }
}

integer sessionIndex(key avatar) { return llSubStringIndex(gSessions, (string)avatar); }

setSession(key avatar, integer menu, integer page)
{
    integer i = sessionIndex(avatar);
    if (i >= 0) gSessions = llDeleteSubString(gSessions, i, i + 47);
    if (llStringLength(gSessions) >= 192) gSessions = llDeleteSubString(gSessions, 0, 47);
    gSessions += (string)avatar + (string)menu + (string)(page + 1)
        + llGetSubString("0000000000" + (string)((integer)llGetTime() + 120), -10, -1);
}

string SLOTS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

string rowKey(string slot) { return "SL_Music_Player.song." + slot; }

integer put(string name, string value)
{
    if (value == JSON_INVALID) return FALSE;
    integer status = llLinksetDataWrite(name, value);
    if (!status) return TRUE;
    if (llLinksetDataRead(name) == value) return TRUE;
    llOwnerSay("Err:" + name);
    return FALSE;
}

string songRow(integer number, integer track)
{
    return llGetSubString("0" + (string)number, -2, -1) + "|" + trackTitle(track)
        + "|" + llGetSubString("00" + (string)trackMax(track), -3, -1);
}

string rowTitle(string row) { return llGetSubString(row, 3, -5); }

string directoryRefs(string doc, integer queue)
{
    if (refAt(doc, 0) != "!") return "";
    integer sep = llSubStringIndex(doc, ":");
    if (sep < 4 || sep > 24 || llStringLength(doc) - sep > 21) return "";
    if (queue)
    {
        if (sep + 1 == llStringLength(doc)) return "";
        return llGetSubString(doc, sep + 1, -1);
    }
    if (sep == 4) return "";
    return llGetSubString(doc, 4, sep - 1);
}

string options() { return "!" + (string)gRandom + (string)gRepeat; }

dropRows(string old, string keep)
{
    integer i;
    for (i = 0; i < llStringLength(old); ++i)
    {
        string id = refAt(old, i);
        if (llSubStringIndex(SLOTS, id) >= 0 && llSubStringIndex(keep, id) < 0)
            llLinksetDataDelete(rowKey(id));
    }
}

integer selectSet(string tracks, string source)
{
    if (!gReady || gMemoryBlocked || llStringLength(tracks) > MAX_TRACKS) return FALSE;
    string doc = llLinksetDataRead(SET_KEY);
    string queue = directoryRefs(doc, TRUE);
    string prior = directoryRefs(doc, FALSE);
    string old = prior + queue;
    doc = "";
    string rows = "";
    integer i;
    integer slot = 0;
    for (i = 0; i < llStringLength(tracks); ++i)
    {
        integer track = trackAt(tracks, i);
        if (track < 0 || track >= trackCount() || llSubStringIndex(tracks, refAt(tracks, i)) != i
            || llGetFreeMemory() < 2048)
        {
            dropRows(rows, old);
            return FALSE;
        }
        string row = songRow(i + 1, track);
        string id = "";
        if (i < llStringLength(prior))
        {
            string previous = refAt(prior, i);
            if (llLinksetDataRead(rowKey(previous)) == row) id = previous;
        }
        if (id == "")
        {
            while (slot < 62 && llSubStringIndex(old, refAt(SLOTS, slot)) >= 0) ++slot;
            if (slot >= 62) { dropRows(rows, old); return FALSE; }
            id = refAt(SLOTS, slot);
            ++slot;
            if (!put(rowKey(id), row)) { dropRows(rows, old); return FALSE; }
        }
        rows += id;
    }
    if (source == "reservation") queue = rows;
    else if (queue != "")
    {
        string refs = "";
        for (i = 0; i < llStringLength(queue); ++i)
        {
            string keyID = refAt(queue, i);
            integer t = trackIndex(rowTitle(llLinksetDataRead(rowKey(keyID))));
            integer pos = -1;
            if (t >= 0) pos = llSubStringIndex(tracks, refID(t));
            if (pos >= 0) keyID = refAt(rows, pos);
            refs += keyID;
        }
        queue = refs;
    }
    doc = options() + refAt(source, 0) + rows + ":" + queue;
    if (!put(SET_KEY, doc)) { dropRows(rows, old); return FALSE; }
    dropRows(old, rows + queue);
    return TRUE;
}

string readRefs(string doc, integer queue)
{
    if (refAt(doc, 0) != "!") return "";
    string slots = directoryRefs(doc, queue);
    string refs = "";
    integer i;
    for (i = 0; i < llStringLength(slots); ++i)
    {
        string row = llLinksetDataRead(rowKey(refAt(slots, i)));
        integer t = trackIndex(rowTitle(row));
        if (t < 0) { if (!queue) return ""; }
        else
        {
            if (!queue)
            {
                if (row != songRow(i + 1, t)) return "";
                if (llSubStringIndex(refs, refID(t)) >= 0) return "";
            }
            refs += refID(t);
        }
    }
    return refs;
}

loadReservations()
{
    gReserved = readRefs(llLinksetDataRead(SET_KEY), TRUE);
}

integer updateSelectionOptions()
{
    string doc = llLinksetDataRead(SET_KEY);
    if (doc == "") return TRUE;
    return put(SET_KEY, options() + llGetSubString(doc, 3, -1));
}

integer nextFirst()
{
    integer n = llStringLength(gOrder);
    if (!gRunRandom || n < 2) return trackAt(gOrder, 0);
    if (gNextFirst < 0) gNextFirst = trackAt(gOrder, (integer)llFrand(n - 1));
    return gNextFirst;
}

integer freeze(string tracks, integer random, integer first)
{
    integer n = llStringLength(tracks);
    if (n < 1 || n > MAX_TRACKS) return FALSE;
    string pool = tracks;
    string order = "";
    string numbers = "";
    string positions = "";
    integer i;
    for (i = 0; i < n; ++i)
    {
        integer pos = 0;
        if (i == 0 && first >= 0) pos = llSubStringIndex(pool, refID(first));
        else if (random && n - i > 1) pos = (integer)llFrand(n - i);
        if (pos < 0) return FALSE;
        string id = refAt(pool, pos);
        order += id;
        pool = llDeleteSubString(pool, pos, pos);
        if (i) { numbers += ","; positions += ","; }
        numbers += (string)(trackAt(tracks, i) + 1);
        positions += (string)llSubStringIndex(tracks, id);
    }
    if (!put(ORDER_KEY, "{\"catalog_numbers\":[" + numbers + "],\"play_order\":[" + positions + "]}")) return FALSE;
    gOrder = order;
    gRunRandom = random;
    gRunPos = 0;
    gNextFirst = -1;
    return TRUE;
}

integer nextRunTrack()
{
    integer n = llStringLength(gOrder);
    if (!n) return -1;
    if (gRunPos + 1 < n) ++gRunPos;
    else
    {
        if (gRepeat != 2) return -1;
        string doc = llLinksetDataRead(ORDER_KEY);
        string tracks = "";
        integer i;
        for (i = 0; i < n; ++i)
        {
            integer t = (integer)llJsonGetValue(doc, ["catalog_numbers", i]) - 1;
            if (t < 0 || llSubStringIndex(gOrder, refID(t)) < 0) return -1;
            tracks += refID(t);
        }
        if (!freeze(tracks, gRunRandom, nextFirst())) return -1;
    }
    return trackAt(gOrder, gRunPos);
}

integer previousRunTrack()
{
    if (gOrder == "") return -1;
    if (gRunPos > 0) --gRunPos;
    return trackAt(gOrder, gRunPos);
}

startRun(key avatar)
{
    string doc = llLinksetDataRead(SET_KEY);
    integer random = refAt(doc, 1) == "1";
    string tracks = readRefs(doc, FALSE);
    doc = "";
    if (tracks == "")
    {
        llRegionSayTo(avatar, 0, "Select tracks");
        return;
    }
    if (!freeze(tracks, random, -1)) return;
    gOperator = avatar;
    prepareSong(trackAt(gOrder, 0), 0);
}

preloadAcrossTrack(integer count)
{
    integer slots = PRELOAD_AHEAD - (count - gClip - 1);
    if (slots <= 0 || gPreloadedThrough < count - 1) return;
    integer upcoming = -1;
    if (gRepeat == 1) upcoming = gSelected;
    else if (gRunPos + 1 < llStringLength(gOrder)) upcoming = trackAt(gOrder, gRunPos + 1);
    else if (gRepeat == 2 && gOrder != "") upcoming = nextFirst();
    if (upcoming < 0) return;
    if (gLookTrack != upcoming) { gLookTrack = upcoming; gLookCount = 0; }
    if (gLookCount >= slots || gLookCount >= trackParts(upcoming)) return;
    llPreloadSound(soundName(upcoming, gLookCount));
    ++gLookCount;
}

openHome(key avatar, integer page)
{
    list buttons = ["Play","Pause","Stop","Prev","Next","Tracks","Vol-","Vol+","Mode","Set","Queue","Close"];
    string text = "MP " + VERSION + "\n" + stateText();
    if (gReady && trackCount() > 0 && !gHover)
        text += "\n" + llGetSubString(trackTitle(gSelected), 0, 19);
    setSession(avatar, 0, page);
    llDialog(avatar, text, buttons, gChannel);
}

showHome(key avatar)
{
    openHome(avatar, 0);
}

showMenu(key avatar, integer menu, integer page)
{
    if (menu == 0) { showHome(avatar); return; }
    integer count = trackCount();
    string text = "";
    list buttons;
    if (menu == 1 || menu == 5)
    {
        integer pages = (count + 3) / 4;
        if (pages < 1) pages = 1;
        if (page < 0) page = pages - 1;
        if (page >= pages) page = 0;
        text = "Tracks " + (string)(page + 1) + "/" + (string)pages;
        integer i;
        for (i = 0; i < 4 && page * 4 + i < count; ++i)
        {
            string number = (string)(i + 1);
            string mark = "";
            if (menu == 5 && llSubStringIndex(gReserved, refID(page * 4 + i)) >= 0)
                mark = "[" + (string)(llSubStringIndex(gReserved, refID(page * 4 + i)) + 1) + "] ";
            text += "\n" + number + ": " + mark + llGetSubString(trackTitle(page * 4 + i), 0, 15);
            buttons += [number];
        }
        buttons += ["PrevPg","NextPg","Back","Stop","Close"];
        if (menu == 5) buttons += ["AllQ","ClrQ","PlayQ"];
    }
    else if (menu == 4)
    {
        text = "Rsv:" + (string)llStringLength(gReserved) + " Ord:" + (string)gRandom + " Rep:" + repeatText();
        buttons = ["Track","Queue","PlayQ","PlayAll","Seq","Rand","Rep","Back","Close"];
    }
    else if (menu == 2)
    {
        text = "Rad:" + (string)llRound(gRadius) + " Wait:" + (string)llRound(gCacheWait) + " Sec:" + (string)gSeconds;
        buttons = ["Rad-","Rad+","Txt","Wait-","Wait+","Reload","Dbg","Back","Stop","Close"];
        if (avatar == llGetOwner()) buttons += ["Sec"];
    }
    else { showHome(avatar); return; }
    setSession(avatar, menu, page);
    llDialog(avatar, text, buttons, gChannel);
}

reloadPlayer(integer restore)
{
    if (gPhase || gPaused) stopAudio(TRUE);
    else clearPlaybackState(TRUE);
    beginScan();
    gRestore = restore;
    configureTouch();
}

clearPlayerData()
{
    llLinksetDataDelete(SET_KEY);
    llLinksetDataDelete(ORDER_KEY);
    llLinksetDataDelete(SECONDS_KEY);
    llLinksetDataDelete("SL_Music_Player.settings");
}

default
{
    state_entry()
    {
        clearPlayerData();
        gChannel = -1000000 - (integer)llFrand(1900000000.0);
        llListen(gChannel, "", NULL_KEY, "");
        llSetTouchText("Music");
        llSetSoundQueueing(FALSE);
        llStopSound();
        reloadPlayer(FALSE);
        llSetSoundRadius(gRadius);
        llOwnerSay("b12 free=" + (string)llGetFreeMemory());
        llSetTimerEvent(0.10);
    }

    on_rez(integer start_parameter)
    {
        llResetScript();
    }

    changed(integer change)
    {
        if (change & CHANGED_OWNER)
        {
            stopAudio(TRUE);
            llResetScript();
            return;
        }
        if (change & CHANGED_INVENTORY) reloadPlayer(TRUE);
        else if (change & CHANGED_LINK) configureTouch();
    }

    touch_end(integer total_number)
    {
        integer i;
        for (i = 0; i < total_number; ++i) showHome(llDetectedKey(i));
    }

    listen(integer channel, string name, key id, string message)
    {
        if (channel != gChannel) return;
        integer session = sessionIndex(id);
        if (message == "Close")
        {
            if (session >= 0) gSessions = llDeleteSubString(gSessions, session, session + 47);
            return;
        }
        if (!operatorNearby(id))
        {
            llRegionSayTo(id, 0, "Within 20m");
            return;
        }
        if (session < 0) { showHome(id); return; }
        if (llGetTime() > (float)llGetSubString(gSessions, session + 38, session + 47)) { showHome(id); return; }
        integer menu = (integer)refAt(gSessions, session + 36);
        integer page = (integer)refAt(gSessions, session + 37) - 1;
        if (menu == 2 && message == "Reload")
        {
            reloadPlayer(TRUE);
            showHome(id);
            return;
        }
        if (menu == 3)
        {
            if (id != llGetOwner()) return;
            float seconds = (float)llStringTrim(message, STRING_TRIM);
            if (seconds < 2.0 || seconds > 30.0)
                llRegionSayTo(id, 0, "2-30s");
            else if (llLinksetDataWrite(SECONDS_KEY, (string)seconds) == 0)
            {
                stopAudio(TRUE);
                gSeconds = seconds;
                updateHover();
            }
            showMenu(id, 2, 0);
            return;
        }
        if (message == "Stop")
        {
            stopAudio(TRUE);
            updateHover();
            showMenu(id, menu, page);
            return;
        }
        if (message == "Back") { if (menu == 1 || menu == 5) showMenu(id, 4, 0); else showMenu(id, 0, 0); return; }
        if (menu == 4 || menu == 5)
        {
            if (message == "Track") { showMenu(id, 1, 0); return; }
            if (message == "Queue") { showMenu(id, 5, 0); return; }
            if (message == "Seq" || message == "Rand" || message == "Rep")
            {
                integer random = gRandom;
                integer repeat = gRepeat;
                if (message == "Rep") gRepeat = (gRepeat + 1) % 3;
                else gRandom = (message == "Rand");
                if (updateSelectionOptions()) saveSettings();
                else { gRandom = random; gRepeat = repeat; }
            }
            else if (message == "PlayAll")
            {
                if (gReady && trackCount() > 0)
                    if (selectSet(llGetSubString(IDS, 0, trackCount() - 1), "all")) startRun(id);
            }
            else if (message == "PlayQ")
            {
                if (gReady && trackCount() > 0)
                {
                    if (refAt(llLinksetDataRead(SET_KEY), 3) == "r") startRun(id);
                    else if (selectSet(gReserved, "reservation")) startRun(id);
                }
            }
        }
        if (menu == 1 || menu == 5)
        {
            string refs = gReserved;
            if (message == "PrevPg") --page;
            else if (message == "NextPg") ++page;
            else if (message == "AllQ") refs = llGetSubString(IDS, 0, trackCount() - 1);
            else if (message == "ClrQ") refs = "";
            else if ((integer)message >= 1 && (integer)message <= 4)
            {
                integer song = page * 4 + (integer)message - 1;
                if (song < trackCount())
                {
                    string token = refID(song);
                    if (menu == 1)
                    {
                        if (selectSet(token, "single")) startRun(id);
                        showHome(id);
                        return;
                    }
                    integer at = llSubStringIndex(refs, token);
                    if (at < 0) refs += token;
                    else refs = llDeleteSubString(refs, at, at);
                }
            }
            if (menu == 5 && (refs != gReserved || message == "ClrQ" || message == "AllQ"))
                if (selectSet(refs, "reservation")) gReserved = refs;
            updateHover();
            showMenu(id, menu, page);
            return;
        }
        if (menu == 2)
        {
            if (message == "Sec")
            {
                if (id != llGetOwner()) return;
                setSession(id, 3, 0);
                llTextBox(id, "2-30s", gChannel);
                return;
            }
            if (message == "Dbg") gTestMode = !gTestMode;
            else if (message == "Rad-") gRadius -= 5.0;
            else if (message == "Rad+") gRadius += 5.0;
            else if (message == "Wait-") gCacheWait -= 1.0;
            else if (message == "Wait+") gCacheWait += 1.0;
            else if (message == "Txt") gHover = !gHover;
            if (gRadius < 5.0) gRadius = 5.0;
            if (gRadius > 100.0) gRadius = 100.0;
            if (gCacheWait < 1.0) gCacheWait = 1.0;
            if (gCacheWait > 20.0) gCacheWait = 20.0;
            llSetSoundRadius(gRadius);
            saveSettings();
            updateHover();
            showMenu(id, 2, 0);
            return;
        }
        if (message == "Queue") { showMenu(id, 5, 0); return; }
        if (message == "Tracks") { showMenu(id, 1, 0); return; }
        if (message == "Mode") { showMenu(id, 4, 0); return; }
        if (message == "Set") { showMenu(id, 2, 0); return; }
        if (message == "Play")
        {
            if (gPhase == 0 && gReady && trackCount() > 0)
            {
                if (gPaused) { gOperator = id; prepareSong(gSelected, gClip); }
                else startRun(id);
            }
        }
        else if (message == "Pause")
        {
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; }
        }
        else if (message == "Prev" || message == "Next")
        {
            integer n = llStringLength(gOrder);
            if (n > 0)
            {
                integer next;
                if (message == "Prev") next = previousRunTrack();
                else next = nextRunTrack();
                if (next >= 0) { gOperator = id; prepareSong(next, 0); }
                else stopAudio(TRUE);
            }
            else
            {
                n = trackCount();
                integer step = 1;
                if (message == "Prev") step = -1;
                if (n > 0 && gReady)
                    if (selectSet(refID((gSelected + step + n) % n), "single")) startRun(id);
            }
        }
        else if (message == "Vol-") gVolume -= 0.1;
        else if (message == "Vol+") gVolume += 0.1;
        if (gVolume < 0.0) gVolume = 0.0;
        if (gVolume > 1.0) gVolume = 1.0;
        if (message == "Vol-" || message == "Vol+") saveSettings();
        if (gPhase == 3) llAdjustSoundVolume(gVolume);
        updateHover();
        showMenu(id, 0, 0);
    }

    timer()
    {
        if (llGetTime() >= gTouchCheckAt) checkTouch();
        if (!gReady)
        {
            if (scanStep())
            {
                if (gRestore && trackCount())
                {
                    if (memoryRoom()) loadReservations();
                    else gCatalog = [];
                }
                gReady = TRUE;
                llOwnerSay("done t=" + (string)trackCount() + " f=" + (string)llGetFreeMemory());
                updateHover();
            }
            return;
        }
        sampleMemory();
        if (!gPhase && !gPaused) return;
        if (!operatorNearby(gOperator))
        {
            stopAudio(TRUE);
            notify("STOP range");
            updateHover();
            return;
        }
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
                if (gWarmIndex == gWarmEnd) gWarmUntil = llGetTime() + gCacheWait;
                updateHover();
                return;
            }
            if (now < gWarmUntil) { preloadAcrossTrack(count); return; }
            llSetSoundQueueing(TRUE);
            gBeginAt = llGetTime() + QUEUE_FLAG_WAIT;
            gPhase = 2;
            return;
        }
        if (gPhase == 2 && now >= gBeginAt)
        {
            gPhase = 3;
            llPlaySound(clipName(gClip), gVolume);
            gClipStart = llGetTime();
            gClipEnd = gClipStart + gSeconds;
            if (gTestMode) llOwnerSay("START " + (string)gClip);
            gQueuedClip = -1;
            updateHover();
            return;
        }
        if (gPhase != 3) return;
        if (now >= gClipEnd && gClip + 1 < count)
        {
            integer next = gClip + 1;
            float boundary = gClipEnd;
            if (gQueuedClip != next)
            {
                if (gQueuedClip == -1)
                {
                    reserveNext(next);
                    boundary = llGetTime();
                    notify("LATE_Q");
                }
            }
            ++gClip;
            gClipStart = boundary;
            gClipEnd = boundary + gSeconds;
            gQueuedClip = -1;
            if (gTestMode) llOwnerSay("BND " + (string)gClip);
            updateHover();
            return;
        }
        if (gClip == count - 1 && now >= gClipEnd + FINISH_GRACE)
        {
            integer nextSong = -1;
            if (gRepeat == 1) nextSong = gSelected;
            else nextSong = nextRunTrack();
            notify("DONE");
            if (nextSong >= 0 && operatorNearby(gOperator))
                prepareSongState(nextSong, 0);
            else { clearPlaybackState(TRUE); updateHover(); }
            return;
        }
        if (gClip + 1 < count && gQueuedClip == -1
            && now >= gClipStart + QUEUE_MIN_PLAY
            && gClipEnd - now <= QUEUE_LEAD)
        {
            reserveNext(gClip + 1);
            return;
        }
        if (gPreloadedThrough < count - 1 && gPreloadedThrough < gClip + PRELOAD_AHEAD
            && gClipEnd - now > 1.2
            && (gQueuedClip != -1 || gClipEnd - now > QUEUE_LEAD + 1.25))
        {
            preloadFuture(count);
            return;
        }
        if (gClipEnd - now > 1.2 && (gQueuedClip != -1 || gClip + 1 == count))
            preloadAcrossTrack(count);
    }
}