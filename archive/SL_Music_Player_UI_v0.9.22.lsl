// SL_Music_Player_UI | Version: v0.9.22
// Put in the same prim as SL_Music_Player_Core.

integer LINK_CMD = 9001;
integer LINK_STATUS = 9002;
integer LINK_LIST = 9003;
string GUIDE_URL = "https://kawaiikagari.github.io/SL_Music_Player/";
string IDS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆ";

integer gChannel;
integer gMode = 0;     // 0:main, 1:list, 2:settings, 3:sec_input, 4:track_cfg, 5:leave_input
integer gPickMode = 1; // 0:replace queue, 1:queue select (append/remove play order)
integer gPage = 0;
integer gPages = 1;
integer gPageFirst;
string gSetList = "";
list gNames = ["","","","","",""];
string gInfo = "未選択";
string gDetails;
integer gRand = 0;
integer gCanRandomize;
integer gRep = 0;
integer gReady;
integer gPlayback;
key gViewer;
integer gMenuOpen;
integer gWantPage;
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

string repeatText(integer rep, integer jp)
{
    if (jp)
    {
        if (rep == 1) return "🔂一曲";
        if (rep == 2) return "🔁全曲";
        return "リピート: オフ";
    }
    if (rep == 1) return "🔂 1-Track";
    if (rep == 2) return "🔁 All";
    return "Repeat: Off";
}

string listText(string refs, integer jp)
{
    integer n = llStringLength(refs);
    if (jp)
    {
        if (n <= 0) return "全曲";
        return (string)n + "曲順";
    }
    if (n <= 0) return "All";
    return (string)n + " in order";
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

    if (mode == 1)
    {
        list btns;
        if (jp)
        {
            btns = ["個別設定", "🎵 単曲", "全曲", "クリア", "戻る", "閉じる", "📖 取説"];
            llDialog(id, gInfo + detailsLine + "\nリスト（登録順: " + listText(gSetList, TRUE) + "）", btns, gChannel);
        }
        else
        {
            btns = ["TrackCfg", "🎵 Single", "All", "Clear", "Back", "Close", "📖 Guide"];
            llDialog(id, gInfo + detailsLine + "\nList (Queue order: " + listText(gSetList, FALSE) + ")", btns, gChannel);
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
                integer idx = gPageFirst + i;
                string mark = "";
                integer pos = llSubStringIndex(gSetList, llGetSubString(IDS, idx, idx));
                if (pos >= 0) mark = "[" + (string)(pos + 1) + "] ";
                body += "\n" + (string)(i + 1) + ". " + mark + nm;
                trackBtns += [(string)(i + 1)];
            }
        }

        list btns;
        if (jp)
        {
            btns = [
                "閉じる", "登録一覧", "クリア",
                "前頁", "上に戻る", "次頁"
            ];
        }
        else
        {
            btns = [
                "Close", "List", "Clear",
                "PrevPg", "Up", "NextPg"
            ];
        }
        btns += trackBtns;

        string hdr = "個別設定（曲選択）";
        if (!jp) hdr = "Track Config (Select)";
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
            llDialog(id, "設定（オーナー限定） v0.9.22\n曲: " + gInfo + detailsLine + "\n区間: " + gSec + "秒（待機＝キャッシュバッファ）\n離脱距離: " + gLeave + "m",
                ["再読込", "離脱距離", "テスト", "秒数", "待機-", "待機+", "表示", "戻る", "閉じる"], gChannel);
        else
            llDialog(id, "Settings (Owner Only) v0.9.22\nTrack: " + gInfo + detailsLine + "\nClip: " + gSec + "s (Wait = cache buffer)\nLeave: " + gLeave + "m",
                ["Reload", "Leave", "Test", "Sec", "Wait-", "Wait+", "Text", "Back", "Close"], gChannel);
        return;
    }

    string shuf = "順次";
    string randomButton = "🔀ランダム";
    if (gRand) shuf = "🔀ランダム";
    if (!jp)
    {
        shuf = "Sequential";
        randomButton = "🔀 Random";
        if (gRand) shuf = "🔀 Random";
    }

    if (!gCanRandomize)
    {
        randomButton = "— Random";
        if (jp) randomButton = "— ランダム";
    }

    string playbackIcon = "⏹️";
    if (!gReady || gPlayback == 1 || gPlayback == 2) playbackIcon = "⏳";
    else if (gPlayback == -1) playbackIcon = "⏸️";
    else if (gPlayback == 3) playbackIcon = "▶️";
    string heading = playbackIcon + " " + gInfo + detailsLine;

    if (jp)
        llDialog(id, heading + "\n再生順: " + listText(gSetList, TRUE) + "  " + shuf + "  " + repeatText(gRep, TRUE),
            [
                "⏹️", "⏸️", "⏯️",
                "⏮️", "⏭️", "📋 リスト・取説",
                "🔉 音量-", "🔊 音量+", "⚙️ 設定",
                "🔁 リピート", randomButton, "閉じる"
            ], gChannel);
    else
        llDialog(id, heading + "\nOrder: " + listText(gSetList, FALSE) + "  " + shuf + "  " + repeatText(gRep, FALSE),
            [
                "⏹️", "⏸️", "⏯️",
                "⏮️", "⏭️", "📋 List & Guide",
                "🔉 Vol-", "🔊 Vol+", "⚙️ Settings",
                "🔁 Repeat", randomButton, "Close"
            ], gChannel);
}

configureTouch()
{
    llSetClickAction(CLICK_ACTION_TOUCH);
    if (llGetLinkNumber() > 1) llSetLinkPrimitiveParamsFast(LINK_ROOT, [43, CLICK_ACTION_TOUCH]);
}

