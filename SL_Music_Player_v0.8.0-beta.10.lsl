// SL_Music_Player | Version: v0.8.0-beta.10
// beta.10: one Linkset Data record per song. No playlist or preload copies.
// Second Life / Mono LSL. Put this script and sounds together in the root prim.
// Sound names: title_000, title_001 ... (001 start also accepted for existing collections; optional .wav suffix).
// All visitors may operate the shared player. Close closes only the menu.
// Preload at most three clips including the current clip.
// One-slot native sound queue; the Viewer starts the reserved sound when the current sound ends.
// Timer tracks ESTIMATED boundaries, preloads at most the next two clips and reserves only one.

float gSeconds = 29.5;
string SECONDS_KEY = "SLMP.seconds";
float QUEUE_LEAD = 30.0; // reserve the next clip before the estimated end
float QUEUE_MIN_PLAY = 0.25; // let the current request start before queueing
float QUEUE_FLAG_WAIT = 0.75; // queuing is a prim property and is not instantaneous
float FINISH_GRACE = 1.0; // status only: never forcibly stop the naturally ending final clip

string VERSION = "v0.8.0-beta.10";
integer gTestMode = FALSE;
float OPERATOR_LIMIT = 20.0;
key gOperator = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 20;

integer gMinFree = 65536;
float gMemoryAt;
// One integer per song. Position = serial, upper bits = title's inventory
// index, bit 7 = legacy 001 start, low 7 bits = maximum part number.
list gCatalog;
string gSessions; // Four fixed 48-character UI records, no list of keys.

integer gSelected = 0;
integer gClip = 0;
integer gPhase = 0; // 0 stopped, 1 preloading, 2 preparing, 3 playing
integer gPaused = FALSE;
integer gWarmIndex = 0;
integer gWarmEnd = 0;
float gWarmUntil = 0.0;
float gCacheWait = 3.0;
float gBeginAt = 0.0;
float gClipStart = 0.0;
float gClipEnd = 0.0;
integer gQueuedClip = -1; // only one reserve; -1 means none scheduled
integer gPreloadedThrough = -1; // highest index requested from the current window
integer gRepeat = 0; // 0 off, 1 current, 2 playlist
// A..T are catalog indices. No titles or per-part arrays in these cursors.
string IDS = "ABCDEFGHIJKLMNOPQRST";
string gReserved;
string gOrder;
integer gRunRandom;
integer gLookTrack = -1;
integer gLookCount;
integer gNextFirst = -1;
string ORDER_KEY = "MP_PLAY_ORDER";
integer gReady;
integer gScanAt;
integer gScanTotal;
integer gScanSounds;
integer gScanPhase;
integer gMemoryBlocked;
string SET_KEY = "MP_SETLIST.index";
integer gRunPos;
integer gRandom;
float gVolume = 1.0;
float gRadius = 20.0;
integer gHover = TRUE;
integer gChannel;
float gTouchCheckAt;

// A root prim's click action overrides a child prim's action. Normalize both
// when the player script/sounds are installed in a child prim.
configureTouch()
{
    llSetClickAction(CLICK_ACTION_TOUCH);
    // 43 = PRIM_CLICK_ACTION (also accepted by older offline LSL parsers).
    if (llGetLinkNumber() > 1)
        llSetLinkPrimitiveParamsFast(LINK_ROOT, [43, CLICK_ACTION_TOUCH]);
    gTouchCheckAt = llGetTime() + 2.0;
}

// An action change can fail while the mouse is held. Retry only mismatches.
checkTouch()
{
    gTouchCheckAt = llGetTime() + 2.0;
    if (llList2Integer(llGetLinkPrimitiveParams(LINK_THIS, [43]), 0) != CLICK_ACTION_TOUCH)
        llSetClickAction(CLICK_ACTION_TOUCH);
    if (llGetLinkNumber() > 1)
        if (llList2Integer(llGetLinkPrimitiveParams(LINK_ROOT, [43]), 0) != CLICK_ACTION_TOUCH)
            llSetLinkPrimitiveParamsFast(LINK_ROOT, [43, CLICK_ACTION_TOUCH]);
}


// Notifications are owner chat only. Normal mode is silent.
notify(string message)
{
    if (gTestMode) llOwnerSay(message);
}

string tr(integer jp, string japanese, string english)
{
    if (jp) return japanese;
    return english;
}

