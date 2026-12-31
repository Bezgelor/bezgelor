defmodule BezgelorWorld.ProtogamesAcademyCheckpointTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.ProtogamesAcademy, as: Academy
  alias BezgelorWorld.Zone.{DeathHooks, Scripts}

  @moduletag :no_client_data

  test "release cannot bypass the saucer, then follows the run even for a corpse at the entrance" do
    entrance = {-29_439.25, -775.67, -29_386.15}
    token = make_ref()

    record = %{
      place: :instance,
      options: BezgelorWorld.Death.flag(:holocrypt),
      cost: 0,
      countdown_until: System.monotonic_time(:millisecond),
      token: token
    }

    for {place, destination} <- [{nil, entrance}, {"review", {-15_754.1, -905.08, -29_626.76}}],
        release <- [:chosen, :forced] do
      state = %{
        zone_id: 3173,
        instance_id: 52,
        entities: %{1 => %{position: entrance}},
        player_info: %{1 => %{character: %{}, connection: self(), ghost: %{}}},
        death: %{1 => record},
        scripts: %Scripts{instances: %{{:map, Academy, nil} => %{state: %{place: place}}}}
      }

      revive = fn state, 1, :holocrypt, _ -> state end

      case release do
        :chosen -> DeathHooks.resurrect(state, 1, :holocrypt, revive)
        :forced -> DeathHooks.info(state, {:force, 1, token}, revive)
      end

      assert_received {:teleport_to, %{source: :holocrypt, position: ^destination}}
    end
  end

  test "the welcome and both launcher crossings select the group's platform" do
    refute Academy.checkpoint(%{started: true, place: nil})
    run = %{complete: false, place: "start"}
    basic = {-24_398.11, -974.83, -29_012.55}
    assert_wake(run, basic)

    {_, run} = Academy.on_signal("group_over", %{place: "gromka"}, %Context{state: run})
    assert_wake(run, {-24_538.98, -974.71, -28_849.04})
    {_, run} = Academy.on_signal("group_over", %{place: "iruki"}, %Context{state: run})
    assert_wake(run, basic)
  end

  test "the first carry advances the group; a Review Zone wipe keeps the station inside the gate" do
    for difficulty <- [0, 1] do
      run = %{difficulty: difficulty, complete: false, place: "iruki", leaving: %{1 => "seminar"}}
      assert_wake(run, {-24_398.11, -974.83, -29_012.55})
      {_, run} = Academy.on_timer({:leave_go, 1}, nil, %Context{state: run, now: 0})
      run = %{run | leaving: %{1 => "review"}}
      assert_wake(run, {-19_832.23, -945.61, -29_496.92})
      {_, run} = Academy.on_timer({:leave_go, 1}, nil, %Context{state: run, now: 0})
      review = {-15_754.1, -905.08, -29_626.76}
      assert_wake(run, review)

      {actions, run} =
        Academy.on_unit_evade(%{creature_id: 67_944}, %Context{state: Map.put(run, :fighting, 6)})

      assert {:door, {:spawned, :gate}, :open} in actions
      assert run.regather == 6
      assert_wake(run, review)
    end
  end

  defp assert_wake(run, position) do
    assert {:ok, %{world_id: 3173, position: ^position}, label} = Academy.checkpoint(run)
    assert is_binary(label)
  end
end
