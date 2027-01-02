defmodule BezgelorWorld.Combat.MeleeCloseInTest do
  @moduledoc """
  A melee creature that notices a player runs up to them and swings (issue 1617: "Melee creatures
  hold the distance they were pulled from instead of closing in", named for a level 14 Plagued
  Strawgrazer Bull).

  The Plagued Strawgrazer Bull is Creature2 24115 ("Plagued Strawgrazer Bull - Standard 2 -
  Auroria", 21 captured spawns in world 22 at levels 14 and 15, Faction 1248). Its model
  (Creature2ModelInfo 4826: hitRadius 1, runLand 10) swings Roan Auto-Attack #1 and #2 (Spell4
  33244 and 33245, 5 m), and it is listed with Resounding Charge (53416) and Bucking Frenzy
  (53434). Noticed at 11 m, it has to close to its reach (5 m plus half of both hit radii) and
  land a swing within a few seconds.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @moduletag timeout: 60_000

  @bull 24_115
  @bull_faction 1248
  @pos {1000.0, 10.0, 1000.0}
  @health 1_000_000
  # Roan Auto-Attack #1 (5 m) plus half of both hit radii (1 and 1).
  @reach 5.0 + 0.5 * (1.0 + 1.0)

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp distance({x, y, z}, {px, py, pz}),
    do: :math.sqrt((x - px) * (x - px) + (y - py) * (y - py) + (z - pz) * (z - pz))

  defp at(zone, guid), do: CreatureCombat.current_position(creature(zone, guid), now())

  # The zone gives an entering player the health of its class and level; this one is kept well
  # above anything the Bull can deal, so that a fight runs its course and a swing shows.
  defp keep_alive(zone, guid),
    do: :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})

  # A level 14 Bull 11 m from a level 14 player: inside the 12 m notice range.
  defp noticed_at_eleven(ctx) do
    {px, py, pz} = @pos
    player = enter_player(ctx.zone, 3, position: @pos, level: 14)
    keep_alive(ctx.zone, player)

    bull =
      spawn_creature(ctx.world_id, {px, py, pz + 11.0},
        creature_id: @bull,
        level: 14,
        faction: @bull_faction,
        health: @health
      )

    eventually(
      fn -> creature(ctx.zone, bull).ai.state == :combat end,
      3_000,
      "the Bull never noticed the player"
    )

    {player, bull}
  end

  defp closes_in_and_swings(ctx) do
    {player, bull} = noticed_at_eleven(ctx)

    eventually(
      fn -> distance(at(ctx.zone, bull), @pos) <= @reach end,
      4_000,
      "the Bull stayed #{Float.round(distance(at(ctx.zone, bull), @pos), 2)} m away, out of its #{@reach} m reach"
    )

    eventually(
      fn -> player(ctx.zone, player).health < @health end,
      4_000,
      "the Bull's swing never landed"
    )
  end

  # The Bull's fight tick by tick (`CreatureCombat.tick/3`, every 250 ms) with a player who moves as
  # a client reports it, along the x axis: the Bull at the origin, the player at `path.(t)` (t in
  # seconds). Each step: the time, both x, the distance and whether it swung.
  @tick_ms 250
  defp bull_fight(path, ms) do
    c = %{
      entity: %BezgelorCore.Entity{
        guid: 1,
        type: :creature,
        creature_id: @bull,
        level: 14,
        health: 100,
        max_health: 100,
        position: {0.0, 0.0, 0.0}
      },
      ai: BezgelorCore.AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{faction1: @bull_faction, faction2: @bull_faction, entity_type: 0},
      spawn_position: {0.0, 0.0, 0.0}
    }

    c =
      %{c | ai: BezgelorCore.AI.enter_combat(c.ai, 10)}
      |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})

    {steps, _c} =
      Enum.map_reduce(0..div(ms, @tick_ms), c, fn n, c ->
        now = 1_000_000 + n * @tick_ms
        px = path.(n * @tick_ms / 1000) / 1

        player = %{
          position: {px, 0.0, 0.0},
          hit_radius: 1.0,
          faction: 166,
          alive?: true,
          level: 14,
          connection: nil,
          unseen: MapSet.new()
        }

        {c, casts} = CreatureCombat.tick(c, %{10 => player}, now)
        {cx, _, _} = CreatureCombat.current_position(c, now)

        {%{
           t: n * @tick_ms / 1000,
           player: px,
           bull: Float.round(cx, 2),
           gap: abs(px - cx),
           swing?: casts != []
         }, c}
      end)

    steps
  end

  # 11 m away, the player walks at the Bull for a second (7 m/s), stands for a second, and so on:
  # a melee player closing in. The Bull never steps back from them, comes into reach and swings.
  test "a player closing in on the Bull in steps does not push it back: it comes into reach and swings" do
    walked = fn t -> min(1.0, t - 2 * Float.floor(t / 2)) + Float.floor(t / 2) end
    steps = bull_fight(fn t -> max(11.0 - 7.0 * walked.(t), 2.0) end, 6_000)

    xs = steps |> Enum.filter(&(&1.player > &1.bull)) |> Enum.map(& &1.bull)

    assert xs == Enum.sort(xs),
           "the Bull stepped back from the player closing in on it: #{inspect(steps, limit: :infinity)}"

    assert Enum.any?(steps, &(&1.gap <= @reach)),
           "the Bull never came into reach: #{inspect(steps, limit: :infinity)}"

    assert Enum.any?(steps, & &1.swing?),
           "the Bull never swung: #{inspect(steps, limit: :infinity)}"
  end

  test "the Bull's data: a 5 m swing, a hit radius of 1, no ranged auto-attack" do
    assert CreatureCombat.auto_attacks(@bull) == [33_244, 33_245]
    assert {:ok, %{max_range: 5.0}} = Store.get(:spells, 33_244)
    assert {:ok, %{max_range: 5.0}} = Store.get(:spells, 33_245)
    assert BezgelorWorld.Spell.Unit.hit_radius(@bull) == 1.0
  end

  test "noticed at 11 m, the Bull closes to its reach and its swing lands", ctx do
    closes_in_and_swings(ctx)
  end

  describe "with creature abilities on (the default outside tests)" do
    setup do
      Application.put_env(:bezgelor_world, :creature_abilities, true)
      on_exit(fn -> Application.put_env(:bezgelor_world, :creature_abilities, false) end)
    end

    test "noticed at 11 m, the Bull closes to its reach and its swing lands", ctx do
      closes_in_and_swings(ctx)
    end
  end
end
