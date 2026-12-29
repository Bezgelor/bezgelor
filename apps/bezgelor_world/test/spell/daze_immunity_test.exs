defmodule BezgelorWorld.Spell.DazeImmunityTest do
  @moduledoc """
  The passive Daze immunity of the AMPs Unyielding (Warrior, EldanAugmentation 109, augment Spell4
  59215) and Balanced (Stalker, 836, augment 59346): a foe's Daze (CCState 23) does not land on
  the holder, in a real zone instance.

  Each augment's only row is a Fluff, so the immunity is in the spell's group: both are in
  Spell4Group 338, and Sprint's own Daze proc (Spell4Effects 89378, dataBits06) fires only at a
  unit with no spell of that group (Prerequisite 28239: type 129, NotEqual, 338).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  # "Generic - Daze - Sprint": CCStateSet 23 for 2 s on its primary target.
  @daze_spell 40_364
  @daze 23
  # A Stun (0) of 4 s and a Root (2) of 3 s on the primary target.
  @stun_spell 15_174
  @stun 0
  @root_spell 2_109
  @root 2
  @sprint_daze_condition 28_239
  @steadfast 83_533

  @unyielding {109, 1}
  @balanced {836, 5}

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp fighters(ctx, id, class) do
    player =
      enter_player(ctx.zone, id, class: class, level: 50, position: @pos, health: 1_000_000)

    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 50)
    {player, foe}
  end

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  # The zone message `Zone.SpecHooks` sends when an AMP is taken or given back.
  defp spec(ctx, player, remove, cast),
    do: send(zone_pid(ctx.zone), {:spec_auras, player, remove, cast})

  defp augment(amp) do
    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    augment
  end

  defp take(ctx, player, amp) do
    augment = augment(amp)
    spec(ctx, player, [], [augment])

    eventually(
      fn -> has?(ctx, player, augment) end,
      5_000,
      "AMP #{amp}'s augment #{augment} never went on"
    )
  end

  defp auras(ctx, player),
    do: Map.values(Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{})

  defp has?(ctx, player, spell4_id),
    do: Enum.any?(auras(ctx, player), &(&1.spell4_id == spell4_id))

  defp state?(ctx, player, spell4_id, cc),
    do:
      Enum.any?(auras(ctx, player), &(&1.spell4_id == spell4_id and Map.get(&1, :cc_state) == cc))

  defp foe_casts(ctx, foe, player, spell4_id) do
    send(
      zone_pid(ctx.zone),
      {:creature_delayed_cast, foe,
       %{spell4_id: spell4_id, target_id: player, user_initiated: false}}
    )
  end

  # The Daze spell's other lasting row (Endurance regeneration, 2 s) lands beside the state, so its
  # aura says that the cast reached the player.
  defp daze_cast_lands(ctx, foe, player) do
    foe_casts(ctx, foe, player, @daze_spell)

    eventually(
      fn -> has?(ctx, player, @daze_spell) end,
      3_000,
      "the foe's Daze spell never reached the player"
    )
  end

  for {name, {amp, class}} <- [{"Unyielding", @unyielding}, {"Balanced", @balanced}] do
    test "#{name}: a foe's Daze does not land while the AMP is on, and lands once it is given back",
         ctx do
      {player, foe} = fighters(ctx, unquote(amp), unquote(class))
      take(ctx, player, unquote(amp))

      daze_cast_lands(ctx, foe, player)
      refute state?(ctx, player, @daze_spell, @daze), "Dazed with #{unquote(name)} on"

      eventually(
        fn -> not has?(ctx, player, @daze_spell) end,
        5_000,
        "the first cast's auras never ended"
      )

      augment = augment(unquote(amp))
      spec(ctx, player, [augment], [])
      eventually(fn -> not has?(ctx, player, augment) end, 3_000, "the augment stayed on")

      daze_cast_lands(ctx, foe, player)

      assert state?(ctx, player, @daze_spell, @daze),
             "no Daze after #{unquote(name)} was given back"
    end

    test "#{name}: a Stun and a Root still land", ctx do
      {player, foe} = fighters(ctx, 1_000 + unquote(amp), unquote(class))
      take(ctx, player, unquote(amp))

      # Cast times of 3 s and 2 s.
      foe_casts(ctx, foe, player, @stun_spell)

      eventually(
        fn -> state?(ctx, player, @stun_spell, @stun) end,
        8_000,
        "the Stun did not land"
      )

      foe_casts(ctx, foe, player, @root_spell)

      eventually(
        fn -> state?(ctx, player, @root_spell, @root) end,
        8_000,
        "the Root did not land"
      )
    end
  end

  # Text 695602: "Dashing grants immunity to Daze for $(eff=220801.durationMS)s", a row of 83533.
  test "the Steadfast rune's buff, of the same group, keeps Daze off for its 3 s only", ctx do
    {player, foe} = fighters(ctx, 4, 1)
    spec(ctx, player, [], [@steadfast])
    eventually(fn -> has?(ctx, player, @steadfast) end, 3_000, "Steadfast's buff never went on")

    daze_cast_lands(ctx, foe, player)
    refute state?(ctx, player, @daze_spell, @daze), "Dazed under Steadfast's buff"

    eventually(
      fn -> not has?(ctx, player, @steadfast) and not has?(ctx, player, @daze_spell) end,
      8_000,
      "the timed buffs never ended"
    )

    daze_cast_lands(ctx, foe, player)
    assert state?(ctx, player, @daze_spell, @daze), "no Daze after Steadfast's buff ended"
  end

  test "without either AMP, or with another AMP, a foe's Daze lands", ctx do
    {player, foe} = fighters(ctx, 3, 1)
    # Fortitude (59166), a Warrior AMP outside the group.
    spec(ctx, player, [], [59_166])
    eventually(fn -> has?(ctx, player, 59_166) end, 5_000, "Fortitude never went on")

    daze_cast_lands(ctx, foe, player)
    assert state?(ctx, player, @daze_spell, @daze), "no Daze on a player with no immunity"
  end

  test "the client's own condition on Sprint's Daze names the same group" do
    sprint_proc = Enum.find(Store.get_spell4_effects(1_316), &(&1.id == 89_378))
    assert %{dataBits01: @daze_spell, dataBits06: @sprint_daze_condition} = sprint_proc

    assert Prerequisite.met?(@sprint_daze_condition, %{type: :player, auras: []})

    for {amp, _class} <- [@unyielding, @balanced] do
      refute Prerequisite.met?(@sprint_daze_condition, %{type: :player, auras: [augment(amp)]})
    end
  end
end
