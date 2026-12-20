// SL_Music_Player | Version: v0.8.0-beta.3
// Second Life / Mono LSL. Put this script and sounds in the SAME prim.
// Sound names: title_000, title_001 ... (001 start also accepted for existing collections; optional .wav suffix).
// All visitors may operate the shared player. Close closes only the menu.
// Preload at most three clips including the current clip.
// One-slot native sound queue; the Viewer starts the reserved sound when the current sound ends.
// Timer tracks ESTIMATED boundaries, preloads at most the next two clips and reserves only one.

float gSeconds = 29.5;
string SECONDS_KEY = "SLMP.seconds";
float QUEUE_LEAD = 6.0; // reserve the next clip before the estimated end
float QUEUE_MIN_PLAY = 0.25; // let the current request start before queueing
float QUEUE_FLAG_WAIT = 0.75; // queuing is a prim property and is not instantaneous
float FINISH_GRACE = 1.0; // status only: never forcibly stop the naturally ending final clip

string VERSION = "v0.8.0-beta.3";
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
integer gLastSent = -1;
integer gWarmIndex = 0;
integer gWarmEnd = 0;
float gWarmUntil = 0.0;
float gCacheWait = 3.0;
float gBeginAt = 0.0;
float gClipStart = 0.0;
float gClipEnd = 0.0;
integer gQueuedClip = -1; // only one reserve; -1 means none scheduled
integer gPreloadedThrough = -1; // highest index requested from the current window
integer gRepeat = FALSE; // repeat the entire active run
integer gRunMode = 0; // 0 single, 1 reserved, 2 all
list gReserved;
integer gRunCount;
integer gRunRandom;
string SET_KEY = "MP_SETLIST";
string RES_KEY = "MP_RESERVATION";
integer gRunPos;
integer gRandom;
float gVolume = 1.0;
float gRadius = 20.0;
integer gHover = TRUE;
integer gChannel;
integer gListener;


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
    while (utf8Bytes(text) > limit)
    {
        if (llStringLength(text) <= 1) return "";
        text = llGetSubString(text, 0, -2);
    }
    return text;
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

// One integer per clip: high bits = sequence, low bits = inventory index.
string clipName(integer pos)
{
    return llGetInventoryName(INVENTORY_SOUND, llList2Integer(gPlaylist, pos) & 65535);
}

list songFiles(string title)
{
    list result = [];
    integer i;
    integer n = llGetInventoryNumber(INVENTORY_SOUND);
    for (i = 0; i < n; ++i)
    {
        string item = llGetInventoryName(INVENTORY_SOUND, i);
        if (partNumber(item) >= 0 && songTitle(item) == title) result += [(partNumber(item) << 16) | i];
    }
    return llListSort(result, 1, TRUE);
}

scanSounds()
{
    list candidates = [];
    integer count = llGetInventoryNumber(INVENTORY_SOUND);
    integer i;
    integer overflow = (count > 65535);
    integer soundCount = 0;
    for (i = 0; i < count; ++i)
    {
        string item = llGetInventoryName(INVENTORY_SOUND, i);
        if (partNumber(item) >= 0)
        {
            string title = songTitle(item);
            if (soundCount < MAX_SOUNDS)
            {
                ++soundCount;
                if (llListFindList(candidates, [title]) < 0) candidates += [title];
            }
            else overflow = TRUE;
        }
    }
    // Never play a partial catalog when the memory safety limit is exceeded.
    if (overflow || llGetListLength(candidates) > MAX_TRACKS)
    {
        gTitles = [];
        notify("音声が上限を超えています。1台につき120分割・20曲以内にしてください。");
        return;
    }
    candidates = llListSort(candidates, 1, TRUE);
    count = llGetListLength(candidates);
    for (i = 0; i < count; ++i)
    {
        string title = llList2String(candidates, i);
        list files = songFiles(title);
        integer j;
        integer size = llGetListLength(files);
        integer first = llList2Integer(files, 0) >> 16;
        integer valid = (first == 0 || first == 1);
        for (j = 0; j < size; ++j)
        {
            if ((llList2Integer(files, j) >> 16) != j + first) valid = FALSE;
        }
        if (valid) gTitles += [title];
        else notify("連番の欠番・重複のため除外: " + title + "（000または001開始の連番にしてください）");
    }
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
    if (llLinksetDataRead(RES_KEY) == value) return;
    if (llLinksetDataWrite(RES_KEY, value) != 0)
        llOwnerSay("Reservation save failed / 予約保存失敗");
}

