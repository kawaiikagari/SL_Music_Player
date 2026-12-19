// Second Life LSL
// 検証専用。音源1個以上とこのスクリプトだけを入れたプリムで使用。
// 保存またはリセット後、音源を1回だけ自動再生。
// 先頭が無音の区間を避けるため、001の音源を優先。
// 任意の音源を選ぶ場合は TEST_SOUND に正確なインベントリ名を設定。

string TEST_SOUND = "";
string gSound = "";

string selectSound()
{
    integer count = llGetInventoryNumber(INVENTORY_SOUND);
    if (count == 0) return "";
    if (TEST_SOUND != "")
    {
        if (llGetInventoryType(TEST_SOUND) == INVENTORY_SOUND) return TEST_SOUND;
        if (llGetInventoryType(TEST_SOUND + ".wav") == INVENTORY_SOUND) return TEST_SOUND + ".wav";
        return "";
    }
    if (llGetInventoryType("hamachidori_001") == INVENTORY_SOUND) return "hamachidori_001";
    if (llGetInventoryType("hamachidori_001.wav") == INVENTORY_SOUND) return "hamachidori_001.wav";

    integer i;
    for (i = 0; i < count; ++i)
    {
        string name = llGetInventoryName(INVENTORY_SOUND, i);
        if (llGetSubString(llToLower(name), -4, -1) == ".wav")
            name = llDeleteSubString(name, -4, -1);
        if (llGetSubString(name, -4, -1) == "_001")
            return llGetInventoryName(INVENTORY_SOUND, i);
    }
    return llGetInventoryName(INVENTORY_SOUND, 0);
}

default
{
    state_entry()
    {
        llSetTimerEvent(0.0);
        llOwnerSay("AUTO TEST: スクリプト起動 / Script running");
        gSound = selectSound();
        if (gSound == "")
        {
            llOwnerSay("AUTO TEST ERROR: 指定音源が無い / No matching sound in this prim");
            return;
        }
        llSetSoundQueueing(FALSE);
        llStopSound();
        llSetSoundRadius(20.0);
        llOwnerSay("AUTO TEST: 先読み中 / Preloading: " + gSound);
        llPreloadSound(gSound);
        llSetTimerEvent(4.0);
    }

    timer()
    {
        llSetTimerEvent(0.0);
        llOwnerSay("AUTO TEST: 再生開始 / START: " + gSound + " | volume=1.0");
        llPlaySound(gSound, 1.0);
        // ここから再生完了までスクリプトは何も行わない。
    }

    changed(integer change)
    {
        if (change & (CHANGED_INVENTORY | CHANGED_OWNER)) llResetScript();
    }

    on_rez(integer start_parameter)
    {
        llResetScript();
    }
}
