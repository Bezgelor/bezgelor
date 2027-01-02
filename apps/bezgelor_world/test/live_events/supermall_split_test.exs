defmodule BezgelorWorld.LiveEvents.SuperMallSplitTest do
  @moduledoc """
  The SuperMall is its own live event, `supermall`, off by default (docs/design/live-events.md).
  Winterfest keeps the cities, the holiday dailies and the bags; the mall's world, its run and its
  quests 9829 and 9830 belong to `supermall`; the two city teleporters into the mall and Papa Phineas, who
  gives and takes in those quests in the cities, are its units.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.{Instances, LiveEvents}
  alias BezgelorWorld.Quest.{ClientActivation, LiveEventGivers, QuestLog}

  @mall 3094
  @illium_teleporter 68_653
  @thayd_teleporter 68_654
  @illium 22
  @thayd 51
  @papa_phineas_illium 68_648
  @papa_phineas_thayd 68_652

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :live_event_calendar_on)
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)
  end

  defp data_file(name) do
    [:code.priv_dir(:bezgelor_data), "data", name]
    |> Path.join()
    |> File.read!()
    |> Jason.decode!()
  end

  defp event(id),
    do: Enum.find(data_file("designed_live_events.json")["events"], &(&1["id"] == id))

  defp spawn_creatures(event_id, world) do
    data_file("designed_live_event_spawns.json")["events"][event_id]["spawns"]
    |> Enum.filter(&(&1["world_id"] == world))
    |> Enum.map(& &1["creature_id"])
  end

  describe "the data" do
    test "the mall's world belongs to supermall alone; the mall sends no UI trigger of its own" do
      assert event("winterfest")["world_ids"] == []
      assert event("supermall")["world_ids"] == [@mall]

      # 679 was never a client trigger (its row has no liveEventIdLifetime): no public event trigger.
      assert event("supermall")["public_event_ids"] == []
    end

    test "supermall does not share Winterfest's public event 671 (the client's UI trigger is per id)" do
      assert event("winterfest")["public_event_ids"] == [671]
      refute 671 in event("supermall")["public_event_ids"]
    end

    test "Papa Phineas and the city teleporters into the mall are supermall's units, not Winterfest's" do
      assert spawn_creatures("supermall", @illium) == [@papa_phineas_illium, @illium_teleporter]
      assert spawn_creatures("supermall", @thayd) == [@papa_phineas_thayd, @thayd_teleporter]

      for id <- [@illium_teleporter, @papa_phineas_illium],
          do: refute(id in spawn_creatures("winterfest", @illium))

      for id <- [@thayd_teleporter, @papa_phineas_thayd],
          do: refute(id in spawn_creatures("winterfest", @thayd))
    end

    # A player who leaves the mall with no return place of their own is sent to the entrance of the instance
    # document, and the unit comes from the live event's row: the two say one place.
    test "each city's teleporter stands where the mall's document says its entrance is" do
      entrances =
        for e <- data_file("instances/protostar-supermall.json")["entrances"],
            e["kind"] == "open_world_portal",
            do: {e["world_id"], e["creature_id"], e["world_location_id"], e["position"]}

      units =
        for s <- data_file("designed_live_event_spawns.json")["events"]["supermall"]["spawns"],
            s["creature_id"] not in [@papa_phineas_illium, @papa_phineas_thayd],
            do: {s["world_id"], s["creature_id"], s["world_location_id"], s["position"]}

      assert Enum.map(units, &elem(&1, 1)) |> Enum.sort() == [
               @illium_teleporter,
               @thayd_teleporter
             ]

      assert Enum.sort(units) == Enum.sort(entrances)
    end

    test "the calendar never switches supermall on" do
      rules = data_file("designed_event_calendar.json")["rules"]
      refute Enum.any?(rules, &(&1["event"] == "supermall"))
    end

    test "quests 9829 and 9830 are named by supermall" do
      assert event("supermall")["quest_ids"] == [9829, 9830]
    end
  end

  describe "is the mall open" do
    test "off by default: no Winterfest, no supermall, the mall's world is closed" do
      Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
      refute LiveEvents.world_open?(@mall)
      refute LiveEvents.active?("supermall")
      assert LiveEvents.world_open?(@illium)
    end

    test "an override of supermall on opens the mall again, and off closes it (data only, no code switch)" do
      assert :ok = LiveEvents.override("supermall", :on)
      assert LiveEvents.world_open?(@mall)
      assert :ok = LiveEvents.override("supermall", :off)
      refute LiveEvents.world_open?(@mall)
    end

    test "the scheduled set opens it too: LIVE_EVENTS naming supermall" do
      Application.put_env(:bezgelor_world, :live_events, ["winterfest", "supermall"])
      assert LiveEvents.world_open?(@mall)
    end

    test "a player may not enter the mall while it is closed, through the entry or the same-instance branch" do
      entrance = %{world_id: @mall, position: :entrance, instance: nil}
      assert {:error, :event_closed} = Instances.destination(%{character_id: 1}, entrance)

      inside = %{world_id: @mall, position: :entrance, instance: nil}
      session = %{character_id: 1, world_id: @mall, instance_id: 7, zone_key: {@mall, 7}}
      assert {:error, :event_closed} = Instances.destination(session, inside)
    end
  end

  describe "the city teleporters and the quests" do
    test "winterfest on, supermall off: neither city has the mall's teleporter or Papa Phineas" do
      for id <- [@illium_teleporter, @papa_phineas_illium],
          do: refute(id in creatures_on(@illium))

      for id <- [@thayd_teleporter, @papa_phineas_thayd], do: refute(id in creatures_on(@thayd))
    end

    test "supermall alone brings the teleporters and Papa Phineas to both cities" do
      Application.put_env(:bezgelor_world, :live_events, ["supermall"])

      for id <- [@illium_teleporter, @papa_phineas_illium],
          do: assert(id in creatures_on(@illium))

      for id <- [@thayd_teleporter, @papa_phineas_thayd], do: assert(id in creatures_on(@thayd))
    end

    test "accepting 9829 or 9830 is refused with :event_closed while supermall is off" do
      for quest <- [9829, 9830] do
        ctx = %{
          visible_creatures: MapSet.new([68_648, 68_652]),
          level: 50,
          race: 1,
          class: 1,
          faction: 166,
          meets_prerequisite: fn _ -> true end,
          item: nil,
          now: DateTime.utc_now()
        }

        assert {:error, :event_closed} = QuestLog.accept(QuestLog.new(), quest, ctx)
        shared = Map.merge(ctx, %{shared: true, visible_creatures: MapSet.new()})
        assert {:error, :event_closed} = QuestLog.accept(QuestLog.new(), quest, shared)
        assert {:error, :event_closed} = QuestLog.push(QuestLog.new(), quest, ctx)
      end
    end

    test "quests 9829 and 9830 belong to supermall whatever the giver's order, in both cities" do
      assert LiveEventGivers.event_of(9829) == "supermall"
      assert LiveEventGivers.event_of(9830) == "supermall"
    end

    test "not offered while supermall is off, in either city" do
      refute LiveEventGivers.offerable?(9829)
      refute LiveEventGivers.offerable?(9830)
      refute {:new, 9829} in ClientActivation.dialog(@papa_phineas_illium, %{})
      refute {:new, 9830} in ClientActivation.dialog(@papa_phineas_thayd, %{})
    end

    test "offered again once supermall is on" do
      LiveEvents.override("supermall", :on)
      assert LiveEventGivers.offerable?(9829)
      assert {:new, 9829} in ClientActivation.dialog(@papa_phineas_illium, %{})
      assert {:new, 9830} in ClientActivation.dialog(@papa_phineas_thayd, %{})
    end
  end

  defp creatures_on(world) do
    LiveEvents.spawn_defs(world) |> Enum.map(& &1.creature_id)
  end
end
