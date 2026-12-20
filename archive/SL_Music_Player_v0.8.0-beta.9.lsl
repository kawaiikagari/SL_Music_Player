// SL_Music_Player | Version: v0.8.0-beta.9
// beta.9: Recover missed clicks and stale dialogs, keep listening during rescans.
// Memory fix: ONE catalog shared by selection, playback and preload; no per-part lists.
// Built from the locally tracked beta.4; not a renamed beta.5/beta.6 file.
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

string VERSION = "v0.8.0-beta.9";
integer gTestMode = FALSE;
float OPERATOR_LIMIT = 20.0;
key gOperator = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 20;

integer gMinFree = 65536;
float gMemoryAt;
list gCatalog; // ONE setlist catalog: serial number, title, maximum part number (stride 3)
integer gFirstPart; // current playback cursor base (000 or legacy 001)
list gSessions; // stride 4: avatar, menu, page (-1 while pressing home), expiry

integer gSelected = 0;
integer gClip = 0;
integer gPhase = 0; // 0 stopped, 1 preloading, 2 preparing, 3 playing
integer gPaused = FALSE;
integer gAutostart = TRUE;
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
list gReserved;
list gRun;
integer gRunRandom;
list gRunOrder; // positions into the selected set, never part numbers
list gNextOrder;
integer gLookTrack = -1;
integer gLookCount;
integer gLookLimit = 2;
string ORDER_KEY = "MP_PLAY_ORDER";
integer gReady;
integer gScanAt;
integer gScanTotal;
integer gScanSounds;
integer gScanPhase;
integer gMemoryBlocked;
string SET_KEY = "MP_SETLIST";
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

integer utf8Bytes(string text)
{
    string encoded = llStringToBase64(text);
    integer n = llStringLength(encoded);
    integer size = (n / 4) * 3;
    if (n > 0 && llGetSubString(encoded, -1, -1) == "=") --size;
    if (n > 1 && llGetSubString(encoded, -2, -2) == "=") --size;
    return size;
}

string shortText(string text, integer limit)
{
    if (utf8Bytes(text) <= limit) return text;
    integer low = 0;
    integer high = llStringLength(text);
    while (low + 1 < high)
    {
        integer mid = (low + high) / 2;
        if (utf8Bytes(llGetSubString(text, 0, mid - 1)) <= limit) low = mid;
        else high = mid;
    }
    if (!low) return "";
    return llGetSubString(text, 0, low - 1);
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

integer trackCount()
{
    return llGetListLength(gCatalog) / 3;
}

string trackTitle(integer track)
{
    return llList2String(gCatalog, track * 3 + 1);
}

integer trackIndex(string title)
{
    integer at = llListFindList(gCatalog, [title]);
    if (at < 0) return -1;
    return at / 3;
}

integer trackMax(integer track)
{
    return llList2Integer(gCatalog, track * 3 + 2);
}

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

integer trackFirst(integer track)
{
    if (partName(track, 0) != "") return 0;
    return 1;
}

integer trackParts(integer track)
{
    integer first = gFirstPart;
    if (track != gSelected) first = trackFirst(track);
    return trackMax(track) + 1 - first;
}

string soundName(integer track, integer position)
{
    integer first = gFirstPart;
    if (track != gSelected) first = trackFirst(track);
    if (position < 0 || position + first > trackMax(track)) return "";
    return partName(track, position + first);
}

string clipName(integer position)
{
    return soundName(gSelected, position);
}

integer memoryRoom()
{
    if (llGetFreeMemory() >= 8192) return TRUE;
    if (!gMemoryBlocked) llOwnerSay("メモリ不足のため読込を中止しました / Not enough script memory");
    gMemoryBlocked = TRUE;
    return FALSE;
}

beginScan()
{
    gSelected = 0;
    gFirstPart = 0;
    gRunPos = 0;
    gSessions = [];
    gReady = FALSE;
    gMemoryBlocked = FALSE;
    gScanAt = 0;
    gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
    gScanSounds = 0;
    gScanPhase = 1;
    gCatalog = [];
    gReserved = [];
    gRun = [];
    gRunOrder = [];
    gNextOrder = [];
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
                if (trackIndex(title) < 0) gCatalog += [trackCount() + 1, title, -1];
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
        integer at = gScanAt * 3;
        if (valid)
        {
            gCatalog = llListReplaceList(gCatalog, [gScanAt + 1, title, last], at, at + 2);
            ++gScanAt;
        }
        else
        {
            gCatalog = llDeleteSubList(gCatalog, at, at + 2);
            notify("連番の欠番・重複 / Missing or duplicate part: " + title);
        }
        if (gScanAt < trackCount()) return FALSE;
    }
    gScanPhase = 0;
    return TRUE;
}

