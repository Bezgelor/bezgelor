defmodule BezgelorWorld.Spell.StimDroneMaxHealthTest do
  @moduledoc """
  Stim Drone (GitHub #2911): "Restore $(eff=86849.input0pct) health and grant a Boost to yourself. Boost: Increases your
  Maximum Health by $(eff=86849.input0pct)" (text 324048; 511251 to 511258 for the higher tiers). The Boost's row has the
  parameters of the heal's row beside it: a share of Assault Power and of Support Power, and 16.59 a level. Its
  dataBits02 is 1.0, no change.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.{CombatCase, DefensiveEffectsCase}

  alias BezgelorData.Store
  alias BezgelorDb.Schema.Character
  alias BezgelorProtocol.ServerMessages
  alias BezgelorWorld.Spell.PropertyModifiers
  alias BezgelorWorld.Zone.Instance

  @max_health 7
  @assault_rating 35
  @support_rating 36

  # {tier, spell, its Boost, the Boost's row, the share of each power}
  @tiers [
    {0, 39_565, 39_566, 86_849, 0.19},
    {1, 59_602, 59_610, 142_959, 0.22},
    {2, 59_603, 59_611, 142_961, 0.25},
    {3, 59_604, 59_612, 142_963, 0.28},
    {4, 59_605, 59_613, 142_965, 0.31},
    {5, 59_606, 59_614, 142_967, 0.34},
    {6, 59_607, 59_615, 142_969, 0.37},
    {7, 59_608, 59_616, 142_971, 0.40},
    {8, 59_609, 59_617, 142_973, 0.43}
  ]

  for {tier, spell, boost, row, share} <- @tiers do
    test "Tier #{tier} raises the Stalker's maximum health for its 10 s and heals into it" do
      {spell, boost, row} = {unquote(spell), unquote(boost), unquote(row)}
      {zone, _world} = start_zone()

      stalker =
        enter_player(zone, 6_200_000 + System.unique_integer([:positive]), class: 5, level: 50)

      set_ratings(zone, stalker, 4_000.0, 2_000.0)
      before = player(zone, stalker).max_health
      assert player(zone, stalker).health == before

      cast(zone, stalker, {:spell4, spell})

      assert eventually(fn -> Enum.any?(auras(zone, stalker), &(&1.effect_id == row)) end)
      assert [%{duration: 10_000}] = Enum.filter(auras(zone, stalker), &(&1.effect_id == row))

      # Assault Rating 4,000 is 1,000 power and Support Rating 2,000 is 500; 50 levels of 16.59 are 829.5.
      gain = unquote(share) * 1_500 + 829.5
      assert_in_delta player(zone, stalker).max_health - before, gain, 1.0

      # The heal lands 10 ms after the Boost, so a Stalker at full health gains health from it.
      assert eventually(fn -> player(zone, stalker).health > before end)

      expire_spell_auras(zone, stalker, boost)
      assert player(zone, stalker).max_health == before
      assert player(zone, stalker).health == before
    end
  end

  test "each part of the amount counts: Assault Power, Support Power and level" do
    for {_tier, _spell, _boost, row, share} <- @tiers do
      assert_in_delta gain(row, 0.0, 0.0, 50), 829.5, 0.001
      assert_in_delta gain(row, 4_000.0, 0.0, 50), 829.5 + share * 1_000, 0.001
      assert_in_delta gain(row, 0.0, 4_000.0, 50), 829.5 + share * 1_000, 0.001
      assert_in_delta gain(row, 0.0, 0.0, 20), 331.8, 0.001
    end
  end

  test "rows that are not the Boost keep their amounts" do
    # Healing Salve Tier 8 counts Support Power alone.
    assert gain(129_904, 4_000.0, 0.0, 50) == 0.0
    assert gain(129_904, 4_000.0, 2_000.0, 50) == 500.0

    # Red Alert, a maximum health row with a Support Power parameter that is not checked against its tooltip.
    assert gain(86_047, 4_000.0, 2_000.0, 50) == 0.0

    # The same columns in a row of another id.
    {:ok, row} = Store.get(:spell4_effects, 86_849)
    assert gain(%{row | id: 1}, 4_000.0, 2_000.0, 50) == 0.0

    # Tier 8's Armor row beside the Boost stays a percentage (12%).
    assert_in_delta gain(142_978, 4_000.0, 2_000.0, 50), 1_200.0, 0.01
  end

  # However the Boost ends, neither the raised maximum nor health above the Stalker's own maximum stays.
  describe "the end of Tier 8's Boost" do
    test "after its 10 s everyone is told the maximum, then the health" do
      {zone, _world} = start_zone()
      {id, stalker} = stalker(zone)
      watcher = id + 1
      enter_player(zone, watcher, level: 50)
      before = boosted(zone, stalker)
      flush_sent()

      eventually(fn -> boosts(zone, stalker) == [] end, 12_000, "the Boost never ended")
      assert %{max_health: ^before, health: ^before} = player(zone, stalker)

      for {who, opcode} <- [
            {id, :server_player_health_update},
            {watcher, :server_entity_health_update}
          ] do
        told = for {op, data} <- collect(300, who), do: {op, ServerMessages.decode(op, data)}

        maximum =
          Enum.find_index(told, fn
            {:server_entity_properties_update, %{unit_id: ^stalker, properties: p}} ->
              is_map_key(p, @max_health)

            _ ->
              false
          end)

        assert maximum, "#{who} was not told the maximum: #{inspect(told)}"
        {_, %{properties: %{@max_health => value}}} = Enum.at(told, maximum)
        assert trunc(value) == before

        assert Enum.any?(
                 Enum.drop(told, maximum),
                 &match?({^opcode, %{unit_id: ^stalker, health: ^before}}, &1)
               ),
               "#{who} was not told the health: #{inspect(told)}"
      end
    end

    test "a second drone during the first's 10 s takes its place, with its own amount" do
      {zone, _world} = start_zone()
      {_id, stalker} = stalker(zone)
      before = boosted(zone, stalker)
      [%{expires_at: first}] = boosts(zone, stalker)

      # Without power the second's amount is that of the level alone, less than the first's.
      put_player(zone, stalker, fn info ->
        caster = %{info.caster | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
        powerless = Map.merge(info.properties, %{@assault_rating => 0.0, @support_rating => 0.0})
        %{info | caster: caster, properties: powerless}
      end)

      Process.sleep(500)
      cast(zone, stalker, {:spell4, 59_609}, 0, 2)

      assert eventually(fn ->
               match?([%{expires_at: at}] when at > first, boosts(zone, stalker))
             end)

      assert %{max_health: max, health: health} = player(zone, stalker)
      assert_in_delta max - before, 829.5, 1.0
      assert health <= max

      expire_spell_auras(zone, stalker, 59_617)
      assert %{max_health: ^before, health: ^before} = player(zone, stalker)
    end

    test "death ends it, and the Stalker is revived with their own maximum" do
      {zone, _world} = start_zone()
      {_id, stalker} = stalker(zone)
      before = boosted(zone, stalker)

      assert {:ok, :killed} = Instance.death_admin(zone, stalker, :kill)
      assert boosts(zone, stalker) == []
      assert %{max_health: ^before, health: 0} = player(zone, stalker)

      assert {:ok, :revived} = Instance.death_admin(zone, stalker, :revive)
      assert %{max_health: ^before, health: ^before} = player(zone, stalker)
    end

    test "it does not go along to another zone, nor the health above the maximum" do
      {from, _world} = start_zone()
      {to, _world} = start_zone()
      {id, stalker} = stalker(from)
      before = boosted(from, stalker)
      character = zone_state(from).player_info[stalker].character

      assert {:ok, entity, spell_state, _spec} = Instance.transfer_out(from, stalker, :with_spec)
      # (The unit that leaves is the raised one; the next zone works its health out again.)
      assert entity.max_health > before
      assert spell_state.carried_buffs == []

      :ok = Instance.enter(to, entity, character, connection(id), %{}, nil, spell_state)
      assert_own_health(to, stalker, before)
    end

    test "nor is any of it there after a logout and a login" do
      {zone, _world} = start_zone()
      {id, stalker} = stalker(zone)
      before = boosted(zone, stalker)

      assert {:ok, _entity} = Instance.leave(zone, stalker)
      assert enter_player(zone, id, class: 5, level: 50) == stalker
      assert_own_health(zone, stalker, before)
    end

    test "nor after a login while the zone still holds the Stalker" do
      {zone, _world} = start_zone()
      {id, stalker} = stalker(zone)
      before = boosted(zone, stalker)

      assert enter_player(zone, id, class: 5, level: 50) == stalker
      assert_own_health(zone, stalker, before)
    end

    test "a character is stored without health, so no raised one can be" do
      assert [] = for(f <- Character.__schema__(:fields), Atom.to_string(f) =~ "health", do: f)
    end
  end

  # What the modifier of a row adds to a property of 10,000.
  defp gain(id, assault, support, level) when is_integer(id) do
    {:ok, row} = Store.get(:spell4_effects, id)
    gain(row, assault, support, level)
  end

  defp gain(row, assault, support, level) do
    caster = %{
      level: level,
      properties: %{@assault_rating => assault, @support_rating => support}
    }

    modifier = PropertyModifiers.from_effect(row, caster)
    property = modifier.property

    PropertyModifiers.apply(%{property => 10_000.0}, [%{modifier: modifier}], level)[property] -
      10_000.0
  end

  # The unit's ratings, and full health at the maximum its properties give it.
  defp set_ratings({world, instance}, guid, assault, support) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      state = put_in(state.player_info[guid].properties[@assault_rating], assault)
      state = put_in(state.player_info[guid].properties[@support_rating], support)
      health = trunc(state.player_info[guid].properties[@max_health])
      update_in(state.entities[guid], &%{&1 | health: health, max_health: health})
    end)
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})
  defp boosts(zone, guid), do: Enum.filter(auras(zone, guid), &(&1.effect_id == 142_973))

  defp stalker(zone) do
    id = 6_300_000 + 2 * System.unique_integer([:positive])
    {id, enter_player(zone, id, class: 5, level: 50)}
  end

  # Under Tier 8's Boost and healed above their own maximum, which it returns.
  defp boosted(zone, stalker) do
    set_ratings(zone, stalker, 4_000.0, 2_000.0)
    before = player(zone, stalker).max_health
    cast(zone, stalker, {:spell4, 59_609})
    assert eventually(fn -> player(zone, stalker).health > before end)
    assert_in_delta player(zone, stalker).max_health - before, 1_474.5, 1.0
    before
  end

  # Two zone ticks later too, when anything put on again would be there.
  defp assert_own_health(zone, stalker, own) do
    for wait <- [0, 500] do
      Process.sleep(wait)
      assert boosts(zone, stalker) == []
      assert %{max_health: ^own, health: ^own} = player(zone, stalker)
    end
  end

  defp put_player({world, instance}, guid, fun) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[guid], fun)
    end)
  end
end
