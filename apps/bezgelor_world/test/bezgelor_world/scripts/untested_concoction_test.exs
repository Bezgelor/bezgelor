defmodule BezgelorWorld.Scripts.UntestedConcoctionTest do
  @moduledoc """
  "Don't Drink the Juice" (challenges 1039 in Exo-Lab Z42 and 1051 in Exo-Lab Y23, Blighthaven): nobody could finish
  either. The Hallucinated Skeletons they count stood nowhere, the Untested Concoction did nothing, and the
  challenge started by itself for whoever passed the lab's teleporter on the surface.

  A player says yes to the drink, fights in the hall below and is brought back beside the cup
  (`BezgelorWorld.Scripts.UntestedConcoction`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  @moduletag timeout: 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.UntestedConcoction
  alias BezgelorWorld.Zone.Instance

  @world 1061
  @y23 54_602
  @z42 53_779
  @lab_creature 62_438
  @drink_spell 58_677

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: @world,
        instance_id: 981_000 + System.unique_integer([:positive])
      )

    {:ok, zone: zone}
  end

  defp marker(id) do
    {:ok, wl} = BezgelorData.get_world_location(id)
    {wl.position0, wl.position1, wl.position2}
  end

  # A player beside the cup, who has the challenge in the log.
  defp join(zone, cup_id) do
    dream = UntestedConcoction.dream(cup_id)
    at = marker(dream.back)
    [cup] = creatures_of(zone, cup_id, at, 20.0)

    player =
      enter_sturdy(zone, connection(),
        id: 81_000 + System.unique_integer([:positive]),
        position: cup.entity.position,
        character: [level: 50]
      )

    assert :ok = activity(zone, {:challenge, player, :unlock, dream.challenge, 1})
    {player, cup.entity.guid, dream}
  end

  # "Drink Untested Concoction?": 1 yes, 0 no.
  defp drink(zone, player, cup, answer) do
    collect_packets_for(100)
    Instance.activate_unit(zone, player, cup)
    cast = await_drink()
    Instance.client_side_interaction(zone, player, cast, 3)
    Instance.client_side_interaction(zone, player, cast, answer)
  end

  defp await_drink do
    assert_receive {:sent, :server_spell_start, start, _}, 3_000
    {:ok, cast, r} = PacketReader.read_uint32(PacketReader.new(start))

    case PacketReader.read_bits(r, 18) do
      {:ok, @drink_spell, _} -> cast
      _ -> await_drink()
    end
  end

  # The client goes where the script sends it.
  defp follow(zone, player, marker) do
    {x, y, z} = marker(marker)
    assert_receive {:teleport_to, %{world_id: @world, position: {tx, _, tz}}}, 5_000
    assert_in_delta tx, x, 0.1
    assert_in_delta tz, z, 0.1
    Instance.player_moved(zone, player, {x, y, z}, nil)
  end

  defp skeletons(zone, dream) do
    for id <- UntestedConcoction.skeletons(),
        c <- creatures_of(zone, id, marker(dream.arrive), 150.0),
        c.ai.state != :dead,
        do: c
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges

  defp count(zone, player, id) do
    case challenges(zone, player).active[id] do
      %{count: n} -> n
      _ -> nil
    end
  end

  defp dreams_inside?(zone, player) do
    Enum.any?(script_list(zone), fn %{id: id, name: name} ->
      name == "UntestedConcoction" and
        match?(
          {:ok, %{dreamers: %{^player => %{inside: true}}}},
          Instance.scripts(zone, {:state, id})
        )
    end)
  end

  defp lab_creatures(zone, dream),
    do:
      for(
        c <- creatures_of(zone, @lab_creature, marker(dream.arrive), 100.0),
        do: c.entity.guid
      )

  defp drinks_and_wins(zone, cup_id) do
    {player, cup, dream} = join(zone, cup_id)
    lab = lab_creatures(zone, dream)
    assert lab != []

    drink(zone, player, cup, 1)
    assert eventually(fn -> count(zone, player, dream.challenge) == 0 end, 5_000)
    assert challenges(zone, player).active[dream.challenge].duration == 60_000
    follow(zone, player, dream.arrive)

    standing = skeletons(zone, dream)
    assert length(standing) == length(UntestedConcoction.places())
    assert Enum.all?(standing, &(&1.spawn_def[:only_for] == player))
    # The lab's own creatures are not in the dream.
    hidden = Instance.hidden_units(zone, player)
    assert Enum.all?(lab, &MapSet.member?(hidden, &1))

    [first | rest] = standing
    damage(zone, first.entity.guid, player, 100_000_000)
    assert eventually(fn -> count(zone, player, dream.challenge) == 2 end, 3_000), "a kill is two"

    for c <- rest, do: damage(zone, c.entity.guid, player, 100_000_000)
    fallen = 2 * length(standing)
    assert eventually(fn -> count(zone, player, dream.challenge) == fallen end, 5_000)

    # Others stand in their places, enough for the 80 of gold.
    assert eventually(
             fn -> length(skeletons(zone, dream)) == length(standing) end,
             UntestedConcoction.rise_ms() + 5_000
           )

    for c <- Enum.take(skeletons(zone, dream), div(80 - fallen, 2)),
        do: damage(zone, c.entity.guid, player, 100_000_000)

    assert eventually(
             fn ->
               match?(
                 %{completion_count: 1, best_tier: 3},
                 challenges(zone, player).records[dream.challenge]
               )
             end,
             5_000
           )

    # Back beside the cup; the hall is as it was.
    follow(zone, player, dream.back)
    assert eventually(fn -> skeletons(zone, dream) == [] end, 5_000)
    hidden = Instance.hidden_units(zone, player)
    refute Enum.any?(lab, &MapSet.member?(hidden, &1))
    assert script_errors(zone) == []
  end

  test "Exo-Lab Y23: a player drinks, fells forty skeletons, wins gold and is back", %{zone: zone} do
    drinks_and_wins(zone, @y23)
  end

  test "Exo-Lab Z42: the same", %{zone: zone} do
    drinks_and_wins(zone, @z42)
  end

  test "started from the challenge log, a drink leads to the skeletons all the same", %{
    zone: zone
  } do
    {player, cup, dream} = join(zone, @y23)
    assert :ok = activity(zone, {:challenge, player, :activate, dream.challenge, 1})
    assert count(zone, player, dream.challenge) == 0
    assert skeletons(zone, dream) == []

    drink(zone, player, cup, 1)
    follow(zone, player, dream.arrive)
    assert length(skeletons(zone, dream)) == length(UntestedConcoction.places())
    assert count(zone, player, dream.challenge) == 0
    assert script_errors(zone) == []
  end

  test "a no is a no", %{zone: zone} do
    {player, cup, dream} = join(zone, @y23)
    drink(zone, player, cup, 0)
    refute_receive {:teleport_to, _}, 1_000
    assert count(zone, player, dream.challenge) == nil
    assert skeletons(zone, dream) == []
  end

  test "a drink ends no other challenge: the one that runs goes on, and the juice does nothing",
       %{zone: zone} do
    {player, cup, dream} = join(zone, @y23)
    # The other lab's, of the same type.
    other = UntestedConcoction.dream(@z42).challenge
    assert :ok = activity(zone, {:challenge, player, :activate, other, 1})
    assert count(zone, player, other) == 0

    drink(zone, player, cup, 1)
    refute_receive {:teleport_to, _}, 2_000
    assert count(zone, player, other) == 0
    assert count(zone, player, dream.challenge) == nil
    assert skeletons(zone, dream) == []
    assert script_errors(zone) == []
  end

  test "the juice does nothing for a player in combat, and works again after the fight", %{
    zone: zone
  } do
    {player, cup, dream} = join(zone, @y23)
    {world, instance} = zone

    in_combat? = fn ->
      Context.in_combat?(%Context{z: :sys.get_state(Instance.via_tuple(world, instance))}, player)
    end

    drinks = fn ->
      key = {:creature, cup, UntestedConcoction}
      Instance.scripts(zone, {:trigger, key, :on_activate, [%{guid: player}, %{}, :activate]})
    end

    # Beside a creature of the lab, which fights back.
    [enemy | _] = creatures_of(zone, @lab_creature, marker(dream.arrive), 100.0)
    at = enemy.entity.position
    Instance.player_moved(zone, player, at, nil)
    damage(zone, enemy.entity.guid, player, 1)
    assert eventually(in_combat?, 5_000)

    drinks.()
    refute_receive {:teleport_to, _}, 1_000
    assert count(zone, player, dream.challenge) == nil

    assert eventually(
             fn ->
               for c <- Instance.creatures_in_range(zone, at, 60.0, false),
                   c.ai.state == :combat,
                   do: damage(zone, c.entity.guid, player, 100_000_000)

               not in_combat?.()
             end,
             30_000
           )

    drinks.()
    assert eventually(fn -> count(zone, player, dream.challenge) == 0 end, 5_000)
    assert script_errors(zone) == []
  end

  test "who leaves the hall has failed, and the skeletons are gone", %{zone: zone} do
    {player, cup, dream} = join(zone, @y23)
    drink(zone, player, cup, 1)
    follow(zone, player, dream.arrive)
    assert eventually(fn -> skeletons(zone, dream) != [] end, 3_000)

    # Into another room of the lab (beside its teleporter, not on it), once the cup has seen the player in the hall.
    assert eventually(fn -> dreams_inside?(zone, player) end, 5_000)
    assert count(zone, player, dream.challenge) == 0

    {x, y, z} = marker(42_417)
    Instance.player_moved(zone, player, {x + 15.0, y, z}, nil)
    assert eventually(fn -> count(zone, player, dream.challenge) == nil end, 5_000)
    assert eventually(fn -> skeletons(zone, dream) == [] end, 5_000)
    refute_receive {:teleport_to, _}, 700
    assert Map.get(challenges(zone, player).records[dream.challenge], :completion_count) == 0
    assert script_errors(zone) == []
  end

  test "walking past the lab's teleporter does not start it" do
    now = 1_000_000

    for id <- [1039, 1051] do
      {:ok, %{position0: x, position1: y, position2: z}} =
        BezgelorData.get_world_location(Challenge.info(id).indicator)

      at = fn position -> %{position: position, zones: [2227], world_id: @world} end
      {s, _} = Challenge.unlock(%Challenge{}, id, now)
      {s, _} = Challenge.arrived(s, now, at.({x + 200.0, y, z}))
      {s, _} = Challenge.arrived(s, now + 1_000, at.({x, y, z}))
      refute Challenge.active?(s, id)
    end
  end
end
