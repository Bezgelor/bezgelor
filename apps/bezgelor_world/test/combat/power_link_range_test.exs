defmodule BezgelorWorld.Combat.PowerLinkRangeTest do
  @moduledoc """
  The Warrior's Power Link in a real zone: "While active, you and nearby party members deal ... increased damage".

  The press casts 79790 (79824 at tier 8), an endless Aura round the Warrior (25 m, 40 m at tier 8) whose Fluff row marks
  the allies in range; every 250 ms the toggle casts the buff (79787, 79798 at tier 8) on the same circle, and its rows
  last while the holder is under 79790 or 79824 (prerequisite 37409). The mark was given at the press alone: an ally who
  left kept both for good, also once the Warrior had switched off, and one who came had the buff on and off.

  Each Warrior has a mark of their own on an ally and each buff lasts under its own Warrior's: the client compares who cast
  the mark (prerequisite type 50), and the buff's stack group (4, type 2) counts per caster. So two Power Links stand side
  by side, and each ends with its Warrior.

  A circle counts half a player's hit radius (1 m), so its edge is 25.5 m and 40.5 m.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.AoeTargets
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @centre {1000.0, 10.0, 1000.0}
  @warrior 17_411
  @ally 17_420
  @t0 %{press: 53_599, mark: 79_790, buff: 79_787}
  @t4 %{press: 57_716, mark: 79_790, buff: 79_794}
  @t8 %{press: 57_722, mark: 79_824, buff: 79_798}
  @power_link 35_146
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
        {"tier 4", Macro.escape(@t4), 25.5},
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

    # (with energy enough: from full, Power Link itself ends after about 3 s, which a slow machine takes for this)
    looks =
      for _ <- 1..60 do
        fill(ctx, ctx.warrior)
        Process.sleep(25)
        linked?(ctx, ally, @t0)
      end

    assert linked?(ctx, ctx.warrior, @t0), "the Warrior's own Power Link ended"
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

  for {how, name} <- [
        walks_off: "walks away",
        leaves: "leaves the zone",
        no_energy: "runs out of energy",
        switched_off: "switches off",
        logged_out: "logs out"
      ],
      ends <- [:first, :second] do
    test "two Warriors, the #{ends} to switch on #{name}: their buff ends, the other's goes on",
         ctx do
      {second, ally} = two_warriors(ctx)
      guids = %{first: ctx.warrior, second: second}
      gone = guids[unquote(ends)]
      [stays] = Map.values(guids) -- [gone]
      assert buffs(ctx, ally) == Enum.sort([gone, stays])
      assert marks(ctx, ally) == Enum.sort([gone, stays])

      looks = look_while(ctx, ally, stays, fn -> finish(ctx, unquote(how), gone) end)

      assert Enum.all?(looks, &(stays in &1)), "the other Warrior's buff went off"
      assert List.last(looks) == [stays], "the buff of the Warrior who is done stayed"
      assert marks(ctx, ally) == [stays]
    end
  end

  test "each of two Warriors walks off in turn: the ally keeps the one in range, then none",
       ctx do
    {second, ally} = two_warriors(ctx)
    walk(ctx, ctx.warrior, -150.0)
    eventually(fn -> buffs(ctx, ally) == [second] end, @soon)
    for guid <- [ctx.warrior, second], do: fill(ctx, guid)
    walk(ctx, ctx.warrior, 0.0)
    eventually(fn -> length(buffs(ctx, ally)) == 2 end, @soon, "the first's buff is not back")
    walk(ctx, second, 150.0)
    eventually(fn -> buffs(ctx, ally) == [ctx.warrior] end, @soon)
    fill(ctx, ctx.warrior)
    walk(ctx, ctx.warrior, -150.0)
    ends(ctx, ally, @t0, "the ally kept it with both Warriors gone")
  end

  test "a Warrior in another's Power Link switches their own on, and off without losing the other's",
       ctx do
    second = player_at(ctx.zone, @ally + 9, 10.0, class: 1, health: 1_000_000)
    ally = member(ctx, 1, 5.0)
    party([1, 9])
    press(ctx, @t0)
    eventually(fn -> marks(ctx, second) == [ctx.warrior] end)

    press(%{ctx | warrior: second}, @t0)

    eventually(
      fn -> second in marks(ctx, second) and length(buffs(ctx, ally)) == 2 end,
      @soon,
      "another's mark kept the Warrior from switching on"
    )

    Process.sleep(1_100)
    # The first's mark, which the second's client was sent at the press.
    [mark] =
      for {:server_spell_start, bin} <- collect(0, @ally + 9),
          %{spell4_id: 79_790, caster_id: caster} = start <- [Decode.start(bin)],
          caster == ctx.warrior,
          do: start.server_unique_id

    fill(ctx, ctx.warrior)
    looks = look_while(ctx, second, ctx.warrior, fn -> finish(ctx, :switched_off, second) end)
    assert List.last(looks) == [ctx.warrior]
    assert Enum.all?(looks, &(ctx.warrior in &1)), "switching off took the other's buff"
    assert marks(ctx, second) == [ctx.warrior]
    assert buffs(ctx, ally) == [ctx.warrior]

    off =
      for {:server_spell_buff_remove, <<id::little-32, _::binary>>} <- collect(0, @ally + 9),
          do: id

    refute mark in off, "the client was told that the other's mark is gone"
  end

  # (the new stance's passive takes 1,200 Kinetic Energy: row 108417 of 44932)
  test "a change of stance ends it on the Warrior and the ally", ctx do
    ally = on_ally(ctx, @t0)
    Instance.spec_request(ctx.zone, ctx.warrior, {:set_stance, 1})
    ends(ctx, ally, @t0, "it stayed on the ally after the change of stance")
    assert zone_state(ctx.zone).player_info[ctx.warrior].spec.innate == 1
    assert free?(ctx, ctx.warrior, @t0)
  end

  test "taking the ability off the bar: it runs on until the energy is out, on both alike", ctx do
    slotted = fn ->
      ctx.zone
      |> zone_state()
      |> get_in([:player_info, ctx.warrior, :spec])
      |> BezgelorWorld.Ability.Loadout.action_set()
    end

    # (its AMP takes a tree of others: put on the bar as the login would)
    :sys.replace_state(zone_pid(ctx.zone), fn state ->
      put_in(
        state,
        [:player_info, ctx.warrior, :spec, :sets, 0, :slots],
        %{0 => @power_link}
      )
    end)

    assert @power_link in slotted.()
    ally = on_ally(ctx, @t0)
    empty_bar(ctx)
    eventually(fn -> @power_link not in slotted.() end)

    looks =
      for _ <- 1..200 do
        Process.sleep(25)
        state = zone_state(ctx.zone)
        for guid <- [ctx.warrior, ally], do: casters(state.player_info[guid], @t0.buff)
      end

    assert hd(looks) == [[ctx.warrior], [ctx.warrior]]
    assert List.last(looks) == [[], []], "it did not end with the energy"
    # (each has its own cast of the buff to lose, in one tick)
    assert Enum.count(looks, fn [own, allys] -> own != allys end) <= 11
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

  # Two Warriors 40 m apart switch on, the second then walks in: `{second, ally}`, the ally 5 m from the first.
  defp two_warriors(ctx) do
    {player, character, conn} =
      entrant(@ally + 9,
        class: 1,
        level: 50,
        health: 1_000_000,
        position: ahead(@centre, 0.0, 40.0)
      )

    :ok = Instance.enter(ctx.zone, player, character, conn)
    ally = member(ctx, 1, 5.0)
    party([1, 9])
    press(ctx, @t0)
    press(%{ctx | warrior: player.guid}, @t0)
    eventually(fn -> linked?(ctx, player.guid, @t0) and linked?(ctx, ally, @t0) end)
    walk(ctx, player.guid, 10.0)
    eventually(fn -> length(buffs(ctx, ally)) == 2 end, @soon, "the ally has one buff of two")
    # (the cooldown of the press is 1 s)
    Process.sleep(1_100)
    for guid <- [ctx.warrior, player.guid], do: fill(ctx, guid)
    {player.guid, ally}
  end

  defp empty_bar(ctx) do
    changes = %ClientRequestActionSetChanges{
      actions: [],
      action_set_index: 0,
      action_tiers: [],
      amps: []
    }

    Instance.spec_request(ctx.zone, ctx.warrior, {:changes, changes})
  end

  defp finish(ctx, :walks_off, guid), do: walk(ctx, guid, -150.0)
  defp finish(ctx, :leaves, guid), do: Instance.leave(ctx.zone, guid)

  defp finish(ctx, :no_energy, guid),
    do: Instance.change_vital(ctx.zone, guid, @kinetic_energy, -900)

  defp finish(ctx, :switched_off, guid), do: press(%{ctx | warrior: guid}, @t0, 2)

  # (the zone watches the connection)
  defp finish(ctx, :logged_out, guid) do
    connection = zone_state(ctx.zone).player_info[guid].connection
    Process.unlink(connection)
    Process.exit(connection, :kill)
  end

  # Whose buffs `guid` has in 60 looks at the zone, 25 ms apart, from `event` on, the Warrior `on` with energy enough.
  defp look_while(ctx, guid, on, event) do
    fill(ctx, on)
    event.()

    for _ <- 1..60 do
      fill(ctx, on)
      Process.sleep(25)
      buffs(ctx, guid)
    end
  end

  # (Power Link takes 56 of 1,000 a tick, and ends below 250)
  defp fill(ctx, guid) do
    energy = zone_state(ctx.zone).player_info[guid].vitals[@kinetic_energy]
    Instance.change_vital(ctx.zone, guid, @kinetic_energy, 1_000 - energy)
  end

  defp buffs(ctx, guid), do: casters(ctx, guid, @t0.buff)
  defp marks(ctx, guid), do: casters(ctx, guid, @t0.mark)

  defp casters(ctx, guid, spell4_id),
    do: casters(zone_state(ctx.zone).player_info[guid], spell4_id)

  defp casters(info, spell4_id) do
    auras = info[:auras] || %{}

    for({_id, %{spell4_id: ^spell4_id} = aura} <- auras, uniq: true, do: aura.caster_guid)
    |> Enum.sort()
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
