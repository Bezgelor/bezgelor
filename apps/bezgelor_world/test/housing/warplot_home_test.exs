defmodule BezgelorWorld.Housing.WarplotHomeTest do
  @moduledoc """
  A warparty's own warplot through the real handlers and its zone: a member goes there, its client is told whose
  it is and gets the nine plots, a second member joins the same instance, a stranger is refused, and a member who
  leaves the warparty is sent out. The test process is the leader's connection.
  """
  use BezgelorWorld.Test.WarplotHome

  alias BezgelorData.Warplots, as: Data
  alias BezgelorDb.Warplots, as: Db
  alias BezgelorWorld.Guild.Manager, as: Guilds
  alias BezgelorWorld.Guild.Permissions
  alias BezgelorWorld.Housing.Residence
  alias BezgelorWorld.{Instances, Warplots}
  alias BezgelorWorld.Warplots.{Commands, Rules}
  alias BezgelorWorld.Zone.{Instance, WarplotServices}

  @open 625
  @warplot 1940

  defp residence_packets(packets),
    do: for({op, payload} <- packets, op == :server_housing_residences, do: payload)

  test "the leader goes to the warparty's warplot: its instance, its plots, whose it is", %{
    leader: leader,
    state: state
  } do
    guild = warparty(leader)
    assert Db.get_by_guild(guild.id) == nil

    {packets, state} = Commands.run([], state)
    residence = Db.get_by_guild(guild.id)
    assert %{owner_id: nil, property_info_id: 96, privacy_level: 3, name: "Iron Test"} = residence

    # The map entry carries the warplot, named as the warparty's.
    assert [payload] = residence_packets(packets)
    assert payload == elem(BezgelorWorld.Housing.encode(residences(residence.id)), 1)
    assert packet_guild(residence.id) == guild.id

    state = enter_world(state)
    assert {@warplot, id} = state.session_data.zone_key

    assert %{owner: {:residence, rid}, kind: :warplot_home} =
             Enum.find(Instances.list(), &(&1.key == {@warplot, id}))

    assert rid == residence.id

    # Nine plots, the foundation on the first and every one the way the property faces.
    r = Residence.from_db(BezgelorDb.Housing.load(residence.id))
    assert map_size(r.plots) == 9
    assert r.plots[0].plug_item_id == elem(Data.foundation(), 1)
    assert for({_, p} <- r.plots, uniq: true, do: p.plug_facing) == [Rules.facing()]
    assert Enum.count(r.plots, fn {_, p} -> p.plug_item_id == 0 end) == 8

    # A second visit is to the same warplot.
    assert {:ok, %{id: ^rid}} = Warplots.ensure(guild)
  end

  # What the zone's map entry sends of the residence.
  defp residences(residence_id) do
    {:ok, packets} = BezgelorWorld.Housing.call_zone(residence_id, :snapshot)
    Enum.find(packets, &match?(%{residences: _}, &1))
  end

  defp packet_guild(residence_id), do: hd(residences(residence_id).residences).guild_owner_id

  test "the way out, the bank and the vendor stand in the arrival room", %{
    leader: leader,
    state: state
  } do
    guild = warparty(leader)
    %{key: key, state: state} = at_warplot(state, guild)

    units = Instance.creatures_in_range(key, {250.9, -910.3, 335.3}, 30.0)
    ids = units |> Enum.map(& &1.entity.creature_id) |> Enum.sort()
    assert ids == Enum.sort([6153 | Enum.map(WarplotServices.units(), &elem(&1, 0))])

    # The way out takes the player back where it came from.
    exit = Enum.find(units, &(&1.entity.creature_id == 6153))
    Instance.player_moved(key, state.session_data.entity_guid, exit.entity.position, nil)
    Instance.activate_unit(key, state.session_data.entity_guid, exit.entity.guid)
    assert_receive {:run, _, _, fun}, 5_000
    {:ok, _packets, state} = fun.(state)
    assert enter_world(state).session_data.world_id == @open
  end

  test "someone in no warparty is refused, with the way there and by naming the warplot", %{
    leader: leader,
    state: state
  } do
    {packets, state} = Commands.run([], state)
    assert [{:server_chat, _}] = packets
    refute state.session_data[:pending_teleport]

    # Another warparty's warplot can't be entered by its number either.
    {_, other} = account_with_character(%{level: 50})
    guild = warparty(other, "Other Test")
    {:ok, residence} = Warplots.ensure(guild)
    req = %{character_id: leader.id, kind: :warplot_home}

    assert {:error, :no_warparty} =
             Warplots.instance_request(req, %{owner: {:residence, residence.id}})

    assert {:error, :no_warparty} = Warplots.instance_request(req, %{})

    assert {:ok, %{owner: {:residence, _}}} =
             Warplots.instance_request(%{req | character_id: other.id}, %{})
  end

  test "a member's rank says what it may do, and who leaves the warparty is sent out", %{
    leader: leader,
    state: state
  } do
    guild = warparty(leader)
    {_, member} = account_with_character(%{level: 50})
    add_member(guild, member)
    member_id = member.id

    assert {:warparty, mask} = Warplots.relation(guild.id, leader.id)

    for p <- [:decorate_warplot, :add_plug, :remove_plug, :repair_plug],
        do: assert(Permissions.has?(mask, p))

    assert {:warparty, plain} = Warplots.relation(guild.id, member.id)
    refute BezgelorWorld.Housing.Rules.may_decorate?({:warparty, plain})
    assert BezgelorWorld.Housing.Rules.may_visit?(3, {:warparty, plain})

    # A warplot has no owner: who may decorate it may destroy its decor.
    assert BezgelorWorld.Housing.Rules.may_destroy?({:warparty, mask})
    refute BezgelorWorld.Housing.Rules.may_destroy?({:warparty, plain})

    # The rule asked before anybody is sent to a residence lets members in, and nobody else.
    {:ok, residence} = Warplots.ensure(guild)
    {_, stranger} = account_with_character(%{level: 50})
    assert BezgelorWorld.Housing.may_visit?(residence, member)
    refute BezgelorWorld.Housing.may_visit?(residence, stranger)

    # The member stands in the same warplot (a connection of its own).
    %{key: key} = at_warplot(state, guild)
    join(key, member)

    Guilds.operation(member.id, %{
      operation: :member_quit,
      guild: {1, guild.id},
      name: "",
      data: 0,
      rank: 0
    })

    Guilds.sync()
    assert Warplots.relation(guild.id, member.id) == :visitor
    assert_receive {^member_id, :run}, 5_000
    # The leader stays.
    refute_receive {:run, _, _, _}, 200
  end
end
