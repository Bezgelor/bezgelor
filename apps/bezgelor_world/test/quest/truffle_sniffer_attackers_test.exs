defmodule BezgelorWorld.Quest.TruffleSnifferAttackersTest do
  @moduledoc """
  Player report 2713 (level 34 Engineer, Exile, "Truffle Sniffer" 5064): the walker Mr. Wiggles
  (20357) dies on the way, and it looks as if the player and their bots killed him.

  Two things are checked. The player's and the bots' damage never reaches him: his faction 171 is
  Beloved to the Exiles (Faction2Relationship 771), so an area spell that lands on him and a bot
  ordered at him do nothing, while hostile units beside him and on his very spot are hurt. And what
  does take his health, the Frost-striped Hunter Pumera (20914) that stand by him, is named in the
  escorting player's combat log with the Pumera as the caster (CombatLogDamage): the escort takes the
  health away itself (`Scripts.Escorts`, `mauled/2`), so no spell of theirs told the client.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Telegraph}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  @quest 5064
  @protect 7237
  @walker 20_357
  @attacker 20_914
  # [AUTO-ATTACK](ct) Pumera - Auto-Attack #1 - Tier 1, "Bite": its model's (3147).
  @bite 32_768

  @engineer 2
  # Bio Shell: an area round the first thing it meets.
  @bio_shell 41_341
  # The Artillerybot's summon, and its Barrage.
  @artillerybot 42_814
  @barrage 35_123

  @foe_health 100_000

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    Application.put_env(:bezgelor_world, :escort_speed, 0.05)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :escort_speed) end)

    {:ok, route} = Escorts.route(@protect)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 860_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], BezgelorWorld.Scripts.Escorts, %{world_id: 51, slug: {:escorts, 51}}}
        ]
      )

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0],
      reset: nil
    })

    {:ok, id: id, zone: zone, start: hd(route.points)}
  end

  describe "the player's side cannot hurt him" do
    setup ctx do
      # 8 m from where he starts, facing him; he goes 5 cm a second, so he stays there.
      {x, y, z} = ctx.start
      {dx, _, dz} = Telegraph.point_for_telegraph({0.0, 0.0, 0.0}, :math.pi() / 2, 8.0)

      player =
        enter(ctx.zone, connection(),
          id: ctx.id,
          position: {x - dx, y, z - dz},
          character: [level: 34, class: @engineer, faction_id: 167, race: 1],
          health: 50_000,
          luck: false
        )

      assert eventually(fn -> creatures_of(ctx.zone, @walker, ctx.start) != [] end, 5_000)
      [%{entity: %{guid: walker, max_health: max}}] = creatures_of(ctx.zone, @walker, ctx.start)
      assert health(ctx.zone, walker) == max

      # A hostile unit on his spot, and one 2 m beside him.
      twin = foe(ctx.zone, ctx.start)
      beside = foe(ctx.zone, {x + 2.0, y, z})

      {:ok, player: player, walker: walker, max: max, twin: twin, beside: beside}
    end

    test "an area spell on him hurts the hostile units there and not him", ctx do
      cast_at = fn target ->
        Instance.set_target(ctx.zone, ctx.player, target)
        Instance.cast_spell(ctx.zone, ctx.player, %{spell4_id: @bio_shell, target_id: target})
      end

      cast_at.(ctx.twin)

      assert eventually(fn -> health(ctx.zone, ctx.twin) < @foe_health end, 6_000),
             "the control was not hit"

      assert eventually(fn -> health(ctx.zone, ctx.beside) < @foe_health end, 2_000),
             "the area did not reach 2 m"

      assert health(ctx.zone, ctx.walker) == ctx.max

      # And straight at him, once its 10 s cooldown is over (the cast is 1.9 s).
      fight_on(ctx, 10_500)
      cast_at.(ctx.walker)
      fight_on(ctx, 4_000)
      assert health(ctx.zone, ctx.walker) == ctx.max
      assert script_errors(ctx.zone) == []
    end

    test "a bot ordered at him does nothing, and one that fights beside him spares him", ctx do
      Instance.cast_spell(ctx.zone, ctx.player, %{spell4_id: @artillerybot, target_id: 0})
      await_packet(:server_pet_spawned, 5_000)

      Instance.set_target(ctx.zone, ctx.player, ctx.walker)
      Instance.pet_order(ctx.zone, ctx.player, {:command, 0})
      Process.sleep(4_000)
      assert health(ctx.zone, ctx.walker) == ctx.max

      Instance.set_target(ctx.zone, ctx.player, ctx.twin)
      Instance.pet_order(ctx.zone, ctx.player, {:command, 0})
      Instance.cast_spell(ctx.zone, ctx.player, %{spell4_id: @barrage, target_id: ctx.twin})

      assert eventually(fn -> health(ctx.zone, ctx.twin) < @foe_health end, 10_000),
             "the bot never hurt the control"

      Process.sleep(4_000)
      assert health(ctx.zone, ctx.walker) == ctx.max
      assert script_errors(ctx.zone) == []
    end
  end

  test "the combat log names the Pumera that take his health", ctx do
    Application.put_env(:bezgelor_world, :escort_speed, 20.0)
    {x, y, z} = ctx.start

    player =
      enter(ctx.zone, connection(),
        id: ctx.id,
        position: {x + 1.0, y, z},
        character: [level: 34, class: @engineer, faction_id: 167, race: 1],
        health: 50_000
      )

    assert eventually(fn -> creatures_of(ctx.zone, @walker, ctx.start) != [] end, 5_000)
    [%{entity: %{guid: walker, max_health: max}}] = creatures_of(ctx.zone, @walker, ctx.start)

    # Beside him until the first group is there; he slows down then, so that they stand by him.
    assert eventually(
             fn ->
               at = position(ctx.zone, walker)
               Instance.player_moved(ctx.zone, player, at, nil)
               creatures_of(ctx.zone, @attacker, at, 20.0) != []
             end,
             30_000
           ),
           "no Pumera came"

    Application.put_env(:bezgelor_world, :escort_speed, 0.5)
    assert eventually(fn -> health(ctx.zone, walker) < max end, 10_000), "the Pumera did nothing"

    pumera = for c <- creatures_of(ctx.zone, @attacker, ctx.start), do: c.entity.guid

    # (the Pumera go for the player, so who follows him keeps both of them by him)
    log =
      Enum.flat_map(1..15, fn _ ->
        Instance.player_moved(ctx.zone, player, position(ctx.zone, walker), nil)
        collect_packets_for(200)
      end)

    hits =
      for {:server_combat_log, data} <- log,
          %{target: ^walker} = hit <- [damage_entry(data)],
          do: hit

    assert hits != [], "his health fell and nothing said why"
    assert Enum.all?(hits, &(&1.caster in pumera and &1.spell4_id == @bite and &1.amount > 0))
    # Each of the group has its own line.
    assert hits |> Enum.map(& &1.caster) |> Enum.uniq() |> length() == 2
    refute Enum.any?(hits, &(&1.caster == player))

    assert script_errors(ctx.zone) == []
  end

  # -- helpers --------------------------------------------------------------------------------

  # `ms` of a fight the player lives through: the two foes hit back, and with the player dead the escort is over and
  # the walker gone.
  defp fight_on(ctx, ms) do
    for _ <- 1..div(ms, 500) do
      :ok = Instance.update_entity(ctx.zone, ctx.player, &%{&1 | health: &1.max_health})
      Process.sleep(500)
    end
  end

  # A unit of the attackers' creature and faction (192, hostile to the Exiles) that stands still.
  defp foe(zone, at) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, at)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          c.entity
          |> Map.merge(%{creature_id: @attacker, level: 34})
          |> Map.merge(%{health: @foe_health, max_health: @foe_health})
          # (no avoid and no deflect: a hit that lands always lands)
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0})

        %{c | entity: entity, ai: AI.new(at, wander_enabled: false)}
        |> Map.put(:spawn_position, at)
        |> Map.put(:spawn_def, %{faction1: 192, faction2: 192, entity_type: 0, stat_overrides: []})
        # (it only fights back: it is still on its spot when the first hit lands)
        |> Map.put(:script_flags, %{passive: true})
        |> Map.delete(:profile)
      end)

    guid
  end

  defp health(zone, guid), do: Instance.get_creature(zone, guid).entity.health
  defp position(zone, guid), do: Instance.get_creature(zone, guid).entity.position

  # A CombatLogDamage (type 3): six amounts, three bits, the damage type (3 bits) and the effect type
  # (8), then the cast data: caster, target, spell (18 bits). Another type gives nil.
  defp damage_entry(data) do
    case PacketReader.read_bits(PacketReader.new(data), 6) do
      {:ok, 3, r} ->
        {:ok, amount, r} = PacketReader.read_uint32(r)
        r = Enum.reduce(1..5, r, fn _, r -> elem(PacketReader.read_uint32(r), 2) end)
        {:ok, _flags, r} = PacketReader.read_bits(r, 14)
        {:ok, caster, r} = PacketReader.read_uint32(r)
        {:ok, target, r} = PacketReader.read_uint32(r)
        {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
        %{amount: amount, caster: caster, target: target, spell4_id: spell4_id}

      _ ->
        nil
    end
  end
end
