// SL_Music_Player_UI | Version: v0.9.57
// Put in the same prim as SL_Music_Player_Core.

integer LINK_CMD = 9001;
integer LINK_STATUS = 9002;
integer LINK_LIST = 9003;
integer LINK_TRACK_IM = 9004;
string QUEUE_UPDATING_TEXT = "⚠キュー更新中";
string IM_RULE = "~~~~~~~~~~~~~~~~~~~~";
key gImRecipient = NULL_KEY;
string gImOrder;
integer gImPosition;
string GUIDE_URL = "https://kawaiikagari.github.io/SL_Music_Player/";

key gLicenseQuery;
integer gLicenseLine;
string gLicenseCard;
integer gChannel;
integer gMode = 0;     // 0:main, 1:list, 2:settings, 3:sec_input, 4:track_cfg, 5:leave_input
integer gPickMode = 1; // 0:replace queue, 1:queue select (append/remove play order)
integer gPage = 0;
integer gPages = 1;
integer gPageFirst;
string gSetList = "";
string gModeSummary;
list gNames = ["","","","","",""];
string gInfo = "未選択";
string gDetails;
integer gRand = 0;
integer gRep = 0;
integer gReady;
integer gQueueUpdating;
integer gPlayback;
key gViewer;
integer gMenuOpen;
integer gWantPage;
integer gPageLowMemory;
integer gCount;
string gLeave = "20";
string gSec = "29.5";

integer isJa(key id)
{
    return llGetSubString(llToLower(llGetAgentLanguage(id)), 0, 1) == "ja";
}

integer isOwner(key id)
{
    return id == llGetOwner();
}

string fieldAt(string s, integer idx)
{
    integer start = 0;
    integer cur = 0;
    while (cur < idx)
    {
        string rest = llGetSubString(s, start, -1);
        integer p = llSubStringIndex(rest, "|");
        if (p < 0) return "";
        start += p + 1;
        ++cur;
    }
    if (start >= llStringLength(s)) return "";
    string tail = llGetSubString(s, start, -1);
    integer e = llSubStringIndex(tail, "|");
    if (e < 0) return tail;
    if (e == 0) return "";
    return llGetSubString(tail, 0, e - 1);
}

string displayTitle(string title, integer remaining)
{
    if (remaining < 1) remaining = 1;
    if (remaining > 64) remaining = 64;
    integer length = llStringLength(title);
    integer i;
    for (i = 0; i < length && remaining > 0; ++i)
    {
        integer codepoint = llOrd(title, i);
        integer bytes = 1;
        if (codepoint >= 65536) bytes = 4;
        else if (codepoint >= 2048) bytes = 3;
        else if (codepoint >= 128) bytes = 2;
        if (bytes > remaining) jump title_end;
        remaining -= bytes;
    }
@title_end;
    if (i == length) return title;
    if (i == 0) return "";
    return llGetSubString(title, 0, i - 1);
}

string modeSummary(integer songs, integer random, integer repeat)
{
    string mode = "Seq.";
    if (random) mode = "🔀";
    string repeatMark = "";
    if (repeat == 1) repeatMark = "  🔁1";
    else if (repeat == 2) repeatMark = "  🔁全";
    return "Mode: " + mode + "  Songs: " + (string)songs + repeatMark;
}

