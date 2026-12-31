defmodule BezgelorWorld.Combat.PowerLinkRangeTest do
  @moduledoc """
  The Warrior's Power Link in a real zone: "While active, you and nearby party members deal ... increased damage".

  The press casts 79790 (79824 at tier 8), an endless Aura round the Warrior (25 m, 40 m at tier 8) whose Fluff row marks
  the allies in range; every 250 ms the toggle casts the buff (79787, 79798 at tier 8) on the same circle, and its rows
  last while the holder is under 79790 or 79824 (prerequisite 37409). The mark was given at the press alone: an ally who
  left kept both for good, also once the Warrior had switched off, and one who came had the buff on and off.

  A circle counts half a player's hit radius (1 m), so its edge is 25.5 m and 40.5 m.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.AoeTargets
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @centre {1000.0, 10.0, 1000.0}
  @warrior 17_411
  @ally 17_420
  @t0 %{press: 53_599, mark: 79_790, buff: 79_787}
  @t8 %{press: 57_722, mark: 79_824, buff: 79_798}
  @kinetic_energy 6
  # Two looks of 250 ms, and what the zone needs to act on them.
  @soon 1_000

  # That Power Link is for the party alone is a rule of its own (`AoeTargets.for_party?/1`): without it whoever leaves the
  # group is still an ally in range.
  @party_rule Code.ensure_loaded?(AoeTargets) and function_exported?(AoeTargets, :for_party?, 1)

  setup do
    {zone, world} = start_zone()
    warrior = player_at(zone, @warrior, 0.0, class: 1, health: 1_000_000)
    {:ok, zone: zone, world: world, warrior: warrior}
  end

  for {name, link, edge} <- [
        {"tier 0", Macro.escape(@t0), 25.5},
        {"tier 8", Macro.escape(@t8), 40.5}
      ] do
    test "#{name}: a party member just inside the edge has the buff, one just outside does not",
         ctx do
      link = unquote(link)
      inside = member(ctx, 1, unquote(edge) - 0.1)
      outside = member(ctx, 2, unquote(edge) + 0.1)
      party([1, 2])
      press(ctx, link)

      eventually(fn -> linked?(ctx, inside, link) end)
      Process.sleep(600)
      assert linked?(ctx, inside, link)
      assert free?(ctx, outside, link)
    end
  end

  test "who walks out loses it, and has it again on coming back", ctx do
    ally = member(ctx, 1, 10.0)
    party([1])
    press(ctx, @t0)
    eventually(fn -> linked?(ctx, ally, @t0) end)

    walk(ctx, ally, 30.0)

    eventually(
      fn -> free?(ctx, ally, @t0) end,
      @soon,
      "the ally who left the range kept Power Link"
    )

    Process.sleep(600)
    assert free?(ctx, ally, @t0)
    assert linked?(ctx, ctx.warrior, @t0)

    walk(ctx, ally, 10.0)

    eventually(
      fn -> linked?(ctx, ally, @t0) end,
      @soon,
      "the ally who came back got no Power Link"
    )
  end

  test "who walks in has it from then on without a break, and their client is told so", ctx do
    ally = member(ctx, 1, 30.0)
    party([1])
    press(ctx, @t0)
    eventually(fn -> linked?(ctx, ctx.warrior, @t0) end)
    assert free?(ctx, ally, @t0)

    flush_sent()
    walk(ctx, ally, 10.0)

    eventually(
      fn -> linked?(ctx, ally, @t0) end,
      @soon,
      "the ally who walked in got no Power Link"
    )

    looks = for _ <- 1..60, do: Process.sleep(25) && linked?(ctx, ally, @t0)
    assert Enum.all?(looks), "Power Link went off in #{Enum.count(looks, &(not &1))} of 60 looks"

    # Each cast of the buff takes the last one's place, and nothing takes the buff off after it.
    assert shown?(collect(0, @ally + 1), ally, @t0.buff)
    walk(ctx, ally, 30.0)
    eventually(fn -> free?(ctx, ally, @t0) end, @soon)

    refute shown?(Process.sleep(100) && collect(0, @ally + 1), ally, @t0.buff, true),
           "the client was not told that the buff ended"
  end

  # The buff's casts and the zone's look at who is in range have each their own beat, so at ten different moments.
  test "whenever someone walks in, the buff stays once it is on", ctx do
    ally = member(ctx, 1, 30.0)
    party([1])
    press(ctx, @t0)
    eventually(fn -> linked?(ctx, ctx.warrior, @t0) end)

    for n <- 1..10 do
      # (it goes down all the time, and below 250 Power Link ends)
      energy = zone_state(ctx.zone).player_info[ctx.warrior].vitals[@kinetic_energy]
      Instance.change_vital(ctx.zone, ctx.warrior, @kinetic_energy, 1_000 - energy)
      Process.sleep(n * 23)
      flush_sent()
      walk(ctx, ally, 10.0)
      eventually(fn -> has?(ctx, ally, @t0.buff) end, @soon)
      looks = for _ <- 1..25, do: Process.sleep(15) && has?(ctx, ally, @t0.buff)
      assert linked?(ctx, ctx.warrior, @t0), "entry #{n}: the Warrior's own Power Link ended"
      assert Enum.all?(looks), "entry #{n}: the buff went off again"
      # (on and off within one tick no look at the zone sees, but the client is sent both)
      assert put_out(collect(0, @ally + 1), ally, @t0.buff) == 0,
             "entry #{n}: the client saw the buff go off"

      walk(ctx, ally, 30.0)
      eventually(fn -> free?(ctx, ally, @t0) end, @soon)
    end
  end

  test "who walks out loses the buff with the mark, not a look later", ctx do
    ally = member(ctx, 1, 10.0)
    party([1])
    press(ctx, @t0)

    for n <- 1..3 do
      eventually(fn -> linked?(ctx, ally, @t0) end)
      walk(ctx, ally, 30.0)
      # (one look at the zone for both)
      held = fn ->
        auras = zone_state(ctx.zone).player_info[ally].auras

        for {_id, aura} <- auras,
            aura.spell4_id in [@t0.mark, @t0.buff],
            uniq: true,
            do: aura.spell4_id
      end

      left =
        eventually(
          fn -> with(ids <- held.(), true <- @t0.mark not in ids, do: {:left, ids}) end,
          @soon
        )

      assert left == {:left, []}, "time #{n}: the buff outlived the mark"
      walk(ctx, ally, 10.0)
    end
  end

  test "the client is told of the mark once on walking in, and once that it is gone", ctx do
    ally = member(ctx, 1, 30.0)
    party([1])
    press(ctx, @t0)
    eventually(fn -> linked?(ctx, ctx.warrior, @t0) end)
    Process.sleep(300)

    # The Warrior's cast of the mark, which the ally's client was sent at the press.
    [cast] =
      for {:server_spell_start, bin} <- collect(0, @ally + 1),
          %{spell4_id: 79_790} = start <- [Decode.start(bin)],
          do: start.server_unique_id

    told = fn ->
      Enum.flat_map(collect(0, @ally + 1), fn
        {:server_spell_go, bin} ->
          go = Decode.go(bin)
          if go.server_unique_id == cast and ally in go.target_ids, do: [:on], else: []

        {:server_spell_buff_remove, <<^cast::little-32, count::little-32, rest::binary>>} ->
          for <<id::little-32 <- binary_part(rest, 0, 4 * count)>>, id == ally, do: :off

        _ ->
          []
      end)
    end

    walk(ctx, ally, 10.0)
    eventually(fn -> linked?(ctx, ally, @t0) end, @soon)
    Process.sleep(900)
    assert told.() == [:on]
    walk(ctx, ally, 30.0)
    eventually(fn -> free?(ctx, ally, @t0) end, @soon)
    Process.sleep(600)
    assert told.() == [:off]
  end

  test "the Warrior who walks away takes it along", ctx do
    left = member(ctx, 1, 10.0)
    met = member(ctx, 2, 40.0)
    party([1, 2])
    press(ctx, @t0)
    eventually(fn -> linked?(ctx, left, @t0) end)

    walk(ctx, ctx.warrior, 40.0)
    eventually(fn -> free?(ctx, left, @t0) end, @soon, "the ally left behind kept Power Link")

    eventually(
      fn -> linked?(ctx, met, @t0) end,
      @soon,
      "the ally the Warrior came to got no Power Link"
    )

    assert linked?(ctx, ctx.warrior, @t0)
  end

  for {name, link} <- [{"tier 0", Macro.escape(@t0)}, {"tier 8", Macro.escape(@t8)}] do
    test "#{name}: the second press ends it on the allies too", ctx do
      link = unquote(link)
      ally = on_ally(ctx, link)
      # (its cooldown is 1 s)
      Process.sleep(1_100)
      press(ctx, link, 2)
      eventually(fn -> free?(ctx, ctx.warrior, link) end, 2_000)
      ends(ctx, ally, link, "switching off left it on the ally")
    end
  end

  test "it ends on the allies when the Kinetic Energy runs out", ctx do
    ally = on_ally(ctx, @t0)
    Instance.change_vital(ctx.zone, ctx.warrior, @kinetic_energy, -900)
    ends(ctx, ally, @t0, "it stayed on the ally with the Warrior out of energy")
  end

  test "it ends on the allies when the Warrior dies", ctx do
    ally = on_ally(ctx, @t0)
    foe = spawn_creature(ctx.world, ahead(@centre, 0.0, 60.0), health: 1_000_000, level: 50)
    health = player(ctx.zone, ctx.warrior).health

    hit =
      {:creature_spell_impact, foe, ctx.warrior, [{:damage, ctx.warrior, health * 10, nil}], nil}

    send(zone_pid(ctx.zone), hit)
    eventually(fn -> player(ctx.zone, ctx.warrior).health == 0 end)
    ends(ctx, ally, @t0, "it stayed on the ally of a dead Warrior")
  end

  test "it ends on the allies when the Warrior leaves the zone", ctx do
    ally = on_ally(ctx, @t0)
    Instance.leave(ctx.zone, ctx.warrior)
    ends(ctx, ally, @t0, "it stayed on the ally with the Warrior gone")
  end

  test "an ally between two Warriors keeps it until both are out of range", ctx do
    second = player_at(ctx.zone, @ally + 9, 40.0, class: 1, health: 1_000_000)
    ally = member(ctx, 1, 20.0)
    party([1, 9])
    press(ctx, @t0)
    press(%{ctx | warrior: second}, @t0)
    eventually(fn -> linked?(ctx, ally, @t0) end)
    Process.sleep(600)

    walk(ctx, ctx.warrior, -40.0)
    looks = for _ <- 1..40, do: Process.sleep(25) && has?(ctx, ally, @t0.buff)
    assert List.last(looks), "the ally lost the second Warrior's Power Link with the first's"

    walk(ctx, second, 90.0)
    ends(ctx, ally, @t0, "the ally kept it with both Warriors gone")
  end

  if not @party_rule,
    do: @tag(skip: "Power Link is for the party alone once AoeTargets.for_party?/1 is there")

  test "who leaves the group loses it, and a stranger and the party's bot never have it", ctx do
    stranger = member(ctx, 2, 10.0)
    bot = spawn_creature(ctx.world, ahead(@centre, 0.0, 8.0), level: 50, faction: 166)
    :ok = Instance.update_creature(ctx.zone, bot, &Map.put(&1, :owner_guid, ctx.warrior))
    ally = member(ctx, 1, 10.0)
    group = party([1])
    press(ctx, @t0)
    eventually(fn -> linked?(ctx, ally, @t0) end)
    Process.sleep(600)
    assert free?(ctx, stranger, @t0)
    assert free?(ctx, bot, @t0)

    Groups.leave_group(@ally + 1, group)
    Groups.sync()
    ends(ctx, ally, @t0, "who left the group kept Power Link")
  end

  # An ally 10 m away under the Warrior's Power Link.
  defp on_ally(ctx, link) do
    ally = member(ctx, 1, 10.0)
    party([1])
    press(ctx, link)
    eventually(fn -> linked?(ctx, ally, link) and linked?(ctx, ctx.warrior, link) end)
    ally
  end

  defp ends(ctx, ally, link, message) do
    eventually(fn -> free?(ctx, ally, link) end, 2_000, message)
    Process.sleep(600)
    assert free?(ctx, ally, link), message
  end

  defp press(ctx, link, n \\ 1) do
    Instance.change_vital(ctx.zone, ctx.warrior, @kinetic_energy, 1_000)
    cast(ctx.zone, ctx.warrior, {:spell4, link.press}, 0, n)
  end

  defp member(ctx, n, metres), do: player_at(ctx.zone, @ally + n, metres)

  defp player_at(zone, id, metres, opts \\ []),
    do:
      enter_player(
        zone,
        id,
        Keyword.merge([level: 50, position: ahead(@centre, 0.0, metres)], opts)
      )

  defp walk(ctx, guid, metres), do: move(ctx.zone, guid, ahead(@centre, 0.0, metres))

  defp linked?(ctx, guid, link), do: has?(ctx, guid, link.mark) and has?(ctx, guid, link.buff)

  defp free?(ctx, guid, link),
    do: not has?(ctx, guid, link.mark) and not has?(ctx, guid, link.buff)

  defp has?(ctx, guid, spell4_id) do
    held = zone_state(ctx.zone).player_info[guid] || creature(ctx.zone, guid) || %{}
    Enum.any?(Map.get(held, :auras) || %{}, fn {_id, aura} -> aura.spell4_id == spell4_id end)
  end

  # How often `packets` take the buff's latest cast off `guid`.
  defp put_out(packets, guid, spell4_id) do
    {_, _, off} =
      Enum.reduce(packets, {nil, [], 0}, fn
        {:server_spell_start, bin}, {latest, ours, off} ->
          start = Decode.start(bin)

          {latest,
           if(start.spell4_id == spell4_id, do: [start.server_unique_id | ours], else: ours), off}

        {:server_spell_go, bin}, {latest, ours, off} ->
          go = Decode.go(bin)

          {if(go.server_unique_id in ours and guid in go.target_ids,
             do: go.server_unique_id,
             else: latest
           ), ours, off}

        {:server_spell_buff_remove, <<cast::little-32, count::little-32, rest::binary>>},
        {latest, ours, off} ->
          targets = for <<id::little-32 <- binary_part(rest, 0, 4 * count)>>, do: id
          {latest, ours, if(cast == latest and guid in targets, do: off + 1, else: off)}

        _packet, acc ->
          acc
      end)

    off
  end

  # Does the client show `guid` the buff once it has read `packets` in order? A ServerSpellGo that lists the unit puts it on,
  # a ServerSpellBuffRemove for the unit's last such cast takes it off.
  defp shown?(packets, guid, spell4_id, before \\ false) do
    Enum.reduce(packets, {before, Process.get(:shown_cast), MapSet.new()}, fn
      {:server_spell_start, bin}, {on, cast, ours} ->
        start = Decode.start(bin)

        {on, cast,
         if(start.spell4_id == spell4_id,
           do: MapSet.put(ours, start.server_unique_id),
           else: ours
         )}

      {:server_spell_go, bin}, {on, cast, ours} ->
        go = Decode.go(bin)

        if go.server_unique_id in ours and guid in go.target_ids,
          do: {true, go.server_unique_id, ours},
          else: {on, cast, ours}

      {:server_spell_buff_remove, <<cast::little-32, count::little-32, rest::binary>>},
      {on, shown, ours} ->
        targets = for <<id::little-32 <- binary_part(rest, 0, 4 * count)>>, do: id
        {on and not (cast == shown and guid in targets), shown, ours}

      _packet, acc ->
        acc
    end)
    |> then(fn {on, cast, _} ->
      Process.put(:shown_cast, cast)
      on
    end)
  end

  # The Warrior and these allies in one group.
  defp party(others) do
    ids = [@warrior | Enum.map(others, &(@ally + &1))]
    Groups.sync()
    {:ok, group} = Groups.form_group(ids, @warrior)

    on_exit(fn ->
      for id <- Enum.reverse(ids), do: Groups.leave_group(id, group)
      Groups.sync()
    end)

    group
  end

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))
end
