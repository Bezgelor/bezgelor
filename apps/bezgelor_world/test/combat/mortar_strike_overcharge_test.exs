defmodule BezgelorWorld.Combat.MortarStrikeOverchargeTest do
  @moduledoc """
  Mortar Strike's Tier 4 in a real zone instance (GitHub #2911). Text 491672: "Dealing direct damage with
  Target Acquisition grants Overcharge for 5s. Overcharge: Mortar Strike costs ... Volatility and the
  cooldown is reduced by `$(eff=200534.data03msfabs)`s", 2 s.

  Overcharge is 77119. "Remove Mortar Strike" (77128), while the caster is under it (Prerequisite 35923),
  takes it off and casts "Cooldown reduction" (77135, row 200534) 50 ms later. No client row casts 77128
  (`Spell.DesignedLinks.on_finish/1`). A Spell4's tier index is one more than the displayed tier: 5 is Tier 4.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.DesignedLinks
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 88_291
  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @volatility 6

  @mortar 25_739
  @target_acquisition 22_652
  @on_start 58_450
  @overcharge 77_119
  @spend 77_128
  @reduction 77_135
  # Another ability of the Engineer's (Bio Shell), whose running cooldown must not change.
  @other 41_341

  setup do
    # Overcharge comes from the Engineer's On Start passive; the tests' config has the passives off.
    before = Application.get_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, true)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :innate_passives, before)
      Persistence.reset(@id)
    end)

    packet_log()
    {zone, world_id} = start_zone()
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 10.0), health: 50_000_000, level: 50)
    {:ok, zone: zone, foe: foe}
  end

  test "Tier 4: the Mortar Strike after a Target Acquisition hit is free and back 2 s sooner",
       ctx do
    ctx = engineer(ctx, 5)
    acquire(ctx)
    eventually(fn -> aura?(ctx, @overcharge) end, 5_000, "Target Acquisition gave no Overcharge")

    shot = mortar(ctx, 55_504, 2)
    assert shot.spent < 5
    assert_in_delta shot.cooldown, 8_000, 150
    assert shot.other_unchanged?
    assert Enum.count(shot.started, &(&1 == @reduction)) == 1
  end

  test "Overcharge is one Mortar Strike's: the next one costs 25 and has its whole cooldown",
       ctx do
    ctx = engineer(ctx, 5)
    overcharge(ctx)
    assert_in_delta mortar(ctx, 55_504, 1).cooldown, 8_000, 150
    refute aura?(ctx, @overcharge)

    second = mortar(ctx, 55_504, 2)
    assert second.spent > 20
    assert_in_delta second.cooldown, 10_000, 150
    refute @reduction in second.started
  end

  test "Tier 4 without a Target Acquisition hit: the whole cost and cooldown", ctx do
    shot = ctx |> engineer(5) |> mortar(55_504, 1)
    assert shot.spent > 20
    assert_in_delta shot.cooldown, 10_000, 150
    refute @reduction in shot.started
  end

  test "Tier 3 after a Target Acquisition hit: the whole cost and cooldown", ctx do
    ctx = engineer(ctx, 4)
    health = foe_health(ctx)
    acquire(ctx)
    eventually(fn -> foe_health(ctx) < health end, 5_000, "Target Acquisition did not hit")
    Process.sleep(200)
    refute aura?(ctx, @overcharge)

    shot = mortar(ctx, 55_503, 2)
    assert shot.spent > 20
    assert_in_delta shot.cooldown, 10_000, 150
    refute @spend in shot.started
  end

  test "each tier index from 5 up spends Overcharge, and none below" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@mortar, tier)
      expected = if tier >= 5, do: [@spend], else: []
      assert DesignedLinks.on_finish(spell4) == expected, "tier index #{tier}"
    end
  end

  # -- the player ------------------------------------------------------------------------------

  defp engineer(ctx, tier) do
    set = %{
      ActionSets.empty_set()
      | slots: %{0 => @mortar, 1 => @target_acquisition},
        tiers: %{@mortar => tier, @target_acquisition => 1}
    }

    :ok = Persistence.save(@id, %{ActionSets.new_state() | sets: %{0 => set, 1 => set}})

    player =
      enter_player(ctx.zone, @id, class: @engineer, level: 50, position: @pos, health: 1_000_000)

    ctx = Map.put(ctx, :player, player)
    eventually(fn -> aura?(ctx, @on_start) end, 5_000, "the On Start passive never came on")
    ctx
  end

  defp acquire(ctx), do: cast(ctx.zone, ctx.player, @target_acquisition, ctx.foe, 1)

  defp overcharge(ctx) do
    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: @overcharge,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> aura?(ctx, @overcharge) end, 2_000, "no Overcharge")
  end

  # One Mortar Strike at 80 Volatility with no cooldown of its own running: the Volatility it took, its
  # cooldown from the press (ms) once the 50 ms of row 200540 are over, and the spells it started.
  defp mortar(ctx, spell4_id, n) do
    eventually(fn ->
      now = System.monotonic_time(:millisecond)
      Enum.all?(Map.values(info(ctx).caster.global_cooldowns), &(&1 <= now))
    end)

    other = System.monotonic_time(:millisecond) + 60_000

    update_info(ctx, fn info ->
      cooldowns = info.caster.cooldowns |> Map.delete(spell4_id) |> Map.put(@other, other)
      info = put_in(info, [:vitals, @volatility], 80.0)
      %{info | caster: %{info.caster | cooldowns: cooldowns}}
    end)

    flush_sent()
    pressed = System.monotonic_time(:millisecond)
    cast(ctx.zone, ctx.player, @mortar, ctx.foe, n)

    eventually(
      fn -> info(ctx).caster.cooldowns[spell4_id] end,
      2_000,
      "Mortar Strike did not go off"
    )

    spent = 80.0 - info(ctx).vitals[@volatility]
    started = for {:server_spell_start, data} <- collect(400, @id), do: start_of(data)
    cooldowns = info(ctx).caster.cooldowns

    %{
      spent: spent,
      cooldown: cooldowns[spell4_id] - pressed,
      other_unchanged?: cooldowns[@other] == other,
      started: started
    }
  end

  defp aura?(ctx, spell4_id),
    do: Enum.any?(Map.values(Map.get(info(ctx), :auras) || %{}), &(&1.spell4_id == spell4_id))

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]

  defp foe_health(ctx), do: creature(ctx.zone, ctx.foe).entity.health

  defp update_info(ctx, fun) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &update_in(&1.player_info[ctx.player], fun)
    )
  end

  defp start_of(data) do
    {:ok, _id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    spell4
  end
end