default
{
    state_entry()
    {
        llSetMemoryLimit(65536);
        gChannel = -1000000 - (integer)llFrand(1900000000.0);
        llListen(gChannel, "", NULL_KEY, "");
        configureTouch();
        llSetTouchText("Music");
        llMessageLinked(LINK_THIS, LINK_CMD, "STATUS", NULL_KEY);
    }

    on_rez(integer p) { llResetScript(); }

    changed(integer change) { if (change & CHANGED_LINK) configureTouch(); }

    touch_start(integer n)
    {
        integer i;
        for (i = 0; i < n; ++i)
        {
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
            string details = fieldAt(str, 12);
            integer playbackChanged = ready != gReady || playback != gPlayback || info != gInfo || details != gDetails;
            gReady = ready;
            gPlayback = playback;
            gInfo = info;
            gDetails = details;
            gCanRandomize = (integer)fieldAt(str, 11);
            gCount = (integer)fieldAt(str, 1);
            if (!gReady && gMode == 4)
            {
                gWantPage = TRUE;
                gNames = [];
            }
            gRand = (integer)fieldAt(str, 2);
            gRep = (integer)fieldAt(str, 3);
            gSetList = fieldAt(str, 5);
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
            else if (playbackChanged && gMenuOpen)
            {
                list d = llGetObjectDetails(gViewer, [OBJECT_POS]);
                if (llGetListLength(d) == 1 && llVecDist(llGetPos(), llList2Vector(d, 0)) <= 20.0)
                    openMenu(gViewer, gMode);
                else gMenuOpen = FALSE;
            }
            return;
        }
        if (num == LINK_LIST && id == gViewer && gMode == 4 && gReady)
        {
            gPage = (integer)fieldAt(str, 0);
            gPages = (integer)fieldAt(str, 1);
            gPageFirst = (integer)fieldAt(str, 8);
            if (gPages < 1) gPages = 1;
            gNames = [
                llBase64ToString(fieldAt(str, 2)),
                llBase64ToString(fieldAt(str, 3)),
                llBase64ToString(fieldAt(str, 4)),
                llBase64ToString(fieldAt(str, 5)),
                llBase64ToString(fieldAt(str, 6)),
                llBase64ToString(fieldAt(str, 7))
            ];
            openMenu(id, 4);
        }
    }

    listen(integer ch, string name, key id, string msg)
    {
        if (ch != gChannel) return;
        if (id != gViewer)
        {
            if (msg != "閉じる" && msg != "Close")
                llRegionSayTo(id, 0, "もう一度タッチしてください / Touch the player again");
            return;
        }
        gMenuOpen = FALSE;
        if (msg == "Close" || msg == "閉じる")
        {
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

        if (msg == "Back" || msg == "戻る")
        {
            if (gMode == 4) openMenu(id, 1);
            else openMenu(id, 0);
            return;
        }
        if (msg == "Up" || msg == "上に戻る")
        {
            openMenu(id, 1);
            return;
        }
        if (msg == "📋 List & Guide" || msg == "📋 リスト・取説") { openMenu(id, 1); return; }
        if (msg == "⚙️ Settings" || msg == "⚙️ 設定") { openMenu(id, 2); return; }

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

        if (gMode == 1)
        {
            if (msg == "📖 取説" || msg == "📖 Guide")
            {
                string prompt = "Open the SL Music Player user guide?";
                if (isJa(id)) prompt = "SL Music Playerの取扱説明書を開きますか？";
                llLoadURL(id, prompt, GUIDE_URL);
                return;
            }
            if (msg == "All" || msg == "全曲") { llMessageLinked(LINK_THIS, LINK_CMD, "RSV_ALL", id); openMenu(id, 1); return; }
            if (msg == "Clear" || msg == "クリア") { llMessageLinked(LINK_THIS, LINK_CMD, "RSV_CLR", id); openMenu(id, 1); return; }
            if (msg == "TrackCfg" || msg == "個別設定" || msg == "🎵 Single" || msg == "🎵 単曲")
            {
                gPickMode = (msg == "TrackCfg" || msg == "個別設定");
                gPage = 0;
                gMode = 4;
                if (!gReady) { gWantPage = TRUE; llRegionSayTo(id, 0, "音源を読み込み中 / Loading sounds"); return; }
                llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:0", id);
                return;
            }
        }

        if (gMode == 4)
        {
            if (msg == "PrevPg" || msg == "前頁") { llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)(gPage - 1), id); return; }
            if (msg == "NextPg" || msg == "次頁") { llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)(gPage + 1), id); return; }
            if (msg == "登録一覧" || msg == "List")
            {
                llMessageLinked(LINK_THIS, LINK_CMD, "PAGE:" + (string)gPage, id);
                return;
            }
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
        else if (msg == "🔉 Vol-" || msg == "🔉 音量-") cmd = "VOL-";
        else if (msg == "🔊 Vol+" || msg == "🔊 音量+") cmd = "VOL+";
        else if (msg == "🔀 Random" || msg == "🔀ランダム") cmd = "RAND";
        else if (msg == "🔁 Repeat" || msg == "🔁 リピート") cmd = "REP";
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

        if (!isOwner(id) && (cmd == "REP" || cmd == "RAND" || cmd == "VOL+" || cmd == "VOL-"))
        {
            if (isJa(id)) llRegionSayTo(id, 0, "設定はオーナーのみ操作できます。");
            else llRegionSayTo(id, 0, "Settings are owner-only.");
            return;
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
