defmodule BezgelorWorld.Spell.RecursiveMatrixFieldTest do
  @moduledoc """
  The Engineer's Recursive Matrix: "Create a 20m field around you, lasting 10s. Allies inside the field receive a Defense
  and a Stalwart" (text 382336). Its rows cast a spell of 10 s on each ally in the circle (41841 at tier 0, 55113 and the
  absorb 70484 at tier 4). They were cast at the press alone, so who walked in later got nothing.

  In the retail logs an ally gets both on walking in, wherever the Engineer is by then, and keeps them to their end on
  walking out. Coming back renews the buff but gives no second absorb, and each ally's buff renews the Engineer's. It is for 4
  allies, and their pets have it besides. A circle counts half a player's hit radius (1 m), so its edge
  is 20.5 m.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.GroundField
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @engineer 17_511
  @ally 17_520
  @centre {1000.0, 10.0, 1000.0}
  @t0 42_572
  @t4 55_099
  @buff 41_841
  @t4_buff 55_113
  @absorb 70_484
  @volatility 6
  @bruiserbot 27_082
  # The Deflect Chance row of 41841 and 55113.
  @deflect 101
  @soon 1_000

  setup do
    {zone, world} = start_zone()
    engineer = player_at(zone, @engineer, 0.0, class: 2, health: 1_000_000)
    {:ok, zone: zone, world: world, engineer: engineer}
  end

  test "the rule is for a class's field round its caster that casts its spells on each ally in it" do
    gives? = fn id ->
      {:ok, spell4} = Store.get(:spells, id)
      GroundField.casts_on_entry?(spell4)
    end

    for id <- [@t0, @t4, 55_096, 55_097, 55_098, 55_100, 55_101, 55_102, 55_103],
        do: assert(gives?.(id), "Spell4 #{id}")

    # Rows that last (Energy Auger's speed, Defense Grid, Soldier's March, Shield Boost, Power Link's mark), that tick
    # (Rejuvenator, Restrictor), Electro-Drill's, which passes over foes, and an area with no duration (Mending Probes).
    for id <- [82_830, 54_475, 59_779, 55_919, 79_790, 40_664, 38_287, 87_970, 41_333],
        do: refute(gives?.(id), "Spell4 #{id}")
  end

  test "an ally just inside the edge gets it, one just outside does not, at the press and later",
       ctx do
    inside = ally(ctx, 1, 20.4)
    outside = ally(ctx, 2, 20.6)
    comes = ally(ctx, 3, 30.0)
    press(ctx, @t0)
    eventually(fn -> has?(ctx, inside, @buff) end)

    walk(ctx, comes, 20.6)
    Process.sleep(600)
    refute has?(ctx, comes, @buff)
    refute has?(ctx, outside, @buff)
    walk(ctx, comes, 20.4)
    eventually(fn -> has?(ctx, comes, @buff) end, @soon, "the ally who walked in got nothing")
  end

  test "who walks in at 3 s has its own 10 s from then, and their client is told", ctx do
    ally = ally(ctx, 1, 30.0)
    press(ctx, @t0)
    eventually(fn -> has?(ctx, ctx.engineer, @buff) end)
    Process.sleep(3_000)
    refute has?(ctx, ally, @buff)

    flush_sent()
    walk(ctx, ally, 10.0)
    eventually(fn -> has?(ctx, ally, @buff) end, @soon, "the ally who walked in got nothing")
    assert_in_delta left_ms(ctx, ally, @buff), 10_000, 600

    # The spell cast on the ally has rows for the Engineer too (targetFlags 3): theirs begins anew, as in the retail log.
    assert_in_delta left_ms(ctx, ctx.engineer, @buff), 10_000, 600

    assert [_once] = shown(collect(300, @engineer), ctx.engineer, @buff),
           "the Engineer's was not renewed once"

    packets = collect(300, @ally + 1)
    assert [cast] = shown(packets, ally, @buff), "the client was not told of it once"
    # (what a Go says is left of the row: 10 s)
    assert_in_delta cast.time_remaining, 10_000, 600

    # The field has looked many times since: still that one.
    walk(ctx, ally, 12.0)
    Process.sleep(1_500)
    assert shown(collect(0, @ally + 1), ally, @buff) == []
    assert [_] = held(ctx, ally, @buff)
  end

  test "tier 4: who walks in gets the absorb as well, and no second one by stepping out and in",
       ctx do
    ally = ally(ctx, 1, 30.0)
    volatility(ctx, 50)
    press(ctx, @t4)
    eventually(fn -> has?(ctx, ctx.engineer, @absorb) end)

    walk(ctx, ally, 10.0)

    eventually(
      fn -> has?(ctx, ally, @absorb) and has?(ctx, ally, @t4_buff) end,
      @soon,
      "the ally who walked in got no absorb"
    )

    before = held(ctx, ally, @absorb)
    own = held(ctx, ctx.engineer, @absorb)

    walk(ctx, ally, 30.0)
    Process.sleep(600)
    assert held(ctx, ally, @absorb) == before, "walking out touched the absorb"
    walk(ctx, ally, 10.0)
    Process.sleep(600)
    assert held(ctx, ally, @absorb) == before, "coming back changed the absorb"
    assert left_ms(ctx, ally, @t4_buff) > 9_000, "coming back did not renew the buff"
    assert held(ctx, ctx.engineer, @absorb) == own, "the Engineer got a new absorb"

    # Used up: it stays gone.
    spend(ctx, ally, @absorb)
    walk(ctx, ally, 30.0)
    Process.sleep(600)
    walk(ctx, ally, 10.0)
    Process.sleep(600)
    refute has?(ctx, ally, @absorb), "stepping out and in gave a new absorb"
  end

  test "who had it at the press and used it up gets no second one", ctx do
    ally = ally(ctx, 1, 10.0)
    volatility(ctx, 50)
    press(ctx, @t4)
    eventually(fn -> has?(ctx, ally, @absorb) end)
    spend(ctx, ally, @absorb)
    Process.sleep(600)
    refute has?(ctx, ally, @absorb)
    walk(ctx, ally, 30.0)
    Process.sleep(600)
    walk(ctx, ally, 10.0)
    Process.sleep(600)
    refute has?(ctx, ally, @absorb), "stepping out and in gave a new absorb"
  end

  test "who was blocked at the press, or on walking in, still gets their first absorb later",
       ctx do
    at_press = ally(ctx, 1, 10.0)
    later = ally(ctx, 2, 30.0)
    volatility(ctx, 90)
    press(ctx, @t4)
    eventually(fn -> has?(ctx, at_press, @t4_buff) end)
    walk(ctx, later, 10.0)
    eventually(fn -> has?(ctx, later, @t4_buff) end)
    Process.sleep(300)
    refute has?(ctx, at_press, @absorb)
    refute has?(ctx, later, @absorb)

    volatility(ctx, 50)
    for ally <- [at_press, later], do: walk(ctx, ally, 30.0)
    Process.sleep(600)
    for ally <- [at_press, later], do: walk(ctx, ally, 10.0)

    for {ally, when_blocked} <- [{at_press, "at the press"}, {later, "on walking in"}],
        do:
          eventually(
            fn -> has?(ctx, ally, @absorb) end,
            @soon,
            "blocked #{when_blocked}: no first absorb later"
          )

    # That was their one.
    for ally <- [at_press, later], do: spend(ctx, ally, @absorb)
    for ally <- [at_press, later], do: walk(ctx, ally, 30.0)
    Process.sleep(600)
    for ally <- [at_press, later], do: walk(ctx, ally, 10.0)
    Process.sleep(600)
    for ally <- [at_press, later], do: refute(has?(ctx, ally, @absorb), "a second absorb")
  end

  test "a bot takes none of the 4 places, at the press or later, and has it besides", ctx do
    bot = bot(ctx)
    [first | _] = four = for n <- 1..4, do: ally(ctx, n, 10.0 + n)
    fifth = ally(ctx, 5, 30.0)
    put(ctx, bot, 3.0)
    press(ctx, @t0, 2)
    eventually(fn -> has?(ctx, bot, @buff) end, @soon, "the bot got nothing at the press")

    eventually(
      fn -> Enum.all?(four, &has?(ctx, &1, @buff)) end,
      @soon,
      "the bot took an ally's place at the press"
    )

    # With 3 allies and the bot inside, one place is free, and with 4 none.
    walk(ctx, first, 30.0)
    Process.sleep(600)
    put(ctx, bot, 3.0)
    walk(ctx, fifth, 10.0)
    eventually(fn -> has?(ctx, fifth, @buff) end, @soon, "the bot held a place later")
    sixth = ally(ctx, 6, 30.0)
    walk(ctx, sixth, 10.0)
    Process.sleep(600)
    refute has?(ctx, sixth, @buff), "a fifth ally got a place"
  end

  test "a bot who comes in while 4 allies are inside has it", ctx do
    bot = bot(ctx)
    four = for n <- 1..4, do: ally(ctx, n, 5.0 + n)
    put(ctx, bot, 60.0)
    press(ctx, @t0, 2)
    eventually(fn -> Enum.all?(four, &has?(ctx, &1, @buff)) end)
    refute has?(ctx, bot, @buff)

    eventually(
      fn -> put(ctx, bot, 10.0) && has?(ctx, bot, @buff) end,
      @soon,
      "the bot who came in got nothing"
    )
  end

  test "who walks out keeps it to its end", ctx do
    ally = ally(ctx, 1, 10.0)
    press(ctx, @t0)
    eventually(fn -> has?(ctx, ally, @buff) end)
    left = left_ms(ctx, ally, @buff)
    Process.sleep(2_000)
    walk(ctx, ally, 30.0)
    Process.sleep(1_000)
    assert_in_delta left_ms(ctx, ally, @buff), left - 3_000, 400
  end

  test "the field goes with the Engineer", ctx do
    met = ally(ctx, 1, 40.0)
    behind = ally(ctx, 2, -25.0)
    press(ctx, @t0)
    eventually(fn -> has?(ctx, ctx.engineer, @buff) end)
    walk(ctx, ctx.engineer, 30.0)

    eventually(
      fn -> has?(ctx, met, @buff) end,
      @soon,
      "the ally the Engineer came to got nothing"
    )

    # Where the Engineer was is no field any more.
    walk(ctx, behind, 0.0)
    Process.sleep(600)
    refute has?(ctx, behind, @buff)
  end

  test "who walks in after its 10 s gets nothing", ctx do
    ally = ally(ctx, 1, 30.0)
    press(ctx, @t0)
    eventually(fn -> has?(ctx, ctx.engineer, @buff) end)
    Process.sleep(10_400)
    walk(ctx, ally, 10.0)
    Process.sleep(800)
    refute has?(ctx, ally, @buff)
  end

  test "it is for 4 at a time: a fifth gets it once one of them is out", ctx do
    [first | _] = four = for n <- 1..4, do: ally(ctx, n, 5.0 + n)
    fifth = ally(ctx, 5, 30.0)
    press(ctx, @t0)
    eventually(fn -> Enum.all?(four, &has?(ctx, &1, @buff)) end)
    walk(ctx, fifth, 10.0)
    Process.sleep(600)
    refute has?(ctx, fifth, @buff)
    walk(ctx, first, 30.0)
    eventually(fn -> has?(ctx, fifth, @buff) end, @soon, "the free place was not given")
  end

  test "the Engineer has it once; a bot who walks in has it, a foe has not", ctx do
    bot = bot(ctx)
    foe = spawn_creature(ctx.world, ahead(@centre, 0.0, 8.0), level: 50, health: 1_000_000)
    put(ctx, bot, 60.0)
    press(ctx, @t0, 2)
    eventually(fn -> has?(ctx, ctx.engineer, @buff) end)
    refute has?(ctx, bot, @buff)

    eventually(
      fn -> put(ctx, bot, 10.0) && has?(ctx, bot, @buff) end,
      @soon,
      "the bot who came in got nothing"
    )

    Process.sleep(600)
    assert [_] = held(ctx, ctx.engineer, @buff)
    refute has?(ctx, foe, @buff)
  end

  # (once its summon's global cooldown is over)
  defp bot(ctx) do
    cast(ctx.zone, ctx.engineer, @bruiserbot, ctx.engineer)

    bot =
      eventually(fn ->
        List.first(Map.keys(zone_state(ctx.zone).player_info[ctx.engineer][:pets] || %{}))
      end)

    Process.sleep(1_200)
    bot
  end

  defp ally(ctx, n, metres), do: player_at(ctx.zone, @ally + n, metres)

  defp player_at(zone, id, metres, opts \\ []),
    do:
      enter_player(
        zone,
        id,
        Keyword.merge([level: 50, position: ahead(@centre, 0.0, metres)], opts)
      )

  defp press(ctx, spell4_id, n \\ 1), do: cast(ctx.zone, ctx.engineer, {:spell4, spell4_id}, 0, n)
  defp walk(ctx, guid, metres), do: move(ctx.zone, guid, ahead(@centre, 0.0, metres))

  # (a bot that walks is where its move has it, whatever its entity's position says)
  defp put(ctx, guid, metres) do
    place = ahead(@centre, 0.0, metres)

    :ok =
      Instance.update_creature(
        ctx.zone,
        guid,
        &(&1 |> Map.delete(:move) |> put_in([:entity, Access.key(:position)], place))
      )
  end

  # The absorb asks for a Volatility of 30 to 70 (prerequisite 38897).
  defp volatility(ctx, n) do
    now = zone_state(ctx.zone).player_info[ctx.engineer].vitals[@volatility] || 0
    Instance.change_vital(ctx.zone, ctx.engineer, @volatility, n - now)
  end

  # The unit's auras of a spell, but for the ones that only look: the Deflect Chance row, or the absorb.
  defp held(ctx, guid, spell4_id) do
    unit = zone_state(ctx.zone).player_info[guid] || creature(ctx.zone, guid) || %{}

    for {id, %{spell4_id: ^spell4_id} = aura} <- Map.get(unit, :auras) || %{},
        spell4_id == @absorb or aura[:modifier][:property] == @deflect,
        do: {id, aura.expires_at}
  end

  defp has?(ctx, guid, spell4_id), do: held(ctx, guid, spell4_id) != []

  defp left_ms(ctx, guid, spell4_id) do
    [{_id, expires_at}] = held(ctx, guid, spell4_id)
    expires_at - System.monotonic_time(:millisecond)
  end

  defp spend(ctx, guid, spell4_id) do
    ids = for {id, _} <- held(ctx, guid, spell4_id), do: id
    {world_id, instance} = ctx.zone

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance)), fn state ->
      update_in(state.player_info[guid].auras, &Map.drop(&1, ids))
    end)
  end

  # What the ServerSpellGo of each cast of `spell4_id` in `packets` lists for the unit: its first row there.
  defp shown(packets, guid, spell4_id) do
    casts =
      for {:server_spell_start, bin} <- packets,
          start = Decode.start(bin),
          start.spell4_id == spell4_id,
          into: MapSet.new(),
          do: start.server_unique_id

    for {:server_spell_go, bin} <- packets,
        go = Decode.go(bin),
        go.server_unique_id in casts,
        %{unit_id: ^guid, effects: [effect | _]} <- go.targets,
        do: effect
  end
end
