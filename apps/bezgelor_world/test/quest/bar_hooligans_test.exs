defmodule BezgelorWorld.Quest.BarHooligansTest do
  @moduledoc """
  "Last Man Standing" (Quest2 5026, Exile, Whitevale) and the challenge "Breakneck Bouncing" (701): what a Bar Hooligan
  (20444, 20445) does when the Knockout Punch (Spell4 29093) hits him. GitHub #2422, reports 2902, 3998 and 4394.

  Three recordings of the live game show it (https://www.youtube.com/watch?v=q0332-JFCUM,
  https://www.youtube.com/watch?v=CEpBIjHRbdg&t=130, https://www.youtube.com/watch?v=dW2jEQ4te-E&t=1567): one punch knocks
  him down and turns his nameplate friendly, he lies 3 s, gets up, gives in with a line and runs off. Here he was gone at
  once, for the puncher alone, and stayed for everybody else under the punch, which is refused on a unit it was cast at:
  a hooligan punched once was lost for all other players until the server started again, and for the puncher who left and
  came back.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Creatures

  # (the first load of the world takes long on a busy machine)
  @moduletag timeout: 300_000

  @quest 5026
  @challenge 701
  @punch 29_093
  @hooligans [20_444, 20_445]
  # Thermock Hold, and the captured pair of hooligans at its fire.
  @hold 240
  @at {4626.8, -936.5, -636.8}
  # Neutral to the players, as captured.
  @wild 988
  @friendly 219
  # "I'm sorry! I said I'm sorry!", "You got quite an arm there!", "You're way too tough for me! I'm outta here!",
  # "I was just kiddin' around!", "Ahhh!"
  @gives_in [187_599, 187_600, 187_601, 187_602, 187_315]

  # SpellCastResult of a target that does not meet the spell's prerequisite: it was cast at him before.
  @spent 0x119

  # How long a test waits for what must come. It ends as soon as that is there; on a busy machine the zone can be seconds
  # behind.
  @patience 30_000

  setup do
    zone =
      start_zone(
        world_id: 51,
        # (the scripts the live zone has)
        scripts: nil,
        instance_id: 867_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  # (he runs over the generated terrain)
  @tag :terrain
  test "a punched hooligan turns friendly, lies, gives in, runs off and is gone for everybody; then he is back",
       %{zone: zone} do
    {id, guid} = join(zone, 0)
    {_other_id, other} = join(zone, nil)
    [unit | _] = pair(zone)
    from = unit(zone, unit).entity.position
    punch(zone, guid, unit)

    assert eventually(fn -> unit(zone, unit).entity.faction == @friendly end, @patience),
           "his nameplate stays neutral"

    assert_punched(id, 1)
    refute MapSet.member?(Instance.hidden_units(zone, guid), unit), "he is gone for the puncher"

    assert eventually(fn -> not alive?(zone, unit) end, @patience), "he does not go"
    left = Process.read_timer(unit(zone, unit).respawn_timer)

    # What he did, by the zone's own clock from the punch on.
    assert [
             {0, {:use_unit, ^guid, _}},
             {_, {:set_flags, _, drinks_no_more}},
             {down, {:set_faction, _, @friendly}},
             {up, {:say, _, {:text_id, line}}},
             {runs, {:move_path, _, way, _speed}},
             {gone, {:leave, _}} | _
           ] = scene(zone, unit)

    # (a busy machine is late, never early)
    for {at, ms} <- [{down, 500}, {up, 3_600}, {runs, 4_200}, {gone, 8_200}],
        do: assert(at >= ms - 20, "#{at} ms after the punch, not #{ms}")

    # (`:text_id`: in the chat as well; `:line` is a bubble alone)
    assert line in @gives_in

    # From where he lay, away from the player: the way from the player to him, and his own, go to the same side.
    {px, _, pz} = position(zone, guid)
    {fx, _, fz} = from
    {tx, _, tz} = hd(way)
    assert flat(hd(way), from) < 2.5, "he moves while he is down"
    assert (fx - px) * (tx - fx) + (fz - pz) * (tz - fz) > 0, "he runs at the player"
    assert flat(List.last(way), from) > 8.0
    assert unit(zone, unit).entity.position == List.last(way)

    for player <- [guid, other],
        do: refute(MapSet.member?(Instance.hidden_units(zone, player), unit))

    assert punched(id) == 1, "his leaving counts"

    # Back by the respawn of his rank (a Minion's 45 to 75 s, `Zone.Respawn`), as he was.
    assert left in (45_000 - @patience)..75_000
    back(zone, unit)
    hooligan = unit(zone, unit)
    assert hooligan.entity.faction == @wild
    assert flat(hooligan.entity.position, from) < 0.1
    assert hooligan.auras == %{}

    # He drinks again. (While he lies the knockdown keeps him from his gestures, after it the script does.)
    now = System.monotonic_time(:millisecond)
    assert Creatures.may_emote?(hooligan, now)
    refute Creatures.may_emote?(Map.put(hooligan, :script_flags, drinks_no_more), now)
  end

  test "one punch counts for the quest and for the challenge", %{zone: zone} do
    {id, guid} = join(zone, 0)
    start_challenge(zone, guid)
    [unit | _] = pair(zone)
    punch(zone, guid, unit)
    assert_punched(id, 1)
    assert_count(zone, guid, 1)
  end

  test "each hooligan is good for one punch until he is back, with the challenge alone", %{
    zone: zone
  } do
    {_id, guid} = join(zone, nil)
    start_challenge(zone, guid)
    [unit, second] = pair(zone)
    stays(zone)
    punch(zone, guid, unit)
    assert_count(zone, guid, 1)
    assert refusal(zone, guid, unit) == [@spent]
    assert count(zone, guid) == 1

    punch(zone, guid, second)
    assert_count(zone, guid, 2)

    goes(zone, unit)
    back(zone, unit)
    punch(zone, guid, unit)
    assert_count(zone, guid, 3)
  end

  test "two players, one with the quest and one with the challenge, do not lock each other out",
       %{zone: zone} do
    {id, guid} = join(zone, 0)
    {_id, other} = join(zone, nil)
    start_challenge(zone, other)
    [unit, second] = pair(zone)

    # The first takes one hooligan, the other the next; neither can punch the one the other has knocked out.
    stays(zone)
    punch(zone, guid, unit)
    assert_punched(id, 1)
    assert refusal(zone, other, unit) == [@spent]
    assert count(zone, other) == 0
    punch(zone, other, second)
    assert_count(zone, other, 1)
    assert refusal(zone, guid, second) == [@spent]
    assert punched(id) == 1

    # Once they are back each can punch the other's.
    for u <- [unit, second], do: goes(zone, u)
    for u <- [unit, second], do: back(zone, u)
    punch(zone, guid, second)
    punch(zone, other, unit)
    assert_punched(id, 2)
    assert_count(zone, other, 2)
  end

  test "two punches at one hooligan in the same moment: he goes once and comes back as he was",
       %{zone: zone} do
    {id, guid} = join(zone, 0)
    {other_id, other} = join(zone, 0)
    [unit | _] = pair(zone)
    punch(zone, guid, unit)
    punch(zone, other, unit)
    assert eventually(fn -> not alive?(zone, unit) end, @patience)
    assert {punched(id), punched(other_id)} == {1, 0}
    assert Enum.count(scene(zone, unit), &match?({_at, {:leave, _}}, &1)) == 1

    back(zone, unit)
    assert unit(zone, unit).entity.faction == @wild
  end

  # Report 4394: 6 of 10, a hooligan 10 m away, and the punch did nothing.
  test "a player who leaves and comes back can punch every hooligan they see", %{zone: zone} do
    {id, guid} = join(zone, 5)
    [unit, second] = pair(zone)
    punch(zone, guid, unit)
    assert_punched(id, 6)
    Instance.remove_entity(zone, guid)

    assert eventually(fn -> not alive?(zone, unit) end, @patience),
           "the punched hooligan waits for them, spent"

    back(zone, unit)
    guid = come_in(zone, id)

    for {hooligan, n} <- [{unit, 7}, {second, 8}] do
      refute MapSet.member?(Instance.hidden_units(zone, guid), hooligan)
      punch(zone, guid, hooligan)
      assert_punched(id, n)
    end
  end

  # -- helpers ----------------------------------------------------------------------------------

  # A character with `n` of the quest's ten punches done, or without the quest (nil), in the zone.
  defp join(zone, n) do
    id = 81_500 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if n,
      do:
        MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [n], reset: nil})

    {id, come_in(zone, id)}
  end

  defp come_in(zone, id) do
    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        health: 100_000,
        character: [level: 24, faction_id: 167, world_zone_id: @hold]
      )

    _ = Instance.info(zone)
    guid
  end

  defp start_challenge(zone, guid) do
    assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok
    assert activity(zone, {:challenge, guid, :activate, @challenge, 1}) == :ok
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@challenge] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp assert_count(zone, guid, n) do
    assert eventually(fn -> count(zone, guid) == n end, @patience),
           "#{inspect(count(zone, guid))} counted of #{n}"
  end

  defp punched(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  defp assert_punched(id, n) do
    assert eventually(fn -> punched(id) == n end, @patience), "#{punched(id)} punched of #{n}"
  end

  # The two hooligans at the fire.
  defp pair(zone) do
    found = for id <- @hooligans, c <- creatures_of(zone, id, @at, 6.0), do: c.entity.guid
    assert length(found) == 2
    found
  end

  # From 1 m away, the punch's own range, with no cooldown of an earlier one (4 s) left. The client's id of the cast.
  defp punch({world, instance} = zone, guid, unit) do
    {x, y, z} = unit(zone, unit).entity.position
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[guid].caster.cooldowns, &Map.delete(&1, @punch))
    end)

    cast_id = System.unique_integer([:positive])

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @punch,
      target_id: unit,
      client_cast_id: cast_id
    })

    _ = Instance.info(zone)
    cast_id
  end

  # The results the client is told of a punch, once the zone has handled it.
  defp refusal(zone, guid, unit) do
    cast_id = punch(zone, guid, unit)

    for {:server_spell_cast_result, data} <- packets_so_far(zone, guid),
        {:ok, ^cast_id, r} <- [PacketReader.read_uint32(PacketReader.new(data))] do
      {:ok, @punch, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      result
    end
  end

  # What the script did with the hooligan, each with the milliseconds since the first.
  defp scene(zone, unit) do
    mine =
      for %{at: at, action: action} <- Enum.reverse(Instance.scripts(zone, :log)),
          unit in Tuple.to_list(action),
          do: {at, action}

    assert mine != [], "the script does nothing with him"
    {first, _} = hd(mine)
    for {at, action} <- mine, do: {at - first, action}
  end

  # A knocked-out hooligan stays until `goes/2`, however long the test takes: the script's last timer (8.2 s) is held.
  defp stays(zone), do: hold_timers(zone, script(zone, "BarHooligans").id, 8_000)

  # (after his run, as in the game: its timer would move him when he is back)
  defp goes(zone, unit) do
    done = fn verb -> Enum.count(scene(zone, unit), &(elem(elem(&1, 1), 0) == verb)) end

    assert eventually(fn -> done.(:move_path) == done.(:use_unit) end, @patience),
           "he does not run"

    trigger(zone, "BarHooligans", :on_timer, [{:gone, unit}, @wild])
    assert eventually(fn -> not alive?(zone, unit) end, @patience)
  end

  # His respawn timer's message, now.
  defp back({world, instance} = zone, unit) do
    send(GenServer.whereis(Instance.via_tuple(world, instance)), {:respawn_creature, unit})
    assert eventually(fn -> alive?(zone, unit) end, @patience), "he does not come back"
  end

  defp unit(zone, guid),
    do: zone |> state() |> get_in([Access.key(:zone_creatures), Access.key(:creatures), guid])

  defp alive?(zone, guid), do: match?(%{ai: %{state: s}} when s != :dead, unit(zone, guid))
  defp position(zone, guid), do: state(zone).entities[guid].position
  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance), 20_000)

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
