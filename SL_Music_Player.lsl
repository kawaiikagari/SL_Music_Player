// SL_Music_Player | Version: v0.6.0-beta.1
// Queued playback engine; retains the original 20-WAV and new 52-WAV timings.
// Second Life / Mono LSL. Put this script and sounds in the SAME prim.
// Sound names: title_000, title_001 ... (001 start also accepted for existing collections; optional .wav suffix).
// Optional notecard: SL_MUSIC_TIMING ; title|normal seconds|last seconds
// All visitors may operate the shared player. Close closes only the menu.
// Preload at most three clips including the current clip.
// One-slot native sound queue; the Viewer starts the reserved sound when the current sound ends.
// Timer tracks ESTIMATED boundaries, preloads at most the next two clips and reserves only one.
// Includes precise timing for BOTH the original 20-WAV and the new 52-WAV sets. Do not mix the two sets within one song.

string TIMING_CARD = "SL_MUSIC_TIMING";
float DEFAULT_SECONDS = 29.5;
float QUEUE_LEAD = 4.0; // reserve the next clip before the estimated end
float QUEUE_MIN_PLAY = 1.0; // let the current request start before queueing
float QUEUE_FLAG_WAIT = 0.75; // queuing is a prim property and is not instantaneous
float FINISH_GRACE = 1.0; // status only: never forcibly stop the naturally ending final clip
float PRELOAD_SLEEP_MARGIN = 2.0;
string VERSION = "v0.6.0-beta.1";
integer gTestMode = FALSE;
float OPERATOR_LIMIT = 20.0;
key gOperator = NULL_KEY;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 20;

list gSounds;
list gTitles;
list gTimingTitles;
list gNormalSeconds;
list gLastSeconds;
list gVerifiedTimingTitles; // protected measured timings for the two supplied sets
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
integer gRepeat = 0; // 0 off, 1 same song, 2 all songs
float gVolume = 1.0;
float gRadius = 20.0;
integer gHover = TRUE;
integer gChannel;
integer gListener;
integer gLoading = FALSE;
integer gLine;
key gQuery = NULL_KEY;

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

list songFiles(string title)
{
    list result = [];
    integer i;
    integer n = llGetListLength(gSounds);
    for (i = 0; i < n; ++i)
    {
        string item = llList2String(gSounds, i);
        if (songTitle(item) == title) result += [item];
    }
    return llListSort(result, 1, TRUE);
}

scanSounds()
{
    list candidates = [];
    integer count = llGetInventoryNumber(INVENTORY_SOUND);
    integer i;
    integer overflow = FALSE;
    for (i = 0; i < count; ++i)
    {
        string item = llGetInventoryName(INVENTORY_SOUND, i);
        if (partNumber(item) >= 0)
        {
            string title = songTitle(item);
            if (llGetListLength(gSounds) < MAX_SOUNDS)
            {
                gSounds += [item];
                if (llListFindList(candidates, [title]) < 0) candidates += [title];
            }
            else overflow = TRUE;
        }
    }
    // Never play a partial catalog when the memory safety limit is exceeded.
    if (overflow || llGetListLength(candidates) > MAX_TRACKS)
    {
        gSounds = [];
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
        integer first = partNumber(llList2String(files, 0));
        integer valid = (first == 0 || first == 1);
        for (j = 0; j < size; ++j)
        {
            if (partNumber(llList2String(files, j)) != j + first) valid = FALSE;
        }
        if (valid) gTitles += [title];
        else notify("連番の欠番・重複のため除外: " + title + "（000または001開始の連番にしてください）");
    }
}

// Measured durations from the original WAV files, selected by the exact clip count.
initKnownTimings()
{
    gTimingTitles = ["Beneath_the_Gas_Lamps_Ginza_in_Taisho_Tokyo"];
    gNormalSeconds = [29.5];
    gLastSeconds = [26.917641723];
    gVerifiedTimingTitles = [];
    // Stride 5: title, old count, old final duration, new count, new final duration
    list known = [
        "fuyu_no_seiza", 5, 29.272721088, 15, 7.272721088,
        "hamachidori", 5, 10.142857143, 13, 8.142857143,
        "haru_no_umi_full", 1, 22.000000000, 3, 2.000000000,
        "moon", 2, 14.264693878, 5, 3.764693878,
        "sakura", 2, 9.110975057, 4, 8.610975057,
        "skifactory", 3, 3.608684807, 7, 2.608684807,
        "wind", 2, 14.500000000, 5, 4.000000000
    ];
    integer i;
    for (i = 0; i < llGetListLength(known); i += 5)
    {
        string title = llList2String(known, i);
        if (llListFindList(gTitles, [title]) >= 0)
        {
            integer n = llGetListLength(songFiles(title));
            float seconds = 0.0;
            float last = 0.0;
            if (n == llList2Integer(known, i + 1))
            {
                seconds = 29.5;
                last = llList2Float(known, i + 2);
            }
            else if (n == llList2Integer(known, i + 3))
            {
                seconds = 10.0;
                last = llList2Float(known, i + 4);
            }
            if (seconds > 0.0)
            {
                gTimingTitles += [title];
                gNormalSeconds += [seconds];
                gLastSeconds += [last];
                gVerifiedTimingTitles += [title];
            }
        }
    }
}

