defmodule BezgelorWorld.Combat.AmpCcTakenProcsTest do
  @moduledoc """
  AMPs on the crowd-control triggers (`Spell.Procs`): 41 (crowd control from another unit landed on the
  holder: a state that interrupts), 46 (it ended), 159 (a Root landed) and 197 (a Snare landed), in a real
  zone instance. The CC lands through the zone's creature impact path (`{:creature_spell_impact, ...}`):

    * Iron Man (Stalker AMP 900): "When hit by a CC, gain 1 Interrupt Armor for 5s and gain a Swiftness for
      10s" (row 92158 casts 41171).
    * Strong-Legged (Stalker AMP 919): "When Snared you gain a Swiftness" (row 148255 casts 61035).
    * Turn the Tables (Engineer AMP 604): "When CC ends restore 1 Shield every ?s for 3s" (row 136358
      casts 57182).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @stalker 5

  @iron_man 900
  @iron_man_swiftness 41_171
  @strong_legged 919
  @strong_legged_swiftness 61_035
  @turn_the_tables 604
  @turn_the_tables_shield 57_182

  @stun 0
  @snare 21

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp, class) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      send(via(ctx.zone), {:spec_auras, player, [], [augment]})

      eventually(
        fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp attacker(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # `caster` puts crowd-control state `cc` on `player` for `ms` (a creature's CCStateSet row as it lands).
  defp crowd_control(ctx, caster, player, cc, ms) do
    aura = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: 3_941,
      type: 4,
      cc_state: cc,
      caster_guid: caster,
      duration: ms,
      persistence: []
    }

    # A player's own CC goes through the player impact path, a creature's through the creature one.
    kind = if caster == player, do: :spell_impact, else: :creature_spell_impact
    send(via(ctx.zone), {kind, caster, player, [{:apply_aura, player, aura}], nil})
  end

  test "the CC AMPs listen on their triggers" do
    rows = [
      {57_213, 136_414, 41},
      {41_586, 93_772, 41},
      {41_165, 92_158, 41},
      {57_072, 176_879, 41},
      {57_180, 136_358, 46},
      {57_427, 137_154, 159},
      {57_407, 137_105, 197},
      {59_460, 148_255, 197}
    ]

    for {spell4, row, trigger} <- rows do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: trigger}}), "row #{row}"
    end

    # A boss's row on 41 stays off.
    refute Procs.listens?(%{spell4_id: 76_314, effect_id: 197_858, proc: %{trigger: 41}})
  end

  test "Iron Man: a stun from a creature brings the Swiftness", ctx do
    stalker = holder(ctx, 971, @iron_man, @stalker)
    crowd_control(ctx, attacker(ctx), stalker, @stun, 2_000)

    eventually(
      fn -> has?(ctx, stalker, @iron_man_swiftness) end,
      3_000,
      "no Iron Man Swiftness (#{@iron_man_swiftness}) after a stun; auras: #{inspect(ids(ctx, stalker))}"
    )
  end

  test "Iron Man: a Snare is no crowd control for trigger 41; a CC the player put on itself neither", ctx do
    stalker = holder(ctx, 972, @iron_man, @stalker)
    crowd_control(ctx, attacker(ctx), stalker, @snare, 2_000)
    crowd_control(ctx, stalker, stalker, @stun, 500)
    Process.sleep(400)
    refute has?(ctx, stalker, @iron_man_swiftness)
  end

  test "Strong-Legged: a Snare brings its Swiftness", ctx do
    stalker = holder(ctx, 973, @strong_legged, @stalker)
    crowd_control(ctx, attacker(ctx), stalker, @snare, 2_000)

    eventually(
      fn -> has?(ctx, stalker, @strong_legged_swiftness) end,
      3_000,
      "no Strong-Legged Swiftness (#{@strong_legged_swiftness}) after a snare; auras: #{inspect(ids(ctx, stalker))}"
    )
  end

  test "Turn the Tables: the shield restore starts when the stun ends, not before", ctx do
    engineer = holder(ctx, 974, @turn_the_tables, @engineer)
    crowd_control(ctx, attacker(ctx), engineer, @stun, 800)
    Process.sleep(200)
    refute has?(ctx, engineer, @turn_the_tables_shield)

    eventually(
      fn -> has?(ctx, engineer, @turn_the_tables_shield) end,
      4_000,
      "no Turn the Tables restore (#{@turn_the_tables_shield}) after the stun; auras: #{inspect(ids(ctx, engineer))}"
    )
  end

  test "without the AMP a stun brings nothing", ctx do
    stalker = holder(ctx, 975, nil, @stalker)
    crowd_control(ctx, attacker(ctx), stalker, @stun, 2_000)
    Process.sleep(400)
    refute has?(ctx, stalker, @iron_man_swiftness)
  end
end
