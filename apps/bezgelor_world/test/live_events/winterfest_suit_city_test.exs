defmodule BezgelorWorld.LiveEvents.WinterfestSuitCityTest do
  @moduledoc """
  The power suit of Snowblower Stoppage (Quest2 10034 Dominion, Illium; 10035 Exile, Thayd) belongs to the city's quest
  and stays there (`BezgelorWorld.Scripts.SnowblowerSuitCity`, GitHub #3059): a wearer who leaves the city stands
  outside without it, and whoever comes back puts it on again and goes on with the jumpstarts ("Re-equip the Snowblower
  Power Suit ... if it's removed", QuestObjective 19133 and 21155).

  In a real Illium and Thayd, with the event's units and the scripts the server binds. A city takes minutes to
  load, so each is played once, from end to end.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [stop_zone: 1]

  @moduletag timeout: 600_000
  @load_timeout 300_000

  alias BezgelorCore.Entity
  alias BezgelorData.Terrain
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.SnowblowerSuitCity
  alias BezgelorWorld.Zone.PlayerQuests

  @snowblower 70_903
  # The slot the suit shows its bar in, and the button of that bar with the Static Charge.
  @bar_slot 0
  @charge_button 1

  # The quest, its city, the holder, the suit's stand and its spell; WorldZones of the city (the stand's, the
  # Snowblowers' and one more), and a place outside it with its WorldZone: Deradune beyond Illium, Whitevale beyond Thayd.
  @quests %{
    10_034 => %{
      world: 22,
      faction: 166,
      race: 35,
      suit: 70_902,
      spell: 80_397,
      steps: [19_131, 19_132, 19_133],
      at: {-3467.82, -883.451, -966.545},
      city: [2196, 2194, 4429, 2191],
      outside: {1753, {-3792.0, -966.5}}
    },
    10_035 => %{
      world: 51,
      faction: 167,
      race: 1,
      suit: 72_523,
      spell: 83_529,
      steps: [21_153, 21_154, 21_155],
      at: {3732.8, -838.483, -1630.93},
      city: [4408, 2554, 2545, 122],
      outside: {137, {3738.8, -1560.0}}
    }
  }

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)

    # A capital left over from an earlier test does not hear of the event set here.
    for %{world: world} <- Map.values(@quests), do: stop_zone(world)

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  for {quest_id, city} <- [{10_034, "Illium"}, {10_035, "Thayd"}] do
    test "#{city}: the suit comes off outside the city, and its wearer comes back for the sixth jumpstart" do
      quest_id = unquote(quest_id)
      q = Map.fetch!(@quests, quest_id)
      {outside, {out_x, out_z}} = q.outside

      character_id = holder(quest_id, [0, 5, 0])

      zone =
        start_zone(world_id: q.world, instance_id: 1, load_timeout: @load_timeout, scripts: nil)

      guid = enter(zone, connection(), player(character_id, q))

      stand = put_on(zone, guid, q)

      assert eventually(
               fn -> Enum.take(objectives(character_id, quest_id), 2) == [1, 5] end,
               5_000
             )

      # 1. All of the city is the suit's: its other districts too.
      for world_zone <- q.city do
        Instance.zone_entered(zone, guid, world_zone)
        collect_packets_for(2_000)
        assert wears?(zone, guid, q.spell), "the suit came off in WorldZone #{world_zone}"
      end

      # 2. Out and back in before they stand: they keep it.
      Instance.zone_entered(zone, guid, outside)
      Instance.zone_entered(zone, guid, hd(q.city))
      collect_packets_for(2_500)
      assert wears?(zone, guid, q.spell), "the suit came off in the city"

      # 3. Over the edge in the air: it stays on up there, and comes off on the ground.
      ground = Terrain.height_at(q.world, out_x, out_z) || elem(q.at, 1)
      flight = spawn_link(fn -> fly(zone, guid, {out_x, ground + 20.0, out_z}, 0) end)
      Instance.zone_entered(zone, guid, outside)
      collect_packets_for(4_000)
      assert wears?(zone, guid, q.spell), "the suit came off in the air"
      send(flight, {:land, self()})
      assert_receive :landed, 1_000

      # (nothing comes from the client, up there: no floor for that)
      collect_packets_for(2_500)
      assert wears?(zone, guid, q.spell), "the suit came off in the air, without a move"

      # Down, and a few steps on (where the terrain is not known, only a new place says that it is a floor).
      for step <- 0..4 do
        Instance.player_moved(zone, guid, {out_x + step, ground, out_z}, nil)
        collect_packets_for(600)
      end

      assert eventually(fn -> not wears?(zone, guid, q.spell) end, 5_000),
             "the suit is still on outside the city"

      assert press(zone, guid, 0) == :none, "the suit's bar is still shown"

      # The quest goes on as it was.
      assert state(character_id, quest_id) == 1
      assert objectives(character_id, quest_id) |> Enum.take(2) == [1, 5]

      # 4. Back in the city: the stand was never taken from their view, and gives the suit again.
      refute_received {:connection_message, {:hide_creature, ^stand}}
      Instance.zone_entered(zone, guid, hd(q.city))
      assert put_on(zone, guid, q) == stand
      refute_received {:connection_message, {:hide_creature, ^stand}}

      # 5. The sixth jumpstart, with the suit put on a second time.
      jumpstart(zone, guid, q)

      assert eventually(fn -> state(character_id, quest_id) == 2 end, 10_000),
             "the quest is not achieved: #{inspect(objectives(character_id, quest_id))}"

      assert eventually(fn -> not wears?(zone, guid, q.spell) end, 2_000)
      assert script_errors(zone) == []
    end

    test "#{city}: to another world, or through a login, no suit goes along" do
      quest_id = unquote(quest_id)
      q = Map.fetch!(@quests, quest_id)
      character_id = holder(quest_id, [1, 5, 0])

      # Empty worlds will do: the suit is cast on the player, with no stand to take it from.
      zone = start_zone(scripts: nil)
      guid = enter(zone, connection(), player(character_id, q))
      cast_suit(zone, guid, q)

      # A teleport, a recall, an instance or a house: the handoff to another zone.
      assert {:ok, _entity, carried, _spec} = Instance.transfer_out(zone, guid, :with_spec)
      assert carried.cooldown_auras == %{}
      other = start_zone(scripts: nil)
      ^guid = enter(other, connection(), player(character_id, q))
      refute wears?(other, guid, q.spell), "the suit went along to another world"

      # A logout and a login in the same place.
      cast_suit(other, guid, q)
      {:ok, _} = Instance.leave(other, guid)
      ^guid = enter(other, connection(), player(character_id, q))
      refute wears?(other, guid, q.spell), "the suit went along through a login"

      assert state(character_id, quest_id) == 1
      assert objectives(character_id, quest_id) |> Enum.take(2) == [1, 5]
    end

    test "#{city}: the suit's stand can be used again until the work is done" do
      %{suit: suit, faction: faction, steps: [equip, _, again]} =
        Map.fetch!(@quests, unquote(quest_id))

      key = {{suit, [0.0, 0.0, 0.0, 0]}, 300_000}

      info = fn state, objectives ->
        used =
          for step <- [equip, again], do: {step, elem(key, 0), System.system_time(:millisecond)}

        quest = %{
          id: unquote(quest_id),
          state: state,
          flags: 2,
          objectives: objectives,
          reset: nil,
          used_units: used
        }

        %{
          character: %{id: nil, level: 10, faction_id: faction},
          guid: 1,
          quests: QuestLog.new([quest])
        }
      end

      assert PlayerQuests.unit_recorded?(info.(1, [1, 5, 1]), key)
      assert PlayerQuests.unit_usable?(info.(1, [1, 5, 1]), suit, key)
      refute PlayerQuests.unit_usable?(info.(2, [1, 6, 1]), suit, key)
    end
  end

  # High over Illium's world, where only the height of the look before says anything.
  test "outside the city: a new place at the same height is a floor; the same place, or a taxi's seat, is not" do
    at = {-3792.0, 3_000.0, -966.5}

    look = fn last, standing, info ->
      info =
        Map.merge(
          %{character: %{id: nil, faction_id: 166}, auras: %{1 => %{spell4_id: 80_397}}},
          info
        )

      entity = %Entity{
        guid: 7,
        type: :player,
        name: "W",
        position: at,
        health: 10,
        max_health: 10
      }

      zone = %{player_info: %{7 => info}, entities: %{7 => entity}}
      ctx = %Context{z: zone, world_id: 22}
      SnowblowerSuitCity.on_timer({:outside, 7}, {last, standing}, ctx)
    end

    beside = {-3790.0, 3_000.2, -966.5}
    again = &[{:timer, {:outside, 7}, 500, {at, &1}}]

    assert look.(nil, 0, %{}) == again.(0)
    assert look.(beside, 0, %{}) == again.(1)
    assert look.(beside, 2, %{}) == [{:remove_aura, 7, 80_397}]
    assert look.(at, 2, %{}) == again.(2)
    assert look.({-3790.0, 2_996.0, -966.5}, 2, %{}) == again.(0)
    assert look.(beside, 2, %{taxi: %{creature_id: 1}}) == again.(0)
  end

  # A character that holds the quest with this progress.
  defp holder(quest_id, objectives) do
    character_id = 69_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(character_id)
    on_exit(fn -> MemoryStore.reset(character_id) end)

    MemoryStore.save_quest(character_id, %{
      id: quest_id,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    character_id
  end

  # (Healthy enough for whatever lives outside the city's walls.)
  defp player(character_id, q) do
    [
      id: character_id,
      position: q.at,
      health: 1_000_000,
      character: [level: 10, faction_id: q.faction, race: q.race]
    ]
  end

  # Up and down between `y` and 80 m over it, 4 m each 0.1 s, until told to land.
  defp fly(zone, guid, {x, y, z} = low, step) do
    Instance.player_moved(zone, guid, {x, y + 4.0 * min(step, 40 - step), z}, nil)

    receive do
      {:land, test} -> send(test, :landed)
    after
      100 -> fly(zone, guid, low, rem(step + 1, 40))
    end
  end

  # The suit from its stand, as a player takes it; returns the stand's unit.
  defp put_on(zone, guid, q) do
    {x, y, z} = q.at
    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
    [stand] = creatures_of(zone, q.suit, q.at, 2.0)
    # The suit's own cooldown is 3 s, and the global one it starts is longer.
    collect_packets_for(3_600)

    Instance.activate_unit(
      zone,
      guid,
      stand.entity.guid,
      :cast,
      System.unique_integer([:positive])
    )

    answer(zone, guid, q.spell)

    assert eventually(fn -> wears?(zone, guid, q.spell) end, 10_000), "the suit is not on"
    stand.entity.guid
  end

  defp cast_suit(zone, guid, q) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: q.spell,
      target_id: guid,
      user_initiated: false
    })

    answer(zone, guid, q.spell)
    assert eventually(fn -> wears?(zone, guid, q.spell) end, 10_000), "the suit is not on"
  end

  # The client's answer to the suit's window: started, then succeeded.
  defp answer(zone, guid, spell) do
    cast_id = await_cast_start(spell)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  defp await_cast_start(spell) do
    receive do
      {:sent, :server_spell_start, data, :ok} ->
        {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
        if spell4_id == spell, do: cast_id, else: await_cast_start(spell)

      {:sent, _op, _data, :ok} ->
        await_cast_start(spell)
    after
      5_000 -> flunk("no ServerSpellStart of Spell4 #{spell}")
    end
  end

  defp jumpstart(zone, guid, q) do
    [%{position: at} | _] =
      Enum.filter(LiveEvents.spawn_defs(q.world), &(&1.creature_id == @snowblower))

    [x, y, z] = Enum.map(at, &(&1 / 1))
    [snowblower | _] = creatures_of(zone, @snowblower, {x, y, z}, 2.0)
    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
    # The global cooldown the suit started.
    collect_packets_for(3_600)
    assert press(zone, guid, snowblower.entity.guid) == :cast, "the suit's bar is not shown"
  end

  # The Static Charge of the suit's bar, pressed at `target`.
  defp press(zone, guid, target) do
    Instance.bar_button(zone, guid, %{
      set: @bar_slot,
      index: @charge_button,
      target: target,
      position: nil,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp wears?(zone, guid, spell4_id) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone)
    auras = :sys.get_state(pid, 30_000).player_info[guid][:auras] || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == spell4_id))
  end

  defp quest(character_id, quest_id),
    do: get_in(MemoryStore.dump(character_id), [:quests, quest_id]) || %{}

  defp objectives(character_id, quest_id), do: quest(character_id, quest_id)[:objectives] || []
  defp state(character_id, quest_id), do: quest(character_id, quest_id)[:state]
end
