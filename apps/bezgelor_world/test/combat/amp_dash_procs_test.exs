defmodule BezgelorWorld.Combat.AmpDashProcsTest do
  @moduledoc """
  AMPs that act when the player dashes (Proc trigger 124, `Spell.Procs`), in a real zone
  instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it (a
  `{:spec_auras, ...}` message), the player dashes (`Instance.mobility/3`, as the ClientDash
  handler does), and the AMP's proc shows as the player's cast of its spell (ServerSpellStart)
  and the buff on the player. The proc keeps its window (dataBits04, dataBits05), and Tactician's
  dash row stays off (its tooltip names only standing still).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}

  # Speed Burst (Warrior AMP 151): augment 59129, proc row 141791 casts the Swiftness 60984,
  # twice per 1000 ms ("Dashing grants a Swiftness for 4s ... Stacks 2 times").
  @speed_burst 151
  @swiftness 60_984
  # Dash for Heals! (Stalker AMP 879): augment 59415, proc row 148207 casts the Beacon 61027,
  # once per 1000 ms ("Dashing grants a Beacon").
  @dash_for_heals 879
  @beacon 61_027
  # Tactician (Esper AMP 451): augment 57745 carries dash row 227048 (proxy 86934) besides its
  # movement rows.
  @tactician 451
  @tactician_delay 86_934

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # A level 50 player of `class`, with `amp`'s augment spell on when given.
  defp dasher(ctx, class, id, amp) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos, health: 1_000_000)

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

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  defp has_aura?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))

  # Poll for the buff for 2 s; on failure name the auras the player does have.
  defp assert_aura(ctx, player, spell4, name) do
    deadline = System.monotonic_time(:millisecond) + 2_000

    Stream.repeatedly(fn ->
      Process.sleep(50)
      has_aura?(ctx, player, spell4) or System.monotonic_time(:millisecond) > deadline
    end)
    |> Enum.find(& &1)

    assert has_aura?(ctx, player, spell4),
           "no #{name} (#{spell4}) on the player after the dash; its auras: #{inspect(aura_ids(ctx, player))}"
  end

  defp aura_ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end

  # Dash (forward) with a full Dash bar and collect `ms` of packets: the Spell4 ids the player
  # started casting.
  defp dash(ctx, id, player, ms \\ 1_000) do
    Instance.change_vital(ctx.zone, player, Vital.dash(), 200)
    flush_sent()
    Instance.mobility(ctx.zone, player, {:dash, 1})
    sent = collect(ms, id)
    for {:server_spell_start, d} <- sent, {spell4, ^player} <- [start_of(d)], do: spell4
  end

  test "Warrior, Speed Burst: a dash grants the Swiftness", ctx do
    player = dasher(ctx, 1, 901, @speed_burst)

    started = dash(ctx, 901, player)
    assert @swiftness in started, "Speed Burst did not go off on a dash: #{inspect(started)}"
    assert_aura(ctx, player, @swiftness, "Swiftness")
    assert_consistent(ctx.zone, grace_ms: 800)
  end

  # "Stacks 2 times", "$(eff=148125.data03pct) per stack": two dashes in the proc's window (two per
  # 1000 ms) give two stacks, +0.075 Movement Speed (property 100) each.
  test "Warrior, Speed Burst: two dashes stack the Swiftness to +15% Movement Speed", ctx do
    player = dasher(ctx, 1, 907, @speed_burst)

    assert @swiftness in dash(ctx, 907, player, 300)
    assert @swiftness in dash(ctx, 907, player, 300)
    assert_aura(ctx, player, @swiftness, "Swiftness")

    info = zone_state(ctx.zone).player_info[player]
    swiftness = info.auras |> Map.values() |> Enum.find(&(&1.spell4_id == @swiftness))
    assert swiftness.stacks == 2
    assert_in_delta PlayerResources.effective_properties(info)[100], 1.15, 0.0001
  end

  test "Stalker, Dash for Heals!: a dash grants the Beacon", ctx do
    player = dasher(ctx, 5, 902, @dash_for_heals)

    started = dash(ctx, 902, player)
    assert @beacon in started, "Dash for Heals! did not go off on a dash: #{inspect(started)}"
    assert_aura(ctx, player, @beacon, "Beacon")
  end

  test "without the AMP a dash grants no Swiftness", ctx do
    player = dasher(ctx, 1, 903, nil)

    started = dash(ctx, 903, player)
    refute @swiftness in started
    refute has_aura?(ctx, player, @swiftness)
  end

  test "Dash for Heals! goes off once per 1000 ms window, then again after it", ctx do
    player = dasher(ctx, 5, 904, @dash_for_heals)

    assert @beacon in dash(ctx, 904, player, 200)
    refute @beacon in dash(ctx, 904, player, 200), "Dash for Heals! went off twice in its 1000 ms window"

    Process.sleep(1_000)
    assert @beacon in dash(ctx, 904, player), "Dash for Heals! did not go off again after its window"
  end

  test "Tactician's dash row stays off: a dash starts no Tactician delay", ctx do
    player = dasher(ctx, 3, 905, @tactician)

    started = dash(ctx, 905, player)
    refute @tactician_delay in started, "a dash started Tactician's delay proxy: #{inspect(started)}"
  end
end
