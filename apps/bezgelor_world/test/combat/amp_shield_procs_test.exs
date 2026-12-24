defmodule BezgelorWorld.Combat.AmpShieldProcsTest do
  @moduledoc """
  AMPs that hold a buff while the shield is up (Proc trigger 154, `Spell.Procs` `@shield_amps`), in a
  real zone instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it, the
  shield is emptied, and as it regenerates (`Zone.PlayerResources.regen_shield/4`) the AMP's buff
  comes back once the shield passes its condition.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @stalker 5

  # Boost (Stalker AMP 904): augment 59443, row 148323 casts its Empower 61051 while the shield is at
  # least 50% (condition 37078) ("While above ? shields gain an Empower").
  @boost 904
  @boost_empower 61_051
  # Fortify (Warrior AMP 164): augment 59143; its proxy holder 78219 picks one Defense by the shield's
  # level (Tier 3 78221 at 50% and more, Tier 2 78220 at 25-50%, Tier 1 60993 below) and removes the
  # others ("While Shields are active gain a Defense").
  @fortify 164
  # Energy Banks (Warrior AMP 103): augment 59209, row 211144 casts the heal over time 79967 while the
  # shield is at least 50% (14946), which heals (80305) every second below full health ("While above ?
  # shields, restore 100% health every ?s").
  @energy_banks 103
  @banks_hot 79_967
  @fortify_tiers [78_221, 78_220, 60_993]

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp stalker(ctx, id, amp), do: holder(ctx, id, amp, @stalker)

  defp holder(ctx, id, amp, class) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos)
    give_shield(ctx, player)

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

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  # A full shield of 1,000 (property 41, ShieldCapacityMax: a test character wears no shield).
  defp give_shield(ctx, player) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player], fn info ->
        info
        |> Map.put(:properties, Map.put(Map.get(info, :properties) || %{}, 41, 1000.0))
        |> Map.put(:shield, 1000)
      end)
    end)
  end

  # A shield of 1,000 (property 41, ShieldCapacityMax: a test character wears no shield), empty, free
  # to regenerate at once, and without the buff.
  defp empty_shield(ctx, player, without) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player], fn info ->
        auras =
          (Map.get(info, :auras) || %{}) |> Enum.reject(fn {_id, aura} -> aura.spell4_id == without end) |> Map.new()

        properties = Map.put(Map.get(info, :properties) || %{}, 41, 1000.0)

        info
        |> Map.put(:shield, 0)
        |> Map.delete(:shield_hit_at)
        |> Map.put(:auras, auras)
        |> Map.put(:properties, properties)
      end)
    end)
  end

  test "Boost listens for the shield changing" do
    {:ok, %{spell4IdAugment: augment}} = Amps.get(@boost)
    assert augment == 59_443
    aura = %{spell4_id: augment, effect_id: 148_323, proc: %{trigger: 154}}
    assert Procs.listens?(aura)
    assert Procs.watches_shield_changes?(%{1 => aura})
  end

  test "Boost: the Empower comes back as the shield regenerates past half", ctx do
    player = stalker(ctx, 971, @boost)
    empty_shield(ctx, player, @boost_empower)
    refute has?(ctx, player, @boost_empower)

    eventually(
      fn -> has?(ctx, player, @boost_empower) end,
      20_000,
      "no Empower (#{@boost_empower}) while the shield regenerated (#{info(ctx, player).shield}); " <>
        "the player's auras: #{inspect(ids(ctx, player))}"
    )
  end

  test "without the AMP the shield's regeneration grants nothing", ctx do
    player = stalker(ctx, 972, nil)
    empty_shield(ctx, player, @boost_empower)

    eventually(fn -> info(ctx, player).shield > 0 end, 20_000, "the shield never regenerated")
    Process.sleep(500)
    refute has?(ctx, player, @boost_empower)
  end

  test "Fortify: a Defense stays while the shield is up", ctx do
    player = holder(ctx, 973, @fortify, 1)

    # Below full, so the shield regenerates and its changes reach the AMP.
    :sys.replace_state(via(ctx.zone), fn state -> put_in(state.player_info[player][:shield], 600) end)

    # What the player holds every 100 ms for 3 s, printed for the log.
    timeline =
      for step <- 0..29 do
        Process.sleep(100)
        held = Enum.filter([78_219 | @fortify_tiers], &has?(ctx, player, &1))
        {step * 100, info(ctx, player).shield, held}
      end

    IO.puts("Fortify timeline (ms, shield, held of 78219/78221/78220/60993): #{inspect(timeline, limit: :infinity)}")

    assert Enum.any?(@fortify_tiers, &has?(ctx, player, &1)),
           "no Fortify Defense on a full shield; the player's auras: #{inspect(ids(ctx, player))}"
  end

  test "Energy Banks: the heal over time runs while the shield is above half", ctx do
    player = holder(ctx, 974, @energy_banks, 1)
    max = player(ctx.zone, player).max_health
    set_player_health(ctx.zone, player, div(max, 2))
    :sys.replace_state(via(ctx.zone), fn state -> put_in(state.player_info[player][:shield], 600) end)

    timeline =
      for step <- 0..29 do
        Process.sleep(100)
        {step * 100, info(ctx, player).shield, player(ctx.zone, player).health, has?(ctx, player, @banks_hot)}
      end

    IO.puts("Energy Banks timeline (ms, shield, health, HoT 79967): #{inspect(timeline, limit: :infinity)}")

    assert has?(ctx, player, @banks_hot), "no heal over time (79967); the player's auras: #{inspect(ids(ctx, player))}"
    # Its heal is 8.333 per level (about 416 at level 50) every second; regeneration alone adds far less.
    assert player(ctx.zone, player).health > div(max, 2) + 800, "the heal over time healed nothing beyond regeneration"
  end
end