// Persist names, not catalog indices. JSON preserves punctuation and order.
saveReservations()
{
    list names = [];
    integer i;
    for (i = 0; i < llGetListLength(gReserved); ++i)
        names += [trackTitle(llList2Integer(gReserved, i))];
    string value = "[]";
    if (llGetListLength(names)) value = llList2Json(JSON_ARRAY, names);
    if (llLinksetDataWrite("SLMP.reserved", value) != 0
        && llLinksetDataRead("SLMP.reserved") != value)
        llOwnerSay("Reservation save failed / 予約保存失敗");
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
    if (llJsonValueType(value, []) == JSON_ARRAY)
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

loadReservations()
{
    string value = llLinksetDataRead("SLMP.reserved");
    if (value == "") value = llLinksetDataRead("MP_RESERVATION");
    if (llJsonValueType(value, []) == JSON_ARRAY)
    {
        integer i;
        for (i = 0; i < MAX_TRACKS; ++i)
        {
            string title = llJsonGetValue(value, [i]);
            if (title == JSON_INVALID) return;
            integer idx = trackIndex(title);
            if (idx >= 0 && llListFindList(gReserved, [idx]) < 0) gReserved += [idx];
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
    llSetText(shortText(title, 90) + "\n" + stateText(jp)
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
    gLookLimit = PRELOAD_AHEAD;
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

prepareSongState(integer index, integer firstClip, integer autoplay)
{
    clearPlaybackState(FALSE);
    integer count = trackCount();
    if (count == 0) { updateHover(); return; }
    if (index < 0) index = count - 1;
    if (index >= count) index = 0;
    gSelected = index;
    gFirstPart = trackFirst(index);
    if (!trackParts(gSelected))
    {
        clearPlaybackState(TRUE);
        updateHover();
        return;
    }
    if (firstClip < 0 || firstClip >= trackParts(gSelected)) firstClip = 0;
    gClip = firstClip;
    gAutostart = autoplay;
    gWarmIndex = gClip;
    gPreloadedThrough = gClip - 1;
    gWarmEnd = gClip + PRELOAD_AHEAD + 1;
    if (gWarmEnd > trackParts(gSelected)) gWarmEnd = trackParts(gSelected);
    gWarmUntil = 0.0;
    gPhase = 1;
    updateHover();
}

prepareSong(integer index, integer firstClip, integer autoplay)
{
    stopAudio(FALSE);
    prepareSongState(index, firstClip, autoplay);
}

// Only one call for each reservation. The timer never replays a queued clip at its boundary.
reserveNext(integer next, float now)
{
    if (gQueuedClip != -1) return;
    if (next != gClip + 1 || next >= trackParts(gSelected)) return;
    llPlaySound(clipName(next), gVolume);
    gQueuedClip = next;
    if (gTestMode)
        notify("QUEUE " + clipName(next)
            + " remaining=" + (string)(gClipEnd - now)
            + " dilation=" + (string)llGetRegionTimeDilation());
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

integer sessionIndex(key avatar)
{
    integer i;
    for (i = 0; i < llGetListLength(gSessions); i += 4)
        if (llList2Key(gSessions, i) == avatar) return i;
    return -1;
}

setSession(key avatar, integer menu, integer page)
{
    integer i = sessionIndex(avatar);
    list record = [avatar, menu, page, llGetTime() + 120.0];
    if (i >= 0) gSessions = llListReplaceList(gSessions, record, i, i + 3);
    else
    {
        if (llGetListLength(gSessions) >= 16) gSessions = llDeleteSubList(gSessions, 0, 3);
        gSessions += record;
    }
}

// Build the selection only in response to an explicit user selection/edit.
integer writeSelection(string doc)
{
    if (doc == JSON_INVALID || llJsonValueType(doc, ["tracks"]) != JSON_ARRAY) return FALSE;
    if (llLinksetDataRead(SET_KEY) == doc) return TRUE;
    if (llLinksetDataWrite(SET_KEY, doc) == 0) return TRUE;
    llOwnerSay("セットリスト保存失敗 / Setlist save failed");
    return FALSE;
}

integer selectSet(list tracks, string source)
{
    string ordering = "sequence";
    if (gRandom) ordering = "random";
    string doc = llList2Json(JSON_OBJECT, ["source", source, "order", ordering, "repeat_mode", gRepeat]);
    string repeated = JSON_FALSE;
    if (gRepeat) repeated = JSON_TRUE;
    doc = llJsonSetValue(doc, ["repeat"], repeated);
    string values = "[";
    integer i;
    for (i = 0; i < llGetListLength(tracks); ++i)
    {
        integer track = llList2Integer(tracks, i);
        string record = llList2Json(JSON_OBJECT,
            ["number", i + 1, "title", trackTitle(track), "max_part", trackMax(track)]);
        if (i) values += ",";
        values += record;
    }
    values += "]";
    doc = llJsonSetValue(doc, ["tracks"], values);
    values = "";
    return writeSelection(doc);
}

list savedTracks()
{
    string doc = llLinksetDataRead(SET_KEY);
    if (llJsonValueType(doc, ["tracks"]) != JSON_ARRAY) return [];
    list tracks = [];
    integer i = 0;
    while (llJsonValueType(doc, ["tracks", i]) != JSON_INVALID)
    {
        if (i >= MAX_TRACKS) return [];
        string title;
        integer legacy = llJsonValueType(doc, ["tracks", i]) == JSON_STRING;
        if (legacy) title = llJsonGetValue(doc, ["tracks", i]);
        else
        {
            if (llJsonValueType(doc, ["tracks", i]) != JSON_OBJECT) return [];
            if (llJsonValueType(doc, ["tracks", i, "number"]) != JSON_NUMBER
                || llJsonValueType(doc, ["tracks", i, "max_part"]) != JSON_NUMBER) return [];
            if ((integer)llJsonGetValue(doc, ["tracks", i, "number"]) != i + 1) return [];
            title = llJsonGetValue(doc, ["tracks", i, "title"]);
        }
        integer track = trackIndex(title);
        if (track < 0 || llListFindList(tracks, [track]) >= 0) return [];
        if (!legacy && (integer)llJsonGetValue(doc, ["tracks", i, "max_part"]) != trackMax(track)) return [];
        tracks += [track];
        ++i;
    }
    return tracks;
}

integer updateSelectionOptions(integer repeatOnly)
{
    string doc = llLinksetDataRead(SET_KEY);
    if (doc == "") return TRUE; // No selection yet: do not create one.
    if (llJsonValueType(doc, ["tracks"]) != JSON_ARRAY) return FALSE;
    if (repeatOnly)
    {
        string repeated = JSON_FALSE;
        if (gRepeat) repeated = JSON_TRUE;
        doc = llJsonSetValue(doc, ["repeat"], repeated);
        return writeSelection(llJsonSetValue(doc, ["repeat_mode"], (string)gRepeat));
    }
    string ordering = "sequence";
    if (gRandom) ordering = "random";
    return writeSelection(llJsonSetValue(doc, ["order"], ordering));
}

// Freeze the complete song order at Play. Keep selected membership unchanged.
list makeRunOrder(list tracks, integer random, integer avoid)
{
    list order = [];
    integer i;
    integer count = llGetListLength(tracks);
    for (i = 0; i < count; ++i) order += [i];
    if (random && count > 1) order = llListRandomize(order, 1);
    if (random && count > 1 && llList2Integer(tracks, llList2Integer(order, 0)) == avoid)
        order = llList2List(order, 1, -1) + [llList2Integer(order, 0)];
    return order;
}

integer saveRunOrder(list tracks, list order)
{
    list numbers = [];
    integer i;
    for (i = 0; i < llGetListLength(tracks); ++i) numbers += [llList2Integer(tracks, i) + 1];
    // References only. Song names and part metadata live in the one catalog.
    string doc = llJsonSetValue("{}", ["catalog_numbers"], llList2Json(JSON_ARRAY, numbers));
    doc = llJsonSetValue(doc, ["play_order"], llList2Json(JSON_ARRAY, order));
    if (llLinksetDataRead(ORDER_KEY) == doc || llLinksetDataWrite(ORDER_KEY, doc) == 0) return TRUE;
    llOwnerSay("再生順保存失敗 / Playback order save failed");
    return FALSE;
}

integer nextRunTrack()
{
    integer count = llGetListLength(gRun);
    if (!count) return -1;
    integer next = gRunPos + 1;
    if (next >= count)
    {
        if (gRepeat != 2) return -1;
        list order = gNextOrder;
        if (!llGetListLength(order)) order = makeRunOrder(gRun, gRunRandom, gSelected);
        if (!saveRunOrder(gRun, order)) return -1;
        gRunOrder = order;
        gNextOrder = [];
        next = 0;
    }
    gRunPos = next;
    return llList2Integer(gRun, llList2Integer(gRunOrder, next));
}

integer previousRunTrack()
{
    if (!llGetListLength(gRun)) return -1;
    if (gRunPos > 0) --gRunPos;
    return llList2Integer(gRun, llList2Integer(gRunOrder, gRunPos));
}

startRun(key avatar)
{
    list tracks = savedTracks();
    if (!llGetListLength(tracks))
    {
        llRegionSayTo(avatar, 0, "先に曲を選択してください / Select tracks first");
        return;
    }
    integer random = llJsonGetValue(llLinksetDataRead(SET_KEY), ["order"]) == "random";
    list order = makeRunOrder(tracks, random, -1);
    if (!saveRunOrder(tracks, order)) return;
    gRun = tracks;
    gRunRandom = random;
    gRunOrder = order;
    gNextOrder = [];
    gRunPos = 0;
    gOperator = avatar;
    prepareSong(llList2Integer(gRun, llList2Integer(order, 0)), 0, TRUE);
}

// Fill unused slots in the current + next-two window with the next song's parts.
// This previews an order entry; it never advances the song or queues its sound.
preloadAcrossTrack(integer count)
{
    integer slots = PRELOAD_AHEAD - (count - gClip - 1);
    if (slots <= 0 || gPreloadedThrough < count - 1) return;
    integer upcoming = -1;
    if (gRepeat == 1) upcoming = gSelected;
    else if (gRunPos + 1 < llGetListLength(gRunOrder))
        upcoming = llList2Integer(gRun, llList2Integer(gRunOrder, gRunPos + 1));
    else if (gRepeat == 2 && llGetListLength(gRun))
    {
        if (!llGetListLength(gNextOrder)) gNextOrder = makeRunOrder(gRun, gRunRandom, gSelected);
        upcoming = llList2Integer(gRun, llList2Integer(gNextOrder, 0));
    }
    if (upcoming < 0) return;
    if (gLookTrack != upcoming) { gLookTrack = upcoming; gLookCount = 0; gLookLimit = PRELOAD_AHEAD; }
    if (gLookCount >= slots || gLookCount >= gLookLimit) return;
    gLookLimit = trackParts(upcoming);
    if (gLookCount >= gLookLimit) return;
    llPreloadSound(soundName(upcoming, gLookCount));
    ++gLookCount;
}

string buttonJapanese(string label)
{
    if (label == "Single Track") return "曲選択";
    if (label == "Random") return "ランダム";
    if (label == "Sequence") return "順次";
    if (label == "Play Mode") return "再生方式";
    if (label == "Clear Queue") return "予約解除";
    if (label == "Select All") return "予約全曲";
    if (label == "Edit Queue") return "予約編集";
    if (label == "Play All") return "全曲再生";
    if (label == "Play Queue") return "予約再生";
    if (label == "Clip Seconds") return "秒数設定";
    if (label == "Prev Page") return "前ページ";
    if (label == "Next Page") return "次ページ";
    if (label == "Back") return "戻る";
    if (label == "Stop") return "停止";
    if (label == "Close") return "閉じる";
    if (label == "Radius -") return "距離−";
    if (label == "Radius +") return "距離＋";
    if (label == "Toggle Text") return "表示切替";
    if (label == "Wait -") return "待機−";
    if (label == "Wait +") return "待機＋";
    if (label == "Reload") return "再読込";
    if (label == "Play") return "再生";
    if (label == "Pause") return "一時停止";
    if (label == "Prev Track") return "前の曲";
    if (label == "Next Track") return "次の曲";
    if (label == "Tracks") return "曲一覧";
    if (label == "Volume -") return "音量−";
    if (label == "Volume +") return "音量＋";
    if (label == "Repeat") return "リピート";
    if (label == "Settings") return "設定";
    if (label == "Toggle Notice") return "通知切替";
    return label;
}

// The touch path opens a small fixed menu without scanning or parsing a setlist.
openHome(key avatar, integer page)
{
    integer jp = isJapanese(avatar);
    list buttons;
    string text = tr(jp, "音楽プレーヤー ", "Music Player ") + VERSION;
    if (gMemoryBlocked)
    {
        if (jp) buttons = ["再読込", "閉じる"];
        else buttons = ["Reload", "Close"];
        setSession(avatar, 6, page);
        llDialog(avatar, text + tr(jp, "\nメモリ不足で読込を中止しました。", "\nLow memory. Loading stopped."), buttons, gChannel);
        return;
    }
    if (jp) buttons = ["再生", "一時停止", "停止", "前の曲", "次の曲", "曲一覧",
        "音量−", "音量＋", "再生方式", "設定", "予約編集", "閉じる"];
    else buttons = ["Play", "Pause", "Stop", "Prev Track", "Next Track", "Tracks",
        "Volume -", "Volume +", "Play Mode", "Settings", "Edit Queue", "Close"];
    if (!gReady) text += "\n" + stateText(jp);
    else if (!trackCount()) text += tr(jp, "\n再生できる音源がありません。", "\nNo playable sounds.");
    else if (!gHover)
        text += "\n" + shortText(trackTitle(gSelected), 84) + "\n" + stateText(jp);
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
            if (menu == 5 && llListFindList(gReserved, [page * 4 + i]) >= 0) mark = "[" + (string)(llListFindList(gReserved, [page * 4 + i]) + 1) + "] ";
            text += "\n" + number + ": " + mark + shortText(trackTitle(page * 4 + i), 66);
            buttons += [number];
        }
        if (jp) buttons += ["前ページ", "次ページ", "戻る", "停止", "閉じる"];
        else buttons += ["Prev Page", "Next Page", "Back", "Stop", "Close"];
        if (menu == 5)
        {
            text = tr(jp, "予約編集（番号で追加・解除）", "Queue: toggle by number") + "\n" + text;
            if (jp) buttons += ["予約全曲", "予約解除", "予約再生"];
            else buttons += ["Select All", "Clear Queue", "Play Queue"];
        }
    }
    else if (menu == 4)
    {
        text = tr(jp, "楽曲・再生方式", "Tracks / playback") + tr(jp, "\n予約曲数: ", "\nReserved: ") + (string)llGetListLength(gReserved)
            + tr(jp, "\n方式: ", "\nOrder: ") + tr(gRandom, tr(jp, "ランダム", "Random"), tr(jp, "順次", "Sequence"))
            + tr(jp, "\nリピート: ", "\nRepeat: ") + repeatText(jp);
        if (jp) buttons = ["曲選択", "予約編集", "予約再生", "全曲再生", "順次", "ランダム", "リピート", "戻る", "閉じる"];
        else buttons = ["Single Track", "Edit Queue", "Play Queue", "Play All", "Sequence", "Random", "Repeat", "Back", "Close"];
    }
    else if (menu == 2)
    {
        text += tr(jp, "\n距離 ", "\nRadius ") + (string)llRound(gRadius) + "m"
            + tr(jp, " / 先読み後の待機 ", " / Preload wait ") + (string)llRound(gCacheWait) + tr(jp, "秒", " sec")
            + tr(jp, "\n再読込は再生を止め、音声と設定を読み直します。", "\nReload stops playback and reloads settings.");
        text += tr(jp, "\n区間秒数: ", "\nClip seconds: ") + (string)gSeconds;
        if (jp) buttons = ["距離−", "距離＋", "表示切替", "待機−", "待機＋", "再読込", "通知切替", "戻る", "停止", "閉じる"];
        else buttons = ["Radius -", "Radius +", "Toggle Text", "Wait -", "Wait +", "Reload", "Toggle Notice", "Back", "Stop", "Close"];
        if (avatar == llGetOwner()) buttons += [tr(jp, "秒数設定", "Clip Seconds")];
    }
    else { showHome(avatar); return; }
    if (menu != 1)
    {
        if (gTestMode) text += tr(jp, "\n通知ON：テストモード", "\nNotifications ON: Test mode");
        else text += tr(jp, "\n通知OFF：通常モード", "\nNotifications OFF: Normal mode");
    }
    setSession(avatar, menu, page);
    llDialog(avatar, shortText(text, 480), buttons, gChannel);
}



// Keep the dialog listener and its channel while replacing inventory indices.
reloadPlayer(integer settings)
{
    if (gPhase || gPaused) stopAudio(TRUE);
    else clearPlaybackState(TRUE);
    beginScan();
    configureTouch();
    if (settings)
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
            else if (llList2Integer(gSessions, at + 2) == -1)
                gSessions = llListReplaceList(gSessions, [0], at + 2, at + 2);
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
            if (session >= 0) gSessions = llDeleteSubList(gSessions, session, session + 3);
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
        if (llGetTime() > llList2Float(gSessions, session + 3)) { showHome(id); return; }
        integer menu = llList2Integer(gSessions, session + 1);
        integer page = llList2Integer(gSessions, session + 2);
        if ((menu == 2 || menu == 6) && message == "再読込")
        {
            reloadPlayer(TRUE);
            showHome(id);
            return;
        }
        if (gMemoryBlocked || menu == 6) { showHome(id); return; }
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
            list previousReserved = gReserved;
            integer previousRandom = gRandom;
            integer previousRepeat = gRepeat;
            if (message == "順次") gRandom = FALSE;
            else if (message == "ランダム") gRandom = TRUE;
            else if (message == "リピート") gRepeat = (gRepeat + 1) % 3;
            else if (message == "予約解除") gReserved = [];
            else if (message == "予約全曲" || message == "全曲再生")
            {
                list allTracks = [];
                integer k;
                for (k = 0; k < trackCount(); ++k) allTracks += [k];
                if (message == "予約全曲") gReserved = allTracks;
                else if (selectSet(allTracks, "all")) startRun(id);
            }
            else if (message == "予約再生")
            {
                // Switching to the reserved target is an explicit selection.
                integer ready = TRUE;
                if (llJsonGetValue(llLinksetDataRead(SET_KEY), ["source"]) != "reservation")
                    ready = selectSet(gReserved, "reservation");
                if (ready) startRun(id);
            }
            else if (menu == 5)
            {
                if (message == "前ページ") --page;
                else if (message == "次ページ") ++page;
                else if (llListFindList(["1", "2", "3", "4"], [message]) >= 0)
                {
                    integer track = page * 4 + (integer)message - 1;
                    if (track < trackCount())
                    {
                        integer at = llListFindList(gReserved, [track]);
                        if (at < 0) gReserved += [track];
                        else gReserved = llDeleteSubList(gReserved, at, at);
                    }
                }
            }
            if (message == "予約解除" || message == "予約全曲" || (menu == 5 && llListFindList(["1", "2", "3", "4"], [message]) >= 0))
            {
                if (selectSet(gReserved, "reservation")) saveReservations();
                else gReserved = previousReserved;
            }
            if (message == "順次" || message == "ランダム" || message == "リピート")
            {
                if (!updateSelectionOptions(message == "リピート"))
                { gRandom = previousRandom; gRepeat = previousRepeat; }
                saveSettings();
            }
            updateHover();
            showMenu(id, menu, page);
            return;
        }
        if (menu == 1)
        {
            if (message == "前ページ") --page;
            else if (message == "次ページ") ++page;
            else if (llListFindList(["1", "2", "3", "4"], [message]) >= 0)
            {
                integer song = page * 4 + (integer)message - 1;
                if (song < trackCount())
                {
                    if (selectSet([song], "single")) startRun(id);
                }
                showMenu(id, 0, 0);
                return;
            }
            showMenu(id, 1, page);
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
                if (gPaused) { gOperator = id; prepareSong(gSelected, gClip, TRUE); }
                else startRun(id);
            }
            else if (gPhase == 1) { gOperator = id; gAutostart = TRUE; }
        }
        else if (message == "一時停止")
        {
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; }
        }
        else if (message == "前の曲" || message == "次の曲")
        {
            integer n = llGetListLength(gRun);
            if (n > 0)
            {
                integer next;
                if (message == "前の曲") next = previousRunTrack();
                else next = nextRunTrack();
                if (next >= 0) { gOperator = id; prepareSong(next, 0, TRUE); }
                else stopAudio(TRUE);
            }
            else
            {
                n = trackCount();
                integer step = 1;
                if (message == "前の曲") step = -1;
                if (n > 0)
                    if (selectSet([(gSelected + step + n) % n], "single")) startRun(id);
            }
        }
        else if (message == "音量−") gVolume -= 0.1;
        else if (message == "音量＋") gVolume += 0.1;
        else if (message == "リピート")
        {
            integer previousRepeat = gRepeat;
            gRepeat = (gRepeat + 1) % 3;
            if (!updateSelectionOptions(TRUE)) gRepeat = previousRepeat;
        }
        if (gVolume < 0.0) gVolume = 0.0;
        if (gVolume > 1.0) gVolume = 1.0;
        if (message == "音量−" || message == "音量＋" || message == "リピート") saveSettings();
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
                if (trackCount()) gFirstPart = trackFirst(0);
                updateHover();
            }
            return;
        }
        sampleMemory();
        if ((gPhase != 0 || gPaused) && !operatorNearby(gOperator))
        {
            stopAudio(TRUE);
            notify("STOP: operator left the 20m range or region.");
            updateHover();
            return;
        }
        float now = llGetTime();
        integer i;
        for (i = llGetListLength(gSessions) - 4; i >= 0; i -= 4)
        {
            if (now > llList2Float(gSessions, i + 3))
                gSessions = llDeleteSubList(gSessions, i, i + 3);
        }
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
            if (!gAutostart) { gPhase = 0; gOperator = NULL_KEY; updateHover(); return; }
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
            if (gTestMode) notify("START " + clipName(gClip) + " clock=" + (string)gClipStart + " duration=" + (string)gSeconds);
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
                    reserveNext(next, now);
                    boundary = llGetTime();
                    notify("LATE_QUEUE " + clipName(next)
                        + " late=" + (string)(boundary - gClipEnd));
                }
            }
            ++gClip;
            gClipStart = boundary;
            gClipEnd = boundary + gSeconds;
            gQueuedClip = -1;
            if (gTestMode)
                notify("BOUNDARY_EST " + clipName(gClip)
                    + " elapsed=" + (string)now
                    + " scheduled=" + (string)boundary
                    + " duration=" + (string)gSeconds);
            updateHover();
            return;
        }
        if (gClip == count - 1 && now >= gClipEnd + FINISH_GRACE)
        {
            integer nextSong = -1;
            if (gRepeat == 1) nextSong = gSelected;
            else nextSong = nextRunTrack();
            key previousOperator = gOperator;
            // Let the final sound expire naturally; no llStopSound at a guessed finish.
            notify("DONE_EST " + clipName(gClip));
            clearPlaybackState(TRUE);
            if (nextSong >= 0 && operatorNearby(previousOperator))
            {
                gOperator = previousOperator;
                // Preload the next song without cutting any residual last clip.
                prepareSongState(nextSong, 0, TRUE);
            }
            updateHover();
            return;
        }
        // Reserve first: llPreloadSound can block the script for about one second.
        if (gClip + 1 < count && gQueuedClip == -1
            && now >= gClipStart + QUEUE_MIN_PLAY
            && gClipEnd - now <= QUEUE_LEAD)
        {
            reserveNext(gClip + 1, now);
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
