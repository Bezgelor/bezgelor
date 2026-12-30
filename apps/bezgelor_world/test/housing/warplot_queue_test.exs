defmodule BezgelorWorld.Housing.WarplotQueueTest do
  @moduledoc """
  A warparty queues for a warplot battle: who may ask for it, a mercenary's request, and what the queue closes: its
  members on the warplot are sent off it, nobody goes there and no plug is changed until the warparty is out of it. The
  request is the client's own, through `BezgelorWorld.Matching`; the test process is the leader's connection.
  """
  use BezgelorWorld.Test.WarplotHome

  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Guild.Permissions
  alias BezgelorWorld.Matching.{Manager, Rules}
  alias BezgelorWorld.Warplots

  @warplots 4

  setup do
    Application.put_env(:bezgelor_world, :warplot_queue_members, 1)
    # (Closed unless an operator opens it: `BezgelorWorld.Warplots.BattlesClosedTest`.)
    Application.put_env(:bezgelor_world, :warplot_battles, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :warplot_queue_members)
      Application.delete_env(:bezgelor_world, :warplot_battles)
      :sys.replace_state(Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
    end)
  end

  defp queue(state, flags \\ 0) do
    msg = %{
      match_type: @warplots,
      map_ids: [1],
      matching_game_type_id: 0,
      queue_flags: flags,
      roles: 0,
      prime_level: 0
    }

    :ok = BezgelorWorld.Matching.queue(state, msg, kind: :maps, party?: false)
    _ = Manager.sync()

    for e <- Manager.snapshot().entries,
        state.session_data.character_id in Enum.map(e.members, & &1.cid),
        do: e
  end

  test "who may queue the warparty, and who plays as a mercenary", %{leader: leader, state: state} do
    # Nobody's member: only as a mercenary.
    assert Warplots.queue_for(@warplots, 0, leader.id, [leader.id]) ==
             {:error, :invalid_team_member}

    assert Warplots.queue_for(@warplots, Rules.flag(:as_mercenary), leader.id, [leader.id]) ==
             {:ok, nil}

    assert queue(state) == []

    guild = warparty(leader)
    assert Warplots.queue_for(@warplots, 0, leader.id, [leader.id]) == {:ok, guild.id}
    # Any other match type is nobody's.
    assert Warplots.queue_for(0, 0, leader.id, [leader.id]) == {:ok, nil}

    # A group of its members only.
    {_, stranger} = account_with_character(%{level: 50})

    assert Warplots.queue_for(@warplots, 0, leader.id, [leader.id, stranger.id]) ==
             {:error, :invalid_team_member}

    # A rank without the permission may not, one with it may.
    {_, member} = account_with_character(%{level: 50})
    add_member(guild, member)

    assert Warplots.queue_for(@warplots, 0, member.id, [member.id]) ==
             {:error, :privilege_restricted}

    add_member(guild, member, Permissions.bit(:queue_warparty))
    assert Warplots.queue_for(@warplots, 0, member.id, [member.id]) == {:ok, guild.id}

    # And enough of its members are online: here the leader is, the other is not.
    Application.put_env(:bezgelor_world, :warplot_queue_members, 2)
    assert Warplots.queue_for(@warplots, 0, leader.id, [leader.id]) == {:error, :unable_to_queue}
  end

  test "the warplot is closed while its warparty is queued", %{leader: leader, state: state} do
    guild = warparty(leader)
    home = at_warplot(state, guild)
    refute Warplots.busy?(guild.id)

    assert [%{match_type: @warplots}] = queue(home.state)
    assert Warplots.busy?(guild.id)

    # Who is there goes back, and nobody goes in.
    assert_receive {:run, _, _, _}, 2_000
    assert Warplots.destination(leader.id) == {:error, :queued}

    # A plug is not placed, though its price is there.
    {:ok, _} = Warplots.add_war_coins(guild.id, 1_000)
    plot = Enum.find(BezgelorDb.Housing.load(home.residence_id).plots, &(&1.index == 2))

    request = %{
      residence: {BezgelorCore.Realm.id(), home.residence_id},
      plot_info_id: plot.plot_info_id,
      plug_item_id: 336,
      operation: 1,
      plug_facing: 0,
      contributions: List.duplicate([0, 0, 0, 0, 0], 5)
    }

    place = fn ->
      BezgelorWorld.Housing.zone_request(home.state.session_data, {:plug, request})
    end

    place.()

    {opcode, payload} =
      BezgelorWorld.Housing.encode(%P.ServerHousingResult{
        residence_id: home.residence_id,
        player_name: leader.name,
        result: 14
      })

    assert_receive {:"$gen_cast", {:send_packet, ^opcode, ^payload}}, 2_000

    # Out of the queue it is open again.
    :ok = BezgelorWorld.Matching.leave_queue(home.state, :all)
    _ = Manager.sync()
    refute Warplots.busy?(guild.id)
    assert {:ok, _} = Warplots.destination(leader.id)
    place.()

    wait_until(fn ->
      Enum.find(BezgelorDb.Housing.load(home.residence_id).plots, &(&1.index == 2)).plug_item_id ==
        336
    end)
  end
end
