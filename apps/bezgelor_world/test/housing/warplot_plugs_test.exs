defmodule BezgelorWorld.Housing.WarplotPlugsTest do
  @moduledoc """
  The plots of a warparty's warplot: a plug is placed, changed for a better one and removed with the client's own
  request, the warparty pays its War Coins (and the member the kit it asks for), and each asks the member's rank for
  its permission.
  """
  use BezgelorWorld.Test.WarplotHome

  alias BezgelorCore.Realm
  alias BezgelorDb.{Housing, Inventory}
  alias BezgelorDb.Warplots, as: Db
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: G
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Guild.Manager, as: Guilds
  alias BezgelorWorld.Guild.Permissions
  alias BezgelorWorld.{Instances, Warplots}

  # Warbot Factory: Basic (84 War Coins) and Secure (120), for a Large plot; Refinery: Basic (22, and its FABkit),
  # for a Small one.
  @warbots 336
  @warbots_secure 440
  @refinery 410
  @refinery_kit 40853

  # ServerHousingResult: InvalidPermissions, Plug_InvalidPlug, Plug_CannotAfford.
  @no_permission 14
  @invalid 33
  @cannot_afford 34

  setup %{leader: leader, state: state} do
    {:ok, home: at_warplot(state, warparty(leader))}
  end

  # What the client's Landscape window sends (ClientHousingPlugUpdate): 1 place, 2 remove, 4 repair.
  defp plug(home, session, index, plug, operation \\ 1) do
    Instances.list()

    BezgelorWorld.Housing.zone_request(session, {
      :plug,
      %{
        residence: {Realm.id(), home.residence_id},
        plot_info_id: plot(home, index).plot_info_id,
        plug_item_id: plug,
        # The client has a facing of its own to offer: a warplot's plugs have only the property's.
        plug_facing: 1,
        operation: operation,
        contributions: List.duplicate([0, 0, 0, 0, 0], 5)
      }
    })

    # (The request is a cast: the next call comes after it.)
    :sys.get_state(home.pid)
    :ok
  end

  defp plot(home, index),
    do: Enum.find(Housing.load(home.residence_id).plots, &(&1.index == index))

  defp session(home), do: home.state.session_data

  defp session(home, guid, character),
    do: %{session(home) | entity_guid: guid, character: character}

  defp built(home, index, plug),
    do: wait_until(fn -> match?(%{plug_item_id: ^plug, build_state: 4}, plot(home, index)) end)

  defp result(home, character, code) do
    {:server_housing_result, payload} =
      BezgelorWorld.Housing.encode(%P.ServerHousingResult{
        residence_id: home.residence_id,
        player_name: character.name,
        result: code
      })

    payload
  end

  defp refused(home, character, code) do
    payload = result(home, character, code)
    assert_receive {:"$gen_cast", {:send_packet, :server_housing_result, ^payload}}, 2_000
  end

  defp coins(home, n) do
    {:ok, total} = Warplots.add_war_coins(home.guild.id, n - Db.war_coins(home.guild.id))
    Guilds.sync()
    total
  end

  test "a plug is placed with the warparty's War Coins, and every member sees what is left", %{
    home: home,
    leader: leader
  } do
    100 = coins(home, 100)
    plug(home, session(home), 2, @warbots)

    assert Db.war_coins(home.guild.id) == 16
    built(home, 2, @warbots)

    # Its world is the one of the way the warplot faces, whatever the client asked for.
    assert %{plug_facing: 3} = plot(home, 2)

    {opcode, payload} =
      BezgelorWorld.Housing.encode(%G.InfluenceAndMoney{
        id: home.guild.id,
        bonus_influence: BezgelorWorld.Guild.Types.daily_bonus(),
        war_coins: 16
      })

    assert_receive {:"$gen_cast", {:send_packet, ^opcode, ^payload}}, 2_000

    # A better one takes its place, for its own price.
    coins(home, 130)
    plug(home, session(home), 2, @warbots_secure)
    built(home, 2, @warbots_secure)
    assert Db.war_coins(home.guild.id) == 10

    # And it is removed: the coins are spent.
    plug(home, session(home), 2, 0, 2)
    assert %{plug_item_id: 0} = plot(home, 2)
    assert Db.war_coins(home.guild.id) == 10
    refute_received {:"$gen_cast", {:send_packet, :server_housing_result, _}}
    assert leader.id == session(home)[:character].id
  end

  test "a plug of the warplot is the warparty's: it does not count for the home of the member who places it", %{
    home: home,
    leader: %{id: leader_id}
  } do
    Bezgelor.Events.TestHelpers.subscribe([:housing_plug_placed])
    coins(home, 100)
    plug(home, session(home), 2, @warbots)

    assert_receive {:event, :housing_plug_placed, %{plug_item_id: @warbots, character_id: ^leader_id} = placed}
    assert placed.source == :warparty
    assert BezgelorWorld.Progress.Feed.translate(:housing_plug_placed, placed) == []
    assert Housing.load(home.residence_id).placed_plugs == []
  end

  test "without enough War Coins nothing is placed and none are taken", %{
    home: home,
    leader: leader
  } do
    coins(home, 83)
    plug(home, session(home), 2, @warbots)
    refused(home, leader, @cannot_afford)
    assert %{plug_item_id: 0, build_state: 0} = plot(home, 2)
    assert Db.war_coins(home.guild.id) == 83
  end

  test "a plug that asks for a kit takes the member's, or neither the kit nor the coins", %{
    home: home,
    leader: leader
  } do
    coins(home, 50)
    plug(home, session(home), 3, @refinery)
    refused(home, leader, @cannot_afford)
    assert Db.war_coins(home.guild.id) == 50
    assert %{plug_item_id: 0} = plot(home, 3)

    {:ok, _} = Inventory.add_item(leader.id, @refinery_kit, 2, %{max_stack: 99})
    plug(home, session(home), 3, @refinery)
    built(home, 3, @refinery)
    assert Db.war_coins(home.guild.id) == 28
    assert Inventory.count_item(leader.id, @refinery_kit) == 1
  end

  test "a plug only fits a plot of its type, and nobody changes the foundation", %{
    home: home,
    leader: leader
  } do
    coins(home, 200)
    plug(home, session(home), 3, @warbots)
    refused(home, leader, @invalid)

    for operation <- [1, 2] do
      plug(home, session(home), 0, @warbots, operation)
      refused(home, leader, @invalid)
    end

    # A house's plug on a warplot.
    plug(home, session(home), 2, 25)
    refused(home, leader, @invalid)
    assert %{plug_item_id: 343} = plot(home, 0)
    assert Db.war_coins(home.guild.id) == 200
  end

  test "each operation asks the member's rank for its permission", %{home: home} do
    coins(home, 500)
    {_, member} = account_with_character(%{level: 50})
    add_member(home.guild, member)
    session = session(home, join(home.key, member), member)
    member_id = member.id

    denied = fn ->
      payload = result(home, member, @no_permission)
      assert_receive {^member_id, :server_housing_result, ^payload}, 2_000
    end

    plug(home, session, 2, @warbots)
    denied.()
    assert %{plug_item_id: 0} = plot(home, 2)

    # With "add a plug" alone: on an empty plot, but not over a plug (it would destroy it), and not away.
    allow(home.guild, [:add_plug])
    plug(home, session, 2, @warbots)
    built(home, 2, @warbots)
    plug(home, session, 2, @warbots_secure)
    denied.()
    plug(home, session, 2, 0, 2)
    denied.()
    assert %{plug_item_id: @warbots} = plot(home, 2)

    allow(home.guild, [:add_plug, :remove_plug])
    plug(home, session, 2, @warbots_secure)
    built(home, 2, @warbots_secure)
    plug(home, session, 2, 0, 2)
    assert %{plug_item_id: 0} = plot(home, 2)
  end

  # Rank 9 of the warparty may do these.
  defp allow(guild, permissions) do
    mask = permissions |> Enum.map(&Permissions.bit/1) |> Enum.sum()
    {:ok, _} = BezgelorDb.Guilds.apply_ops([{:rank, guild.id, 9, %{permissions: mask}}])
    :ok = Guilds.reload()
  end
end
