defmodule BezgelorWorld.Zone.SettlerEffectEndsTest do
  @moduledoc """
  The effect of a Settler improvement is for those who are near it: its display spell is cast on them when it
  is built and at every pulse (`BezgelorWorld.Path.Settler`), and an effect of it whose row names no duration
  holds from one cast to the next (`Settler.hold_ms/0`, `Spell.AuraEffects.bounded/2`).

  The tests make a pulse due, and an effect's end near, by setting those times in the zone's state: the pulse
  itself, the effect's refresh and its end are the zone's own.
  """
  use BezgelorWorld.ScriptCase

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.{Paths, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Path.{MemoryStore, Settler}
  alias BezgelorWorld.Spell.AuraEffects

  @moduletag :database

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  # Improvement groups and their display spells: two area effects, a station's button bar, one with an
  # AggroImmune row, and two whose effects have a duration of their own (3 minutes).
  @area_effect {1432, 27_380}
  @bonus {491, 36_468}
  @bar {1301, 31_308}
  @aggro_immune_group {696, 31_165}
  @timed_one {2401, 54_474}
  @timed_two {2135, 46_023}
  # The Grimvault's Bomber Probe Dispenser and the Pell of its Life Drain: the display spell is the button of the bar
  # their unit gives (its spell, its bar).
  @bomb {2308, 48_041}
  @life_drain {2357, 53_503}
  @bomb_whistle 48_635
  @life_drain_gift 53_510
  # What Summon Probe Bomber puts at the aimed point.
  @probe 50_051
  @aggro_immune 77
  @until_removed 0x2
  @no_duration 0xFFFF_FFFF

  @depot_at {4041.0, -728.0, -5424.0}
  @far {4541.0, -728.0, -5424.0}

  defmodule Driver do
    @moduledoc false
    use BezgelorWorld.Script, name: "SettlerEffectDriver"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal(:kill, guid, _ctx), do: [{:hurt, guid, 200_000_000, nil}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  describe "the rule" do
    test "an effect of an improvement's spell holds from one pulse to the next" do
      assert Settler.hold_ms() > Settler.buff_pulse_ms()

      rows =
        for spell <- display_spells(),
            spell not in [46_020, 46_311],
            {:ok, spell4} <- [Store.get(:spells, spell)],
            row <- Store.get_spell4_effects(spell),
            no_duration?(row, spell4),
            do: {spell4, row}

      assert length(rows) > 20

      for {spell4, row} <- rows do
        bounded = AuraEffects.bounded(row, spell4)

        if row.effectType == @aggro_immune,
          do: refute(AuraEffects.aggro_immune_row?(bounded), "#{spell4.id}"),
          else: assert(bounded.durationTime == Settler.hold_ms(), "#{spell4.id} row #{row.id}")
      end
    end

    test "an effect with a duration of its own keeps it" do
      rows =
        for spell <- display_spells(),
            {:ok, spell4} <- [Store.get(:spells, spell)],
            row <- Store.get_spell4_effects(spell),
            (Map.get(row, :durationTime) || 0) > 0,
            do: {spell4, row}

      assert rows != []
      for {spell4, row} <- rows, do: assert(AuraEffects.bounded(row, spell4) == row)
    end

    test "two single-use bars, which their own button takes away, and other spells stay as they were" do
      for spell <- [46_020, 46_311] do
        {:ok, spell4} = Store.get(:spells, spell)
        assert [_ | _] = rows = Store.get_spell4_effects(spell)
        for row <- rows, do: assert(AuraEffects.bounded(row, spell4) == row)
      end

      # Sprint's Daze (1316) lasts until removed and is no improvement's.
      refute Settler.held_spell?(1316)
      row = %{effectType: 14, flags: @until_removed, durationTime: 0}
      assert AuraEffects.bounded(row, %{id: 1316, duration: 0}) == row
    end
  end

  describe "in a zone" do
    test "an area effect holds while the player is near, and ends after they leave" do
      {zone, guid} = standing(@area_effect)

      for _ <- 1..3 do
        ends_in(zone, guid, @area_effect, 5_000)
        pulse(zone)
        longer? = fn -> (remaining(zone, guid, @area_effect) || 0) > Settler.buff_pulse_ms() end
        assert eventually(longer?, 5_000)
        assert Enum.count(auras(zone, guid), &(&1.spell4_id == 27_380)) == 1
      end

      Instance.player_moved(zone, guid, @far, nil)
      ends_in(zone, guid, @area_effect, 2_500)
      pulse(zone)
      assert eventually(fn -> remaining(zone, guid, @area_effect) == nil end, 6_000)
    end

    test "a station's bonus holds while the player is near, and ends after they leave" do
      {zone, guid} = standing(@bonus)
      assert_in_delta remaining(zone, guid, @bonus), Settler.hold_ms(), 5_000

      for _ <- 1..3 do
        ends_in(zone, guid, @bonus, 5_000)
        pulse(zone)
        longer? = fn -> (remaining(zone, guid, @bonus) || 0) > Settler.buff_pulse_ms() end
        assert eventually(longer?, 5_000)
        assert Enum.count(auras(zone, guid), &(&1.spell4_id == 36_468)) == 1
      end

      Instance.player_moved(zone, guid, @far, nil)
      ends_in(zone, guid, @bonus, 2_500)
      pulse(zone)
      assert eventually(fn -> remaining(zone, guid, @bonus) == nil end, 6_000)
    end

    test "it ends after the improvement does, though the player stays" do
      {zone, guid} = standing(@area_effect)
      {group, _} = @area_effect
      in_state(zone, &put_in(&1.path_hooks.settler.improvements[group].expires_at, now() - 1))
      assert eventually(fn -> Instance.path_summary(zone).improvements == [] end, 5_000)

      ends_in(zone, guid, @area_effect, 2_500)
      pulse(zone)
      assert eventually(fn -> remaining(zone, guid, @area_effect) == nil end, 6_000)
    end

    test "it ends with the player's death, and no pulse gives it to the dead" do
      {zone, guid} = standing(@area_effect)
      script(zone, :kill, guid)
      assert eventually(fn -> remaining(zone, guid, @area_effect) == nil end, 5_000)
      pulse(zone)
      Process.sleep(1_500)
      assert remaining(zone, guid, @area_effect) == nil
    end

    test "the next pulse sets the end of an effect that is already there, and a login clears it" do
      {zone, guid} = standing(@area_effect)
      clear_end(zone, guid, @area_effect)
      assert remaining(zone, guid, @area_effect) == :no_end
      pulse(zone)
      assert eventually(fn -> is_integer(remaining(zone, guid, @area_effect)) end, 5_000)

      Instance.player_moved(zone, guid, @far, nil)
      clear_end(zone, guid, @area_effect)
      id = character_id(zone, guid)
      {:ok, _} = Instance.leave(zone, guid)
      ^guid = enter(zone, connection(), id: id, position: @far)
      assert auras(zone, guid) |> Enum.all?(&(&1.spell4_id != 27_380))
    end

    test "a station's button bar works near it, and is gone with its buttons after the player leaves" do
      {zone, guid} = standing(@bar, :built)

      refute Enum.any?(auras(zone, guid), &Map.has_key?(&1, :action_bar)),
             "the build put up the bar"

      # The bar is the station's to give, to the player who uses it (`SettlerStructures.cast_by_use?/2`).
      {group, _} = @bar

      for unit <- structure(zone, group), do: Instance.activate_unit(zone, guid, unit)

      bar =
        eventually(fn -> Enum.find(auras(zone, guid), &Map.has_key?(&1, :action_bar)) end, 5_000)

      %{action_bar: %{shortcut_set: slot}} = bar
      button = %{set: slot, index: 0, target: guid, position: nil, client_cast_id: 1}
      assert Instance.bar_button(zone, guid, button) == :cast

      # The buff of the button has an end of its own, 20 minutes.
      assert eventually(fn -> (remaining(zone, guid, {1301, 31_310}) || 0) > 1_100_000 end, 5_000)

      Instance.player_moved(zone, guid, @far, nil)
      ends_in(zone, guid, @bar, 2_500)
      pulse(zone)
      assert eventually(fn -> remaining(zone, guid, @bar) == nil end, 6_000)
      assert Instance.bar_button(zone, guid, button) == :none
    end

    test "an attack the player aims is not cast on those near the depot, neither at the build nor at a pulse" do
      for {group, spell} = improvement <- [@bomb, @life_drain] do
        {zone, guid} = standing(improvement, :built)
        assert [_] = structure(zone, group)
        assert casts_of(spell, 1_500) == [], "#{spell} at the build"
        pulse(zone)
        assert casts_of(spell, 2_500) == [], "#{spell} at the pulse"
        assert creatures_of(zone, @probe, @depot_at, 40.0) == []
        assert auras(zone, guid) |> Enum.all?(&(not Map.has_key?(&1, :action_bar)))
      end
    end

    test "the dispenser and the Pell give a bar for 3 minutes to who uses them" do
      for {{group, _} = improvement, gift, set} <- [
            {@bomb, @bomb_whistle, 454},
            {@life_drain, @life_drain_gift, 467}
          ] do
        {zone, guid} = standing(improvement, :built)
        use_structure(zone, guid, group)
        assert eventually(fn -> remaining(zone, guid, {group, gift}) end, 5_000)
        assert_in_delta remaining(zone, guid, {group, gift}), 180_000, 5_000

        assert %{action_bar: %{set_id: ^set}} =
                 Enum.find(auras(zone, guid), &(&1.spell4_id == gift))
      end
    end

    test "the button of the dispenser's bar throws the bomb where the player aims" do
      {group, _} = @bomb
      {zone, guid} = standing(@bomb, :built)
      {x, y, z} = use_structure(zone, guid, group)

      bar =
        eventually(
          fn -> Enum.find(auras(zone, guid), &(&1.spell4_id == @bomb_whistle)) end,
          5_000
        )

      aimed = {x + 15.0, y, z}

      button = %{
        set: bar.action_bar.shortcut_set,
        index: 0,
        target: 0,
        position: aimed,
        client_cast_id: 1
      }

      assert Instance.bar_button(zone, guid, button) == :cast
      assert eventually(fn -> creatures_of(zone, @probe, aimed, 2.0) != [] end, 5_000)
      assert creatures_of(zone, @probe, {x, y, z}, 5.0) == []
    end

    test "an improvement's AggroImmune row is not taken in" do
      {zone, guid} = standing(@aggro_immune_group)
      refute Enum.any?(auras(zone, guid), &(Map.get(&1, :aggro_immune) == true))
    end

    test "a station's buff with a duration of its own keeps it, also after the player leaves" do
      # The first reaches who is near; the second is its station's to give (`SettlerStructures.cast_by_use?/2`).
      for {improvement, until} <- [{@timed_one, :effect}, {@timed_two, :built}] do
        {zone, guid} = standing(improvement, until)

        if until == :built do
          for unit <- structure(zone, elem(improvement, 0)), do: Instance.activate_unit(zone, guid, unit)
          assert eventually(fn -> remaining(zone, guid, improvement) end, 5_000)
        end

        assert_in_delta remaining(zone, guid, improvement), 180_000, 5_000
        Instance.player_moved(zone, guid, @far, nil)
        Process.sleep(1_000)
        assert_in_delta remaining(zone, guid, improvement), 180_000, 10_000
      end
    end
  end

  # -- helpers -------------------------------------------------------------------------

  defp display_spells do
    for row <- Paths.rows(:improvement), s = row.spell4IdDisplay || 0, s > 0, uniq: true, do: s
  end

  defp no_duration?(row, spell4),
    do:
      (Map.get(row, :durationTime) || 0) == 0 and
        Bitwise.band(Map.get(row, :flags) || 0, @until_removed) != 0 and
        (Map.get(spell4, :duration) || 0) in [0, @no_duration]

  # A Settler beside the depot of `group`, who has just built its first tier and has its effect (`:effect`), or
  # only the build (`:built`) for a station that gives its effect to the player who uses it.
  defp standing({group_id, _spell} = improvement, until \\ :effect) do
    {_account, character} = account_with_character(%{world_id: 426, world_zone_id: 35})
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    world_id = 963_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Driver, nil}])

    guid =
      enter(zone, connection(),
        id: character.id,
        position: @depot_at,
        character: [active_path: 1, world_zone_id: 35, name: character.name]
      )

    _ = collect_packets(300)

    group = Paths.row(:improvement_group, group_id)
    hub = Paths.row(:settler_hub, group.pathSettlerHubId)

    for {item, count} <- Settler.costs(hub, Settler.tier(group, 0)) do
      {:ok, model} = Inventory.create(Inventory.load(character.id), item, count, :path_reward)
      {:ok, _} = Inventory.commit(model)
    end

    script(zone, {:spawn, group.creature2IdDepot, @depot_at}, nil)
    depots = fn -> creatures_of(zone, group.creature2IdDepot, @depot_at, 5.0) end
    [depot | _] = eventually(depots, 3_000)
    Instance.activate_unit(zone, guid, depot.entity.guid)
    _ = await_packet(:server_path_settler_build_invoke, 60_000)
    Instance.path_mission(zone, guid, {:build_tier, group_id, 0})
    assert <<_::binary>> = data = await_packet(:server_path_settler_build_result, 60_000)
    assert {:ok, 0, _} = PacketReader.read_bits(PacketReader.new(data), 32)

    if until == :effect,
      do: assert(eventually(fn -> remaining(zone, guid, improvement) end, 5_000))

    {zone, guid}
  end

  defp character_id({world_id, instance_id}, guid),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id)).player_info[guid].character.id

  defp now, do: System.monotonic_time(:millisecond)

  defp script(zone, signal, data) do
    [%{id: id}] = for s <- script_list(zone), s.name == "SettlerEffectDriver", do: s
    Instance.scripts(zone, {:trigger, id, :on_signal, [signal, data]})
  end

  defp in_state({world_id, instance_id}, fun),
    do: :sys.replace_state(Instance.via_tuple(world_id, instance_id), fun)

  # The units the improvement put up.
  defp structure({world_id, instance_id}, group_id) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    state.path_hooks.settler.structures[group_id].guids
  end

  # The player goes to the improvement's one unit and uses it: where it stands.
  defp use_structure({world_id, instance_id} = zone, guid, group_id) do
    [unit] = structure(zone, group_id)
    %{entity: %{position: at}} = Instance.get_creature({world_id, instance_id}, unit)
    Instance.player_moved(zone, guid, at, nil)
    Instance.activate_unit(zone, guid, unit)
    at
  end

  # The casts of `spell` sent to the player within `ms`.
  defp casts_of(spell, ms) do
    for {:server_spell_start, data} <- collect_packets_for(ms),
        {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data)),
        {:ok, ^spell, _} <- [PacketReader.read_bits(reader, 18)],
        do: spell
  end

  defp pulse(zone), do: in_state(zone, &put_in(&1.path_hooks.settler.next_pulse, now() - 1))

  defp auras({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    Map.values(get_in(state, [Access.key(:player_info), guid, :auras]) || %{})
  end

  # The longest time left of the spell's effects on the player, `:no_end`, or nil without one.
  defp remaining(zone, guid, {_group, spell}) do
    case for a <- auras(zone, guid), a.spell4_id == spell, do: a.expires_at do
      [] -> nil
      ends -> if nil in ends, do: :no_end, else: Enum.max(ends) - now()
    end
  end

  defp ends_in(zone, guid, improvement, ms), do: set_end(zone, guid, improvement, now() + ms)
  defp clear_end(zone, guid, improvement), do: set_end(zone, guid, improvement, nil)

  defp set_end(zone, guid, {_group, spell}, at) do
    in_state(zone, fn state ->
      update_in(state.player_info[guid].auras, fn auras ->
        Map.new(auras, fn
          {id, %{spell4_id: ^spell} = aura} -> {id, %{aura | expires_at: at}}
          other -> other
        end)
      end)
    end)
  end
end
