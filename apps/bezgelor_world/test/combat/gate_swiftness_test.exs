defmodule BezgelorWorld.Combat.GateSwiftnessTest do
  @moduledoc """
  Gate's Tier 4 Swiftness, in a real zone instance (GitHub #2911). Text 506206: "In addition, grants
  a Swiftness for `$(eff=210600.durationMS)`s", the one row of "Spellslinger - Gate - Swiftness"
  (Spell4 79822), which no client row casts (`Spell.DesignedLinks.on_finish/1`). It comes with the
  cast, whatever Gate strikes, and has nothing to do with the AMP Speed of the Void, which gives a
  Swiftness of its own (70838) for the same press. A Spell4's tier index is one more than the
  displayed tier: 5 is Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.DesignedLinks
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @id 7_738
  @pos {1000.0, 10.0, 1000.0}

  @gate 20_325
  @gate_stun 16_838
  @visuals 25_190
  @swiftness 79_822
  @move_speed 100

  # Speed of the Void: its augment and the Swiftness that casts.
  @amp 57_297
  @amp_swiftness 70_838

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
    player = enter_player(zone, @id, class: 7, level: 50, position: @pos, health: 1_000_000)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "Tier 4 gives one Swiftness of 30% for 2 s with no foe and no target; Tier 3 gives none",
       ctx do
    equip(ctx, 4)
    base = speed(ctx)
    started = press(ctx, 1)
    assert gate(4) in started, "Gate did not start: #{inspect(started)}"
    refute @swiftness in started
    refute aura(ctx, @swiftness)

    equip(ctx, 5)
    ready(ctx)
    started = press(ctx, 2)
    assert gate(5) in started, "Gate did not start: #{inspect(started)}"
    assert count(started, @swiftness) == 1, "not one Swiftness: #{inspect(started)}"

    swiftness = aura(ctx, @swiftness)
    assert swiftness.duration == 2_000
    assert swiftness.caster_guid == ctx.player
    assert_in_delta speed(ctx) / base, 1.3, 0.001

    eventually(fn -> aura(ctx, @swiftness) == nil end, 4_000, "the Swiftness did not run out")
    assert_in_delta speed(ctx), base, 0.001
  end

  for {name, side, hit?} <- [
        {"a foe on the path", 0.0, true},
        {"a foe behind", :math.pi(), false}
      ] do
    test "Tier 4 gives the Swiftness to the Spellslinger alone, aimed at #{name}", ctx do
      foe =
        spawn_creature(ctx.world_id, ahead(@pos, unquote(side), 6.0),
          level: 50,
          health: 50_000_000
        )

      equip(ctx, 5)
      started = press(ctx, 1, foe)
      assert count(started, @swiftness) == 1, "not one Swiftness: #{inspect(started)}"
      assert aura(ctx, @swiftness)

      held = for {_, a} <- Map.get(creature(ctx.zone, foe), :auras, %{}), do: a.spell4_id
      {:ok, %{id: stun}} = Store.get_spell4_for_tier(@gate_stun, 5)
      assert stun in held == unquote(hit?), "the foe holds #{inspect(held)}"
      refute @swiftness in held
    end
  end

  test "Speed of the Void gives its own Swiftness, and Tier 4 adds Gate's to it", ctx do
    put_amp(ctx)
    equip(ctx, 4)
    press(ctx, 1)
    assert aura(ctx, @amp_swiftness)
    refute aura(ctx, @swiftness), "the AMP's Swiftness is not Gate's"

    equip(ctx, 5)
    ready(ctx)
    started = press(ctx, 2)
    assert count(started, @swiftness) == 1, "not one Swiftness: #{inspect(started)}"
    assert aura(ctx, @amp_swiftness)
    assert aura(ctx, @swiftness)
  end

  test "Tier 4 without the AMP gives only Gate's Swiftness", ctx do
    equip(ctx, 5)
    press(ctx, 1)
    assert aura(ctx, @swiftness)
    refute aura(ctx, @amp_swiftness)
  end

  test "a press refused on cooldown gives none", ctx do
    equip(ctx, 5)
    assert count(press(ctx, 1), @swiftness) == 1
    assert press(ctx, 2) == []
  end

  test "Tier 8 gives it with each of its two charges, renewed and not stacked", ctx do
    equip(ctx, 9)
    assert count(press(ctx, 1), @swiftness) == 1
    first = aura(ctx, @swiftness)

    assert count(press(ctx, 2), @swiftness) == 1
    assert aura(ctx, @swiftness).expires_at > first.expires_at
    assert Enum.count(auras(ctx), &(&1.spell4_id == @swiftness)) == 1

    assert press(ctx, 3) == []
  end

  test "the link: Gate from tier index 5 up, not its stun or another ability" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@gate, tier)
      expected = if tier >= 5, do: [@swiftness], else: []
      assert DesignedLinks.on_finish(spell4) == expected, "tier index #{tier}"
      assert DesignedLinks.reachable(spell4) == expected, "tier index #{tier}"

      # Gate's stun, and Flame Burst.
      for other <- [@gate_stun, 30_666] do
        {:ok, spell4} = Store.get_spell4_for_tier(other, tier)
        refute @swiftness in DesignedLinks.reachable(spell4), "#{other} tier index #{tier}"
      end
    end
  end

  test "the client data: one row, on the caster, 30% movement speed for 2 s" do
    assert [%{id: 210_600, effectType: 11, targetFlags: 1, durationTime: 2_000} = row] =
             Store.get_spell4_effects(@swiftness)

    assert row.dataBits00 == @move_speed
    <<amount::float-32>> = <<row.dataBits03::32>>
    assert_in_delta amount, 0.3, 0.0001
  end

  # -- the player ------------------------------------------------------------------------------

  defp equip(ctx, tier) do
    packet = %ClientRequestActionSetChanges{
      actions: [@gate],
      action_set_index: 0,
      action_tiers: [{@gate, tier}]
    }

    eventually(fn ->
      Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
      set = info(ctx).spec.sets[0]
      set.slots[0] == @gate and Map.get(set.tiers, @gate, 1) == tier
    end)
  end

  defp put_amp(ctx) do
    {world_id, instance} = ctx.zone
    zone = GenServer.whereis(Instance.via_tuple(world_id, instance))
    send(zone, {:spec_auras, ctx.player, [], [@amp]})
    eventually(fn -> aura(ctx, @amp) end, 5_000, "the AMP's augment is not on the player")
  end

  # Press Gate and return the Spell4 ids the player started, oldest first: until its last row, the
  # destination visuals at 200 ms, has gone off (the first cast of a run loads tables and can take a
  # second), or for 800 ms when nothing starts.
  defp press(ctx, n, target \\ 0) do
    flush_sent()
    cast(ctx.zone, ctx.player, @gate, target, n)
    started(ctx.player, [], System.monotonic_time(:millisecond) + 5_000)
  end

  defp started(player, before, deadline) do
    new =
      for {:server_spell_start, data} <- collect(800, @id),
          {spell4, ^player} <- [start_of(data)],
          do: spell4

    all = before ++ new

    cond do
      all == [] or @visuals in all -> all
      System.monotonic_time(:millisecond) > deadline -> flunk("Gate did not end: #{inspect(all)}")
      true -> started(player, all, deadline)
    end
  end

  # A caster with nothing on cooldown.
  defp ready(ctx) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &put_in(&1.player_info[ctx.player].caster, BezgelorWorld.Spell.Caster.new())
    )
  end

  defp gate(tier) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(@gate, tier)
    id
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp auras(ctx), do: Map.values(Map.get(info(ctx), :auras) || %{})
  defp aura(ctx, spell4_id), do: Enum.find(auras(ctx), &(&1.spell4_id == spell4_id))
  defp count(started, spell4_id), do: Enum.count(started, &(&1 == spell4_id))

  defp speed(ctx) do
    PlayerResources.effective_properties(info(ctx))[@move_speed] ||
      Store.unit_property_default(@move_speed)
  end

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end
end