saveSettings()
{
    string value = llList2Json(JSON_ARRAY, [gRandom, gRepeat, gVolume, gRadius, gCacheWait, gHover, gTestMode]);
    if (llLinksetDataRead("SLMP.settings") == value) return;
    if (llLinksetDataWrite("SLMP.settings", value) != 0)
        llOwnerSay("Settings save failed / 設定保存失敗");
}

loadSettings()
{
    string value = llLinksetDataRead("SLMP.settings");
    if (llJsonValueType(value, []) == JSON_ARRAY)
    {
        list v = llJson2List(value);
        if (llGetListLength(v) == 7)
        {
            gRandom = llList2Integer(v, 0) != 0;
            gRepeat = llList2Integer(v, 1) != 0; // migrate both legacy repeat modes to ON
            gVolume = llList2Float(v, 2);
            gRadius = llList2Float(v, 3);
            gCacheWait = llList2Float(v, 4);
            gHover = llList2Integer(v, 5) != 0;
            gTestMode = llList2Integer(v, 6) != 0;
        }
    }
    value = llLinksetDataRead(RES_KEY);
    if (value == "") value = llLinksetDataRead("SLMP.reserved");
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
    if (gRepeat) return "ON";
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

prepareSongState(integer index, integer firstClip)
{
    clearPlaybackState(FALSE);
    integer count = llGetListLength(gTitles);
    if (count == 0) { updateHover(); return; }
    if (index < 0) index = count - 1;
    if (index >= count) index = 0;
    gSelected = index;
    gPlaylist = [];
    gPlaylist = songFiles(llList2String(gTitles, gSelected));
    if (!llGetListLength(gPlaylist)) { clearPlaybackState(TRUE); updateHover(); return; }
    if (firstClip < 0 || firstClip >= llGetListLength(gPlaylist)) firstClip = 0;
    gClip = firstClip;
    gLastSent = firstClip - 1;
    gWarmIndex = gClip;
    gPreloadedThrough = gClip - 1;
    gWarmEnd = gClip + PRELOAD_AHEAD + 1;
    if (gWarmEnd > llGetListLength(gPlaylist)) gWarmEnd = llGetListLength(gPlaylist);
    gWarmUntil = 0.0;
    gPhase = 1;
    updateHover();
}

prepareSong(integer index, integer firstClip)
{
    stopAudio(FALSE);
    prepareSongState(index, firstClip);
}

// Only one call for each reservation. The timer never replays a queued clip at its boundary.
reserveNext(integer next, float now)
{
    if (gQueuedClip != -1 || next != gLastSent + 1) return;
    if (next != gClip + 1 || next >= llGetListLength(gPlaylist)) return;
    llPlaySound(clipName(next), gVolume);
    gLastSent = next;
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

// The queue is editable. MP_SETLIST is the immutable track selection for a run.
integer storeSet(string doc)
{
    if (doc != JSON_INVALID && llJsonValueType(doc, ["tracks"]) == JSON_ARRAY)
    {
        if (llLinksetDataRead(SET_KEY) == doc) return TRUE;
        if (llLinksetDataWrite(SET_KEY, doc) == 0) return TRUE;
    }
    llOwnerSay("セットリスト保存失敗 / Setlist write failed");
    return FALSE;
}

string repeatValue(integer enabled)
{
    if (enabled) return JSON_TRUE;
    return JSON_FALSE;
}

toggleRepeat()
{
    if (gRunCount > 0)
    {
        string doc = llLinksetDataRead(SET_KEY);
        if (!storeSet(llJsonSetValue(doc, ["repeat"], repeatValue(!gRepeat)))) return;
    }
    gRepeat = !gRepeat;
}

integer trackAt(integer pos)
{
    string title = llJsonGetValue(llLinksetDataRead(SET_KEY), ["tracks", pos]);
    return llListFindList(gTitles, [title]);
}

startRun(key avatar, list tracks, integer mode)
{
    integer n = llGetListLength(tracks);
    if (!n)
    {
        llRegionSayTo(avatar, 0, tr(isJapanese(avatar), "曲が選択されていません。", "No tracks selected."));
        return;
    }
    string source = llList2String(["single","reservation","all"], mode);
    string ordering = "sequence";
    if (gRandom)
    {
        ordering = "random";
        tracks = llListRandomize(tracks, 1);
    }
    list names;
    integer i;
    for (i = 0; i < n; ++i)
        names += [llList2String(gTitles, llList2Integer(tracks, i))];
    string doc = llList2Json(JSON_OBJECT, ["source",source,"order",ordering,
        "repeat",repeatValue(gRepeat),"tracks",llList2Json(JSON_ARRAY,names)]);
    for (i = 0; i < n; ++i)
    {
        if (llJsonGetValue(doc, ["tracks", i]) != llList2String(names, i))
        {
            llOwnerSay("曲名を保存できません / Invalid track title");
            return;
        }
    }
    if (!storeSet(doc)) return;
    gRunMode = mode;
    gRunCount = n;
    gRunRandom = gRandom;
    gRunPos = 0;
    gOperator = avatar;
    prepareSong(trackAt(0), 0);
}

integer nextTrack()
{
    integer pos = gRunPos + 1;
    if (pos >= gRunCount)
    {
        if (!gRepeat || !gRunCount) return -1;
        pos = 0;
        if (gRunRandom && gRunCount > 1)
        {
            string doc = llLinksetDataRead(SET_KEY);
            list names = llJson2List(llJsonGetValue(doc, ["tracks"]));
            if (llGetListLength(names) != gRunCount) return -1;
            names = llListRandomize(names, 1);
            if (llList2String(names, 0) == llList2String(gTitles, gSelected))
                names = llList2List(names, 1, -1) + [llList2String(names, 0)];
            if (!storeSet(llJsonSetValue(doc, ["tracks"], llList2Json(JSON_ARRAY,names)))) return -1;
        }
    }
    integer idx = trackAt(pos);
    if (idx < 0) llOwnerSay("セットリストの曲が見つかりません / Track missing");
    else gRunPos = pos;
    return idx;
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
    if (label == "Toggle Notice") return "通知切替";
    return label;
}

showMenu(key avatar, integer menu, integer page)
{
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
        if (menu == 5) text = tr(jp, "予約編集　番号で追加・解除 ", "Queue: toggle by number ") + (string)(page+1) + "/" + (string)pages;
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
        if (menu == 5) { buttons += ["予約全曲", "予約解除", "予約再生"]; }
    }
    else if (menu == 4)
    {
        string target = tr(jp, "単曲", "Single");
        if (gRunMode == 1) target = tr(jp, "予約曲", "Reserved tracks");
        else if (gRunMode == 2) target = tr(jp, "全曲", "All tracks");
        if (gRunCount && (gPhase || gPaused)) target += " " + (string)(gRunPos + 1) + "/" + (string)gRunCount;
        if (!gRunCount) target = tr(jp, "未再生（選択待ち）", "Idle (select playback)");
        text = tr(jp, "楽曲・再生方式", "Tracks / playback") + tr(jp, "\n再生対象: ", "\nTarget: ") + target + tr(jp, "\n予約曲数: ", "\nReserved: ") + (string)llGetListLength(gReserved)
            + tr(jp, "\n新規再生の順序: ", "\nNew set order: ") + tr(gRandom, tr(jp, "ランダム", "Random"), tr(jp, "順次", "Sequence"))
            + tr(jp, "\nリピート: ", "\nRepeat: ") + repeatText(jp);
        if (gRunCount && gRandom != gRunRandom) text += tr(jp,"\nセット順序: ","\nSet order: ") + tr(gRunRandom,tr(jp,"ランダム","Random"),tr(jp,"順次","Sequence"));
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
            "音量−", "音量＋", "再生方式", "設定", "予約編集", "閉じる"];
    }
    if (menu != 1 && menu != 5)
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
        llSetSoundQueueing(FALSE);
        llStopSound();
        llSetSoundRadius(gRadius);
        llSetTouchText(tr(isJapanese(llGetOwner()), "音楽プレーヤー", "Music Player"));
        llSetClickAction(CLICK_ACTION_TOUCH);
        float saved = (float)llLinksetDataRead(SECONDS_KEY);
        if (saved >= 2.0 && saved <= 30.0) gSeconds = saved;
        scanSounds();
        loadSettings();
        if (llLinksetDataRead(RES_KEY) == "" && llLinksetDataRead("SLMP.reserved") != "")
            llLinksetDataWrite(RES_KEY, llLinksetDataRead("SLMP.reserved"));
        llSetSoundRadius(gRadius);
        sampleMemory();
        gChannel = -1000000 - (integer)llFrand(1900000000.0);
        gListener = llListen(gChannel, "", NULL_KEY, "");
        llSetTimerEvent(0.10);
        updateHover();
        notify("プレーヤー準備: " + (string)llGetListLength(gTitles)
            + "曲。全員がタッチ操作できます。最大3区間先読み・ネイティブ再生キュー: " + VERSION);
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
    }


    touch_start(integer total_number)
    {
        integer i;
        for (i = 0; i < total_number; ++i) showMenu(llDetectedKey(i), 0, 0);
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
        if (!operatorNearby(id)) return;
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
        if (menu == 4 || menu == 5)
        {
            if (message == "曲選択") { showMenu(id, 1, 0); return; }
            if (message == "予約編集") { showMenu(id, 5, 0); return; }
            if (message == "順次") gRandom = FALSE;
            else if (message == "ランダム") gRandom = TRUE;
            else if (message == "リピート") toggleRepeat();
            else if (message == "予約解除") gReserved = [];
            else if (message == "予約全曲" || message == "全曲再生")
            {
                list allTracks = [];
                integer k;
                for (k = 0; k < llGetListLength(gTitles); ++k) allTracks += [k];
                if (message == "予約全曲") gReserved = allTracks;
                else startRun(id, allTracks, 2);
            }
            else if (message == "予約再生") startRun(id, gReserved, 1);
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
            if (message == "予約解除" || message == "予約全曲" || (menu == 5 && llListFindList(["1", "2", "3", "4"], [message]) >= 0)) saveReservations();
            if (message == "順次" || message == "ランダム" || message == "リピート") saveSettings();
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
                    startRun(id, [song], 0);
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
            if (gPhase == 0 && llGetListLength(gTitles))
            {
                if (!gRunCount) startRun(id, [gSelected], 0);
                else
                {
                    integer pos = 0;
                    if (gPaused) pos = gRunPos;
                    integer idx = trackAt(pos);
                    if (idx >= 0)
                    {
                        gOperator = id;
                        gRunPos = pos;
                        prepareSong(idx, gClip);
                    }
                }
            }
        }
        else if (message == "一時停止")
        {
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; }
        }
        else if (message == "前の曲" || message == "次の曲")
        {
            integer step = 1;
            if (message == "前の曲") step = -1;
            integer n = llGetListLength(gTitles);
            if (gRunCount > 1)
            {
                integer dest = (gRunPos + step + gRunCount) % gRunCount;
                integer songIndex = trackAt(dest);
                if (songIndex >= 0)
                {
                    gRunPos = dest;
                    gOperator = id;
                    prepareSong(songIndex, 0);
                }
            }
            else if (n) startRun(id, [(gSelected + step + n) % n], 0);
        }
        else if (message == "音量−") gVolume -= 0.1;
        else if (message == "音量＋") gVolume += 0.1;
        else if (message == "リピート") toggleRepeat();
        if (gVolume < 0.0) gVolume = 0.0;
        if (gVolume > 1.0) gVolume = 1.0;
        if (message == "音量−" || message == "音量＋" || message == "リピート") saveSettings();
        if (gPhase == 3 && (message == "音量−" || message == "音量＋")) llAdjustSoundVolume(gVolume);
        updateHover();
        showMenu(id, 0, 0);
    }

    timer()
    {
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
                llPreloadSound(clipName(gWarmIndex));
                ++gWarmIndex;
                gPreloadedThrough = gWarmIndex - 1;
                if (gWarmIndex == gWarmEnd) gWarmUntil = llGetTime() + gCacheWait;
                updateHover();
                return;
            }
            if (now < gWarmUntil) return;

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
            gLastSent = gClip;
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
            if (gQueuedClip != next) return;
            if (now >= boundary + gSeconds) boundary = now;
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
            notify("DONE_EST " + clipName(gClip));
            gPlaylist = [];
            integer nextSong = nextTrack();
            if (nextSong >= 0 && operatorNearby(gOperator))
            {
                notify("SETLIST " + (string)(gRunPos + 1) + "/" + (string)gRunCount);
                prepareSongState(nextSong, 0);
            }
            else clearPlaybackState(TRUE);
            updateHover();
            return;
        }
        // Reserve first: llPreloadSound can block the script for about one second.
        if (gClip + 1 < count && gQueuedClip == -1
            && now >= gClipStart + QUEUE_MIN_PLAY
            && (gSeconds < 3.0 || (gClipEnd - now <= QUEUE_LEAD && now >= gClipStart + gSeconds * 0.5)))
        {
            reserveNext(gClip + 1, now);
            return;
        }
        // Rolling preload stays outside the critical reservation window where possible.
        if (gPreloadedThrough < count - 1 && gPreloadedThrough < gClip + PRELOAD_AHEAD
            && gClipEnd - now > 1.2
            && (gQueuedClip != -1 || gClipEnd - now > QUEUE_LEAD + 1.25 || now + 1.25 < gClipStart + gSeconds * 0.5))
        {
            preloadFuture(count);
        }
    }
}
