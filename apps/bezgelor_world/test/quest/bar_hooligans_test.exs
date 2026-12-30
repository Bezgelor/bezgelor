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
    punched_at = System.monotonic_time(:millisecond)
    since = fn -> System.monotonic_time(:millisecond) - punched_at end

    assert eventually(fn -> unit(zone, unit).entity.faction == @friendly end, 1_000),
           "his nameplate stays neutral"

    assert eventually(fn -> punched(id) == 1 end, 1_000)

    # He is there while he lies and gets up, for the puncher as well.
    Process.sleep(max(3_000 - since.(), 0))
    refute MapSet.member?(Instance.hidden_units(zone, guid), unit)
    assert alive?(zone, unit)
    assert unit(zone, unit).entity.position == from, "he moves while he is down"

    # (`:text_id`: in the chat as well; `:line` is a bubble alone)
    assert {:say, _, {:text_id, line}} = action(zone, :say, unit)
    assert line in @gives_in

    # (while he lies the knockdown keeps him from his gestures, from here on the script does)
    refute Creatures.may_emote?(unit(zone, unit), System.monotonic_time(:millisecond)),
           "he drinks on"

    assert {:move_path, _, way, _speed} = action(zone, :move_path, unit)
    assert since.() in 4_000..6_000
    assert flat(List.last(way), from) > 8.0
    assert unit(zone, unit).entity.position == List.last(way)

    # (the way from the player to him, and his own: the same side)
    {px, _, pz} = position(zone, guid)
    {fx, _, fz} = from
    {tx, _, tz} = hd(way)
    assert (fx - px) * (tx - fx) + (fz - pz) * (tz - fz) > 0, "he runs at the player"

    assert eventually(fn -> not alive?(zone, unit) end, 6_000), "he does not go"
    assert since.() in 7_500..11_000

    for player <- [guid, other],
        do: refute(MapSet.member?(Instance.hidden_units(zone, player), unit))

    assert punched(id) == 1, "his leaving counts"

    # Back by the respawn of his rank (a Minion's 45 to 75 s, `Zone.Respawn`), as he was.
    left = Process.read_timer(unit(zone, unit).respawn_timer)
    assert left in 40_000..75_000
    respawn(zone, unit)
    assert eventually(fn -> alive?(zone, unit) end, 2_000)
    assert unit(zone, unit).entity.faction == @wild
    assert flat(unit(zone, unit).entity.position, from) < 0.1
    assert Creatures.may_emote?(unit(zone, unit), System.monotonic_time(:millisecond))
    assert unit(zone, unit).auras == %{}
  end

  test "one punch counts for the quest and for the challenge", %{zone: zone} do
    {id, guid} = join(zone, 0)
    start_challenge(zone, guid)
    [unit | _] = pair(zone)
    punch(zone, guid, unit)
    assert eventually(fn -> {punched(id), count(zone, guid)} == {1, 1} end, 2_000)
  end

  test "each hooligan is good for one punch until he is back, with the challenge alone", %{
    zone: zone
  } do
    {_id, guid} = join(zone, nil)
    start_challenge(zone, guid)
    [unit, second] = pair(zone)
    punch(zone, guid, unit)
    assert eventually(fn -> count(zone, guid) == 1 end, 2_000)

    # (the cooldown is 4 s: he is still running)
    Process.sleep(4_300)
    assert alive?(zone, unit)
    punch(zone, guid, unit)
    Process.sleep(700)
    assert count(zone, guid) == 1, "a hooligan on the run counts again"

    punch(zone, guid, second)
    assert eventually(fn -> count(zone, guid) == 2 end, 2_000)

    assert eventually(fn -> not alive?(zone, unit) end, 6_000)
    respawn(zone, unit)
    assert eventually(fn -> alive?(zone, unit) end, 2_000)
    # (the cooldown since the second punch)
    Process.sleep(2_000)
    punch(zone, guid, unit)

    assert eventually(fn -> count(zone, guid) == 3 end, 2_000),
           "the hooligan who is back does not count"
  end

  test "two players, one with the quest and one with the challenge, do not lock each other out",
       %{zone: zone} do
    {id, guid} = join(zone, 0)
    {_id, other} = join(zone, nil)
    start_challenge(zone, other)
    [unit, second] = pair(zone)

    # The first takes one hooligan, the other the next; neither can punch the one the other has knocked out.
    punch(zone, guid, unit)
    assert eventually(fn -> punched(id) == 1 end, 2_000)
    punch(zone, other, unit)
    Process.sleep(500)
    assert count(zone, other) == 0
    punch(zone, other, second)
    assert eventually(fn -> count(zone, other) == 1 end, 2_000)

    # Once they are back each can punch the other's.
    assert eventually(fn -> not (alive?(zone, unit) or alive?(zone, second)) end, 10_000)
    for u <- [unit, second], do: respawn(zone, u)
    assert eventually(fn -> alive?(zone, unit) and alive?(zone, second) end, 2_000)
    punch(zone, guid, second)
    punch(zone, other, unit)
    assert eventually(fn -> {punched(id), count(zone, other)} == {2, 2} end, 2_000)
  end

  test "two punches at one hooligan in the same moment: he goes once and comes back as he was",
       %{zone: zone} do
    {id, guid} = join(zone, 0)
    {other_id, other} = join(zone, 0)
    [unit | _] = pair(zone)
    punch(zone, guid, unit)
    punch(zone, other, unit)
    assert eventually(fn -> not alive?(zone, unit) end, 10_000)
    assert {punched(id), punched(other_id)} == {1, 0}

    assert Enum.count(actions(zone), fn {_script, a} ->
             elem(a, 0) == :leave and elem(a, 1) == unit
           end) == 1

    respawn(zone, unit)
    assert eventually(fn -> alive?(zone, unit) end, 2_000)
    assert unit(zone, unit).entity.faction == @wild
  end

  # Report 4394: 6 of 10, a hooligan 10 m away, and the punch did nothing.
  test "a player who leaves and comes back can punch every hooligan they see", %{zone: zone} do
    {id, guid} = join(zone, 5)
    [unit, second] = pair(zone)
    punch(zone, guid, unit)
    assert eventually(fn -> punched(id) == 6 end, 2_000)
    Instance.remove_entity(zone, guid)

    assert eventually(fn -> not alive?(zone, unit) end, 10_000),
           "the punched hooligan waits for them, spent"

    respawn(zone, unit)
    assert eventually(fn -> alive?(zone, unit) end, 2_000)
    guid = come_in(zone, id)

    for {hooligan, n} <- [{unit, 7}, {second, 8}] do
      refute MapSet.member?(Instance.hidden_units(zone, guid), hooligan)
      punch(zone, guid, hooligan)
      assert eventually(fn -> punched(id) == n end, 2_000), "#{punched(id)} after hooligan #{n}"
      Process.sleep(4_200)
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

  defp punched(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  # The two hooligans at the fire.
  defp pair(zone) do
    found = for id <- @hooligans, c <- creatures_of(zone, id, @at, 6.0), do: c.entity.guid
    assert length(found) == 2
    found
  end

  # From 1 m away, the punch's own range.
  defp punch(zone, guid, unit) do
    {x, y, z} = unit(zone, unit).entity.position
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @punch,
      target_id: unit,
      client_cast_id: System.unique_integer([:positive])
    })

    _ = Instance.info(zone)
  end

  # The script action of that name on the unit, once it has come.
  defp action(zone, name, unit) do
    mine = fn ->
      Enum.find_value(actions(zone), fn {_script, a} ->
        (elem(a, 0) == name and elem(a, 1) == unit) && a
      end)
    end

    assert eventually(mine, 3_000), "no #{name} of the hooligan"
    mine.()
  end

  # His respawn timer's message, now.
  defp respawn(zone, unit) do
    {world, instance} = zone
    send(GenServer.whereis(Instance.via_tuple(world, instance)), {:respawn_creature, unit})
  end

  defp unit(zone, guid),
    do: zone |> state() |> get_in([Access.key(:zone_creatures), Access.key(:creatures), guid])

  defp alive?(zone, guid), do: match?(%{ai: %{state: s}} when s != :dead, unit(zone, guid))
  defp position(zone, guid), do: state(zone).entities[guid].position
  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance), 20_000)

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
