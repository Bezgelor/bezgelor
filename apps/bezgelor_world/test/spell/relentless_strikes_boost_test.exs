defmodule BezgelorWorld.Spell.RelentlessStrikesBoostTest do
  @moduledoc """
  Relentless Strikes' Tier 8 in a real zone instance (GitHub #2911): Kinetic Boost on its third use
  (text 509188), row 132539 of 55534: 10 Kinetic Energy every 250 ms for 3 s.

  "Relentless Strikes - Counter - T8" (77319) counts the uses: a mark of 3 s, two stacks at most, whose
  Proxy row casts 55534 when the caster already has two and is in combat (Prerequisite 36077). 55534
  takes the marks off (row 211376). No client row casts 77319 (`Spell.DesignedLinks.on_finish/1`). A
  Spell4's tier index is one more than the displayed tier: 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.{Auras, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_755
  @pos {1000.0, 10.0, 1000.0}

  @relentless 18_309
  @kick 38_017
  # The combo's four hits, by Spell4Base, and their Tier 8 spells.
  @stages [18_309, 18_310, 18_311, 55_309]
  @tier_8 [48_050, 48_063, 48_072, 79_639]
  @counter 77_319
  @boost 55_534
  @kinetic_energy 6
  # The stat Kinetic Energy is sent as.
  @resource_stat 3

  setup do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)

    on_exit(fn ->
      Persistence.reset(@id)

      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    packet_log()
    {zone, world_id} = start_zone()
    # (A sword in hand: Sword Strike is the default attack.)
    sword = [%{item_id: 81_346, slot: 16}]

    player =
      enter_player(zone, @id,
        class: 1,
        level: 50,
        position: @pos,
        health: 1_000_000,
        equipped: sword
      )

    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "each hit of the combo counts, and the third use gives the boost once: 12 times 10 Kinetic Energy",
       ctx do
    ctx = ctx |> equip(9) |> fight()

    assert use_it(ctx, 1) == [48_050, @counter]
    assert stacks(ctx) == 1
    assert use_it(ctx, 2) == [48_063, @counter]
    assert stacks(ctx) == 2
    refute boost?(ctx)

    # Let the first hits' own Kinetic Energy land before the count of the boost's.
    collect(600, @id)
    Instance.change_vital(ctx.zone, ctx.player, @kinetic_energy, -10_000)
    flush_sent()
    ready(ctx)
    cast(ctx.zone, ctx.player, @relentless, ctx.creature, 3)
    sent = collect(4_000, @id)

    assert started(sent) == [48_072, @counter, @boost]
    assert Enum.count(gains(sent), &(&1 == 10.0)) == 12, "gains: #{inspect(gains(sent))}"
    assert stacks(ctx) == 0
    refute boost?(ctx)
  end

  test "clicks of the default attack count as the key's uses do", ctx do
    ctx = ctx |> equip(9) |> fight()
    uses = for _ <- 1..3, do: click(ctx)

    assert uses == [[48_050, @counter], [48_063, @counter], [48_072, @counter, @boost]]
  end

  test "the count goes on over a finished combo: the third and the sixth use, no other", ctx do
    ctx = ctx |> equip(9) |> fight()
    uses = for n <- 1..7, do: use_it(ctx, n)

    assert Enum.map(uses, &hd/1) == @tier_8 ++ Enum.take(@tier_8, 3)
    assert Enum.map(uses, &Enum.count(&1, fn id -> id == @boost end)) == [0, 0, 1, 0, 0, 1, 0]
    assert Enum.all?(uses, fn ids -> Enum.count(ids, &(&1 == @counter)) == 1 end)
    assert stacks(ctx) == 1
  end

  test "a pause that ends the combo and the marks starts the count again", ctx do
    ctx = ctx |> equip(9) |> fight()
    use_it(ctx, 1)
    use_it(ctx, 2)
    assert stacks(ctx) == 2

    eventually(
      fn -> stacks(ctx) == 0 and info(ctx).caster.thresholds == %{} end,
      5_000,
      "the marks or the combo did not run out"
    )

    refute boost?(ctx)
    assert use_it(ctx, 3) == [48_050, @counter]
    assert stacks(ctx) == 1
    assert use_it(ctx, 4) == [48_063, @counter]
    assert use_it(ctx, 5) == [48_072, @counter, @boost]
  end

  test "another ability between two uses neither counts nor ends the count", ctx do
    ctx = ctx |> equip(9) |> fight()
    use_it(ctx, 1)
    use_it(ctx, 2)

    kick = press(ctx, @kick, 3)
    refute @counter in kick
    refute @boost in kick
    assert stacks(ctx) == 2

    assert Enum.count(use_it(ctx, 4), &(&1 == @boost)) == 1
  end

  test "a press the global cooldown refuses is no use", ctx do
    ctx = ctx |> equip(9) |> fight()
    ready(ctx)
    flush_sent()

    for n <- 1..4, do: cast(ctx.zone, ctx.player, @relentless, ctx.creature, n)
    # The zone holds one press until the cooldown is over; the other two are refused.
    sent = started(collect(1_800, @id))
    assert Enum.sort(sent) == Enum.sort([48_050, @counter, 48_063, @counter])
    assert stacks(ctx) == 2
  end

  test "out of combat the uses are counted but give no boost", ctx do
    ctx = ctx |> equip(9) |> Map.put(:creature, 0)
    uses = for n <- 1..4, do: use_it(ctx, n)
    assert Enum.all?(uses, &(@counter in &1))
    refute Enum.any?(uses, &(@boost in &1))
    assert stacks(ctx) == 2
  end

  test "Tier 7 counts nothing and gives no boost", ctx do
    ctx = ctx |> equip(8) |> fight()
    uses = for n <- 1..4, do: use_it(ctx, n)
    assert uses == [[48_049], [48_062], [48_071], [79_638]]
    assert stacks(ctx) == 0
  end

  test "only the four hits' own Tier 8 spells cast the counter" do
    for {base, tier_8} <- Enum.zip(@stages, @tier_8), tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(base, tier)
      expected = if tier == 9, do: [@counter], else: []
      assert DesignedLinks.on_finish(spell4) == expected, "#{base} tier index #{tier}"
      if tier == 9, do: assert(spell4.id == tier_8)
    end

    # The hits' damage spells, which they cast themselves, add no second count.
    for id <- [70_042, 70_053, 70_062] do
      {:ok, spell4} = Store.get(:spells, id)
      assert DesignedLinks.on_finish(spell4) == []
    end
  end

  # -- the player ------------------------------------------------------------------------------

  defp equip(ctx, tier) do
    packet = %ClientRequestActionSetChanges{
      actions: [@relentless],
      action_set_index: 0,
      action_tiers: [{@relentless, tier}]
    }

    eventually(fn ->
      Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
      set = info(ctx).spec.sets[0]
      set.slots[0] == @relentless and Map.get(set.tiers, @relentless, 1) == tier
    end)

    ctx
  end

  # A foe in reach that has taken the player on.
  defp fight(ctx) do
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 50_000_000)
    Instance.set_target(ctx.zone, ctx.player, creature)
    cast(ctx.zone, ctx.player, {:spell4, 70_033}, creature, 100)

    eventually(fn -> MapSet.member?(zone_state(ctx.zone).players_in_combat, ctx.player) end)
    assert stacks(ctx) == 0
    Map.put(ctx, :creature, creature)
  end

  defp use_it(ctx, n), do: press(ctx, @relentless, n)

  # Press an ability as soon as it can be: the hits, counters and boosts it started, oldest first. A
  # hit executes with its blow, 266 to 433 ms after the press.
  defp press(ctx, base, n) do
    ready(ctx)
    flush_sent()
    cast(ctx.zone, ctx.player, base, ctx.creature, n)
    started(collect(600, @id))
  end

  # The default attack, which casts Relentless Strikes.
  defp click(ctx) do
    ready(ctx)
    flush_sent()
    Instance.default_attack(ctx.zone, ctx.player)
    started(collect(600, @id))
  end

  # The global cooldown is over.
  defp ready(ctx) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &put_in(&1.player_info[ctx.player].caster.global_cooldowns, %{})
    )
  end

  defp started(sent) do
    for {:server_spell_start, data} <- sent,
        id = start_of(data),
        id in [@counter, @boost] or base_of(id) in @stages,
        do: id
  end

  # Every rise of the player's Kinetic Energy.
  defp gains(sent) do
    told =
      for {:server_entity_stat_update_float, data} <- sent,
          {:ok, guid, r} <- [PacketReader.read_uint32(PacketReader.new(data))],
          guid == ctx_player(),
          {:ok, @resource_stat, r} <- [PacketReader.read_bits(r, 5)],
          {:ok, value, _} <- [PacketReader.read_float32(r)],
          do: value

    for [before, later] <- Enum.chunk_every([0.0 | told], 2, 1, :discard),
        later > before,
        do: later - before
  end

  defp ctx_player, do: BezgelorCore.EntityId.player(@id)

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp auras(ctx), do: Map.get(info(ctx), :auras) || %{}
  defp boost?(ctx), do: @boost in Auras.spell_ids(auras(ctx))
  defp stacks(ctx), do: Map.get(Auras.caster_stacks(auras(ctx)), {@counter, ctx.player}, 0)

  defp base_of(spell4_id) do
    {:ok, %{base_spell_id: base}} = Store.get(:spells, spell4_id)
    base
  end

  defp start_of(data) do
    {:ok, _id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    spell4
  end
end