openMenu(key id, integer mode)
{
    if (mode != 4)
    {
        gWantPage = FALSE;
        gNames = [];
    }
    integer jp = isJa(id);
    if ((mode == 2 || mode == 3) && !isOwner(id))
    {
        if (jp) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。");
        else llRegionSayTo(id, 0, "Settings are owner-only.");
        return;
    }

    gMode = mode;
    gMenuOpen = TRUE;
    string detailsLine = "";
    if (gDetails != "") detailsLine = "\n" + gDetails;
    if (gQueueUpdating) detailsLine = "\n" + QUEUE_UPDATING_TEXT + detailsLine;

    if (mode == 1)
    {
        list btns;
        if (jp)
        {
            btns = ["クリア", "🔼戻る", "❌️閉じる", "📖取説", "ライセンス", "📥️リストIM", "全曲", "🎵単曲", "☑予約", "⚙️設定"];
            llDialog(id, gInfo + detailsLine + "\n" + gModeSummary, btns, gChannel);
        }
        else
        {
            btns = ["Clear", "Back", "Close", "📖 Guide", "License", "📥 List IM", "All", "🎵 Single", "☑ Queue", "⚙️ Settings"];
            llDialog(id, gInfo + detailsLine + "\n" + gModeSummary, btns, gChannel);
        }
        return;
    }

    if (mode == 4)
    {
        string body = "";
        list trackBtns = [];
        integer i;
        for (i = 0; i < 6; ++i)
        {
            string nm = llList2String(gNames, i);
            if (nm != "")
            {
                body += "\n" + (string)(i + 1) + ". " + nm;
                trackBtns += [(string)(i + 1)];
            }
        }

        list btns;
        if (jp)
        {
            btns = [
                "クリア", "📥️リストIM", "❌️閉じる",
                "◀前頁", "🔼戻る", "▶次頁"
            ];
        }
        else
        {
            btns = [
                "Clear", "📥 List IM", "Close",
                "◀ Prev", "Back", "▶ Next"
            ];
        }
        // llDialog builds rows from the bottom up.
        if (llGetListLength(trackBtns) > 3)
        {
            while (llGetListLength(trackBtns) < 6) trackBtns += [" "];
            btns += llList2List(trackBtns, 3, 5);
        }
        btns += llList2List(trackBtns, 0, 2);

        if (gPageLowMemory)
        {
            if (jp) body += "\nメモリ不足で曲一覧を表示できません。";
            else body += "\nLow memory: track list unavailable.";
        }
        string hdr = "☑予約（曲選択）";
        if (!jp) hdr = "Queue (Select)";
        if (!gPickMode)
        {
            hdr = "単曲（1曲に置換）";
            if (!jp) hdr = "Single (replace queue)";
        }
        llDialog(id, hdr + " " + gInfo + " (" + (string)(gPage + 1) + "/" + (string)gPages + ")" + detailsLine + body, btns, gChannel);
        return;
    }

    if (mode == 2)
    {
        if (jp)
            llDialog(id, "設定（オーナー限定） v0.9.57\n曲: " + gInfo + detailsLine + "\n区間: " + gSec + "秒（待機＝キャッシュバッファ）\n離脱距離: " + gLeave + "m",
                ["再読込", "離脱距離", "テスト", "秒数", "待機-", "待機+", "表示", "🔼戻る", "❌️閉じる"], gChannel);
        else
            llDialog(id, "Settings (Owner Only) v0.9.57\nTrack: " + gInfo + detailsLine + "\nClip: " + gSec + "s (Wait = cache buffer)\nLeave: " + gLeave + "m",
                ["Reload", "Leave", "Test", "Sec", "Wait-", "Wait+", "Text", "Back", "Close"], gChannel);
        return;
    }

    string randomButton = "🔀ランダム";
    if (!jp) randomButton = "🔀 Random";

    string playbackIcon = "⏹️";
    if (gQueueUpdating || !gReady || gPlayback == 1 || gPlayback == 2) playbackIcon = "⏳";
    else if (gPlayback == -1) playbackIcon = "⏸️";
    else if (gPlayback == 3) playbackIcon = "▶️";
    string heading = playbackIcon + " " + gInfo + detailsLine;

    if (jp)
        llDialog(id, heading + "\n" + gModeSummary,
            [
                "🔁リピート", randomButton, "❌️閉じる",
                "🔈️音量＋", "🔈️音量ー", "📖取説",
                "⏮️", "⏭️", "📋️リスト",
                "⏹️", "⏸️", "⏯️"
            ], gChannel);
    else
        llDialog(id, heading + "\n" + gModeSummary,
            [
                "🔁 Repeat", randomButton, "Close",
                "🔊 Vol+", "🔉 Vol-", "📖 Guide",
                "⏮️", "⏭️", "📋 List",
                "⏹️", "⏸️", "⏯️"
            ], gChannel);
}