float clipSeconds(integer clip)
{
    string title = llList2String(gTitles, gSelected);
    integer idx = llListFindList(gTimingTitles, [title]);
    if (idx < 0) return DEFAULT_SECONDS;
    if (clip == llGetListLength(gPlaylist) - 1) return llList2Float(gLastSeconds, idx);
    return llList2Float(gNormalSeconds, idx);
}

string repeatText(integer jp)
{
    if (gRepeat == 1) return tr(jp, "1曲", "One");
    if (gRepeat == 2) return tr(jp, "全曲", "All");
    return "OFF";
}

string stateText(integer jp)
{
    if (gLoading) return tr(jp, "設定読込中", "Loading settings");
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
    integer count = llGetListLength(gTitles);
    if (count == 0 || gLoading) { updateHover(); return; }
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
        if (llGetListLength(gSessions) >= 32) gSessions = llDeleteSubList(gSessions, 0, 3);
        gSessions += record;
    }
}

string buttonEnglish(string label)
{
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
    if (menu == 1)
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
            text += "\n" + number + ": " + shortText(llList2String(gTitles, page * 4 + i), 66);
            buttons += [number];
        }
        buttons += ["前ページ", "次ページ", "戻る", "停止", "閉じる"];
    }
    else if (menu == 2)
    {
        text += tr(jp, "\n距離 ", "\nRadius ") + (string)llRound(gRadius) + "m"
            + tr(jp, " / 先読み後の待機 ", " / Preload wait ") + (string)llRound(gCacheWait) + tr(jp, "秒", " sec")
            + tr(jp, "\n再読込は再生を止め、音声と設定を読み直します。", "\nReload stops playback and reloads settings.");
        buttons = ["距離−", "距離＋", "表示切替", "待機−", "待機＋", "再読込", "通知切替", "戻る", "停止", "閉じる"];
    }
    else
    {
        menu = 0;
        if (!gHover)
            text += tr(jp, "\n音量 ", "\nVolume ") + (string)llRound(gVolume * 100.0)
                + tr(jp, "% / リピート ", "% / Repeat ") + repeatText(jp);
        text += tr(jp, "\n閉じる：メニューのみ閉じます。", "\nClose dismisses menu only.");
        buttons = ["再生", "一時停止", "停止", "前の曲", "次の曲", "曲一覧",
            "音量−", "音量＋", "リピート", "設定", "先読み", "閉じる"];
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

loadTimingLine(string text)
{
    text = llStringTrim(text, STRING_TRIM);
    if (text == "" || llGetSubString(text, 0, 0) == "#") return;
    list fields = llParseStringKeepNulls(text, ["|"], []);
    if (llGetListLength(fields) != 3) { notify("設定形式エラー: " + text); return; }
    string title = llStringTrim(llList2String(fields, 0), STRING_TRIM);
    float normal = (float)llList2String(fields, 1);
    float last = (float)llList2String(fields, 2);
    if (normal < 5.0 || normal > 30.0 || last < 0.05 || last > 30.0)
    {
        notify("通常区間は5〜30秒、最終区間は0.05〜30秒にしてください: " + title);
        return;
    }
    if (llListFindList(gTitles, [title]) < 0) return;
    // Prevent an older timing card from overriding verified durations of the supplied sets.
    if (llListFindList(gVerifiedTimingTitles, [title]) >= 0) return;
    integer idx = llListFindList(gTimingTitles, [title]);
    if (idx < 0)
    {
        gTimingTitles += [title];
        gNormalSeconds += [normal];
        gLastSeconds += [last];
    }
    else
    {
        gNormalSeconds = llListReplaceList(gNormalSeconds, [normal], idx, idx);
        gLastSeconds = llListReplaceList(gLastSeconds, [last], idx, idx);
    }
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
        scanSounds();
        initKnownTimings();
        gChannel = -1000000 - (integer)llFrand(1900000000.0);
        gListener = llListen(gChannel, "", NULL_KEY, "");
        llSetTimerEvent(0.25);
        if (llGetInventoryType(TIMING_CARD) == INVENTORY_NOTECARD)
        {
            gLoading = TRUE;
            gLine = 0;
            gQuery = llGetNotecardLine(TIMING_CARD, gLine);
        }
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

    dataserver(key query, string data)
    {
        if (query != gQuery) return;
        if (data == EOF || gLine >= 99)
        {
            gLoading = FALSE;
            gQuery = NULL_KEY;
            updateHover();
            return;
        }
        loadTimingLine(data);
        ++gLine;
        gQuery = llGetNotecardLine(TIMING_CARD, gLine);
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
        if (message == "戻る") { showMenu(id, 0, 0); return; }
        if (menu == 1)
        {
            if (message == "前ページ") --page;
            else if (message == "次ページ") ++page;
            else if (llListFindList(["1", "2", "3", "4"], [message]) >= 0)
            {
                integer song = page * 4 + (integer)message - 1;
                if (song < llGetListLength(gTitles) && !gLoading)
                {
                    gOperator = id;
                    prepareSong(song, 0, TRUE);
                }
                showMenu(id, 0, 0);
                return;
            }
            showMenu(id, 1, page);
            return;
        }
        if (menu == 2)
        {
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
            updateHover();
            showMenu(id, 2, 0);
            return;
        }
        if (message == "曲一覧") { showMenu(id, 1, 0); return; }
        if (message == "設定") { showMenu(id, 2, 0); return; }
        if (message == "再生")
        {
            if (gPhase == 0) { gOperator = id; prepareSong(gSelected, gClip, TRUE); }
            else if (gPhase == 1) { gOperator = id; gAutostart = TRUE; }
        }
        else if (message == "一時停止")
        {
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; }
        }
        else if (message == "前の曲") { gOperator = id; prepareSong(gSelected - 1, 0, TRUE); }
        else if (message == "次の曲") { gOperator = id; prepareSong(gSelected + 1, 0, TRUE); }
        else if (message == "音量−") gVolume -= 0.1;
        else if (message == "音量＋") gVolume += 0.1;
        else if (message == "リピート") gRepeat = (gRepeat + 1) % 3;
        else if (message == "先読み")
        {
            if (gPhase == 0) { gOperator = id; prepareSong(gSelected, 0, FALSE); }
        }
        if (gVolume < 0.0) gVolume = 0.0;
        if (gVolume > 1.0) gVolume = 1.0;
        if (gPhase == 3) llAdjustSoundVolume(gVolume);
        updateHover();
        showMenu(id, 0, 0);
    }

    timer()
    {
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
            if (now < gWarmUntil) return;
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
            gClipEnd = gClipStart + clipSeconds(gClip);
            if (gTestMode) notify("START " + llList2String(gPlaylist, gClip) + " clock=" + (string)gClipStart + " duration=" + (string)clipSeconds(gClip));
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
            gClipEnd = boundary + clipSeconds(gClip);
            gQueuedClip = -1;
            if (gTestMode)
                notify("BOUNDARY_EST " + llList2String(gPlaylist, gClip)
                    + " elapsed=" + (string)now
                    + " scheduled=" + (string)boundary
                    + " duration=" + (string)clipSeconds(gClip));
            updateHover();
            return;
        }
        if (gClip == count - 1 && now >= gClipEnd + FINISH_GRACE)
        {
            integer nextSong = gSelected;
            if (gRepeat == 2) ++nextSong;
            key previousOperator = gOperator;
            // Let the final sound expire naturally; no llStopSound at a guessed finish.
            notify("DONE_EST " + llList2String(gPlaylist, gClip));
            clearPlaybackState(TRUE);
            if (gRepeat != 0 && operatorNearby(previousOperator))
            {
                gOperator = previousOperator;
                // Preload the next song without cutting any residual last clip.
                prepareSongState(nextSong, 0, TRUE);
            }
            updateHover();
            return;
        }
        // Ensure the immediate successor has at least been requested from the viewer.
        if (gClip + 1 < count && gPreloadedThrough < gClip + 1
            && gClipEnd - now > 1.0)
        {
            preloadFuture(count);
            return;
        }
        // The queue is one deep. Reserve only the next clip, once, in advance.
        if (gClip + 1 < count && gQueuedClip == -1
            && now >= gClipStart + QUEUE_MIN_PLAY
            && gClipEnd - now <= QUEUE_LEAD)
        {
            reserveNext(gClip + 1, now);
            return;
        }
        // Rolling preload stays outside the critical reservation window where possible.
        if (gPreloadedThrough < count - 1 && gPreloadedThrough < gClip + PRELOAD_AHEAD
            && gClipEnd - now > PRELOAD_SLEEP_MARGIN
            && (gQueuedClip != -1 || gClipEnd - now > QUEUE_LEAD + 1.25))
        {
            preloadFuture(count);
        }
    }
}
