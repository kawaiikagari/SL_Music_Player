// Second Life LSL: isolated sound asset playback test.
// Use an otherwise empty prim containing only this script and ONE uploaded sound.
// Touch once. No subsequent playback calls, timer, or distance-based stop.
string gSound = "";
integer gReady = FALSE;

prepare()
{
    gReady = FALSE;
    gSound = "";
    llSetSoundQueueing(FALSE);
    llStopSound();
    llSetSoundRadius(20.0);
    integer count = llGetInventoryNumber(INVENTORY_SOUND);
    if (count != 1)
    {
        llOwnerSay("サウンドを1個だけ入れてください / Insert exactly ONE sound.");
        return;
    }
    gSound = llGetInventoryName(INVENTORY_SOUND, 0);
    llPreloadSound(gSound);
    gReady = TRUE;
    llOwnerSay("準備完了 / Ready: " + gSound + " — タッチで1回だけ再生 / Touch once to play.");
}

default
{
    state_entry()
    {
        prepare();
    }

    on_rez(integer start_parameter)
    {
        llResetScript();
    }

    changed(integer change)
    {
        if (change & (CHANGED_INVENTORY | CHANGED_OWNER))
        {
            llResetScript();
        }
    }

    touch_start(integer total_number)
    {
        if (!gReady) return;
        // The sole playback call. Nothing subsequently interrupts this clip.
        llOwnerSay("再生開始 / START: " + gSound);
        llPlaySound(gSound, 1.0);
    }
}
