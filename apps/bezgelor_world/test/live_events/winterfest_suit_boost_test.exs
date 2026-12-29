defmodule BezgelorWorld.LiveEvents.WinterfestSuitBoostTest do
  @moduledoc """
  The Jet Boost of Snowblower Stoppage's power suits (GitHub #322): 80396 in Illium (bar 1639) and 83530 in Thayd
  (bar 1646). Its rows ask for a trigger volume and the zone it lies in, Legion's Way (2194) or Fortune's Ground (2554);
  the server reads the volume as that zone (docs/design/designed-values.md, "The boost of Snowblower Stoppage's suits").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SnowblowerBoostZone
  alias BezgelorWorld.Spell.{Caster, Prerequisite}
  alias BezgelorWorld.Zone.FallDamage

  @forced_move 0x03
  @ravel_signal 0x51
  @in_flight_zone 83_882

  # The height of the floor the player boosts from, and the boost's arc over it.
  @floor 34.0
  @arc 25.0

  # Per city: the boost, the suit's own spell, the conditions for being inside and outside the volume, the zones that
  # count as inside, and those that do not (the city, the district where the suit stands, the other city's boost zone);
  # what the quest's first step counts (QuestObjectiveType and data: the suit put on).
  @illium %{
    boost: 80_396,
    suit: 80_397,
    bar: 1_639,
    faction: 166,
    quest: 10_034,
    equip: {12, 70_902},
    in: 37_943,
    out: 37_925,
    inside: [2_194, 4_403, 4_429],
    outside: [2_191, 2_196, 2_554]
  }
  @thayd %{
    boost: 83_530,
    suit: 83_529,
    bar: 1_646,
    faction: 167,
    quest: 10_035,
    equip: {12, 72_523},
    in: 39_804,
    out: 39_805,
    inside: [2_554],
    outside: [122, 4_408, 2_194]
  }
  @cities [@illium, @thayd]

  defp at(zone), do: %{world_zone_id: zone}

  describe "the volume is read as the zone named beside it" do
    test "inside and outside, in both cities, the zones inside the boost zone too" do
      for city <- @cities do
        for zone <- city.inside do
          assert Prerequisite.met?(city.in, at(zone)), "#{city.in} in #{zone}"
          refute Prerequisite.met?(city.out, at(zone)), "#{city.out} in #{zone}"
        end

        for zone <- city.outside do
          refute Prerequisite.met?(city.in, at(zone)), "#{city.in} in #{zone}"
          assert Prerequisite.met?(city.out, at(zone)), "#{city.out} in #{zone}"
        end
      end
    end

    test "with no zone known neither holds" do
      for city <- @cities, id <- [city.in, city.out], do: refute(Prerequisite.met?(id, %{}))
    end

    test "the volume's own condition takes the comparison, not only the zone's" do
      assert {:ok, _, [{{27, 1, 0, 8_222}, true}, {{26, 1, 0, 2_194}, true}]} =
               Prerequisite.trace(37_943, at(4_403))

      assert {:ok, _, [{{27, 2, 0, 8_222}, false}, {{26, 2, 0, 2_194}, false}]} =
               Prerequisite.trace(37_925, at(4_403))

      assert {:ok, _, [{{27, 2, 0, 8_457}, true}, {{26, 2, 0, 2_554}, true}]} =
               Prerequisite.trace(39_805, at(4_408))
    end

    # The Jet Boosts of Grimvault (79999) and Arcterra (83422) name a volume and no zone.
    test "a volume with no zone beside it is undecided, as before" do
      for id <- [37_498, 37_497, 40_098] do
        assert {:ok, _, [{{27, _, 0, _}, :unhandled}]} = Prerequisite.trace(id, at(2_194))
      end

      refute 27 in Prerequisite.handled_types()
    end
  end

  # The types of the boost's rows that reach the player who casts it on itself in `zone`.
  defp landed(boost, zone) do
    {:ok, spell4} = Store.get(:spells, boost)

    player = %{
      guid: 7,
      type: :player,
      faction: 167,
      level: 50,
      reputation: %{},
      auras: [],
      properties: %{},
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      world_zone_id: zone
    }

    target = %{flags: 0x03, unit: player, effects: []}

    {[%{effects: effects}], _actions, _proxies} =
      Enum.reduce(Store.get_spell4_effects(boost), {[target], [], []}, fn row, acc ->
        Caster.run_effect(row, spell4, player, acc, %{effect_id: fn -> 1 end}, %{})
      end)

    for %{entry: row} <- effects, do: row.effectType
  end

  test "the boost throws the player up inside, and only sends its signal outside" do
    for city <- @cities do
      for zone <- city.inside do
        types = landed(city.boost, zone)
        assert @forced_move in types, "#{city.boost} in #{zone}"
        refute @ravel_signal in types
      end

      for zone <- city.outside do
        types = landed(city.boost, zone)
        refute @forced_move in types, "#{city.boost} in #{zone}"
        assert @ravel_signal in types
      end
    end
  end

  # -- in a zone --------------------------------------------------------------------------------

  defp held?(zone, guid, spell),
    do: Enum.any?(Instance.spell_state(zone, guid)[:auras] || [], &(&1.spell4_id == spell))

  defp buff?(zone, guid), do: held?(zone, guid, @in_flight_zone)

  defp start_city, do: start_zone(scripts: [{:map, :all, SnowblowerBoostZone, nil}])

  # A player with the quest at `objectives`, in WorldZone `world_zone`: its character id and guid.
  defp player_with(zone, city, objectives, world_zone) do
    id = 68_100_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: city.quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    {id, log_in(zone, city, id, world_zone)}
  end

  # A login: the client reports the zone it is in once it is in the world.
  defp log_in(zone, city, id, world_zone) do
    guid =
      enter(zone, connection(),
        id: id,
        character: [level: 10, faction_id: city.faction, world_zone_id: world_zone]
      )

    Instance.zone_entered(zone, guid, world_zone)
    guid
  end

  # Waits until the zone has looked at its players again: another player, who is due the buff, has it.
  defp looked_again(zone, city) do
    {_id, other} = player_with(zone, city, [1, 0, 0], hd(city.inside))
    assert eventually(fn -> buff?(zone, other) end, 3_000), "the control player has no buff"
    :ok = Instance.leave_status(zone, other) |> elem(0)
  end

  # The bar slot the suit's bar `bar` was shown in (ServerShowActionBar: slot 4 bits, ActionBarShortcutSet 14).
  defp bar_slot(bar) do
    {:ok, slot, r} =
      PacketReader.read_bits(PacketReader.new(await_packet(:server_show_action_bar)), 4)

    {:ok, set, _r} = PacketReader.read_bits(r, 14)
    if set == bar, do: slot, else: bar_slot(bar)
  end

  # The suit put on: its spell waits for the client's own window (3 started, 1 succeeded). Returns its bar's slot.
  defp suit_up(zone, guid, city) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: city.suit,
      target_id: guid,
      user_initiated: false
    })

    {:ok, cast_id, _r} = PacketReader.read_uint32(PacketReader.new(await_spell_start(city.suit)))
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    slot = bar_slot(city.bar)
    assert eventually(fn -> held?(zone, guid, city.suit) end, 3_000), "the suit is not on"
    slot
  end

  defp press(zone, guid, slot, cast_id),
    do:
      Instance.bar_button(zone, guid, %{
        set: slot,
        index: 0,
        target: guid,
        position: nil,
        client_cast_id: cast_id
      })

  defp boost(zone, guid, city, slot) do
    assert eventually(fn -> buff?(zone, guid) end, 3_000), "no buff in the boost zone"
    assert press(zone, guid, slot, 11) == :cast
    # (the boost's flames, a Fluff of 1 s under the same condition as its jump)
    assert eventually(fn -> held?(zone, guid, city.boost) end, 900),
           "#{city.boost} did not land"
  end

  test "the boost zone's buff comes on walking in, while the jumpstarts are open, and goes on walking out" do
    for city <- @cities do
      [boost_zone | _] = city.inside
      [_, suit_place | _] = city.outside
      zone = start_city()
      {_id, guid} = player_with(zone, city, [1, 0, 0], suit_place)
      looked_again(zone, city)
      refute buff?(zone, guid)

      Instance.zone_entered(zone, guid, boost_zone)
      assert eventually(fn -> buff?(zone, guid) end, 3_000), "none in #{boost_zone}"

      Instance.zone_entered(zone, guid, suit_place)

      assert eventually(fn -> not buff?(zone, guid) end, 3_000), "still on in #{suit_place}"
      assert script_errors(zone) == []
    end
  end

  test "without the jumpstart step there is no buff" do
    for city <- @cities, objectives <- [[0, 0, 0], [1, 6, 0]] do
      zone = start_city()
      {_id, guid} = player_with(zone, city, objectives, hd(city.inside))
      looked_again(zone, city)
      refute buff?(zone, guid), "#{city.quest} at #{inspect(objectives)}"
      assert script_errors(zone) == []
    end
  end

  describe "the buff is on whenever the player is in the zone with the jumpstarts open" do
    test "after a login inside the zone" do
      for city <- @cities do
        zone = start_city()
        {id, guid} = player_with(zone, city, [1, 0, 0], hd(city.inside))
        assert eventually(fn -> buff?(zone, guid) end, 3_000)

        assert {:ok, _entity, _airborne} = Instance.leave_status(zone, guid)
        guid = log_in(zone, city, id, hd(city.inside))
        assert eventually(fn -> buff?(zone, guid) end, 3_000), "none after the next login"
        assert script_errors(zone) == []
      end
    end

    test "after a death and a resurrection inside the zone" do
      for city <- @cities do
        zone = start_city()
        {_id, guid} = player_with(zone, city, [1, 0, 0], hd(city.inside))
        assert eventually(fn -> buff?(zone, guid) end, 3_000)

        assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
        looked_again(zone, city)
        assert {:ok, :revived} = Instance.death_admin(zone, guid, :revive)
        assert eventually(fn -> buff?(zone, guid) end, 3_000)
        assert script_errors(zone) == []
      end
    end

    test "after a death and the way back from outside" do
      for city <- @cities do
        [_, suit_place | _] = city.outside
        zone = start_city()
        {_id, guid} = player_with(zone, city, [1, 0, 0], hd(city.inside))
        assert eventually(fn -> buff?(zone, guid) end, 3_000)

        assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
        Instance.zone_entered(zone, guid, suit_place)
        assert eventually(fn -> not buff?(zone, guid) end, 3_000)
        assert {:ok, :revived} = Instance.death_admin(zone, guid, :revive)
        looked_again(zone, city)
        refute buff?(zone, guid)

        Instance.zone_entered(zone, guid, hd(city.inside))
        assert eventually(fn -> buff?(zone, guid) end, 3_000)
        assert script_errors(zone) == []
      end
    end

    test "after a teleport into the zone" do
      for city <- @cities do
        [_, suit_place | _] = city.outside
        zone = start_city()
        {_id, guid} = player_with(zone, city, [1, 0, 0], suit_place)

        Instance.player_relocated(zone, guid, {300.0, 0.0, 300.0}, nil)
        Instance.zone_entered(zone, guid, hd(city.inside))
        assert eventually(fn -> buff?(zone, guid) end, 3_000)
        assert script_errors(zone) == []
      end
    end

    test "when the step opens while the player already stands in the zone" do
      for %{equip: {type, data}} = city <- @cities do
        zone = start_city()
        {_id, guid} = player_with(zone, city, [0, 0, 0], hd(city.inside))
        looked_again(zone, city)
        refute buff?(zone, guid)

        Instance.quest_objective(zone, guid, type, data)
        assert eventually(fn -> buff?(zone, guid) end, 3_000)
        assert script_errors(zone) == []
      end
    end
  end

  test "the suit's first button boosts inside the zone, in both cities" do
    for city <- @cities do
      zone = start_city()
      {_id, guid} = player_with(zone, city, [1, 0, 0], hd(city.inside))
      slot = suit_up(zone, guid, city)
      boost(zone, guid, city, slot)
      assert script_errors(zone) == []
    end
  end

  # -- the flight -------------------------------------------------------------------------------

  # A player at the top of a boost.
  defp at_the_top(city) do
    zone = start_city()
    {_id, guid} = player_with(zone, city, [1, 0, 0], hd(city.inside))
    slot = suit_up(zone, guid, city)
    # (a step along the floor: it stands there)
    Instance.player_moved(zone, guid, {-1.0, @floor, 0.0}, nil)
    Instance.player_moved(zone, guid, {0.0, @floor, 0.0}, nil)
    boost(zone, guid, city, slot)

    # (up in steps that shorten, as an arc's do: the last is as small as a walk's)
    for {height, ahead} <- [{10.0, 2.0}, {18.0, 4.0}, {23.0, 6.0}, {24.8, 8.0}, {@arc, 10.0}],
        do: Instance.player_moved(zone, guid, {0.0, @floor + height, ahead}, nil)

    {zone, guid}
  end

  # The place in the air is not the character's place: it comes back where it last stood.
  test "a character whose connection is lost at the top is stored where it boosted from" do
    for city <- @cities do
      {zone, guid} = at_the_top(city)
      assert {:ok, _entity, %{position: stood}} = Instance.leave_status(zone, guid)
      assert stood == {0.0, @floor, 0.0}
      assert script_errors(zone) == []
    end
  end

  # Player `guid` of `state` down from `{x, top, z}` to the floor's height: gravity 32, a position every 100 ms.
  defp come_down(state, guid, {x, top, z}, now) do
    Enum.reduce(1..ceil(:math.sqrt(@arc / 16) * 10), state, fn i, state ->
      y = max(top - 16 * i * i / 100, @floor)
      FallDamage.moved(state, guid, {x, y, z}, now + i * 100, fn _, _ -> @floor end)
    end)
  end

  test "the flight ends without damage" do
    before = Application.fetch_env(:bezgelor_world, :fall_damage)
    Application.put_env(:bezgelor_world, :fall_damage, :on)

    on_exit(fn ->
      case before do
        {:ok, mode} -> Application.put_env(:bezgelor_world, :fall_damage, mode)
        :error -> Application.delete_env(:bezgelor_world, :fall_damage)
      end
    end)

    # The same way down with no flight before it counts.
    top = {0.0, @floor + @arc, 0.0}
    plain = %Entity{guid: 7, type: :player, health: 1_000, max_health: 1_000}

    state =
      %{zone_id: 51, entities: %{7 => plain}, player_info: %{7 => %{auras: %{}}}}
      |> FallDamage.moved(7, top, 0, fn _, _ -> @floor end)
      |> come_down(7, top, 0)

    assert state.entities[7].health < 1_000

    for city <- @cities do
      {{world_id, instance_id} = zone, guid} = at_the_top(city)
      state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
      top = state.entities[guid].position
      down = come_down(state, guid, top, System.monotonic_time(:millisecond))

      assert down.entities[guid].health == down.entities[guid].max_health
      assert script_errors(zone) == []
    end
  end
end
