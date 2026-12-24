defmodule BezgelorWorld.Combat.AmpCastProcsTest do
  @moduledoc """
  AMPs that act when the player uses an ability (Proc trigger 10, `Spell.Procs` `@cast_amps`), in a
  real zone instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it, the
  player casts a spell of the row's group, and the AMP's buff lands. Each row names its spell group
  (dataBits07 2, dataBits08): a spell outside it sets nothing off.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @spellslinger 7

  # Surge Damage (AMP 172): augment 56580, row 178322 casts its Empower 70345 for a spell of group
  # 488 (the Spell Surged versions), once per 250 ms ("Using a Spell Surged ability grants an Empower").
  @surge_damage 172
  @surge_empower 70_345
  # Piercing Shots (AMP 203): augment 57253, row 208042 casts 40903 for group 488; its effect 96025
  # adds 0.04 Armor Pierce (property 122) per stack ("4% per stack. Stacks 3 times").
  @piercing_shots 203
  @piercing_empower 40_903
  # Holy Roller (AMP 231): augment 61351, row 149373 casts 61352 for group 584 (the Support Abilities), once
  # per 1000 ms: "Using a Support Ability grants 1 stack of an Empower" (at most 7, 10 s).
  @holy_roller 231
  @holy_empower 61_352
  # Runic Healing: one cast in four phases, 500 ms apart (SpellPhase).
  @runic_healing 38_507
  # Charged Shot's Surge C2 stage (group 488) and Gate (group 515, not 488).
  @surged_stage 34_765
  @gate 34_355

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp slinger(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: @spellslinger, level: 50, position: @pos, health: 1_000_000)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      {world_id, instance} = ctx.zone
      send(GenServer.whereis(Instance.via_tuple(world_id, instance)), {:spec_auras, player, [], [augment]})

      eventually(
        fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}
  defp aura(ctx, player, spell4), do: Enum.find(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))

  defp cast_at_self(ctx, player, spell4) do
    Instance.cast_spell(ctx.zone, player, %{spell4_id: spell4, target_id: player, user_initiated: false})
    Process.sleep(400)
  end

  # Poll for the buff for 2 s; on failure name the auras the player does have.
  defp assert_aura(ctx, player, spell4) do
    deadline = System.monotonic_time(:millisecond) + 2_000

    Stream.repeatedly(fn ->
      Process.sleep(50)
      aura(ctx, player, spell4) != nil or System.monotonic_time(:millisecond) > deadline
    end)
    |> Enum.find(& &1)

    ids = auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()
    assert aura(ctx, player, spell4), "no #{spell4} on the player; its auras: #{inspect(ids)}"
  end

  test "Surge Damage: a Spell Surged ability grants the Empower", ctx do
    player = slinger(ctx, 951, @surge_damage)

    cast_at_self(ctx, player, @surged_stage)
    assert_aura(ctx, player, @surge_empower)
  end

  test "Surge Damage: a spell outside the Spell Surged group grants nothing", ctx do
    player = slinger(ctx, 952, @surge_damage)

    cast_at_self(ctx, player, @gate)
    Process.sleep(300)
    refute aura(ctx, player, @surge_empower)
  end

  test "without the AMP a Spell Surged ability grants no Empower", ctx do
    player = slinger(ctx, 953, nil)

    cast_at_self(ctx, player, @surged_stage)
    Process.sleep(300)
    refute aura(ctx, player, @surge_empower)
  end

  test "Piercing Shots: each stack adds 4% Armor Pierce", ctx do
    player = slinger(ctx, 954, @piercing_shots)
    base = PlayerResources.effective_properties(info(ctx, player))[122] || 0.0

    cast_at_self(ctx, player, @surged_stage)
    assert_aura(ctx, player, @piercing_empower)
    cast_at_self(ctx, player, @surged_stage)

    stacks = aura(ctx, player, @piercing_empower).stacks
    assert stacks == 2, "two Spell Surged casts 400 ms apart gave #{inspect(stacks)} stack(s)"

    assert_in_delta PlayerResources.effective_properties(info(ctx, player))[122], base + 0.08, 0.0001
  end

  test "Holy Roller: one Runic Healing, four phases, grants one stack", ctx do
    player = slinger(ctx, 955, @holy_roller)

    cast_at_self(ctx, player, @runic_healing)
    assert_aura(ctx, player, @holy_empower)

    eventually(fn -> map_size(info(ctx, player).caster.pending) == 0 end, 5_000, "Runic Healing did not end")
    Process.sleep(300)

    assert aura(ctx, player, @holy_empower).stacks == 1
  end
end