configureTouch()
{
    llSetClickAction(CLICK_ACTION_TOUCH);
    if (llGetLinkNumber() > 1) llSetLinkPrimitiveParamsFast(LINK_ROOT, [43, CLICK_ACTION_TOUCH]);
}

requestTrackIM()
{
    if (gImPosition >= llStringLength(gImOrder))
    {
        llInstantMessage(gImRecipient, IM_RULE);
        gImRecipient = NULL_KEY;
        gImOrder = "";
        return;
    }
    list details = llGetObjectDetails(gImRecipient, [OBJECT_POS]);
    if (llGetListLength(details) == 0)
    {
        gImRecipient = NULL_KEY;
        gImOrder = "";
        return;
    }
    llMessageLinked(LINK_THIS, LINK_CMD, "IM:" + llGetSubString(gImOrder, gImPosition, gImPosition), gImRecipient);
}

startTrackIM(key recipient)
{
    if (gSetList == "")
    {
        if (isJa(recipient)) llRegionSayTo(recipient, 0, "送信できる曲がありません。読込状況を確認してください。");
        else llRegionSayTo(recipient, 0, "No tracks to send. Check the loading status.");
        return;
    }

    llInstantMessage(recipient, IM_RULE + "\n"
        + gModeSummary + "\n" + IM_RULE);

    gImRecipient = recipient;
    gImOrder = gSetList;
    gImPosition = 0;
    requestTrackIM();
}

