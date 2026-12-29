defmodule BezgelorWorld.Housing.AchievementsFlowTest do
  @moduledoc """
  The housing achievements through play: the owner logs in and goes home, places plugs and a house, buys decor, is
  visited, and accepts a neighbour; the character's tracker counts what is a purchase or a placement of the owner's, and
  not what a chat command, an item or a roommate did. The test process is the owner's connection.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Housing, Instances, Progress, WorldManager}
  alias BezgelorWorld.Housing.{Commands, Neighbours}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Progress.Achievements
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @house_plot_info 165
  # A plot of one socket (index 2), and plugs of that size that cost 10,000 credits.
  @plot_info 167
  @plot 2
  @mineral 25
  @relic 28
  # Cozy Cassian House, one credit; Spacious Cassian House, 3,000,000.
  @cozy_house 293
  @spacious_house 298
  @yard 531

  @one_plug 4996
  @four_plugs 4997
  @cozy 4806
  @spacious 4971
  @visitors 4803
  @fifty_visitors 4968
  @one_decor 4999
  @many_decor 5000
  @neighbour 4887

  setup do
    owner = homeowner("Owner")
    alt = character(owner.account, "Alt")
    {guest_account, guest} = guest("Guest")

    env = [housing_build_ms: 40, housing_buff_tick_ms: 100_000]
    old = for {k, _} <- env, do: {k, Application.get_env(:bezgelor_world, k)}
    Enum.each(env, fn {k, v} -> Application.put_env(:bezgelor_world, k, v) end)

    on_exit(fn ->
      for {k, v} <- old,
          do:
            if(v == nil,
              do: Application.delete_env(:bezgelor_world, k),
              else: Application.put_env(:bezgelor_world, k, v)
            )

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end

      for c <- [owner.character, alt, guest], do: Progress.stop(c.id)
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: owner.account.id}
    }

    {:ok,
     owner: owner.character, alt: alt, guest: guest, guest_account: guest_account, state: state}
  end

  defp homeowner(prefix) do
    {account, character} = guest(prefix)
    %{account: account, character: character}
  end

  defp guest(prefix) do
    {:ok, account} =
      Accounts.create_account(
        "#{prefix}#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    {account, character(account, prefix)}
  end

  defp character(account, prefix) do
    create_character!(account.id, %{
      name: "#{prefix}#{System.unique_integer([:positive])}",
      level: 14,
      world_id: @open,
      world_zone_id: 0,
      location_x: 10.0,
      location_y: 20.0,
      location_z: 30.0
    })
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  # The owner at home, with some credits: `{state, zone key, residence id}`.
  defp at_home(state, owner, credits \\ 0) do
    state = log_in(state, owner)
    {_packets, state} = Commands.run(["home"], state)
    state = enter_world(state)
    if credits > 0, do: {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, credits)
    {state, state.session_data.zone_key, Housing.residence_of(owner.id).id}
  end

  defp sink do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> loop.(loop)
        end
      end

      loop.(loop)
    end)
  end

  defp join(key, character) do
    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: {1573.5, -707.9, 1322.7},
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(key, entity, character, sink())
    _ = summary(key)
    entity.guid
  end

  defp zone({world, id}), do: Instance.via_tuple(world, id)
  defp summary(key), do: GenServer.call(zone(key), {:housing, :summary})

  defp plug(state, key, rid, plot_info, plug, operation) do
    Housing.zone_request(state.session_data, {
      :plug,
      %{
        residence: {1, rid},
        plot_info_id: plot_info,
        plug_item_id: plug,
        plug_facing: 2,
        operation: operation,
        contributions: List.duplicate([0, 0, 0, 0, 0], 5)
      }
    })

    _ = summary(key)
  end

  defp place(state, key, rid, plot_info, plug), do: plug(state, key, rid, plot_info, plug, 1)
  defp remove(state, key, rid, plot_info), do: plug(state, key, rid, plot_info, 0, 2)

  # ClientHousingDecorUpdate Create: bought from the housing vendor into the crate.
  defp buy(key, guid, rid, decor_info_id) do
    entry = %{
      residence: {1, rid},
      id: 0,
      decor_type: 0,
      mannequin: 0,
      flags: 0,
      hook_index: 0,
      plot_index: 0x7FFF_FFFF,
      scale: 1.0,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0, 1.0},
      decor_info_id: decor_info_id,
      active_prop_unit_id: 0,
      parent_id: 0,
      colour_shift: 0,
      use_service_token: false
    }

    GenServer.cast(zone(key), {:housing, guid, {:decor_update, 0, [entry]}})
    summary(key)
  end

  # `{count, completed?}` of an achievement, after everything the tracker was sent.
  defp progress(character, id) do
    {:ok, engine} = Progress.state(character.id)
    row = engine.achievements.rows[id] || %{data0: 0}
    {row.data0, Achievements.completed?(engine.achievements, id)}
  end

  test "plugs and houses: each different one the owner places, once", %{
    owner: owner,
    state: state
  } do
    {state, key, rid} = at_home(state, owner, 3_100_000)

    # A new residence: the Construction Yard on its house plot is of the cozy house's size, and is no house.
    for id <- [@one_plug, @four_plugs, @cozy, @spacious],
        do: assert(progress(owner, id) == {0, false})

    place(state, key, rid, @plot_info, @mineral)
    assert progress(owner, @one_plug) == {1, true}
    assert progress(owner, @four_plugs) == {1, false}

    # Taken away and placed again: the same plug.
    remove(state, key, rid, @plot_info)
    place(state, key, rid, @plot_info, @mineral)
    assert progress(owner, @four_plugs) == {1, false}

    # A chat command's plug is not the owner's.
    {_, state} = Commands.run(["plug", "3", "#{@relic}"], state)
    _ = summary(key)
    assert Enum.find(Db.load(rid).plots, &(&1.index == 3)).plug_item_id == @relic
    assert progress(owner, @four_plugs) == {1, false}

    # One that is refused is not placed.
    {:ok, _} =
      BezgelorDb.Inventory.modify_currency(
        owner.id,
        :gold,
        -BezgelorDb.Inventory.money(owner.id)[1]
      )

    place(state, key, rid, @plot_info, @relic)
    assert progress(owner, @four_plugs) == {1, false}

    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 3_100_000)
    place(state, key, rid, @house_plot_info, @cozy_house)
    assert progress(owner, @cozy) == {1, true}
    assert progress(owner, @spacious) == {0, false}
    assert progress(owner, @four_plugs) == {2, false}

    # The house removed: the Construction Yard is back, and counts for nothing.
    remove(state, key, rid, @house_plot_info)
    assert Enum.find(Db.load(rid).plots, &(&1.index == 0)).plug_item_id == @yard
    assert progress(owner, @four_plugs) == {2, false}

    # Nor when it is asked for like a house.
    place(state, key, rid, @house_plot_info, @cozy_house)
    place(state, key, rid, @house_plot_info, @yard)
    assert Enum.find(Db.load(rid).plots, &(&1.index == 0)).plug_item_id == @yard
    assert progress(owner, @four_plugs) == {2, false}

    place(state, key, rid, @house_plot_info, @spacious_house)
    assert progress(owner, @spacious) == {1, true}
    assert progress(owner, @four_plugs) == {3, false}
    assert Db.get(rid).placed_plugs == [@mineral, @cozy_house, @spacious_house]
  end

  test "decor: what the owner buys from the housing vendor", %{
    owner: owner,
    alt: alt,
    state: state
  } do
    {state, key, rid} = at_home(state, owner, 100_000)
    guid = state.session_data.entity_guid

    {:ok, %{crated: 1}} = buy(key, guid, rid, 4)
    assert progress(owner, @one_decor) == {1, true}
    assert progress(owner, @many_decor) == {1, false}

    # A chat command's decor, an item's, and one the vendor gives for nothing (Default Hatch, 1818) are not bought.
    {_, state} = Commands.run(["decor", "add", "4", "3"], state)
    {:ok, 1} = Housing.add_decor(rid, 4, 1, :item, owner.id)
    {:ok, %{crated: 6}} = buy(key, guid, rid, 1818)
    assert progress(owner, @many_decor) == {1, false}

    # A roommate (the owner's other character) buys for the owner's house: it is not the roommate's house, and the
    # owner bought nothing.
    {:ok, _} = Progress.start_tracker(sink(), alt)
    {:ok, _} = BezgelorDb.Inventory.modify_currency(alt.id, :gold, 100_000)
    roommate = join(key, alt)
    {:ok, %{crated: 7}} = buy(key, roommate, rid, 4)
    assert progress(alt, @one_decor) == {0, false}
    assert progress(owner, @many_decor) == {1, false}

    {:ok, %{crated: 8}} = buy(key, state.session_data.entity_guid, rid, 4)
    assert progress(owner, @many_decor) == {2, false}
  end

  test "visitors: the most there were at once, without the owner or the owner's other characters",
       %{owner: owner, alt: alt, guest: guest, state: state} do
    {_state, key, _rid} = at_home(state, owner)
    assert progress(owner, @visitors) == {0, false}

    first = join(key, guest)
    assert progress(owner, @visitors) == {1, false}

    # The same guest again is one visitor, as before.
    {:ok, _} = Instance.leave(key, first)
    join(key, guest)
    assert progress(owner, @visitors) == {1, false}

    join(key, alt)
    assert progress(owner, @visitors) == {1, false}

    for n <- 2..24, do: join(key, %{guest | id: guest.id + 1_000_000 + n, name: "Guest#{n}"})
    assert progress(owner, @visitors) == {24, false}
    join(key, %{guest | id: guest.id + 1_000_025, name: "Guest25"})
    assert progress(owner, @visitors) == {25, true}
    assert progress(owner, @fifty_visitors) == {25, false}
  end

  test "neighbours: an accepted invite counts for both, a declined one for nobody",
       %{owner: owner, guest: guest, guest_account: guest_account} do
    for {account_id, c} <- [{owner.account_id, owner}, {guest_account.id, guest}] do
      :ok = WorldManager.register_session(account_id, c.id, c.name, sink())
      on_exit(fn -> WorldManager.unregister_session(account_id) end)
      {:ok, _} = Housing.ensure_residence(c)
      {:ok, _} = Progress.start_tracker(sink(), c)
    end

    [] = Neighbours.invite(%{character: owner}, guest.name, nil)
    _ = Neighbours.respond(%{character: guest}, false)
    assert progress(owner, @neighbour) == {0, false}

    [] = Neighbours.invite(%{character: owner}, guest.name, nil)
    assert progress(owner, @neighbour) == {0, false}
    _ = Neighbours.respond(%{character: guest}, true)
    assert progress(owner, @neighbour) == {1, true}
    assert progress(guest, @neighbour) == {1, true}
  end

  test "what a homeowner had before counts at login", %{owner: owner, guest: guest, state: state} do
    {:ok, residence} = Housing.ensure_residence(owner)
    {:ok, theirs} = Housing.ensure_residence(guest)
    {:ok, _} = Db.update(residence.id, %{placed_plugs: [@cozy_house, @mineral, @relic]})
    :ok = Db.link(residence.id, owner.id, theirs.id, guest.id)

    _ = log_in(state, owner)
    assert progress(owner, @cozy) == {1, true}
    assert progress(owner, @spacious) == {0, false}
    assert progress(owner, @one_plug) == {1, true}
    assert progress(owner, @four_plugs) == {3, false}
    assert progress(owner, @neighbour) == {1, true}
  end
end
