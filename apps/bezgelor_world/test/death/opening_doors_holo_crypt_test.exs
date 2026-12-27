defmodule BezgelorWorld.OpeningDoorsHoloCryptTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.{Death, PublicEvent, Teleporters}
  alias BezgelorWorld.Scripts.OpeningDoors
  alias BezgelorWorld.Zone.{CommandHooks, DeathHooks, Scripts}

  @player 1718
  @escape %PublicEvent{id: 444, objectives: %{1770 => %{status: :active}}}
  @entrance {0.0, -147.97, -304.185}

  test "dying during escape returns the player to the lab pad, clear of the rescue trigger" do
    pad = Teleporters.get("exo-lab-prime-genesis-chamber:out")
    %{position: landing} = Teleporters.destination(pad)
    assert BezgelorWorld.Script.Context.distance(landing, @entrance) > 3.0

    for run <- [@escape, {:blasting, @escape}, {:rescuing, @escape}],
        release <- [:chosen, :forced] do
      assert %{world_id: 2173, position: ^landing} = wake(2173, %{@player => run}, release)
    end
  end

  test "the checkpoint is personal and applies only during escape in Exo-Lab Prime" do
    earlier = %PublicEvent{id: 444, objectives: %{1770 => %{status: :inactive}}}
    assert wake(2173, %{@player => earlier}, :chosen).position == @entrance
    assert wake(2173, %{1719 => @escape}, :forced).position == @entrance

    assert %{world_id: 2189, position: {-3.612, 6.761, 164.803}} =
             wake(2189, %{@player => @escape}, :chosen)
  end

  # Reports 3246 and 3249 (#2700, #2707): a fall from the chamber's platform, with the quest under way or done.
  test "a death or /c stuck in the Genesis Chamber leads to the chamber's own pad, with a run or without" do
    pad = Teleporters.get("exo-lab-prime-genesis-chamber:in")
    %{position: {_, y, _} = landing} = Teleporters.destination(pad)
    assert y < -700
    water = {20.0, -808.0, 200.0}
    cube = %PublicEvent{id: 444, objectives: %{1757 => %{status: :active}}}

    for runs <- [%{@player => cube}, %{}] do
      for release <- [:chosen, :forced],
          do: assert(wake(2173, runs, release, water).position == landing)

      stuck(runs, water)
      assert_received {:teleport_to, %{source: :stuck, position: ^landing}}
    end

    assert wake(2173, %{@player => cube}, :chosen).position == @entrance
  end

  test "/c stuck beside the chamber's pad leads to the instance's start, not out of the instance" do
    %{position: {x, y, z} = landing} =
      Teleporters.destination(Teleporters.get("exo-lab-prime-genesis-chamber:in"))

    cube = %PublicEvent{id: 444, objectives: %{1757 => %{status: :active}}}
    stuck(%{@player => cube}, {x + 3.0, y, z})
    assert_received {:teleport_to, %{source: :stuck, position: position}}
    assert position == @entrance
    refute_received {:run, _, _, _}

    # A death there still wakes on the pad.
    assert wake(2173, %{@player => cube}, :chosen, {x + 3.0, y, z}).position == landing
  end

  test "stuck during the escape returns to the pad or exits without reaching the rescue" do
    pad = Teleporters.get("exo-lab-prime-genesis-chamber:out")
    %{position: landing} = Teleporters.destination(pad)
    runs = %{@player => @escape}
    stuck(runs, landing)
    assert_received {:run, _, _, leave} when is_function(leave, 1)
    refute_received {:teleport_to, _}

    stuck(runs, {0.0, -152.0, -215.0})
    assert_received {:teleport_to, %{source: :stuck, position: ^landing}}
    stuck(%{1719 => @escape}, landing)
    assert_received {:teleport_to, %{source: :stuck, position: position}}
    assert position == @entrance
  end

  defp stuck(runs, position) do
    token = make_ref()
    id = 700_000 + System.unique_integer([:positive])

    state = %{
      zone_id: 2173,
      entities: %{@player => %{position: position, zone_id: 2596}},
      player_info: %{@player => %{character: %{id: id}, connection: self()}},
      players_in_combat: MapSet.new(),
      stuck: %{@player => %{token: token, bind: nil, character_id: id}},
      scripts: %Scripts{instances: %{{:map, OpeningDoors, nil} => %{state: runs}}}
    }

    CommandHooks.stuck_fire(state, @player, token)
    BezgelorWorld.Stuck.Cooldowns.clear(id)
  end

  defp wake(world, runs, release, died_at \\ {0.0, -152.0, -215.0}) do
    record = %{
      place: :instance,
      options: Death.flag(:holocrypt),
      cost: 0,
      countdown_until: System.monotonic_time(:millisecond),
      token: make_ref()
    }

    state = %{
      zone_id: world,
      entities: %{@player => %{position: died_at}},
      player_info: %{@player => %{character: %{}, connection: self(), ghost: %{}}},
      death: %{@player => record},
      scripts: %Scripts{instances: %{{:map, OpeningDoors, nil} => %{state: runs}}}
    }

    revive = fn state, @player, :holocrypt, _health -> state end

    case release do
      :chosen -> DeathHooks.resurrect(state, @player, :holocrypt, revive)
      :forced -> DeathHooks.info(state, {:force, @player, record.token}, revive)
    end

    assert_received {:teleport_to, %{source: :holocrypt, world_change: true} = location}
    location
  end
end
