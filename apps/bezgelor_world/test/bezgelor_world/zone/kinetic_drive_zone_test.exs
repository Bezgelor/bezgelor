defmodule BezgelorWorld.Zone.KineticDriveZoneTest do
  @moduledoc """
  Kinetic Drive (Warrior AMP 91, Spell4 59197), text 467565: sprinting in combat builds Kinetic Energy.

  Sprint 1316 holds two rows that tick every 250 ms: 1922 takes 25 Endurance, and the periodic Proxy 73046
  casts "Kinetic Drive - Add Cell" (40931, +45 of vital 6) while prerequisite 24579 holds for the caster: class
  Warrior, under 59197, in combat. So the ticks give 45 Kinetic Energy for each 25 Endurance they take, however
  late the zone's timer is. The gain lands a message after its tick: a snapshot between the two is one short.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @kinetic_drive 59_197
  @sprint 1_316
  @warrior 1
  @esper 3

  @endurance 5
  @resource1 6
  @endurance_per_tick 25
  @gain_per_tick 45

  # A level 50 player with (`amp?`) the AMP's spell, sprinting or not, in combat or not. The foe never swings:
  # a hit would Daze the sprinter (GitHub #2206) and end the sprint.
  defp scene(opts) do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1,
        position: @pos,
        health: 100_000,
        class: Keyword.get(opts, :class, @warrior),
        level: 50,
        report: false
      )

    # Of the player's own faction, so that it starts no fight by itself.
    foe =
      spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 10_000_000, level: 50, faction: 166)

    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    ctx = %{zone: zone, player: player, foe: foe}

    if Keyword.get(opts, :amp?, true) do
      cast(zone, player, {:spell4, @kinetic_drive}, player, 90)
      eventually(fn -> has_aura?(ctx, @kinetic_drive) end, 5_000, "no AMP aura")
    end

    if opts[:combat?], do: fight(ctx)

    # From no Kinetic Energy: it drains 1.5 s after the last gain, so a stock could shrink before the first tick.
    set_vitals(ctx, %{@endurance => 500.0, @resource1 => 0.0})
    ctx
  end

  defp fight(ctx) do
    :ok =
      Instance.update_creature(ctx.zone, ctx.foe, fn c ->
        %{c | ai: c.ai |> AI.enter_combat(ctx.player) |> AI.add_threat(ctx.player, 1_000)}
      end)

    eventually(fn -> in_combat?(ctx) end, 5_000, "the fight never began")
  end

  defp end_fight(ctx) do
    :ok = Instance.update_creature(ctx.zone, ctx.foe, &%{&1 | ai: AI.exit_combat(&1.ai)})
    eventually(fn -> not in_combat?(ctx) end, 5_000, "the fight never ended")
  end

  defp sprint(ctx) do
    cast(ctx.zone, ctx.player, {:spell4, @sprint}, 0, 1)
    eventually(fn -> has_aura?(ctx, @sprint) end, 5_000, "the sprint never began")
  end

  defp set_vitals(%{zone: {world_id, instance}} = ctx, vitals) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[ctx.player].vitals, &Map.merge(&1, vitals))
    end)
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp in_combat?(ctx), do: MapSet.member?(zone_state(ctx.zone).players_in_combat, ctx.player)

  defp has_aura?(ctx, spell4),
    do:
      ctx
      |> info()
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.any?(&(&1.spell4_id == spell4))

  # {Endurance, Kinetic Energy} of one snapshot.
  defp meters(ctx) do
    vitals = info(ctx).vitals
    {vitals[@endurance], vitals[@resource1] || 0.0}
  end

  # The meters once the sprint has taken `ticks` more ticks of Endurance than at `from`.
  defp after_ticks(ctx, from, ticks) do
    eventually(
      fn ->
        {endurance, _} = now = meters(ctx)
        if from - endurance >= ticks * @endurance_per_tick, do: now
      end,
      5_000,
      "the sprint did not take #{ticks} ticks of Endurance"
    )
  end

  test "sprinting in combat builds 45 Kinetic Energy with every tick of the sprint" do
    ctx = scene(combat?: true)
    sprint(ctx)
    {endurance, energy} = after_ticks(ctx, 500.0, 4)
    assert in_combat?(ctx)

    assert energy > 0,
           "#{500.0 - endurance} Endurance of a combat sprint gave no Kinetic Energy"

    # The cast takes the first 25 Endurance itself, each tick 25 more. A tick lost or doubled would keep the two
    # meters apart for the rest of the sprint.
    eventually(
      fn ->
        {endurance, energy} = meters(ctx)
        ticks = (500.0 - endurance) / @endurance_per_tick - 1
        ticks >= 4 and energy == ticks * @gain_per_tick
      end,
      2_000,
      "the Kinetic Energy gained is not 45 for each tick of the sprint"
    )
  end

  test "sprinting out of combat builds none" do
    ctx = scene(combat?: false)
    sprint(ctx)
    {_, energy} = after_ticks(ctx, 500.0, 4)

    refute in_combat?(ctx)
    assert energy == 0.0
  end

  test "combat without a sprint builds none" do
    ctx = scene(combat?: true)
    Process.sleep(1_200)

    assert in_combat?(ctx)
    assert {_, energy} = meters(ctx)
    assert energy == 0.0
  end

  test "a combat sprint without the AMP builds none" do
    ctx = scene(combat?: true, amp?: false)
    sprint(ctx)
    {_, energy} = after_ticks(ctx, 500.0, 4)

    assert in_combat?(ctx)
    assert energy == 0.0
  end

  test "another class in a combat sprint gains nothing, even under the AMP's spell" do
    ctx = scene(combat?: true, class: @esper)
    sprint(ctx)
    {_, psi_points} = after_ticks(ctx, 500.0, 4)

    assert in_combat?(ctx)
    assert psi_points == 0.0
  end

  test "the gain follows combat during one sprint" do
    ctx = scene(combat?: false)
    sprint(ctx)
    {_, before} = after_ticks(ctx, 500.0, 2)
    assert before == 0.0

    fight(ctx)
    {endurance, _} = meters(ctx)
    {_, fighting} = after_ticks(ctx, endurance, 3)
    assert fighting >= 2 * @gain_per_tick

    end_fight(ctx)
    # One tick for a gain still on its way as the fight ended.
    {endurance, _} = meters(ctx)
    {endurance, ended} = after_ticks(ctx, endurance, 1)
    {_, calm} = after_ticks(ctx, endurance, 2)
    assert calm <= ended
  end
end
