// SL_Music_Player | Version: v0.8.0-beta.7
// beta.7: Direct touch menu, bounded inventory scan, frozen song-index order.
// Built from the locally tracked beta.4; not a renamed beta.5/beta.6 file.
// Second Life / Mono LSL. Put this script and sounds in the SAME prim.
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

string VERSION = "v0.8.0-beta.7";
integer gTestMode = FALSE;
float OPERATOR_LIMIT = 20.0;
key gOperator = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 20;

integer gMinFree = 65536;
float gMemoryAt;
list gTitles;
list gPlaylist;
list gSessions; // stride 4: avatar key, menu (0/1/2), page, expiry time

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
list gScanCandidates;
string SET_KEY = "MP_SETLIST";
integer gRunPos;
integer gRandom;
float gVolume = 1.0;
float gRadius = 20.0;
integer gHover = TRUE;
integer gChannel;
integer gListener;

// A root prim's click action overrides a child prim's action. Normalize both
// when the player script/sounds are installed in a child prim.
configureTouch()
{
    llSetClickAction(CLICK_ACTION_TOUCH);
    // 43 = PRIM_CLICK_ACTION (also accepted by older offline LSL parsers).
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

list songFiles(string title)
{
    list result = [];
    integer i;
    integer n = llGetInventoryNumber(INVENTORY_SOUND);
    for (i = 0; i < n; ++i)
    {
        string item = llGetInventoryName(INVENTORY_SOUND, i);
        if (partNumber(item) >= 0 && songTitle(item) == title) result += [item];
    }
    return llListSort(result, 1, TRUE);
}

beginScan()
{
    gReady = FALSE;
    gScanAt = 0;
    gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
    gScanSounds = 0;
    gScanPhase = 1;
    gScanCandidates = [];
    gTitles = [];
    gReserved = [];
    gRun = [];
    gRunOrder = [];
    gNextOrder = [];
}

integer scanStep()
{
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
                if (llListFindList(gScanCandidates, [title]) < 0) gScanCandidates += [title];
                if (gScanSounds > MAX_SOUNDS || llGetListLength(gScanCandidates) > MAX_TRACKS)
                {
                    gScanCandidates = [];
                    gScanPhase = 0;
                    llOwnerSay("音源上限超過 / Limit: 120 clips, 20 tracks");
                    return TRUE;
                }
            }
        }
        if (gScanAt < gScanTotal) return FALSE;
        gScanCandidates = llListSort(gScanCandidates, 1, TRUE);
        gScanPhase = 2;
        return FALSE;
    }
    if (llGetListLength(gScanCandidates))
    {
        string title = llList2String(gScanCandidates, 0);
        gScanCandidates = llDeleteSubList(gScanCandidates, 0, 0);
        list files = songFiles(title);
        integer size = llGetListLength(files);
        integer first = partNumber(llList2String(files, 0));
        integer valid = size > 0 && (first == 0 || first == 1);
        integer j;
        for (j = 0; j < size; ++j)
            if (partNumber(llList2String(files, j)) != j + first) valid = FALSE;
        if (valid) gTitles += [title];
        else notify("連番の欠番・重複 / Missing or duplicate part: " + title);
        if (llGetListLength(gScanCandidates)) return FALSE;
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
        names += [llList2String(gTitles, llList2Integer(gReserved, i))];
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
        list names = llJson2List(value);
        integer i;
        for (i = 0; i < llGetListLength(names); ++i)
        {
            integer idx = llListFindList(gTitles, [llList2String(names, i)]);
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
    
    if (gPhase == 1) return tr(jp, "先読み中 ", "Preloading ") + (string)(gWarmIndex - gClip) + "/" + (string)(gWarmEnd - gClip);
    if (gPhase == 2) return tr(jp, "再生準備中", "Preparing");
    if (gPhase == 3) return tr(jp, "再生中 ", "Playing ") + (string)(gClip + 1) + "/" + (string)llGetListLength(gPlaylist);
    if (gPaused) return tr(jp, "一時停止（再開は現在区間の先頭）", "Paused (resume from clip start)");
    return tr(jp, "停止中", "Stopped");
}

updateHover()
{
    integer jp = isJapanese(llGetOwner());
    if (!gHover) { llSetText("", ZERO_VECTOR, 0.0); return; }
    string title = tr(jp, "音声なし", "No sounds");
    if (llGetListLength(gTitles) > 0) title = llList2String(gTitles, gSelected);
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
    if (rewind) { gClip = 0; gOperator = NULL_KEY; gPlaylist = []; }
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
    integer count = llGetListLength(gTitles);
    if (count == 0) { updateHover(); return; }
    if (index < 0) index = count - 1;
    if (index >= count) index = 0;
    gSelected = index;
    gPlaylist = [];
    gPlaylist = songFiles(llList2String(gTitles, gSelected));
    if (firstClip < 0 || firstClip >= llGetListLength(gPlaylist)) firstClip = 0;
    gClip = firstClip;
    gAutostart = autoplay;
    gWarmIndex = gClip;
    gPreloadedThrough = gClip - 1;
    gWarmEnd = gClip + PRELOAD_AHEAD + 1;
    if (gWarmEnd > llGetListLength(gPlaylist)) gWarmEnd = llGetListLength(gPlaylist);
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
    if (next != gClip + 1 || next >= llGetListLength(gPlaylist)) return;
    llPlaySound(llList2String(gPlaylist, next), gVolume);
    gQueuedClip = next;
    if (gTestMode)
        notify("QUEUE " + llList2String(gPlaylist, next)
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
        llPreloadSound(llList2String(gPlaylist, next));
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
    list names = [];
    integer i;
    for (i = 0; i < llGetListLength(tracks); ++i)
        names += [llList2String(gTitles, llList2Integer(tracks, i))];
    string ordering = "sequence";
    if (gRandom) ordering = "random";
    string doc = llList2Json(JSON_OBJECT, ["source", source, "order", ordering, "repeat_mode", gRepeat]);
    string repeated = JSON_FALSE;
    if (gRepeat) repeated = JSON_TRUE;
    doc = llJsonSetValue(doc, ["repeat"], repeated);
    string values = "[]";
    if (llGetListLength(names)) values = llList2Json(JSON_ARRAY, names);
    doc = llJsonSetValue(doc, ["tracks"], values);
    for (i = 0; i < llGetListLength(names); ++i)
        if (llJsonGetValue(doc, ["tracks", i]) != llList2String(names, i)) return FALSE;
    return writeSelection(doc);
}

list savedTracks()
{
    string doc = llLinksetDataRead(SET_KEY);
    if (llJsonValueType(doc, ["tracks"]) != JSON_ARRAY) return [];
    list names = llJson2List(llJsonGetValue(doc, ["tracks"]));
    if (llGetListLength(names) > MAX_TRACKS) return [];
    list tracks = [];
    integer i;
    for (i = 0; i < llGetListLength(names); ++i)
    {
        integer idx = llListFindList(gTitles, [llList2String(names, i)]);
        if (idx < 0 || llListFindList(tracks, [idx]) >= 0) return [];
        tracks += [idx];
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
    list names = [];
    integer i;
    for (i = 0; i < llGetListLength(tracks); ++i)
        names += [llList2String(gTitles, llList2Integer(tracks, i))];
    string doc = llJsonSetValue("{}", ["tracks"], llList2Json(JSON_ARRAY, names));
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
    list files = songFiles(llList2String(gTitles, upcoming));
    gLookLimit = llGetListLength(files);
    if (gLookCount >= gLookLimit) return;
    llPreloadSound(llList2String(files, gLookCount));
    ++gLookCount;
}

string buttonEnglish(string label)
{
    if (label == "曲選択") return "Single Track";
    if (label == "ランダム") return "Random";
    if (label == "順次") return "Sequence";
    if (label == "再生方式") return "Play Mode";
    if (label == "予約解除") return "Clear Queue";
    if (label == "予約全曲") return "Select All";
    if (label == "予約編集") return "Edit Queue";
    if (label == "全曲再生") return "Play All";
    if (label == "予約再生") return "Play Queue";
    if (label == "秒数設定") return "Clip Seconds";
    if (label == "前ページ") return "Prev Page";
    if (label == "次ページ") return "Next Page";
    if (label == "戻る") return "Back";
    if (label == "停止") return "Stop";
    if (label == "閉じる") return "Close";
    if (label == "距離−") return "Radius -";
    if (label == "距離＋") return "Radius +";
    if (label == "表示切替") return "Toggle Text";
    if (label == "待機−") return "Wait -";
    if (label == "待機＋") return "Wait +";
    if (label == "再読込") return "Reload";
    if (label == "再生") return "Play";
    if (label == "一時停止") return "Pause";
    if (label == "前の曲") return "Prev Track";
    if (label == "次の曲") return "Next Track";
    if (label == "曲一覧") return "Tracks";
    if (label == "音量−") return "Volume -";
    if (label == "音量＋") return "Volume +";
    if (label == "リピート") return "Repeat";
    if (label == "設定") return "Settings";
    if (label == "先読み") return "Preload";
    if (label == "通知切替") return "Toggle Notice";
    return label;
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
    if (label == "Preload") return "先読み";
    if (label == "Toggle Notice") return "通知切替";
    return label;
}

// The touch path opens a small fixed menu without scanning or parsing a setlist.
showHome(key avatar)
{
    integer jp = isJapanese(avatar);
    list buttons;
    if (jp) buttons = ["再生", "一時停止", "停止", "前の曲", "次の曲", "曲一覧",
        "音量−", "音量＋", "再生方式", "設定", "予約編集", "閉じる"];
    else buttons = ["Play", "Pause", "Stop", "Prev Track", "Next Track", "Tracks",
        "Volume -", "Volume +", "Play Mode", "Settings", "Edit Queue", "Close"];
    string text = tr(jp, "音楽プレーヤー ", "Music Player ") + VERSION;
    if (!gReady) text += tr(jp, "\n音源を読み込み中…", "\nLoading sounds...");
    else if (!gHover && llGetListLength(gTitles))
        text += "\n" + shortText(llList2String(gTitles, gSelected), 84) + "\n" + stateText(jp);
    setSession(avatar, 0, 0);
    llDialog(avatar, text, buttons, gChannel);
}

showMenu(key avatar, integer menu, integer page)
{
    if (menu == 0) { showHome(avatar); return; }
    integer jp = isJapanese(avatar);
    integer count = llGetListLength(gTitles);
    string title = tr(jp, "音声なし", "No sounds");
    if (count > 0) title = llList2String(gTitles, gSelected);
    // llDialog cannot update an already displayed panel. Keep live state in hover text.
    string text = tr(jp, "音楽プレーヤー", "Music Player") + " " + VERSION;
    if (gHover)
        text += tr(jp, "\n現在の曲・再生状態はホバーテキストに表示します。", "\nLive song and playback status are shown in hover text.");
    else
        text += tr(jp, "\n表示時点：", "\nSnapshot: ") + shortText(title, 84)
            + "\n" + stateText(jp);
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
            text += "\n" + number + ": " + mark + shortText(llList2String(gTitles, page * 4 + i), 66);
            buttons += [number];
        }
        buttons += ["前ページ", "次ページ", "戻る", "停止", "閉じる"];
        if (menu == 5) { text = tr(jp, "予約編集：番号で追加・解除", "Queue: toggle by number") + "\n" + text; buttons += ["予約全曲", "予約解除", "予約再生"]; }
    }
    else if (menu == 4)
    {
        text = tr(jp, "楽曲・再生方式", "Tracks / playback") + tr(jp, "\n予約曲数: ", "\nReserved: ") + (string)llGetListLength(gReserved)
            + tr(jp, "\n方式: ", "\nOrder: ") + tr(gRandom, tr(jp, "ランダム", "Random"), tr(jp, "順次", "Sequence"))
            + tr(jp, "\nリピート: ", "\nRepeat: ") + repeatText(jp);
        buttons = ["曲選択", "予約編集", "予約再生", "全曲再生", "順次", "ランダム", "リピート", "戻る", "閉じる"];
    }
    else if (menu == 2)
    {
        text += tr(jp, "\n距離 ", "\nRadius ") + (string)llRound(gRadius) + "m"
            + tr(jp, " / 先読み後の待機 ", " / Preload wait ") + (string)llRound(gCacheWait) + tr(jp, "秒", " sec")
            + tr(jp, "\n再読込は再生を止め、音声と設定を読み直します。", "\nReload stops playback and reloads settings.");
        text += tr(jp, "\n区間秒数: ", "\nClip seconds: ") + (string)gSeconds;
        buttons = ["距離−", "距離＋", "表示切替", "待機−", "待機＋", "再読込", "通知切替", "戻る", "停止", "閉じる"];
        if (avatar == llGetOwner()) buttons += ["秒数設定"];
    }
    else
    {
        menu = 0;
        if (!gHover)
            text += tr(jp, "\n音量 ", "\nVolume ") + (string)llRound(gVolume * 100.0)
                + tr(jp, "% / リピート ", "% / Repeat ") + repeatText(jp);
        text += tr(jp, "\n閉じる：メニューのみ閉じます。", "\nClose dismisses menu only.");
        buttons = ["再生", "一時停止", "停止", "前の曲", "次の曲", "曲一覧",
            "音量−", "音量＋", "再生方式", "設定", "先読み", "閉じる"];
    }
    if (menu != 1)
    {
        if (gTestMode) text += tr(jp, "\n通知ON：テストモード", "\nNotifications ON: Test mode");
        else text += tr(jp, "\n通知OFF：通常モード", "\nNotifications OFF: Normal mode");
    }
    if (!jp)
    {
        integer j;
        for (j = 0; j < llGetListLength(buttons); ++j)
            buttons = llListReplaceList(buttons, [buttonEnglish(llList2String(buttons, j))], j, j);
    }
    setSession(avatar, menu, page);
    llDialog(avatar, shortText(text, 480), buttons, gChannel);
}



default
{
    state_entry()
    {
        gChannel = -1000000 - (integer)llFrand(1900000000.0);
        gListener = llListen(gChannel, "", NULL_KEY, "");
        configureTouch();
        llSetTouchText(tr(isJapanese(llGetOwner()), "音楽プレーヤー", "Music Player"));
        llSetSoundQueueing(FALSE);
        llStopSound();
        float saved = (float)llLinksetDataRead(SECONDS_KEY);
        if (saved >= 2.0 && saved <= 30.0) gSeconds = saved;
        loadPreferences();
        llSetSoundRadius(gRadius);
        beginScan();
        llSetTimerEvent(0.10);
    }

    on_rez(integer start_parameter)
    {
        llResetScript();
    }

    changed(integer change)
    {
        if (change & (CHANGED_INVENTORY | CHANGED_OWNER))
        {
            stopAudio(TRUE);
            llResetScript();
        }
        if (change & CHANGED_LINK) configureTouch();
    }


    touch_start(integer total_number)
    {
        integer i;
        for (i = 0; i < total_number; ++i) showHome(llDetectedKey(i));
    }

    listen(integer channel, string name, key id, string message)
    {
        if (channel != gChannel) return;
        integer session = sessionIndex(id);
        if (session < 0) return;
        if (llGetTime() > llList2Float(gSessions, session + 3))
        {
            gSessions = llDeleteSubList(gSessions, session, session + 3);
            return;
        }
        integer menu = llList2Integer(gSessions, session + 1);
        integer page = llList2Integer(gSessions, session + 2);
        message = buttonJapanese(message);
        if (!operatorNearby(id))
        {
            llRegionSayTo(id, 0, tr(isJapanese(id),
                "操作するにはプレーヤーから20m以内に近づいてください。",
                "Move within 20m of the player to operate it."));
            return;
        }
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
        if (message == "閉じる")
        {
            gSessions = llDeleteSubList(gSessions, session, session + 3);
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
        if (!gReady && (menu == 1 || menu == 5 || message == "再生"
            || message == "前の曲" || message == "次の曲" || message == "先読み"
            || message == "全曲再生" || message == "予約再生" || message == "予約全曲" || message == "予約解除"))
        {
            llRegionSayTo(id, 0, tr(isJapanese(id), "音源を読み込み中です。", "Sounds are loading."));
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
            else if (message == "リピート")
        {
            integer previousRepeat = gRepeat;
            gRepeat = (gRepeat + 1) % 3;
            if (!updateSelectionOptions(TRUE)) gRepeat = previousRepeat;
        }
            else if (message == "予約解除") gReserved = [];
            else if (message == "予約全曲" || message == "全曲再生")
            {
                list allTracks = [];
                integer k;
                for (k = 0; k < llGetListLength(gTitles); ++k) allTracks += [k];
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
                    if (track < llGetListLength(gTitles))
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
                if (song < llGetListLength(gTitles))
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
            else if (message == "再読込") { stopAudio(TRUE); llResetScript(); return; }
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
            if (gPhase == 0 && llGetListLength(gTitles) > 0)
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
                n = llGetListLength(gTitles);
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
        else if (message == "先読み")
        {
            if (gPhase == 0) { gOperator = id; prepareSong(gSelected, 0, FALSE); }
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
        if (!gReady)
        {
            if (scanStep())
            {
                loadReservations();
                gReady = TRUE;
                configureTouch();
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
        integer count = llGetListLength(gPlaylist);
        if (gPhase == 1)
        {
            // One preload per timer event: no long blocking sleep loop.
            if (gWarmIndex < gWarmEnd)
            {
                llPreloadSound(llList2String(gPlaylist, gWarmIndex));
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
            llPlaySound(llList2String(gPlaylist, gClip), gVolume);
            gClipStart = llGetTime();
            gClipEnd = gClipStart + gSeconds;
            if (gTestMode) notify("START " + llList2String(gPlaylist, gClip) + " clock=" + (string)gClipStart + " duration=" + (string)gSeconds);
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
                    notify("LATE_QUEUE " + llList2String(gPlaylist, next)
                        + " late=" + (string)(boundary - gClipEnd));
                }
            }
            ++gClip;
            gClipStart = boundary;
            gClipEnd = boundary + gSeconds;
            gQueuedClip = -1;
            if (gTestMode)
                notify("BOUNDARY_EST " + llList2String(gPlaylist, gClip)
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
            notify("DONE_EST " + llList2String(gPlaylist, gClip));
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