default
{
    dataserver(key query, string data)
    {
        if (query != gLicenseQuery || gLicenseQuery == NULL_KEY) return;
        gLicenseQuery = NULL_KEY;
        if (data == EOF)
        {
            if (!gLicenseLine) llRegionSayTo(gViewer, 0, "-");
            return;
        }
        if (data != "") llRegionSayTo(gViewer, 0, data);
        ++gLicenseLine;
        gLicenseQuery = llGetNotecardLine(gLicenseCard, gLicenseLine);
    }

    state_entry()
    {
        llSetText("", ZERO_VECTOR, 0.0);
        llSetMemoryLimit(65536);
        gChannel = -1000000 - (integer)llFrand(1900000000.0);
        llListen(gChannel, "", NULL_KEY, "");
        configureTouch();
        llSetTouchText("Music");
        llMessageLinked(LINK_THIS, LINK_CMD, "STATUS", NULL_KEY);
    }

    on_rez(integer p)
    {
        llSetText("", ZERO_VECTOR, 0.0);
        llResetScript();
    }

    changed(integer change) { if (change & CHANGED_LINK) configureTouch(); }

    touch_start(integer n)
    {
        integer i;
        for (i = 0; i < n; ++i)
        {
            gLicenseQuery = NULL_KEY;
            gViewer = llDetectedKey(i);
            gMode = 0;
            gMenuOpen = FALSE;
            gWantPage = FALSE;
            llMessageLinked(LINK_THIS, LINK_CMD, "STATUS", gViewer);
        }
    }

    link_message(integer sender, integer num, string str, key id)
    {
        if (num == LINK_STATUS)
        {
            integer ready = (integer)fieldAt(str, 0);
            integer playback = (integer)fieldAt(str, 10);
            string info = llBase64ToString(fieldAt(str, 8));
            gCount = (integer)fieldAt(str, 1);
            if (ready && gCount) info = displayTitle(info, (integer)fieldAt(str, 11));
            integer phase = playback;
            if (phase < 0) phase = 0;
            string details = "P" + (string)phase + " C" + fieldAt(str, 12) + " V" + fieldAt(str, 4) + "% R:20m";
            integer updating = (integer)fieldAt(str, 14);
            integer queueChanged = updating != gQueueUpdating;
            integer playbackChanged = ready != gReady || playback != gPlayback || info != gInfo || details != gDetails;
            gReady = ready;
            gQueueUpdating = updating;
            if (!ready)
            {
                gImRecipient = NULL_KEY;
                gImOrder = "";
            }
            gPlayback = playback;
            gInfo = info;
            gDetails = details;
            if (!gReady && gMode == 4)
            {
                gWantPage = TRUE;
                gNames = [];
            }
            integer random = (integer)fieldAt(str, 2);
            integer repeat = (integer)fieldAt(str, 3);
            string refs = fieldAt(str, 5);
            integer modeChanged = random != gRand || repeat != gRep || refs != gSetList;
            gRand = random;
            gRep = repeat;
            gSetList = refs;
            if (modeChanged || gModeSummary == "")
                gModeSummary = modeSummary(llStringLength(gSetList), gRand, gRep);
            string hover = "";
            if (gQueueUpdating) hover = QUEUE_UPDATING_TEXT;
            if ((integer)fieldAt(str, 13))
            {
                if (hover != "") hover += "\n";
                hover += gInfo + "\n" + gDetails + "\n" + gModeSummary;
            }
            if (hover == "") llSetText("", ZERO_VECTOR, 0.0);
            else llSetText(hover, <0.9, 0.85, 0.65>, 1.0);
            gLeave = fieldAt(str, 9);
            string sec = fieldAt(str, 7);
            if (sec != "") gSec = sec;
            if (gReady && gWantPage && gViewer != NULL_KEY)
            {
                gWantPage = FALSE;
                gMenuOpen = FALSE;
                llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)gPage, gViewer);
            }
            else if (id != NULL_KEY && id == gViewer && (gMode == 0 || gMode == 2))
                openMenu(id, gMode);
            else if ((queueChanged || playbackChanged || (modeChanged && (gMode == 0 || gMode == 1))) && gMenuOpen)
            {
                list d = llGetObjectDetails(gViewer, [OBJECT_POS]);
                if (llGetListLength(d) == 1 && llVecDist(llGetPos(), llList2Vector(d, 0)) <= 20.0)
                    openMenu(gViewer, gMode);
                else gMenuOpen = FALSE;
            }
            return;
        }
        if (num == LINK_TRACK_IM && id == gImRecipient
            && llGetSubString(str, 0, 0) == llGetSubString(gImOrder, gImPosition, gImPosition))
        {
            ++gImPosition;
            llInstantMessage(id, (string)gImPosition + ". " + llGetSubString(str, 1, -1));
            requestTrackIM();
            return;
        }
        if (num == LINK_LIST && id == gViewer && gMode == 4 && gReady)
        {
            string kind = llGetSubString(str, 0, 0);
            if (kind == "P")
            {
                gPage = (integer)fieldAt(llGetSubString(str, 1, -1), 0);
                gPages = (integer)fieldAt(str, 1);
                gPageFirst = (integer)fieldAt(str, 2);
                gPageLowMemory = FALSE;
                gNames = [];
            }
            else if (kind == "R") gNames += [llGetSubString(str, 1, -1)];
            else if (kind == "D" || kind == "L")
            {
                gPageLowMemory = kind == "L";
                if (gPageLowMemory) gNames = [];
                openMenu(id, 4);
            }
        }
    }

    listen(integer ch, string name, key id, string msg)
    {
        if (ch != gChannel) return;
        if (id != gViewer)
        {
            if (msg != "❌️閉じる" && msg != "Close")
                llRegionSayTo(id, 0, "もう一度タッチしてください / Touch the player again");
            return;
        }
        gMenuOpen = FALSE;
        if (msg == "Close" || msg == "❌️閉じる")
        {
            gLicenseQuery = NULL_KEY;
            gViewer = NULL_KEY;
            gWantPage = FALSE;
            gNames = [];
            return;
        }
        if (gMode != 3 && gMode != 5 && llStringTrim(msg, STRING_TRIM) == "")
        {
            openMenu(id, gMode);
            return;
        }
        list d = llGetObjectDetails(id, [OBJECT_POS]);
        if (llGetListLength(d) != 1) return;
        if (llVecDist(llGetPos(), llList2Vector(d, 0)) > 20.0)
        {
            if (isJa(id)) llRegionSayTo(id, 0, "20m以内で操作してください。");
            else llRegionSayTo(id, 0, "Stay within 20m.");
            return;
        }

        if (gMode == 3 || gMode == 5)
        {
            if (!isOwner(id))
            {
                if (isJa(id)) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。");
                else llRegionSayTo(id, 0, "Settings are owner-only.");
                return;
            }
            string prefix = "SEC:";
            if (gMode == 5) prefix = "LEAVE:";
            llMessageLinked(LINK_THIS, LINK_CMD, prefix + llStringTrim(msg, STRING_TRIM), id);
            gMode = 2;
            llMessageLinked(LINK_THIS, LINK_CMD, "STATUS", id);
            return;
        }

        if (msg == "Back" || msg == "🔼戻る")
        {
            if (gMode == 4 || gMode == 2) openMenu(id, 1);
            else openMenu(id, 0);
            return;
        }
        if ((gMode == 1 || gMode == 4) && (msg == "📥️リストIM" || msg == "📥 List IM"))
        {
            startTrackIM(id);
            openMenu(id, gMode);
            return;
        }
        if (gMode == 1 && (msg == "ライセンス" || msg == "License"))
        {
            gLicenseLine = 0;
            gLicenseQuery = NULL_KEY;
            gLicenseCard = "license-en";
            if (isJa(id)) gLicenseCard = "license-jp";
            if (llGetInventoryType(gLicenseCard) == INVENTORY_NOTECARD)
                gLicenseQuery = llGetNotecardLine(gLicenseCard, 0);
            if (gLicenseQuery == NULL_KEY) llRegionSayTo(id, 0, "-");
            openMenu(id, 1);
            return;
        }
        if (msg == "📋 List" || msg == "📋️リスト") { openMenu(id, 1); return; }
        if (msg == "⚙️ Settings" || msg == "⚙️設定") { openMenu(id, 2); return; }

        if (gMode == 2 && isOwner(id) && (msg == "テスト" || msg == "Test"))
        {
            llMessageLinked(LINK_THIS, LINK_CMD, "TEST", id);
            openMenu(id, 2);
            return;
        }
        if (gMode == 2 && isOwner(id) && (msg == "離脱距離" || msg == "Leave"))
        {
            gMode = 5;
            if (isJa(id)) llTextBox(id, "離脱距離（1〜256m、整数）", gChannel);
            else llTextBox(id, "Leave distance (1-256 m, whole number)", gChannel);
            return;
        }
        if (msg == "Sec" || msg == "秒数")
        {
            if (!isOwner(id))
            {
                if (isJa(id)) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。");
                else llRegionSayTo(id, 0, "Settings are owner-only.");
                return;
            }
            gMode = 3;
            if (isJa(id)) llTextBox(id, "区間秒数（2〜30）を入力してください", gChannel);
            else llTextBox(id, "Clip seconds (2-30)", gChannel);
            return;
        }

        if (gMode == 0 || gMode == 1)
        {
            if (msg == "📖取説" || msg == "📖 Guide")
            {
                string prompt = "Open the SL Music Player user guide?";
                if (isJa(id)) prompt = "SL Music Playerの取扱説明書を開きますか？";
                llLoadURL(id, prompt, GUIDE_URL);
                return;
            }
        }
        if (gMode == 1)
        {
            if (msg == "All" || msg == "全曲") { llMessageLinked(LINK_THIS, LINK_CMD, "RSV_ALL", id); openMenu(id, 1); return; }
            if (msg == "Clear" || msg == "クリア") { llMessageLinked(LINK_THIS, LINK_CMD, "RSV_CLR", id); openMenu(id, 1); return; }
            if (msg == "☑ Queue" || msg == "☑予約" || msg == "🎵 Single" || msg == "🎵単曲")
            {
                gPickMode = (msg == "☑ Queue" || msg == "☑予約");
                gPage = 0;
                gMode = 4;
                if (!gReady) { gWantPage = TRUE; llRegionSayTo(id, 0, "音源を読み込み中 / Loading sounds"); return; }
                llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:0", id);
                return;
            }
        }

        if (gMode == 4)
        {
            if (msg == "◀ Prev" || msg == "◀前頁") { llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)(gPage - 1), id); return; }
            if (msg == "▶ Next" || msg == "▶次頁") { llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)(gPage + 1), id); return; }
            if (msg == "クリア" || msg == "Clear")
            {
                llMessageLinked(LINK_THIS, LINK_CMD, "RSV_CLR", id);
                llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)gPage, id);
                return;
            }

            integer n = (integer)msg;
            if (n >= 1 && n <= 6)
            {
                integer idx = gPageFirst + (n - 1);
                if (idx >= gCount || llList2String(gNames, n - 1) == "") return;
                if (gPickMode == 0)
                {
                    llMessageLinked(LINK_THIS, LINK_CMD, "SEL:" + (string)idx, id);
                    gMode = 0;
                    llMessageLinked(LINK_THIS, LINK_CMD, "STATUS", id);
                }
                else
                {
                    llMessageLinked(LINK_THIS, LINK_CMD, "RSV_TOG:" + (string)idx, id);
                    llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)gPage, id);
                }
                return;
            }
        }

        string cmd = "";
        if (msg == "⏯️") cmd = "PLAY";
        else if (msg == "⏸️") cmd = "PAUSE";
        else if (msg == "⏹️") cmd = "STOP";
        else if (msg == "⏮️") cmd = "PREV";
        else if (msg == "⏭️") cmd = "NEXT";
        else if (msg == "🔉 Vol-" || msg == "🔈️音量ー") cmd = "VOL-";
        else if (msg == "🔊 Vol+" || msg == "🔈️音量＋") cmd = "VOL+";
        else if (msg == "🔀 Random" || msg == "🔀ランダム") cmd = "RAND";
        else if (msg == "🔁 Repeat" || msg == "🔁リピート") cmd = "REP";
        else if (msg == "Wait-" || msg == "待機-")
        {
            if (!isOwner(id)) { if (isJa(id)) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。"); else llRegionSayTo(id, 0, "Settings are owner-only."); return; }
            cmd = "WAIT-";
        }
        else if (msg == "Wait+" || msg == "待機+")
        {
            if (!isOwner(id)) { if (isJa(id)) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。"); else llRegionSayTo(id, 0, "Settings are owner-only."); return; }
            cmd = "WAIT+";
        }
        else if (msg == "Text" || msg == "表示")
        {
            if (!isOwner(id)) { if (isJa(id)) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。"); else llRegionSayTo(id, 0, "Settings are owner-only."); return; }
            cmd = "TXT";
        }
        else if (msg == "Reload" || msg == "再読込")
        {
            if (!isOwner(id)) { if (isJa(id)) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。"); else llRegionSayTo(id, 0, "Settings are owner-only."); return; }
            cmd = "RELOAD";
        }

        if (cmd != "") llMessageLinked(LINK_THIS, LINK_CMD, cmd, id);
        if (cmd == "REP" || cmd == "RAND" || cmd == "VOL-" || cmd == "VOL+") return;
        if (cmd != "" && (gMode == 0 || gMode == 2))
        {
            llMessageLinked(LINK_THIS, LINK_CMD, "STATUS", id);
            return;
        }
        openMenu(id, gMode);
    }
}
