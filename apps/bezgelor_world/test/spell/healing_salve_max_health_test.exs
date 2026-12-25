defmodule BezgelorWorld.Spell.HealingSalveMaxHealthTest do
  @moduledoc """
  Healing Salve's Tier 8: "Increases Maximum Health by $(eff=129904.input0pct)" (text 508690). input0 is the row's first
  parameter, of type 13 (Support Power) and value 1.0, which the client prints as a share of that stat: the bonus is
  100% of the caster's Support Power, not a multiplier (the row's dataBits02 is 1.0, no change).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.{CombatCase, DefensiveEffectsCase}

  alias BezgelorData.Store
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.PropertyModifiers
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @origin {1_000.0, 10.0, 1_000.0}
  @max_health 7
  @support_rating 36

  # The displayed Tier 8 is row index 9, Tier 7 row index 8.
  for {name, spell, aura, row, heal} <- [
        {"normal", 49_593, 49_611, 129_904, 49_602},
        {"surged", 49_638, 49_620, 129_905, 49_629}
      ] do
    test "Tier 8 #{name} Healing Salve raises maximum health by the caster's Support Power until it ends" do
      aura = unquote(aura)
      {zone, healer, ally} = actors()
      before = for guid <- [healer, ally], do: player(zone, guid).max_health

      cast(zone, healer, {:spell4, unquote(spell)}, healer)

      for guid <- [healer, ally],
          do:
            assert(
              eventually(fn -> Enum.any?(auras(zone, guid), &(&1.effect_id == unquote(row))) end)
            )

      # Support Rating 1,000 is 250 Support Power. The ally's own 4,000 (1,000 power) does not count.
      assert for(guid <- [healer, ally], do: player(zone, guid).max_health) ==
               Enum.map(before, &(&1 + 250))

      # The salve's own heal, when its holder is hit, fills up to the raised maximum.
      assert salve_heal(zone, healer, hd(before), unquote(heal)) in 150..260
      assert eventually(fn -> player(zone, healer).health == hd(before) + 250 end)

      for guid <- [healer, ally], do: expire_spell_auras(zone, guid, aura)
      assert for(guid <- [healer, ally], do: player(zone, guid).max_health) == before
      assert player(zone, healer).health == hd(before)
    end
  end

  for {name, spell, aura, heal} <- [
        {"normal", 49_592, 49_610, 49_601},
        {"surged", 49_637, 49_619, 49_628}
      ] do
    test "Tier 7 #{name} Healing Salve leaves maximum health alone" do
      {zone, healer, _ally} = actors()
      before = player(zone, healer).max_health

      cast(zone, healer, {:spell4, unquote(spell)}, healer)

      assert eventually(fn ->
               Enum.any?(auras(zone, healer), &(&1.spell4_id == unquote(aura)))
             end)

      assert player(zone, healer).max_health == before

      # There is no room above the hit, so the same heal restores no more than it.
      assert salve_heal(zone, healer, before, unquote(heal)) in 0..10
      assert eventually(fn -> player(zone, healer).health == before end)
    end
  end

  test "the two rows add Support Power, and other rows with the parameter stay as they were" do
    amount = fn id, rating ->
      {:ok, row} = Store.get(:spell4_effects, id)
      modifier = PropertyModifiers.from_effect(row, %{properties: %{@support_rating => rating}})
      property = modifier.property
      PropertyModifiers.apply(%{property => 10_000.0}, [%{modifier: modifier}], 50)[property]
    end

    for id <- [129_904, 129_905] do
      assert amount.(id, 1_000.0) == 10_250.0
      assert amount.(id, 0.0) == 10_000.0
    end

    # Stim Drone (Assault Power, Support Power and level) and Red Alert, maximum health rows of other spells.
    for id <- [86_849, 86_047], do: assert(amount.(id, 1_000.0) == 10_000.0)
  end

  defp actors do
    {zone, _world} = start_zone()
    id = 6_100_000 + System.unique_integer([:positive])
    healer = enter_player(zone, id, class: 7, level: 50, position: @origin)
    ally = enter_player(zone, id + 1, class: 1, level: 50, position: ahead(@origin, 0.0, 3.0))
    eventually(fn -> zone_state(zone).player_info[ally] end)
    group_up(id, id + 1)
    set_rating(zone, healer, 1_000.0)
    set_rating(zone, ally, 4_000.0)
    {zone, healer, ally}
  end

  # The unit's Support Rating, and the health its properties give it.
  defp set_rating(zone, guid, rating) do
    {world, instance} = zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      state = put_in(state.player_info[guid].properties[@support_rating], rating)
      health = trunc(state.player_info[guid].properties[@max_health])
      update_in(state.entities[guid], &%{&1 | health: health, max_health: health})
    end)
  end

  defp group_up(a, b) do
    Groups.request(:invite, [a, "Fighter#{b}", System.monotonic_time(:millisecond)])
    Groups.sync()
    group = Groups.group_id(a)
    Groups.request(:invite_response, [b, group, true])
    Groups.sync()

    on_exit(fn ->
      Groups.request(:leave, [a, group, true])
      Groups.sync()
    end)
  end

  # The health that the salve's heal `spell4_id` restores when a hit of 10 lands on its holder at `health`. A little
  # may have regenerated in between (1/200 of the maximum every 250 ms).
  defp salve_heal(zone, guid, health, spell4_id) do
    rows = for row <- Store.get_spell4_effects(spell4_id), do: row.id
    attacker = passive_attacker(zone)
    flush_sent()
    set_player_health(zone, guid, health)
    fixed_hit(zone, attacker, guid, 1, 10)
    eventually(fn -> healed(guid, rows) end)
  end

  defp healed(guid, rows) do
    receive do
      {:sent, _id, :server_spell_go, payload} ->
        heals =
          for %{unit_id: ^guid, effects: effects} <- SpellPacketDecode.go(payload).targets,
              %{spell4_effect_id: row, damage: %{adjusted: heal}} <- effects,
              row in rows,
              do: heal

        List.first(heals) || healed(guid, rows)
    after
      0 -> nil
    end
  end

  defp auras(zone, guid), do: Map.values(zone_state(zone).player_info[guid][:auras] || %{})
end
