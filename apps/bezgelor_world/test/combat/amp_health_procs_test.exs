defmodule BezgelorWorld.Combat.AmpHealthProcsTest do
  @moduledoc """
  AMPs that act on a health threshold (Proc trigger 40, `Spell.Procs` `@health_amps`), in a real zone
  instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it, the player's
  health is set, and as it regenerates (out of combat, every 250 ms tick) the health change reaches
  the AMP, whose conditions decide the buff.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @esper 3
  @medic 4
  @stalker 5

  # Superiority (Esper AMP 333): augment 57012, row 135903 casts the Empower 57013 while health is at
  # least 70% (28628) ("While above ? Health, gain Empower"); 57013 lasts while 28628 holds.
  @superiority 333
  @superiority_empower 57_013
  # Stay With Me (Medic AMP 635): augment 58892, row 155093 casts the Empower 62966 at 30% health or
  # less (30942), row 186818 removes it above 30% (30943) ("While below ? health gain an Empower").
  @stay_with_me 635
  @stay_empower 62_966
  # That's All You Got? (Stalker AMP 827): augment 41139, row 92096 casts the Defense 41141 when it is
  # not on (15504); the Defense lasts while health is at least 70% (30606) ("While above ? health gain
  # a Defense").
  @thats_all 827
  @thats_all_defense 41_141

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

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  # The aura ids of `spell4` on the player: a cast again gives a new id.
  defp aura_ids(ctx, player, spell4),
    do: for({id, aura} <- auras(ctx, player), aura.spell4_id == spell4, do: id) |> Enum.sort()

  defp percent(ctx, player) do
    %{health: health, max_health: max} = player(ctx.zone, player)
    Float.round(health * 100 / max, 1)
  end

  defp set_percent(ctx, player, pct) do
    max = player(ctx.zone, player).max_health
    set_player_health(ctx.zone, player, div(max * pct, 100))
  end

  # What the player holds every 100 ms for `steps` steps, printed for the log.
  defp timeline(ctx, player, label, spells, steps \\ 20) do
    timeline =
      for step <- 0..(steps - 1) do
        Process.sleep(100)
        {step * 100, percent(ctx, player), Enum.filter(spells, &has?(ctx, player, &1))}
      end

    IO.puts("#{label} timeline (ms, health %, held): #{inspect(timeline, limit: :infinity)}")
    timeline
  end

  test "the health AMPs listen for the holder's health changing; the resurrections do not" do
    for {amp, row} <- [{333, 135_903}, {635, 155_093}, {827, 92_096}, {749, 141_632}, {567, 137_087}] do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      aura = %{spell4_id: augment, effect_id: row, proc: %{trigger: 40}}
      assert Procs.listens?(aura), "AMP #{amp} (#{augment}) does not listen for trigger 40"
      assert Procs.watches_health_changes?(%{1 => aura})
    end

    # The Medic's resurrection (30330, row 95248) has a row on trigger 40 too.
    refute Procs.listens?(%{spell4_id: 30_330, effect_id: 95_248, proc: %{trigger: 40}})
  end

  test "Superiority: the Empower comes above 70% health, stays without being cast again, and goes below", ctx do
    player = holder(ctx, 981, @superiority, @esper)
    set_percent(ctx, player, 80)

    eventually(
      fn -> has?(ctx, player, @superiority_empower) end,
      5_000,
      "no Empower (#{@superiority_empower}) at #{percent(ctx, player)}% health; the player's auras: #{inspect(ids(ctx, player))}"
    )

    first = aura_ids(ctx, player, @superiority_empower)
    timeline(ctx, player, "Superiority above 70%", [@superiority_empower])
    assert aura_ids(ctx, player, @superiority_empower) == first, "the Empower was cast again while it was on"

    set_percent(ctx, player, 50)

    eventually(
      fn -> not has?(ctx, player, @superiority_empower) end,
      5_000,
      "the Empower stayed at #{percent(ctx, player)}% health"
    )

    Process.sleep(1_000)
    refute has?(ctx, player, @superiority_empower), "the Empower came back below 70% health"
  end

  test "without the AMP, health changes grant nothing", ctx do
    player = holder(ctx, 982, nil, @esper)
    set_percent(ctx, player, 80)
    eventually(fn -> percent(ctx, player) > 80.4 end, 5_000, "the player's health never regenerated")
    refute has?(ctx, player, @superiority_empower)
  end

  test "Stay With Me: the Empower comes at 30% health or less and goes above", ctx do
    player = holder(ctx, 983, @stay_with_me, @medic)
    set_percent(ctx, player, 20)

    eventually(
      fn -> has?(ctx, player, @stay_empower) end,
      5_000,
      "no Empower (#{@stay_empower}) at #{percent(ctx, player)}% health; the player's auras: #{inspect(ids(ctx, player))}"
    )

    timeline(ctx, player, "Stay With Me below 30%", [@stay_empower], 10)
    set_percent(ctx, player, 60)

    eventually(
      fn -> not has?(ctx, player, @stay_empower) end,
      5_000,
      "the Empower stayed at #{percent(ctx, player)}% health"
    )
  end

  test "That's All You Got?: no Defense below 70% health, the Defense above", ctx do
    player = holder(ctx, 984, @thats_all, @stalker)

    # The AMP's proxy (row 214771) puts the Defense on at full health, a moment after the AMP's own aura: lowered before that,
    # the health has the Defense come below 70% for the one persistence sweep (250 ms) that takes it off.
    eventually(fn -> has?(ctx, player, @thats_all_defense) end, 5_000, "the AMP never put the Defense on at full health")

    set_percent(ctx, player, 40)

    # Its persistence takes it off.
    eventually(fn -> not has?(ctx, player, @thats_all_defense) end, 5_000, "the Defense stayed at 40% health")

    # Regeneration changes the health every 250 ms: below 70% the Defense must never show up, not even
    # for one persistence sweep.
    below = timeline(ctx, player, "That's All You Got? below 70%", [@thats_all_defense])
    assert Enum.all?(below, fn {_ms, _pct, held} -> held == [] end), "the Defense came below 70% health"

    set_percent(ctx, player, 85)

    eventually(
      fn -> has?(ctx, player, @thats_all_defense) end,
      5_000,
      "no Defense (#{@thats_all_defense}) at #{percent(ctx, player)}% health; the player's auras: #{inspect(ids(ctx, player))}"
    )
  end
end
