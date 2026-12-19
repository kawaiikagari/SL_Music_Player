// SL_Music_Player | Version: v0.1.0
// Original source: SL_Music_Player_QueueFix.txt | Imported into Git history
// Second Life / Mono LSL. Put this script and sounds in the SAME prim.
// Sound names: title_001, title_002 ... (optional .wav suffix).
// Optional notecard: SL_MUSIC_TIMING ; title|normal seconds|last seconds
// All visitors may operate the shared player. Close closes only the menu.
// Preload at most three clips including the current clip.
// Keep a one-sound queue and preload only the next two clips.

string TIMING_CARD = "SL_MUSIC_TIMING";
float DEFAULT_SECONDS = 29.5;
float QUEUE_GUARD = 1.0;
float PRELOAD_SLEEP_MARGIN = 3.5;
integer DEBUG_BOUNDARIES = TRUE;
integer PRELOAD_AHEAD = 2;
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 20;

list gSounds;
list gTitles;
list gTimingTitles;
list gNormalSeconds;
list gLastSeconds;
list gPlaylist;
list gSessions; // stride 4: avatar key, menu (0/1/2), page, expiry time

integer gSelected = 0;
integer gClip = 0;
integer gPhase = 0; // 0 stopped, 1 preloading, 2 queue flag settling, 3 playing
integer gPaused = FALSE;
integer gAutostart = TRUE;
integer gWarmIndex = 0;
integer gWarmEnd = 0;
float gWarmUntil = 0.0;
float gCacheWait = 3.0;
float gBeginAt = 0.0;
float gClipStart = 0.0;
float gClipEnd = 0.0;
integer gLastQueued = -1;
integer gRollingPreload = -1;
integer gRollingEnd = -1;
integer gRepeat = 0; // 0 off, 1 same song, 2 all songs
float gVolume = 0.8;
float gRadius = 20.0;
integer gHover = TRUE;
integer gChannel;
integer gListener;
integer gLoading = FALSE;
integer gLine;
key gQuery = NULL_KEY;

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
    if (n < 5 || llGetSubString(stem, -4, -4) != "_") return 0;
    string digits = llGetSubString(stem, -3, -1);
    integer i;
    for (i = 0; i < 3; ++i)
    {
        if (llSubStringIndex("0123456789", llGetSubString(digits, i, i)) < 0)
            return 0;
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
        if (partNumber(item) > 0)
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
        llOwnerSay("音声が上限を超えています。1台につき120分割・20曲以内にしてください。");
        return;
    }
    candidates = llListSort(candidates, 1, TRUE);
    count = llGetListLength(candidates);
    for (i = 0; i < count; ++i)
    {
        string title = llList2String(candidates, i);
        list files = songFiles(title);
        integer j;
        integer valid = TRUE;
        integer size = llGetListLength(files);
        for (j = 0; j < size; ++j)
        {
            if (partNumber(llList2String(files, j)) != j + 1) valid = FALSE;
        }
        if (valid) gTitles += [title];
        else llOwnerSay("連番の欠番・重複のため除外: " + title + "（001開始の連番にしてください）");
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

string repeatText()
{
    if (gRepeat == 1) return "1曲";
    if (gRepeat == 2) return "全曲";
    return "OFF";
}

string stateText()
{
    if (gLoading) return "設定読込中";
    if (gPhase == 1) return "先読み中 " + (string)(gWarmIndex - gClip) + "/" + (string)(gWarmEnd - gClip);
    if (gPhase == 2) return "再生準備中";
    if (gPhase == 3) return "再生中 " + (string)(gClip + 1) + "/" + (string)llGetListLength(gPlaylist);
    if (gPaused) return "一時停止（再開は現在区間の先頭）";
    return "停止中";
}

updateHover()
{
    if (!gHover) { llSetText("", ZERO_VECTOR, 0.0); return; }
    string title = "音声なし";
    if (llGetListLength(gTitles) > 0) title = llList2String(gTitles, gSelected);
    llSetText(shortText(title, 90) + "\n" + stateText()
        + "\n音量 " + (string)llRound(gVolume * 100.0) + "% / リピート "
        + repeatText() + "\nタッチで操作（誰でも利用可）", <0.9, 0.85, 0.65>, 1.0);
}

stopAudio(integer rewind)
{
    // Clear the prim's queue flag BEFORE stopping the attached sound.
    llSetSoundQueueing(FALSE);
    llStopSound();
    gPhase = 0;
    gPaused = FALSE;
    gLastQueued = -1;
    gRollingPreload = -1;
    gRollingEnd = -1;
    if (rewind) gClip = 0;
}

prepareSong(integer index, integer firstClip, integer autoplay)
{
    stopAudio(FALSE);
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
    gWarmEnd = gClip + PRELOAD_AHEAD + 1;
    if (gWarmEnd > llGetListLength(gPlaylist)) gWarmEnd = llGetListLength(gPlaylist);
    gWarmUntil = 0.0;
    gPhase = 1;
    updateHover();
}

refreshPreloadWindow()
{
    integer count = llGetListLength(gPlaylist);
    gRollingPreload = gClip + PRELOAD_AHEAD;
    gRollingEnd = gClip + PRELOAD_AHEAD;
    if (gRollingEnd >= count) gRollingEnd = count - 1;
    if (gRollingPreload > gRollingEnd) gRollingPreload = -1;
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

showMenu(key avatar, integer menu, integer page)
{
    integer count = llGetListLength(gTitles);
    string title = "音声なし";
    if (count > 0) title = llList2String(gTitles, gSelected);
    string text = "♪ " + shortText(title, 84) + "\n" + stateText();
    list buttons;
    if (menu == 1)
    {
        integer pages = (count + 3) / 4;
        if (pages < 1) pages = 1;
        if (page < 0) page = pages - 1;
        if (page >= pages) page = 0;
        text = "曲一覧 " + (string)(page + 1) + "/" + (string)pages + "（番号で再生）\n";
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
        text += "\n距離 " + (string)llRound(gRadius) + "m"
            + " / 先読み後の待機 " + (string)llRound(gCacheWait) + "秒"
            + "\n再読込は再生を止め、音声と設定を読み直します。";
        buttons = ["距離−", "距離＋", "表示切替", "待機−", "待機＋", "再読込", "戻る", "停止", "閉じる"];
    }
    else
    {
        menu = 0;
        text += "\n音量 " + (string)llRound(gVolume * 100.0) + "% / リピート " + repeatText()
            + "\n現在区間を含め最大3区間を読み込みます。\n閉じる：メニューのみ閉じます。";
        buttons = ["再生", "一時停止", "停止", "前の曲", "次の曲", "曲一覧",
            "音量−", "音量＋", "リピート", "設定", "先読み", "閉じる"];
    }
    setSession(avatar, menu, page);
    llDialog(avatar, shortText(text, 480), buttons, gChannel);
}

loadTimingLine(string text)
{
    text = llStringTrim(text, STRING_TRIM);
    if (text == "" || llGetSubString(text, 0, 0) == "#") return;
    list fields = llParseStringKeepNulls(text, ["|"], []);
    if (llGetListLength(fields) != 3) { llOwnerSay("設定形式エラー: " + text); return; }
    string title = llStringTrim(llList2String(fields, 0), STRING_TRIM);
    float normal = (float)llList2String(fields, 1);
    float last = (float)llList2String(fields, 2);
    if (normal < 5.0 || normal > 30.0 || last < 0.05 || last > 30.0)
    {
        llOwnerSay("通常区間は5〜30秒、最終区間は0.05〜30秒にしてください: " + title);
        return;
    }
    if (llListFindList(gTitles, [title]) < 0) return;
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
        llSetTouchText("音楽プレーヤー");
        llSetClickAction(CLICK_ACTION_TOUCH);
        scanSounds();
        // Exact fallback for this delivered song, even without the notecard.
        gTimingTitles = ["Beneath_the_Gas_Lamps_Ginza_in_Taisho_Tokyo"];
        gNormalSeconds = [29.5];
        gLastSeconds = [26.917641723];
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
        llOwnerSay("プレーヤー準備: " + (string)llGetListLength(gTitles)
            + "曲。全員がタッチ操作できます。最大3区間読み込み＋再生キュー有効。");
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
                if (song < llGetListLength(gTitles) && !gLoading) prepareSong(song, 0, TRUE);
                showMenu(id, 0, 0);
                return;
            }
            showMenu(id, 1, page);
            return;
        }
        if (menu == 2)
        {
            if (message == "距離−") gRadius -= 5.0;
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
            if (gPhase == 0) prepareSong(gSelected, gClip, TRUE);
            else if (gPhase == 1) gAutostart = TRUE;
        }
        else if (message == "一時停止")
        {
            if (gPhase > 0) { stopAudio(FALSE); gPaused = TRUE; }
        }
        else if (message == "前の曲") prepareSong(gSelected - 1, 0, TRUE);
        else if (message == "次の曲") prepareSong(gSelected + 1, 0, TRUE);
        else if (message == "音量−") gVolume -= 0.1;
        else if (message == "音量＋") gVolume += 0.1;
        else if (message == "リピート") gRepeat = (gRepeat + 1) % 3;
        else if (message == "先読み")
        {
            if (gPhase == 0) prepareSong(gSelected, 0, FALSE);
        }
        if (gVolume < 0.0) gVolume = 0.0;
        if (gVolume > 1.0) gVolume = 1.0;
        if (gPhase == 3) llAdjustSoundVolume(gVolume);
        updateHover();
        showMenu(id, 0, 0);
    }

    timer()
    {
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
                if (gWarmIndex == gWarmEnd) gWarmUntil = llGetTime() + gCacheWait;
                updateHover();
                return;
            }
            if (now < gWarmUntil) return;
            if (!gAutostart) { gPhase = 0; updateHover(); return; }
            llSetSoundQueueing(TRUE);
            gBeginAt = now + 0.25;
            gPhase = 2;
            return;
        }
        if (gPhase == 2 && now >= gBeginAt)
        {
            gPhase = 3;
            llPlaySound(llList2String(gPlaylist, gClip), gVolume);
            gClipStart = llGetTime();
            gClipEnd = gClipStart + clipSeconds(gClip);
            if (DEBUG_BOUNDARIES) llOwnerSay("START " + llList2String(gPlaylist, gClip) + " clock=" + (string)gClipStart + " duration=" + (string)clipSeconds(gClip));
            gLastQueued = gClip;
            // Queue the second clip through the same delayed path as all others.
            // Separate the first play and queue updates in time.
            gRollingPreload = -1;
            gRollingEnd = -1;
            updateHover();
            return;
        }
        if (gPhase != 3) return;
        // Absolute deadlines avoid accumulating the timer's own scheduling drift.
        if (now >= gClipEnd && gClip + 1 < count)
        {
            gClipStart = gClipEnd;
            ++gClip;
            gClipEnd = gClipStart + clipSeconds(gClip);
            if (DEBUG_BOUNDARIES) llOwnerSay("BOUNDARY " + llList2String(gPlaylist, gClip) + " clock=" + (string)gClipStart + " late=" + (string)(now - gClipStart));
            refreshPreloadWindow();
            updateHover();
        }
        if (gClip == count - 1 && now >= gClipEnd + QUEUE_GUARD)
        {
            integer nextSong = gSelected;
            if (gRepeat == 2) ++nextSong;
            stopAudio(TRUE);
            if (gRepeat != 0) prepareSong(nextSong, 0, TRUE);
            updateHover();
            return;
        }
        // Do not put a third sound into an already full one-slot reserve.
        // Queue five seconds after each estimated start, including the first clip.
        if (gClip + 1 < count && gLastQueued < gClip + 1 && now >= gClipStart + 5.0)
        {
            llPlaySound(llList2String(gPlaylist, gClip + 1), gVolume);
            gLastQueued = gClip + 1;
            if (DEBUG_BOUNDARIES) llOwnerSay("QUEUE " + llList2String(gPlaylist, gLastQueued) + " clock=" + (string)llGetTime() + " remaining=" + (string)(gClipEnd - llGetTime()));
            return;
        }
        if (gRollingPreload >= 0 && gClipEnd - now > PRELOAD_SLEEP_MARGIN
            && (gLastQueued >= gClip + 1 || gClipStart + 5.0 - now > PRELOAD_SLEEP_MARGIN))
        {
            integer preload = gRollingPreload;
            ++gRollingPreload;
            if (gRollingPreload > gRollingEnd) gRollingPreload = -1;
            llPreloadSound(llList2String(gPlaylist, preload));
        }
    }
}
