defmodule BezgelorWorld.Instances.LeaveTest do
  @moduledoc "`/c leave`: who may leave, and the replies (reports 399, 600, 606: locked inside Fragment Zero)."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.CommandPermissions
  alias BezgelorWorld.Instances.Leave
  alias BezgelorWorld.Instances.Rules

  # They Came from Fragment Zero! (an expedition, kind from its instance document).
  @fragment_zero 3180

  defp session(overrides),
    do: Map.merge(%{in_world: true, world_id: @fragment_zero, instance_id: 4}, overrides)

  test "an expedition may be left" do
    assert Rules.kind(@fragment_zero) == :expedition
    assert Rules.leavable?(@fragment_zero)
    assert :ok = Leave.check(session(%{}))
  end

  test "refused outside an instance, while moving, dead or out of the world" do
    assert {:error, :open} = Leave.check(session(%{instance_id: 1}))
    assert {:error, :open} = Leave.check(session(%{world_id: nil, instance_id: nil}))
    assert {:error, :moving} = Leave.check(session(%{pending_teleport: %{}}))
    assert {:error, :dead} = Leave.check(session(%{dead?: true}))
    assert {:error, :not_in_world} = Leave.check(session(%{in_world: false}))
  end

  test "every refusal is a plain sentence that names the command" do
    for reason <- [:not_in_world, :moving, :open, :pvp, :tutorial, :dead, :other] do
      line = Leave.refusal(reason)
      assert line =~ ~r/\.$/
      refute line =~ ~r/[!_]/
    end

    assert Leave.refusal(:open) =~ "/c leave"
    # In the open world the player is told what does work there (GitHub #2961).
    assert Leave.refusal(:open) =~ "/c stuck"
    assert Enum.join(Leave.help(), " ") =~ "back to where you entered"
  end

  test "anyone may use it, and it counts as a player command" do
    assert "leave" in BezgelorWorld.PlayerCommands.verbs()
    assert {"leave", :public, []} in CommandPermissions.commands()
  end

  test "a refused /c leave answers in system chat and changes nothing" do
    state = %{session_data: session(%{instance_id: 1, world_id: 426})}
    assert {[{:server_chat, _}], ^state} = Leave.run([], state)
    assert {[{:server_chat, _}, {:server_chat, _}], ^state} = Leave.run(["help"], state)
  end
end
