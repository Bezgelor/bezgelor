defmodule BezgelorWorld.Zone.SharedChallengePreferenceTest do
  @moduledoc """
  A group member's challenge asked every time, with "ignore future invitations" ticked too. The client
  sends its preference (ClientOptions type 1: 0 accept, 1 ask, 2 ignore) and leaves it to the server to follow it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase,
    only: [
      activity: 2,
      collect_packets: 1,
      connection: 0,
      connection: 1,
      enter: 3,
      player_guid: 1,
      start_zone: 0
    ]

  alias BezgelorProtocol.Handler.OptionsHandler
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Zone.Instance

  # Grinding Up Gronyx: a Combat challenge bound to zone 786.
  @gronyx 77
  @zone_id 786
  @other_zone 1
  @at {10.0, 0.0, 10.0}

  setup do
    zone = start_zone()
    leader = character!("sharer")
    member = character!("member")
    # Only the member's packets reach the test.
    enter(zone, connection(spawn_link(fn -> Process.sleep(:infinity) end)), entry(leader))
    enter(zone, connection(), entry(member))
    group!(zone, leader, member)
    %{zone: zone, leader: player_guid(leader.id), member: player_guid(member.id)}
  end

  defp character!(prefix),
    do: create_character!(create_account(prefix).id, %{world_zone_id: @zone_id})

  defp entry(character),
    do: [
      id: character.id,
      position: @at,
      character: %{name: character.name, world_zone_id: @zone_id}
    ]

  defp group!({world_id, instance_id}, leader, member) do
    for c <- [leader, member] do
      Groups.player_online(c.id, %{
        name: c.name,
        faction: 167,
        race: 1,
        class: 1,
        sex: 0,
        level: 3,
        path: 0,
        guid: player_guid(c.id),
        connection: self(),
        world_id: world_id,
        world_zone_id: @zone_id,
        instance_id: instance_id,
        position: @at,
        health: 1000,
        health_max: 1000
      })
    end

    Groups.sync()
    Groups.request(:invite, [leader.id, member.name, System.monotonic_time(:millisecond)])
    Groups.sync()
    Groups.request(:invite_response, [member.id, Groups.group_id(leader.id), true])
    Groups.sync()

    on_exit(fn ->
      Groups.request(:leave, [leader.id, Groups.group_id(leader.id) || 0, true])
      Groups.sync()
      for c <- [leader, member], do: Groups.player_offline(c.id)
    end)

    assert Enum.sort(Groups.members(leader.id)) == Enum.sort([leader.id, member.id])
  end

  # The option as the client sends it, through the member's own connection.
  defp prefer({world_id, instance_id}, guid, value) do
    state = %{session_data: %{world_id: world_id, instance_id: instance_id, entity_guid: guid}}
    assert {:ok, state} = OptionsHandler.handle(<<1::little-32, value::little-32>>, state)
    assert state.session_data.options == %{1 => value}
  end

  # The leader starts the challenge; whether the member then runs it, and the challenge packets they got.
  defp shared(zone, leader, member) do
    _ = collect_packets(200)
    assert activity(zone, {:challenge, leader, :activate, @gronyx, 1}) == :ok
    assert runs?(zone, leader)

    seen =
      for {op, _} <- collect_packets(200),
          op in [:server_challenge_shared, :server_challenge_result],
          do: op

    {runs?(zone, member), seen}
  end

  defp runs?(zone, guid),
    do: Challenge.active?(activity(zone, {:player_challenges, guid}).challenges, @gronyx)

  test "asks a member whose client has sent nothing, and one who wants to be asked", ctx do
    assert shared(ctx.zone, ctx.leader, ctx.member) == {false, [:server_challenge_shared]}
    assert activity(ctx.zone, {:challenge, ctx.leader, :abandon, @gronyx, 1}) == :ok

    prefer(ctx.zone, ctx.member, 1)
    assert shared(ctx.zone, ctx.leader, ctx.member) == {false, [:server_challenge_shared]}
  end

  test "starts it for a member who accepts them unasked", ctx do
    prefer(ctx.zone, ctx.member, 0)
    assert shared(ctx.zone, ctx.leader, ctx.member) == {true, [:server_challenge_result]}
  end

  test "says nothing to a member who ignores them", ctx do
    prefer(ctx.zone, ctx.member, 2)
    assert shared(ctx.zone, ctx.leader, ctx.member) == {false, []}
  end

  test "says nothing of one that cannot start where the member is", ctx do
    prefer(ctx.zone, ctx.member, 0)
    Instance.zone_entered(ctx.zone, ctx.member, @other_zone)
    assert shared(ctx.zone, ctx.leader, ctx.member) == {false, []}
  end
end
