defmodule BezgelorWorld.Combat.AbsorbStatTest do
  @moduledoc """
  What a player's absorb has left is sent as Stat 22 (`PlayerResources.show_absorb/3`): the absorb worked on the
  server and no player was told what was left of it. Read back from the packets each player is sent in a real zone
  instance: the holder, one who sees them, and one who arrives later. Whether the client draws a bar from it is not
  tested here (docs/design/designed-values.md).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.DefensiveEffectsCase, only: [passive_attacker: 1, fixed_hit: 5]

  alias BezgelorProtocol.ServerMessages
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @stat_absorb 22
  @pos {1000.0, 10.0, 1000.0}
  # Out of the 200 m within which players are shown to each other.
  @far {1000.0, 10.0, 2000.0}
  @spellslinger 7
  # Runes of Protection's absorb.
  @runes 78_708
  # The spell of the auras landed here with an amount of the test's own.
  @absorb 32_823
  @holder 1_201
  @viewer 1_202
  @late 1_203

  setup do
    packet_log()
    {zone, _world} = start_zone()
    holder = enter_player(zone, @holder, class: @spellslinger, level: 50, position: @pos)
    viewer = enter_player(zone, @viewer, level: 50, position: @pos)
    sent(300)
    {:ok, zone: zone, holder: holder, viewer: viewer}
  end

  defp via({world, instance}), do: Instance.via_tuple(world, instance)
  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.holder]
  defp now, do: System.monotonic_time(:millisecond)
  defp left(ctx), do: PlayerResources.absorb_left(info(ctx), now())

  # The absorbs of the holder each player was told within `ms`: `[{player, :update | :create, value}]`, a create
  # without the stat as nil.
  defp sent(ms), do: do_sent(now() + ms, [])

  defp do_sent(deadline, acc) do
    receive do
      {:sent, id, :server_entity_stat_update_integer, data} ->
        case ServerMessages.decode(:server_entity_stat_update_integer, data) do
          %{stat: @stat_absorb} = m ->
            do_sent(deadline, [{id, :update, m.unit_id, m.value} | acc])

          _ ->
            do_sent(deadline, acc)
        end

      {:sent, id, :server_entity_create, data} ->
        m = ServerMessages.decode(:server_entity_create, data)
        do_sent(deadline, [{id, :create, m.guid, m.stats[@stat_absorb]} | acc])

      {:sent, _, _, _} ->
        do_sent(deadline, acc)
    after
      max(deadline - now(), 0) -> Enum.reverse(acc)
    end
  end

  defp updates(sent, ctx, player),
    do: for({^player, :update, unit, value} <- sent, unit == ctx.holder, do: value)

  defp creates(sent, ctx, player),
    do: for({^player, :create, unit, value} <- sent, unit == ctx.holder, do: value)

  defp assert_told(ctx, expected, what, ms \\ 600) do
    sent = sent(ms)

    for {who, player} <- [{"the holder", @holder}, {"the other player", @viewer}] do
      told = updates(sent, ctx, player)

      assert told == expected,
             "#{what}: #{who} should be told Stat 22 (absorb left) #{inspect(expected)}, was told #{inspect(told)}"
    end
  end

  # An absorb as a player casts it. Returns its amount.
  defp grant(ctx) do
    Instance.cast_spell(ctx.zone, ctx.holder, %{
      spell4_id: @runes,
      target_id: ctx.holder,
      user_initiated: false
    })

    eventually(fn -> left(ctx) > 0 end, 3_000, "no absorb landed")
    left(ctx)
  end

  defp aura(id, amount, ms, opts \\ %{}) do
    Map.merge(
      %{
        effect_unique_id: id,
        effect_id: id,
        spell4_id: @absorb,
        type: 11,
        cc_state: nil,
        cast_id: id,
        caster_guid: 1,
        duration: ms,
        absorb: amount
      },
      opts
    )
  end

  # An aura as a landed cast puts it on the holder.
  defp land(ctx, aura) do
    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, state} =
        Instance.handle_info(
          {:spell_impact, ctx.holder, ctx.holder, [{:apply_aura, ctx.holder, aura}], nil},
          state
        )

      state
    end)
  end

  defp hit(ctx, amount), do: fixed_hit(ctx.zone, ctx.foe, ctx.holder, 1, amount)
  defp foe(ctx), do: Map.put(ctx, :foe, passive_attacker(ctx.zone))

  test "a cast absorb is told to its holder and to a player who sees them, once", ctx do
    amount = grant(ctx)
    assert_told(ctx, [amount], "granted")
  end

  test "a hit spends it, and the hit that uses it up tells 0", ctx do
    ctx = foe(ctx)
    amount = grant(ctx)
    assert_told(ctx, [amount], "granted")

    hit(ctx, 100)
    rest = left(ctx)
    assert rest > 0 and rest < amount
    assert_told(ctx, [rest], "partly spent")

    hit(ctx, rest + 50)
    assert left(ctx) == 0
    assert_told(ctx, [0], "used up")

    # Nothing left to spend: nothing to tell.
    hit(ctx, 50)
    assert_told(ctx, [], "a hit without an absorb")
  end

  test "every hit tells what it left, also two at once", ctx do
    ctx = foe(ctx)
    land(ctx, aura(9_061, 1_000, 60_000))
    assert_told(ctx, [1_000], "granted")
    hit(ctx, 100)
    first = left(ctx)
    hit(ctx, 100)
    # (the zone's 250 ms tick alone would tell the second only)
    assert_told(ctx, [first, left(ctx)], "two hits")
  end

  test "one that runs out tells 0", ctx do
    land(ctx, aura(9_001, 1_000, 700))
    assert_told(ctx, [1_000], "granted", 300)
    assert_told(ctx, [0], "run out", 1_200)
  end

  test "one that is taken off, or ends with its holder's life, tells 0", ctx do
    amount = grant(ctx)
    assert_told(ctx, [amount], "granted")

    :sys.replace_state(
      via(ctx.zone),
      &Instance.script_effects(&1, {:remove_aura, ctx.holder, @runes})
    )

    assert_told(ctx, [0], "taken off")

    ctx = foe(ctx)
    land(ctx, aura(9_002, 1_000, 60_000))
    assert_told(ctx, [1_000], "granted again")
    land(ctx, aura(9_003, 400, 60_000, %{caster_guid: 2}))
    assert_told(ctx, [], "a smaller absorb behind it")

    :sys.replace_state(
      via(ctx.zone),
      &Instance.script_effects(&1, {:damage, ctx.holder, 1_000_000, ctx.foe})
    )

    eventually(fn -> player(ctx.zone, ctx.holder).health == 0 end, 2_000, "the holder lives")
    assert_told(ctx, [0], "died")
  end

  test "a larger one takes over, and the smaller one shows again when it breaks", ctx do
    ctx = foe(ctx)
    land(ctx, aura(9_011, 500, 60_000))
    assert_told(ctx, [500], "granted")
    land(ctx, aura(9_012, 800, 60_000, %{caster_guid: 2}))
    assert_told(ctx, [800], "a larger one of another caster")
    hit(ctx, 900)
    assert_told(ctx, [500], "the larger one broken")
  end

  test "a recast tells only what changed, and its kept deadline tells 0 while the aura lasts",
       ctx do
    land(ctx, aura(9_021, 1_000, 900, %{effect_id: 1}))
    assert_told(ctx, [1_000], "granted", 200)

    # A weaker recast keeps the larger remainder and its deadline (`PlayerResources.add_absorb/3`).
    land(ctx, aura(9_022, 600, 60_000, %{effect_id: 1}))
    assert_told(ctx, [], "a weaker recast", 200)
    assert_told(ctx, [0], "the kept deadline", 1_300)
    assert is_map_key(info(ctx).auras, 9_022)

    land(ctx, aura(9_023, 700, 60_000, %{effect_id: 1}))
    assert_told(ctx, [700], "refreshed", 300)
  end

  test "a player who arrives later is shown it with the unit, and hears of it from then on",
       ctx do
    ctx = foe(ctx)
    land(ctx, aura(9_031, 1_000, 60_000))
    hit(ctx, 100)
    rest = left(ctx)
    sent(300)

    enter_player(ctx.zone, @late, level: 50, position: @pos)
    sent = sent(600)
    created = creates(sent, ctx, @late)

    assert created == [rest],
           "the unit's create should carry Stat 22 = #{rest}, carried #{inspect(created)}"

    assert updates(sent, ctx, @viewer) == []

    hit(ctx, 100)
    assert updates(sent(600), ctx, @late) == [left(ctx)]
  end

  test "a player who comes back into view is shown what is left by then", ctx do
    ctx = foe(ctx)
    land(ctx, aura(9_041, 1_000, 60_000))
    move(ctx.zone, ctx.viewer, @far)
    :ok = Instance.sync_player_views(ctx.zone)
    sent(600)

    hit(ctx, 100)
    sent = sent(600)
    assert updates(sent, ctx, @holder) == [left(ctx)]
    assert updates(sent, ctx, @viewer) == [], "told of a unit out of view"

    move(ctx.zone, ctx.viewer, @pos)
    :ok = Instance.sync_player_views(ctx.zone)
    assert creates(sent(600), ctx, @viewer) == [left(ctx)]
  end

  test "a holder who leaves the zone comes back without it", ctx do
    land(ctx, aura(9_051, 1_000, 60_000))
    assert_told(ctx, [1_000], "granted")
    {:ok, _} = Instance.leave(ctx.zone, ctx.holder)
    enter_player(ctx.zone, @holder, class: @spellslinger, level: 50, position: @pos)
    assert left(ctx) == 0
    assert creates(sent(600), ctx, @viewer) == [nil]
  end
end
