// SL_Music_Player_List | Version: v0.9.56
// Catalog and saved selection, in the same root prim as Core and UI.

string SET_KEY = "SL_Music_Player.index";
integer MAX_SOUNDS = 120;
integer MAX_TRACKS = 100;
integer SCAN_MIN_FREE = 1536;
integer gScanFailed;

list gCatalog;
string IDS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよ";
string gSetList = "";
integer gReady;
key gRequest;
integer gScanAt = 0;
integer gScanTotal = -1;
integer gScanSounds = 0;
integer gScanOverflow;
integer gScanPhase = 1;
integer gScanTrack = -1;
integer gScanRow;
string gScanTitle;
integer gVerify = 0;
integer gRestore;
integer LINK_CMD = 9001;
integer LINK_LIST = 9003;
integer LINK_TRACK_IM = 9004;

integer LINK_SCAN = 9005;
integer LINK_CATALOG = 9006;
integer LINK_LIST_OP = 9007;

string noExt(string s)
{
    if (llToLower(llGetSubString(s, -4, -1)) == ".wav")
        return llDeleteSubString(s, -4, -1);
    return s;
}

integer partNum(string s)
{
    if (llStringLength(s) < 5 || llGetSubString(s, -4, -4) != "_") return -1;
    string d = llGetSubString(s, -3, -1);
    integer i;
    for (i = 0; i < 3; ++i)
    {
        if (llSubStringIndex("0123456789", llGetSubString(d, i, i)) < 0) return -1;
    }
    return (integer)d;
}

integer trackCount() { return llGetListLength(gCatalog); }
integer trackMax(integer t) { return llList2Integer(gCatalog, t) & 127; }
integer trackFirst(integer t) { return (llList2Integer(gCatalog, t) >> 7) & 1; }
integer trackParts(integer t) { return trackMax(t) + 1 - trackFirst(t); }

string trackTitle(integer t)
{
    string raw = llGetInventoryName(INVENTORY_SOUND, (llList2Integer(gCatalog, t) >> 8) & 65535);
    return llGetSubString(noExt(raw), 0, -5);
}

integer utf8Width(integer codepoint)
{
    if (codepoint >= 65536) return 4;
    if (codepoint >= 2048) return 3;
    if (codepoint >= 128) return 2;
    return 1;
}