integer isJapanese(key avatar)
{
    return llGetSubString(llToLower(llGetAgentLanguage(avatar)), 0, 1) == "ja";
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
    return songTitle(llGetInventoryName(INVENTORY_SOUND, llList2Integer(gCatalog, track) >> 8));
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

// Resolve one asset by its absolute part number. No per-part collection exists.
string partName(integer track, integer part)
{
    string stem = trackTitle(track) + "_" + llGetSubString("00" + (string)part, -3, -1);
    if (llGetInventoryType(stem) == INVENTORY_SOUND) return stem;
    if (llGetInventoryType(stem + ".wav") == INVENTORY_SOUND) return stem + ".wav";
    // Mixed-case extensions are valid. Resolve them without another file list.
    integer total = llGetInventoryNumber(INVENTORY_SOUND);
    integer i;
    for (i = 0; i < total; ++i)
    {
        string item = llGetInventoryName(INVENTORY_SOUND, i);
        if (withoutExtension(item) == stem) return item;
    }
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
    if (free >= 8192) return TRUE;
    if (!gMemoryBlocked) llOwnerSay("メモリ不足 / Low memory, free=" + (string)free);
    gMemoryBlocked = TRUE;
    return FALSE;
}

beginScan()
{
    gSelected = 0;
    gRunPos = 0;
    gSessions = "";
    gReady = FALSE;
    gMemoryBlocked = FALSE;
    gScanAt = 0;
    gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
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
    if (gScanPhase == 1)
    {
        integer end = gScanAt + 12;
        if (end > gScanTotal) end = gScanTotal;
        while (gScanAt < end)
        {
            string item = llGetInventoryName(INVENTORY_SOUND, gScanAt);
            ++gScanAt;
            if (partNumber(item) >= 0)
            {
                ++gScanSounds;
                string title = songTitle(item);
                if (trackIndex(title) < 0) gCatalog += [(gScanAt - 1) << 8];
                if (gScanSounds > MAX_SOUNDS || trackCount() > MAX_TRACKS)
                {
                    gCatalog = [];
                    llOwnerSay("音源上限超過 / Limit: 120 clips, 20 tracks");
                    return TRUE;
                }
            }
        }
        if (gScanAt < gScanTotal) return FALSE;
        gScanAt = 0;
        gScanPhase = 2;
        return FALSE;
    }
    if (gScanAt < trackCount())
    {
        string title = trackTitle(gScanAt);
        string prefix = title + "_";
        integer prefixEnd = llStringLength(title);
        integer first = 1000;
        integer last = -1;
        integer count = 0;
        integer valid = TRUE;
        // Four scalar bit masks validate up to 120 parts without a parts list.
        integer seen0 = 0;
        integer seen1 = 0;
        integer seen2 = 0;
        integer seen3 = 0;
        integer i;
        for (i = 0; i < gScanTotal; ++i)
        {
            string item = llGetInventoryName(INVENTORY_SOUND, i);
            integer part = -1;
            if (llGetSubString(item, 0, prefixEnd) == prefix)
                if (songTitle(item) == title) part = partNumber(item);
            if (part >= 0)
            {
                ++count;
                if (part < first) first = part;
                if (part > last) last = part;
                integer bit = 1 << (part & 31);
                integer block = part >> 5;
                if (block == 0) { if (seen0 & bit) valid = FALSE; seen0 = seen0 | bit; }
                else if (block == 1) { if (seen1 & bit) valid = FALSE; seen1 = seen1 | bit; }
                else if (block == 2) { if (seen2 & bit) valid = FALSE; seen2 = seen2 | bit; }
                else if (block == 3) { if (seen3 & bit) valid = FALSE; seen3 = seen3 | bit; }
                else valid = FALSE;
            }
        }
        valid = valid && (first == 0 || first == 1) && count == last - first + 1;
        integer at = gScanAt;
        if (valid)
        {
            integer row = llList2Integer(gCatalog, at) | (first << 7) | last;
            gCatalog = llListReplaceList(gCatalog, [row], at, at);
            ++gScanAt;
        }
        else
        {
            gCatalog = llDeleteSubList(gCatalog, at, at);
            notify("連番の欠番・重複 / Missing or duplicate part: " + title);
        }
        if (gScanAt < trackCount()) return FALSE;
    }
    gScanPhase = 0;
    return TRUE;
}

saveSettings()
{
    string value = llList2Json(JSON_ARRAY, [gRandom, gRepeat, gVolume, gRadius, gCacheWait, gHover, gTestMode]);
    if (llLinksetDataWrite("SLMP.settings", value) != 0
        && llLinksetDataRead("SLMP.settings") != value)
        llOwnerSay("Settings save failed / 設定保存失敗");
}

loadPreferences()
{
    string value = llLinksetDataRead("SLMP.settings");
    if (llStringLength(value) <= 192 && llJsonValueType(value, []) == JSON_ARRAY)
    {
        list v = llJson2List(value);
        if (llGetListLength(v) == 7)
        {
            gRandom = llList2Integer(v, 0) != 0;
            gRepeat = llList2Integer(v, 1);
            gVolume = llList2Float(v, 2);
            gRadius = llList2Float(v, 3);
            gCacheWait = llList2Float(v, 4);
            gHover = llList2Integer(v, 5) != 0;
            gTestMode = llList2Integer(v, 6) != 0;
        }
    }
}

sampleMemory()
{
    integer free = llGetFreeMemory();
    if (free < gMinFree) gMinFree = free;
    if (gTestMode && llGetTime() >= gMemoryAt)
    {
        gMemoryAt = llGetTime() + 15.0;
        llOwnerSay("MEM free=" + (string)free + " min_sample=" + (string)gMinFree);
    }
}

string repeatText(integer jp)
{
    if (gRepeat == 1) return tr(jp, "1曲", "One");
    if (gRepeat == 2) return tr(jp, "予約全体", "Playlist");
    return "OFF";
}

string stateText(integer jp)
{
    if (!gReady) return tr(jp, "音源を読み込み中…", "Loading sounds...");
    if (gMemoryBlocked) return tr(jp, "メモリ不足", "Low memory");
    if (gPhase == 1) return tr(jp, "先読み中 ", "Preloading ") + (string)(gWarmIndex - gClip) + "/" + (string)(gWarmEnd - gClip);
    if (gPhase == 2) return tr(jp, "再生準備中", "Preparing");
    if (gPhase == 3) return tr(jp, "再生中 ", "Playing ") + (string)(gClip + 1) + "/" + (string)trackParts(gSelected);
    if (gPaused) return tr(jp, "一時停止（再開は現在区間の先頭）", "Paused (resume from clip start)");
    return tr(jp, "停止中", "Stopped");
}

updateHover()
{
    integer jp = isJapanese(llGetOwner());
    if (!gHover) { llSetText("", ZERO_VECTOR, 0.0); return; }
    string title = tr(jp, "音声なし", "No sounds");
    if (gReady && trackCount() > 0) title = trackTitle(gSelected);
    llSetText(llGetSubString(title, 0, 19) + "\n" + stateText(jp)
        + tr(jp, "\n音量 ", "\nVolume ") + (string)llRound(gVolume * 100.0) + tr(jp, "% / リピート ", "% / Repeat ")
        + repeatText(jp) + tr(jp, "\nタッチで操作（誰でも利用可）", "\nTouch to operate (everyone)"), <0.9, 0.85, 0.65>, 1.0);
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
    // Explicit stop or a manual track change must cancel both current and queued sound.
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

// Only one call for each reservation. The timer never replays a queued clip at its boundary.
reserveNext(integer next)
{
    if (gQueuedClip != -1) return;
    if (next != gClip + 1 || next >= trackParts(gSelected)) return;
    llPlaySound(clipName(next), gVolume);
    gQueuedClip = next;
    if (gTestMode) llOwnerSay("QUEUE " + (string)next);
}

// Preload one future asset, never more than current + next two.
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

// 36-character avatar UUID, menu, page + 1, 10-digit expiry time.
integer sessionIndex(key avatar) { return llSubStringIndex(gSessions, (string)avatar); }

setSession(key avatar, integer menu, integer page)
{
    integer i = sessionIndex(avatar);
    if (i >= 0) gSessions = llDeleteSubString(gSessions, i, i + 47);
    if (llStringLength(gSessions) >= 192) gSessions = llDeleteSubString(gSessions, 0, 47);
    gSessions += (string)avatar + (string)menu + (string)(page + 1)
        + llGetSubString("0000000000" + (string)((integer)llGetTime() + 120), -10, -1);
}

// MP_SETLIST.index is a short directory. Each song has its own Linkset Data key.
// Slot IDs are independent of the inventory order, which can change.
string SLOTS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

string rowKey(string slot) { return "MP_SETLIST." + slot; }

integer put(string name, string value)
{
    if (value == JSON_INVALID) return FALSE;
    integer status = llLinksetDataWrite(name, value);
    if (!status) return TRUE;
    if (llLinksetDataRead(name) == value) return TRUE;
    llOwnerSay("保存失敗 / Save failed: " + name);
    return FALSE;
}

// NN|title|PPP. Fixed-width edges preserve every character of the title.
string songRow(integer number, integer track)
{
    return llGetSubString("0" + (string)number, -2, -1) + "|" + trackTitle(track)
        + "|" + llGetSubString("00" + (string)trackMax(track), -3, -1);
}

string rowTitle(string row) { return llGetSubString(row, 3, -5); }

// Directory = ! + mode + repeat + source + row IDs + : + reservation IDs.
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

// Only delete our own unreferenced slots. A failed write leaves the live
// header intact. The old rows are released immediately after publication.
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
            || llGetFreeMemory() < 4096)
        {
            dropRows(rows, old);
            llOwnerSay("選曲を中止 / Selection cancelled");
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
        // A reserved song that is also selected uses the same stored row.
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
    llLinksetDataDelete("MP_SETLIST");
    if (source == "reservation")
    {
        llLinksetDataDelete("SLMP.reserved");
        llLinksetDataDelete("MP_RESERVATION");
    }
    return TRUE;
}

// beta.9 and older used an embedded array. Read it only for compatibility.
string legacyRefs(string doc, integer queue)
{
    string refs = "";
    integer i;
    for (i = 0; i <= MAX_TRACKS; ++i)
    {
        string kind = llJsonValueType(doc, ["tracks", i]);
        if (queue) kind = llJsonValueType(doc, [i]);
        if (kind == JSON_INVALID) return refs;
        string title;
        if (queue && kind == JSON_STRING) title = llJsonGetValue(doc, [i]);
        else if (kind == JSON_STRING) title = llJsonGetValue(doc, ["tracks", i]);
        else if (kind == JSON_OBJECT) title = llJsonGetValue(doc, ["tracks", i, "title"]);
        else return "";
        integer t = trackIndex(title);
        if (t < 0) { if (!queue) return ""; }
        else
        {
            if (kind == JSON_OBJECT)
            {
                if (llJsonGetValue(doc, ["tracks", i, "number"]) != (string)(i + 1)) return "";
                if (llJsonGetValue(doc, ["tracks", i, "max_part"]) != (string)trackMax(t)) return "";
            }
            if (llSubStringIndex(refs, refID(t)) < 0) refs += refID(t);
            else if (!queue) return "";
        }
    }
    return "";
}

string readRefs(string doc, integer queue)
{
    if (refAt(doc, 0) != "!") return legacyRefs(doc, queue);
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
    string doc = llLinksetDataRead(SET_KEY);
    if (refAt(doc, 0) == "!" && (refAt(doc, 3) == "r" || directoryRefs(doc, TRUE) != ""))
    {
        gReserved = readRefs(doc, TRUE);
        return;
    }
    doc = llLinksetDataRead("SLMP.reserved");
    if (doc == "") doc = llLinksetDataRead("MP_RESERVATION");
    if (doc != "") gReserved = legacyRefs(doc, TRUE);
}

integer updateSelectionOptions()
{
    string doc = llLinksetDataRead(SET_KEY);
    if (doc == "" && llGetFreeMemory() >= 8192) doc = llLinksetDataRead("MP_SETLIST");
    if (doc == "") return TRUE;
    if (refAt(doc, 0) == "!") return put(SET_KEY, options() + llGetSubString(doc, 3, -1));
    string tracks = legacyRefs(doc, FALSE);
    if (tracks == "") return FALSE;
    string source = llJsonGetValue(doc, ["source"]);
    doc = "";
    if (source != "reservation" && source != "all") source = "single";
    return selectSet(tracks, source);
}

// gOrder contains one character per song in playback order. Only one
// integer is reserved ahead at a repeat boundary, never a second order.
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
        // Membership stays frozen when the next selection is edited.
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
    integer random;
    if (doc == "")
    {
        if (llGetFreeMemory() < 8192)
        {
            llRegionSayTo(avatar, 0, "曲を再選択してください / Select tracks again");
            return;
        }
        doc = llLinksetDataRead("MP_SETLIST");
        random = llJsonGetValue(doc, ["order"]) == "random";
    }
    else random = refAt(doc, 1) == "1";
    string tracks = readRefs(doc, FALSE);
    doc = "";
    if (tracks == "")
    {
        llRegionSayTo(avatar, 0, "先に曲を選択してください / Select tracks first");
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

// Match a complete English label without materializing a translation list.
string buttonJapanese(string label)
{
    string pairs = "|Single Track=曲選択|Random=ランダム|Sequence=順次|Play Mode=再生方式|Clear Queue=予約解除|Select All=予約全曲|Edit Queue=予約編集|Play All=全曲再生|Play Queue=予約再生|Clip Seconds=秒数設定|Prev Page=前ページ|Next Page=次ページ|Back=戻る|Stop=停止|Close=閉じる|Radius -=距離−|Radius +=距離＋|Toggle Text=表示切替|Wait -=待機−|Wait +=待機＋|Reload=再読込|Play=再生|Pause=一時停止|Prev Track=前の曲|Next Track=次の曲|Tracks=曲一覧|Volume -=音量−|Volume +=音量＋|Repeat=リピート|Settings=設定|Toggle Notice=通知切替|";
    integer pos = llSubStringIndex(pairs, "|" + label + "=");
    if (pos < 0) return label;
    pos += llStringLength(label) + 2;
    string tail = llGetSubString(pairs, pos, pos + 8);
    return llGetSubString(tail, 0, llSubStringIndex(tail, "|") - 1);
}

// The touch path opens a small fixed menu without scanning or parsing a setlist.
openHome(key avatar, integer page)
{
    integer jp = isJapanese(avatar);
    list buttons;
    string text = tr(jp, "音楽プレーヤー ", "Music Player ") + VERSION;
    if (gMemoryBlocked || llGetFreeMemory() < 6144)
    {
        buttons = llParseString2List(tr(jp, "再読込|閉じる", "Reload|Close"), ["|"], []);
        setSession(avatar, 6, page);
        llDialog(avatar, text + tr(jp, "\nメモリ不足で読込を中止しました。", "\nLow memory. Loading stopped."), buttons, gChannel);
        return;
    }
    buttons = llParseString2List(tr(jp, "再生|一時停止|停止|前の曲|次の曲|曲一覧|音量−|音量＋|再生方式|設定|予約編集|閉じる", "Play|Pause|Stop|Prev Track|Next Track|Tracks|Volume -|Volume +|Play Mode|Settings|Edit Queue|Close"), ["|"], []);
    if (!gReady) text += "\n" + stateText(jp);
    else if (!trackCount()) text += tr(jp, "\n再生できる音源がありません。", "\nNo playable sounds.");
    else if (!gHover)
        text += "\n" + llGetSubString(trackTitle(gSelected), 0, 19) + "\n" + stateText(jp);
    setSession(avatar, 0, page);
    llDialog(avatar, text, buttons, gChannel);
}

showHome(key avatar)
{
    openHome(avatar, 0);
}

showMenu(key avatar, integer menu, integer page)
{
    if (menu == 0 || llGetFreeMemory() < 6144) { showHome(avatar); return; }
    integer jp = isJapanese(avatar);
    integer count = trackCount();
    string text = "";
    list buttons;
    if (menu == 1 || menu == 5)
    {
        integer pages = (count + 3) / 4;
        if (pages < 1) pages = 1;
        if (page < 0) page = pages - 1;
        if (page >= pages) page = 0;
        text = tr(jp, "曲一覧 ", "Tracks ") + (string)(page + 1) + "/" + (string)pages + tr(jp, "（番号で再生）\n", " (select number)\n");
        integer i;
        for (i = 0; i < 4 && page * 4 + i < count; ++i)
        {
            string number = (string)(i + 1);
            string mark = "";
            if (menu == 5 && llSubStringIndex(gReserved, refID(page * 4 + i)) >= 0) mark = "[" + (string)(llSubStringIndex(gReserved, refID(page * 4 + i)) + 1) + "] ";
            text += "\n" + number + ": " + mark + llGetSubString(trackTitle(page * 4 + i), 0, 15);
            buttons += [number];
        }
        buttons += llParseString2List(tr(jp, "前ページ|次ページ|戻る|停止|閉じる", "Prev Page|Next Page|Back|Stop|Close"), ["|"], []);
        if (menu == 5)
        {
            text = tr(jp, "予約編集（番号で追加・解除）", "Queue: toggle by number") + "\n" + text;
            buttons += llParseString2List(tr(jp, "予約全曲|予約解除|予約再生", "Select All|Clear Queue|Play Queue"), ["|"], []);
        }
    }
    else if (menu == 4)
    {
        text = tr(jp, "楽曲・再生方式", "Tracks / playback") + tr(jp, "\n予約曲数: ", "\nReserved: ") + (string)llStringLength(gReserved)
            + tr(jp, "\n方式: ", "\nOrder: ") + tr(gRandom, tr(jp, "ランダム", "Random"), tr(jp, "順次", "Sequence"))
            + tr(jp, "\nリピート: ", "\nRepeat: ") + repeatText(jp);
        buttons = llParseString2List(tr(jp, "曲選択|予約編集|予約再生|全曲再生|順次|ランダム|リピート|戻る|閉じる", "Single Track|Edit Queue|Play Queue|Play All|Sequence|Random|Repeat|Back|Close"), ["|"], []);
    }
    else if (menu == 2)
    {
        text += tr(jp, "\n距離 ", "\nRadius ") + (string)llRound(gRadius) + "m"
            + tr(jp, " / 先読み後の待機 ", " / Preload wait ") + (string)llRound(gCacheWait) + tr(jp, "秒", " sec")
            + tr(jp, "\n再読込は再生を止め、音声と設定を読み直します。", "\nReload stops playback and reloads settings.");
        text += tr(jp, "\n区間秒数: ", "\nClip seconds: ") + (string)gSeconds;
        buttons = llParseString2List(tr(jp, "距離−|距離＋|表示切替|待機−|待機＋|再読込|通知切替|戻る|停止|閉じる", "Radius -|Radius +|Toggle Text|Wait -|Wait +|Reload|Toggle Notice|Back|Stop|Close"), ["|"], []);
        if (avatar == llGetOwner()) buttons += [tr(jp, "秒数設定", "Clip Seconds")];
    }
    else { showHome(avatar); return; }
    if (menu != 1)
    {
        if (gTestMode) text += tr(jp, "\n通知ON：テストモード", "\nNotifications ON: Test mode");
        else text += tr(jp, "\n通知OFF：通常モード", "\nNotifications OFF: Normal mode");
    }
    setSession(avatar, menu, page);
    llDialog(avatar, text, buttons, gChannel);
}



// Keep the dialog listener and its channel while replacing inventory indices.
reloadPlayer(integer settings)
{
    if (gPhase || gPaused) stopAudio(TRUE);
    else clearPlaybackState(TRUE);
    beginScan();
    configureTouch();
    if (settings && memoryRoom())
    {
        float saved = (float)llLinksetDataRead(SECONDS_KEY);
        if (saved >= 2.0 && saved <= 30.0) gSeconds = saved;
        loadPreferences();
        llSetSoundRadius(gRadius);
    }
}

default
{
    state_entry()
    {
        llSetMemoryLimit(65536);
        gChannel = -1000000 - (integer)llFrand(1900000000.0);
        llListen(gChannel, "", NULL_KEY, "");
        llSetTouchText(tr(isJapanese(llGetOwner()), "音楽プレーヤー", "Music Player"));
        llSetSoundQueueing(FALSE);
        llStopSound();
        reloadPlayer(TRUE);
        if (llGetLinkNumber() > 1)
            llOwnerSay(tr(isJapanese(llGetOwner()), "本体全体で操作するには、スクリプトと音源をルートプリムに入れてください。",
                "For root clicks, put the script and sounds together in the root prim."));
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
        if (change & CHANGED_INVENTORY) reloadPlayer(FALSE);
        else if (change & CHANGED_LINK) configureTouch();
    }


    touch_start(integer total_number)
    {
        integer i;
        for (i = 0; i < total_number; ++i) openHome(llDetectedKey(i), -1);
    }

    // Match the release to this avatar's press, even if a prior dialog was ignored.
    touch_end(integer total_number)
    {
        integer i;
        for (i = 0; i < total_number; ++i)
        {
            key avatar = llDetectedKey(i);
            integer at = sessionIndex(avatar);
            if (at < 0) showHome(avatar);
            else if (refAt(gSessions, at + 37) == "0")
                setSession(avatar, (integer)refAt(gSessions, at + 36), 0);
            else showHome(avatar);
        }
    }

    listen(integer channel, string name, key id, string message)
    {
        if (channel != gChannel) return;
        integer session = sessionIndex(id);
        message = buttonJapanese(message);
        if (message == "閉じる")
        {
            if (session >= 0) gSessions = llDeleteSubString(gSessions, session, session + 47);
            return;
        }
        if (!operatorNearby(id))
        {
            llRegionSayTo(id, 0, tr(isJapanese(id),
                "操作するにはプレーヤーから20m以内に近づいてください。",
                "Move within 20m of the player to operate it."));
            return;
        }
        // A button from an expired, evicted or pre-rescan menu must not act
        // on a new track number. Give the user a fresh menu on this channel.
        if (session < 0) { showHome(id); return; }
        if (llGetTime() > (float)llGetSubString(gSessions, session + 38, session + 47)) { showHome(id); return; }
        integer menu = (integer)refAt(gSessions, session + 36);
        integer page = (integer)refAt(gSessions, session + 37) - 1;
        if ((menu == 2 || menu == 6) && message == "再読込")
        {
            reloadPlayer(TRUE);
            showHome(id);
            return;
        }
        if (gMemoryBlocked || menu == 6 || llGetFreeMemory() < 6144) { showHome(id); return; }
        if (menu == 3)
        {
            if (id != llGetOwner()) return;
            string input = llStringTrim(message, STRING_TRIM);
            integer valid = (llStringLength(input) > 0);
            integer dots = 0;
            integer j;
            for (j = 0; j < llStringLength(input); ++j)
            {
                string ch = llGetSubString(input, j, j);
                if (ch == ".") ++dots;
                else if (llSubStringIndex("0123456789", ch) < 0) valid = FALSE;
            }
            float seconds = (float)input;
            if (!valid || dots > 1 || seconds < 2.0 || seconds > 30.0)
            {
                llRegionSayTo(id, 0, tr(isJapanese(id), "2〜30秒を入力してください。", "Enter 2 to 30 seconds."));
            }
            else if (llLinksetDataWrite(SECONDS_KEY, (string)seconds) == 0)
            {
                stopAudio(TRUE);
                gSeconds = seconds;
                updateHover();
            }
            else llRegionSayTo(id, 0, tr(isJapanese(id), "保存失敗", "Save failed"));
            showMenu(id, 2, 0);
            return;
        }
        if (message == "停止")
        {
            stopAudio(TRUE);
            updateHover();
            showMenu(id, menu, page);
            return;
        }
        if (message == "戻る") { if (menu == 1 || menu == 5) showMenu(id, 4, 0); else showMenu(id, 0, 0); return; }
        if ((!gReady || !trackCount()) && (menu == 1 || menu == 5 || message == "再生"
            || message == "曲一覧" || message == "予約編集" || message == "曲選択"
            || message == "前の曲" || message == "次の曲"
            || message == "全曲再生" || message == "予約再生" || message == "予約全曲" || message == "予約解除"))
        {
            showHome(id);
            return;
        }
        if (menu == 4 || menu == 5)
        {
            if (message == "曲選択") { showMenu(id, 1, 0); return; }
            if (message == "予約編集") { showMenu(id, 5, 0); return; }
            if (message == "順次" || message == "ランダム" || message == "リピート")
            {
                integer random = gRandom;
                integer repeat = gRepeat;
                if (message == "リピート") gRepeat = (gRepeat + 1) % 3;
                else gRandom = message == "ランダム";
                if (updateSelectionOptions()) saveSettings();
                else { gRandom = random; gRepeat = repeat; }
            }
            else if (message == "全曲再生")
            {
                if (selectSet(llGetSubString(IDS, 0, trackCount() - 1), "all")) startRun(id);
            }
            else if (message == "予約再生")
            {
                if (refAt(llLinksetDataRead(SET_KEY), 3) == "r") startRun(id);
                else if (selectSet(gReserved, "reservation")) startRun(id);
            }
        }
        if (menu == 1 || menu == 5)
        {
            string refs = gReserved;
            if (message == "前ページ") --page;
            else if (message == "次ページ") ++page;
            else if (message == "予約全曲") refs = llGetSubString(IDS, 0, trackCount() - 1);
            else if (message == "予約解除") refs = "";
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
            if (menu == 5 && (refs != gReserved || message == "予約解除" || message == "予約全曲"))
                if (selectSet(refs, "reservation")) gReserved = refs;
        }
        if (menu == 1 || menu == 4 || menu == 5)
        {
            updateHover();
            showMenu(id, menu, page);
            return;
        }
        if (menu == 2)
        {
            if (message == "秒数設定")
            {
                if (id != llGetOwner()) return;
                setSession(id, 3, 0);
                llTextBox(id, tr(isJapanese(id), "全曲共通の区間秒数 (2〜30秒)。変更時は停止します。", "Common clip duration (2–30 sec). Changing stops playback."), gChannel);
                return;
            }
            if (message == "通知切替") gTestMode = !gTestMode;
            else if (message == "距離−") gRadius -= 5.0;
            else if (message == "距離＋") gRadius += 5.0;
            else if (message == "待機−") gCacheWait -= 1.0;
            else if (message == "待機＋") gCacheWait += 1.0;
            else if (message == "表示切替") gHover = !gHover;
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
        if (message == "予約編集") { showMenu(id, 5, 0); return; }
        if (message == "曲一覧") { showMenu(id, 1, 0); return; }
        if (message == "再生方式") { showMenu(id, 4, 0); return; }
        if (message == "設定") { showMenu(id, 2, 0); return; }
        if (message == "再生")
        {
            if (gPhase == 0 && trackCount() > 0)
            {
                if (gPaused) { gOperator = id; prepareSong(gSelected, gClip); }
                else startRun(id);
            }
        }
        else if (message == "一時停止")
        {
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; }
        }
        else if (message == "前の曲" || message == "次の曲")
        {
            integer n = llStringLength(gOrder);
            if (n > 0)
            {
                integer next;
                if (message == "前の曲") next = previousRunTrack();
                else next = nextRunTrack();
                if (next >= 0) { gOperator = id; prepareSong(next, 0); }
                else stopAudio(TRUE);
            }
            else
            {
                n = trackCount();
                integer step = 1;
                if (message == "前の曲") step = -1;
                if (n > 0)
                    if (selectSet(refID((gSelected + step + n) % n), "single")) startRun(id);
            }
        }
        else if (message == "音量−") gVolume -= 0.1;
        else if (message == "音量＋") gVolume += 0.1;
        if (gVolume < 0.0) gVolume = 0.0;
        if (gVolume > 1.0) gVolume = 1.0;
        if (message == "音量−" || message == "音量＋") saveSettings();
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
                if (trackCount())
                {
                    if (memoryRoom()) loadReservations();
                    else gCatalog = [];
                }
                gReady = TRUE;
                updateHover();
            }
            return;
        }
        sampleMemory();
        if (!gPhase && !gPaused) return;
        if (!operatorNearby(gOperator))
        {
            stopAudio(TRUE);
            notify("STOP: operator left the 20m range or region.");
            updateHover();
            return;
        }
        float now = llGetTime();
        if (!gPhase) return;
        integer count = trackParts(gSelected);
        if (gPhase == 1)
        {
            // One preload per timer event: no long blocking sleep loop.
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
            // Enable queue BEFORE the first playback request and let the flag settle.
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
            // The current and next two clips have been requested by the warmup.
            gQueuedClip = -1;
            updateHover();
            return;
        }
        if (gPhase != 3) return;
        // These deadlines are estimates for bookkeeping. The audible boundary is
        // handled by the Viewer sound queue, NOT by a second playback call.
        if (now >= gClipEnd && gClip + 1 < count)
        {
            integer next = gClip + 1;
            float boundary = gClipEnd;
            if (gQueuedClip != next)
            {
                // Timer/region lag missed the reservation window. Make ONE late request.
                // If prior sound is still active the enabled queue preserves its tail.
                if (gQueuedClip == -1)
                {
                    reserveNext(next);
                    boundary = llGetTime();
                    notify("LATE_QUEUE");
                }
            }
            ++gClip;
            gClipStart = boundary;
            gClipEnd = boundary + gSeconds;
            gQueuedClip = -1;
            if (gTestMode) llOwnerSay("BOUNDARY " + (string)gClip);
            updateHover();
            return;
        }
        if (gClip == count - 1 && now >= gClipEnd + FINISH_GRACE)
        {
            integer nextSong = -1;
            if (gRepeat == 1) nextSong = gSelected;
            else nextSong = nextRunTrack();
            // Let the final sound expire naturally; no llStopSound at a guessed finish.
            notify("DONE_EST");
            if (nextSong >= 0 && operatorNearby(gOperator))
            {
                // Carry only the count of parts already requested for this song.
                prepareSongState(nextSong, 0);
            }
            else { clearPlaybackState(TRUE); updateHover(); }
            return;
        }
        // Reserve first: llPreloadSound can block the script for about one second.
        if (gClip + 1 < count && gQueuedClip == -1
            && now >= gClipStart + QUEUE_MIN_PLAY
            && gClipEnd - now <= QUEUE_LEAD)
        {
            reserveNext(gClip + 1);
            return;
        }
        // Rolling preload stays outside the critical reservation window where possible.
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
