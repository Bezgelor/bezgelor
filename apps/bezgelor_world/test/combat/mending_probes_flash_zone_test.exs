defmodule BezgelorWorld.Combat.MendingProbesFlashZoneTest do
  @moduledoc """
  GitHub #2911 (S38), in a real zone instance: a Medic with Mending Probes at its fourth tier presses it and then
  Flash. The probes come off the Medic as they do off an ally, and each gets the detonation's heal beside Flash's
  own. The rows are in `BezgelorWorld.Spell.MendingProbesFlashTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Zone.Instance

  # Spell4Base ids of the abilities, and the heals over time of the first and the fourth tier.
  @probes 25_530
  @flash 26_120
  @first_tier_hot 41_334
  @fourth_tier_hot 60_173
  # The Spell4 rank of the fourth tier.
  @fourth_tier 5

  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, _world_id} = start_zone()
    {:ok, zone: zone}
  end

  # A Medic with both abilities on the bar, Mending Probes at `rank`, and no critical or multi-hit chance.
  defp medic(zone, rank, position \\ @pos) do
    id = 5_000_000 + System.unique_integer([:positive])
    tiers = if rank > 1, do: %{@probes => rank}, else: %{}
    set = %{ActionSets.empty_set() | slots: %{0 => @probes, 1 => @flash}, tiers: tiers}

    :ok =
      Persistence.save(id, %{
        ActionSets.new_state()
        | sets: %{0 => set},
          bonus_power: 500,
          bonus_tier_points: 500
      })

    on_exit(fn -> Persistence.reset(id) end)

    guid = enter_player(zone, id, class: 4, level: 50, position: position, health: 1_000_000)
    eventually(fn -> zone_state(zone).player_info[guid][:spec] end)

    :ok =
      Instance.update_entity(
        zone,
        guid,
        &Map.put(&1, :properties, %{34 => 0.0, 102 => 0.0, 154 => 0.0})
      )

    guid
  end

  defp holds?(zone, guid, hot) do
    auras = Map.get(zone_state(zone).player_info[guid], :auras) || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == hot))
  end

  # The Medic presses Mending Probes and, before their first tick (2 s), Flash: what each of `units` gained.
  defp probes_then_flash(zone, [medic | _] = units, hot) do
    for {vital, amount} <- [{6, 1_000}, {15, 100_000}],
        do: Instance.change_vital(zone, medic, vital, amount)

    cast(zone, medic, @probes, medic, 1)

    eventually(
      fn -> Enum.all?(units, &holds?(zone, &1, hot)) end,
      5_000,
      "the probes were not put on"
    )

    # Past the global cooldown.
    collect(500)

    # A twentieth of the maximum health, which the class and level set (not the health it entered with).
    hurt = div(player(zone, medic).max_health, 20)
    for guid <- units, do: set_player_health(zone, guid, hurt)
    cast(zone, medic, @flash, medic, 2)

    # Natural regeneration gives less than this.
    eventually(
      fn -> player(zone, medic).health > hurt + 500 end,
      1_200,
      "Flash did not heal the Medic"
    )

    # The detonation follows Flash at once; the probes' first tick is still to come.
    collect(200)
    Map.new(units, &{&1, player(zone, &1).health - hurt})
  end

  test "Flash takes the fourth tier's probes off a Medic alone, and they heal the Medic", %{
    zone: zone
  } do
    medic = medic(zone, @fourth_tier)
    gained = probes_then_flash(zone, [medic], @fourth_tier_hot)
    refute holds?(zone, medic, @fourth_tier_hot), "Flash left the probes on the Medic"

    {other_zone, _} = start_zone()
    without = medic(other_zone, 1)
    flash_alone = probes_then_flash(other_zone, [without], @first_tier_hot)
    assert holds?(other_zone, without, @first_tier_hot), "the first tier's probes do not detonate"

    assert gained[medic] > flash_alone[without] + 300,
           "no detonation heal: #{gained[medic]} with the fourth tier, #{flash_alone[without]} without"
  end

  test "with an ally, the probes come off both and heal both alike", %{zone: zone} do
    medic = medic(zone, @fourth_tier)
    ally = medic(zone, 1, ahead(@pos, 0.0, 3.0))
    gained = probes_then_flash(zone, [medic, ally], @fourth_tier_hot)

    refute holds?(zone, medic, @fourth_tier_hot), "Flash left the probes on the Medic"
    refute holds?(zone, ally, @fourth_tier_hot), "Flash left the probes on the ally"
    # One detonation each: the same heals land on both, but for a regeneration step.
    assert_in_delta gained[medic], gained[ally], 200
  end
end