integer utf8Bytes(string text)
{
    integer i;
    integer bytes;
    integer length = llStringLength(text);
    for (i = 0; i < length; ++i)
        bytes += utf8Width(llOrd(text, i));
    return bytes;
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

string allRefs()
{
    integer n = trackCount();
    if (n <= 0) return "";
    return llGetSubString(IDS, 0, n - 1);
}

integer canSaveSongs()
{
    integer free = llGetFreeMemory();
    if (free >= SCAN_MIN_FREE) return TRUE;
    llOwnerSay("List setlist save aborted: low memory, free=" + (string)free);
    return FALSE;
}

// Callers supply unique track references from the current catalog.
integer saveSetList(string refs)
{
    if (refs != "")
    {
        if (!canSaveSongs()) return FALSE;
    }
    string current = llLinksetDataRead(SET_KEY);
    string bank = "a";
    if (llGetSubString(current, 0, 0) == "a") bank = "b";
    integer i;
    for (i = 0; i < llStringLength(refs); ++i)
    {
        if (!canSaveSongs()) return FALSE;
        integer t = llSubStringIndex(IDS, llGetSubString(refs, i, i));
        string number = (string)(i + 1);
        if (i < 9) number = "0" + number;
        string row = number + "|" + trackTitle(t)
            + "|" + llGetSubString("00" + (string)trackMax(t), -3, -1);
        string k = "SL_Music_Player.song." + bank + (string)i;
        integer result = llLinksetDataWrite(k, row);
        if (result && llLinksetDataRead(k) != row)
        {
            llOwnerSay("Song save failed: row=" + number + " code=" + (string)result);
            return FALSE;
        }
    }
    string index = bank + (string)llStringLength(refs);
    integer result = llLinksetDataWrite(SET_KEY, index);
    if (result && llLinksetDataRead(SET_KEY) != index)
    {
        llOwnerSay("Index save failed: code=" + (string)result);
        return FALSE;
    }
    gSetList = refs;
    for (i = 0; i < (integer)llGetSubString(current, 1, -1) && i < MAX_TRACKS; ++i)
        llLinksetDataDelete("SL_Music_Player.song." + llGetSubString(current, 0, 0) + (string)i);
    return TRUE;
}

restoreSelection()
{
    string index = llLinksetDataRead(SET_KEY);
    integer n = (integer)llGetSubString(index, 1, -1);
    integer i;
    for (i = 0; i < n && i < MAX_TRACKS; ++i)
    {
        string row = llLinksetDataRead("SL_Music_Player.song." + llGetSubString(index,0,0) + (string)i);
        integer separator = llSubStringIndex(row, "|");
        if (separator < 0) jump nextRow;
        integer t = trackIndex(llGetSubString(row, separator + 1, -5));
        if (t >= 0)
        {
            string ref = llGetSubString(IDS, t, t);
            if (llSubStringIndex(gSetList, ref) < 0) gSetList += ref;
        }
        @nextRow;
    }
}

sendPage(integer page, key av)
{
    integer count = trackCount();
    string starts = "A";
    integer rows;
    integer usedBytes;
    integer i;
    for (i = 0; i < count; ++i)
    {
        integer rowBytes = ((llList2Integer(gCatalog, i) >> 24) & 255) + 9;
        if (rows == 6 || (rows && usedBytes + rowBytes > 320))
        {
            starts += llGetSubString(IDS, i, i);
            rows = 0;
            usedBytes = 0;
        }
        ++rows;
        usedBytes += rowBytes;
    }
    integer pages = llStringLength(starts);
    if (page < 0) page = pages - 1;
    if (page >= pages) page = 0;
    integer first = llSubStringIndex(IDS, llGetSubString(starts, page, page));
    integer end = count;
    if (page + 1 < pages)
        end = llSubStringIndex(IDS, llGetSubString(starts, page + 1, page + 1));
    llMessageLinked(LINK_THIS, LINK_LIST, "P" + (string)page + "|" + (string)pages + "|" + (string)first, av);
    for (i = first; i < end; ++i)
    {
        if (llGetFreeMemory() < SCAN_MIN_FREE)
        {
            llMessageLinked(LINK_THIS, LINK_LIST, "L", av);
            return;
        }
        string mark = "";
        if (gSetList != "")
        {
            integer pos = llSubStringIndex(gSetList, llGetSubString(IDS, i, i));
            if (pos >= 0) mark = "[" + (string)(pos + 1) + "] ";
        }
        llMessageLinked(LINK_THIS, LINK_LIST, "R" + mark + trackTitle(i), av);
    }
    llMessageLinked(LINK_THIS, LINK_LIST, "D", av);
}

beginScan()
{
    gVerify = 0;
    gReady = FALSE;
    gScanAt = 0;
    gScanFailed = FALSE;
    gScanTotal = -1;
    gScanOverflow = FALSE;
    gScanSounds = 0;
    gScanPhase = 1;
    gScanTrack = -1;
    gScanTitle = "";
    gSetList = "";
    gCatalog = [];
}

integer scanMemoryLow()
{
    integer free = llGetFreeMemory();
    if (free >= SCAN_MIN_FREE) return FALSE;
    gCatalog = [];
    gScanFailed = TRUE;
    gScanTitle = "";
    gRestore = FALSE;
    llOwnerSay("List scan aborted: low memory, phase=" + (string)gScanPhase
        + " position=" + (string)gScanAt + " free=" + (string)free);
    return TRUE;
}

flushScanTrack()
{
    if (gScanTrack >= 0 && gScanRow != llList2Integer(gCatalog, gScanTrack))
        gCatalog = llListReplaceList(gCatalog, [gScanRow], gScanTrack, gScanTrack);
}

integer scanStep()
{
    integer budget = 1;
    if (llGetFreeMemory() >= 3072) budget = 3;
    if (gScanPhase == 1)
    {
        if (gScanTotal < 0) gScanTotal = llGetInventoryNumber(INVENTORY_SOUND);
        while (gScanAt < gScanTotal && budget > 0)
        {
            if (scanMemoryLow()) return TRUE;
            --budget;
            string item = noExt(llGetInventoryName(INVENTORY_SOUND, gScanAt));
            integer part = partNum(item);
            if (part >= 0)
            {
                ++gScanSounds;
                if (gScanAt > 65535)
                    jump nextSound;
                string title = llGetSubString(item, 0, -5);
                if (title != gScanTitle)
                {
                    flushScanTrack();
                    gScanTitle = title;
                    gScanTrack = trackIndex(title);
                    if (gScanTrack >= 0) gScanRow = llList2Integer(gCatalog, gScanTrack);
                    else if (trackCount() < MAX_TRACKS)
                    {
                        gScanTrack = trackCount();
                        gScanRow = (gScanAt << 8) | 128;
                        gCatalog += [gScanRow];
                    }
                    else if (!gScanOverflow)
                    {
                        llOwnerSay("曲数上限100曲 / Track limit reached: 100");
                        gScanOverflow = TRUE;
                    }
                }
                if (gScanTrack >= 0)
                {
                    if (!part) gScanRow = gScanRow & ~128;
                    if (part > 127) part = 127;
                    if (part > (gScanRow & 127)) gScanRow = (gScanRow & ~127) | part;
                    if ((gScanRow >> 24) <= MAX_SOUNDS) gScanRow += 16777216;
                }
            }
            @nextSound;
            ++gScanAt;
        }
        if (gScanAt < gScanTotal) return FALSE;
        flushScanTrack();
        gScanTrack = -1;
        gScanTitle = "";
        gScanAt = 0;
        gScanPhase = 2;
        return FALSE;
    }
    while (gScanAt < trackCount() && budget > 0)
    {
        if (scanMemoryLow()) return TRUE;
        --budget;
        integer value = llList2Integer(gCatalog, gScanAt);
        integer required = trackParts(gScanAt);
        integer valid = required <= MAX_SOUNDS && (value >> 24) == required;
        if (valid) valid = partName(gScanAt, gVerify + trackFirst(gScanAt)) != "";
        if (!valid)
        {
            llOwnerSay("scan drop track: " + trackTitle(gScanAt));
            gCatalog = llDeleteSubList(gCatalog, gScanAt, gScanAt);
            gVerify = 0;
        }
        else
        {
            ++gVerify;
            if (gVerify == required)
            {
                integer titleBytes = ((utf8Bytes(trackTitle(gScanAt)) + 2) / 3) * 3;
                gCatalog = llListReplaceList(gCatalog, [(value & 16777215) | (titleBytes << 24)], gScanAt, gScanAt);
                gVerify = 0;
                ++gScanAt;
            }
        }
    }
    if (gScanAt == trackCount())
    {
        llOwnerSay("scan done: tracks=" + (string)trackCount() + " sounds=" + (string)gScanSounds + " free=" + (string)llGetFreeMemory());
        return TRUE;
    }
    return FALSE;
}

updateSetList(string refs, key requester)
{
    if (refs == gSetList) return;
    if (!saveSetList(refs)) llRegionSayTo(requester, 0, "リスト保存失敗 現状のリスト再生を継続します。");
}

handleListOperation(string packet, key requester)
{
    if ((key)llGetSubString(packet, 0, 35) != gRequest) return;
    string body = llGetSubString(packet, 37, -1);
    integer separator = llSubStringIndex(body, "|");
    if (separator < 1) return;
    string edit = llGetSubString(body, 0, separator - 1);
    string command = llGetSubString(body, separator + 1, -1);
    if (edit == "0")
    {
        if (gReady) sendPage((integer)llGetSubString(command, 5, -1), requester);
        return;
    }
    if (gReady && !gScanFailed)
    {
        if (command == "RSV_ALL")
        {
            string refs = allRefs();
            if (refs != "") updateSetList(refs, requester);
        }
        else if (command == "RSV_CLR") updateSetList("", requester);
        else
        {
            integer toggle = llGetSubString(command, 0, 7) == "RSV_TOG:";
            integer indexStart = 4;
            if (toggle) indexStart = 8;
            integer idx = (integer)llGetSubString(command, indexStart, -1);
            if (idx >= 0 && idx < trackCount())
            {
                string ref = llGetSubString(IDS, idx, idx);
                if (!toggle) updateSetList(ref, requester);
                else
                {
                    integer pos = llSubStringIndex(gSetList, ref);
                    if (pos < 0) updateSetList(gSetList + ref, requester);
                    else updateSetList(llDeleteSubString(gSetList, pos, pos), requester);
                }
            }
        }
    }
    llMessageLinked(LINK_THIS, LINK_CATALOG, "S" + edit + "|" + gSetList, gRequest);
}

// Transfer only the inventory position and part range, two characters per track.
// Offsetting each 12-bit half keeps separators and surrogate code units out.
sendCatalog()
{
    string playbackTracks = "";
    integer i;
    for (i = 0; i < trackCount(); ++i)
    {
        integer row = llList2Integer(gCatalog, i);
        playbackTracks += llChar(256 + (row & 4095)) + llChar(256 + ((row >> 12) & 4095));
    }
    llMessageLinked(LINK_THIS, LINK_CATALOG, "R" + playbackTracks + "|" + gSetList, gRequest);
}

default
{
    state_entry()
    {
        llSetMemoryLimit(65536);
        llOwnerSay("List v0.9.56 boot free=" + (string)llGetFreeMemory());
        llMessageLinked(LINK_THIS, LINK_CATALOG, "O", NULL_KEY);
    }

    on_rez(integer p) { llResetScript(); }

    link_message(integer sender, integer num, string str, key id)
    {
        if (num == LINK_SCAN)
        {
            if (id == NULL_KEY || id == gRequest) return;
            if (str != "BOOT" && str != "RELOAD") return;
            gRequest = id;
            gRestore = str == "RELOAD";
            if (!gRestore)
                llLinksetDataDeleteFound("^(SL_Music_Player[.](index|order|seconds|settings|cfg|song[.]([A-Za-z0-9]|[ab]([0-9]|[1-9][0-9])))|MP_SETLIST([.](index|[A-Za-z0-9]))?|MP_PLAY_ORDER|MP_RESERVATION|SLMP[.](seconds|settings|reserved))$", "");
            beginScan();
            llSetTimerEvent(0.25);
            return;
        }
        if (num == LINK_LIST_OP) { handleListOperation(str, id); return; }
        if (num != LINK_CMD || !gReady) return;
        if (llGetSubString(str, 0, 2) == "IM:")
        {
            string ref = llGetSubString(str, 3, 3);
            integer track = llSubStringIndex(IDS, ref);
            if (gReady && track >= 0 && track < trackCount() && llGetFreeMemory() >= SCAN_MIN_FREE)
                llMessageLinked(LINK_THIS, LINK_TRACK_IM, ref + trackTitle(track), id);
            return;
        }
    }

    timer()
    {
        if (gReady || gRequest == NULL_KEY) return;
        if (!scanStep()) return;
        llSetTimerEvent(0.0);
        gReady = TRUE;
        if (gScanFailed)
            llMessageLinked(LINK_THIS, LINK_CATALOG, "F", gRequest);
        else
        {
            if (gRestore) restoreSelection();
            sendCatalog();
        }
        gRestore = FALSE;
    }
}
